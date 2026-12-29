//! The part of the agent the receiver downloads from.
//!
//! A receiver fetches what it plays by itself, so whatever address it is
//! given is an address it (and Google, whose software it runs) knows. A music
//! server's stream address carries the account's login. So the receiver gets
//! `http://<this device>:<port>/cast/<random token>` instead, and this small
//! HTTP server fetches the real thing and passes it on. Covers go the same
//! way: their address would name the server.
//!
//! A token stands for one track or one cover and works until the agent takes
//! it back, which it does when the receiver has moved on and at the latest
//! when the session ends. Taking it back also cuts what is being downloaded
//! with it, at both ends. Only the receiver's own address is served at all.
//!
//! What a server answers is not passed on as it is. The receiver gets a few
//! headers written here from what they say, and a body that has to be music
//! or a picture. What an audio file says about itself is blanked on the way,
//! see [super::blanks].

use std::collections::HashMap;
use std::io::{self, Read, Write};
use std::net::{Ipv4Addr, TcpStream};
use std::sync::{Arc, Mutex};
use std::time::Duration;

use super::blanks::{self, Blanks, Gone};
use crate::http;
use crate::local_server::{
    is_document, lock, read_request, refuse, text_of, token, LocalServer, Open, Part, Request,
    PLAYER_CONNECTIONS,
};

const CONNECT_TIMEOUT: Duration = Duration::from_secs(15);
/// How long the music server may take to start answering.
const HEAD_TIMEOUT: Duration = Duration::from_secs(20);
/// How long it may then go quiet. Time the receiver isn't reading, because it
/// is paused say, doesn't count.
const STALL_TIMEOUT: Duration = Duration::from_secs(30);
const LIMITS: Limits = Limits {
    request: Duration::from_secs(10),
    send: Duration::from_secs(5 * 60),
};
const MAX_REDIRECTS: usize = 3;
const CHUNK: usize = blanks::WINDOW;

/// How long the receiver may keep a connection waiting.
#[derive(Clone, Copy)]
struct Limits {
    /// For a whole request to arrive.
    request: Duration,
    /// Without taking any of an answer. A receiver reads ahead and then leaves
    /// a download alone for minutes, so this is long. One that comes back
    /// later, after a long pause, asks again for the part it misses.
    send: Duration,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Kind {
    Audio,
    Cover,
}

struct Published {
    /// The handoff it belongs to.
    item: u64,
    kind: Kind,
    /// The real address, login and all. Never leaves this file.
    upstream: String,
    content_type: String,
    /// Its own, so that taking this back can cut its requests and no others.
    agent: ureq::Agent,
    /// What to blank in it, once looked for.
    blanks: Mutex<Option<Arc<Blanks>>>,
}

struct Shared {
    limits: Limits,
    /// Held while [LocalServer::cut] is called.
    published: Mutex<HashMap<String, Arc<Published>>>,
}

pub struct Relay {
    shared: Arc<Shared>,
    server: LocalServer,
}

impl Relay {
    /// Listens on `address`, which is this device's end of its connection to
    /// the receiver: the one address that receiver can surely reach, and not
    /// mobile data or a VPN. Only `receiver` gets an answer there.
    pub fn start(address: Ipv4Addr, receiver: Ipv4Addr) -> io::Result<Self> {
        Self::start_with(address, receiver, LIMITS)
    }

    fn start_with(address: Ipv4Addr, receiver: Ipv4Addr, limits: Limits) -> io::Result<Self> {
        let shared = Arc::new(Shared {
            limits,
            published: Mutex::default(),
        });
        let served = Arc::clone(&shared);
        let server = LocalServer::start(
            address,
            receiver,
            PLAYER_CONNECTIONS,
            move |connection, open| serve(connection, open, &served),
        )?;
        Ok(Relay { shared, server })
    }

