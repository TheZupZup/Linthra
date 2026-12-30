//! WavPack (`.wv`): blocks that each open with a 32-byte `wvpk` header, and
//! an APE tag at the end (or an ID3v1 tag after it), as Monkey's Audio has.
//!
//! The first block's header gives the length: the stream's total samples,
//! and the sample rate from its flags (one of fifteen standard rates, or a
//! custom one in the block's metadata, which isn't read: the length is
//! unknown then).

use std::io::{self, Read, Seek, SeekFrom};

use super::{ape, read_up_to, u32_le, AudioTags};

/// The rates the flags' sample-rate index names, in order; 15 is custom.
const RATES: [u64; 15] = [
    6_000, 8_000, 9_600, 11_025, 12_000, 16_000, 22_050, 24_000, 32_000, 44_100, 48_000, 64_000,
    88_200, 96_000, 192_000,
];

/// Whether `head` opens a WavPack file.
pub fn claims(head: &[u8]) -> bool {
    head.starts_with(b"wvpk")
}

pub fn read<R: Read + Seek>(source: &mut R, with_cover: bool) -> io::Result<Option<AudioTags>> {
    let length = source.seek(SeekFrom::End(0))?;
    source.seek(SeekFrom::Start(0))?;
    let header = read_up_to(source, 32)?;
    if header.len() < 32 {
        return Ok(None);
    }
    let duration_micros = duration_micros(&header);

    let v1 = super::mp3::id3v1(source, length)?;
    let end = length - if v1.is_some() { 128 } else { 0 };
    let ape = ape::read_tag(source, end, with_cover)?.unwrap_or_default();
    let v1 = v1.unwrap_or_default();
    Ok(Some(AudioTags {
        title: ape.title().or(v1.title),
        artist: ape.artist().or(v1.artist),
        album_artist: ape.album_artist(),
        album: ape.album().or(v1.album),
        track_number: ape.track_number().or(v1.track),
        disc_number: ape.disc_number(),
        duration_micros,
        gain: ape.gain,
        pictures_length: ape.pictures_length,
        cover: ape.cover,
    }))
}

/// The length the first block's header gives, when it gives one.
fn duration_micros(header: &[u8]) -> Option<i64> {
    // 40 bits of total samples: the low 32 at 12, the high 8 at 11 (in
    // version 0x410 and later; earlier writers leave that byte 0). All ones
    // in the low 32 with no high byte: unknown.
    let low = u64::from(u32_le(header, 12));
    let high = u64::from(header[11]);
    if high == 0 && low == u64::from(u32::MAX) {
        return None;
    }
    let samples = (high << 32) | low;
    let flags = u32_le(header, 24);
    let rate = *RATES.get(((flags >> 23) & 0x0F) as usize)?;
    (samples > 0)
        .then(|| i64::try_from(u128::from(samples) * 1_000_000 / u128::from(rate)).ok())
        .flatten()
}

#[cfg(test)]
mod tests {
    use super::duration_micros;

    fn header(samples: u32, high: u8, rate_index: u32) -> Vec<u8> {
        let mut h = vec![0u8; 32];
        h[..4].copy_from_slice(b"wvpk");
        h[11] = high;
        h[12..16].copy_from_slice(&samples.to_le_bytes());
        h[24..28].copy_from_slice(&(rate_index << 23).to_le_bytes());
        h
    }

    #[test]
    fn the_length_is_the_samples_over_the_flagged_rate() {
        assert_eq!(duration_micros(&header(44_100 * 3, 0, 9)), Some(3_000_000));
        assert_eq!(duration_micros(&header(4_000, 0, 1)), Some(500_000));
        assert_eq!(duration_micros(&header(0, 1, 10)), Some(89_478_485_333));
    }

    #[test]
    fn an_unknown_count_or_a_custom_rate_gives_no_length() {
        assert_eq!(duration_micros(&header(u32::MAX, 0, 9)), None);
        assert_eq!(duration_micros(&header(1_000, 0, 15)), None);
        assert_eq!(duration_micros(&header(0, 0, 9)), None);
    }
}
