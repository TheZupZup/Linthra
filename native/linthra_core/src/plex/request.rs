//! The requests: what a Plex Media Server and plex.tv are asked, and what
//! their HTTP status means.
//!
//! The paths are written here and joined to the server's address in Dart,
//! which parses the whole (`PlexEndpoints._join`): a path from the server
//! (a part's key, a cover's) goes in as the server sent it, as it always
//! has. Every query is written here, each parameter encoded as Dart's `Uri`
//! encoded them, so every URL is the one the app sent before
//! (test/fixtures/plex_url_cases.txt). So is the token: put in the query of
//! the URLs handed to the player and the image cache (the only ones that
//! carry it), any token the server's path already named dropped first.

use crate::url::{self, Query};

/// The `X-Plex-Token` parameter and header.
pub const TOKEN_PARAM: &str = "X-Plex-Token";

const SECTIONS_PATH: &str = "/library/sections";
const METADATA_PATH: &str = "/library/metadata";
const PHOTO_TRANSCODE_PATH: &str = "/photo/:/transcode";
const LIBRARY_IDENTIFIER: &str = "com.plexapp.plugins.library";

fn query(params: &[(&str, &str)]) -> String {
    let mut q = Query::default();
    for (name, value) in params {
        q.add(name, value);
    }
    q.as_str().to_string()
}

/// A section's items: its path, and the query asking for one kind of item,
/// a page of them when `start` and `size` are given.
pub fn section_items(
    section_key: &str,
    item_type: i64,
    start: Option<i64>,
    size: Option<i64>,
) -> (String, String) {
    let item_type = item_type.to_string();
    let start = start.map(|s| s.to_string());
    let size = size.map(|s| s.to_string());
    let mut params = vec![("type", item_type.as_str())];
    if let Some(start) = &start {
        params.push(("X-Plex-Container-Start", start));
    }
    if let Some(size) = &size {
        params.push(("X-Plex-Container-Size", size));
    }
    (format!("{SECTIONS_PATH}/{section_key}/all"), query(&params))
}

/// One item's path.
pub fn metadata(rating_key: &str) -> String {
    format!("{METADATA_PATH}/{rating_key}")
}

/// How a song is asked for in less than its original size: HLS, AAC in
/// MPEG-TS, in pieces of three seconds (the server's own default is one,
/// which a distant server can't keep up with).
///
/// The server refuses a conversion it wasn't asked to decide on first, starts
/// it when the index is read, and stops the account's last one then: the next
/// song's index must not be read while this one still plays.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Conversion {
    /// Asks whether the server would.
    pub decision: String,
    /// What the player opens. It names the index.
    pub start: String,
    pub index: String,
    /// The query of the first two.
    pub query: String,
}

const CONVERT_PATH: &str = "/music/:/transcode/universal";

/// What the converted song may be. The server knows no profile for a player
/// like this one, so it is asked as its generic one, told what plays.
const CONVERT_PROFILE: &str = "add-transcode-target(type=musicProfile&context=streaming\
    &protocol=hls&container=mpegts&audioCodec=aac)\
    +add-limitation(scope=musicCodec&scopeName=aac&type=upperBound&name=audio.channels&value=2)";

pub fn conversion(
    rating_key: &str,
    session: &str,
    client_identifier: &str,
    product: &str,
    max_kbps: u32,
) -> Conversion {
    let path = metadata(rating_key);
    let kbps = max_kbps.to_string();
    let query = query(&[
        ("path", &path),
        ("mediaIndex", "0"),
        ("partIndex", "0"),
        ("protocol", "hls"),
        ("directPlay", "0"),
        ("directStream", "0"),
        ("directStreamAudio", "0"),
        ("musicBitrate", &kbps),
        ("secondsPerSegment", "3"),
        ("session", session),
        ("X-Plex-Session-Identifier", session),
        ("X-Plex-Client-Identifier", client_identifier),
        ("X-Plex-Product", product),
        ("X-Plex-Platform", "Generic"),
        ("X-Plex-Client-Profile-Extra", CONVERT_PROFILE),
    ]);
    Conversion {
        decision: format!("{CONVERT_PATH}/decision"),
        start: format!("{CONVERT_PATH}/start.m3u8"),
        index: format!("{CONVERT_PATH}/session/{session}/base/index.m3u8"),
        query,
    }
}

/// The query of a playback report on `/:/timeline`.
pub fn timeline(rating_key: &str, state: &str, time_ms: i64, duration_ms: Option<i64>) -> String {
    let key = metadata(rating_key);
    let time = time_ms.to_string();
    let duration = duration_ms.map(|d| d.to_string());
    let mut params = vec![
        ("ratingKey", rating_key),
        ("key", key.as_str()),
        ("identifier", LIBRARY_IDENTIFIER),
        ("state", state),
        ("time", time.as_str()),
    ];
    if let Some(duration) = &duration {
        params.push(("duration", duration));
    }
    query(&params)
}

