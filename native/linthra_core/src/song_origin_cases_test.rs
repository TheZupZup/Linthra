//! Replays test/fixtures/song_origin_cases.txt, recorded from the Dart song
//! origin rules (lib/core/services/song_origins.dart) before they moved
//! here; the Dart side (test/core/services/song_origin_cases_test.dart)
//! replays it too, through the calls the app makes.

use crate::playlists::Key;
use crate::song_origins::{
    history_key, scheme_of, settle, split_history_key, unsettled, Origins, Scheme, Session, State,
    SCHEMES,
};

const CASES: &str = include_str!("../../../test/fixtures/song_origin_cases.txt");

/// `-` is none, otherwise `'` then the text, `\\` a backslash and `\0` a NUL.
fn text(field: &str) -> Option<Key> {
    if field == "-" {
        return None;
    }
    let body = field
        .strip_prefix('\'')
        .unwrap_or_else(|| panic!("bad text {field:?}"));
    let mut out = String::new();
    let mut chars = body.chars();
    while let Some(c) = chars.next() {
        if c != '\\' {
            out.push(c);
            continue;
        }
        match chars.next() {
            Some('\\') => out.push('\\'),
            Some('0') => out.push('\0'),
            other => panic!("bad escape {other:?} in {field:?}"),
        }
    }
    Some(out.encode_utf16().collect())
}

fn some(field: &str) -> Key {
    text(field).unwrap_or_else(|| panic!("missing text {field:?}"))
}

fn texts(field: &str) -> Vec<Key> {
    if field.is_empty() {
        return Vec::new();
    }
    field.split('|').map(some).collect()
}

/// `-` is none, `{}` empty, otherwise `key=value` pairs.
fn map(field: &str) -> Option<Vec<(Key, Key)>> {
    match field {
        "-" => None,
        "{}" => Some(Vec::new()),
        _ => Some(
            field
                .split('|')
                .map(|pair| {
                    let (k, v) = pair.split_once('=').expect("pair");
                    (some(k), some(v))
                })
                .collect(),
        ),
    }
}

fn flag(field: &str) -> bool {
    match field {
        "y" => true,
        "n" => false,
        other => panic!("bad flag {other:?}"),
    }
}

fn positions(field: &str) -> Vec<usize> {
    if field.is_empty() {
        return Vec::new();
    }
    field.split(' ').map(|p| p.parse().unwrap()).collect()
}

fn view(field: &str) -> Origins {
    let f: Vec<&str> = field.split(',').collect();
    assert_eq!(f.len(), 6, "bad view {field:?}");
    let state = |at: usize| State {
        binds: flag(f[at]),
        current: text(f[at + 1]),
        legacy: text(f[at + 2]),
    };
    Origins {
        states: [state(0), state(3)],
    }
}

fn prefix(scheme: Option<Scheme>) -> Option<Key> {
    scheme.map(|s| s.prefix().encode_utf16().collect())
}

fn replay_ref(f: &[&str]) {
    let origins = view(f[1]);
    let uri = some(f[2]);
    let origin = text(f[3]);
    assert_eq!(prefix(scheme_of(&uri)), text(f[4]), "scheme");
    assert_eq!(origins.binds(&uri), flag(f[5]), "binds");
    assert_eq!(
        origins.matches(&uri, origin.as_deref()),
        flag(f[6]),
        "matches"
    );
    assert_eq!(
        origins.to_record(&uri).map(<[u16]>::to_vec),
        text(f[7]),
        "to record"
    );
    assert_eq!(origins.history_key_to_record(&uri), text(f[8]), "counted");
    assert_eq!(history_key(&uri, origin.as_deref()), some(f[9]), "key");
    let (split_uri, split_origin) = split_history_key(&uri);
    let (want_uri, want_origin) = f[10].split_once('|').expect("split");
    assert_eq!(Some(split_uri.to_vec()), text(want_uri), "split uri");
    assert_eq!(
        split_origin.map(<[u16]>::to_vec),
        text(want_origin),
        "split origin"
    );
}

fn stats(field: &str) -> Vec<(u64, u64)> {
    if field.is_empty() {
        return Vec::new();
    }
    field
        .split(' ')
        .map(|s| {
            let (count, last) = s.split_once(':').expect("stat");
            (count.parse().unwrap(), last.parse().unwrap())
        })
        .collect()
}

