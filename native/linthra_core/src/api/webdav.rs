//! A WebDAV server for Dart: `RustWebDavClient`
//! (lib/core/sources/webdav/webdav_client.dart) asks it what is in a folder,
//! and has it look for songs (see `crate::webdav`).

use std::panic::{catch_unwind, AssertUnwindSafe};
use std::path::{Path, PathBuf};
use std::sync::Arc;
use std::time::Duration;

use flutter_rust_bridge::frb;

use crate::ffi::fail_safe;
use crate::frb_generated::StreamSink;
use crate::webdav::certificate::Certificate;
use crate::webdav::client::{Account, Client, Login, Problem};
use crate::webdav::folders::is_system;
use crate::webdav::index;
use crate::webdav::lyrics;
use crate::webdav::multistatus::Listing;
use crate::webdav::path::DavPath;
use crate::webdav::playlist;
use crate::webdav::running::{Running, Server};
use crate::webdav::scan::{Batch, Halt};
use crate::webdav::song::{self, Song};
use crate::webdav::stream::Hint;

/// Where a server is and how to sign in to it.
pub struct WebdavAccount {
    /// Scheme, host, port and path, without a slash at the end.
    pub address: String,
    /// Empty for a server that asks nobody who they are.
    pub username: String,
    pub password: String,
    /// Whether the user accepted that the password crosses the network as it
    /// is, for an `http` address.
    pub allow_cleartext: bool,
    /// The SHA-256 of the certificate the user chose to trust, in lowercase
    /// hex. No other is then accepted.
    pub pinned_certificate: Option<String>,
}

/// Why a server gave no answer (see `webdav::client::Problem`).
pub enum WebdavProblem {
    BadAddress,
    Unreachable,
    TimedOut,
    Insecure,
    CertificateChanged,
    Cleartext,
    LoginNeeded,
    LoginRefused,
    LoginUnsupported,
    Forbidden,
    Missing,
    NotWebdav,
    Redirected,
    ServerError,
    BadAnswer,
    /// The Rust core broke on this question, not the server or the network.
    Internal,
}

/// The certificate a connection was refused for, for the user to compare
/// with what their server shows. Its names are its own words.
pub struct WebdavCertificate {
    /// SHA-256 of the certificate, in lowercase hex.
    pub sha256: String,
    pub subject: Option<String>,
    pub issuer: Option<String>,
    /// Seconds since 1970.
    pub not_before: Option<i64>,
    pub not_after: Option<i64>,
}

pub struct WebdavFolder {
    /// Below the server's address, as `open_folder` takes it.
    pub path: String,
    /// What a person calls it.
    pub name: String,
}

/// A playlist file. What is in it is read only when asked for.
pub struct WebdavPlaylistFile {
    /// Below the server's address.
    pub path: String,
    pub name: String,
}

/// What is in a folder, or why that can't be said: `problem`.
pub struct WebdavAnswer {
    pub problem: Option<WebdavProblem>,
    /// The HTTP status, for [WebdavProblem::ServerError].
    pub status: Option<u16>,
    /// For [WebdavProblem::Insecure] and [WebdavProblem::CertificateChanged].
    pub certificate: Option<WebdavCertificate>,
    /// The folder's whole path as a person reads it, empty for the server's
    /// address itself.
    pub label: String,
    /// By name, without the ones a server keeps for itself.
    pub folders: Vec<WebdavFolder>,
    /// The songs directly in it, by file name. They have no length, and are
    /// called what their file and the folders above it are.
    pub songs: Vec<WebdavSong>,
    /// The playlists directly in it, by name.
    pub playlists: Vec<WebdavPlaylistFile>,
}

/// A server, with the connections it keeps open between questions.
#[frb(opaque)]
pub struct WebdavServer(Arc<Server>);

impl WebdavServer {
    #[frb(sync)]
    pub fn new(account: WebdavAccount) -> Self {
        let login = (!account.username.is_empty()).then(|| Login {
            username: account.username,
            password: account.password,
        });
        WebdavServer(Arc::new(Server::new(Account {
            address: account.address,
            login,
            allow_cleartext: account.allow_cleartext,
            pinned_certificate: account.pinned_certificate,
        })))
    }