    /// Takes back what was published for other items than `keep` says, and
    /// ends the downloads of it.
    fn retain(&self, keep: impl Fn(u64) -> bool) {
        // Held until the end: [claim] looks a token up and says what it
        // downloads under this same lock, so none gets past.
        let mut published = lock(&self.shared.published);
        published.retain(|_, published| {
            let kept = keep(published.item);
            if !kept {
                published.agent.clone().shutdown();
            }
            kept
        });
        self.server.cut(|item| !keep(item));
    }

    /// Makes `upstream` available to whoever knows the address this answers.
    /// None when the system has no randomness to make one with.
    pub fn publish(
        &self,
        item: u64,
        kind: Kind,
        upstream: String,
        content_type: String,
    ) -> Option<String> {
        let token = token()?;
        let url = format!("http://{}/cast/{token}", self.server.address());
        let published = Published {
            item,
            kind,
            upstream,
            content_type,
            agent: agent(),
            blanks: Mutex::default(),
        };
        lock(&self.shared.published).insert(token, Arc::new(published));
        Some(url)
    }

    /// Takes back everything published for `item`, downloads included.
    pub fn withdraw(&self, item: u64) {
        self.retain(|other| other != item);
    }

    /// Takes back everything but `item`, downloads included.
    pub fn keep_only(&self, item: u64) {
        self.retain(|other| other == item);
    }
}

impl Drop for Relay {
    fn drop(&mut self) {
        self.retain(|_| false);
    }
}

fn agent() -> ureq::Agent {
    ureq::Agent::config_builder()
        .tls_config(http::platform_tls())
        .http_status_as_error(false)
        // Followed here instead, so a server can't send the login elsewhere.
        .max_redirects(0)
        .max_redirects_will_error(false)
        .timeout_connect(Some(CONNECT_TIMEOUT))
        .timeout_recv_response(Some(HEAD_TIMEOUT))
        .timeout_per_read(Some(STALL_TIMEOUT))
        .build()
        .into()
}

/// What `token` stands for, the connection from now on being a download of it.
fn claim(shared: &Shared, open: &Open, token: &str) -> Option<Arc<Published>> {
    let all = lock(&shared.published);
    let published = all.get(token)?;
    open.downloads(published.item)
        .then(|| Arc::clone(published))
}

/// A request of the agent's own, for `length` bytes from `at`.
fn part(at: u64, length: u64) -> Request {
    let last = at.saturating_add(length).saturating_sub(1);
    Request {
        head_only: false,
        target: String::new(),
        range: Some(format!("bytes={at}-{last}")),
        chunked_ok: false,
    }
}

fn serve(connection: &TcpStream, open: &Open, shared: &Shared) -> io::Result<()> {
    connection.set_write_timeout(Some(shared.limits.send))?;
    let request = match read_request(connection, shared.limits.request)? {
        Ok(request) => request,
        Err(status) => return refuse(connection, status),
    };
    let token = request.target.strip_prefix("/cast/");
    let Some(published) = token.and_then(|token| claim(shared, open, token)) else {
        return refuse(connection, "404 Not Found");
    };
    let answer = fetch(&published, &request)
        .and_then(|answer| Passed::read(published.kind, &request, answer))
        .and_then(|answer| Some((blanks_of(&published, &request, &answer)?, answer)));
    match answer {
        Some((blanks, answer)) => pass_on(connection, &published, &request, answer, &blanks),
        None => refuse(connection, "502 Bad Gateway"),
    }
}

type Answer = ureq::http::Response<ureq::Body>;

fn header<'a>(answer: &'a Answer, name: &str) -> Option<&'a str> {
    answer.headers().get(name)?.to_str().ok()
}