/// A cover sized `size` pixels square by the server's photo transcoder: its
/// path and query. None for the cover as it is: no size asked, or a path
/// that already is a transcode (whose own size wins).
pub fn cover_art(thumb_path: &str, size: Option<i64>) -> Option<(String, String)> {
    let size = size.filter(|s| *s > 0)?;
    let path = thumb_path.split_once('?').map_or(thumb_path, |(p, _)| p);
    if path == PHOTO_TRANSCODE_PATH {
        return None;
    }
    let size = size.to_string();
    let q = query(&[
        ("width", &size),
        ("height", &size),
        ("minSize", "1"),
        ("upscale", "1"),
        ("url", thumb_path),
    ]);
    Some((PHOTO_TRANSCODE_PATH.to_string(), q))
}

/// A part's query asking for the file as a download; `query` the part's own,
/// none when its URL has no `?`.
pub fn download(query: Option<&str>) -> String {
    match query {
        Some(q) => format!("{q}&download=1"),
        None => "download=1".to_string(),
    }
}

/// `query` with `token` as its `X-Plex-Token`, last: any parameter already
/// naming a token (in any case, escaped or not) dropped, so there is one,
/// and it is this one.
pub fn with_token(query: &str, token: &str) -> String {
    let mut out = String::with_capacity(query.len() + token.len() + 16);
    for pair in query.split('&') {
        if pair.is_empty() || names_token(pair) {
            continue;
        }
        if !out.is_empty() {
            out.push('&');
        }
        out.push_str(pair);
    }
    if !out.is_empty() {
        out.push('&');
    }
    out.push_str(TOKEN_PARAM);
    out.push('=');
    url::query_component(&mut out, token);
    out
}

/// Whether a `name=value` pair's name is the token's, decoded as Dart's
/// `Uri.decodeQueryComponent` decodes it; a name that doesn't decode isn't.
fn names_token(pair: &str) -> bool {
    let raw = pair.split_once('=').map_or(pair, |(name, _)| name);
    decode_query_component(raw)
        .is_some_and(|name| name.to_lowercase() == TOKEN_PARAM.to_lowercase())
}

fn decode_query_component(text: &str) -> Option<String> {
    let bytes = text.as_bytes();
    if !bytes.iter().any(|b| *b > 127 || *b == b'%' || *b == b'+') {
        return Some(text.to_string());
    }
    let mut out = Vec::with_capacity(bytes.len());
    let mut i = 0;
    while let Some(&b) = bytes.get(i) {
        match b {
            128.. => return None,
            b'%' => {
                let pair = bytes.get(i + 1..i + 3)?;
                let hex = std::str::from_utf8(pair).ok()?;
                out.push(
                    u8::from_str_radix(hex, 16)
                        .ok()
                        .filter(|_| pair.iter().all(u8::is_ascii_hexdigit))?,
                );
                i += 3;
                continue;
            }
            b'+' => out.push(b' '),
            _ => out.push(b),
        }
        i += 1;
    }
    let decoded = String::from_utf8(out).ok()?;
    // Dart's UTF-8 decoder drops a leading byte order mark.
    Some(
        decoded
            .strip_prefix('\u{FEFF}')
            .map(str::to_string)
            .unwrap_or(decoded),
    )
}

/// `text` with every `X-Plex-Token=…` value (the name in any ASCII case,
/// the value up to a `&`, `#` or whitespace) replaced by `<redacted>`.
pub fn redact_token(text: &str) -> String {
    let lower_name = "x-plex-token=";
    let mut out = String::with_capacity(text.len());
    let mut rest = text;
    while let Some(at) = find_ascii_ci(rest, lower_name) {
        let (before, from) = rest.split_at(at);
        out.push_str(before);
        out.push_str(TOKEN_PARAM);
        out.push_str("=<redacted>");
        let value = from.get(lower_name.len()..).unwrap_or("");
        let end = value
            .char_indices()
            .find(|(_, c)| *c == '&' || *c == '#' || is_js_space(*c))
            .map_or(value.len(), |(i, _)| i);
        rest = value.get(end..).unwrap_or("");
    }
    out.push_str(rest);
    out
}

fn find_ascii_ci(haystack: &str, lower_needle: &str) -> Option<usize> {
    let h = haystack.as_bytes();
    let n = lower_needle.as_bytes();
    (0..=h.len().checked_sub(n.len())?).find(|&i| {
        h.get(i..i + n.len())
            .is_some_and(|w| w.eq_ignore_ascii_case(n))
    })
}

/// A regular expression's `\s`, as Dart's (JavaScript's) reads it.
fn is_js_space(c: char) -> bool {
    matches!(
        c,
        '\t' | '\n' | '\u{0B}' | '\u{0C}' | '\r' | ' ' | '\u{A0}' | '\u{1680}' | '\u{2000}'
            ..='\u{200A}'
                | '\u{2028}'
                | '\u{2029}'
                | '\u{202F}'
                | '\u{205F}'
                | '\u{3000}'
                | '\u{FEFF}'
    )
}

