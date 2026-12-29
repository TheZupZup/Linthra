//! Tags read from afar against the same file read from here.

use std::io::Cursor;
use std::path::PathBuf;
use std::sync::Mutex;

use super::*;

/// A server with one file.
struct Shelf {
    file: Vec<u8>,
    sends_parts: bool,
    /// Hangs up this far into an answer.
    cut_after: Option<u64>,
    /// Gets longer with every question.
    grows: bool,
    /// What each question after this many is told.
    fails: Option<(usize, NoFile)>,
    asked: Mutex<Vec<(u64, u64)>>,
}

impl Shelf {
    fn new(file: Vec<u8>) -> Self {
        Shelf {
            file,
            sends_parts: true,
            cut_after: None,
            grows: false,
            fails: None,
            asked: Mutex::default(),
        }
    }

    fn asked(&self) -> Vec<(u64, u64)> {
        self.asked.lock().unwrap().clone()
    }

    fn read(&self) -> Result<Option<AudioTags>, Problem> {
        read(self, &DavPath::default())
    }
}

impl Files for Shelf {
    fn read_file(&self, _: &DavPath, from: u64, to: Option<u64>) -> Result<File, NoFile> {
        let to = to.expect("never asks for all of it");
        let mut asked = self.asked.lock().unwrap();
        asked.push((from, to));
        if let Some((_, answer)) = self.fails.as_ref().filter(|(n, _)| asked.len() > *n) {
            return Err(answer.clone());
        }
        let size = self.file.len() as u64;
        if from >= size {
            return Err(NoFile::PastTheEnd(Some(size)));
        }
        let end = if self.sends_parts {
            size.min(to + 1)
        } else {
            size
        };
        let end = self.cut_after.map_or(end, |n| end.min(from + n));
        Ok(File {
            body: Box::new(Cursor::new(self.file[from as usize..end as usize].to_vec())),
            size: Some(size + if self.grows { asked.len() as u64 } else { 0 }),
            etag: None,
            modified: None,
            content_type: None,
            is_part: self.sends_parts,
        })
    }
}

fn fixtures() -> Vec<(String, Vec<u8>)> {
    let folder = PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../../test/fixtures/tags");
    let mut files: Vec<(String, Vec<u8>)> = std::fs::read_dir(folder)
        .unwrap()
        .map(|entry| entry.unwrap().path())
        .filter(|path| path.extension().is_some_and(|e| e != "txt"))
        .map(|path| {
            let name = path.file_name().unwrap().to_string_lossy().into_owned();
            (name, std::fs::read(path).unwrap())
        })
        .collect();
    files.sort();
    files
}

/// So small that every file here takes many of them.
const CRUMBS: Steps = Steps {
    head: 48,
    piece: 32,
    largest_piece: 256,
    tail: 64,
    worth_leaving_out: 1,
    most_asked: usize::MAX,
    most_read: u64::MAX,
};

#[test]
fn a_file_far_away_reads_like_one_that_is_here() {
    let mut read = 0;
    for (name, whole) in fixtures() {
        let cuts = (0..whole.len()).step_by(1 + whole.len() / 24);
        let mut files: Vec<Vec<u8>> = cuts.clone().map(|cut| whole[..cut].to_vec()).collect();
        files.extend(cuts.map(|at| {
            let mut damaged = whole.clone();
            damaged[at] ^= 0x81;
            damaged
        }));
        files.push(whole);
        for file in files {
            let here = tags::read(&mut Cursor::new(&file), false).unwrap();
            let shelf = Shelf::new(file);
            for steps in [&STEPS, &CRUMBS] {
                let there = read_in(steps, &shelf, &DavPath::default(), false).unwrap();
                assert_eq!(there, here, "{name}, {} bytes", shelf.file.len());
            }
            read += 1;
        }
    }
    assert!(read > 3000, "{read}");
}

#[test]
fn pictures_are_noticed_without_reading_them() {
    let mut pictured = 0;
    for (name, file) in fixtures() {
        let shelf = Shelf::new(file);
        let Some(tags) = shelf.read().unwrap() else {
            continue;
        };
        let cover = read_cover(&shelf, &DavPath::default()).unwrap();
        let here = tags::read(&mut Cursor::new(&shelf.file), true).unwrap();
        assert_eq!(cover, here.unwrap().cover, "{name}");
        assert_eq!(tags.pictures_length > 0, cover.is_some(), "{name}");
        pictured += usize::from(cover.is_some());
    }
    assert!(pictured > 5, "{pictured}");
}

#[test]
fn a_cover_of_some_megabytes_is_read_whole() {
    for cover in [100, 1_200_000, 9_000_000] {
        let mut shelf = Shelf::new(mp3(cover));
        let read = read_cover(&shelf, &DavPath::default()).unwrap().unwrap();
        assert_eq!(read.len(), cover);
        assert!(shelf.asked().len() < 16, "{:?}", shelf.asked());
        // Not a word of half of one.
        shelf.cut_after = Some(60);
        let read = read_cover(&shelf, &DavPath::default());
        assert_eq!(read, Err(Problem::Unreachable));
    }
}

fn safe(n: usize) -> [u8; 4] {
    [21, 14, 7, 0].map(|shift| (n >> shift) as u8 & 0x7F)
}

/// A front cover of `length` bytes, as ID3 has it.
fn picture(length: usize) -> Vec<u8> {
    let mut picture = b"\0image/jpeg\0\x03\0".to_vec();
    picture.resize(picture.len() + length, 7);
    picture
}