    /// Sends what is in `folder` into `sink`, then closes it. `folder` is a
    /// path a listing gave, or empty for the server's address itself. `root`
    /// is where the music starts: folders above it name no artist.
    ///
    /// On a thread of its own, as `http_fetch` is: a NAS that has to wake its
    /// disks holds that thread and none the bridge's other calls need. If no
    /// thread can be had the stream closes with no answer, which Dart reads
    /// as the core breaking.
    pub fn open_folder(&self, folder: String, root: String, sink: StreamSink<WebdavAnswer>) {
        self.ask(folder, sink, move |client, folder| {
            let root = DavPath::parse(&root).ok_or(Problem::Missing)?;
            client
                .list(folder)
                .map(|listing| contents(&listing, folder, &root))
        });
    }

    /// Like `open_folder` without what is in it: whether the folder is still
    /// there and may still be seen.
    pub fn check_folder(&self, folder: String, sink: StreamSink<WebdavAnswer>) {
        self.ask(folder, sink, |client, folder| {
            client.check(folder).map(|()| WebdavAnswer::empty())
        });
    }

    fn ask(
        &self,
        folder: String,
        sink: StreamSink<WebdavAnswer>,
        question: impl FnOnce(&Client, &DavPath) -> Result<WebdavAnswer, Problem> + Send + 'static,
    ) {
        let server = Arc::clone(&self.0);
        let run = move || {
            let answer = guarded(|| {
                let folder = DavPath::parse(&folder).ok_or(Problem::Missing)?;
                question(server.client()?, &folder)
            });
            let _ = sink.add(answer);
        };
        let _ = std::thread::Builder::new()
            .name("linthra-webdav".to_owned())
            .spawn(run);
    }
}

/// Where the player finds a song, or why it can't: `problem`.
pub struct WebdavStream {
    pub problem: Option<WebdavProblem>,
    /// The HTTP status, for [WebdavProblem::ServerError].
    pub status: Option<u16>,
    /// An address on this device, for as long as the server isn't closed.
    pub url: Option<String>,
}

impl WebdavServer {
    /// Sends where the player finds the song at `path` into `sink`, then
    /// closes it, or with `to_keep` whoever saves it. `path` is what a song's
    /// `uri` holds. On a thread of its own, as `open_folder`.
    ///
    /// A song of `duration_ms` that plays is kept in `folder` as it comes, for
    /// connections slower than the file. With neither it still plays.
    pub fn open_song(
        &self,
        path: String,
        to_keep: bool,
        duration_ms: Option<i64>,
        folder: Option<String>,
        sink: StreamSink<WebdavStream>,
    ) {
        let hint = Hint {
            duration: duration_ms
                .and_then(|time| u64::try_from(time).ok())
                .map(Duration::from_millis),
            folder: folder.map(PathBuf::from),
        };
        let server = Arc::clone(&self.0);
        let run = move || {
            let _ = sink.add(stream(|| {
                let path = DavPath::parse(&path).ok_or(Problem::Missing)?;
                server.open_song(&path, to_keep, &hint)
            }));
        };
        let _ = std::thread::Builder::new()
            .name("linthra-webdav-song".to_owned())
            .spawn(run);
    }

    /// An address on this device where the cover at `path` is loaded from, for
    /// as long as the server isn't closed. Asks the server nothing yet.
    #[frb(sync)]
    pub fn cover_url(&self, path: String) -> Option<String> {
        let path = DavPath::parse(&path)?;
        self.0.cover_url(&path)
    }

    /// Says whether the player waits for sound. On a connection slower than
    /// the song it then gets the next of it once that is worth starting with.
    #[frb(sync)]
    pub fn playback(&self, waits_for_sound: bool) {
        self.0.playback(waits_for_sound);
    }

    /// Ends the songs that play and gives no more: the account was left.
    #[frb(sync)]
    pub fn close(&self) {
        self.0.close();
    }
}

fn stream(open: impl FnOnce() -> Result<Option<String>, Problem>) -> WebdavStream {
    let (problem, status, url) = match catch_unwind(AssertUnwindSafe(open)) {
        Ok(Ok(Some(url))) => (None, None, Some(url)),
        Ok(Err(problem)) => {
            let refused = WebdavAnswer::refused(problem);
            (refused.problem, refused.status, None)
        }
        Ok(Ok(None)) | Err(_) => (Some(WebdavProblem::Internal), None, None),
    };
    WebdavStream {
        problem,
        status,
        url,
    }
}

/// What the lyrics of a song say, or why that can't be told: `problem`.
pub struct WebdavLyrics {
    pub problem: Option<WebdavProblem>,
    /// The HTTP status, for [WebdavProblem::ServerError].
    pub status: Option<u16>,
    /// None when there are none, or for a `problem`.
    pub text: Option<String>,
}

