//! Replays test/fixtures/local_scan_merge_cases.txt: scans of several
//! folders (some throwing, some partly read, some empty) over a previous
//! catalog, with what `LocalLibraryScanner.scan` made of them before the
//! merge moved here, recorded with the working directory at `/`. The
//! reasons a failed folder gives are Dart's (it classifies the exception)
//! and are checked by test/core/sources/local/local_library_scanner_test.dart.

use super::merge::{self, Entry, RootScan, RootStatus};
use super::roots;
use crate::local_reconcile::{self, ReconcileTrack};
use crate::subsonic::json::{self, Value};

const CASES: &str = include_str!("../../../../test/fixtures/local_scan_merge_cases.txt");

struct Row<'a> {
    uri: &'a str,
    title: String,
    artist: String,
    album: String,
    number: Option<i64>,
    ms: i64,
    stamp: Option<i64>,
    vanished: bool,
}

fn list(v: Option<&Value>) -> &[Value] {
    match v {
        Some(Value::Array(items)) => items,
        _ => &[],
    }
}

fn text(v: Option<&Value>) -> String {
    v.and_then(Value::as_str).unwrap_or("").to_lowercase()
}

fn int(v: Option<&Value>) -> Option<i64> {
    match v {
        Some(Value::Int(i)) => Some(*i),
        _ => None,
    }
}

fn flag(v: Option<&Value>) -> bool {
    matches!(v, Some(Value::Bool(true)))
}

fn rows(v: Option<&Value>) -> Vec<Row<'_>> {
    list(v)
        .iter()
        .map(|t| Row {
            uri: t.get("uri").and_then(Value::as_str).expect("uri"),
            title: text(t.get("title")),
            artist: text(t.get("artist")),
            album: text(t.get("album")),
            number: int(t.get("number")),
            ms: int(t.get("ms")).expect("ms"),
            stamp: int(t.get("stamp")),
            vanished: flag(t.get("vanished")),
        })
        .collect()
}

fn reconcile_track<'a>(row: &'a Row) -> ReconcileTrack<'a> {
    ReconcileTrack {
        uri: row.uri,
        title: &row.title,
        artist: &row.artist,
        album: &row.album,
        album_artist: "",
        album_id: "",
        duration_micros: row.ms * 1000,
        track_number: row.number,
    }
}

fn audio_path(uri: &str) -> &str {
    uri.split("#linthra-cue=").next().unwrap()
}