/// An MP3 of some megabytes with a cover before its title.
fn mp3(cover: usize) -> Vec<u8> {
    let mut frames = Vec::new();
    for (id, content) in [
        (b"APIC", picture(cover)),
        (b"TIT2", b"\0Flume".to_vec()),
        (b"TPE1", b"\0Bon Iver".to_vec()),
    ] {
        frames.extend(id);
        frames.extend(safe(content.len()));
        frames.extend([0, 0]);
        frames.extend(content);
    }
    let mut file = b"ID3\x04\0\0".to_vec();
    file.extend(safe(frames.len()));
    file.extend(frames);
    file.extend([0xFF, 0xFB, 0x90, 0x00]);
    file.resize(file.len() + 4_000_000, 0);
    file
}

fn cost(shelf: &Shelf) -> (usize, u64) {
    let asked = shelf.asked();
    (
        asked.len(),
        asked.iter().map(|(from, to)| to + 1 - from).sum(),
    )
}

#[test]
fn a_cover_is_gone_around() {
    let shelf = Shelf::new(mp3(900_000));
    let tags = shelf.read().unwrap().unwrap();
    assert_eq!(tags.title.as_deref(), Some("Flume"));
    assert_eq!(tags.artist.as_deref(), Some("Bon Iver"));
    let bytes = 4_000_004;
    assert_eq!(tags.duration_micros, Some(bytes * 8 * 1_000_000 / 128_000));
    let (asked, read) = cost(&shelf);
    assert!(asked <= 3 && read <= 64 << 10, "{:?}", shelf.asked());
}

#[test]
fn nothing_is_asked_for_twice() {
    let shelf = Shelf::new(mp3(100_000));
    shelf.read().unwrap();
    let mut asked = shelf.asked();
    asked.sort_unstable();
    assert!(
        asked.windows(2).all(|pair| pair[0].1 < pair[1].0),
        "{asked:?}"
    );
}

#[test]
fn a_file_that_costs_too_much_goes_by_its_name() {
    // Unsynchronised: no telling where its cover is.
    let mut file = mp3(6_000_000);
    file[3] = 3;
    file[5] = 0x80;
    let shelf = Shelf::new(file);
    assert_eq!(shelf.read(), Ok(None));
    assert!(cost(&shelf).1 <= 4 << 20);

    let shelf = Shelf::new(mp3(100_000));
    let few = Steps {
        most_asked: 3,
        ..CRUMBS
    };
    assert_eq!(read_in(&few, &shelf, &DavPath::default(), false), Ok(None));
    assert_eq!(cost(&shelf).0, 3);
}

#[test]
fn a_cover_that_is_not_where_it_says_is_read_with_the_rest() {
    // Before version 4 a zero follows each 0xFF that its length leaves out.
    let mut file = b"ID3\x03\0\x80".to_vec();
    let mut frames = Vec::new();
    for (id, length, content) in [
        (b"APIC", 40_000u32, [0xFF, 0].repeat(40_000)),
        (b"TIT2", 6, b"\0Flume".to_vec()),
    ] {
        frames.extend(id);
        frames.extend(length.to_be_bytes());
        frames.extend([0, 0]);
        frames.extend(content);
    }
    file.extend(safe(frames.len()));
    file.extend(frames);
    file.resize(200_000, 0);
    let tags = Shelf::new(file).read().unwrap().unwrap();
    assert_eq!(tags.title.as_deref(), Some("Flume"));
}

#[test]
fn a_file_being_written_goes_by_its_name() {
    let mut shelf = Shelf::new(mp3(100_000));
    shelf.grows = true;
    assert_eq!(shelf.read(), Ok(None));
    assert_eq!(cost(&shelf).0, 2);
}

#[test]
fn what_is_at_the_end_is_asked_for_at_once() {
    let shelf = Shelf::new(mp3(1000));
    shelf.read().unwrap();
    let end = shelf.file.len() as u64;
    let asked = shelf.asked();
    assert_eq!(asked[1..], [(end - (16 << 10), end - 1)]);
}

#[test]
fn a_server_that_only_sends_whole_files_is_not_made_to() {
    let mut shelf = Shelf::new(mp3(1000));
    shelf.sends_parts = false;
    // An MP3's oldest tags are at its end.
    assert_eq!(shelf.read(), Ok(None));
    assert_eq!(shelf.asked().len(), 1);
    // A FLAC's are at its start.
    let mut file = b"fLaC\x84\0\0\x17\0\0\0\0\x01\0\0\0\x0b\0\0\0TITLE=Flume".to_vec();
    file.resize(4_000_000, 0);
    shelf.file = file;
    let tags = shelf.read().unwrap().unwrap();
    assert_eq!(tags.title.as_deref(), Some("Flume"));
}

#[test]
fn a_server_that_fails_is_told_from_a_file_without_tags() {
    let refused = |n, problem| {
        let mut shelf = Shelf::new(mp3(100_000));
        shelf.fails = Some((n, problem));
        shelf.read()
    };
    for n in 0..2 {
        assert_eq!(
            refused(n, NoFile::Problem(Problem::TimedOut)),
            Err(Problem::TimedOut)
        );
        assert_eq!(refused(n, NoFile::PastTheEnd(Some(5))), Ok(None));
    }
    let mut cut = Shelf::new(mp3(1000));
    cut.cut_after = Some(900);
    assert_eq!(cut.read(), Err(Problem::Unreachable));
    assert_eq!(Shelf::new(Vec::new()).read(), Ok(None));
    assert_eq!(Shelf::new(vec![0; 99_999]).read(), Ok(None));
}
