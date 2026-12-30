//! Subsonic requests and answers, for Dart: `SubsonicEndpoints`
//! (lib/core/sources/subsonic/) builds every URL here (see
//! `subsonic::request`), and `HttpSubsonicClient` and
//! `SubsonicFolderBrowserSource` send the requests and hand each body back
//! here to read (see `subsonic::response`).

use flutter_rust_bridge::frb;

use crate::api::playback_policy::ReplayGainValues;
use crate::subsonic::request::{self, Login};
use crate::subsonic::response::{self, Envelope, Outcome};
use crate::subsonic::verdict::{self, Call, Problem, Verdict};
use crate::subsonic::walk::{ErrorKind, Step, Walk};

/// Who sends a request: `password` for a server without token auth,
/// otherwise `token` and `salt`.
pub struct SubsonicLogin {
    pub username: String,
    pub token: String,
    pub salt: String,
    pub password: Option<String>,
}

/// One query parameter after the credentials. A name may repeat.
pub struct SubsonicParam {
    pub name: String,
    pub value: String,
}

/// `{base_url}/rest/{method}.view` with the credentials and `params` in its
/// query (see `subsonic::request::url`).
///
/// A panic gets an empty string: not a URL anything can be fetched from, and
/// nothing of the credentials in it.
#[frb(sync)]
pub fn subsonic_url(
    base_url: String,
    method: String,
    login: SubsonicLogin,
    params: Vec<SubsonicParam>,
) -> String {
    crate::ffi::fail_safe(
        || {
            let proof = match &login.password {
                Some(password) => Login::Password(password),
                None => Login::Token {
                    token: &login.token,
                    salt: &login.salt,
                },
            };
            let params: Vec<(&str, &str)> = params
                .iter()
                .map(|p| (p.name.as_str(), p.value.as_str()))
                .collect();
            request::url(&base_url, &method, &login.username, proof, &params)
        },
        String::new,
    )
}

/// The token for `password` and `salt`: `md5(password + salt)` in lowercase
/// hex. A panic gets an empty string, which no server accepts.
#[frb(sync)]
pub fn subsonic_token(password: String, salt: String) -> String {
    crate::ffi::fail_safe(|| request::token(&password, &salt), String::new)
}

/// What to read out of an answer, by the request it answers.
pub enum SubsonicRead {
    /// `ping`: the envelope only.
    Envelope,
    Artists,
    AlbumPage,
    AlbumSongs,
    StarredSongIds,
    Playlists,
    PlaylistSongIds,
    CreatedPlaylistId,
    StructuredLyrics,
    LegacyLyrics,
    MusicFolders,
    /// `getScanStatus`: `text` tells one state of the library from the next,
    /// none when the server is scanning or doesn't say.
    ScanStatus,
    Indexes,
    Directory,
}

/// The kind of call an answer is for (see `subsonic::verdict::Call`).
pub enum SubsonicCall {
    Plain,
    SongList,
    FormPost,
    FormPostLookup,
    Lyrics,
    Probe,
    Browse,
}

/// Why an answer can't be used (see `subsonic::verdict::Problem`).
pub enum SubsonicProblem {
    Unauthorized,
    NotSubsonic,
    ServerError,
    StreamUnavailable,
    UnsupportedResponse,
    PasswordRedirectRefused,
    PlaylistTooLong,
}

/// The envelope's verdict.
pub enum SubsonicOutcome {
    /// Not a `subsonic-response` envelope at all.
    NotSubsonic,
    /// A Subsonic error inside the answer; see `error_code`.
    Failed,
    Ok,
}

pub struct SubsonicArtist {
    pub id: String,
    pub name: String,
    pub album_count: i64,
    pub cover_art: Option<String>,
}

pub struct SubsonicAlbum {
    pub id: String,
    pub name: String,
    pub artist: Option<String>,
    pub song_count: i64,
    pub year: Option<i64>,
    /// As the server wrote it.
    pub created: Option<String>,
    pub cover_art: Option<String>,
}

pub struct SubsonicSong {
    pub id: String,
    pub title: String,
    pub album: Option<String>,
    pub album_id: Option<String>,
    pub artist: Option<String>,
    pub track: Option<i64>,
    pub duration_seconds: Option<i64>,
    /// As the server wrote it.
    pub created: Option<String>,
    pub cover_art: Option<String>,
    pub gain: ReplayGainValues,
}

