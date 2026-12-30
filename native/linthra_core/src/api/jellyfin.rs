//! Reading Jellyfin answers, for Dart: `HttpJellyfinClient` and
//! `JellyfinFolderBrowserSource` (lib/core/sources/jellyfin/) send the
//! requests and hand each body here (see `jellyfin::response`).

use flutter_rust_bridge::frb;

use crate::jellyfin::listing::{Listing, Step as ListingStep};
use crate::jellyfin::verdict::{self, Problem};
use crate::jellyfin::{message, request, response};
use crate::paging::Limits;

/// What to read out of an answer, by the request it answers.
pub enum JellyfinRead {
    ServerInfo,
    Auth,
    ItemPage,
    Playlists,
    PlaylistEntries,
    FavoriteIds,
    CreatedPlaylistId,
    /// The play session of a conversion the server agreed to, in `id`.
    Conversion,
    Lyrics,
    MediaFolders,
    Folder,
}

pub struct JellyfinServerInfo {
    pub name: String,
    pub version: String,
    pub id: Option<String>,
    pub product_name: Option<String>,
    pub operating_system: Option<String>,
}

pub struct JellyfinAuth {
    pub access_token: String,
    pub user_id: String,
    pub user_name: Option<String>,
    pub server_id: Option<String>,
}

pub struct JellyfinItem {
    pub id: String,
    pub name: String,
    pub album: Option<String>,
    pub album_id: Option<String>,
    pub album_artist: Option<String>,
    pub artists: Vec<String>,
    pub run_time_ticks: Option<i64>,
    pub index_number: Option<i64>,
    pub production_year: Option<i64>,
    /// As the server wrote it.
    pub date_created: Option<String>,
    pub child_count: Option<i64>,
    pub has_primary_image: bool,
    pub primary_image_tag: Option<String>,
    /// In dB.
    pub normalization_gain: Option<f64>,
}

/// A playlist, or a folder of the folder browser.
pub struct JellyfinNamed {
    pub id: String,
    pub name: String,
}

pub struct JellyfinPlaylistEntryRead {
    pub item_id: String,
    pub playlist_item_id: Option<String>,
}

pub struct JellyfinLyricLine {
    /// As sent, in UTF-16 code units (see [JellyfinReply::ids]).
    pub text: Vec<u16>,
    pub start_us: Option<i64>,
}

/// What an answer said. Only what the [JellyfinRead] asked for is filled.
pub struct JellyfinReply {
    /// Whether the body is a JSON object at all: a Jellyfin answer.
    pub is_object: bool,
    pub server_info: Option<JellyfinServerInfo>,
    pub auth: Option<JellyfinAuth>,
    /// An item page's usable items, or a folder's tracks.
    pub items: Vec<JellyfinItem>,
    /// Whether an item page's `Items` is a list.
    pub listed: bool,
    pub skipped: u32,
    pub received: u32,
    pub total: Option<i64>,
    /// For a whole set (playlists, a playlist's entries, favourites): whether
    /// the answer
    /// says what it holds.
    pub set_known: bool,
    /// Playlists, or the folder browser's folders.
    pub named: Vec<JellyfinNamed>,
    pub entries: Vec<JellyfinPlaylistEntryRead>,
    /// Favourites' ids, as sent. In UTF-16 code units, as every field that
    /// isn't trimmed: a string sent to Dart is decoded again there, which
    /// drops a byte order mark at its start, and an id that lost one is
    /// another id.
    pub ids: Vec<Vec<u16>>,
    /// A created playlist's or a play session's id, as sent, in UTF-16 code units.
    pub id: Option<Vec<u16>>,
    pub lyrics: Option<Vec<JellyfinLyricLine>>,
}

impl JellyfinReply {
    fn empty(is_object: bool) -> Self {
        JellyfinReply {
            is_object,
            server_info: None,
            auth: None,
            items: Vec::new(),
            listed: false,
            skipped: 0,
            received: 0,
            total: None,
            set_known: false,
            named: Vec::new(),
            entries: Vec::new(),
            ids: Vec::new(),
            id: None,
            lyrics: None,
        }
    }
}