/// Asks the server for what was published. None when there is no answer that
/// can be passed on.
fn fetch(published: &Published, request: &Request) -> Option<Answer> {
    let mut url = published.upstream.clone();
    for _ in 0..=MAX_REDIRECTS {
        let mut call = if request.head_only {
            published.agent.head(&url)
        } else {
            published.agent.get(&url)
        }
        .header("accept-encoding", "identity");
        if let Some(range) = &request.range {
            call = call.header("range", range);
        }
        let answer = call.call().ok()?;
        if !answer.status().is_redirection() {
            return Some(answer);
        }
        url = redirected(&url, header(&answer, "location")?)?;
    }
    None
}

/// Where `location` leads from `url`, when that is the same server: the same
/// scheme, host and port, or the TLS side of the same host. Anything else
/// could be some other machine or program the phone can reach, and what it
/// answers would go to the receiver.
fn redirected(url: &str, location: &str) -> Option<String> {
    let from: ureq::http::Uri = url.parse().ok()?;
    let (scheme, authority) = (from.scheme_str()?, from.authority()?);
    let target = if location.starts_with("//") {
        format!("{scheme}:{location}")
    } else if location.starts_with('/') {
        format!("{scheme}://{authority}{location}")
    } else if location.contains("://") {
        location.to_owned()
    } else {
        let folder = from
            .path()
            .rsplit_once('/')
            .map_or("", |(folder, _)| folder);
        format!("{scheme}://{authority}{folder}/{location}")
    };
    let to: ureq::http::Uri = target.parse().ok()?;
    let same_host = from.host()?.eq_ignore_ascii_case(to.host()?);
    let same_port = port_of(&from) == port_of(&to);
    let same_server = match (scheme, to.scheme_str()?) {
        ("http", "https") => true,
        (from, to) => from == to && same_port,
    };
    (same_host && same_server).then_some(target)
}

fn port_of(url: &ureq::http::Uri) -> Option<u16> {
    url.port_u16().or(match url.scheme_str()? {
        "http" => Some(80),
        "https" => Some(443),
        _ => None,
    })
}

/// A server's answer, down to what the receiver gets of it.
enum Passed {
    /// The range asked for is past the end, of this many bytes.
    PastTheEnd(Option<u64>),
    Body {
        part: Option<Part>,
        length: Option<u64>,
        /// None when the server didn't say anything specific.
        content_type: Option<String>,
        ranges: bool,
        /// The beginning, already read to see what it is.
        start: Vec<u8>,
        rest: Box<dyn Read>,
    },
}

impl Passed {
    /// None for anything but what was asked for: an error, a login page, a
    /// server's "wrong password" with status 200, a list of other addresses.
    fn read(kind: Kind, request: &Request, answer: Answer) -> Option<Self> {
        let status = answer.status().as_u16();
        let content_range = header(&answer, "content-range");
        let part = match (status, &request.range) {
            (200, _) => None,
            (206, Some(range)) => {
                Some(Part::read(content_range?).filter(|part| part.answers(range))?)
            }
            (416, Some(_)) => {
                let size = content_range.and_then(|range| range.strip_prefix("bytes */"));
                return Some(Passed::PastTheEnd(size.and_then(|n| n.parse().ok())));
            }
            _ => return None,
        };
        if !matches!(header(&answer, "content-encoding"), None | Some("identity")) {
            return None;
        }
        let content_type = match header(&answer, "content-type").map(media_type).as_deref() {
            None | Some("application/octet-stream" | "binary/octet-stream") => None,
            Some(named) => Some(is_wanted(kind, named).then(|| named.to_owned())?),
        };
        let length = match header(&answer, "content-length") {
            None => None,
            Some(length) => Some(length.parse::<u64>().ok()?),
        };
        if let (Some(part), Some(length)) = (part, length) {
            if part.to - part.from + 1 != length {
                return None;
            }
        }
        let ranges = part.is_some() || header(&answer, "accept-ranges") == Some("bytes");
        let mut rest = answer
            .into_body()
            .into_with_config()
            .limit(u64::MAX)
            .reader();
        let mut start = Vec::new();
        if !request.head_only && part.is_none_or(|part| part.from == 0) {
            start = beginning(&mut rest, kind).ok()?;
            if is_document(&start) {
                return None;
            }
        }
        Some(Passed::Body {
            part,
            length,
            content_type,
            ranges,
            start,
            rest: Box::new(rest),
        })
    }
}

