//! Matroska and WebM (`.mka`, `.webm`, and the Opus or Vorbis files a
//! downloader saves in one under another name): EBML elements, each an ID and
//! a size written as variable-length integers, then the payload.
//!
//! Only the Segment's top-level children are walked, by seeking past each
//! one, so the audio clusters are never read: the segment's Info gives the
//! length, its Tags the fields and its Attachments the cover. A tag's name is
//! taken the way Vorbis comments name theirs (TRACK and PART_NUMBER are
//! TRACKNUMBER, DISC is DISCNUMBER, ALBUM_ARTIST is ALBUMARTIST), so the
//! fields read as a FLAC's would. A tag aimed at the whole album
//! (TargetTypeValue 50 or more) names the album: its TITLE is the album's and
//! its ARTIST the album artist.

use std::io::{self, Read, Seek, SeekFrom};

use super::{dart, read_up_to, Fields, VorbisTags};

const EBML: u32 = 0x1A45_DFA3;
const SEGMENT: u32 = 0x1853_8067;
const INFO: u32 = 0x1549_A966;
const TIMECODE_SCALE: u32 = 0x2A_D7B1;
const DURATION: u32 = 0x4489;
const INFO_TITLE: u32 = 0x7BA9;
const TAGS: u32 = 0x1254_C367;
const TAG: u32 = 0x7373;
const TARGETS: u32 = 0x63C0;
const TARGET_TYPE_VALUE: u32 = 0x68CA;
const SIMPLE_TAG: u32 = 0x67C8;
const TAG_NAME: u32 = 0x45A3;
const TAG_STRING: u32 = 0x4487;
const ATTACHMENTS: u32 = 0x1941_A469;
const ATTACHED_FILE: u32 = 0x61A7;
const FILE_NAME: u32 = 0x466E;
const FILE_MIME_TYPE: u32 = 0x4660;
const FILE_DATA: u32 = 0x465C;

/// More top-level elements than this and the segment is corrupt: a real one
/// holds a few, plus one per cluster.
const MAX_TOP_LEVEL: u32 = 1 << 20;
/// The largest Info or Tags element read.
const MAX_META_BYTES: u64 = 16 << 20;
/// The largest Attachments element read: a cover makes a few megabytes.
const MAX_ATTACHMENT_BYTES: u64 = 64 << 20;
/// How deep SimpleTags may nest.
const MAX_DEPTH: u32 = 16;
/// TargetTypeValue of an album; a tag without Targets is taken as the
/// track's, as every tagger that writes one for audio means it.
const ALBUM_TARGET: u64 = 50;

/// Whether `head` (a file's first bytes) opens with an EBML header.
pub fn claims(head: &[u8]) -> bool {
    head.len() >= 4 && u32::from_be_bytes([head[0], head[1], head[2], head[3]]) == EBML
}

pub fn read<R: Read + Seek>(source: &mut R, with_cover: bool) -> io::Result<Option<VorbisTags>> {
    let length = source.seek(SeekFrom::End(0))?;
    source.seek(SeekFrom::Start(0))?;
    let Some(ebml) = header_at(source, 0, length)? else {
        return Ok(None);
    };
    if ebml.id != EBML {
        return Ok(None);
    }
    let Some(segment) = header_at(source, ebml.end, length)? else {
        return Ok(None);
    };
    if segment.id != SEGMENT {
        return Ok(None);
    }

    let mut found = Found::default();
    let mut pictures_length = 0;
    let mut at = segment.start;
    for _ in 0..MAX_TOP_LEVEL {
        if at >= segment.end {
            break;
        }
        let Some(element) = header_at(source, at, segment.end)? else {
            break; // cut short, or a header that doesn't fit: keep what was read
        };
        match element.id {
            INFO if element.len() <= MAX_META_BYTES => {
                found.info(&payload(source, &element)?);
            }
            TAGS if element.len() <= MAX_META_BYTES => {
                found.tags(&payload(source, &element)?);
            }
            ATTACHMENTS if !with_cover => pictures_length += element.len(),
            ATTACHMENTS if element.len() <= MAX_ATTACHMENT_BYTES => {
                found.attachments(&payload(source, &element)?);
            }
            _ => {}
        }
        if element.unknown_size {
            // Runs to the end of what holds it: nothing follows to walk to.
            break;
        }
        at = element.end;
    }

    let duration_micros = found
        .duration
        .filter(|d| d.is_finite() && *d >= 0.0)
        .map(|d| (d * found.timecode_scale as f64 / 1000.0).round())
        .filter(|micros| *micros < i64::MAX as f64)
        .map(|micros| micros as i64);
    let cover = if with_cover {
        found
            .images
            .iter()
            .position(|image| image.named_cover)
            .or((!found.images.is_empty()).then_some(0))
            .map(|i| found.images.swap_remove(i).data)
    } else {
        None
    };
    let mut fields = found.fields;
    if let Some(title) = found.info_title {
        fields
            .entry("TITLE".to_owned())
            .or_default()
            .insert(0, title);
    }
    Ok(Some(VorbisTags {
        fields,
        duration_micros,
        cover,
        pictures_length,
    }))
}