#[test]
fn replays_every_recorded_merge() {
    let mut n = 0;
    for line in CASES.lines() {
        let c = json::parse(line).expect("case");
        let given: Vec<String> = list(c.get("roots"))
            .iter()
            .map(|r| r.as_str().unwrap().to_owned())
            .collect();
        let effective = roots::normalize(&given, "/");
        let previous_rows: Option<Vec<Row>> = match c.get("previous") {
            Some(Value::Null) | None => None,
            v => Some(rows(v)),
        };
        let scans_json = c.get("scans").expect("scans");
        let scanned_rows: Vec<Option<Vec<Row>>> = effective
            .iter()
            .map(|root| {
                let s = scans_json.get(root).expect("scan");
                s.get("throw").is_none().then(|| rows(s.get("tracks")))
            })
            .collect();
        let scans: Vec<RootScan> = effective
            .iter()
            .zip(&scanned_rows)
            .map(|(root, tracks)| match tracks {
                None => RootScan::Failed,
                Some(tracks) => {
                    let s = scans_json.get(root).unwrap();
                    RootScan::Read {
                        tracks: tracks.iter().map(|t| t.uri).collect(),
                        vanished: tracks
                            .iter()
                            .filter(|t| t.vanished)
                            .map(|t| t.uri)
                            .collect(),
                        unreadable: list(s.get("unreadable"))
                            .iter()
                            .map(|d| d.as_str().unwrap())
                            .collect(),
                        unlocated: flag(s.get("unlocated")),
                        found_no_files: flag(s.get("noFiles")),
                    }
                }
            })
            .collect();
        let previous_uris: Option<Vec<&str>> = previous_rows
            .as_ref()
            .map(|p| p.iter().map(|r| r.uri).collect());
        let accept: Vec<String> = list(c.get("acceptEmpty"))
            .iter()
            .map(|r| r.as_str().unwrap().to_owned())
            .collect();
        let merged = merge::merge(&effective, &scans, previous_uris.as_deref(), &accept, "/");

        let row_of = |e: &Entry| -> (&Row, String) {
            match *e {
                Entry::Scanned { root, index } => (
                    &scanned_rows[root].as_ref().unwrap()[index],
                    format!("s:{}:", effective[root]),
                ),
                Entry::Previous { index } => {
                    (&previous_rows.as_ref().unwrap()[index], "p:".to_owned())
                }
            }
        };
        // The moved-away rows, as LocalLibraryScanner drops them.
        let mut dropped: Vec<usize> = Vec::new();
        let mut gone_calls: Vec<(String, String)> = Vec::new();
        let answers = c.get("gone").filter(|g| **g != Value::Null);
        if let (Some(answers), Some(_)) = (answers, previous_uris.as_deref()) {
            if !merged.unseen.is_empty() {
                let uris: Vec<&str> = merged.entries.iter().map(|e| row_of(e).0.uri).collect();
                let id = |p: usize| {
                    local_reconcile::identity(&reconcile_track(row_of(&merged.entries[p]).0))
                };
                let appeared: Vec<Option<String>> =
                    merged.appeared.iter().map(|&p| id(p)).collect();
                let unseen: Vec<Option<String>> = merged.unseen.iter().map(|&p| id(p)).collect();
                for i in merge::moved_away(&unseen, &appeared) {
                    let p = merged.unseen[i];
                    let uri = uris[p];
                    let Some(root) = roots::owner_of(uri, &effective, "/") else {
                        continue;
                    };
                    let path = audio_path(uri);
                    gone_calls.push((path.to_owned(), root));
                    if answers.get(path) == Some(&Value::Bool(true)) {
                        dropped.push(p);
                    }
                }
            }
        }
        let kept: Vec<&Entry> = merged
            .entries
            .iter()
            .enumerate()
            .filter(|(p, _)| !dropped.contains(p))
            .map(|(_, e)| e)
            .collect();

        let result = c.get("result").expect("result");
        let got_tracks: Vec<(String, Option<i64>)> = kept
            .iter()
            .map(|e| {
                let (row, prefix) = row_of(e);
                // A scan's stamps are keyed by uri: a uri listed twice has
                // the last one given.
                let stamp = match e {
                    Entry::Scanned { root, .. } => scanned_rows[*root]
                        .as_ref()
                        .unwrap()
                        .iter()
                        .rev()
                        .filter(|r| r.uri == row.uri)
                        .find_map(|r| r.stamp),
                    Entry::Previous { .. } => row.stamp,
                };
                (format!("{prefix}{}", row.uri), stamp)
            })
            .collect();
        let want_tracks: Vec<(String, Option<i64>)> = list(result.get("tracks"))
            .iter()
            .map(|t| {
                let pair = list(Some(t));
                (pair[0].as_str().unwrap().to_owned(), int(pair.get(1)))
            })
            .collect();
        assert_eq!(got_tracks, want_tracks, "{line}");

        let want_roots = list(result.get("roots"));
        assert_eq!(merged.roots.len(), want_roots.len(), "{line}");
        for (got, want) in merged.roots.iter().zip(want_roots) {
            assert_eq!(
                got.imported as i64,
                int(want.get("imported")).unwrap(),
                "{line}"
            );
            assert_eq!(
                got.carried_over as i64,
                int(want.get("carried")).unwrap(),
                "{line}"
            );
            let failed = !matches!(want.get("error"), Some(Value::Null) | None);
            assert_eq!(got.status != RootStatus::Read, failed, "{line}");
            if got.status == RootStatus::Empty {
                assert_eq!(
                    want.get("fault").and_then(Value::as_str),
                    Some("empty"),
                    "{line}"
                );
            }
        }
        assert_eq!(
            merged.retention_unavailable,
            flag(result.get("retentionUnavailable")),
            "{line}"
        );
        let mut seen = merged.seen.clone();
        seen.sort();
        let want_seen: Vec<String> = list(result.get("seen"))
            .iter()
            .map(|s| s.as_str().unwrap().to_owned())
            .collect();
        assert_eq!(seen, want_seen, "{line}");
        let want_calls: Vec<(String, String)> = list(result.get("goneCalls"))
            .iter()
            .map(|c| {
                let pair = list(Some(c));
                (
                    pair[0].as_str().unwrap().to_owned(),
                    pair[1].as_str().unwrap().to_owned(),
                )
            })
            .collect();
        assert_eq!(gone_calls, want_calls, "{line}");

        // The reconciliation, over what the merge kept.
        let every_failed = merged.roots.iter().all(|r| r.status != RootStatus::Read);
        let (mut moves, mut removed) = (Vec::new(), Vec::new());
        if let (Some(previous), false) = (previous_rows.as_ref(), every_failed) {
            let refreshed: Vec<bool> = (0..previous.len())
                .map(|i| merged.refreshed_previous.contains(&i))
                .collect();
            let prev: Vec<ReconcileTrack> = previous.iter().map(reconcile_track).collect();
            let scanned: Vec<ReconcileTrack> =
                kept.iter().map(|e| reconcile_track(row_of(e).0)).collect();
            let r = local_reconcile::resolve(&prev, &refreshed, &scanned);
            moves = r
                .moves
                .iter()
                .map(|&(p, s)| (prev[p].uri.to_owned(), scanned[s].uri.to_owned()))
                .collect();
            removed = r.removed.iter().map(|&p| prev[p].uri.to_owned()).collect();
        }
        let want_moves: Vec<(String, String)> = list(result.get("moves"))
            .iter()
            .map(|m| {
                let pair = list(Some(m));
                (
                    pair[0].as_str().unwrap().to_owned(),
                    pair[1].as_str().unwrap().to_owned(),
                )
            })
            .collect();
        let want_removed: Vec<String> = list(result.get("removed"))
            .iter()
            .map(|s| s.as_str().unwrap().to_owned())
            .collect();
        assert_eq!(moves, want_moves, "{line}");
        assert_eq!(removed, want_removed, "{line}");
        assert_eq!(
            int(result.get("rootsScanned")),
            Some(effective.len() as i64),
            "{line}"
        );
        n += 1;
    }
    assert_eq!(n, 1200);
}