/// A playlist, or a folder of the folder browser.
pub struct SubsonicNamed {
    pub id: String,
    pub name: String,
}

pub struct SubsonicLyricLine {
    pub text: String,
    /// None for an untimed line.
    pub start_ms: Option<i64>,
}

/// What an answer said. Only the fields the [SubsonicRead] asked for are
/// filled, and only when the answer can be used: `problem` is none.
pub struct SubsonicReply {
    /// Why the answer can't be used, if it can't.
    pub problem: Option<SubsonicProblem>,
    /// The HTTP status behind `problem`, when the status was the reason.
    pub problem_status: Option<u16>,
    pub outcome: SubsonicOutcome,
    pub error_code: Option<i64>,
    pub version: Option<String>,
    pub server_type: Option<String>,
    pub server_version: Option<String>,
    pub artists: Vec<SubsonicArtist>,
    pub albums: Vec<SubsonicAlbum>,
    /// Every entry of an album page, mappable or not: paging stops on it.
    pub entry_count: u32,
    pub songs: Vec<SubsonicSong>,
    pub ids: Vec<String>,
    /// Playlists, or the folder browser's folders.
    pub named: Vec<SubsonicNamed>,
    pub id: Option<String>,
    /// For a form-post lookup: whether the server takes form posts, none
    /// when it didn't say.
    pub form_posts: Option<bool>,
    pub lyrics: Option<Vec<SubsonicLyricLine>>,
    pub text: Option<String>,
}

impl SubsonicReply {
    fn of(envelope: &Envelope) -> Self {
        SubsonicReply {
            problem: None,
            problem_status: None,
            outcome: match envelope.outcome {
                Outcome::NotSubsonic => SubsonicOutcome::NotSubsonic,
                Outcome::Failed => SubsonicOutcome::Failed,
                Outcome::Ok => SubsonicOutcome::Ok,
            },
            error_code: envelope.error_code,
            version: envelope.version.clone(),
            server_type: envelope.server_type.clone(),
            server_version: envelope.server_version.clone(),
            artists: Vec::new(),
            albums: Vec::new(),
            entry_count: 0,
            songs: Vec::new(),
            ids: Vec::new(),
            named: Vec::new(),
            id: None,
            form_posts: None,
            lyrics: None,
            text: None,
        }
    }

    /// The safe answer when reading panicked: not something to trust.
    fn not_subsonic() -> Self {
        let mut reply = SubsonicReply::of(&response::envelope(None));
        reply.problem = Some(SubsonicProblem::NotSubsonic);
        reply
    }
}

/// Reads a Subsonic server's answer to a `call`: its HTTP `status` and
/// `body`, for `what`. `carries_password` is whether the request carried
/// the legacy password. An answer that can't be used comes back with its
/// `problem` and nothing read from it (see `subsonic::verdict`).
///
/// A panic while reading gets the safe answer: not a Subsonic answer, which
/// Dart reports as one it can't use, and nothing of it is kept.
///
/// Synchronous, as `jsonDecode` was where this ran before: the answer is
/// read in the order it arrived, and nothing waits on another thread.
#[frb(sync)]
pub fn read_subsonic(
    status: u16,
    carries_password: bool,
    call: SubsonicCall,
    body: Vec<u8>,
    what: SubsonicRead,
) -> SubsonicReply {
    crate::ffi::fail_safe(
        || read(status, carries_password, call, &body, what),
        SubsonicReply::not_subsonic,
    )
}

