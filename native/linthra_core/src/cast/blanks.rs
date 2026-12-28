//! What an audio file says about itself and its owner, blanked before the
//! receiver sees it.
//!
//! Audio files carry a title, an artist and a cover, and sometimes who bought
//! them, comments and ratings. The receiver needs none of that to play them.
//! [find] looks for those places in a file, and [Blanks::apply] overwrites
//! them on their way out. Every byte keeps its place and the file its length,
//! so ranges and seeking are untouched: each format has a way to say "nothing
//! here", and that is what is written.
//!
//! Known are ID3, APE, FLAC, Ogg (Opus, Vorbis, FLAC), MP4 and WAV. Anything
//! else passes as it is.

/// How much is asked for at a time, and at most when going on right where the
/// last read ended.
pub const WINDOW: usize = 64 * 1024;
const MAX_WINDOW: usize = 1024 * 1024;
/// Limits on what finding out may cost: a broken file mustn't have the phone
/// read on forever.
const MAX_READS: usize = 64;
const MAX_BOXES: usize = 4096;
const MAX_COMMENTS: usize = 8 * 1024 * 1024;

/// The server went away in the middle.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Gone;

/// Reads up to so many bytes from a place in the file. None when the server
/// only serves files from their beginning.
pub type Read<'a> = dyn FnMut(u64, usize) -> Result<Option<Vec<u8>>, Gone> + 'a;

#[derive(Debug, Clone, PartialEq, Eq)]
enum With {
    Zeros(u64),
    Bytes(Vec<u8>),
}

/// What to write over a file, and where.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct Blanks(Vec<(u64, With)>);

impl Blanks {
    fn zeros(&mut self, at: u64, length: u64) {
        self.0.push((at, With::Zeros(length)));
    }

    fn bytes(&mut self, at: u64, bytes: &[u8]) {
        self.0.push((at, With::Bytes(bytes.to_vec())));
    }

    /// Writes over `part`, which is the file from `at` on.
    pub fn apply(&self, at: u64, part: &mut [u8]) {
        let end = at.saturating_add(part.len() as u64);
        for (from, with) in &self.0 {
            let length = match with {
                With::Zeros(length) => *length,
                With::Bytes(bytes) => bytes.len() as u64,
            };
            let start = at.max(*from);
            let stop = end.min(from.saturating_add(length));
            if start >= stop {
                continue;
            }
            let part = &mut part[(start - at) as usize..(stop - at) as usize];
            match with {
                With::Zeros(_) => part.fill(0),
                With::Bytes(bytes) => {
                    let skip = (start - from) as usize;
                    part.copy_from_slice(&bytes[skip..skip + part.len()]);
                }
            }
        }
    }
}

/// The file, read a window at a time.
struct File<'a, 'b> {
    read: &'a mut Read<'b>,
    reads: usize,
    at: u64,
    window: Vec<u8>,
}

impl File<'_, '_> {
    /// Exactly `length` bytes from `at`, or None when they aren't there.
    fn bytes(&mut self, at: u64, length: usize) -> Result<Option<&[u8]>, Gone> {
        if !self.has(at, length) {
            if self.reads >= MAX_READS {
                return Ok(None);
            }
            self.reads += 1;
            let goes_on = self.has(at, 0) || self.window.is_empty();
            let window = if goes_on {
                (self.window.len() * 2).clamp(WINDOW, MAX_WINDOW)
            } else {
                WINDOW
            };
            match (self.read)(at, length.max(window))? {
                Some(window) => (self.at, self.window) = (at, window),
                None => return Ok(None),
            }
            if !self.has(at, length) {
                return Ok(None);
            }
        }
        let start = (at - self.at) as usize;
        Ok(Some(&self.window[start..start + length]))
    }

    fn has(&self, at: u64, length: usize) -> bool {
        at.checked_sub(self.at)
            .is_some_and(|start| start.saturating_add(length as u64) <= self.window.len() as u64)
    }

