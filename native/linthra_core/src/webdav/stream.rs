//! Songs of a WebDAV server for the player, from an address on this device.
//!
//! The server wants a password with every request, and may have a certificate
//! only the user vouches for. Not every player can do both, and none should
//! hold the password. So the player gets `http://127.0.0.1:<port>/<random
//! token>/song.flac`, and this fetches the song.
//!
//! The songs that play are kept in [super::ahead] as they come, those being
//! downloaded are passed on.
//!
//! It also makes up for what servers and networks lack: a transfer that breaks
//! goes on where it stopped, and a server that only sends whole files can
//! still be sought in, by reading past what isn't wanted.

use std::collections::VecDeque;
use std::io::{self, Read, Write};
use std::net::{Ipv4Addr, TcpStream};
use std::path::PathBuf;
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

use super::ahead::Ahead;
use super::client::{Client, NoFile, Problem};
use super::path::DavPath;
use crate::local_server::{
    is_document, lock, read_request, refuse, token, LocalServer, Open, PLAYER_CONNECTIONS,
};
use crate::media::mime;

/// How many songs have an address at a time: the one that plays, those the
/// player prepares, and the ones it may go back to.
const MAX_SONGS: usize = 64;

/// How long the player may take to send its request.
const REQUEST_TIMEOUT: Duration = Duration::from_secs(10);

/// How long the player may leave a transfer alone. One that is paused longer
/// asks again for what it misses.
const SEND_TIMEOUT: Duration = Duration::from_secs(10 * 60);

/// How long an opened song waits for the player before it is asked for anew.
const READY_FOR: Duration = Duration::from_secs(30);

/// The waits before a transfer that broke is asked for again.
const PAUSES: [Duration; 3] = [
    Duration::from_millis(200),
    Duration::from_secs(1),
    Duration::from_secs(3),
];

/// How long a song being saved waits for more, while one that plays needs the
/// connection.
const MAKE_ROOM: Duration = Duration::from_secs(4);
/// What it gets each time then, for the downloader not to give up.
const TRICKLE: usize = 4096;

const CHUNK: usize = 64 * 1024;

struct Song {
    id: u64,
    path: DavPath,
    token: String,
    /// The song as it was opened, for the player's first request. None when it
    /// is kept in [Streams::ahead].
    ready: Mutex<Option<(Instant, Flow)>>,
}

impl Song {
    fn source(&self, client: &Arc<Client>) -> Source {
        Source::new(Arc::clone(client), self.path.clone())
    }
}

/// The songs that have an address, and what answers there.
pub struct Streams {
    client: Arc<Client>,
    songs: Arc<Mutex<VecDeque<Arc<Song>>>>,
    last_song: AtomicU64,
    ahead: Ahead,
    server: LocalServer,
}

/// How a song is opened to be played, when more is known than where it is.
#[derive(Debug, Clone, Default)]
pub struct Hint {
    /// How long it plays.
    pub duration: Option<Duration>,
    /// The folder that songs may be kept in while they play. None for one that
    /// is only passed on.
    pub folder: Option<PathBuf>,
}

impl Streams {
    /// `is_behind` is true while a song that plays needs all of the
    /// connection. Songs that are only passed on wait for that.
    pub fn start(client: Arc<Client>, is_behind: Arc<AtomicBool>) -> io::Result<Self> {
        let songs: Arc<Mutex<VecDeque<Arc<Song>>>> = Arc::default();
        let ahead = Ahead::new(Arc::clone(&is_behind));
        let serving = Serving {
            client: Arc::clone(&client),
            songs: Arc::clone(&songs),
            ahead: ahead.clone(),
            is_behind,
        };
        let here = Ipv4Addr::LOCALHOST;
        let server = LocalServer::start(here, here, PLAYER_CONNECTIONS, move |to, open| {
            serving.serve(to, open)
        })?;
        Ok(Streams {
            client,
            songs,
            last_song: AtomicU64::new(0),
            ahead,
            server,
        })
    }