/// Reads `body`, a Jellyfin server's answer, for `what`. A panic while
/// reading gets the safe answer: not a Jellyfin answer, which Dart reports as
/// one it can't use.
#[frb(sync)]
pub fn read_jellyfin(body: Vec<u8>, what: JellyfinRead) -> JellyfinReply {
    crate::ffi::fail_safe(|| read(&body, what), || JellyfinReply::empty(false))
}

fn read(body: &[u8], what: JellyfinRead) -> JellyfinReply {
    let mut slot = None;
    let Some(root) = response::object(body, &mut slot) else {
        return JellyfinReply::empty(false);
    };
    let mut reply = JellyfinReply::empty(true);
    match what {
        JellyfinRead::ServerInfo => {
            reply.server_info = response::server_info(root).map(|i| JellyfinServerInfo {
                name: i.name,
                version: i.version,
                id: i.id,
                product_name: i.product_name,
                operating_system: i.operating_system,
            });
        }
        JellyfinRead::Auth => {
            reply.auth = response::auth(root).map(|a| JellyfinAuth {
                access_token: a.access_token,
                user_id: a.user_id,
                user_name: a.user_name,
                server_id: a.server_id,
            });
        }
        JellyfinRead::ItemPage => {
            let page = response::item_page(root);
            reply.listed = page.listed;
            reply.items = page.items.into_iter().map(item).collect();
            reply.skipped = page.skipped;
            reply.received = page.received;
            reply.total = page.total;
        }
        JellyfinRead::Playlists => {
            if let Some(items) = response::set_items(root) {
                reply.set_known = true;
                reply.named = response::playlists(items).into_iter().map(named).collect();
            }
        }
        JellyfinRead::PlaylistEntries => {
            if let Some(items) = response::set_items(root) {
                reply.set_known = true;
                reply.entries = response::playlist_entries(items)
                    .into_iter()
                    .map(|(item_id, playlist_item_id)| JellyfinPlaylistEntryRead {
                        item_id,
                        playlist_item_id,
                    })
                    .collect();
            }
        }
        JellyfinRead::FavoriteIds => {
            if let Some(items) = response::set_items(root) {
                reply.set_known = true;
                reply.ids = response::favorite_ids(items)
                    .iter()
                    .map(|id| utf16(id))
                    .collect();
            }
        }
        JellyfinRead::CreatedPlaylistId => {
            reply.id = response::created_id(root).map(|id| utf16(&id))
        }
        JellyfinRead::Conversion => reply.id = response::conversion(root).map(|id| utf16(&id)),
        JellyfinRead::Lyrics => {
            reply.lyrics = response::lyrics(root).map(|lines| {
                lines
                    .into_iter()
                    .map(|l| JellyfinLyricLine {
                        text: utf16(&l.text),
                        start_us: l.start_us,
                    })
                    .collect()
            });
        }
        JellyfinRead::MediaFolders => {
            reply.named = response::media_folders(root)
                .into_iter()
                .map(named)
                .collect();
        }
        JellyfinRead::Folder => {
            let (folders, tracks) = response::folder(root);
            reply.named = folders.into_iter().map(named).collect();
            reply.items = tracks.into_iter().map(item).collect();
        }
    }
    reply
}

fn utf16(text: &str) -> Vec<u16> {
    text.encode_utf16().collect()
}

fn named((id, name): (String, String)) -> JellyfinNamed {
    JellyfinNamed { id, name }
}

fn item(i: response::Item) -> JellyfinItem {
    JellyfinItem {
        id: i.id,
        name: i.name,
        album: i.album,
        album_id: i.album_id,
        album_artist: i.album_artist,
        artists: i.artists,
        run_time_ticks: i.run_time_ticks,
        index_number: i.index_number,
        production_year: i.production_year,
        date_created: i.date_created,
        child_count: i.child_count,
        has_primary_image: i.has_primary_image,
        primary_image_tag: i.primary_image_tag,
        normalization_gain: i.normalization_gain,
    }
}