fn read(
    status: u16,
    carries_password: bool,
    call: SubsonicCall,
    body: &[u8],
    what: SubsonicRead,
) -> SubsonicReply {
    let mut slot = None;
    let envelope = response::read(body, &mut slot);
    let mut reply = SubsonicReply::of(&envelope);
    let root = match verdict::judge(call.into(), status, carries_password, &envelope) {
        Verdict::Read(root) => root,
        Verdict::Refused(refusal) => {
            reply.problem = Some(refusal.problem.into());
            reply.problem_status = refusal.status;
            return reply;
        }
        Verdict::Nothing => return reply,
        Verdict::FormPosts(answer) => {
            reply.form_posts = answer;
            return reply;
        }
    };
    match what {
        SubsonicRead::Envelope => {}
        SubsonicRead::Artists => {
            reply.artists = response::artists(root).into_iter().map(artist).collect()
        }
        SubsonicRead::AlbumPage => {
            let (albums, count) = response::album_page(root);
            reply.albums = albums.into_iter().map(album).collect();
            reply.entry_count = u32::try_from(count).unwrap_or(u32::MAX);
        }
        SubsonicRead::AlbumSongs => {
            reply.songs = response::album_songs(root).into_iter().map(song).collect()
        }
        SubsonicRead::StarredSongIds => reply.ids = response::starred_song_ids(root),
        SubsonicRead::Playlists => {
            reply.named = response::playlists(root)
                .into_iter()
                .map(|p| SubsonicNamed {
                    id: p.id,
                    name: p.name,
                })
                .collect();
        }
        SubsonicRead::PlaylistSongIds => reply.ids = response::playlist_song_ids(root),
        SubsonicRead::CreatedPlaylistId => reply.id = response::created_playlist_id(root),
        SubsonicRead::StructuredLyrics => {
            reply.lyrics = response::structured_lyrics(root).map(|lines| {
                lines
                    .into_iter()
                    .map(|l| SubsonicLyricLine {
                        text: l.text,
                        start_ms: l.start_ms,
                    })
                    .collect()
            });
        }
        SubsonicRead::LegacyLyrics => reply.text = response::legacy_lyrics(root),
        SubsonicRead::MusicFolders => {
            reply.named = response::music_folders(root)
                .into_iter()
                .map(named)
                .collect()
        }
        SubsonicRead::ScanStatus => reply.text = response::last_scan(root),
        SubsonicRead::Indexes => {
            reply.named = response::indexes(root).into_iter().map(named).collect()
        }
        SubsonicRead::Directory => {
            let (folders, songs) = response::directory(root);
            reply.named = folders.into_iter().map(named).collect();
            reply.songs = songs.into_iter().map(song).collect();
        }
    }
    reply
}

impl From<SubsonicCall> for Call {
    fn from(call: SubsonicCall) -> Self {
        match call {
            SubsonicCall::Plain => Call::Plain,
            SubsonicCall::SongList => Call::SongList,
            SubsonicCall::FormPost => Call::FormPost,
            SubsonicCall::FormPostLookup => Call::FormPostLookup,
            SubsonicCall::Lyrics => Call::Lyrics,
            SubsonicCall::Probe => Call::Probe,
            SubsonicCall::Browse => Call::Browse,
        }
    }
}

impl From<Problem> for SubsonicProblem {
    fn from(problem: Problem) -> Self {
        match problem {
            Problem::Unauthorized => SubsonicProblem::Unauthorized,
            Problem::NotSubsonic => SubsonicProblem::NotSubsonic,
            Problem::ServerError => SubsonicProblem::ServerError,
            Problem::StreamUnavailable => SubsonicProblem::StreamUnavailable,
            Problem::UnsupportedResponse => SubsonicProblem::UnsupportedResponse,
            Problem::PasswordRedirectRefused => SubsonicProblem::PasswordRedirectRefused,
            Problem::PlaylistTooLong => SubsonicProblem::PlaylistTooLong,
        }
    }
}

fn artist(a: response::Artist) -> SubsonicArtist {
    SubsonicArtist {
        id: a.id,
        name: a.name,
        album_count: a.album_count,
        cover_art: a.cover_art,
    }
}

fn album(a: response::Album) -> SubsonicAlbum {
    SubsonicAlbum {
        id: a.id,
        name: a.name,
        artist: a.artist,
        song_count: a.song_count,
        year: a.year,
        created: a.created,
        cover_art: a.cover_art,
    }
}

fn song(s: response::Song) -> SubsonicSong {
    SubsonicSong {
        id: s.id,
        title: s.title,
        album: s.album,
        album_id: s.album_id,
        artist: s.artist,
        track: s.track,
        duration_seconds: s.duration_seconds,
        created: s.created,
        cover_art: s.cover_art,
        gain: s.gain.into(),
    }
}

fn named(f: response::Folder) -> SubsonicNamed {
    SubsonicNamed {
        id: f.id,
        name: f.name,
    }
}