/// Folds the counted keys as `DefaultPlayHistoryRepository` does: by uri,
/// counts added, the latest play kept, in first-seen order.
fn replay_history(f: &[&str]) {
    let origins = view(f[1]);
    let keys = texts(f[2]);
    let plays = stats(f[3]);
    let mut seen: Vec<(Key, (u64, u64))> = Vec::new();
    for (i, end) in origins.history_here(&keys).into_iter().enumerate() {
        let Some(end) = end else { continue };
        let uri = keys[i][..end].to_vec();
        match seen.iter_mut().find(|(u, _)| *u == uri) {
            Some((_, (count, last))) => {
                *count += plays[i].0;
                *last = (*last).max(plays[i].1);
            }
            None => seen.push((uri, plays[i])),
        }
    }
    let uris: Vec<Key> = seen.iter().map(|(u, _)| u.clone()).collect();
    let got: Vec<(u64, u64)> = seen.into_iter().map(|(_, s)| s).collect();
    assert_eq!(uris, texts(f[4]), "uris");
    assert_eq!(got, stats(f[5]), "stats");
}

fn replay_playlist(f: &[&str]) {
    let origins = view(f[1]);
    let synced = flag(f[2]);
    let owner = text(f[3]);
    let songs = texts(f[4]);
    let recorded = map(f[5]).expect("recorded");
    let here: Vec<usize> = songs
        .iter()
        .enumerate()
        .filter(|(_, uri)| {
            let origin = if synced {
                owner.as_deref()
            } else {
                recorded
                    .iter()
                    .find(|(k, _)| k == *uri)
                    .map(|(_, v)| v.as_slice())
            };
            origins.matches(uri, origin)
        })
        .map(|(i, _)| i)
        .collect();
    assert_eq!(here, positions(f[6]), "here");
    let mut with: Vec<(Key, Key)> = Vec::new();
    for uri in &songs {
        let Some(origin) = origins.to_record(uri) else {
            continue;
        };
        match with.iter_mut().find(|(k, _)| k == uri) {
            Some((_, v)) => *v = origin.to_vec(),
            None => with.push((uri.clone(), origin.to_vec())),
        }
    }
    assert_eq!(Some(with), map(f[7]), "recorded for an add");
    let bound: Vec<usize> = songs
        .iter()
        .enumerate()
        .filter(|(_, uri)| origins.binds(uri))
        .map(|(i, _)| i)
        .collect();
    assert_eq!(bound, positions(f[8]), "bound");
}

/// Asks the sessions as `SessionSongOrigins.settleLegacy` does: only for
/// the unsettled schemes, the failed restore only while signed out.
fn replay_settle(f: &[&str]) {
    let signed_in: Vec<Option<Key>> = f[2].split(',').map(text).collect();
    let failed: Vec<bool> = f[3].split(',').map(flag).collect();
    let Some(stored) = map(f[1]) else {
        // An unreadable record: Dart settles nothing and asks nobody.
        assert_eq!((f[4], f[5], f[6]), ("-", "-,-", ""));
        return;
    };
    let mut asked: Vec<String> = Vec::new();
    let mut sessions: [Option<Session>; 2] = Default::default();
    for scheme in unsettled(&stored) {
        let slot = SCHEMES.iter().position(|&s| s == scheme).unwrap();
        asked.push(format!("in:{}", scheme.prefix()));
        let origin = signed_in[slot].clone();
        let restore_failed = origin.is_none() && {
            asked.push(format!("failed:{}", scheme.prefix()));
            failed[slot]
        };
        sessions[slot] = Some(Session {
            signed_in: origin,
            restore_failed,
        });
    }
    let out = settle(&stored, &sessions);
    let saved = if out.added.is_empty() {
        None
    } else {
        let mut all = stored.clone();
        all.extend(
            out.added
                .iter()
                .map(|(s, o)| (prefix(Some(*s)).unwrap(), o.clone())),
        );
        Some(all)
    };
    assert_eq!(saved, map(f[4]), "saved");
    let legacy: Vec<Option<Key>> = f[5].split(',').map(text).collect();
    assert_eq!(out.legacy.to_vec(), legacy, "legacy");
    assert_eq!(asked.join(" "), f[6], "asked");
}

#[test]
fn every_recorded_origin_rule_answers_the_same() {
    let mut replayed = std::collections::HashMap::new();
    for line in CASES.lines() {
        if line.is_empty() || line.starts_with('#') {
            continue;
        }
        let f: Vec<&str> = line.split('\t').collect();
        let check = std::panic::catch_unwind(|| match f[0] {
            "ref" => replay_ref(&f),
            "history" => replay_history(&f),
            "playlist" => replay_playlist(&f),
            "settle" => replay_settle(&f),
            other => panic!("unknown case {other:?}"),
        });
        assert!(check.is_ok(), "differs: {line}");
        *replayed.entry(f[0]).or_insert(0) += 1;
    }
    assert!(replayed["ref"] >= 6000, "{replayed:?}");
    assert!(replayed["history"] >= 1500, "{replayed:?}");
    assert!(replayed["playlist"] >= 1500, "{replayed:?}");
    assert!(replayed["settle"] >= 900, "{replayed:?}");
}
