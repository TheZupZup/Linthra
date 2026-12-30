//! Reading what a Jellyfin server answers, for `HttpJellyfinClient` and the
//! folder browser (lib/core/sources/jellyfin/), as their Dart readers did
//! (test/fixtures/jellyfin_response_cases.txt).
//!
//! Tolerant by construction: every field is read through a coercion, so a
//! value of an unexpected type (a number where a string was expected, a
//! numeric string for a count) reads as absent for that one field rather
//! than failing the whole answer. Only what an item can't do without (its id
//! and name) makes it unusable, and then only that item is skipped.

use crate::dart_num;
use crate::dart_str;
use crate::replay_gain::Gain;
use crate::subsonic::json::{self, Value};

/// The body as a JSON object, read as Dart read it (UTF-8 with bad bytes
/// replaced). None when it is not JSON, or not an object: not a Jellyfin
/// answer.
pub fn object<'a>(body: &[u8], slot: &'a mut Option<Value>) -> Option<&'a Value> {
    *slot = json::parse_bytes(body).filter(Value::is_object);
    slot.as_ref()
}

/// `GET /System/Info/Public`.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ServerInfo {
    pub name: String,
    pub version: String,
    pub id: Option<String>,
    pub product_name: Option<String>,
    pub operating_system: Option<String>,
}

/// The server's identity, or none when the name or version is missing: not
/// a Jellyfin server.
pub fn server_info(root: &Value) -> Option<ServerInfo> {
    Some(ServerInfo {
        name: string(root.get("ServerName"))?,
        version: string(root.get("Version"))?,
        id: string(root.get("Id")),
        product_name: string(root.get("ProductName")),
        operating_system: string(root.get("OperatingSystem")),
    })
}

/// `POST /Users/AuthenticateByName`.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Auth {
    pub access_token: String,
    pub user_id: String,
    pub user_name: Option<String>,
    pub server_id: Option<String>,
}

/// The sign-in, or none when the token or user id is missing.
pub fn auth(root: &Value) -> Option<Auth> {
    let user = root.get("User").filter(|u| u.is_object());
    Some(Auth {
        access_token: string(root.get("AccessToken"))?,
        user_id: string(user.and_then(|u| u.get("Id")))?,
        user_name: string(user.and_then(|u| u.get("Name"))),
        server_id: string(root.get("ServerId")),
    })
}

/// A library item: a track, an album, an artist, a folder.
#[derive(Debug, Clone, PartialEq)]
pub struct Item {
    pub id: String,
    pub name: String,
    pub album: Option<String>,
    pub album_id: Option<String>,
    pub album_artist: Option<String>,
    pub artists: Vec<String>,
    /// In 100-nanosecond ticks.
    pub run_time_ticks: Option<i64>,
    pub index_number: Option<i64>,
    pub production_year: Option<i64>,
    /// As the server wrote it.
    pub date_created: Option<String>,
    pub child_count: Option<i64>,
    pub has_primary_image: bool,
    pub primary_image_tag: Option<String>,
    /// In dB: the song's ReplayGain tag, or what the server measured.
    pub normalization_gain: Option<f64>,
}

/// One item, or none when it can't be used: not an object, no id or name,
/// or a count Dart's `toInt` threw on (an infinite number).
pub fn item(value: &Value) -> Option<Item> {
    if !value.is_object() {
        return None;
    }
    let image_tags = value.get("ImageTags").filter(|t| t.is_object());
    let primary = image_tags
        .and_then(|t| t.get("Primary"))
        .filter(|p| !matches!(p, Value::Null));
    Some(Item {
        id: string(value.get("Id"))?,
        name: string(value.get("Name"))?,
        album: string(value.get("Album")),
        album_id: string(value.get("AlbumId")),
        album_artist: string(value.get("AlbumArtist")),
        artists: string_list(value.get("Artists")),
        run_time_ticks: int(value.get("RunTimeTicks"))?,
        index_number: int(value.get("IndexNumber"))?,
        production_year: int(value.get("ProductionYear"))?,
        date_created: string(value.get("DateCreated")),
        child_count: int(value.get("ChildCount"))?,
        has_primary_image: primary.is_some(),
        primary_image_tag: string(primary),
        normalization_gain: Gain {
            track_gain_db: value.get("NormalizationGain").and_then(Value::as_f64),
            ..Gain::default()
        }
        .plausible()
        .track_gain_db,
    })
}