impl WebdavServer {
    /// Sends what the file next to the song at `path`, called like it but for
    /// its `suffix`, says into `sink`, then closes it. On a thread of its
    /// own, as `open_folder`.
    pub fn read_lyrics(&self, path: String, suffix: String, sink: StreamSink<WebdavLyrics>) {
        let server = Arc::clone(&self.0);
        let run = move || {
            let _ = sink.add(found_lyrics(|| {
                let path = DavPath::parse(&path).ok_or(Problem::Missing)?;
                lyrics::read(&server, &path, &suffix)
            }));
        };
        let _ = std::thread::Builder::new()
            .name("linthra-webdav-lyrics".to_owned())
            .spawn(run);
    }
}

fn found_lyrics(read: impl FnOnce() -> Result<Option<String>, Problem>) -> WebdavLyrics {
    let (problem, status, text) = match catch_unwind(AssertUnwindSafe(read)) {
        Ok(Ok(text)) => (None, None, text),
        Ok(Err(problem)) => {
            let refused = WebdavAnswer::refused(problem);
            (refused.problem, refused.status, None)
        }
        Err(_) => (Some(WebdavProblem::Internal), None, None),
    };
    WebdavLyrics {
        problem,
        status,
        text,
    }
}

/// The songs a playlist lists, or why they can't be told: `problem`.
pub struct WebdavPlaylist {
    pub problem: Option<WebdavProblem>,
    /// The HTTP status, for [WebdavProblem::ServerError].
    pub status: Option<u16>,
    pub name: String,
    /// Uris of the library, in the playlist's order.
    pub songs: Vec<String>,
    /// How many of its songs the library doesn't have.
    pub missing: u32,
}

impl WebdavServer {
    /// Sends which of `songs` the playlist at `path` lists into
    /// `sink`, then closes it. `songs` are the uris the library has of this server,
    /// and `root` the music folder. On a thread of its own, as `open_folder`.
    pub fn read_playlist(
        &self,
        path: String,
        root: String,
        songs: Vec<String>,
        sink: StreamSink<WebdavPlaylist>,
    ) {
        let server = Arc::clone(&self.0);
        let run = move || {
            let _ = sink.add(listed(|| {
                let path = DavPath::parse(&path).ok_or(Problem::Missing)?;
                let root = DavPath::parse(&root).ok_or(Problem::Missing)?;
                let text = playlist::fetch(&server, &path)?;
                let address = &server.account().address;
                Ok(playlist::read(&path, &text, &songs, &root, address))
            }));
        };
        let _ = std::thread::Builder::new()
            .name("linthra-webdav-playlist".to_owned())
            .spawn(run);
    }
}

fn listed(read: impl FnOnce() -> Result<playlist::Playlist, Problem>) -> WebdavPlaylist {
    let (problem, status) = match catch_unwind(AssertUnwindSafe(read)) {
        Ok(Ok(playlist)) => {
            return WebdavPlaylist {
                problem: None,
                status: None,
                name: playlist.name,
                songs: playlist.songs,
                missing: u32::try_from(playlist.missing).unwrap_or(u32::MAX),
            }
        }
        Ok(Err(problem)) => {
            let refused = WebdavAnswer::refused(problem);
            (refused.problem, refused.status)
        }
        Err(_) => (Some(WebdavProblem::Internal), None),
    };
    WebdavPlaylist {
        problem,
        status,
        name: String::new(),
        songs: Vec::new(),
        missing: 0,
    }
}

/// A song a scan found (see `webdav::song::Song`).
pub struct WebdavSong {
    pub id: String,
    pub uri: String,
    pub title: String,
    pub artist: Option<String>,
    pub album: Option<String>,
    pub album_artist: Option<String>,
    pub track_number: Option<i64>,
    pub disc_number: Option<i64>,
    /// Zero until its tags are read.
    pub duration_micros: i64,
    /// When the file last changed, in seconds since 1970.
    pub modified: Option<i64>,
    /// See `webdav::cover::reference`.
    pub cover: Option<String>,
}

/// What a scan found since the last batch, or why it ended early.
pub struct WebdavBatch {
    /// The server gave no answer. The next scan goes on from here.
    pub problem: Option<WebdavProblem>,
    /// The HTTP status, for [WebdavProblem::ServerError].
    pub status: Option<u16>,
    /// What was found can't be kept on this device.
    pub device_failed: bool,
    /// It was told to stop, or another scan or a sign-out took over.
    pub stopped: bool,
    pub songs: Vec<WebdavSong>,
    /// Folders found and still to be read.
    pub folders_waiting: i64,
    /// Folders that couldn't be read. While there are any, a song that wasn't
    /// found may still be there.
    pub folders_unread: i64,
    /// Songs whose tags are still to be read. Each comes again once they are.
    pub songs_untagged: i64,
    /// Everything was read, and this is the last batch.
    pub finished: bool,
}