    /// Opens the song at `path`, and gives the address the player finds it at.
    pub fn open(&self, path: &DavPath, hint: &Hint) -> Result<String, Problem> {
        let known = lock(&self.songs).iter().find(|s| s.path == *path).cloned();
        let is_here = known.is_some_and(|song| self.ahead.is_ready(song.id));
        let mut flow = None;
        if !is_here {
            let source = Source::new(Arc::clone(&self.client), path.clone());
            flow = Some(Flow::open(source, 0, None).map_err(problem_of)?);
        }
        let mut songs = lock(&self.songs);
        for song in songs.iter() {
            // Those the player never came for hold a connection each.
            lock(&song.ready).take_if(|(since, _)| since.elapsed() >= READY_FOR);
        }
        let known = songs.iter().position(|song| song.path == *path);
        let song = match known.and_then(|at| songs.remove(at)) {
            Some(song) => song,
            None => Arc::new(Song {
                id: self.last_song.fetch_add(1, Ordering::Relaxed),
                path: path.clone(),
                token: token().ok_or(Problem::BadAnswer)?,
                ready: Mutex::default(),
            }),
        };
        if let Some(folder) = &hint.folder {
            flow = flow.and_then(|flow| self.ahead.keep(song.id, flow, hint.duration, folder));
        }
        *lock(&song.ready) = flow.map(|flow| (Instant::now(), flow));
        let url = format!(
            "http://{}/{}/song{}",
            self.server.address(),
            song.token,
            extension(path)
        );
        songs.push_back(song);
        if songs.len() > MAX_SONGS {
            songs.pop_front();
        }
        Ok(url)
    }

    /// Says whether the player waits for sound.
    pub fn playback(&self, waits_for_sound: bool) {
        self.ahead.playback(waits_for_sound);
    }

    #[cfg(test)]
    pub fn ahead(&self) -> &Ahead {
        &self.ahead
    }

    /// Ends every song that plays, also while one is being opened.
    pub fn close(&self) {
        self.ahead.close();
        self.server.close();
        lock(&self.songs).clear();
    }
}

/// A file without a first byte is an empty one.
fn problem_of(no_file: NoFile) -> Problem {
    match no_file {
        NoFile::PastTheEnd(_) => Problem::BadAnswer,
        NoFile::Problem(problem) => problem,
    }
}

/// The ending of the file's name, by which some players tell what it is.
fn extension(path: &DavPath) -> String {
    let name = path.name();
    match name.rsplit_once('.') {
        Some((_, end)) if (1..=5).contains(&end.len()) => {
            let plain = end.bytes().all(|b| b.is_ascii_alphanumeric());
            if plain {
                format!(".{}", end.to_ascii_lowercase())
            } else {
                String::new()
            }
        }
        _ => String::new(),
    }
}

/// What a connection of the player is answered from.
struct Serving {
    client: Arc<Client>,
    songs: Arc<Mutex<VecDeque<Arc<Song>>>>,
    ahead: Ahead,
    is_behind: Arc<AtomicBool>,
}

