//! The saved playback session (`PersistedPlaybackSession`,
//! lib/core/models/): which track uris and cover references may be written
//! to disk, and reading a saved record back.
//!
//! A record carries logical track identity only (`jellyfin:101`, a local
//! path), the queue's order and modes and a position, never a stream URL or
//! a token. Both directions refuse what could carry one, and the reader
//! drops what is unusable rather than failing the whole record
//! (test/fixtures/playback_session_cases.txt).
//!
//! Dart keeps the record's store, the JSON it writes and the `Uri` a cover
//! reference parses to; the decisions are here. Durations cross as
//! microseconds, wrapped as `Duration(milliseconds:)` wrapped them.

use std::collections::HashMap;

use crate::dart_str::{dart_lower, trim};
use crate::replay_gain::Gain;
use crate::subsonic::json::{self, Value};

/// The schema version a record must carry.
pub const SCHEMA_VERSION: i64 = 1;

/// The servers whose tracks a record names by `scheme:id`.
const REMOTE_SCHEMES: [&str; 3] = ["jellyfin:", "subsonic:", "plex:"];

/// Provider token query keys and header-ish fragments that must never reach
/// a record.
const TOKEN_MARKERS: [&str; 8] = [
    "api_key=",
    "apikey=",
    "access_token=",
    "accesstoken=",
    "x-plex-token=",
    "x_plex_token=",
    "authorization=",
    "jwt=",
];

/// Whether `lower` (already lower case) looks like it carries a credential.
/// `file_path`: it is a path, where "bearer " is part of ordinary names
/// (Pallbearer, Torchbearer, "The Bearer of Bad News") and turning those
/// down would leave a whole queue unsaved.
pub fn looks_token_bearing(lower: &str, file_path: bool) -> bool {
    if TOKEN_MARKERS.iter().any(|marker| lower.contains(marker)) {
        return true;
    }
    !file_path && lower.contains("bearer ")
}

/// Whether `uri` is a persistable logical track identity: a `scheme:id` of a
/// server with nothing after the id, or a path or content uri that isn't
/// HTTP and carries no token. Authenticated stream URLs, token-bearing query
/// strings and blank values are refused, so a bad write can never put a
/// secret on disk.
pub fn is_logical_track_uri(uri: &str) -> bool {
    let trimmed = trim(uri);
    if trimmed.is_empty() {
        return false;
    }
    let lower = dart_lower(trimmed);
    if lower.starts_with("http://") || lower.starts_with("https://") {
        return false;
    }
    if looks_token_bearing(&lower, lower.starts_with('/')) {
        return false;
    }
    let bare = REMOTE_SCHEMES
        .iter()
        .find_map(|scheme| trimmed.strip_prefix(scheme));
    match bare {
        Some(id) => !id.is_empty() && !id.contains('/') && !id.contains('?'),
        None => true,
    }
}

/// Whether a cover reference may be written: a credential-free reference
/// (a Jellyfin image URL without a token, `subsonic-cover:...`, `plex-thumb:...`,
/// a local path). `text`, `user_info` and `query` are the parts Dart's `Uri`
/// read it as.
pub fn is_persistable_artwork(text: &str, user_info: &str, query: &str) -> bool {
    if looks_token_bearing(&dart_lower(text), false) {
        return false;
    }
    !signs_in_by_itself(user_info, query)
}

/// Whether a uri carries a sign-in the markers don't spell: a
/// `user:password@` authority, or Subsonic's own parameters, its token `t`
/// with the salt `s` it was made with, or a password `p`.
fn signs_in_by_itself(user_info: &str, query: &str) -> bool {
    if !user_info.is_empty() {
        return true;
    }
    let names: Vec<String> = query
        .split('&')
        .map(|pair| dart_lower(pair.split('=').next().unwrap_or("")))
        .collect();
    let has = |name: &str| names.iter().any(|n| n == name);
    has("p") || (has("t") && has("s"))
}

/// One track of a record.
#[derive(Debug, Clone, PartialEq)]
pub struct Track {
    pub id: String,
    pub title: String,
    pub uri: String,
    pub artist: Option<String>,
    pub album: Option<String>,
    pub album_id: Option<String>,
    pub album_artist: Option<String>,
    pub duration_us: i64,
    pub track_number: Option<i64>,
    pub cue_start_us: Option<i64>,
    pub cue_end_us: Option<i64>,
    /// The cover reference as written, for Dart to parse as a `Uri` and put
    /// through [is_persistable_artwork].
    pub artwork: Option<String>,
    pub gain: Gain,
}

/// A record read back.
#[derive(Debug, Clone, PartialEq)]
pub struct Session {
    pub tracks: Vec<Track>,
    pub current_index: usize,
    pub position_us: i64,
    pub shuffle: bool,
    /// `RepeatMode.values`' index: off, all, one.
    pub repeat: u8,
    pub original_order: Option<Vec<Track>>,
    pub owners: Option<Vec<(String, String)>>,
}

