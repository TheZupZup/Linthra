//! Plex requests and answers, for Dart: `HttpPlexClient` and
//! `HttpPlexTvClient` (lib/core/sources/plex/) send the requests written
//! here (see `plex::request`) and hand each body here to read (see
//! `plex::response`).
//!
//! Plex's text fields are kept as sent, not trimmed, so they cross to Dart as
//! UTF-16 code units: a string sent to Dart is decoded again there, which
//! drops a byte order mark at its start, and an id that lost one is another
//! id.

use flutter_rust_bridge::frb;

use crate::paging::{Limits, Next, Page, Pages};
use crate::plex::response::{self, LyricBody};
use crate::plex::{request, sign_in};

fn utf16(text: &str) -> Vec<u16> {
    text.encode_utf16().collect()
}

fn opt16(text: Option<String>) -> Option<Vec<u16>> {
    text.map(|t| utf16(&t))
}

pub struct PlexDirectoryRead {
    pub key: Vec<u16>,
    pub title: Vec<u16>,
    pub kind: Option<Vec<u16>>,
    pub uuid: Option<Vec<u16>>,
    pub changed_at: Option<i64>,
}

pub struct PlexPartRead {
    pub key: Vec<u16>,
    pub container: Option<Vec<u16>>,
    pub duration: Option<i64>,
    pub size: Option<i64>,
}

pub struct PlexMediaRead {
    pub container: Option<Vec<u16>>,
    pub parts: Vec<PlexPartRead>,
}

pub struct PlexMetadataRead {
    pub rating_key: Vec<u16>,
    pub kind: Option<Vec<u16>>,
    pub title: Option<Vec<u16>>,
    pub parent_rating_key: Option<Vec<u16>>,
    pub grandparent_rating_key: Option<Vec<u16>>,
    pub parent_title: Option<Vec<u16>>,
    pub grandparent_title: Option<Vec<u16>>,
    pub original_title: Option<Vec<u16>>,
    pub thumb: Option<Vec<u16>>,
    pub parent_thumb: Option<Vec<u16>>,
    pub duration: Option<i64>,
    pub index: Option<i64>,
    pub year: Option<i64>,
    pub leaf_count: Option<i64>,
    pub media: Vec<PlexMediaRead>,
}

pub struct PlexContainerRead {
    pub size: Option<i64>,
    pub total_size: Option<i64>,
    pub offset: Option<i64>,
    pub directories: Vec<PlexDirectoryRead>,
    pub metadata: Vec<PlexMetadataRead>,
}

/// A body read as a `MediaContainer`, or none when it isn't one (not JSON,
/// not an object, no envelope): not a Plex answer. A panic reads as none.
#[frb(sync)]
pub fn read_plex_container(body: Vec<u8>) -> Option<PlexContainerRead> {
    crate::ffi::fail_safe(|| container(&body), || None)
}

/// [read_plex_container] on one of Rust's threads, for a large page that
/// would hold up the UI.
pub fn read_plex_container_in_background(body: Vec<u8>) -> Option<PlexContainerRead> {
    read_plex_container(body)
}

fn container(body: &[u8]) -> Option<PlexContainerRead> {
    let root = response::parse(body)?;
    let c = response::container(&root)?;
    Some(PlexContainerRead {
        size: c.size,
        total_size: c.total_size,
        offset: c.offset,
        directories: c
            .directories
            .into_iter()
            .map(|d| PlexDirectoryRead {
                key: utf16(&d.key),
                title: utf16(&d.title),
                kind: opt16(d.kind),
                uuid: opt16(d.uuid),
                changed_at: d.changed_at,
            })
            .collect(),
        metadata: c
            .metadata
            .into_iter()
            .map(|m| PlexMetadataRead {
                rating_key: utf16(&m.rating_key),
                kind: opt16(m.kind),
                title: opt16(m.title),
                parent_rating_key: opt16(m.parent_rating_key),
                grandparent_rating_key: opt16(m.grandparent_rating_key),
                parent_title: opt16(m.parent_title),
                grandparent_title: opt16(m.grandparent_title),
                original_title: opt16(m.original_title),
                thumb: opt16(m.thumb),
                parent_thumb: opt16(m.parent_thumb),
                duration: m.duration,
                index: m.index,
                year: m.year,
                leaf_count: m.leaf_count,
                media: m
                    .media
                    .into_iter()
                    .map(|media| PlexMediaRead {
                        container: opt16(media.container),
                        parts: media
                            .parts
                            .into_iter()
                            .map(|p| PlexPartRead {
                                key: utf16(&p.key),
                                container: opt16(p.container),
                                duration: p.duration,
                                size: p.size,
                            })
                            .collect(),
                    })
                    .collect(),
            })
            .collect(),
    })
}