/// `Audio/FLAC; charset=x` as `audio/flac`.
fn media_type(content_type: &str) -> String {
    let essence = content_type.split(';').next().unwrap_or("");
    essence.trim().to_ascii_lowercase()
}

/// Whether a type is one of music, or of pictures. SVG is a document, and a
/// playlist only says where else to go.
fn is_wanted(kind: Kind, media_type: &str) -> bool {
    match kind {
        Kind::Cover => matches!(
            media_type,
            "image/jpeg"
                | "image/jpg"
                | "image/png"
                | "image/webp"
                | "image/gif"
                | "image/bmp"
                | "image/avif"
        ),
        Kind::Audio => match media_type.split_once('/') {
            Some(("audio", name)) => !name.contains("mpegurl") && !name.contains("scpls"),
            Some(("video", name)) => matches!(name, "mp4" | "webm" | "ogg" | "x-matroska"),
            Some(("application", name)) => {
                matches!(name, "ogg" | "x-ogg" | "mp4" | "flac" | "x-flac")
            }
            _ => false,
        },
    }
}

/// The first bytes of a body, enough to tell a document by, and for music to
/// look for what to blank.
fn beginning(body: &mut impl Read, kind: Kind) -> io::Result<Vec<u8>> {
    let mut start = vec![0; CHUNK];
    let mut filled = 0;
    while filled < start.len() {
        let read = body.read(&mut start[filled..])?;
        filled += read;
        let is_enough = kind == Kind::Cover && !text_of(&start[..filled]).is_empty();
        if read == 0 || is_enough {
            break;
        }
    }
    start.truncate(filled);
    Ok(start)
}

/// What to blank in the file that `answer` is from. None when the server
/// can't say: better no sound than one that tells who bought it.
fn blanks_of(published: &Published, request: &Request, answer: &Passed) -> Option<Arc<Blanks>> {
    if published.kind == Kind::Cover || request.head_only {
        return Some(Arc::default());
    }
    // Held while asking, so that two downloads of a file ask once.
    let mut known = lock(&published.blanks);
    if let Some(known) = &*known {
        return Some(Arc::clone(known));
    }
    let found = match Beginning::of(answer) {
        Some(beginning) => beginning.blanks(published)?,
        None => {
            // The receiver asked for some other part first.
            let request = part(0, CHUNK as u64);
            let answer = Passed::read(published.kind, &request, fetch(published, &request)?)?;
            match Beginning::of(&answer) {
                Some(beginning) => beginning.blanks(published)?,
                None => Blanks::default(),
            }
        }
    };
    let found = Arc::new(found);
    *known = Some(Arc::clone(&found));
    Some(found)
}

/// The beginning of a file, and how to get at the rest.
struct Beginning<'a> {
    start: &'a [u8],
    size: Option<u64>,
    ranges: bool,
}

impl<'a> Beginning<'a> {
    /// None when `answer` has less of it than there is.
    fn of(answer: &'a Passed) -> Option<Self> {
        let Passed::Body {
            part,
            length,
            ranges,
            start,
            ..
        } = answer
        else {
            return None;
        };
        let size = match part {
            None => *length,
            Some(part) if part.from == 0 => part.of,
            Some(_) => return None,
        };
        let is_enough = start.len() == CHUNK || part.is_none() || size == Some(start.len() as u64);
        is_enough.then_some(Beginning {
            start,
            size,
            ranges: *ranges,
        })
    }