/// `Duration(milliseconds: ms)` in microseconds, wrapped like Dart's 64-bit
/// integers wrap.
fn micros(ms: i64) -> i64 {
    ms.wrapping_mul(1000)
}

/// The text of a JSON string value, as `value is String ? value : null`.
fn text(value: Option<&Value>) -> Option<String> {
    value.and_then(Value::as_str).map(str::to_string)
}

/// The integer in `value`, as `value is int`.
fn int(value: Option<&Value>) -> Option<i64> {
    match value {
        Some(Value::Int(n)) => Some(*n),
        _ => None,
    }
}

/// A track from its JSON object, or none when its identity is missing or
/// unsafe (`logicalTrackFromJson`). A display field of another type reads as
/// absent.
pub fn track_from_json(entry: &Value) -> Option<Track> {
    let id = entry
        .get("id")
        .and_then(Value::as_str)
        .filter(|s| !s.is_empty())?;
    let title = entry
        .get("title")
        .and_then(Value::as_str)
        .filter(|s| !s.is_empty())?;
    let uri = entry
        .get("uri")
        .and_then(Value::as_str)
        .filter(|u| is_logical_track_uri(u))?;
    let non_negative = |key: &str| int(entry.get(key)).filter(|n| *n >= 0).map(micros);
    Some(Track {
        id: id.to_string(),
        title: title.to_string(),
        uri: uri.to_string(),
        artist: text(entry.get("artist")),
        album: text(entry.get("album")),
        album_id: text(entry.get("albumId")),
        album_artist: text(entry.get("albumArtist")),
        duration_us: non_negative("durationMs").unwrap_or(0),
        track_number: int(entry.get("trackNumber")),
        cue_start_us: non_negative("cueStartMs"),
        cue_end_us: non_negative("cueEndMs"),
        artwork: text(entry.get("artwork")).filter(|s| !s.is_empty()),
        gain: entry
            .get("replayGain")
            .map(Gain::from_json)
            .unwrap_or_default(),
    })
}

/// Every entry of `list` that is a usable track, in order.
fn candidates(list: &[Value]) -> Vec<(usize, Track)> {
    list.iter()
        .enumerate()
        .filter(|(_, entry)| entry.is_object())
        .filter_map(|(i, entry)| track_from_json(entry).map(|t| (i, t)))
        .collect()
}

/// The usable tracks of a record's queue, and of its original order when it
/// has one that would be read (a shuffle and a list), before any is turned
/// down as unplayable now. Dart asks about each, then reads the record with
/// the answers.
pub fn read_candidates(doc: &Value) -> Option<(Vec<Track>, Vec<Track>)> {
    let version = int(doc.get("v"))?;
    if version != SCHEMA_VERSION {
        return None;
    }
    let Some(Value::Array(raw_tracks)) = doc.get("t") else {
        return None;
    };
    let tracks = candidates(raw_tracks).into_iter().map(|(_, t)| t).collect();
    let order = match (doc.get("s"), doc.get("o")) {
        (Some(Value::Bool(true)), Some(Value::Array(raw))) => {
            candidates(raw).into_iter().map(|(_, t)| t).collect()
        }
        _ => Vec::new(),
    };
    Some((tracks, order))
}

/// Whether `a` and `b` hold the same songs, each as many times, in any order.
fn same_songs(a: &[Track], b: &[Track]) -> bool {
    if a.len() != b.len() {
        return false;
    }
    let mut left: HashMap<&str, usize> = HashMap::new();
    for track in a {
        *left.entry(&track.uri).or_insert(0) += 1;
    }
    for track in b {
        match left.get_mut(track.uri.as_str()) {
            Some(count) if *count > 0 => *count -= 1,
            _ => return false,
        }
    }
    true
}

/// The owners of a record: absent is a record from before them (none);
/// anything unreadable says nobody's, so its remote tracks wait rather than
/// restore under whoever is signed in.
fn owners_from_json(raw: Option<&Value>) -> Option<Vec<(String, String)>> {
    let raw = match raw {
        None | Some(Value::Null) => return None,
        Some(raw) => raw,
    };
    let Value::Object(entries) = raw else {
        return Some(Vec::new());
    };
    // A map keeps the first place of a key and the last value.
    let mut merged: Vec<(&str, &Value)> = Vec::new();
    for (key, value) in entries {
        match merged.iter_mut().find(|(k, _)| k == key) {
            Some(slot) => slot.1 = value,
            None => merged.push((key, value)),
        }
    }
    Some(safe_owners(
        merged
            .into_iter()
            .filter_map(|(k, v)| v.as_str().map(|v| (k.to_string(), v.to_string())))
            .collect(),
    ))
}