/// One element's header: its ID, and where its payload starts and ends.
struct Header {
    id: u32,
    start: u64,
    end: u64,
    unknown_size: bool,
}

impl Header {
    fn len(&self) -> u64 {
        self.end - self.start
    }
}

/// The header of the element at `at` inside something ending at
/// `parent_end`. `None` when it is cut short or its size runs past the end
/// (an unknown size runs to the end).
fn header_at<R: Read + Seek>(
    source: &mut R,
    at: u64,
    parent_end: u64,
) -> io::Result<Option<Header>> {
    source.seek(SeekFrom::Start(at))?;
    let bytes = read_up_to(source, 12.min(parent_end.saturating_sub(at)))?;
    Ok(header(&bytes).and_then(|(id, used, size)| {
        let start = at + used as u64;
        let end = match size {
            None => parent_end,
            Some(size) => start.checked_add(size).filter(|end| *end <= parent_end)?,
        };
        Some(Header {
            id,
            start,
            end,
            unknown_size: size.is_none(),
        })
    }))
}

fn payload<R: Read + Seek>(source: &mut R, element: &Header) -> io::Result<Vec<u8>> {
    source.seek(SeekFrom::Start(element.start))?;
    read_up_to(source, element.len())
}

/// An element header at the start of `bytes`: its ID, how many bytes the ID
/// and size took, and its size (`None` for "unknown").
fn header(bytes: &[u8]) -> Option<(u32, usize, Option<u64>)> {
    let (id, id_len) = vint(bytes, true)?;
    if id_len > 4 {
        return None;
    }
    let (size, size_len) = vint(&bytes[id_len..], false)?;
    let unknown = size == (1u64 << (7 * size_len)) - 1;
    Some((id as u32, id_len + size_len, (!unknown).then_some(size)))
}

/// A variable-length integer: the first set bit gives its width. An ID keeps
/// that bit, a size drops it.
fn vint(bytes: &[u8], keep_marker: bool) -> Option<(u64, usize)> {
    let first = *bytes.first()?;
    if first == 0 {
        return None; // wider than 8 bytes
    }
    let width = first.leading_zeros() as usize + 1;
    if bytes.len() < width {
        return None;
    }
    let marker = 0x80u8 >> (width - 1);
    let mut value = u64::from(if keep_marker {
        first
    } else {
        first & (marker - 1)
    });
    for byte in &bytes[1..width] {
        value = (value << 8) | u64::from(*byte);
    }
    Some((value, width))
}

/// The children of a payload already read, as (ID, payload). Stops at the
/// first header that doesn't fit; an unknown size runs to the end.
fn children(mut data: &[u8]) -> impl Iterator<Item = (u32, &[u8])> {
    std::iter::from_fn(move || {
        let (id, used, size) = header(data)?;
        let rest = &data[used..];
        let size = size.map_or(rest.len(), |size| size.min(rest.len() as u64) as usize);
        let (payload, next) = rest.split_at(size);
        data = next;
        Some((id, payload))
    })
}

