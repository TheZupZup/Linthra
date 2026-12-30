//! Replays test/fixtures/tags/cases.txt: every file in that
//! folder, read with its cover, must give the line written for it.

use std::path::PathBuf;

use super::{read_file, AudioTags};

fn fixtures() -> PathBuf {
    PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../../test/fixtures/tags")
}

/// The line for `file`, with the disc number after the track number when
/// `with_disc` (real_cases.txt writes one; the older files predate it).
fn line_with(file: &str, tags: Option<AudioTags>, with_disc: bool) -> String {
    let Some(tags) = tags else {
        return format!("{file}\tNONE");
    };
    let field = |value: Option<String>| value.unwrap_or_else(|| "-".to_owned());
    let mut fields = vec![
        file.to_owned(),
        field(tags.title),
        field(tags.artist),
        field(tags.album_artist),
        field(tags.album),
        field(tags.track_number.map(|n| n.to_string())),
    ];
    if with_disc {
        fields.push(field(tags.disc_number.map(|n| n.to_string())));
    }
    fields.push(field(tags.duration_micros.map(|n| n.to_string())));
    fields
        .push(field(tags.cover.map(|cover| {
            cover.iter().map(|b| format!("{b:02x}")).collect()
        })));
    fields.join("\t")
}

#[test]
fn tags_match_the_shared_cases() {
    assert_eq!(replay("cases.txt"), 17);
}

/// The MP3 cases, written from the specs rather than shared with a Dart
/// reader: the one the app has for MP3 is a package's.
#[test]
fn mp3_tags_match_their_cases() {
    assert_eq!(replay("mp3_cases.txt"), 22);
}

#[test]
fn mp4_tags_match_their_cases() {
    assert_eq!(replay("mp4_cases.txt"), 13);
}

#[test]
fn wav_aiff_and_ape_tags_match_their_cases() {
    assert_eq!(replay("lossless_cases.txt"), 13);
}

/// Files from real encoders and muxers (tool/make_real_tag_fixtures.py),
/// disc numbers included.
#[test]
fn real_encoder_files_match_their_cases() {
    assert_eq!(replay_with("real_cases.txt", true), 18);
}

/// Checks every line of `cases`, and returns how many there were.
fn replay(cases: &str) -> usize {
    replay_with(cases, false)
}

fn replay_with(cases: &str, with_disc: bool) -> usize {
    let cases = std::fs::read_to_string(fixtures().join(cases)).unwrap();
    let mut seen = 0;
    for expected in cases
        .lines()
        .filter(|line| !line.is_empty() && !line.starts_with('#'))
    {
        let file = expected.split('\t').next().unwrap();
        let tags = read_file(&fixtures().join(file), true).unwrap();
        assert_eq!(line_with(file, tags, with_disc), expected, "file {file}");
        seen += 1;
    }
    seen
}

/// ReplayGain tags where each kind of tagger puts them.
#[test]
fn gain_tags_match_their_cases() {
    let cases = std::fs::read_to_string(fixtures().join("gain_cases.txt")).unwrap();
    let mut seen = 0;
    for expected in cases.lines().filter(|line| !line.starts_with('#')) {
        let file = expected.split('\t').next().unwrap();
        let gain = read_file(&fixtures().join(file), false)
            .unwrap()
            .unwrap()
            .gain;
        let number = |n: Option<f64>| n.map_or("-".to_owned(), |n| n.to_string());
        let line = [
            file.to_owned(),
            number(gain.track_gain_db),
            number(gain.track_peak),
            number(gain.album_gain_db),
            number(gain.album_peak),
        ]
        .join("\t");
        assert_eq!(line, expected);
        seen += 1;
    }
    assert_eq!(seen, 11);
}

#[test]
fn a_missing_file_is_an_error_not_a_none() {
    assert!(read_file(&fixtures().join("gone.flac"), true).is_err());
}

#[test]
fn without_a_cover_none_is_read() {
    let tags = read_file(&fixtures().join("flac_tagged.flac"), false)
        .unwrap()
        .unwrap();
    assert_eq!(tags.cover, None);
    assert_eq!(tags.title.as_deref(), Some("Hello"));
    let tags = read_file(&fixtures().join("vorbis_tagged.ogg"), false)
        .unwrap()
        .unwrap();
    assert_eq!(tags.cover, None);
}

/// Files from anywhere get read, and a panic aborts the app: every fixture,
/// cut at every length and with every byte flipped in turn, must read as tags,
/// `None` or an error, never a panic.
#[test]
fn damaged_files_never_panic() {
    let mut damaged = 0;
    for entry in std::fs::read_dir(fixtures()).unwrap() {
        let path = entry.unwrap().path();
        if path.extension().is_some_and(|e| e == "txt") {
            continue;
        }
        let bytes = std::fs::read(&path).unwrap();
        for cut in 0..bytes.len() {
            let _ = super::read(&mut std::io::Cursor::new(&bytes[..cut]), true);
            damaged += 1;
        }
        for at in 0..bytes.len() {
            for flip in [0xFFu8, 0x80, 0x01] {
                let mut copy = bytes.clone();
                copy[at] ^= flip;
                let _ = super::read(&mut std::io::Cursor::new(&copy), true);
                damaged += 1;
            }
        }
    }
    assert!(damaged > 10_000);
}
