use std::io::Cursor;
use std::path::Path;

use super::*;
use crate::tags;

fn fixture(name: &str) -> Vec<u8> {
    let folder = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../test/fixtures/tags");
    std::fs::read(folder.join(name)).unwrap()
}

/// `file` as the receiver gets it, from a server that serves any part.
fn blanked(file: &[u8]) -> Vec<u8> {
    let start = file[..file.len().min(300)].to_vec();
    let mut read = |at: u64, length: usize| {
        let from = (at as usize).min(file.len());
        let to = from.saturating_add(length).min(file.len());
        Ok(Some(file[from..to].to_vec()))
    };
    let found = find(Some(file.len() as u64), start, &mut read).unwrap();
    let mut out = file.to_vec();
    // The way it goes out: a piece at a time, from anywhere.
    for (at, piece) in out.chunks_mut(1000).enumerate() {
        found.apply(at as u64 * 1000, piece);
    }
    out
}

fn holds(file: &[u8], text: &str) -> bool {
    file.windows(text.len()).any(|part| part == text.as_bytes())
}

#[test]
fn nothing_is_left_of_what_a_file_says_about_itself() {
    let mut tagged = 0;
    for file in
        std::fs::read_dir(Path::new(env!("CARGO_MANIFEST_DIR")).join("../../test/fixtures/tags"))
            .unwrap()
    {
        let name = file.unwrap().file_name().into_string().unwrap();
        // The rest is not blanked, or no Cast device plays it.
        if ![".mp3", ".flac", ".m4a", ".ogg", ".opus", ".wav", ".aac"]
            .iter()
            .any(|kind| name.ends_with(kind))
            || name == "real_webm.opus"
        {
            continue;
        }
        let before = fixture(&name);
        let after = blanked(&before);
        assert_eq!(before.len(), after.len(), "{name}");

        let Some(had) = tags::read(&mut Cursor::new(&before), true).unwrap() else {
            continue;
        };
        tagged += usize::from(had.title.is_some());
        // A FLAC file that says nothing at all reads as no file here.
        let left = tags::read(&mut Cursor::new(&after), true).unwrap();
        assert!(left.is_some() || name.ends_with(".flac"), "{name}");
        let left = left.unwrap_or_default();
        assert_eq!(left.title, None, "{name}");
        assert_eq!(left.album, None, "{name}");
        assert!(left.cover.is_none(), "{name}");
        // The length may come from the tags, or from how much sound there is.
        if name.ends_with(".mp3") && name != "id3v23_tlen.mp3" {
            assert_eq!(left.duration_micros, had.duration_micros, "{name}");
        }
        for text in [had.title, had.album].into_iter().flatten() {
            // A short one can be in the sound by chance.
            assert!(text.len() < 5 || !holds(&after, &text), "{name}: {text}");
        }
    }
    assert!(tagged > 40, "{tagged}");
}

#[test]
fn a_file_without_tags_passes_as_it_is() {
    for name in ["real_mp3_no_tags.mp3", "real_adts.aac"] {
        let file = fixture(name);
        assert_eq!(blanked(&file), file, "{name}");
    }
}

fn boxed(name: &[u8; 4], content: &[u8]) -> Vec<u8> {
    let mut out = (content.len() as u32 + 8).to_be_bytes().to_vec();
    out.extend(name);
    out.extend(content);
    out
}

#[test]
fn who_bought_a_song_is_blanked() {
    let owner = boxed(b"pinf", b"alice@mail.example");
    let sample = [vec![0; 28], boxed(b"esds", b"needed"), owner].concat();
    let samples = [vec![0; 8], boxed(b"mp4a", &sample)].concat();
    let mut content = boxed(b"stsd", &samples);
    for name in [b"stbl", b"minf", b"mdia", b"trak"] {
        content = boxed(name, &content);
    }
    let account = boxed(b"udta", &boxed(b"meta", b"bob@mail.example"));
    let file = [
        boxed(b"ftyp", b"M4A "),
        boxed(b"mdat", &vec![7; 200_000]),
        boxed(b"moov", &[content, account].concat()),
    ]
    .concat();
    let after = blanked(&file);

    assert_eq!(after.len(), file.len());
    assert!(!holds(&after, "alice") && !holds(&after, "bob"));
    assert!(holds(&after, "needed") && holds(&after, "esds"));
}