/// What else can be read out of a Plex or plex.tv answer.
pub enum PlexRead {
    Identity,
    LyricStream,
    /// Whether the server agrees to convert a song.
    Conversion,
    Pin,
    AuthToken,
    Resources,
    HomeUsers,
}

pub struct PlexConnectionRead {
    pub uri: Vec<u16>,
    pub local: bool,
    pub relay: bool,
    pub protocol: Option<Vec<u16>>,
}

pub struct PlexResourceRead {
    pub name: Vec<u16>,
    pub client_identifier: Vec<u16>,
    pub provides: Vec<u16>,
    pub access_token: Option<Vec<u16>>,
    pub owned: bool,
    pub product_version: Option<Vec<u16>>,
    pub connections: Vec<PlexConnectionRead>,
}

pub struct PlexHomeUserRead {
    pub uuid: Vec<u16>,
    pub id: Option<i64>,
    pub title: Vec<u16>,
    pub admin: bool,
    pub restricted: bool,
    pub protected: bool,
}

/// What an answer said. Only what the [PlexRead] asked for is filled.
pub struct PlexReply {
    /// Whether the body is JSON at all.
    pub is_json: bool,
    /// Whether it is a JSON object.
    pub is_object: bool,
    /// The machine identifier, and the version.
    pub machine_identifier: Option<Vec<u16>>,
    pub version: Option<Vec<u16>>,
    /// A lyric stream's key and format.
    pub stream_key: Option<Vec<u16>>,
    pub stream_format: Option<Vec<u16>>,
    pub converts: bool,
    /// A PIN: its id, code and lifetime.
    pub pin_id: Option<i64>,
    pub pin_code: Option<Vec<u16>>,
    pub pin_expires_in: Option<i64>,
    pub auth_token: Option<Vec<u16>>,
    /// None when the answer has no list of them.
    pub resources: Option<Vec<PlexResourceRead>>,
    pub home_users: Option<Vec<PlexHomeUserRead>>,
}

#[frb(sync)]
pub fn read_plex(body: Vec<u8>, what: PlexRead) -> PlexReply {
    let mut reply = PlexReply {
        is_json: false,
        is_object: false,
        machine_identifier: None,
        version: None,
        stream_key: None,
        stream_format: None,
        converts: false,
        pin_id: None,
        pin_code: None,
        pin_expires_in: None,
        auth_token: None,
        resources: None,
        home_users: None,
    };
    let Some(root) = crate::ffi::fail_safe(|| response::parse(&body), || None) else {
        return reply;
    };
    reply.is_json = true;
    reply.is_object = root.is_object();
    crate::ffi::fail_safe(
        || fill(&mut reply, &root, what),
        // A panic leaves the reply with nothing read: an answer the client
        // can't use.
        || (),
    );
    reply
}

fn fill(reply: &mut PlexReply, root: &crate::subsonic::json::Value, what: PlexRead) {
    match what {
        PlexRead::Identity => {
            if let Some((id, version)) = response::identity(root) {
                reply.machine_identifier = Some(utf16(&id));
                reply.version = opt16(version);
            }
        }
        PlexRead::LyricStream => {
            if let Some((key, format)) = response::lyric_stream(root) {
                reply.stream_key = Some(utf16(&key));
                reply.stream_format = opt16(format);
            }
        }
        PlexRead::Conversion => reply.converts = response::converts(root),
        PlexRead::Pin => {
            if let Some((id, code, expires_in)) = response::pin(root) {
                reply.pin_id = Some(id);
                reply.pin_code = Some(utf16(&code));
                reply.pin_expires_in = expires_in;
            }
        }
        PlexRead::AuthToken => reply.auth_token = opt16(response::auth_token(root)),
        PlexRead::Resources => {
            reply.resources = response::resources(root).map(|resources| {
                resources
                    .into_iter()
                    .map(|r| PlexResourceRead {
                        name: utf16(&r.name),
                        client_identifier: utf16(&r.client_identifier),
                        provides: utf16(&r.provides),
                        access_token: opt16(r.access_token),
                        owned: r.owned,
                        product_version: opt16(r.product_version),
                        connections: r
                            .connections
                            .into_iter()
                            .map(|c| PlexConnectionRead {
                                uri: utf16(&c.uri),
                                local: c.local,
                                relay: c.relay,
                                protocol: opt16(c.protocol),
                            })
                            .collect(),
                    })
                    .collect()
            });
        }
        PlexRead::HomeUsers => {
            reply.home_users = response::home_users(root).map(|users| {
                users
                    .into_iter()
                    .map(|u| PlexHomeUserRead {
                        uuid: utf16(&u.uuid),
                        id: u.id,
                        title: utf16(&u.title),
                        admin: u.admin,
                        restricted: u.restricted,
                        protected: u.protected,
                    })
                    .collect()
            });
        }
    }
}