/// A page of `/Items`.
#[derive(Debug, Clone, PartialEq, Default)]
pub struct ItemPage {
    /// Whether `Items` is a list at all.
    pub listed: bool,
    pub items: Vec<Item>,
    /// Entries that couldn't be used.
    pub skipped: u32,
    /// Every entry, usable or not: paging moves on by this.
    pub received: u32,
    /// The server's `TotalRecordCount`, when it is a number.
    pub total: Option<i64>,
}

pub fn item_page(root: &Value) -> ItemPage {
    let mut page = ItemPage {
        // Dart's `toInt` threw on an infinite total; it is no total.
        total: match root.get("TotalRecordCount") {
            Some(Value::Int(n)) => Some(*n),
            Some(Value::Float(f)) => dart_num::to_int(*f),
            _ => None,
        },
        ..ItemPage::default()
    };
    let Some(Value::Array(entries)) = root.get("Items") else {
        return page;
    };
    page.listed = true;
    page.received = count(entries.len());
    for entry in entries {
        match item(entry) {
            Some(item) => page.items.push(item),
            None => page.skipped += 1,
        }
    }
    page
}

/// The `Items` of an answer listing a whole set (favourites, playlists, a
/// playlist's entries). None when it has none and doesn't say it is empty
/// (a `TotalRecordCount` of 0): read as empty, it would replace what the app
/// has.
pub fn set_items(root: &Value) -> Option<&[Value]> {
    match root.get("Items") {
        Some(Value::Array(items)) => Some(items),
        None | Some(Value::Null) if is_zero(root.get("TotalRecordCount")) => Some(&[]),
        _ => None,
    }
}

/// A playlist: its id and name.
pub fn playlists(items: &[Value]) -> Vec<(String, String)> {
    items.iter().filter_map(named).collect()
}

/// A playlist's entries: each media item's id, and the entry's own id
/// (`PlaylistItemId`, which removing it takes) when the server sends one.
pub fn playlist_entries(items: &[Value]) -> Vec<(String, Option<String>)> {
    items
        .iter()
        .filter(|e| e.is_object())
        .filter_map(|e| Some((string(e.get("Id"))?, string(e.get("PlaylistItemId")))))
        .collect()
}

/// The ids of a favourites listing, as sent (not trimmed), skipping any that
/// is not a non-empty string.
pub fn favorite_ids(items: &[Value]) -> Vec<String> {
    items
        .iter()
        .filter(|e| e.is_object())
        .filter_map(|e| match e.get("Id") {
            Some(Value::String(id)) if !id.is_empty() => Some(id.clone()),
            _ => None,
        })
        .collect()
}

/// The id of a playlist just created, as sent: none when it is not a
/// non-empty string.
pub fn created_id(root: &Value) -> Option<String> {
    match root.get("Id") {
        Some(Value::String(id)) if !id.is_empty() => Some(id.clone()),
        _ => None,
    }
}

/// The play session `POST /Items/<id>/PlaybackInfo` opened to convert a song,
/// or none when the server won't: it can't, or the account may not.
pub fn conversion(root: &Value) -> Option<String> {
    let Value::Array(sources) = root.get("MediaSources")? else {
        return None;
    };
    let source = sources.first()?;
    if source.get("SupportsTranscoding")? != &Value::Bool(true) {
        return None;
    }
    let id = root.get("PlaySessionId")?.as_str()?;
    (!id.is_empty()).then(|| id.to_owned())
}

/// A lyric line: its text as sent, and when it starts in microseconds for a
/// timed one.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct LyricLine {
    pub text: String,
    pub start_us: Option<i64>,
}

/// `GET /Audio/<id>/Lyrics`, or none when it has no usable line. A `Start`
/// that isn't a whole, non-negative number of ticks leaves its line untimed.
pub fn lyrics(root: &Value) -> Option<Vec<LyricLine>> {
    let Some(Value::Array(entries)) = root.get("Lyrics") else {
        return None;
    };
    let lines: Vec<LyricLine> = entries
        .iter()
        .filter(|e| e.is_object())
        .filter_map(|e| {
            let Some(Value::String(text)) = e.get("Text") else {
                return None;
            };
            let ticks = match e.get("Start") {
                Some(Value::Int(n)) => Some(*n),
                Some(Value::Float(f)) => dart_num::to_int(*f),
                _ => None,
            };
            Some(LyricLine {
                text: text.clone(),
                start_us: ticks.filter(|t| *t >= 0).map(|t| t / 10),
            })
        })
        .collect();
    (!lines.is_empty()).then_some(lines)
}