/// Why a request of the walk failed, as the Dart client reports it
/// (`SubsonicErrorKind`).
pub enum SubsonicFailureKind {
    InvalidUrl,
    NotReachable,
    CleartextBlocked,
    InsecureConnection,
    Unauthorized,
    NotSubsonic,
    ServerError,
    StreamUnavailable,
    UnsupportedResponse,
    Unexpected,
}

/// What the walk asks for next (see `subsonic::walk::Step`).
pub enum SubsonicWalkAction {
    /// The album list page at `offset`, `size` albums.
    ListPage,
    /// The songs of album `album_id`.
    ReadAlbum,
    /// A ping.
    Ping,
    /// Nothing until a request under way comes back.
    Wait,
    /// Hand the tracks read so far to the sync.
    DeliverBatch,
    /// End with the error album `album_id` failed with, or when that is empty,
    /// the last page or ping.
    Fail,
    /// Over: see `summary`.
    Done,
}

pub struct SubsonicWalkSummary {
    pub album_count: u32,
    pub missing_album_count: u32,
    pub failed_album_count: u32,
    pub track_count: u32,
    pub truncated: bool,
    pub listing_confirmed: bool,
    pub stopped: bool,
    /// Whether every album was read, so the rows the walk didn't see may go.
    pub is_complete: bool,
    /// Whether running the walk again soon could get further.
    pub worth_resuming: bool,
}

pub struct SubsonicWalkStep {
    pub action: SubsonicWalkAction,
    pub offset: u32,
    pub size: u32,
    pub album_id: String,
    /// Set on a retry: wait this long before the request.
    pub wait_ms: Option<u32>,
    /// For a batch: how many albums, and songs, are read with it, all in a
    /// row. None where a later walk couldn't go on from there.
    pub reached_albums: Option<u32>,
    pub reached_songs: Option<u32>,
    pub summary: Option<SubsonicWalkSummary>,
}

/// A Subsonic library walk in progress (see `subsonic::walk`). A panic ends
/// the walk on the last error.
#[frb(opaque)]
pub struct SubsonicWalk {
    walk: Walk,
    broke: bool,
}

impl SubsonicWalk {
    #[frb(sync)]
    pub fn new(
        page_size: u32,
        max_pages: u32,
        batch_size: u32,
        retry_ms: Vec<u32>,
        unanswered_retries: u32,
        after_albums: u32,
    ) -> SubsonicWalk {
        SubsonicWalk {
            walk: Walk::new(
                page_size,
                max_pages,
                u64::from(batch_size),
                retry_ms,
                unanswered_retries,
            )
            .after(u64::from(after_albums)),
            broke: false,
        }
    }

    #[frb(sync)]
    pub fn next(&mut self, alone: bool, now_ms: u64) -> SubsonicWalkStep {
        let SubsonicWalk { walk, broke } = self;
        let step = if *broke {
            Step::Fail { album: None }
        } else {
            crate::ffi::fail_safe(|| walk.next(alone, now_ms), || Step::Fail { album: None })
        };
        let mut out = walk_step(step);
        if let (SubsonicWalkAction::DeliverBatch, Some((albums, songs))) =
            (&out.action, self.walk.reached())
        {
            out.reached_albums = Some(count(albums));
            out.reached_songs = Some(count(songs));
        }
        out
    }

    #[frb(sync)]
    pub fn page_read(&mut self, album_ids: Vec<String>, entry_count: u32, took_ms: u32) {
        self.tell(|w| w.page_read(album_ids, u64::from(entry_count), took_ms));
    }

    #[frb(sync)]
    pub fn album_read(&mut self, album_id: String, song_count: u32, took_ms: u32) {
        self.tell(|w| w.album_read(&album_id, u64::from(song_count), took_ms));
    }

    #[frb(sync)]
    pub fn pinged(&mut self) {
        self.tell(Walk::pinged);
    }

    #[frb(sync)]
    pub fn batch_delivered(&mut self, keep_going: bool) {
        self.tell(|w| w.batch_delivered(keep_going));
    }

    /// The sync is over before the walk is.
    #[frb(sync)]
    pub fn stop(&mut self) {
        self.tell(Walk::stop);
    }