/// What a lyric stream's body is (see `plex::response::LyricBody`).
pub enum PlexLyricKind {
    Timed,
    Plain,
    Empty,
    Lrc,
    Txt,
}

pub struct PlexLyricLine {
    pub text: Vec<u16>,
    pub start_ms: i64,
}

pub struct PlexLyrics {
    pub kind: PlexLyricKind,
    /// For `Timed`.
    pub lines: Vec<PlexLyricLine>,
    /// For `Plain`: the lines joined, to read as plain text.
    pub text: Vec<u16>,
}

/// A lyric stream's body, its format as the track's metadata gave it. A
/// panic reads as no lyrics.
#[frb(sync)]
pub fn read_plex_lyrics(body: Vec<u8>, format: Option<String>) -> PlexLyrics {
    let read = crate::ffi::fail_safe(
        || response::lyric_body(&body, format.as_deref()),
        || LyricBody::Empty,
    );
    let mut out = PlexLyrics {
        kind: PlexLyricKind::Empty,
        lines: Vec::new(),
        text: Vec::new(),
    };
    match read {
        LyricBody::Timed(lines) => {
            out.kind = PlexLyricKind::Timed;
            out.lines = lines
                .into_iter()
                .map(|(text, start_ms)| PlexLyricLine {
                    text: utf16(&text),
                    start_ms,
                })
                .collect();
        }
        LyricBody::Plain(text) => {
            out.kind = PlexLyricKind::Plain;
            out.text = utf16(&text);
        }
        LyricBody::Empty => {}
        LyricBody::Lrc => out.kind = PlexLyricKind::Lrc,
        LyricBody::Txt => out.kind = PlexLyricKind::Txt,
    }
    out
}

/// What a section listing asks for next.
pub enum PlexListingAction {
    /// The page at `start`, `size` items, after `wait_ms` when it is set.
    Fetch,
    Done,
    /// Cut short of the server's own total.
    Short,
    /// The last failure stands.
    Fail,
}

pub struct PlexListingStep {
    pub action: PlexListingAction,
    pub start: u32,
    pub size: u32,
    pub wait_ms: Option<u32>,
    /// Done at the cap: there may be more.
    pub capped: bool,
    /// For a page read: which of its items to keep.
    pub keep: Vec<bool>,
    /// The same: whether what was read is to be handed over now, and where
    /// a later listing would go on from after that.
    pub batch_due: bool,
    pub position: u32,
    /// The same, once it is over: items moved meanwhile, so some may never
    /// have come.
    pub moved: bool,
}

/// A section listing in progress, paged and retried as Jellyfin's is
/// (`crate::paging`). A panic ends it as one cut short.
#[frb(opaque)]
pub struct PlexListing(Pages);