/// One query parameter of a Jellyfin URL, in order.
pub struct JellyfinParam {
    pub name: String,
    pub value: String,
}

/// A Jellyfin URL (see `jellyfin::request::url`). A panic gets an empty
/// string: not a URL anything can be fetched from.
#[frb(sync)]
pub fn jellyfin_url(
    base_url: String,
    segments: Vec<String>,
    params: Vec<JellyfinParam>,
    websocket: bool,
) -> String {
    crate::ffi::fail_safe(
        || {
            let segments: Vec<&str> = segments.iter().map(String::as_str).collect();
            let params: Vec<(&str, &str)> = params
                .iter()
                .map(|p| (p.name.as_str(), p.value.as_str()))
                .collect();
            request::url(&base_url, &segments, &params, websocket)
        },
        String::new,
    )
}

/// Jellyfin's `Authorization` header (see `jellyfin::request::auth_header`).
#[frb(sync)]
pub fn jellyfin_auth_header(
    client: String,
    version: String,
    device_id: String,
    token: Option<String>,
) -> String {
    crate::ffi::fail_safe(
        || request::auth_header(&client, &version, &device_id, token.as_deref()),
        String::new,
    )
}

/// Why a Jellyfin answer can't be used (see `jellyfin::verdict::Problem`).
pub enum JellyfinProblem {
    Unauthorized,
    NotJellyfin,
    ServerError,
    WebPage,
    NotAudioStream,
    StreamUnavailable,
    UnsupportedResponse,
    NotReachable,
}

/// The kind of call a status is for (see `jellyfin::verdict::Call`).
pub enum JellyfinCall {
    Plain,
    Lyrics,
    Browse,
}

/// What a status, or a stream probe, means: `problem` when the answer can't
/// be used, with the status behind it when that was the reason; otherwise
/// whether there is anything to read.
pub struct JellyfinVerdict {
    pub problem: Option<JellyfinProblem>,
    pub problem_status: Option<u16>,
    pub read: bool,
}

impl JellyfinVerdict {
    fn of(result: Result<bool, verdict::Refusal>) -> Self {
        match result {
            Ok(read) => JellyfinVerdict {
                problem: None,
                problem_status: None,
                read,
            },
            Err(r) => JellyfinVerdict {
                problem: Some(r.problem.into()),
                problem_status: r.status,
                read: false,
            },
        }
    }

    /// The safe answer when judging panicked: an answer Linthra can't use.
    fn unusable() -> Self {
        JellyfinVerdict::of(Err(verdict::Refusal {
            problem: Problem::UnsupportedResponse,
            status: None,
        }))
    }
}

/// What `status` means for `call`.
#[frb(sync)]
pub fn judge_jellyfin_status(call: JellyfinCall, status: u16) -> JellyfinVerdict {
    let call = match call {
        JellyfinCall::Plain => verdict::Call::Plain,
        JellyfinCall::Lyrics => verdict::Call::Lyrics,
        JellyfinCall::Browse => verdict::Call::Browse,
    };
    crate::ffi::fail_safe(
        || JellyfinVerdict::of(verdict::status(call, status)),
        JellyfinVerdict::unusable,
    )
}

/// Whether a stream probe's answer can be played.
#[frb(sync)]
pub fn judge_jellyfin_stream(status: u16, content_type: Option<String>) -> JellyfinVerdict {
    crate::ffi::fail_safe(
        || JellyfinVerdict::of(verdict::stream(status, content_type.as_deref()).map(|()| true)),
        JellyfinVerdict::unusable,
    )
}

/// What a listing asks for next (see `jellyfin::listing::Step`).
pub enum JellyfinListingAction {
    Fetch,
    Read,
    Fail,
    Done,
}

