//! Replays test/fixtures/android_document_scan_cases.txt (what the Dart
//! `LocalMusicSource._scanDocuments` gave for random SAF trees and MediaStore
//! listings, CUE sheets included, before the rules moved here) and
//! test/fixtures/cue_path_cases.txt (where the Dart `CueSheet.parse` put a
//! sheet's FILE for odd sheet and FILE paths, and where each track ended).

use crate::cue_sheet;
use crate::scan::documents::{plan, Document, Entry, Sheet};
use crate::scan::mapper::{self, CueTrack, Metadata};
use crate::subsonic::json::{self, Value};

const DOCUMENT_CASES: &str =
    include_str!("../../../../test/fixtures/android_document_scan_cases.txt");
const PATH_CASES: &str = include_str!("../../../../test/fixtures/cue_path_cases.txt");

fn text(v: Option<&Value>) -> Option<&str> {
    match v {
        None | Some(Value::Null) => None,
        Some(Value::String(s)) => Some(s),
        other => panic!("not text: {other:?}"),
    }
}

fn int(v: Option<&Value>) -> Option<i64> {
    match v {
        None | Some(Value::Null) => None,
        Some(Value::Int(n)) => Some(*n),
        other => panic!("not an int: {other:?}"),
    }
}

fn list(v: Option<&Value>) -> &[Value] {
    match v {
        Some(Value::Array(a)) => a,
        other => panic!("not a list: {other:?}"),
    }
}

fn metadata(v: Option<&Value>) -> Metadata<'_> {
    match v {
        None | Some(Value::Null) => Metadata::default(),
        Some(m) => Metadata {
            title: text(m.get("title")),
            artist: text(m.get("artist")),
            album: text(m.get("album")),
            album_artist: text(m.get("albumArtist")),
            album_id: text(m.get("albumId")),
            track_number: int(m.get("trackNumber")),
            duration_us: int(m.get("durationUs")),
        },
    }
}

#[test]
fn every_recorded_android_listing_gives_the_same_tracks() {
    let mut count = 0;
    let mut cut = 0;
    for line in DOCUMENT_CASES.lines() {
        let case = json::parse(line).expect(line);
        let docs_json = list(case.get("documents"));
        let sheets_json = list(case.get("cueSheets"));
        let docs: Vec<Document> = docs_json
            .iter()
            .map(|d| Document {
                uri: text(d.get("uri")).unwrap(),
                name: text(d.get("name")).unwrap(),
                relative_path: text(d.get("relativePath")),
                mime_type: text(d.get("mimeType")),
            })
            .collect();
        let sheets: Vec<Sheet> = sheets_json
            .iter()
            .map(|s| Sheet {
                relative_path: text(s.get("relativePath")).unwrap(),
                contents: text(s.get("contents")).unwrap(),
            })
            .collect();
        let device = matches!(case.get("device"), Some(Value::Bool(true)));
        let entries = plan(&docs, &sheets, !device);
        let recorded = list(case.get("tracks"));
        assert_eq!(entries.len(), recorded.len(), "{line}");
        for (entry, want) in entries.iter().zip(recorded) {
            let want = list(Some(want));
            let id = text(want.first()).unwrap();
            let (mapped, start_us) = match entry {
                Entry::Document(i) => {
                    assert_eq!(id, docs[*i].uri, "{line}");
                    let meta = metadata(docs_json[*i].get("metadata"));
                    (mapper::from_document(docs[*i].name, &meta), None)
                }
                Entry::Cue {
                    sheet,
                    document,
                    track,
                } => {
                    cut += 1;
                    let uri = docs[*document].uri;
                    assert!(id.starts_with(&format!("{uri}#linthra-cue=")), "{line}");
                    let sheet_uri = text(sheets_json[*sheet].get("uri")).unwrap();
                    assert!(
                        id.contains(&sheet_uri.replace(':', "%3A").replace('/', "%2F")),
                        "{line}"
                    );
                    assert!(id.ends_with(&format!(":{}", track.track.number)), "{line}");
                    let meta = metadata(docs_json[*document].get("metadata"));
                    let start_us = track.track.start_ms * 1000;
                    let cue = CueTrack {
                        number: track.track.number,
                        audio_path: uri,
                        start_us,
                        end_us: track.end_ms.map(|ms| ms * 1000),
                        title: track.track.title.as_deref(),
                        performer: track.track.performer.as_deref(),
                        album: track.track.album.as_deref(),
                        album_performer: track.track.album_performer.as_deref(),
                    };
                    (mapper::from_cue(&cue, &meta, ""), Some(start_us))
                }
            };
            assert_eq!(text(want.get(2)), Some(mapped.title.as_str()), "{line}");
            assert_eq!(text(want.get(3)), mapped.artist.as_deref(), "{line}");
            assert_eq!(text(want.get(4)), mapped.album.as_deref(), "{line}");
            assert_eq!(text(want.get(5)), mapped.album_id.as_deref(), "{line}");
            assert_eq!(text(want.get(6)), mapped.album_artist.as_deref(), "{line}");
            assert_eq!(int(want.get(7)), mapped.track_number, "{line}");
            assert_eq!(int(want.get(8)), Some(mapped.duration_us), "{line}");
            assert_eq!(int(want.get(10)), start_us, "{line}");
            assert_eq!(int(want.get(11)), mapped.cue_end_us, "{line}");
        }
        count += 1;
    }
    assert_eq!(count, 800);
    assert!(cut > 250, "only {cut} CUE tracks");
}