/// plex.tv: the path (and query) switching to the home user `uuid`, with the
/// profile's `pin` when it has one.
pub fn tv_switch_user(uuid: &str, pin: Option<&str>) -> String {
    let mut out = String::from("/api/v2/home/users/");
    url::component(&mut out, uuid);
    out.push_str("/switch");
    if let Some(pin) = pin.filter(|p| !p.is_empty()) {
        out.push_str("?pin=");
        url::component(&mut out, pin);
    }
    out
}

/// plex.tv's sign-in page: the parameters it reads from the fragment.
pub fn tv_auth_app(client_identifier: &str, code: &str, product: &str) -> String {
    let mut out = String::from("clientID=");
    url::component(&mut out, client_identifier);
    out.push_str("&code=");
    url::component(&mut out, code);
    out.push_str("&context%5Bdevice%5D%5Bproduct%5D=");
    url::component(&mut out, product);
    out
}

/// Which request an HTTP status answered.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Call {
    /// An API call to the user's server.
    Server,
    /// A lyric stream's content: gone (404) means no lyrics.
    Lyric,
    /// plex.tv.
    Tv,
    /// plex.tv, polling a PIN: gone (404) means it expired.
    TvPin,
}

/// What an HTTP status means.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Status {
    Ok,
    /// Nothing there, which is an answer (no lyrics).
    Missing,
    Unauthorized,
    NotFound,
    /// Transient: the server failed, timed out or throttled.
    ServerError,
    /// Not a Plex server's answer.
    NotPlex,
    SignInRejected,
    SignInExpired,
    PlexTvError,
    PlexTvUnexpected,
}

pub fn status(call: Call, code: i64) -> Status {
    if (200..300).contains(&code) {
        return Status::Ok;
    }
    match call {
        Call::Lyric if code == 404 => Status::Missing,
        Call::TvPin if code == 404 => Status::SignInExpired,
        Call::Server | Call::Lyric => match code {
            401 | 403 => Status::Unauthorized,
            404 => Status::NotFound,
            // A request timeout or a rate limit (a reverse proxy throttling
            // a large section walk) is transient, not a wrong address.
            408 | 429 | 500.. => Status::ServerError,
            // Another 4xx (a wrong path, a proxy's) usually means the
            // address isn't a Plex API root.
            _ => Status::NotPlex,
        },
        Call::Tv | Call::TvPin => match code {
            401 | 403 => Status::SignInRejected,
            500.. => Status::PlexTvError,
            _ => Status::PlexTvUnexpected,
        },
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_token_replaces_any_already_named() {
        assert_eq!(with_token("", "t"), "X-Plex-Token=t");
        assert_eq!(
            with_token("a=1&x-plex-token=old&&b", "a b"),
            "a=1&b&X-Plex-Token=a+b"
        );
        assert_eq!(with_token("X%2DPlex-Token=old&c", "t"), "c&X-Plex-Token=t");
        assert_eq!(
            with_token("%zz=1&X-Plex-Tok%=2", "t"),
            "%zz=1&X-Plex-Tok%=2&X-Plex-Token=t"
        );
    }

    #[test]
    fn a_conversion_names_the_song_the_limit_and_its_own_session() {
        let c = conversion("3", "s1", "dev 1", "Linthra", 64);
        assert_eq!(c.decision, "/music/:/transcode/universal/decision");
        assert_eq!(
            c.index,
            "/music/:/transcode/universal/session/s1/base/index.m3u8"
        );
        for part in [
            "path=%2Flibrary%2Fmetadata%2F3&",
            "&musicBitrate=64&",
            "&directPlay=0&",
            "&session=s1&",
            "&X-Plex-Client-Identifier=dev+1&",
            "protocol%3Dhls%26container%3Dmpegts%26audioCodec%3Daac%29%2Badd-limitation",
        ] {
            assert!(c.query.contains(part), "{part} in {}", c.query);
        }
        assert!(!c.query.contains("%0A") && !c.query.contains("++"));
    }

    #[test]
    fn a_token_is_redacted_whatever_its_case() {
        assert_eq!(
            redact_token("GET /x?a=1&x-PLEX-token=abc&b=2 x-plex-token= X-Plex-Token=q#f"),
            "GET /x?a=1&X-Plex-Token=<redacted>&b=2 X-Plex-Token=<redacted> X-Plex-Token=<redacted>#f"
        );
        assert_eq!(redact_token("x-plex-token"), "x-plex-token");
    }

    #[test]
    fn statuses() {
        assert_eq!(status(Call::Server, 204), Status::Ok);
        assert_eq!(status(Call::Server, 403), Status::Unauthorized);
        assert_eq!(status(Call::Server, 404), Status::NotFound);
        assert_eq!(status(Call::Lyric, 404), Status::Missing);
        assert_eq!(status(Call::Server, 429), Status::ServerError);
        assert_eq!(status(Call::Server, 418), Status::NotPlex);
        assert_eq!(status(Call::Server, 301), Status::NotPlex);
        assert_eq!(status(Call::Tv, 404), Status::PlexTvUnexpected);
        assert_eq!(status(Call::TvPin, 404), Status::SignInExpired);
        assert_eq!(status(Call::TvPin, 503), Status::PlexTvError);
        assert_eq!(status(Call::Tv, 429), Status::PlexTvUnexpected);
    }
}
