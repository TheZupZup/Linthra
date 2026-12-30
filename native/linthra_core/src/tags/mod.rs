//! Reads the tags of FLAC, Ogg Vorbis, Opus, MP3, MP4 (M4A), WAV, AIFF and
//! Monkey's Audio files: title, artists, album, track number, length and
//! cover.
//!
//! MP3 follows the ID3v2, ID3v1, APE and MPEG audio specs ([mp3], [ape]), MP4
//! ISO/IEC 14496-12 with the iTunes tags ([mp4]), and WAV and AIFF their chunk
//! layouts ([riff]), held to `mp3_cases.txt`, `mp4_cases.txt` and
//! `lossless_cases.txt` in `test/fixtures/tags/`. FLAC, Ogg and Opus give the same reading
//! as the Dart one that follows the spec
//! (`lib/core/sources/local/vorbis_tags_in_the_clear.dart` plus
//! `FilesystemLocalMetadataReader.vorbisMetadata`), and held to it by the
//! files and expectations in `test/fixtures/tags/`. Where Rust and Dart differ
//! by default (what `trim` removes, what `\s` matches, upper-casing, base64),
//! this follows Dart, in [dart].
//!
//! Total about what the file holds: anything that isn't one of these formats,
//! or whose comments don't hold together, reads as `None`. Not about reading
//! it: an I/O error is returned, never read around, since a read that could
//! not finish says nothing about the tags.

#[cfg(target_os = "android")]
mod android;
mod ape;
#[cfg(test)]
mod corpus_cases_test;
mod covers;
pub(crate) mod dart;
mod flac;
mod id3v2;
mod matroska;
mod mp3;
mod mp4;
mod mpeg;
mod ogg;
mod picture;
mod riff;
#[cfg(test)]
mod shared_cases_test;
mod vorbis_comments;
mod wavpack;

/// Each format's reader on its own, for the fuzz targets in `fuzz/`: through
/// [read] a format is only reached once the fuzzer has found its magic.
/// Built only when `cargo fuzz` builds the crate (`--cfg fuzzing`).
#[cfg(fuzzing)]
pub mod fuzz {
    use std::io::Cursor;

    /// Runs the reader `format` names on `data`, with and without the
    /// cover, and drops whatever it reads: a fuzz run only looks for panics.
    pub fn read(format: &str, data: &[u8]) {
        for with_cover in [false, true] {
            let mut source = Cursor::new(data);
            let _ = match format {
                "flac" => super::flac::read(&mut source, with_cover).map(|_| ()),
                "ogg" => super::ogg::read(&mut source, with_cover).map(|_| ()),
                "mp3" => super::mp3::read(&mut source, with_cover).map(|_| ()),
                "mp4" => super::mp4::read(&mut source, with_cover).map(|_| ()),
                "wav" => super::riff::read_wav(&mut source, with_cover).map(|_| ()),
                "aiff" => super::riff::read_aiff(&mut source, with_cover).map(|_| ()),
                "ape" => super::ape::read_monkeys_audio(&mut source, with_cover).map(|_| ()),
                "matroska" => super::matroska::read(&mut source, with_cover).map(|_| ()),
                "wavpack" => super::wavpack::read(&mut source, with_cover).map(|_| ()),
                "any" => super::read(&mut source, with_cover).map(|_| ()),
                _ => panic!("no fuzz target for {format}"),
            };
        }
    }

    /// The parsers that work on bytes already read: an ID3v2 body (its
    /// version and flags from the first two bytes), Vorbis comments and a
    /// FLAC picture block.
    pub fn parse(format: &str, data: &[u8]) {
        match format {
            "id3v2" => {
                if let [major, flags, body @ ..] = data {
                    let _ = super::id3v2::parse(*major, *flags, body, true);
                }
            }
            "vorbis_comments" => {
                for skip in [false, true] {
                    let _ = super::vorbis_comments::parse(data, data.len() as u64, skip);
                }
            }
            "picture" => {
                let _ = super::picture::parse(data);
            }
            _ => panic!("no fuzz target for {format}"),
        }
    }
}