pub struct JellyfinListingStep {
    pub action: JellyfinListingAction,
    pub start: u32,
    pub limit: u32,
    pub attempt: u32,
    pub wait_ms: Option<u32>,
    /// For `Fail`.
    pub problem: Option<JellyfinProblem>,
    pub problem_status: Option<u16>,
    /// For `Done`.
    pub capped: bool,
    pub pages: u32,
    /// For a page read: which of its usable items to keep.
    pub keep: Vec<bool>,
    /// The same: whether what was read is to be handed over now, and where
    /// a later listing would go on from after that.
    pub batch_due: bool,
    pub position: u32,
    /// The same, once it is over: items moved meanwhile, so some may never
    /// have come.
    pub moved: bool,
}

/// An item listing in progress (see `jellyfin::listing`). A panic ends it
/// as an answer Linthra can't use.
#[frb(opaque)]
pub struct JellyfinListing(Listing);

impl JellyfinListing {
    #[frb(sync)]
    pub fn new(
        page_size: u32,
        max_pages: u32,
        attempts: u32,
        answered_attempts: u32,
        backoff_ms: u32,
        from: u32,
    ) -> Self {
        JellyfinListing(Listing::new(
            Limits {
                page_size,
                max_pages,
                attempts,
                answered_attempts,
                backoff_ms,
            },
            u64::from(from),
        ))
    }

    #[frb(sync)]
    pub fn start(&mut self) -> JellyfinListingStep {
        let l = &mut self.0;
        listing_step(
            crate::ffi::fail_safe(|| l.start(), listing_failed),
            Vec::new(),
        )
    }

    #[frb(sync)]
    pub fn transport_failed(&mut self) -> JellyfinListingStep {
        let l = &mut self.0;
        listing_step(
            crate::ffi::fail_safe(|| l.transport_failed(), listing_failed),
            Vec::new(),
        )
    }

    #[frb(sync)]
    pub fn answered(&mut self, status: u16) -> JellyfinListingStep {
        let l = &mut self.0;
        listing_step(
            crate::ffi::fail_safe(|| l.answered(status), listing_failed),
            Vec::new(),
        )
    }

    #[frb(sync)]
    pub fn page_read(
        &mut self,
        listed: bool,
        received: u32,
        total: Option<i64>,
        ids: Vec<String>,
        took_ms: u32,
    ) -> JellyfinListingStep {
        let l = &mut self.0;
        let (keep, step) = crate::ffi::fail_safe(
            || l.page_read(listed, u64::from(received), total, &ids, took_ms),
            || (Vec::new(), listing_failed()),
        );
        JellyfinListingStep {
            batch_due: l.batch_due(),
            position: u32::try_from(l.position()).unwrap_or(u32::MAX),
            moved: l.moved(),
            ..listing_step(step, keep)
        }
    }
}

fn listing_failed() -> ListingStep {
    ListingStep::Fail(verdict::Refusal {
        problem: Problem::UnsupportedResponse,
        status: None,
    })
}

fn listing_step(step: ListingStep, keep: Vec<bool>) -> JellyfinListingStep {
    let mut out = JellyfinListingStep {
        action: JellyfinListingAction::Read,
        start: 0,
        limit: 0,
        attempt: 0,
        wait_ms: None,
        problem: None,
        problem_status: None,
        capped: false,
        pages: 0,
        keep,
        batch_due: false,
        position: 0,
        moved: false,
    };
    match step {
        ListingStep::Fetch(page) => {
            out.action = JellyfinListingAction::Fetch;
            out.start = u32::try_from(page.start).unwrap_or(u32::MAX);
            out.limit = page.limit;
            out.attempt = page.attempt;
            out.wait_ms = page.wait_ms;
        }
        ListingStep::Read => {}
        ListingStep::Fail(r) => {
            out.action = JellyfinListingAction::Fail;
            out.problem = Some(r.problem.into());
            out.problem_status = r.status;
        }
        ListingStep::Done { capped, pages } => {
            out.action = JellyfinListingAction::Done;
            out.capped = capped;
            out.pages = pages;
        }
    }
    out
}