/// A scan of a folder for songs, a batch at a time.
#[frb(opaque)]
pub struct WebdavScan(Arc<Running>);

impl WebdavServer {
    /// A scan of `folder`, which keeps what it finds in `index_file` until
    /// it is done. `account_key` stands for the server and the account: a scan
    /// of another one starts from nothing.
    #[frb(sync)]
    pub fn scan(&self, folder: String, account_key: String, index_file: String) -> WebdavScan {
        WebdavScan(Arc::new(Running::new(
            Arc::clone(&self.0),
            folder,
            account_key,
            index_file,
        )))
    }
}

impl WebdavScan {
    /// Sends the next batch into `sink`, then closes it. Asked again only
    /// once that batch was saved. On a thread of its own, as `open_folder`.
    pub fn next(&self, sink: StreamSink<WebdavBatch>) {
        let scan = Arc::clone(&self.0);
        let run = move || {
            let batch = match catch_unwind(AssertUnwindSafe(|| scan.next())) {
                Ok(Ok(batch)) => WebdavBatch::found(batch),
                Ok(Err(halt)) => WebdavBatch::halted(halt),
                Err(_) => WebdavBatch {
                    problem: Some(WebdavProblem::Internal),
                    ..WebdavBatch::empty()
                },
            };
            let _ = sink.add(batch);
        };
        let _ = std::thread::Builder::new()
            .name("linthra-webdav-scan".to_owned())
            .spawn(run);
    }

    /// Ends the scan. What it found so far stays for the next one.
    #[frb(sync)]
    pub fn stop(&self) {
        self.0.control.stop();
    }

    /// What the player does: the scan makes room for a song that streams.
    #[frb(sync)]
    pub fn playback(&self, streaming: bool, waits_for_sound: bool) {
        self.0.control.playback(streaming, waits_for_sound);
    }
}

impl WebdavBatch {
    fn empty() -> Self {
        WebdavBatch {
            problem: None,
            status: None,
            device_failed: false,
            stopped: false,
            songs: Vec::new(),
            folders_waiting: 0,
            folders_unread: 0,
            songs_untagged: 0,
            finished: false,
        }
    }

    fn found(batch: Batch) -> Self {
        WebdavBatch {
            songs: batch.songs.into_iter().map(WebdavSong::from).collect(),
            folders_waiting: batch.waiting,
            folders_unread: batch.unread,
            songs_untagged: batch.untagged,
            finished: batch.finished,
            ..WebdavBatch::empty()
        }
    }

    fn halted(halt: Halt) -> Self {
        match halt {
            Halt::Server(problem) => {
                let refused = WebdavAnswer::refused(problem);
                WebdavBatch {
                    problem: refused.problem,
                    status: refused.status,
                    ..WebdavBatch::empty()
                }
            }
            Halt::Device => WebdavBatch {
                device_failed: true,
                ..WebdavBatch::empty()
            },
            Halt::Stopped => WebdavBatch {
                stopped: true,
                ..WebdavBatch::empty()
            },
        }
    }
}

impl From<Song> for WebdavSong {
    fn from(song: Song) -> Self {
        WebdavSong {
            id: song.id,
            uri: song.uri,
            title: song.title,
            artist: song.artist,
            album: song.album,
            album_artist: song.album_artist,
            track_number: song.track_number,
            disc_number: song.disc_number,
            duration_micros: song.duration_micros,
            modified: song.modified,
            cover: song.cover,
        }
    }
}

/// Empties the index scans keep in `index_file`, for a sign-out. A scan still
/// going ends. False when the file couldn't be.
pub fn webdav_forget(index_file: String) -> bool {
    fail_safe(|| index::forget(Path::new(&index_file)).is_ok(), || false)
}

/// The answer `question` gives, a refusal or a panic in it included.
fn guarded(question: impl FnOnce() -> Result<WebdavAnswer, Problem>) -> WebdavAnswer {
    match catch_unwind(AssertUnwindSafe(question)) {
        Ok(Ok(answer)) => answer,
        Ok(Err(problem)) => WebdavAnswer::refused(problem),
        Err(_) => WebdavAnswer {
            problem: Some(WebdavProblem::Internal),
            ..WebdavAnswer::empty()
        },
    }
}