fn unsigned(payload: &[u8]) -> Option<u64> {
    (1..=8).contains(&payload.len()).then(|| {
        payload
            .iter()
            .fold(0u64, |value, b| (value << 8) | u64::from(*b))
    })
}

fn float(payload: &[u8]) -> Option<f64> {
    match payload.len() {
        4 => Some(f64::from(f32::from_be_bytes(payload.try_into().ok()?))),
        8 => Some(f64::from_be_bytes(payload.try_into().ok()?)),
        _ => None,
    }
}

/// Text as Matroska writes it: UTF-8, maybe padded with NULs.
fn text(payload: &[u8]) -> String {
    let end = payload
        .iter()
        .position(|b| *b == 0)
        .unwrap_or(payload.len());
    String::from_utf8_lossy(&payload[..end]).into_owned()
}

struct Image {
    data: Vec<u8>,
    named_cover: bool,
}

struct Found {
    fields: Fields,
    info_title: Option<String>,
    duration: Option<f64>,
    timecode_scale: u64,
    images: Vec<Image>,
}

impl Default for Found {
    fn default() -> Self {
        Found {
            fields: Fields::new(),
            info_title: None,
            duration: None,
            // Nanoseconds per timecode unit when Info doesn't say.
            timecode_scale: 1_000_000,
            images: Vec::new(),
        }
    }
}

impl Found {
    fn info(&mut self, payload: &[u8]) {
        for (id, value) in children(payload) {
            match id {
                TIMECODE_SCALE => {
                    if let Some(scale) = unsigned(value).filter(|s| *s > 0) {
                        self.timecode_scale = scale;
                    }
                }
                DURATION => self.duration = float(value),
                INFO_TITLE if self.info_title.is_none() => {
                    let title = text(value);
                    if !dart::trim(&title).is_empty() {
                        self.info_title = Some(title);
                    }
                }
                _ => {}
            }
        }
    }

    fn tags(&mut self, payload: &[u8]) {
        for (id, tag) in children(payload) {
            if id != TAG {
                continue;
            }
            let target = children(tag)
                .filter(|(id, _)| *id == TARGETS)
                .flat_map(|(_, targets)| children(targets))
                .find(|(id, _)| *id == TARGET_TYPE_VALUE)
                .and_then(|(_, value)| unsigned(value));
            let album = target.is_some_and(|t| t >= ALBUM_TARGET);
            for (id, simple) in children(tag) {
                if id == SIMPLE_TAG {
                    self.simple_tag(simple, album, 0);
                }
            }
        }
    }

    fn simple_tag(&mut self, payload: &[u8], album: bool, depth: u32) {
        let mut name = None;
        let mut value = None;
        for (id, child) in children(payload) {
            match id {
                TAG_NAME => name = Some(text(child)),
                TAG_STRING => value = Some(text(child)),
                SIMPLE_TAG if depth < MAX_DEPTH => self.simple_tag(child, album, depth + 1),
                _ => {}
            }
        }
        let (Some(name), Some(value)) = (name, value) else {
            return;
        };
        if let Some(field) = field_name(&name, album) {
            self.fields.entry(field).or_default().push(value);
        }
    }

    fn attachments(&mut self, payload: &[u8]) {
        for (id, file) in children(payload) {
            if id != ATTACHED_FILE {
                continue;
            }
            let mut mime = None;
            let mut name = None;
            let mut data = None;
            for (id, value) in children(file) {
                match id {
                    FILE_MIME_TYPE => mime = Some(text(value)),
                    FILE_NAME => name = Some(text(value)),
                    FILE_DATA => data = Some(value),
                    _ => {}
                }
            }
            if let (Some(mime), Some(data)) = (mime, data) {
                if mime.starts_with("image/") && !data.is_empty() {
                    // Matroska's convention names the front cover `cover.*`.
                    let named_cover = name.is_some_and(|n| {
                        n.to_ascii_lowercase().starts_with("cover.")
                            || n.eq_ignore_ascii_case("cover")
                    });
                    self.images.push(Image {
                        data: data.to_vec(),
                        named_cover,
                    });
                }
            }
        }
    }
}