#[test]
fn every_recorded_cue_path_joins_the_same() {
    let mut count = 0;
    for line in PATH_CASES.lines() {
        let case = json::parse(line).expect(line);
        let got = cue_sheet::tracks(
            text(case.get("cuePath")).unwrap(),
            text(case.get("sheet")).unwrap(),
        );
        let want = list(case.get("tracks"));
        assert_eq!(got.len(), want.len(), "{line}");
        for (got, want) in got.iter().zip(want) {
            let want = list(Some(want));
            assert_eq!(int(want.first()), Some(got.track.number), "{line}");
            assert_eq!(text(want.get(1)), Some(got.track.file.as_str()), "{line}");
            assert_eq!(int(want.get(2)), Some(got.track.start_ms * 1000), "{line}");
            assert_eq!(int(want.get(3)), got.end_ms.map(|ms| ms * 1000), "{line}");
        }
        count += 1;
    }
    assert_eq!(count, 210);
}

const SHEETS: &str = include_str!("../../../../test/fixtures/cue_sheet_cases.json");

/// test/fixtures/cue_sheet_cases.json, recorded from the Dart reader for a
/// sheet at /music/disc.cue: each track's number, file, start, end, title,
/// performer, album and album performer.
#[test]
fn every_recorded_sheet_gives_the_same_tracks() {
    let cases = json::parse(SHEETS).unwrap();
    let parse = list(cases.get("parse"));
    assert!(parse.len() > 300);
    for case in parse {
        let sheet = text(case.get("sheet")).unwrap();
        let got = cue_sheet::tracks("/music/disc.cue", sheet);
        let want = list(case.get("tracks"));
        assert_eq!(got.len(), want.len(), "{sheet:?}");
        for (got, want) in got.iter().zip(want) {
            let want = json::parse(text(Some(want)).unwrap()).unwrap();
            let want = list(Some(&want));
            let track = &got.track;
            assert_eq!(int(want.first()), Some(track.number), "{sheet:?}");
            assert_eq!(text(want.get(1)), Some(track.file.as_str()), "{sheet:?}");
            assert_eq!(int(want.get(2)), Some(track.start_ms * 1000), "{sheet:?}");
            assert_eq!(
                int(want.get(3)),
                got.end_ms.map(|ms| ms * 1000),
                "{sheet:?}"
            );
            let names = [
                &track.title,
                &track.performer,
                &track.album,
                &track.album_performer,
            ];
            for (name, want) in names.into_iter().zip(&want[4..8]) {
                assert_eq!(name.as_deref(), text(Some(want)), "{sheet:?}");
            }
        }
    }
}

#[test]
fn every_recorded_sheet_file_decodes_to_the_same_text() {
    let cases = json::parse(SHEETS).unwrap();
    let decode = list(cases.get("decode"));
    assert!(decode.len() > 200);
    for case in decode {
        let numbers = |key| list(case.get(key)).iter().map(|n| int(Some(n)).unwrap());
        let bytes: Vec<u8> = numbers("bytes").map(|n| n as u8).collect();
        let want: Vec<u16> = numbers("text").map(|n| n as u16).collect();
        let got: Vec<u16> = cue_sheet::decode(&bytes).encode_utf16().collect();
        assert_eq!(got, want, "{bytes:?}");
    }
}