impl PlexListing {
    #[frb(sync)]
    pub fn new(
        page_size: u32,
        max_pages: u32,
        attempts: u32,
        answered_attempts: u32,
        backoff_ms: u32,
        from: u32,
    ) -> Self {
        PlexListing(Pages::new(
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
    pub fn start(&mut self) -> PlexListingStep {
        self.next(Vec::new())
    }

    /// The page failed in passing.
    #[frb(sync)]
    pub fn lost(&mut self) -> PlexListingStep {
        let pages = &mut self.0;
        match crate::ffi::fail_safe(|| pages.lost(), || None) {
            Some(page) => fetch(page, Vec::new()),
            None => ended(PlexListingAction::Fail, Vec::new()),
        }
    }

    /// A page read: how many entries it had (its `size`, or its items when
    /// it gave none), its `totalSize`, its items' rating keys, and how long
    /// it took to come.
    #[frb(sync)]
    pub fn page_read(
        &mut self,
        received: i64,
        total: Option<i64>,
        ids: Vec<String>,
        took_ms: u32,
    ) -> PlexListingStep {
        let pages = &mut self.0;
        let (keep, next) = crate::ffi::fail_safe(
            || pages.read(received, total, &ids, took_ms),
            || (Vec::new(), Next::Short),
        );
        let batch_due = pages.batch_due();
        let position = u32::try_from(pages.position()).unwrap_or(u32::MAX);
        let moved = pages.moved();
        let step = match next {
            Next::Fetch(_) => self.next(keep),
            Next::Done => ended(PlexListingAction::Done, keep),
            Next::Short => ended(PlexListingAction::Short, keep),
        };
        PlexListingStep {
            batch_due,
            position,
            moved,
            ..step
        }
    }

    fn next(&mut self, keep: Vec<bool>) -> PlexListingStep {
        match self.0.ask() {
            Some(page) => fetch(page, keep),
            None => PlexListingStep {
                capped: true,
                ..ended(PlexListingAction::Done, keep)
            },
        }
    }
}

fn fetch(page: Page, keep: Vec<bool>) -> PlexListingStep {
    PlexListingStep {
        action: PlexListingAction::Fetch,
        start: u32::try_from(page.start).unwrap_or(u32::MAX),
        size: page.limit,
        wait_ms: page.wait_ms,
        capped: false,
        keep,
        batch_due: false,
        position: 0,
        moved: false,
    }
}

fn ended(action: PlexListingAction, keep: Vec<bool>) -> PlexListingStep {
    PlexListingStep {
        action,
        start: 0,
        size: 0,
        wait_ms: None,
        capped: false,
        keep,
        batch_due: false,
        position: 0,
        moved: false,
    }
}

/// A path on the server, joined to its address in Dart, and the query to
/// ask it with.
pub struct PlexAddress {
    pub path: String,
    pub query: String,
}

/// A section's items, a page of them when `start` and `size` are given (see
/// `plex::request::section_items`). A panic gets an empty address.
#[frb(sync)]
pub fn plex_section_items(
    section_key: String,
    item_type: i64,
    start: Option<i64>,
    size: Option<i64>,
) -> PlexAddress {
    crate::ffi::fail_safe(
        || {
            let (path, query) = request::section_items(&section_key, item_type, start, size);
            PlexAddress { path, query }
        },
        || PlexAddress {
            path: String::new(),
            query: String::new(),
        },
    )
}

/// One item's path. A panic gets an empty one.
#[frb(sync)]
pub fn plex_metadata_path(rating_key: String) -> String {
    crate::ffi::fail_safe(|| request::metadata(&rating_key), String::new)
}

/// The query of a playback report. A panic gets an empty one.
#[frb(sync)]
pub fn plex_timeline_query(
    rating_key: String,
    state: String,
    time_ms: i64,
    duration_ms: Option<i64>,
) -> String {
    crate::ffi::fail_safe(
        || request::timeline(&rating_key, &state, time_ms, duration_ms),
        String::new,
    )
}

/// A cover sized by the server's photo transcoder, or none for the cover as
/// it is (see `plex::request::cover_art`). A panic gets the cover as it is.
#[frb(sync)]
pub fn plex_cover_art(thumb_path: String, size: Option<i64>) -> Option<PlexAddress> {
    crate::ffi::fail_safe(
        || request::cover_art(&thumb_path, size).map(|(path, query)| PlexAddress { path, query }),
        || None,
    )
}

/// Where a song converted down to `max_kbps` is asked for (see
/// `plex::request::Conversion`).
pub struct PlexConversion {
    pub decision_path: String,
    pub start_path: String,
    pub index_path: String,
    pub query: String,
}

/// None on a panic: the original is played.
#[frb(sync)]
pub fn plex_conversion(
    rating_key: String,
    session: String,
    client_identifier: String,
    product: String,
    max_kbps: u32,
) -> Option<PlexConversion> {
    crate::ffi::fail_safe(
        || {
            let c = request::conversion(
                &rating_key,
                &session,
                &client_identifier,
                &product,
                max_kbps,
            );
            Some(PlexConversion {
                decision_path: c.decision,
                start_path: c.start,
                index_path: c.index,
                query: c.query,
            })
        },
        || None,
    )
}

/// A part's query asking for the file as a download; `query` none when the
/// part's URL has no `?`. A panic gets the download parameter alone.
#[frb(sync)]
pub fn plex_download_query(query: Option<String>) -> String {
    crate::ffi::fail_safe(
        || request::download(query.as_deref()),
        || "download=1".to_string(),
    )
}

/// `query` with `token` as its one `X-Plex-Token` (see
/// `plex::request::with_token`). A panic gets an empty query: a URL without
/// the token, which the server refuses.
#[frb(sync)]
pub fn plex_with_token(query: String, token: String) -> String {
    crate::ffi::fail_safe(|| request::with_token(&query, &token), String::new)
}

/// `text` with every token in it redacted, as UTF-16 code units so a
/// leading byte order mark stays. A panic gets the whole text redacted.
#[frb(sync)]
pub fn plex_redact_token(text: String) -> Vec<u16> {
    crate::ffi::fail_safe(
        || utf16(&request::redact_token(&text)),
        || utf16("<redacted>"),
    )
}

/// plex.tv: the path switching to a home user. A panic gets an empty one.
#[frb(sync)]
pub fn plex_tv_switch_user(uuid: String, pin: Option<String>) -> String {
    crate::ffi::fail_safe(
        || request::tv_switch_user(&uuid, pin.as_deref()),
        String::new,
    )
}

/// plex.tv's sign-in page: the parameters it reads from the fragment. A
/// panic gets none.
#[frb(sync)]
pub fn plex_tv_auth_app(client_identifier: String, code: String, product: String) -> String {
    crate::ffi::fail_safe(
        || request::tv_auth_app(&client_identifier, &code, &product),
        String::new,
    )
}

/// Which request an HTTP status answered (see `plex::request::Call`).
pub enum PlexCall {
    Server,
    Lyric,
    Tv,
    TvPin,
}

/// What an HTTP status means (see `plex::request::Status`).
pub enum PlexStatus {
    Ok,
    Missing,
    Unauthorized,
    NotFound,
    ServerError,
    NotPlex,
    SignInRejected,
    SignInExpired,
    PlexTvError,
    PlexTvUnexpected,
}

/// What `code` means for `call`. A panic reads as an answer the client
/// can't use.
#[frb(sync)]
pub fn plex_status(call: PlexCall, code: i64) -> PlexStatus {
    let (call, unusable) = match call {
        PlexCall::Server => (request::Call::Server, PlexStatus::NotPlex),
        PlexCall::Lyric => (request::Call::Lyric, PlexStatus::NotPlex),
        PlexCall::Tv => (request::Call::Tv, PlexStatus::PlexTvUnexpected),
        PlexCall::TvPin => (request::Call::TvPin, PlexStatus::PlexTvUnexpected),
    };
    crate::ffi::fail_safe(
        || match request::status(call, code) {
            request::Status::Ok => PlexStatus::Ok,
            request::Status::Missing => PlexStatus::Missing,
            request::Status::Unauthorized => PlexStatus::Unauthorized,
            request::Status::NotFound => PlexStatus::NotFound,
            request::Status::ServerError => PlexStatus::ServerError,
            request::Status::NotPlex => PlexStatus::NotPlex,
            request::Status::SignInRejected => PlexStatus::SignInRejected,
            request::Status::SignInExpired => PlexStatus::SignInExpired,
            request::Status::PlexTvError => PlexStatus::PlexTvError,
            request::Status::PlexTvUnexpected => PlexStatus::PlexTvUnexpected,
        },
        || unusable,
    )
}

/// Whether a device's `provides` list names `server`. A panic reads as
/// not a server.
#[frb(sync)]
pub fn plex_provides_server(provides: String) -> bool {
    crate::ffi::fail_safe(|| sign_in::provides_server(&provides), || false)
}

/// The servers among the account's devices, owned first: indexes into
/// `provides` and `owned`, one entry per device (see
/// `plex::sign_in::server_order`). A panic lists every device as it came.
#[frb(sync)]
pub fn plex_server_order(provides: Vec<String>, owned: Vec<bool>) -> Vec<u32> {
    let count = provides.len();
    let order = crate::ffi::fail_safe(
        || {
            let devices: Vec<(&str, bool)> = provides
                .iter()
                .map(String::as_str)
                .zip(owned.iter().copied())
                .collect();
            sign_in::server_order(&devices)
        },
        || (0..count).collect(),
    );
    order
        .into_iter()
        .filter_map(|i| u32::try_from(i).ok())
        .collect()
}

/// What trying a server's addresses does next (see
/// `plex::sign_in::AddressStep`).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct PlexAddressStep {
    /// The address to try now, if any: an index into the ones given.
    pub address: Option<u32>,
    /// Whether to call `head_start_over` once that address has had its head
    /// start, unless an answer comes first.
    pub head_start: bool,
    /// Every address failed.
    pub over: bool,
}

impl PlexAddressStep {
    const OVER: PlexAddressStep = PlexAddressStep {
        address: None,
        head_start: false,
        over: true,
    };

    fn of(step: sign_in::AddressStep) -> Self {
        match step {
            sign_in::AddressStep::Try {
                address,
                head_start,
            } => PlexAddressStep {
                address: u32::try_from(address).ok(),
                head_start,
                over: false,
            },
            sign_in::AddressStep::Wait => PlexAddressStep {
                address: None,
                head_start: false,
                over: false,
            },
            sign_in::AddressStep::Over => PlexAddressStep::OVER,
        }
    }
}

/// Trying a server's addresses until one reaches it (see
/// `plex::sign_in::AddressProbe`). A panic ends it: the server reads as
/// unreachable.
#[frb(opaque)]
pub struct PlexAddressProbe {
    probe: sign_in::AddressProbe,
}

impl PlexAddressProbe {
    /// `relay` says of each address, in plex.tv's order, whether it is one.
    #[frb(sync)]
    pub fn new(relay: Vec<bool>) -> Self {
        PlexAddressProbe {
            probe: sign_in::AddressProbe::new(&relay),
        }
    }

    /// The first address to try.
    #[frb(sync)]
    pub fn start(&mut self) -> PlexAddressStep {
        self.step(sign_in::AddressProbe::start)
    }

    /// The last address tried has had its head start.
    #[frb(sync)]
    pub fn head_start_over(&mut self) -> PlexAddressStep {
        self.step(sign_in::AddressProbe::head_start_over)
    }

    /// An address being tried failed, or reached another server.
    #[frb(sync)]
    pub fn failed(&mut self) -> PlexAddressStep {
        self.step(sign_in::AddressProbe::failed)
    }

    fn step(
        &mut self,
        next: fn(&mut sign_in::AddressProbe) -> sign_in::AddressStep,
    ) -> PlexAddressStep {
        let probe = &mut self.probe;
        crate::ffi::fail_safe(
            || PlexAddressStep::of(next(probe)),
            || PlexAddressStep::OVER,
        )
    }
}

/// Polling a PIN until it is approved (see `plex::sign_in::PinPoll`).
#[frb(opaque)]
pub struct PlexPinPoll {
    poll: sign_in::PinPoll,
}

impl PlexPinPoll {
    #[frb(sync)]
    pub fn new(max_attempts: u32, max_failures: u32) -> Self {
        PlexPinPoll {
            poll: sign_in::PinPoll::new(max_attempts, max_failures),
        }
    }

    /// Whether to poll again. A panic stops polling: the PIN reads as
    /// expired.
    #[frb(sync)]
    pub fn poll_again(&mut self) -> bool {
        let poll = &mut self.poll;
        crate::ffi::fail_safe(|| poll.poll_again(), || false)
    }

    /// A poll answered.
    #[frb(sync)]
    pub fn answered(&mut self) {
        let poll = &mut self.poll;
        crate::ffi::fail_safe(|| poll.answered(), || ());
    }

    /// A poll failed: whether to keep polling. A panic gives up, with the
    /// poll's own error.
    #[frb(sync)]
    pub fn failed(&mut self, refused: bool) -> bool {
        let poll = &mut self.poll;
        crate::ffi::fail_safe(|| poll.failed(refused), || false)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_listing_stops_at_its_page_cap() {
        let mut listing = PlexListing::new(1, 2, 1, 1, 0, 0);
        let mut fetches = 0;
        let mut step = listing.start();
        while matches!(step.action, PlexListingAction::Fetch) {
            fetches += 1;
            step = listing.page_read(1, None, vec![format!("k{fetches}")], 10);
        }
        assert_eq!(fetches, 2);
        assert!(matches!(step.action, PlexListingAction::Done));
        assert_eq!(step.keep, vec![true]);
    }
}