/// `owners` without an entry that is blank or could carry a secret. Leaving
/// one out only makes its provider's tracks wait.
pub fn safe_owners(owners: Vec<(String, String)>) -> Vec<(String, String)> {
    owners
        .into_iter()
        .filter(|(key, value)| {
            !key.is_empty() && !value.is_empty() && !looks_token_bearing(&dart_lower(value), false)
        })
        .collect()
}

/// A record read back, or none when it is unusable (the wrong version, a
/// shape that isn't one, no restorable tracks).
///
/// A track that is invalid is dropped, and the current index follows the
/// saved current entry onto the survivors. `tracks_ok` and `order_ok` say,
/// for each candidate of [read_candidates] in order, whether it can play
/// now: one that can't is left out too (none says all can). The saved
/// position comes back only with the saved current song, or another copy of
/// it: a song standing in for one that was dropped starts from the top.
pub fn read(doc: &Value, tracks_ok: Option<&[bool]>, order_ok: Option<&[bool]>) -> Option<Session> {
    if int(doc.get("v")) != Some(SCHEMA_VERSION) {
        return None;
    }
    let Some(Value::Array(raw_tracks)) = doc.get("t") else {
        return None;
    };
    let requested = int(doc.get("i"));
    let preferred_uri: Option<&str> = requested
        .and_then(|i| usize::try_from(i).ok())
        .and_then(|i| raw_tracks.get(i))
        .filter(|entry| entry.is_object())
        .and_then(|entry| entry.get("uri"))
        .and_then(Value::as_str)
        .filter(|uri| !uri.is_empty());

    let allowed = |verdicts: Option<&[bool]>, at: usize| match verdicts {
        None => true,
        Some(v) => v.get(at).copied().unwrap_or(false),
    };

    let mut parsed: Vec<Track> = Vec::new();
    // Where the saved current entry itself landed, when it survived. A queue
    // can hold the same song twice, so its uri alone could name an earlier
    // copy.
    let mut saved_entry_at: Option<usize> = None;
    for (candidate, (i, track)) in candidates(raw_tracks).into_iter().enumerate() {
        if !allowed(tracks_ok, candidate) {
            continue;
        }
        if requested.and_then(|r| usize::try_from(r).ok()) == Some(i) {
            saved_entry_at = Some(parsed.len());
        }
        parsed.push(track);
    }
    if parsed.is_empty() {
        return None;
    }

    // The originally current entry when it survived, then another copy of
    // it; otherwise the first survivor, so a restore never points past the
    // end or at a dropped row.
    let mut saved_song_at = saved_entry_at;
    if saved_song_at.is_none() {
        if let Some(uri) = preferred_uri {
            saved_song_at = parsed.iter().position(|t| t.uri == uri);
        }
    }
    let current_index = saved_song_at.unwrap_or(0);

    let position_ms = match int(doc.get("p")) {
        Some(p) if p >= 0 => p,
        _ => 0,
    };
    let shuffle = matches!(doc.get("s"), Some(Value::Bool(true)));
    let repeat = match doc.get("r").and_then(Value::as_str) {
        Some("all") => 1,
        Some("one") => 2,
        _ => 0,
    };

    let mut original_order = None;
    if shuffle {
        if let Some(Value::Array(raw)) = doc.get("o") {
            let order: Vec<Track> = candidates(raw)
                .into_iter()
                .enumerate()
                .filter(|(candidate, _)| allowed(order_ok, *candidate))
                .map(|(_, (_, track))| track)
                .collect();
            // Only the queue's own songs in another order. Anything else would
            // have shuffle off put another queue in its place, without the song
            // that is playing.
            if !order.is_empty() && same_songs(&order, &parsed) {
                original_order = Some(order);
            }
        }
    }

    // The saved position is the saved song's. Carried to another one it
    // starts that one partway in, or clamped to its length, at its end.
    let position_us = match saved_song_at {
        None => 0,
        Some(_) => clamp_position(
            micros(position_ms),
            parsed.get(current_index).map_or(0, |t| t.duration_us),
        ),
    };

    Some(Session {
        tracks: parsed,
        current_index,
        position_us,
        shuffle,
        repeat,
        original_order,
        owners: owners_from_json(doc.get("a")),
    })
}

fn clamp_position(position: i64, duration: i64) -> i64 {
    if position < 0 {
        return 0;
    }
    if duration > 0 && position > duration {
        return duration;
    }
    position
}

/// `read` on a record's text, for tests and the fuzz target: none when the
/// text isn't one JSON object.
pub fn read_text(
    text: &str,
    tracks_ok: Option<&[bool]>,
    order_ok: Option<&[bool]>,
) -> Option<Session> {
    let doc = json::parse(text)?;
    if !doc.is_object() {
        return None;
    }
    read(&doc, tracks_ok, order_ok)
}

#[cfg(test)]
mod tests;