use crate::replay_gain::Gain;
use std::collections::HashMap;
use std::fs::File;
use std::io::{self, Read, Seek, SeekFrom};
use std::path::Path;

pub use covers::spans as cover_spans;

/// Comments keyed by upper-cased field name, values in file order.
pub type Fields = HashMap<String, Vec<String>>;

/// What a file's tags say. Every field is `None` when the file has no usable
/// value for it: blank text and a zero track number or length count as none.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct AudioTags {
    pub title: Option<String>,
    /// Every ARTIST, joined with ", ": a repeated field is a joint credit.
    pub artist: Option<String>,
    /// Every ALBUMARTIST (or ALBUM_ARTIST when there is none), joined.
    pub album_artist: Option<String>,
    pub album: Option<String>,
    pub track_number: Option<i64>,
    /// The disc of a multi-disc release: DISCNUMBER, TPOS, `disk` or APE's
    /// Disc, read by [disc_number].
    pub disc_number: Option<i64>,
    pub duration_micros: Option<i64>,
    /// How loud it is, from its ReplayGain tags.
    pub gain: Gain,
    /// The front cover, or the first picture when none is marked as one.
    pub cover: Option<Vec<u8>>,
    /// How long its pictures are, zero when it has none. Told only when they
    /// weren't asked for: two songs of an album with pictures of one length
    /// have the same ones.
    pub pictures_length: u64,
}

/// The raw read, before the fields become [AudioTags].
struct VorbisTags {
    fields: Fields,
    duration_micros: Option<i64>,
    cover: Option<Vec<u8>>,
    pictures_length: u64,
}

/// Reads the file at `path`. The cover is only looked for when `with_cover`.
pub fn read_file(path: &Path, with_cover: bool) -> io::Result<Option<AudioTags>> {
    read(&mut File::open(path)?, with_cover)
}

/// Reads tags from `source`, from its start.
pub fn read<R: Read + Seek>(source: &mut R, with_cover: bool) -> io::Result<Option<AudioTags>> {
    source.seek(SeekFrom::Start(0))?;
    let head = read_up_to(source, 12)?;
    let magic = &head[..head.len().min(4)];
    if flac::is_flac(magic) {
        // The FLAC walk starts right after its magic.
        source.seek(SeekFrom::Start(4))?;
        return Ok(flac::read(source, with_cover)?.map(AudioTags::from_vorbis));
    }
    if ogg::is_page(magic, 0) {
        return Ok(ogg::read(source, with_cover)?.map(AudioTags::from_vorbis));
    }
    if matroska::claims(&head) {
        return Ok(matroska::read(source, with_cover)?.map(AudioTags::from_vorbis));
    }
    if mp4::claims(&head) {
        return mp4::read(source, with_cover);
    }
    if riff::claims_wav(&head) {
        return riff::read_wav(source, with_cover);
    }
    if riff::claims_aiff(&head) {
        return riff::read_aiff(source, with_cover);
    }
    if ape::claims_monkeys_audio(&head) {
        return ape::read_monkeys_audio(source, with_cover);
    }
    if wavpack::claims(&head) {
        return wavpack::read(source, with_cover);
    }
    if let Some((start, id3)) = mp3::tag_before_stream(source, with_cover)? {
        return Ok(Some(
            stream_after_tag(source, start, with_cover)?.merged_under(id3),
        ));
    }
    if mp3::claims(magic) {
        return mp3::read(source, with_cover);
    }
    Ok(None)
}

/// The FLAC or Ogg stream that starts at `start`, after an ID3v2 tag some
/// taggers put in front of it. Empty when that stream doesn't read.
fn stream_after_tag<R: Read + Seek>(
    source: &mut R,
    start: u64,
    with_cover: bool,
) -> io::Result<AudioTags> {
    let mut stream = Offset {
        inner: source,
        start,
    };
    stream.seek(SeekFrom::Start(0))?;
    let magic = read_up_to(&mut stream, 4)?;
    let read = if flac::is_flac(&magic) {
        flac::read(&mut stream, with_cover)?
    } else {
        ogg::read(&mut stream, with_cover)?
    };
    Ok(read.map(AudioTags::from_vorbis).unwrap_or_default())
}