impl Serving {
    fn serve(&self, mut to: &TcpStream, open: &Open) -> io::Result<()> {
        to.set_write_timeout(Some(SEND_TIMEOUT))?;
        let request = match read_request(to, REQUEST_TIMEOUT)? {
            Ok(request) => request,
            Err(status) => return refuse(to, status),
        };
        let asked = request.target.trim_start_matches('/').split('/').next();
        let song = lock(&self.songs)
            .iter()
            .find(|song| asked == Some(song.token.as_str()))
            .cloned();
        let Some(song) = song else {
            return refuse(to, "404 Not Found");
        };
        let range = request.range.as_deref();
        let kept = self.ahead.facts(song.id);
        if let Some((size, facts)) = kept.and_then(|facts| Some((facts.size?, facts))) {
            let Some((from, end)) = part_of(range, size) else {
                return past_the_end(to, Some(size));
            };
            let reading = (!request.head_only).then(|| self.ahead.read(song.id, from, end));
            if let Some(None) = reading {
                // Let go of just now.
                return refuse(to, "502 Bad Gateway");
            }
            to.write_all(facts.head(from, Some(end), range.is_some()).as_bytes())?;
            return match reading.flatten() {
                Some(reading) => {
                    pass_on(to, open, |buffer, is_over| reading.read_on(buffer, is_over))
                }
                None => Ok(()),
            };
        }
        let mut flow = match flow_for(&song, &self.client, range) {
            Ok(flow) => flow,
            Err(NoFile::PastTheEnd(size)) => return past_the_end(to, size),
            Err(NoFile::Problem(Problem::Missing)) => return refuse(to, "404 Not Found"),
            Err(NoFile::Problem(Problem::Forbidden)) => return refuse(to, "403 Forbidden"),
            Err(NoFile::Problem(_)) => return refuse(to, "502 Bad Gateway"),
        };
        to.write_all(flow.head(range.is_some()).as_bytes())?;
        if request.head_only {
            return Ok(());
        }
        pass_on(to, open, |buffer, is_over| {
            let since = Instant::now();
            while self.is_behind.load(Ordering::Relaxed)
                && since.elapsed() < MAKE_ROOM
                && !is_over()
            {
                std::thread::sleep(Duration::from_millis(50));
            }
            // What is on its way already comes at once, however slow the
            // connection.
            let is_behind = self.is_behind.load(Ordering::Relaxed);
            let most = if is_behind { TRICKLE } else { buffer.len() };
            flow.read_on(&mut buffer[..most], is_over)
        })
    }
}

fn past_the_end(mut to: &TcpStream, size: Option<u64>) -> io::Result<()> {
    let size = size.map_or("*".to_owned(), |size| size.to_string());
    write!(
        to,
        "HTTP/1.1 416 Range Not Satisfiable\r\nContent-Range: bytes */{size}\r\n\
         Content-Length: 0\r\nConnection: close\r\n\r\n"
    )
}

/// Where the part that `range` asks for of `size` bytes starts and ends, all
/// of it for None. None when there is nothing there.
fn part_of(range: Option<&str>, size: u64) -> Option<(u64, u64)> {
    let whole = (0, size);
    let Some((from, to)) = range.and_then(|range| range.strip_prefix("bytes=")?.split_once('-'))
    else {
        return Some(whole);
    };
    let to = to.parse::<u64>().ok();
    let (from, end) = match from.parse::<u64>() {
        // One that ends before it starts asks for nothing in particular.
        Ok(from) if to.is_some_and(|to| to < from) => whole,
        Ok(from) => (from, to.map_or(size, |to| size.min(to.saturating_add(1)))),
        Err(_) => (size - to.unwrap_or(0).min(size), size),
    };
    (from < end).then_some((from, end))
}

/// The part of `song` that `range` asks for, all of it for None.
fn flow_for(song: &Song, client: &Arc<Client>, range: Option<&str>) -> Result<Flow, NoFile> {
    let (from, to) = match range.and_then(|range| range.strip_prefix("bytes=")?.split_once('-')) {
        None => (0, None),
        Some((from, to)) => match from.parse::<u64>() {
            // One that ends before it starts asks for nothing in particular.
            Ok(from) => match to.parse::<u64>() {
                Ok(to) if to < from => (0, None),
                to => (from, to.ok()),
            },
            Err(_) => {
                // The last so many bytes, which only the size tells where
                // they start.
                let whole = first(song, client)?;
                let Some(size) = whole.facts.size else {
                    return Ok(whole);
                };
                let wanted = to.parse::<u64>().unwrap_or(0).min(size);
                if wanted == 0 {
                    return Err(NoFile::PastTheEnd(Some(size)));
                }
                (size - wanted, None)
            }
        },
    };
    if from == 0 {
        let mut whole = first(song, client)?;
        whole.end_at(to);
        return Ok(whole);
    }
    let part = Flow::open(song.source(client), from, to)?;
    if part.facts.size.is_none() {
        // There is no saying which part this is without the size, only
        // sending the whole song instead.
        return Flow::open(song.source(client), 0, None);
    }
    Ok(part)
}