    /// `album_id` is empty for a page of the list or a ping.
    #[frb(sync)]
    pub fn failed(&mut self, album_id: String, kind: SubsonicFailureKind) {
        let album = (!album_id.is_empty()).then_some(album_id.as_str());
        self.tell(|w| w.failed(album, kind.into()));
    }

    fn tell(&mut self, f: impl FnOnce(&mut Walk)) {
        let walk = &mut self.walk;
        let told = crate::ffi::fail_safe(
            || {
                f(walk);
                true
            },
            || false,
        );
        self.broke |= !told;
    }
}

fn count(n: u64) -> u32 {
    u32::try_from(n).unwrap_or(u32::MAX)
}

fn walk_step(step: Step) -> SubsonicWalkStep {
    let mut out = SubsonicWalkStep {
        action: SubsonicWalkAction::Done,
        offset: 0,
        size: 0,
        album_id: String::new(),
        wait_ms: None,
        reached_albums: None,
        reached_songs: None,
        summary: None,
    };
    match step {
        Step::ListPage {
            offset,
            size,
            wait_ms,
        } => {
            out.action = SubsonicWalkAction::ListPage;
            out.offset = count(offset);
            out.size = size;
            out.wait_ms = wait_ms;
        }
        Step::ReadAlbum { id, wait_ms } => {
            out.action = SubsonicWalkAction::ReadAlbum;
            out.album_id = id;
            out.wait_ms = wait_ms;
        }
        Step::Ping { wait_ms } => {
            out.action = SubsonicWalkAction::Ping;
            out.wait_ms = wait_ms;
        }
        Step::DeliverBatch => out.action = SubsonicWalkAction::DeliverBatch,
        Step::Fail { album } => {
            out.action = SubsonicWalkAction::Fail;
            out.album_id = album.unwrap_or_default();
        }
        Step::Wait => out.action = SubsonicWalkAction::Wait,
        Step::Done(s) => {
            out.summary = Some(SubsonicWalkSummary {
                album_count: count(s.album_count),
                missing_album_count: count(s.missing_album_count),
                failed_album_count: count(s.failed_album_count),
                track_count: count(s.track_count),
                truncated: s.truncated,
                listing_confirmed: s.listing_confirmed,
                stopped: s.stopped,
                is_complete: s.is_complete(),
                worth_resuming: s.worth_resuming(),
            });
        }
    }
    out
}

impl From<SubsonicFailureKind> for ErrorKind {
    fn from(kind: SubsonicFailureKind) -> Self {
        match kind {
            SubsonicFailureKind::InvalidUrl => ErrorKind::InvalidUrl,
            SubsonicFailureKind::NotReachable => ErrorKind::NotReachable,
            SubsonicFailureKind::CleartextBlocked => ErrorKind::CleartextBlocked,
            SubsonicFailureKind::InsecureConnection => ErrorKind::InsecureConnection,
            SubsonicFailureKind::Unauthorized => ErrorKind::Unauthorized,
            SubsonicFailureKind::NotSubsonic => ErrorKind::NotSubsonic,
            SubsonicFailureKind::ServerError => ErrorKind::ServerError,
            SubsonicFailureKind::StreamUnavailable => ErrorKind::StreamUnavailable,
            SubsonicFailureKind::UnsupportedResponse => ErrorKind::UnsupportedResponse,
            SubsonicFailureKind::Unexpected => ErrorKind::Unexpected,
        }
    }
}

/// Whether a stream probe's answer can be played: no `problem`, or why not
/// (see `subsonic::verdict::stream`).
pub struct SubsonicStreamVerdict {
    pub problem: Option<SubsonicProblem>,
    pub problem_status: Option<u16>,
}

/// What a stream probe's `status` and `content_type` mean. A panic gets an
/// answer Linthra can't use, rather than a stream handed to the engine.
#[frb(sync)]
pub fn judge_subsonic_stream(status: u16, content_type: Option<String>) -> SubsonicStreamVerdict {
    let refusal = crate::ffi::fail_safe(
        || verdict::stream(status, content_type.as_deref()).err(),
        || {
            Some(verdict::Refusal {
                problem: Problem::UnsupportedResponse,
                status: None,
            })
        },
    );
    SubsonicStreamVerdict {
        problem: refusal.map(|r| r.problem.into()),
        problem_status: refusal.and_then(|r| r.status),
    }
}
