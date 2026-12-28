//! Replays test/fixtures/subsonic_url_cases.txt, the URLs and tokens the Dart
//! builders made before building moved here. Each call maps to its method and parameters as
//! `SubsonicEndpoints` writes them.
//!
//! The file is read when the test runs rather than compiled in: its
//! passwords and salts are test data, kept out of the source.

use super::json::{self, Value};
use super::request::{token, url, Login};

fn cases() -> String {
    let path = concat!(
        env!("CARGO_MANIFEST_DIR"),
        "/../../test/fixtures/subsonic_url_cases.txt"
    );
    std::fs::read_to_string(path).expect("the recorded cases")
}

fn text<'a>(args: &'a Value, key: &str) -> Option<&'a str> {
    args.get(key).and_then(Value::as_str)
}

fn number(args: &Value, key: &str) -> Option<String> {
    match args.get(key) {
        Some(Value::Int(n)) => Some(n.to_string()),
        _ => None,
    }
}

fn list<'a>(args: &'a Value, key: &str) -> Vec<&'a str> {
    match args.get(key) {
        Some(Value::Array(items)) => items.iter().filter_map(Value::as_str).collect(),
        _ => Vec::new(),
    }
}

/// The method and parameters `SubsonicEndpoints` sends for `call`.
fn request(call: &str, args: &Value) -> (&'static str, Vec<(String, String)>) {
    let mut params: Vec<(String, String)> = Vec::new();
    let mut add = |name: &str, value: Option<&str>| {
        if let Some(value) = value {
            params.push((name.to_string(), value.to_string()));
        }
    };
    let id = text(args, "id");
    let method = match call {
        "ping" => "ping",
        "extensions" => "getOpenSubsonicExtensions",
        "artists" => "getArtists",
        "albumList" => {
            add("type", Some("alphabeticalByName"));
            add("size", number(args, "size").as_deref());
            add("offset", number(args, "offset").as_deref());
            "getAlbumList2"
        }
        "album" => {
            add("id", id);
            "getAlbum"
        }
        "lyricsById" => {
            add("id", id);
            "getLyricsBySongId"
        }
        "lyrics" => {
            add("artist", text(args, "artist"));
            add("title", text(args, "title"));
            "getLyrics"
        }
        "scrobble" => {
            add("id", id);
            let submission = matches!(args.get("submission"), Some(Value::Bool(true)));
            add(
                "submission",
                Some(if submission { "true" } else { "false" }),
            );
            "scrobble"
        }
        "starred" => "getStarred2",
        "star" => {
            add("id", id);
            "star"
        }
        "unstar" => {
            add("id", id);
            "unstar"
        }
        "playlists" => "getPlaylists",
        "playlist" => {
            add("id", id);
            "getPlaylist"
        }
        "createPlaylist" => {
            add("name", text(args, "name"));
            add("playlistId", id);
            for song in list(args, "songs") {
                add("songId", Some(song));
            }
            "createPlaylist"
        }
        "updatePlaylist" => {
            add("playlistId", id);
            add("name", text(args, "name"));
            for song in list(args, "songs") {
                add("songIdToAdd", Some(song));
            }
            for index in list(args, "remove") {
                add("songIndexToRemove", Some(index));
            }
            "updatePlaylist"
        }
        "deletePlaylist" => {
            add("id", id);
            "deletePlaylist"
        }
        "stream" => {
            add("id", id);
            "stream"
        }
        "download" => {
            add("id", id);
            "download"
        }
        "coverArt" => {
            add("id", id);
            add("size", number(args, "size").as_deref());
            "getCoverArt"
        }
        "folders" => "getMusicFolders",
        "indexes" => {
            add("musicFolderId", id);
            "getIndexes"
        }
        "directory" => {
            add("id", id);
            "getMusicDirectory"
        }
        other => panic!("unknown call {other}"),
    };
    (method, params)
}

#[test]
fn every_recorded_url_and_token_is_built_the_same() {
    let cases = cases();
    let mut count = 0;
    for line in cases.lines() {
        let case = json::parse(line).expect("a JSON case");
        let call = text(&case, "call").expect("call");
        let args = case.get("args").expect("args");
        let expected = text(&case, "url").expect("url");
        let built = if call == "token" {
            token(
                text(args, "password").expect("password"),
                text(args, "salt").expect("salt"),
            )
        } else {
            let login = match text(args, "password") {
                Some(password) => Login::Password(password),
                None => Login::Token {
                    token: text(args, "token").expect("token"),
                    salt: text(args, "salt").expect("salt"),
                },
            };
            let (method, params) = request(call, args);
            let params: Vec<(&str, &str)> = params
                .iter()
                .map(|(n, v)| (n.as_str(), v.as_str()))
                .collect();
            url(
                text(args, "base").expect("base"),
                method,
                text(args, "user").expect("user"),
                login,
                &params,
            )
        };
        assert_eq!(built, expected, "{line}");
        count += 1;
    }
    assert!(count > 900, "only {count} cases");
}