/// One page, with the packets cut as `lacing` says.
fn ogg_page(lacing: &[u8], body: &[u8]) -> Vec<u8> {
    let mut page = [
        b"OggS".as_slice(),
        &[0; 22],
        &[lacing.len() as u8],
        lacing,
        body,
    ]
    .concat();
    let sum = checksum(&page).to_le_bytes();
    page[22..26].copy_from_slice(&sum);
    page
}

/// A stream of one packet each, `255 * 255` bytes to a page at most.
fn ogg_of(packets: &[Vec<u8>]) -> Vec<u8> {
    let mut out = Vec::new();
    for packet in packets {
        let mut lacing = vec![255; packet.len() / 255];
        lacing.push((packet.len() % 255) as u8);
        let mut rest = packet.as_slice();
        for lacing in lacing.chunks(255) {
            let size = lacing.iter().map(|&n| usize::from(n)).sum();
            out.extend(ogg_page(lacing, &rest[..size]));
            rest = &rest[size..];
        }
    }
    out
}

/// Every page of `file` has the checksum it should.
fn assert_whole(file: &[u8]) {
    let mut at = 0;
    while at < file.len() {
        let count = usize::from(file[at + 26]);
        let lacing = &file[at + 27..][..count];
        let body: usize = lacing.iter().map(|&n| usize::from(n)).sum();
        let page = &file[at..][..27 + count + body];
        assert!(page == ogg_page(lacing, &page[27 + count..]));
        at += page.len();
    }
}

#[test]
fn comments_over_many_pages_keep_them_whole() {
    let comments = [b"OpusTags".to_vec(), b"alice".repeat(400_000)].concat();
    let file = ogg_of(&[b"OpusHead".to_vec(), comments, vec![7; 3000]]);
    let after = blanked(&file);
    assert!(!holds(&after, "alice"));
    assert_eq!(after[after.len() - 3000..], file[file.len() - 3000..]);
    assert_whole(&after);
}

#[test]
fn comments_behind_the_first_packet_can_run_over_its_page() {
    let comments = [b"OpusTags".to_vec(), b"alice".repeat(200)].concat();
    let (here, there) = comments.split_at(510);
    let file = [
        ogg_page(&[8, 255, 255], &[b"OpusHead", here].concat()),
        ogg_page(&[255, 243], there),
        ogg_page(&[200], &[7; 200]),
    ]
    .concat();
    let after = blanked(&file);
    assert!(!holds(&after, "alice"));
    assert!(holds(&after, "OpusHead"));
    assert_eq!(after[after.len() - 200..], [7; 200]);
    assert_whole(&after);
}

#[test]
fn a_server_without_ranges_shows_at_least_the_beginning() {
    let file = fixture("real_mp3_v24.mp3");
    let start = file[..file.len().min(WINDOW)].to_vec();
    let found = find(None, start, &mut |_, _| Ok(None)).unwrap();
    let mut after = file.clone();
    found.apply(0, &mut after);
    let left = tags::read(&mut Cursor::new(&after), true).unwrap().unwrap();
    assert_eq!(left.title, None);
}

#[test]
fn a_server_that_goes_away_is_not_an_answer() {
    let start = b"fLaC\x00\x00\x00\x22".to_vec();
    assert_eq!(find(None, start, &mut |_, _| Err(Gone)), Err(Gone));
}

#[test]
fn a_file_that_makes_no_sense_costs_little() {
    // Boxes of no use, one after another, for ever.
    let mut reads = 0;
    let mut read = |_, length: usize| {
        reads += 1;
        Ok(Some(b"\0\0\0\x08ftyp".repeat(length.div_ceil(8))))
    };
    find(None, b"\0\0\0\x08ftypM4A ".to_vec(), &mut read).unwrap();
    assert!(reads <= MAX_READS);
}