/// A source seen from `start` on, so a reader that seeks from the start of
/// a file reads a stream that starts further in.
struct Offset<'a, R> {
    inner: &'a mut R,
    start: u64,
}

impl<R: Read> Read for Offset<'_, R> {
    fn read(&mut self, buf: &mut [u8]) -> io::Result<usize> {
        self.inner.read(buf)
    }
}

impl<R: Seek> Seek for Offset<'_, R> {
    fn seek(&mut self, to: SeekFrom) -> io::Result<u64> {
        let to = match to {
            SeekFrom::Start(n) => SeekFrom::Start(self.start.saturating_add(n)),
            other => other,
        };
        let at = self.inner.seek(to)?;
        at.checked_sub(self.start)
            .ok_or_else(|| io::Error::new(io::ErrorKind::InvalidInput, "before the stream"))
    }
}

impl AudioTags {
    /// These tags, each field this lacks taken from the ID3v2 tag in front.
    fn merged_under(self, id3: id3v2::Id3v2) -> AudioTags {
        AudioTags {
            title: self.title.or_else(|| first(&id3.title)),
            artist: self.artist.or_else(|| joined(&id3.artist)),
            album_artist: self.album_artist.or_else(|| joined(&id3.album_artist)),
            album: self.album.or_else(|| first(&id3.album)),
            track_number: self.track_number.or_else(|| {
                id3.track
                    .as_ref()
                    .and_then(|values| values.first())
                    .and_then(|value| track_number(value))
            }),
            disc_number: self.disc_number.or_else(|| id3.disc_number()),
            duration_micros: self.duration_micros,
            gain: self.gain.or(id3.gain()),
            pictures_length: self.pictures_length + id3.pictures_length,
            cover: self.cover.or_else(|| picture::cover(id3.pictures)),
        }
    }

    fn from_vorbis(raw: VorbisTags) -> Self {
        let fields = &raw.fields;
        let artists = non_blank(fields.get("ARTIST"));
        let mut album_artists = non_blank(fields.get("ALBUMARTIST"));
        if album_artists.is_empty() {
            album_artists = non_blank(fields.get("ALBUM_ARTIST"));
        }
        let joined = |values: Vec<String>| (!values.is_empty()).then(|| values.join(", "));
        AudioTags {
            title: non_blank(fields.get("TITLE")).into_iter().next(),
            artist: joined(artists),
            album_artist: joined(album_artists),
            album: non_blank(fields.get("ALBUM")).into_iter().next(),
            track_number: fields
                .get("TRACKNUMBER")
                .and_then(|values| values.first())
                .and_then(|value| dart::leading_number(value))
                .filter(|number| *number > 0),
            disc_number: fields
                .get("DISCNUMBER")
                .and_then(|values| values.first())
                .and_then(|value| disc_number(value)),
            duration_micros: raw.duration_micros.filter(|micros| *micros > 0),
            gain: Gain::from_tags(|name| fields.get(name)?.first().map(String::as_str)),
            cover: raw.cover,
            pictures_length: raw.pictures_length,
        }
    }
}

/// The values, trimmed the way Dart trims, with the blank ones left out.
fn non_blank(values: Option<&Vec<String>>) -> Vec<String> {
    values
        .into_iter()
        .flatten()
        .map(|value| dart::trim(value))
        .filter(|value| !value.is_empty())
        .map(str::to_owned)
        .collect()
}

/// A TRCK (MP3) or CDDB (MP4) track: `3` or `3/12`, the forms ID3 gives it. `3 of
/// 12`, `1/` or a vinyl side's `A1` don't say which track it is, so they give
/// none, as with the package the app read MP3 with before.
fn track_number(value: &str) -> Option<i64> {
    let value = dart::trim(value);
    let number = match value.split_once('/') {
        Some((number, total)) if !total.is_empty() && total.bytes().all(|b| b.is_ascii_digit()) => {
            number
        }
        Some(_) => return None,
        None => value,
    };
    if number.is_empty() || !number.bytes().all(|b| b.is_ascii_digit()) {
        return None;
    }
    number.parse().ok().filter(|n| *n > 0)
}