/// The Vorbis field a tag name stands for, or `None` for one that names no
/// field at this target.
fn field_name(name: &str, album: bool) -> Option<String> {
    let upper = dart::to_upper_case(name);
    let field = match upper.as_str() {
        "" => return None,
        "TITLE" if album => "ALBUM",
        "ARTIST" if album => "ALBUMARTIST",
        // At the album's level these count the album's own parts.
        "TRACK" | "TRACKNUMBER" | "PART_NUMBER" | "DISC" | "DISCNUMBER" if album => return None,
        "TRACK" | "TRACKNUMBER" | "PART_NUMBER" => "TRACKNUMBER",
        "DISC" | "DISCNUMBER" => "DISCNUMBER",
        "ALBUM_ARTIST" => "ALBUMARTIST",
        // Matroska's own names, which say whose by what the tag is aimed at.
        "REPLAYGAIN_GAIN" if album => "REPLAYGAIN_ALBUM_GAIN",
        "REPLAYGAIN_PEAK" if album => "REPLAYGAIN_ALBUM_PEAK",
        "REPLAYGAIN_GAIN" => "REPLAYGAIN_TRACK_GAIN",
        "REPLAYGAIN_PEAK" => "REPLAYGAIN_TRACK_PEAK",
        other => other,
    };
    Some(field.to_owned())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn reads_variable_length_integers() {
        assert_eq!(vint(&[0x81], false), Some((1, 1)));
        assert_eq!(vint(&[0x40, 0x02], false), Some((2, 2)));
        assert_eq!(
            vint(&[0x1A, 0x45, 0xDF, 0xA3], true),
            Some((0x1A45_DFA3, 4))
        );
        assert_eq!(vint(&[0x00, 1, 2, 3, 4, 5, 6, 7, 8], false), None);
        assert_eq!(vint(&[0x20, 1], false), None, "cut short");
    }

    #[test]
    fn an_all_ones_size_is_unknown() {
        assert_eq!(header(&[0xA3, 0xFF]), Some((0xA3, 2, None)));
        assert_eq!(header(&[0xA3, 0x7F, 0xFF]), Some((0xA3, 3, None)));
        assert_eq!(header(&[0xA3, 0x85]), Some((0xA3, 2, Some(5))));
        assert_eq!(header(&[0x08, 0, 0, 0, 0, 0x81]), None, "a 5-byte ID");
    }

    #[test]
    fn children_stop_at_the_end_of_their_parent() {
        let data = [0x81, 0x82, 1, 2, 0x82, 0x85, 3];
        let kids: Vec<_> = children(&data).collect();
        assert_eq!(kids, vec![(0x81, &[1u8, 2][..]), (0x82, &[3u8][..])]);
    }

    /// A size as a one- or two-byte variable-length integer.
    fn size(len: usize) -> Vec<u8> {
        if len < 127 {
            vec![0x80 | len as u8]
        } else {
            assert!(len < 0x3FFF);
            vec![0x40 | (len >> 8) as u8, len as u8]
        }
    }

    /// An element: its ID's bytes, its size, the payload.
    fn el(id: &[u8], payload: &[u8]) -> Vec<u8> {
        [id, &size(payload.len()), payload].concat()
    }

    fn simple(name: &str, value: &str) -> Vec<u8> {
        el(
            &[0x67, 0xC8],
            &[
                el(&[0x45, 0xA3], name.as_bytes()),
                el(&[0x44, 0x87], value.as_bytes()),
            ]
            .concat(),
        )
    }

    fn file(segment: &[u8], known_size: bool) -> Vec<u8> {
        let segment_size = if known_size {
            size(segment.len())
        } else {
            vec![0xFF]
        };
        [
            &el(
                &[0x1A, 0x45, 0xDF, 0xA3],
                &[0x42, 0x82, 0x84, b'w', b'e', b'b', b'm'],
            )[..],
            &[0x18, 0x53, 0x80, 0x67],
            &segment_size,
            segment,
        ]
        .concat()
    }

    fn read_bytes(bytes: &[u8]) -> Option<super::super::AudioTags> {
        super::super::read(&mut std::io::Cursor::new(bytes), true).unwrap()
    }

    #[test]
    fn an_album_tag_names_the_album_and_a_track_tag_the_song() {
        let album = el(
            &[0x73, 0x73],
            &[
                el(&[0x63, 0xC0], &el(&[0x68, 0xCA], &[50])),
                simple("TITLE", "The Album"),
                simple("ARTIST", "The Band"),
                simple("PART_NUMBER", "9"),
            ]
            .concat(),
        );
        let track = el(
            &[0x73, 0x73],
            &[
                el(&[0x63, 0xC0], &el(&[0x68, 0xCA], &[30])),
                simple("TITLE", "Song"),
                simple("ARTIST", "Singer"),
                simple("PART_NUMBER", "4"),
                simple("DISC", "2/2"),
            ]
            .concat(),
        );
        let info = el(
            &[0x15, 0x49, 0xA9, 0x66],
            &[
                el(&[0x2A, 0xD7, 0xB1], &[0x0F, 0x42, 0x40]),
                el(&[0x44, 0x89], &1500.0f32.to_be_bytes()),
            ]
            .concat(),
        );
        let tags = el(&[0x12, 0x54, 0xC3, 0x67], &[album, track].concat());
        let segment = [info, tags].concat();
        // Known and unknown segment sizes read alike.
        for known in [true, false] {
            let read = read_bytes(&file(&segment, known)).unwrap();
            assert_eq!(read.title.as_deref(), Some("Song"));
            assert_eq!(read.artist.as_deref(), Some("Singer"));
            assert_eq!(read.album.as_deref(), Some("The Album"));
            assert_eq!(read.album_artist.as_deref(), Some("The Band"));
            assert_eq!(read.track_number, Some(4));
            assert_eq!(read.disc_number, Some(2));
            assert_eq!(read.duration_micros, Some(1_500_000));
        }
    }

    #[test]
    fn a_cover_named_cover_wins_over_an_earlier_picture() {
        let attached = |name: &str, data: &[u8]| {
            el(
                &[0x61, 0xA7],
                &[
                    el(&[0x46, 0x6E], name.as_bytes()),
                    el(&[0x46, 0x60], b"image/png"),
                    el(&[0x46, 0x5C], data),
                ]
                .concat(),
            )
        };
        let not_image = el(
            &[0x61, 0xA7],
            &[
                el(&[0x46, 0x60], b"text/plain"),
                el(&[0x46, 0x5C], b"lyrics"),
            ]
            .concat(),
        );
        let attachments = el(
            &[0x19, 0x41, 0xA4, 0x69],
            &[
                not_image,
                attached("back.png", &[9]),
                attached("Cover.PNG", &[1, 2]),
            ]
            .concat(),
        );
        let read = read_bytes(&file(&attachments, true)).unwrap();
        assert_eq!(read.cover, Some(vec![1, 2]));
        let read = super::super::read(&mut std::io::Cursor::new(file(&attachments, false)), false)
            .unwrap()
            .unwrap();
        assert_eq!(read.cover, None);
    }

    #[test]
    fn not_ebml_or_no_segment_is_not_handled() {
        assert!(!claims(b"OggS"));
        let only_header = el(&[0x1A, 0x45, 0xDF, 0xA3], &[]);
        assert!(read(&mut std::io::Cursor::new(only_header), false)
            .unwrap()
            .is_none());
    }

    #[test]
    fn names_follow_the_target() {
        assert_eq!(field_name("title", false).as_deref(), Some("TITLE"));
        assert_eq!(field_name("TITLE", true).as_deref(), Some("ALBUM"));
        assert_eq!(field_name("ARTIST", true).as_deref(), Some("ALBUMARTIST"));
        assert_eq!(
            field_name("PART_NUMBER", false).as_deref(),
            Some("TRACKNUMBER")
        );
        assert_eq!(field_name("PART_NUMBER", true), None);
        assert_eq!(field_name("disc", false).as_deref(), Some("DISCNUMBER"));
        assert_eq!(
            field_name("Album_Artist", false).as_deref(),
            Some("ALBUMARTIST")
        );
        assert_eq!(field_name("", false), None);
    }
}