/// The folder browser's roots: music libraries, by id and name. A library
/// with no collection type is kept (older or custom servers); one of another
/// type is not.
pub fn media_folders(root: &Value) -> Vec<(String, String)> {
    let Some(Value::Array(entries)) = root.get("Items") else {
        return Vec::new();
    };
    entries
        .iter()
        .filter(|e| e.is_object())
        .filter(|e| string(e.get("CollectionType")).is_none_or(|t| t.to_lowercase() == "music"))
        .filter_map(named)
        .collect()
}

/// One folder of the folder browser: its subfolders by id and name, and its
/// tracks.
pub fn folder(root: &Value) -> (Vec<(String, String)>, Vec<Item>) {
    let mut folders = Vec::new();
    let mut tracks = Vec::new();
    let Some(Value::Array(entries)) = root.get("Items") else {
        return (folders, tracks);
    };
    for entry in entries.iter().filter(|e| e.is_object()) {
        let kind = string(entry.get("Type")).unwrap_or_default();
        if kind == "Audio" {
            tracks.extend(item(entry));
            continue;
        }
        let is_folder = matches!(entry.get("IsFolder"), Some(Value::Bool(true)))
            || matches!(kind.as_str(), "Folder" | "MusicArtist" | "MusicAlbum");
        if is_folder {
            folders.extend(named(entry));
        }
    }
    (folders, tracks)
}

/// An object's id and name, both needed.
fn named(value: &Value) -> Option<(String, String)> {
    if !value.is_object() {
        return None;
    }
    Some((string(value.get("Id"))?, string(value.get("Name"))?))
}

/// A string trimmed as Dart's `trim` does, none when nothing is left or it
/// is not a string.
fn string(value: Option<&Value>) -> Option<String> {
    let Some(Value::String(s)) = value else {
        return None;
    };
    let trimmed = dart_str::trim(s);
    (!trimmed.is_empty()).then(|| trimmed.to_string())
}

/// The non-blank strings of a list, trimmed; nothing when it is no list.
fn string_list(value: Option<&Value>) -> Vec<String> {
    let Some(Value::Array(entries)) = value else {
        return Vec::new();
    };
    entries.iter().filter_map(|e| string(Some(e))).collect()
}

/// A whole number from a JSON number or a numeric string (some plugins and
/// proxies send those): Some(None) when there is none, None when Dart's
/// `toInt` threw on it, which made the whole item unusable.
#[allow(clippy::option_option)]
fn int(value: Option<&Value>) -> Option<Option<i64>> {
    let f = match value {
        Some(Value::Int(n)) => return Some(Some(*n)),
        Some(Value::Float(f)) => *f,
        Some(Value::String(s)) => {
            let text = dart_str::trim(s);
            if let Some(n) = dart_num::int_try_parse(text) {
                return Some(Some(n));
            }
            match dart_num::double_try_parse(text) {
                Some(f) => f,
                None => return Some(None),
            }
        }
        _ => return Some(None),
    };
    dart_num::to_int(f).map(Some)
}

fn is_zero(value: Option<&Value>) -> bool {
    match value {
        Some(Value::Int(n)) => *n == 0,
        Some(Value::Float(f)) => *f == 0.0,
        _ => false,
    }
}