    fn array<const N: usize>(&mut self, at: u64) -> Result<Option<[u8; N]>, Gone> {
        Ok(self.bytes(at, N)?.and_then(|bytes| bytes.try_into().ok()))
    }
}

/// What to blank in a file of `size` bytes, when that is known, that begins
/// with `start`.
pub fn find(size: Option<u64>, start: Vec<u8>, read: &mut Read) -> Result<Blanks, Gone> {
    let mut blanks = Blanks::default();
    let mut file = File {
        read,
        reads: 0,
        at: 0,
        window: start,
    };
    let audio = id3(&mut file, &mut blanks)?;
    let Some(head) = file.array::<12>(audio)? else {
        return Ok(blanks);
    };
    match &head {
        [b'f', b'L', b'a', b'C', ..] => flac(&mut file, audio + 4, &mut blanks)?,
        [b'O', b'g', b'g', b'S', ..] => return ogg(&mut file, audio, blanks),
        [b'R', b'I', b'F', b'F', _, _, _, _, b'W', b'A', b'V', b'E'] => {
            wav(&mut file, audio + 12, &mut blanks)?;
        }
        [_, _, _, _, b'f', b't', b'y', b'p', ..] => {
            mp4(&mut file, audio, size, Inside::File, &mut 0, &mut blanks)?;
            return Ok(blanks);
        }
        _ => {}
    }
    if let Some(size) = size {
        tail(&mut file, audio, size, &mut blanks)?;
    }
    Ok(blanks)
}

/// ID3v2 in front of the audio. Answers where the audio begins.
fn id3(file: &mut File, blanks: &mut Blanks) -> Result<u64, Gone> {
    let mut at = 0;
    // Badly tagged files have two.
    for _ in 0..4 {
        let Some([b'I', b'D', b'3', major, _, flags, size @ ..]) = file.array::<10>(at)? else {
            break;
        };
        if size.iter().any(|byte| byte & 0x80 != 0) {
            break;
        }
        let size = size.iter().fold(0, |n, byte| n << 7 | u64::from(*byte));
        let footer = major >= 4 && flags & 0x10 != 0;
        // An empty tag is nothing but padding. It has no other header and
        // nothing to unscramble.
        blanks.bytes(at + 5, &[if footer { 0x10 } else { 0 }]);
        blanks.zeros(at + 10, size);
        at += 10 + size + if footer { 10 } else { 0 };
    }
    Ok(at)
}

/// Comments, pictures and the like become padding.
fn flac(file: &mut File, mut at: u64, blanks: &mut Blanks) -> Result<(), Gone> {
    const NEEDED: [u8; 3] = [0, 1, 3]; // Stream info, padding, seek table.
    const PADDING: u8 = 1;
    for _ in 0..MAX_BOXES {
        let Some([kind, a, b, c]) = file.array(at)? else {
            break;
        };
        let length = u64::from(u32::from_be_bytes([0, a, b, c]));
        if !NEEDED.contains(&(kind & 0x7f)) {
            blanks.bytes(at, &[kind & 0x80 | PADDING]);
            blanks.zeros(at + 4, length);
        }
        at += 4 + length;
        if kind & 0x80 != 0 {
            break;
        }
    }
    Ok(())
}

fn wav(file: &mut File, mut at: u64, blanks: &mut Blanks) -> Result<(), Gone> {
    for _ in 0..MAX_BOXES {
        let Some([a, b, c, d, length @ ..]) = file.array::<8>(at)? else {
            break;
        };
        let length = u64::from(u32::from_le_bytes(length));
        if !matches!(&[a, b, c, d], b"fmt " | b"data" | b"fact" | b"JUNK") {
            blanks.bytes(at, b"JUNK");
            blanks.zeros(at + 8, length);
        }
        at += 8 + length + length % 2;
    }
    Ok(())
}

