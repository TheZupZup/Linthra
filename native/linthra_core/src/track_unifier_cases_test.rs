//! Replays test/fixtures/cross_server_library_cases.txt.

use crate::track_unifier::{unify, UnifyTrack};

const CASES: &str = include_str!("../../../test/fixtures/cross_server_library_cases.txt");

fn number(field: &str) -> Option<i64> {
    (field != "-").then(|| field.parse().expect("bad number"))
}

fn track(f: &[&'static str]) -> UnifyTrack<'static> {
    UnifyTrack {
        uri: f[0],
        source: f[1].parse().unwrap(),
        rank: f[2].parse().unwrap(),
        title: f[3],
        artist: f[4],
        album: f[5],
        album_artist: f[6],
        album_id: f[7],
        duration_secs: f[8].parse().unwrap(),
        track_number: number(f[9]),
        disc_number: number(f[10]),
    }
}

fn check(name: &str, tracks: &[UnifyTrack], rows: &str, albums: &str) {
    let unified = unify(tracks);
    let got_rows: Vec<String> = unified
        .rows
        .iter()
        .map(|r| r.iter().map(u32::to_string).collect::<Vec<_>>().join(","))
        .collect();
    assert_eq!(got_rows.join(" "), rows, "rows of {name:?}");
    let got_albums: Vec<String> = unified
        .album_from
        .iter()
        .map(|a| a.map_or("-".to_owned(), |t| t.to_string()))
        .collect();
    assert_eq!(got_albums.join(" "), albums, "albums of {name:?}");
}

#[test]
fn replays_every_shared_case() {
    let mut name = "";
    let mut tracks: Vec<UnifyTrack<'static>> = Vec::new();
    let mut rows = "";
    let mut replayed = 0;
    for line in CASES.lines() {
        if line.is_empty() || line.starts_with('#') {
            continue;
        }
        let f: Vec<&'static str> = line.split('\t').collect();
        match f[0] {
            "case" => {
                name = f[1];
                tracks.clear();
            }
            "track" => {
                assert_eq!(f.len(), 12, "bad track line {line:?}");
                tracks.push(track(&f[1..]));
            }
            "rows" => rows = f[1],
            "albums" => {
                check(name, &tracks, rows, f[1]);
                replayed += 1;
            }
            other => panic!("unknown line kind {other:?}"),
        }
    }
    assert_eq!(replayed, 17);
}