fn count(n: usize) -> u32 {
    u32::try_from(n).unwrap_or(u32::MAX)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn root(text: &str) -> Value {
        json::parse(text).expect("JSON")
    }

    #[test]
    fn a_count_is_read_from_a_number_or_numeric_text() {
        let page = item_page(&root(
            r#"{"Items":[{"Id":"a","Name":"A","IndexNumber":" 0x1F ","ProductionYear":"1999.9",
                "RunTimeTicks":1e19,"ChildCount":"abc"}]}"#,
        ));
        let a = &page.items[0];
        assert_eq!(a.index_number, Some(31));
        assert_eq!(a.production_year, Some(1999));
        assert_eq!(a.run_time_ticks, Some(i64::MAX));
        assert_eq!(a.child_count, None);
    }

    #[test]
    fn an_item_comes_with_its_gain() {
        let gain = |json: &str| {
            let value = root(&format!(
                r#"{{"Id":"a","Name":"A","NormalizationGain":{json}}}"#
            ));
            item(&value).unwrap().normalization_gain
        };
        assert_eq!(gain("-12"), Some(-12.0));
        assert_eq!(gain("-7.25"), Some(-7.25));
        for none in ["null", "\"-7\"", "1e400", "-400"] {
            assert_eq!(gain(none), None, "{none}");
        }
    }

    #[test]
    fn an_item_with_an_infinite_count_is_skipped_as_dart_skipped_it() {
        let page = item_page(&root(
            r#"{"Items":[{"Id":"a","Name":"A","IndexNumber":"Infinity"},
                {"Id":"b","Name":"B","ChildCount":1e400},{"Id":"c","Name":" "},7,
                {"Id":"d","Name":"D"}],"TotalRecordCount":1e400}"#,
        ));
        assert_eq!(page.items.len(), 1);
        assert_eq!((page.skipped, page.received, page.total), (4, 5, None));
    }

    #[test]
    fn a_set_without_items_is_empty_only_when_the_server_says_so() {
        assert!(set_items(&root(r#"{"TotalRecordCount":0.0}"#)).is_some_and(<[_]>::is_empty));
        assert!(set_items(&root(r#"{"Items":null,"TotalRecordCount":0}"#)).is_some());
        assert!(set_items(&root(r#"{"TotalRecordCount":"0"}"#)).is_none());
        assert!(set_items(&root(r#"{"Items":{}}"#)).is_none());
    }

    #[test]
    fn ids_are_kept_as_sent_and_names_trimmed() {
        let entries = root(r#"[{"Id":" x "},{"Id":""},{"Id":7},{"Id":"y"}]"#);
        let Value::Array(entries) = entries else {
            panic!()
        };
        assert_eq!(favorite_ids(&entries), vec![" x ".to_string(), "y".into()]);
        assert_eq!(
            server_info(&root(r#"{"ServerName":"﻿ Home ","Version":"10.9"}"#)).map(|i| i.name),
            Some("Home".to_string())
        );
    }

    #[test]
    fn lyrics_keep_their_text_and_time_a_line_only_by_a_whole_start() {
        let lines = lyrics(&root(
            r#"{"Lyrics":[{"Text":" a ","Start":25},{"Text":"b","Start":-1},
                {"Text":"c","Start":"10"},{"Text":3},{"Start":1}]}"#,
        ))
        .unwrap();
        let read: Vec<_> = lines
            .iter()
            .map(|l| (l.text.as_str(), l.start_us))
            .collect();
        assert_eq!(read, vec![(" a ", Some(2)), ("b", None), ("c", None)]);
        assert_eq!(lyrics(&root(r#"{"Lyrics":[]}"#)), None);
    }

    #[test]
    fn the_folder_browser_keeps_music_libraries_and_folders() {
        let roots = media_folders(&root(
            r#"{"Items":[{"Id":"1","Name":"Music","CollectionType":"MUSIC"},
                {"Id":"2","Name":"Old"},{"Id":"3","Name":"Books","CollectionType":"books"}]}"#,
        ));
        assert_eq!(roots.len(), 2);
        let (folders, tracks) = folder(&root(
            r#"{"Items":[{"Id":"f","Name":"F","IsFolder":true},{"Id":"g","Name":"G","Type":"MusicAlbum"},
                {"Id":"h","Name":"H","IsFolder":"true"},{"Id":"t","Name":"T","Type":"Audio"}]}"#,
        ));
        assert_eq!(folders.len(), 2);
        assert_eq!(tracks.len(), 1);
    }

    #[test]
    fn a_conversion_needs_the_servers_word_and_a_session() {
        let read = |body: &str| conversion(&root(body));
        assert_eq!(
            read(r#"{"MediaSources":[{"SupportsTranscoding":true}],"PlaySessionId":"p1"}"#),
            Some("p1".to_string())
        );
        for refused in [
            // An account that may not convert.
            r#"{"MediaSources":[{"SupportsTranscoding":false}],"PlaySessionId":"p1"}"#,
            r#"{"MediaSources":[{"SupportsTranscoding":"true"}],"PlaySessionId":"p1"}"#,
            r#"{"MediaSources":[{}],"PlaySessionId":"p1"}"#,
            r#"{"MediaSources":[],"PlaySessionId":"p1","ErrorCode":"NoCompatibleStream"}"#,
            r#"{"MediaSources":{},"PlaySessionId":"p1"}"#,
            r#"{"MediaSources":[{"SupportsTranscoding":true}],"PlaySessionId":""}"#,
            r#"{"MediaSources":[{"SupportsTranscoding":true}],"PlaySessionId":7}"#,
            r#"{"MediaSources":[{"SupportsTranscoding":true}]}"#,
            "{}",
        ] {
            assert_eq!(read(refused), None, "{refused}");
        }
    }
}
