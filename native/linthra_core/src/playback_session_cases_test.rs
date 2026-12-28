//! Replays test/fixtures/playback_session_cases.txt: what the Dart session
//! reader made of each uri, cover reference and record, before the rules
//! moved here.
//!
//! A record's cover references are left out of the comparison: Dart parses
//! them as a `Uri` and asks [is_persistable_artwork] for the verdict
//! (test/core/models/persisted_artwork_credentials_test.dart).

use crate::playback_session::{
    is_logical_track_uri, is_persistable_artwork, read, read_candidates, Session, Track,
};
use crate::subsonic::json::{self, Value};

const CASES: &str = include_str!("../../../test/fixtures/playback_session_cases.txt");

fn int(n: i64) -> Value {
    Value::Int(n)
}

fn string(s: &str) -> Value {
    Value::String(s.to_string())
}

/// A track as the Dart `toJson` wrote it, without its cover.
fn track_json(t: &Track) -> Value {
    let mut out = vec![
        ("id".to_string(), string(&t.id)),
        ("title".to_string(), string(&t.title)),
        ("uri".to_string(), string(&t.uri)),
    ];
    for (key, value) in [
        ("artist", &t.artist),
        ("album", &t.album),
        ("albumId", &t.album_id),
        ("albumArtist", &t.album_artist),
    ] {
        if let Some(value) = value {
            out.push((key.to_string(), string(value)));
        }
    }
    out.push(("durationMs".to_string(), int(t.duration_us / 1000)));
    if let Some(n) = t.track_number {
        out.push(("trackNumber".to_string(), int(n)));
    }
    if let Some(us) = t.cue_start_us {
        out.push(("cueStartMs".to_string(), int(us / 1000)));
    }
    if let Some(us) = t.cue_end_us {
        out.push(("cueEndMs".to_string(), int(us / 1000)));
    }
    Value::Object(out)
}

fn session_json(s: &Session) -> Value {
    let repeat = ["off", "all", "one"][usize::from(s.repeat)];
    let mut out = vec![
        ("v".to_string(), int(1)),
        (
            "i".to_string(),
            int(i64::try_from(s.current_index).unwrap()),
        ),
        ("p".to_string(), int(s.position_us / 1000)),
        ("s".to_string(), Value::Bool(s.shuffle)),
        ("r".to_string(), string(repeat)),
        (
            "t".to_string(),
            Value::Array(s.tracks.iter().map(track_json).collect()),
        ),
    ];
    if let Some(order) = &s.original_order {
        out.push((
            "o".to_string(),
            Value::Array(order.iter().map(track_json).collect()),
        ));
    }
    if let Some(owners) = &s.owners {
        out.push((
            "a".to_string(),
            Value::Object(owners.iter().map(|(k, v)| (k.clone(), string(v))).collect()),
        ));
    }
    Value::Object(out)
}

/// `value` without the `artwork` of any track.
fn without_artwork(value: Value) -> Value {
    match value {
        Value::Object(entries) => Value::Object(
            entries
                .into_iter()
                .filter(|(k, _)| k != "artwork")
                .map(|(k, v)| (k, without_artwork(v)))
                .collect(),
        ),
        Value::Array(items) => Value::Array(items.into_iter().map(without_artwork).collect()),
        other => other,
    }
}

#[test]
fn every_recorded_case_reads_the_same() {
    let (mut uris, mut arts, mut sessions) = (0, 0, 0);
    for line in CASES.lines() {
        let case = json::parse(line).expect("a JSON case");
        let kind = case.get("k").and_then(Value::as_str).expect("kind");
        let want_ok = matches!(case.get("ok"), Some(Value::Bool(true)));
        match kind {
            "uri" => {
                let uri = case.get("u").and_then(Value::as_str).expect("uri");
                assert_eq!(is_logical_track_uri(uri), want_ok, "uri {uri:?}");
                uris += 1;
            }
            "art" => {
                let get = |k: &str| case.get(k).and_then(Value::as_str).expect("part");
                assert_eq!(
                    is_persistable_artwork(get("u"), get("ui"), get("q")),
                    want_ok,
                    "art {line}"
                );
                arts += 1;
            }
            "session" => {
                let text = case.get("doc").and_then(Value::as_str).expect("doc");
                let doc = json::parse(text).expect("a document");
                let allowed: Option<Vec<&str>> = match case.get("allowed") {
                    Some(Value::Array(items)) => {
                        Some(items.iter().map(|v| v.as_str().expect("uri")).collect())
                    }
                    _ => None,
                };
                let (tracks_ok, order_ok) = match &allowed {
                    None => (None, None),
                    Some(allowed) => {
                        let verdicts = |tracks: &[Track]| -> Vec<bool> {
                            tracks
                                .iter()
                                .map(|t| allowed.contains(&t.uri.as_str()))
                                .collect()
                        };
                        match read_candidates(&doc) {
                            Some((t, o)) => (Some(verdicts(&t)), Some(verdicts(&o))),
                            None => (Some(Vec::new()), Some(Vec::new())),
                        }
                    }
                };
                let got = read(&doc, tracks_ok.as_deref(), order_ok.as_deref())
                    .map(|s| without_artwork(session_json(&s)));
                let want = match case.get("want") {
                    Some(Value::String(w)) => {
                        Some(without_artwork(json::parse(w).expect("a record")))
                    }
                    _ => None,
                };
                assert_eq!(got, want, "session {text}");
                sessions += 1;
            }
            other => panic!("unknown case kind {other}"),
        }
    }
    assert!(
        uris > 1500 && arts > 1000 && sessions == 2500,
        "{uris} {arts} {sessions}"
    );
}