/// The song from its beginning: as it was opened, if that wasn't long ago.
fn first(song: &Song, client: &Arc<Client>) -> Result<Flow, NoFile> {
    let ready = lock(&song.ready).take();
    match ready {
        Some((since, flow)) if since.elapsed() < READY_FOR => Ok(flow),
        _ => Flow::open(song.source(client), 0, None),
    }
}

/// Sends the player what `read` gives. That is told how to know whether anyone
/// still wants it.
fn pass_on(
    mut to: &TcpStream,
    open: &Open,
    mut read: impl FnMut(&mut [u8], &dyn Fn() -> bool) -> io::Result<usize>,
) -> io::Result<()> {
    let mut buffer = vec![0; CHUNK];
    loop {
        // An error leaves the song short of the length it was announced with,
        // so the player can tell that it isn't the end.
        let read = read(&mut buffer, &|| open.is_closed() || has_gone(to))?;
        if read == 0 {
            return Ok(());
        }
        to.write_all(&buffer[..read])?;
    }
}

/// Whether the player hung up. It sends nothing after its request, so there
/// is nothing to read until then.
fn has_gone(to: &TcpStream) -> bool {
    let _ = to.set_nonblocking(true);
    let gone = match to.peek(&mut [0]) {
        Ok(read) => read == 0,
        Err(error) => error.kind() != io::ErrorKind::WouldBlock,
    };
    let _ = to.set_nonblocking(false);
    gone
}

/// A song on the server.
#[derive(Clone)]
pub struct Source {
    client: Arc<Client>,
    path: DavPath,
}

impl Source {
    pub fn new(client: Arc<Client>, path: DavPath) -> Self {
        Source { client, path }
    }
}

/// What the server says of a file.
#[derive(Debug, Clone, Default)]
pub struct Facts {
    pub size: Option<u64>,
    etag: Option<String>,
    modified: Option<String>,
    content_type: Option<String>,
}

impl Facts {
    /// Whether it is the same file, as far as the server tells.
    pub fn is_same(&self, other: &Facts) -> bool {
        self.size == other.size && self.etag == other.etag && self.modified == other.modified
    }

    /// The head of an answer with the bytes from `from` to `end` in it.
    fn head(&self, from: u64, end: Option<u64>, is_part: bool) -> String {
        let mut head = String::new();
        let mut add = |name: &str, value: &str| head += &format!("{name}: {value}\r\n");
        add("Connection", "close");
        add("Cache-Control", "no-store");
        for (name, value) in [
            ("Content-Type", &self.content_type),
            // By these a download that was cut off tells whether what is left
            // is of the same file.
            ("ETag", &self.etag),
            ("Last-Modified", &self.modified),
        ] {
            if let Some(value) = value {
                add(name, value);
            }
        }
        let mut status = "200 OK";
        if let (Some(size), Some(end)) = (self.size, end) {
            add("Accept-Ranges", "bytes");
            add("Content-Length", &(end - from).to_string());
            if is_part && end > from {
                status = "206 Partial Content";
                let last = end - 1;
                add("Content-Range", &format!("bytes {from}-{last}/{size}"));
            }
        }
        format!("HTTP/1.1 {status}\r\n{head}\r\n")
    }
}