    fn blanks(self, published: &Published) -> Option<Blanks> {
        let mut read = |at: u64, length: usize| {
            if !self.ranges {
                return Ok(None);
            }
            // Not every server takes a range that goes past the end.
            let left = self.size.map_or(u64::MAX, |size| size.saturating_sub(at));
            match (length as u64).min(left) {
                0 => Ok(Some(Vec::new())),
                length => read_part(published, at, length),
            }
        };
        blanks::find(self.size, self.start.to_vec(), &mut read).ok()
    }
}

/// Up to `length` bytes of the file from `at`. None when the server only has
/// it from the beginning.
fn read_part(published: &Published, at: u64, length: u64) -> Result<Option<Vec<u8>>, Gone> {
    let request = part(at, length);
    let answer = fetch(published, &request).ok_or(Gone)?;
    match Passed::read(published.kind, &request, answer).ok_or(Gone)? {
        Passed::PastTheEnd(_) => Ok(Some(Vec::new())),
        Passed::Body { part: None, .. } => Ok(None),
        Passed::Body {
            mut start, rest, ..
        } => {
            let left = length.saturating_sub(start.len() as u64);
            rest.take(left).read_to_end(&mut start).map_err(|_| Gone)?;
            Ok(Some(start))
        }
    }
}

fn pass_on(
    mut connection: &TcpStream,
    published: &Published,
    request: &Request,
    answer: Passed,
    blanks: &Blanks,
) -> io::Result<()> {
    let mut head = String::new();
    let mut add = |name: &str, value: &str| head += &format!("{name}: {value}\r\n");
    add("Connection", "close");
    add("Cache-Control", "no-store");
    let (part, length, content_type, ranges, start, mut rest) = match answer {
        Passed::PastTheEnd(size) => {
            if let Some(size) = size {
                add("Content-Range", &format!("bytes */{size}"));
            }
            add("Content-Length", "0");
            let status = "HTTP/1.1 416 Range Not Satisfiable\r\n";
            return connection.write_all(format!("{status}{head}\r\n").as_bytes());
        }
        Passed::Body {
            part,
            length,
            content_type,
            ranges,
            start,
            rest,
        } => (part, length, content_type, ranges, start, rest),
    };
    let status = match part {
        Some(Part { from, to, of }) => {
            let of = of.map_or("*".to_owned(), |of| of.to_string());
            add("Content-Range", &format!("bytes {from}-{to}/{of}"));
            "206 Partial Content"
        }
        None => "200 OK",
    };
    let content_type = content_type.as_ref().unwrap_or(&published.content_type);
    // The handoff's own type is Linthra's; keep it to one header all the same.
    if !content_type.contains(['\r', '\n']) {
        add("Content-Type", content_type);
    }
    if ranges {
        add("Accept-Ranges", "bytes");
    }
    let chunked = length.is_none() && request.chunked_ok && !request.head_only;
    if let Some(length) = length {
        add("Content-Length", &length.to_string());
    } else if chunked {
        add("Transfer-Encoding", "chunked");
    }
    connection.write_all(format!("HTTP/1.1 {status}\r\n{head}\r\n").as_bytes())?;
    if request.head_only {
        return Ok(());
    }

    let mut buffer = start;
    let mut read = buffer.len();
    buffer.resize(CHUNK, 0);
    if read == 0 {
        read = rest.read(&mut buffer)?;
    }
    let mut at = part.map_or(0, |part| part.from);
    loop {
        blanks.apply(at, &mut buffer[..read]);
        at += read as u64;
        if chunked {
            write!(connection, "{read:x}\r\n")?;
        }
        connection.write_all(&buffer[..read])?;
        if chunked {
            connection.write_all(b"\r\n")?;
        }
        if read == 0 {
            return Ok(());
        }
        // An error leaves the body short of its announced length, or without
        // its last chunk: the receiver can tell it isn't the end.
        read = rest.read(&mut buffer)?;
    }
}

#[cfg(test)]
#[path = "relay_test.rs"]
mod tests;
