//! Replays test/fixtures/playlist_add_cases.txt, recorded from the Dart
//! `PlaylistAddPlan` (lib/features/playlists/playlist_add.dart) before its
//! rules moved here; the Dart plan
//! (test/features/playlists/playlist_add_cases_test.dart) replays it too.
//!
//! One answer differs on purpose: the Dart plan counted an empty uri offered
//! to a device playlist as new, while the repository (`add_tracks`) never
//! adds one, so the line told of a song that never landed. It is addable
//! still, but never added.

use crate::playlists::{accepts, plan_add, Key, Source};

const CASES: &str = include_str!("../../../test/fixtures/playlist_add_cases.txt");

fn source(field: &str) -> Source {
    match field {
        "local" => Source::Local,
        "jellyfin" => Source::Jellyfin,
        "subsonic" => Source::Subsonic,
        other => panic!("unknown source {other:?}"),
    }
}

fn songs(field: &str) -> Vec<Key> {
    if field == "-" {
        return Vec::new();
    }
    field
        .split('|')
        .map(|s| {
            if s == "~" {
                Vec::new()
            } else {
                s.encode_utf16().collect()
            }
        })
        .collect()
}

fn positions(field: &str) -> Vec<usize> {
    if field == "-" {
        return Vec::new();
    }
    field.split(' ').map(|p| p.parse().unwrap()).collect()
}

#[test]
fn every_recorded_add_plans_the_same() {
    let mut replayed = 0;
    let mut empty_uri_cases = 0;
    for line in CASES.lines() {
        if line.is_empty() || line.starts_with('#') {
            continue;
        }
        let f: Vec<&str> = line.split('\t').collect();
        assert_eq!(f.len(), 5, "bad line {line:?}");
        let source = source(f[0]);
        let offered = songs(f[2]);
        let plan = plan_add(source, &songs(f[1]), &offered);
        let mut added = positions(f[4]);
        let before = added.len();
        added.retain(|&i| !offered[i].is_empty());
        if added.len() != before {
            empty_uri_cases += 1;
        }
        assert_eq!(plan.addable, positions(f[3]), "addable: {line}");
        assert_eq!(plan.added, added, "added: {line}");
        assert_eq!(
            accepts(source, &offered),
            !plan.addable.is_empty(),
            "accepts: {line}"
        );
        replayed += 1;
    }
    assert!(replayed > 5000, "only {replayed} cases");
    // The difference above is really exercised, not just allowed for.
    assert!(empty_uri_cases > 0);
}