/// Part of a file on its way from the server.
pub struct Flow {
    source: Source,
    facts: Facts,
    body: Box<dyn Read + Send>,
    /// What the server read on its own to tell what it is.
    start: io::Cursor<Vec<u8>>,
    from: u64,
    /// The next byte to come.
    at: u64,
    /// Where to stop, or None to go on until the server does.
    end: Option<u64>,
}

impl Flow {
    /// The file at `source` from the byte `from`, up to and with the byte `to`.
    pub fn open(source: Source, from: u64, to: Option<u64>) -> Result<Self, NoFile> {
        let file = source.client.read_file(&source.path, from, to)?;
        let mut body = file.body;
        let mut start = Vec::new();
        if from == 0 {
            // A login page can come with any status and type.
            body.by_ref()
                .take(512)
                .read_to_end(&mut start)
                .map_err(|_| Problem::Unreachable)?;
            if is_document(&start) {
                return Err(Problem::NotWebdav.into());
            }
        }
        let mut flow = Flow {
            source,
            body,
            start: io::Cursor::new(start),
            from,
            at: from,
            end: file.size,
            facts: Facts {
                size: file.size,
                etag: file.etag,
                modified: file.modified,
                // What nginx calls any file it doesn't know, FLAC and M4A
                // among them.
                content_type: file
                    .content_type
                    .filter(|kind| mime(Some(kind)).as_deref() != Some("text/plain")),
            },
        };
        flow.end_at(to);
        Ok(flow)
    }

    /// Leaves out what is after the byte `to`.
    fn end_at(&mut self, to: Option<u64>) {
        if let Some(to) = to {
            let end = to.saturating_add(1);
            self.end = Some(self.facts.size.map_or(end, |size| size.min(end)));
        }
    }

    fn head(&self, is_part: bool) -> String {
        self.facts.head(self.from, self.end, is_part)
    }

    pub fn source(&self) -> &Source {
        &self.source
    }

    pub fn facts(&self) -> &Facts {
        &self.facts
    }

    /// The next byte to come.
    pub fn at(&self) -> u64 {
        self.at
    }

    /// The next bytes, 0 at the end. A transfer that broke is asked for again,
    /// unless `is_over`.
    pub fn read_on(&mut self, buffer: &mut [u8], is_over: impl Fn() -> bool) -> io::Result<usize> {
        let left = self.end.map_or(u64::MAX, |end| end.saturating_sub(self.at));
        let most = usize::try_from(left)
            .unwrap_or(usize::MAX)
            .min(buffer.len());
        if most == 0 {
            return Ok(0);
        }
        let buffer = &mut buffer[..most];
        let from_start = self.start.read(buffer)?;
        if from_start > 0 {
            self.at += from_start as u64;
            return Ok(from_start);
        }
        let mut pauses = PAUSES.iter();
        loop {
            let broke = match self.body.read(buffer) {
                // Without a length, the end is wherever the server stops.
                Ok(0) if self.end.is_none() => return Ok(0),
                Ok(0) => io::Error::from(io::ErrorKind::UnexpectedEof),
                Ok(read) => {
                    self.at += read as u64;
                    return Ok(read);
                }
                Err(error) => error,
            };
            loop {
                let Some(pause) = pauses.next().filter(|_| self.end.is_some()) else {
                    return Err(broke);
                };
                let since = Instant::now();
                while since.elapsed() < *pause {
                    if is_over() {
                        return Err(broke);
                    }
                    std::thread::sleep((*pause).min(Duration::from_millis(50)));
                }
                let last = self.end.map(|end| end - 1);
                match self
                    .source
                    .client
                    .read_file(&self.source.path, self.at, last)
                {
                    // Not the file it was: the two halves wouldn't fit.
                    Ok(file) if file.size != self.facts.size || file.etag != self.facts.etag => {
                        return Err(broke);
                    }
                    Ok(file) => {
                        self.body = file.body;
                        break;
                    }
                    Err(_) => {}
                }
            }
        }
    }
}

#[cfg(test)]
#[path = "stream_test.rs"]
mod tests;
