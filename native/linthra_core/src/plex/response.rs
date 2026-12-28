//! Reading what a Plex Media Server and plex.tv answer, for `HttpPlexClient`
//! and `HttpPlexTvClient` (lib/core/sources/plex/), as their Dart readers did
//! (test/fixtures/plex_cases.txt).
//!
//! Plex's fields are read loosely, as Dart read them: a string field takes a
//! string as it is (not trimmed) or a number written out as Dart writes it;
//! a whole-number field takes a number or a numeric string; a flag takes a
//! bool, a number (anything but 0), or `"1"`/`"0"`/`"true"`/`"false"`. A
//! number too large to be a whole number (an infinite one) reads as absent:
//! Dart's `toInt` threw on it, which failed the whole answer.

use crate::dart_num;
use crate::dart_str;
use crate::subsonic::json::{self, Value};

/// The body parsed as JSON, read as Dart read it (UTF-8 with bad bytes
/// replaced, one leading byte order mark dropped). None when it isn't JSON.
pub fn parse(body: &[u8]) -> Option<Value> {
    json::parse_bytes(body)
}

/// A string field: a string as sent, or a number as Dart writes it.
pub fn string(value: Option<&Value>) -> Option<String> {
    match value? {
        Value::String(s) => Some(s.clone()),
        Value::Int(n) => Some(n.to_string()),
        Value::Float(f) => Some(dart_num::double_to_string(*f)),
        _ => None,
    }
}

fn non_empty_string(value: Option<&Value>) -> Option<String> {
    string(value).filter(|s| !s.is_empty())
}

/// A whole-number field: a number (truncated), or a numeric string.
pub fn int(value: Option<&Value>) -> Option<i64> {
    match value? {
        Value::Int(n) => Some(*n),
        Value::Float(f) => dart_num::to_int(*f),
        Value::String(s) => dart_num::int_try_parse(dart_str::trim(s)),
        _ => None,
    }
}

/// A flag field.
pub fn flag(value: Option<&Value>, fallback: bool) -> bool {
    match value {
        Some(Value::Bool(b)) => *b,
        Some(Value::Int(n)) => *n != 0,
        Some(Value::Float(f)) => *f != 0.0,
        Some(Value::String(s)) if s == "1" || s.to_lowercase() == "true" => true,
        Some(Value::String(s)) if s == "0" || s.to_lowercase() == "false" => false,
        _ => fallback,
    }
}

/// A trimmed, non-empty string, none for anything else.
fn trimmed(value: Option<&Value>) -> Option<String> {
    let Some(Value::String(s)) = value else {
        return None;
    };
    let t = dart_str::trim(s);
    (!t.is_empty()).then(|| t.to_string())
}

fn objects(value: Option<&Value>) -> impl Iterator<Item = &Value> {
    let items: &[Value] = match value {
        Some(Value::Array(items)) => items,
        _ => &[],
    };
    items.iter().filter(|v| v.is_object())
}

fn media_container(root: &Value) -> Option<&Value> {
    root.get("MediaContainer").filter(|c| c.is_object())
}