fn contents(listing: &Listing, folder: &DavPath, root: &DavPath) -> WebdavAnswer {
    let mut folders: Vec<WebdavFolder> = listing
        .children
        .iter()
        .filter(|r| r.is_folder)
        .map(|r| WebdavFolder {
            path: folder.join(&r.path).as_str().to_owned(),
            name: r.path.name(),
        })
        .filter(|f| !is_system(&f.name))
        .collect();
    folders.sort_by_cached_key(|f| f.name.to_lowercase());
    let songs = song::next_to_each_other(listing, folder, root);
    WebdavAnswer {
        label: folder.label(),
        folders,
        songs: songs.into_iter().map(WebdavSong::from).collect(),
        playlists: playlist::in_folder(listing)
            .into_iter()
            .map(|file| WebdavPlaylistFile {
                path: folder.join(file).as_str().to_owned(),
                name: file.name(),
            })
            .collect(),
        ..WebdavAnswer::empty()
    }
}

impl WebdavAnswer {
    fn empty() -> Self {
        WebdavAnswer {
            problem: None,
            status: None,
            certificate: None,
            label: String::new(),
            folders: Vec::new(),
            songs: Vec::new(),
            playlists: Vec::new(),
        }
    }

    fn refused(problem: Problem) -> Self {
        let mut status = None;
        let mut shown = None;
        let problem = match problem {
            Problem::BadAddress => WebdavProblem::BadAddress,
            Problem::Unreachable => WebdavProblem::Unreachable,
            Problem::TimedOut => WebdavProblem::TimedOut,
            Problem::Insecure(certificate) => {
                shown = certificate;
                WebdavProblem::Insecure
            }
            Problem::CertificateChanged(certificate) => {
                shown = certificate;
                WebdavProblem::CertificateChanged
            }
            Problem::Cleartext => WebdavProblem::Cleartext,
            Problem::LoginNeeded => WebdavProblem::LoginNeeded,
            Problem::LoginRefused => WebdavProblem::LoginRefused,
            Problem::LoginUnsupported => WebdavProblem::LoginUnsupported,
            Problem::Forbidden => WebdavProblem::Forbidden,
            Problem::Missing => WebdavProblem::Missing,
            Problem::NotWebdav => WebdavProblem::NotWebdav,
            Problem::Redirected => WebdavProblem::Redirected,
            Problem::ServerError(code) => {
                status = Some(code);
                WebdavProblem::ServerError
            }
            Problem::BadAnswer => WebdavProblem::BadAnswer,
        };
        WebdavAnswer {
            problem: Some(problem),
            status,
            certificate: shown.map(certificate),
            ..WebdavAnswer::empty()
        }
    }
}

fn certificate(shown: Certificate) -> WebdavCertificate {
    WebdavCertificate {
        sha256: shown.sha256,
        subject: shown.subject,
        issuer: shown.issuer,
        not_before: shown.not_before,
        not_after: shown.not_after,
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::webdav::multistatus::Resource;

    fn resource(name: &str, is_folder: bool, content_type: Option<&str>) -> Resource {
        Resource {
            path: DavPath::parse(name).expect("a name"),
            is_folder,
            content_type: content_type.map(str::to_owned),
            ..Resource::default()
        }
    }

    #[test]
    fn a_folder_shows_what_a_person_would_look_for() {
        let listing = Listing {
            is_folder: true,
            itself: None,
            unreadable: 0,
            children: vec![
                resource("b%20side", true, None),
                resource("%40eaDir", true, None),
                resource("A", true, None),
                resource("Song.FLAC", false, Some("application/octet-stream")),
                resource("untitled", false, Some("audio/mpeg")),
                resource("cover.jpg", false, Some("image/jpeg")),
                // A folder with a name like a song's.
                resource("live.mp3", true, None),
            ],
        };
        let answer = contents(
            &listing,
            &DavPath::parse("Music").expect("a path"),
            &DavPath::default(),
        );
        let shown: Vec<(&str, &str)> = answer
            .folders
            .iter()
            .map(|f| (f.name.as_str(), f.path.as_str()))
            .collect();
        assert_eq!(
            shown,
            [
                ("A", "Music/A"),
                ("b side", "Music/b%20side"),
                ("live.mp3", "Music/live.mp3")
            ]
        );
        assert_eq!(answer.songs.len(), 2);
    }

    #[test]
    fn a_panic_is_told_apart_from_a_bad_server() {
        let answer = guarded(|| panic!("injected"));
        assert!(matches!(answer.problem, Some(WebdavProblem::Internal)));
        let answer = guarded(|| Err(Problem::ServerError(503)));
        assert_eq!(answer.status, Some(503));
    }
}