impl From<Problem> for JellyfinProblem {
    fn from(problem: Problem) -> Self {
        match problem {
            Problem::Unauthorized => JellyfinProblem::Unauthorized,
            Problem::NotJellyfin => JellyfinProblem::NotJellyfin,
            Problem::ServerError => JellyfinProblem::ServerError,
            Problem::WebPage => JellyfinProblem::WebPage,
            Problem::NotAudioStream => JellyfinProblem::NotAudioStream,
            Problem::StreamUnavailable => JellyfinProblem::StreamUnavailable,
            Problem::UnsupportedResponse => JellyfinProblem::UnsupportedResponse,
            Problem::NotReachable => JellyfinProblem::NotReachable,
        }
    }
}

/// A server version (see `jellyfin::message::version`).
pub struct JellyfinVersion {
    pub major: i64,
    pub minor: i64,
    pub patch: i64,
}

/// The first `major.minor(.patch)` in `raw`, or none.
#[frb(sync)]
pub fn parse_jellyfin_version(raw: String) -> Option<JellyfinVersion> {
    crate::ffi::fail_safe(
        || {
            message::version(&raw).map(|(major, minor, patch)| JellyfinVersion {
                major,
                minor,
                patch,
            })
        },
        || None,
    )
}

/// How well Linthra expects to work with a server version.
pub enum JellyfinSupport {
    Supported,
    NewerUntested,
    Untested,
    Unknown,
}

#[frb(sync)]
pub fn jellyfin_server_support(version: Option<String>) -> JellyfinSupport {
    let support = crate::ffi::fail_safe(
        || message::support(version.as_deref()),
        || message::Support::Unknown,
    );
    match support {
        message::Support::Supported => JellyfinSupport::Supported,
        message::Support::NewerUntested => JellyfinSupport::NewerUntested,
        message::Support::Untested => JellyfinSupport::Untested,
        message::Support::Unknown => JellyfinSupport::Unknown,
    }
}

/// What a control socket message asks (see `jellyfin::message::message`).
pub enum JellyfinMessageKind {
    Ignored,
    KeepAlive,
    Play,
    Pause,
    PlayPause,
    Stop,
    Next,
    Previous,
    Seek,
}

pub struct JellyfinMessage {
    pub kind: JellyfinMessageKind,
    /// For a keep-alive: how often to answer.
    pub keep_alive_every_secs: u32,
    /// For a seek: where to, in microseconds.
    pub seek_us: i64,
}

/// A control socket message. A panic reads as one to ignore.
#[frb(sync)]
pub fn read_jellyfin_message(raw: String) -> JellyfinMessage {
    let read = crate::ffi::fail_safe(|| message::message(&raw), || message::Message::Ignored);
    let mut out = JellyfinMessage {
        kind: JellyfinMessageKind::Ignored,
        keep_alive_every_secs: 0,
        seek_us: 0,
    };
    match read {
        message::Message::Ignored => {}
        message::Message::KeepAlive(timeout) => {
            out.kind = JellyfinMessageKind::KeepAlive;
            out.keep_alive_every_secs = message::keep_alive_every_secs(timeout);
        }
        message::Message::Command(command) => {
            out.kind = match command {
                message::Command::Play => JellyfinMessageKind::Play,
                message::Command::Pause => JellyfinMessageKind::Pause,
                message::Command::PlayPause => JellyfinMessageKind::PlayPause,
                message::Command::Stop => JellyfinMessageKind::Stop,
                message::Command::Next => JellyfinMessageKind::Next,
                message::Command::Previous => JellyfinMessageKind::Previous,
                message::Command::Seek(us) => {
                    out.seek_us = us;
                    JellyfinMessageKind::Seek
                }
            };
        }
    }
    out
}