/// `GET /identity`: the server's machine identifier and version.
pub fn identity(root: &Value) -> Option<(String, Option<String>)> {
    let c = media_container(root)?;
    Some((
        non_empty_string(c.get("machineIdentifier"))?,
        string(c.get("version")),
    ))
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Directory {
    pub key: String,
    pub title: String,
    pub kind: Option<String>,
    pub uuid: Option<String>,
    /// Goes up when items are added to the section or leave it, not when one
    /// is edited.
    pub changed_at: Option<i64>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Part {
    pub key: String,
    pub container: Option<String>,
    pub duration: Option<i64>,
    /// The file's bytes.
    pub size: Option<i64>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Media {
    pub container: Option<String>,
    pub parts: Vec<Part>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Metadata {
    pub rating_key: String,
    pub kind: Option<String>,
    pub title: Option<String>,
    pub parent_rating_key: Option<String>,
    pub grandparent_rating_key: Option<String>,
    pub parent_title: Option<String>,
    pub grandparent_title: Option<String>,
    pub original_title: Option<String>,
    pub thumb: Option<String>,
    pub parent_thumb: Option<String>,
    pub duration: Option<i64>,
    pub index: Option<i64>,
    pub year: Option<i64>,
    pub leaf_count: Option<i64>,
    pub media: Vec<Media>,
}

/// A `MediaContainer`: its paging numbers, and the directories and items in
/// it.
#[derive(Debug, Clone, PartialEq, Eq, Default)]
pub struct Container {
    pub size: Option<i64>,
    pub total_size: Option<i64>,
    pub offset: Option<i64>,
    pub directories: Vec<Directory>,
    pub metadata: Vec<Metadata>,
}

/// The `MediaContainer` envelope, or none when there is none: not a Plex
/// answer.
pub fn container(root: &Value) -> Option<Container> {
    let c = media_container(root)?;
    Some(Container {
        size: int(c.get("size")),
        total_size: int(c.get("totalSize")),
        offset: int(c.get("offset")),
        directories: objects(c.get("Directory"))
            .filter_map(|d| {
                Some(Directory {
                    key: non_empty_string(d.get("key"))?,
                    title: string(d.get("title"))?,
                    kind: string(d.get("type")),
                    uuid: string(d.get("uuid")),
                    changed_at: int(d.get("contentChangedAt")),
                })
            })
            .collect(),
        metadata: objects(c.get("Metadata")).filter_map(metadata).collect(),
    })
}

fn metadata(m: &Value) -> Option<Metadata> {
    Some(Metadata {
        rating_key: non_empty_string(m.get("ratingKey"))?,
        kind: string(m.get("type")),
        title: string(m.get("title")),
        parent_rating_key: string(m.get("parentRatingKey")),
        grandparent_rating_key: string(m.get("grandparentRatingKey")),
        parent_title: string(m.get("parentTitle")),
        grandparent_title: string(m.get("grandparentTitle")),
        original_title: string(m.get("originalTitle")),
        thumb: string(m.get("thumb")),
        parent_thumb: string(m.get("parentThumb")),
        duration: int(m.get("duration")),
        index: int(m.get("index")),
        year: int(m.get("year")),
        leaf_count: int(m.get("leafCount")),
        media: objects(m.get("Media"))
            .map(|media| Media {
                container: string(media.get("container")),
                parts: objects(media.get("Part"))
                    .filter_map(|p| {
                        Some(Part {
                            key: non_empty_string(p.get("key"))?,
                            container: string(p.get("container")),
                            duration: int(p.get("duration")),
                            size: int(p.get("size")).filter(|s| *s > 0),
                        })
                    })
                    .collect(),
            })
            .collect(),
    })
}

/// Whether the server agrees to convert a song: its answer to
/// `/music/:/transcode/universal/decision`. Its codes from 1000 up to 2000
/// are the ones that let it play; as the file itself was ruled out, that is a
/// conversion.
pub fn converts(root: &Value) -> bool {
    media_container(root)
        .and_then(|c| int(c.get("generalDecisionCode")))
        .is_some_and(|code| (1000..2000).contains(&code))
}

/// Plex's `streamType` for a lyric stream.
const LYRIC_STREAM: i64 = 4;

/// The first lyric stream of a track's metadata: its key (a path, starting
/// with `/`) and its format.
pub fn lyric_stream(root: &Value) -> Option<(String, Option<String>)> {
    let c = media_container(root)?;
    for item in objects(c.get("Metadata")) {
        for media in objects(item.get("Media")) {
            for part in objects(media.get("Part")) {
                for stream in objects(part.get("Stream")) {
                    if int(stream.get("streamType")) != Some(LYRIC_STREAM) {
                        continue;
                    }
                    match trimmed(stream.get("key")) {
                        Some(key) if key.starts_with('/') => {
                            return Some((key, trimmed(stream.get("format"))));
                        }
                        _ => continue,
                    }
                }
            }
        }
    }
    None
}

/// What a lyric stream's body is.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum LyricBody {
    /// Plex's structured lyrics with timed lines: in time order, lines at the
    /// same time as the document has them.
    Timed(Vec<(String, i64)>),
    /// Structured lyrics without times: their lines, joined, to read as plain
    /// text.
    Plain(String),
    /// Structured lyrics with no line at all.
    Empty,
    /// Not structured: the raw text, as `.lrc` or, for the `txt` format, as
    /// plain text.
    Lrc,
    Txt,
}

pub fn lyric_body(body: &[u8], format: Option<&str>) -> LyricBody {
    let Some(root) = parse(body).filter(Value::is_object) else {
        return if format.is_some_and(|f| f.to_lowercase() == "txt") {
            LyricBody::Txt
        } else {
            LyricBody::Lrc
        };
    };
    let documents = media_container(&root).and_then(|c| match c.get("Lyrics") {
        Some(Value::Array(documents)) => Some(documents),
        _ => None,
    });
    let Some(documents) = documents else {
        return LyricBody::Empty;
    };
    let mut timed: Vec<(String, i64)> = Vec::new();
    let mut plain: Vec<String> = Vec::new();
    for document in documents.iter().filter(|d| d.is_object()) {
        for line in objects(document.get("Line")) {
            let text = line_text(line);
            match line_offset(line).filter(|o| *o >= 0) {
                Some(offset) => timed.push((text, offset)),
                None => plain.push(text),
            }
        }
    }
    if !timed.is_empty() {
        // In the order of the lines' starts as Dart holds them: a Duration of
        // that many milliseconds, kept in microseconds, which wrap for a
        // start past about 292 thousand years.
        timed.sort_by_key(|(_, offset)| offset.wrapping_mul(1000));
        return LyricBody::Timed(timed);
    }
    if plain.is_empty() {
        return LyricBody::Empty;
    }
    LyricBody::Plain(plain.join("\n"))
}

/// A line's text: its spans' text joined, or its own `text` when the spans
/// have none.
fn line_text(line: &Value) -> String {
    let spans: String = objects(line.get("Span"))
        .filter_map(|span| match span.get("text") {
            Some(Value::String(text)) => Some(text.as_str()),
            _ => None,
        })
        .collect();
    if !spans.is_empty() {
        return spans;
    }
    match line.get("text") {
        Some(Value::String(text)) => text.clone(),
        _ => String::new(),
    }
}

/// A line's start in milliseconds: its own, or its first span's.
fn line_offset(line: &Value) -> Option<i64> {
    int(line.get("startOffset"))
        .or_else(|| objects(line.get("Span")).find_map(|span| int(span.get("startOffset"))))
}

/// A PIN to sign in with: its id, its code, and how long it lasts.
pub fn pin(root: &Value) -> Option<(i64, String, Option<i64>)> {
    if !root.is_object() {
        return None;
    }
    Some((
        int(root.get("id"))?,
        non_empty_string(root.get("code"))?,
        int(root.get("expiresIn")),
    ))
}

/// An answer's `authToken`, as sent, when it is a non-empty string.
pub fn auth_token(root: &Value) -> Option<String> {
    match root.get("authToken") {
        Some(Value::String(t)) if !t.is_empty() => Some(t.clone()),
        _ => None,
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Connection {
    pub uri: String,
    pub local: bool,
    pub relay: bool,
    pub protocol: Option<String>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Resource {
    pub name: String,
    pub client_identifier: String,
    pub provides: String,
    pub access_token: Option<String>,
    pub owned: bool,
    pub product_version: Option<String>,
    pub connections: Vec<Connection>,
}

/// `GET /api/v2/resources`: a bare array of the account's servers and
/// clients. None when the answer isn't an array.
pub fn resources(root: &Value) -> Option<Vec<Resource>> {
    let Value::Array(entries) = root else {
        return None;
    };
    Some(
        entries
            .iter()
            .filter(|e| e.is_object())
            .filter_map(|r| {
                Some(Resource {
                    client_identifier: non_empty_string(r.get("clientIdentifier"))?,
                    name: string(r.get("name")).unwrap_or_default(),
                    provides: string(r.get("provides")).unwrap_or_default(),
                    access_token: string(r.get("accessToken")),
                    owned: flag(r.get("owned"), true),
                    product_version: string(r.get("productVersion")),
                    connections: objects(r.get("connections"))
                        .filter_map(|c| {
                            Some(Connection {
                                uri: non_empty_string(c.get("uri"))?,
                                local: flag(c.get("local"), false),
                                relay: flag(c.get("relay"), false),
                                protocol: string(c.get("protocol")),
                            })
                        })
                        .collect(),
                })
            })
            .collect(),
    )
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct HomeUser {
    pub uuid: String,
    pub id: Option<i64>,
    pub title: String,
    pub admin: bool,
    pub restricted: bool,
    pub protected: bool,
}

/// The Plex Home's users: an object's `users`, or a bare array. None when
/// neither is a list.
pub fn home_users(root: &Value) -> Option<Vec<HomeUser>> {
    let users = if root.is_object() {
        root.get("users")?
    } else {
        root
    };
    let Value::Array(entries) = users else {
        return None;
    };
    Some(
        entries
            .iter()
            .filter(|e| e.is_object())
            .filter_map(|u| {
                Some(HomeUser {
                    uuid: non_empty_string(u.get("uuid"))?,
                    id: int(u.get("id")),
                    title: string(u.get("title"))
                        .or_else(|| string(u.get("username")))
                        .unwrap_or_default(),
                    admin: flag(u.get("admin"), false),
                    restricted: flag(u.get("restricted"), false),
                    protected: flag(u.get("protected"), false),
                })
            })
            .collect(),
    )
}

#[cfg(test)]
mod tests {
    use super::*;

    fn read(body: &str) -> Container {
        container(&parse(body.as_bytes()).unwrap()).unwrap()
    }

    #[test]
    fn a_part_or_an_item_without_a_key_is_skipped() {
        let c = read(
            r#"{"MediaContainer":{"Metadata":[{"ratingKey":""},{"ratingKey":7,
            "Media":[{"Part":[{"key":""},{"container":"flac"},{"key":"/p"}]}]}]}}"#,
        );
        assert_eq!(c.metadata.len(), 1);
        assert_eq!(c.metadata[0].rating_key, "7");
        let parts = &c.metadata[0].media[0].parts;
        assert_eq!(parts.len(), 1);
        assert_eq!(parts[0].key, "/p");
    }

    #[test]
    fn numbers_read_as_dart_read_them() {
        let c = read(
            r#"{"MediaContainer":{"size":" 0x1F ","totalSize":1e400,"Metadata":[
            {"ratingKey":1e21,"title":2.0,"duration":"3.5"}]}}"#,
        );
        assert_eq!(c.size, Some(31));
        assert_eq!(c.total_size, None);
        let m = &c.metadata[0];
        assert_eq!(m.rating_key, "1e+21");
        assert_eq!(m.title.as_deref(), Some("2.0"));
        assert_eq!(m.duration, None);
    }

    #[test]
    fn a_conversion_takes_a_code_that_lets_it_play() {
        let read = |body: &str| converts(&parse(body.as_bytes()).unwrap());
        assert!(read(r#"{"MediaContainer":{"generalDecisionCode":1001}}"#));
        assert!(!read(
            r#"{"MediaContainer":{"generalDecisionCode":2000,"generalDecisionText":"Neither direct play nor conversion is available."}}"#
        ));
        assert!(!read(r#"{"MediaContainer":{"generalDecisionCode":4005}}"#));
        assert!(!read(r#"{"MediaContainer":{}}"#));
        assert!(!read(r#"{"generalDecisionCode":1001}"#));
    }
}
