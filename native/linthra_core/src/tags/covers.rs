//! Where a file keeps its covers, so that one who only wants the names
//! needn't read them: over a network they are nearly all there is to read.
//!
//! Known for the two formats whose names come after or around a cover in one
//! block: MP3 (ID3v2) and MP4. A FLAC's cover is a block of its own, which its
//! reader seeks past.

use std::io::{self, Read, Seek, SeekFrom};
use std::ops::Range;

use super::{id3v2, mp4, read_up_to};

/// More frames or boxes than this and the file isn't what it says.
const MOST: usize = 500;

/// The parts of `source` that hold covers, sample tables or padding, in no
/// order. [super::read] without the cover gives the same whatever they hold.
pub fn spans<R: Read + Seek>(source: &mut R) -> io::Result<Vec<Range<u64>>> {
    source.seek(SeekFrom::Start(0))?;
    let head = read_up_to(source, 12)?;
    let mut spans = Vec::new();
    if head.starts_with(b"ID3") && head.len() >= 10 {
        id3v2_covers(source, &head, &mut spans)?;
    } else if mp4::claims(&head) {
        let length = source.seek(SeekFrom::End(0))?;
        mp4_covers(source, 0..length, Level::File, &mut spans, &mut 0)?;
    }
    Ok(spans)
}

/// Walks the frames as [id3v2::parse] does.
fn id3v2_covers<R: Read + Seek>(
    source: &mut R,
    head: &[u8],
    spans: &mut Vec<Range<u64>>,
) -> io::Result<()> {
    let (major, flags) = (head[3], head[5]);
    let unsynchronised = major < 4 && flags & id3v2::UNSYNC != 0;
    if !(2..=4).contains(&major) || unsynchronised || flags & id3v2::EXTENDED != 0 {
        // Rare, and its frames aren't where they say.
        return Ok(());
    }
    let end = 10 + u64::from(id3v2::synchsafe(&head[6..10]));
    let mut at = 10;
    for _ in 0..MOST {
        source.seek(SeekFrom::Start(at))?;
        let Some(frame) = id3v2::frame(major, &read_up_to(source, 10)?) else {
            break;
        };
        let start = at + frame.header as u64;
        at = start + frame.size as u64;
        if at > end {
            break;
        }
        if frame.is_picture {
            spans.push(start..at);
        }
    }
    Ok(())
}

/// What holds the boxes being walked.
#[derive(Clone, Copy)]
enum Level {
    File,
    Movie,
    UserData,
    Meta,
    Items,
}