/// What a file that begins at `audio` ends with: ID3v1, and an APE tag before
/// it. Both stay, empty, so that what comes before is still where the sound
/// ends.
fn tail(file: &mut File, audio: u64, size: u64, blanks: &mut Blanks) -> Result<(), Gone> {
    const APE: u64 = 32; // The length of its footer, and of its header.
    let mut end = size;
    // All of what is looked at below, in one go.
    file.bytes(size.saturating_sub(128 + APE), 1)?;
    if let Some(at) = end.checked_sub(128).filter(|at| *at >= audio) {
        if file.bytes(at, 3)? == Some(b"TAG") {
            blanks.zeros(at + 3, 124);
            blanks.bytes(size - 1, &[255]); // No genre. 0 is blues.
            end = at;
        }
    }
    let Some(footer) = end.checked_sub(APE).filter(|at| *at >= audio) else {
        return Ok(());
    };
    let Some(b"APETAGEX") = file.bytes(footer, 8)? else {
        return Ok(());
    };
    let Some(length) = file.array(footer + 12)? else {
        return Ok(());
    };
    // Counts the footer, and not the header there usually is as well.
    let length = u64::from(u32::from_le_bytes(length));
    let Some(items) = end.checked_sub(length).filter(|at| *at >= audio) else {
        return Ok(());
    };
    blanks.zeros(footer + 16, 4);
    blanks.zeros(items, footer.saturating_sub(items));
    if let Some(header) = items.checked_sub(APE) {
        if file.bytes(header, 8)? == Some(b"APETAGEX") {
            blanks.zeros(header + 16, 4);
        }
    }
    Ok(())
}

/// Which box of an MP4 file is being looked into.
#[derive(Clone, Copy, PartialEq, Eq)]
enum Inside {
    File,
    Movie,
    Track,
    Media,
    Information,
    Samples,
    Descriptions,
    /// One codec's, where iTunes puts who bought the song.
    Description,
}

/// Boxes that describe the song or its owner become free space.
fn mp4(
    file: &mut File,
    mut at: u64,
    end: Option<u64>,
    inside: Inside,
    seen: &mut usize,
    blanks: &mut Blanks,
) -> Result<(), Gone> {
    while end.is_none_or(|end| at < end) && *seen < MAX_BOXES {
        *seen += 1;
        let Some([a, b, c, d, name @ ..]) = file.array::<8>(at)? else {
            break;
        };
        let (header, length) = match u32::from_be_bytes([a, b, c, d]) {
            // To the end of the file.
            0 => match end {
                Some(end) => (8, end - at),
                None => break,
            },
            1 => match file.array(at + 8)? {
                Some(length) => (16, u64::from_be_bytes(length)),
                None => break,
            },
            length => (8, u64::from(length)),
        };
        let Some(next) = at.checked_add(length).filter(|_| length >= header) else {
            break;
        };
        if end.is_some_and(|end| next > end) {
            break;
        }
        let deeper = match (inside, &name) {
            (Inside::File, b"moov") => Some((Inside::Movie, 0)),
            (Inside::Movie, b"trak") => Some((Inside::Track, 0)),
            (Inside::Track, b"mdia") => Some((Inside::Media, 0)),
            (Inside::Media, b"minf") => Some((Inside::Information, 0)),
            (Inside::Information, b"stbl") => Some((Inside::Samples, 0)),
            (Inside::Samples, b"stsd") => Some((Inside::Descriptions, 8)),
            (Inside::Descriptions, b"mp4a" | b"alac" | b"fLaC" | b"Opus") => {
                // QuickTime's later versions have more fields in front.
                let more = match file.array(at + header + 8)? {
                    Some([0, 1]) => 16,
                    Some([0, 2]) => 36,
                    _ => 0,
                };
                Some((Inside::Description, 28 + more))
            }
            _ => None,
        };
        if let Some((deeper, skip)) = deeper {
            let from = at + header + skip;
            mp4(file, from, Some(next), deeper, seen, blanks)?;
        } else if matches!(
            &name,
            b"udta" | b"meta" | b"uuid" | b"pinf" | b"free" | b"skip"
        ) {
            blanks.bytes(at + 4, b"free");
            blanks.zeros(at + header, length - header);
        }
        at = next;
    }
    Ok(())
}