/// A disc field (`1`, `1/2`, `02`): the digits it starts with once trimmed,
/// as the Android listing reads the disc it is handed
/// (`MethodChannelSafDocumentLister._discNumber`), so a folder reads the same
/// disc on either platform. A value that doesn't start with a digit (`-1`,
/// `/2`, `Disc 1`, `A`) says nothing trustworthy, and zero is no disc.
fn disc_number(value: &str) -> Option<i64> {
    let value = dart::trim(value);
    let digits = value.len() - value.trim_start_matches(|c: char| c.is_ascii_digit()).len();
    value[..digits].parse().ok().filter(|n| *n > 0)
}

/// The first non-blank value.
fn first(values: &Option<Vec<String>>) -> Option<String> {
    values
        .iter()
        .flatten()
        .map(|value| dart::trim(value))
        .find(|value| !value.is_empty())
        .map(str::to_owned)
}

/// Every non-blank value, joined: several artists are a joint credit.
fn joined(values: &Option<Vec<String>>) -> Option<String> {
    let kept: Vec<&str> = values
        .iter()
        .flatten()
        .map(|value| dart::trim(value))
        .filter(|value| !value.is_empty())
        .collect();
    (!kept.is_empty()).then(|| kept.join(", "))
}

/// Bytes as Latin-1: one character each.
fn latin1(bytes: &[u8]) -> String {
    bytes.iter().map(|b| char::from(*b)).collect()
}

/// UTF-8, or Latin-1 when the bytes aren't UTF-8: what a tagger that writes
/// the system's legacy code page produces.
fn utf8_or_latin1(bytes: &[u8]) -> String {
    match std::str::from_utf8(bytes) {
        Ok(text) => text.to_owned(),
        Err(_) => latin1(bytes),
    }
}

/// Up to `n` bytes from `source`: fewer only at the end of the file.
fn read_up_to<R: Read>(source: &mut R, n: u64) -> io::Result<Vec<u8>> {
    let mut bytes = Vec::new();
    source.take(n).read_to_end(&mut bytes)?;
    Ok(bytes)
}

fn u32_le(bytes: &[u8], at: usize) -> u32 {
    u32::from_le_bytes([bytes[at], bytes[at + 1], bytes[at + 2], bytes[at + 3]])
}

fn u32_be(bytes: &[u8], at: usize) -> u32 {
    u32::from_be_bytes([bytes[at], bytes[at + 1], bytes[at + 2], bytes[at + 3]])
}

#[cfg(test)]
mod tests {
    use super::{disc_number, track_number};

    #[test]
    fn a_disc_is_the_number_the_field_starts_with() {
        assert_eq!(disc_number("1"), Some(1));
        assert_eq!(disc_number(" 2/3 "), Some(2));
        assert_eq!(disc_number("02"), Some(2));
        assert_eq!(disc_number("3 of 4"), Some(3));
        assert_eq!(disc_number("\u{feff}4"), Some(4));
        for odd in [
            "",
            "0",
            "00/2",
            "-1",
            "/2",
            "Disc 1",
            "A",
            "+1",
            "99999999999999999999",
        ] {
            assert_eq!(disc_number(odd), None, "{odd:?}");
        }
    }

    #[test]
    fn a_track_is_a_number_or_a_number_out_of_a_total() {
        assert_eq!(track_number("3"), Some(3));
        assert_eq!(track_number(" 3/12 "), Some(3));
        assert_eq!(track_number("03"), Some(3));
        for odd in ["A1", "3 of 12", "1/", "1 / 10", "/12", "0", "", "x3/4"] {
            assert_eq!(track_number(odd), None, "{odd:?}");
        }
    }
}