/// Walks down to the covers as [mp4::read] does.
fn mp4_covers<R: Read + Seek>(
    source: &mut R,
    within: Range<u64>,
    level: Level,
    spans: &mut Vec<Range<u64>>,
    walked: &mut usize,
) -> io::Result<()> {
    let mut at = within.start;
    while at + 8 <= within.end && *walked < MOST {
        *walked += 1;
        source.seek(SeekFrom::Start(at))?;
        let header = read_up_to(source, 16)?;
        let Some((kind, header_len, size)) = mp4::box_header(&header, within.end - at) else {
            break;
        };
        let content = at + header_len..at + size;
        at += size;
        match (level, &kind) {
            (Level::File, b"moov") => {
                return mp4_covers(source, content, Level::Movie, spans, walked);
            }
            (Level::Movie, b"udta") => {
                mp4_covers(source, content, Level::UserData, spans, walked)?;
            }
            (Level::Movie | Level::UserData, b"meta") => {
                source.seek(SeekFrom::Start(content.start))?;
                let start = content.start + mp4::before_boxes(&read_up_to(source, 8)?) as u64;
                mp4_covers(source, start..content.end, Level::Meta, spans, walked)?;
            }
            (Level::Meta, b"ilst") => mp4_covers(source, content, Level::Items, spans, walked)?,
            (Level::Items, b"covr")
            | (Level::Movie, b"trak")
            | (Level::Movie | Level::UserData | Level::Meta, b"free" | b"skip") => {
                spans.push(content);
            }
            _ => {}
        }
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use std::io::Cursor;

    use super::*;
    use crate::tags::read;

    fn boxed(kind: &[u8; 4], content: &[u8]) -> Vec<u8> {
        let mut whole = (content.len() as u32 + 8).to_be_bytes().to_vec();
        whole.extend(kind);
        whole.extend(content);
        whole
    }

    fn item(kind: &[u8; 4], format: u32, value: &[u8]) -> Vec<u8> {
        let data = [&format.to_be_bytes()[..], &[0; 4], value].concat();
        boxed(kind, &boxed(b"data", &data))
    }

    fn movie(cover: &[u8]) -> Vec<u8> {
        let mut mvhd = vec![0; 100];
        mvhd[12..16].copy_from_slice(&1000u32.to_be_bytes());
        mvhd[16..20].copy_from_slice(&2500u32.to_be_bytes());
        let items = [
            item(b"\xa9nam", 1, b"Flume"),
            item(b"covr", 13, cover),
            item(b"\xa9ART", 1, b"Bon Iver"),
        ]
        .concat();
        let meta = [
            &[0; 4][..],
            &boxed(b"hdlr", &[0; 25]),
            &boxed(b"ilst", &items),
        ]
        .concat();
        let moov = [
            boxed(b"mvhd", &mvhd),
            boxed(b"trak", &[7; 9000]),
            boxed(b"udta", &boxed(b"meta", &meta)),
        ]
        .concat();
        [
            boxed(b"ftyp", b"M4A \0\0\0\0"),
            boxed(b"mdat", &[9; 6000]),
            boxed(b"moov", &moov),
        ]
        .concat()
    }

    fn mp3(major: u8, cover: &[u8]) -> Vec<u8> {
        let mut frames = Vec::new();
        for (id, content) in [
            (b"TIT2", b"\0Flume".to_vec()),
            (b"APIC", [b"\0image/png\0\x03\0", cover].concat()),
            (b"TPE1", b"\0Bon Iver".to_vec()),
        ] {
            let size = content.len() as u32;
            frames.extend(id);
            frames.extend(if major == 4 {
                safe(size)
            } else {
                size.to_be_bytes()
            });
            frames.extend([0, 0]);
            frames.extend(content);
        }
        let mut file = b"ID3".to_vec();
        file.extend([major, 0, 0]);
        file.extend(safe(frames.len() as u32));
        file.extend(frames);
        file.extend([0xFF, 0xFB, 0x90, 0x00]);
        file.extend([0; 16_000]);
        file
    }

    fn safe(n: u32) -> [u8; 4] {
        [21, 14, 7, 0].map(|shift| (n >> shift) as u8 & 0x7F)
    }

    #[test]
    fn the_names_read_the_same_without_the_covers() {
        let cover = [0xAB; 50_000];
        for (file, count) in [(movie(&cover), 2), (mp3(3, &cover), 1), (mp3(4, &cover), 1)] {
            let whole = read(&mut Cursor::new(&file), false).unwrap().unwrap();
            assert_eq!(whole.title.as_deref(), Some("Flume"));
            assert_eq!(whole.artist.as_deref(), Some("Bon Iver"));
            assert!(whole.duration_micros.is_some());
            let spans = spans(&mut Cursor::new(&file)).unwrap();
            assert_eq!(spans.len(), count);
            let mut hollow = file.clone();
            for span in spans {
                hollow[span.start as usize..span.end as usize].fill(0);
            }
            assert!(!hollow.windows(8).any(|w| w == [0xAB; 8]));
            assert_eq!(read(&mut Cursor::new(&hollow), false).unwrap(), Some(whole));
        }
    }

    #[test]
    fn a_file_cut_anywhere_still_gives_an_answer() {
        for file in [movie(&[1; 5000]), mp3(4, &[1; 5000])] {
            for end in (0..file.len()).step_by(37) {
                spans(&mut Cursor::new(&file[..end])).unwrap();
            }
        }
    }
}