/// The second packet of an Ogg stream holds the comments. It gets a new text
/// of the same length, all spaces, and its pages new checksums.
fn ogg(file: &mut File, start: u64, mut blanks: Blanks) -> Result<Blanks, Gone> {
    let mut at = start;
    // The pages the comments are on, and where in them they are.
    let mut pages = Vec::new();
    let mut first = 0;
    let mut starts = Vec::new();
    let mut parts = Vec::new();
    let mut packet = 0;
    while packet < 2 {
        let Some(head) = file.array::<27>(at)? else {
            return Ok(blanks);
        };
        if !head.starts_with(b"OggS") || pages.len() > MAX_COMMENTS {
            return Ok(blanks);
        }
        let count = usize::from(head[26]);
        let Some(lacing) = file.bytes(at + 27, count)?.map(<[u8]>::to_vec) else {
            return Ok(blanks);
        };
        let body: usize = lacing.iter().map(|&n| usize::from(n)).sum();
        let length = 27 + count + body;
        let Some(page) = file.bytes(at, length)?.map(<[u8]>::to_vec) else {
            return Ok(blanks);
        };
        let (in_comments, known) = (packet == 1, parts.len());
        let mut from = pages.len() + 27 + count;
        for size in lacing {
            let size = usize::from(size);
            if packet == 1 {
                parts.push(from..from + size);
            }
            from += size;
            if size < 255 {
                packet += 1;
            }
        }
        // They can begin right behind the first packet, on its page.
        if in_comments || parts.len() > known {
            if pages.is_empty() {
                first = at;
            }
            starts.push(pages.len());
            pages.extend_from_slice(&page);
        }
        at += length as u64;
    }

    let comments: Vec<u8> = parts
        .iter()
        .flat_map(|part| &pages[part.clone()])
        .copied()
        .collect();
    let Some(empty) = no_comments(&comments) else {
        return Ok(blanks);
    };
    let mut empty = empty.into_iter();
    for part in parts {
        for (byte, new) in pages[part].iter_mut().zip(&mut empty) {
            *byte = new;
        }
    }
    starts.push(pages.len());
    for page in starts.windows(2) {
        let page = &mut pages[page[0]..page[1]];
        page[22..26].fill(0);
        let sum = checksum(page).to_le_bytes();
        page[22..26].copy_from_slice(&sum);
    }
    blanks.bytes(first, &pages);
    Ok(blanks)
}

/// A comment packet as long as `packet` with no comments in it.
fn no_comments(packet: &[u8]) -> Option<Vec<u8>> {
    let (kept, ending): (usize, &[u8]) = match packet {
        [b'O', b'p', b'u', b's', b'T', b'a', b'g', b's', ..] => (8, &[]),
        [3, b'v', b'o', b'r', b'b', b'i', b's', ..] => (7, &[1]),
        // FLAC in Ogg, whose first block after the header is this one.
        [kind, ..] if kind & 0x7f == 4 => (4, &[]),
        _ => return None,
    };
    let vendor = packet.len().checked_sub(kept + 8 + ending.len())?;
    let mut empty = packet[..kept].to_vec();
    empty.extend(u32::try_from(vendor).ok()?.to_le_bytes());
    empty.resize(empty.len() + vendor, b' ');
    empty.extend([0; 4]);
    empty.extend(ending);
    Some(empty)
}

/// Ogg's CRC-32: not the usual one, its bits aren't reversed.
fn checksum(page: &[u8]) -> u32 {
    page.iter().fold(0, |sum, byte| {
        (0..8).fold(sum ^ u32::from(*byte) << 24, |sum: u32, _| {
            let carry = sum >> 31;
            (sum << 1) ^ (carry * 0x04c1_1db7)
        })
    })
}

#[cfg(test)]
#[path = "blanks_test.rs"]
mod tests;
