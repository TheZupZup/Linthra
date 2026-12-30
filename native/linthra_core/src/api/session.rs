//! The saved playback session, for `PersistedPlaybackSession` (lib/core/
//! models/): see `crate::playback_session`.
//!
//! Text crosses as UTF-16 code units, which Dart reads back without a second
//! decode (that would drop a byte order mark at the start of an id or a
//! title). A panic gets the refusing answer: no record, not persistable.

use flutter_rust_bridge::frb;

use crate::api::playback_policy::ReplayGainValues;
use crate::playback_session::{self as session, Track};
use crate::subsonic::json;

/// One track of a record.
pub struct SessionTrackData {
    pub id: Vec<u16>,
    pub title: Vec<u16>,
    pub uri: Vec<u16>,
    pub artist: Option<Vec<u16>>,
    pub album: Option<Vec<u16>>,
    pub album_id: Option<Vec<u16>>,
    pub album_artist: Option<Vec<u16>>,
    /// Microseconds, as `Duration(milliseconds:)` made them.
    pub duration_us: i64,
    pub track_number: Option<i64>,
    pub cue_start_us: Option<i64>,
    pub cue_end_us: Option<i64>,
    /// The cover reference as written, for Dart to parse as a `Uri`.
    pub artwork: Option<Vec<u16>>,
    pub gain: ReplayGainValues,
}

/// Who owns a provider's songs in a record.
pub struct SessionOwner {
    pub key: Vec<u16>,
    pub value: Vec<u16>,
}

/// A record read back.
pub struct SessionData {
    pub tracks: Vec<SessionTrackData>,
    pub current_index: i64,
    pub position_us: i64,
    pub shuffle: bool,
    /// `RepeatMode.values`' index.
    pub repeat: u8,
    pub original_order: Option<Vec<SessionTrackData>>,
    pub owners: Option<Vec<SessionOwner>>,
}

/// The tracks a record could restore before any is turned down as unplayable
/// now: its queue's, and its original order's when that would be read.
pub struct SessionCandidates {
    pub tracks: Vec<SessionTrackData>,
    pub order: Vec<SessionTrackData>,
}

fn utf16(text: &str) -> Vec<u16> {
    text.encode_utf16().collect()
}

fn utf16_opt(text: &Option<String>) -> Option<Vec<u16>> {
    text.as_deref().map(utf16)
}

fn track(t: &Track) -> SessionTrackData {
    SessionTrackData {
        id: utf16(&t.id),
        title: utf16(&t.title),
        uri: utf16(&t.uri),
        artist: utf16_opt(&t.artist),
        album: utf16_opt(&t.album),
        album_id: utf16_opt(&t.album_id),
        album_artist: utf16_opt(&t.album_artist),
        duration_us: t.duration_us,
        track_number: t.track_number,
        cue_start_us: t.cue_start_us,
        cue_end_us: t.cue_end_us,
        artwork: utf16_opt(&t.artwork),
        gain: t.gain.into(),
    }
}

fn tracks(list: &[Track]) -> Vec<SessionTrackData> {
    list.iter().map(track).collect()
}

fn document(text: &str) -> Option<json::Value> {
    json::parse(text).filter(json::Value::is_object)
}

/// The tracks `json` could restore, or none when it is not a usable record.
#[frb(sync)]
pub fn session_candidates(json: String) -> Option<SessionCandidates> {
    crate::ffi::fail_safe(
        || {
            let doc = document(&json)?;
            session::read_candidates(&doc).map(|(t, o)| SessionCandidates {
                tracks: tracks(&t),
                order: tracks(&o),
            })
        },
        || None,
    )
}

/// The record in `json`, or none when it is unusable. `tracks_ok` and
/// `order_ok` answer, for each candidate in order, whether it can play now;
/// none says all can.
#[frb(sync)]
pub fn read_session(
    json: String,
    tracks_ok: Option<Vec<bool>>,
    order_ok: Option<Vec<bool>>,
) -> Option<SessionData> {
    crate::ffi::fail_safe(
        || {
            let doc = document(&json)?;
            let s = session::read(&doc, tracks_ok.as_deref(), order_ok.as_deref())?;
            Some(SessionData {
                tracks: tracks(&s.tracks),
                current_index: i64::try_from(s.current_index).unwrap_or(0),
                position_us: s.position_us,
                shuffle: s.shuffle,
                repeat: s.repeat,
                original_order: s.original_order.as_deref().map(tracks),
                owners: s.owners.map(|owners| {
                    owners
                        .iter()
                        .map(|(k, v)| SessionOwner {
                            key: utf16(k),
                            value: utf16(v),
                        })
                        .collect()
                }),
            })
        },
        || None,
    )
}

/// One track's JSON object as a track, or none when its identity is missing
/// or unsafe.
#[frb(sync)]
pub fn read_session_track(json: String) -> Option<SessionTrackData> {
    crate::ffi::fail_safe(
        || {
            let doc = document(&json)?;
            session::track_from_json(&doc).map(|t| track(&t))
        },
        || None,
    )
}

/// Whether `uri` may be written to a record as a track's identity.
#[frb(sync)]
pub fn session_uri_is_logical(uri: String) -> bool {
    crate::ffi::fail_safe(|| session::is_logical_track_uri(&uri), || false)
}

/// Whether a cover reference, as Dart's `Uri` read it, may be written.
#[frb(sync)]
pub fn session_artwork_is_persistable(text: String, user_info: String, query: String) -> bool {
    crate::ffi::fail_safe(
        || session::is_persistable_artwork(&text, &user_info, &query),
        || false,
    )
}

/// The owners without an entry that is blank or could carry a secret.
#[frb(sync)]
pub fn session_safe_owners(owners: Vec<SessionOwner>) -> Vec<SessionOwner> {
    crate::ffi::fail_safe(
        || {
            let pairs: Vec<(String, String)> = owners
                .iter()
                .map(|o| {
                    (
                        String::from_utf16_lossy(&o.key),
                        String::from_utf16_lossy(&o.value),
                    )
                })
                .collect();
            session::safe_owners(pairs)
                .iter()
                .map(|(k, v)| SessionOwner {
                    key: utf16(k),
                    value: utf16(v),
                })
                .collect()
        },
        // Nobody's: every provider's songs wait.
        Vec::new,
    )
}
