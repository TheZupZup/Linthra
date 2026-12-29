//! Reads the tags of a file on the server without reading the file: the
//! readers of [crate::tags] seek around in it, and only what they look at is
//! asked for.
//!
//! That is what makes the names of a large library affordable: well under
//! 100 kB a song, a cover in the middle of the tags left out
//! ([tags::cover_spans]).

use std::io::{self, Read, Seek, SeekFrom};
use std::ops::Range;

use super::client::{Client, File, NoFile, Problem};
use super::path::DavPath;
use crate::tags::{self, AudioTags};

/// How much of a file is asked for.
struct Steps {
    /// First: the names are nearly always in it.
    head: u64,
    /// Elsewhere, more each time what follows is wanted too.
    piece: u64,
    largest_piece: u64,
    /// What is this near the end is read up to it. An Ogg's length is on its
    /// last page, which is up to 64 kB, and old tags are in the last bytes.
    tail: u64,
    /// What nobody looks at is left out when it is this long.
    worth_leaving_out: u64,
    /// What a file's tags may cost. One that needs more goes by its name.
    most_asked: usize,
    most_read: u64,
}

const STEPS: Steps = Steps {
    head: 32 << 10,
    piece: 16 << 10,
    largest_piece: 512 << 10,
    tail: 72 << 10,
    worth_leaving_out: 4 << 10,
    most_asked: 16,
    most_read: 4 << 20,
};

/// For the cover, which is wanted whole.
const COVER_STEPS: Steps = Steps {
    head: 128 << 10,
    piece: 128 << 10,
    largest_piece: 2 << 20,
    most_asked: 32,
    most_read: 24 << 20,
    ..STEPS
};

/// Where files are read from.
pub trait Files: Sync {
    /// See [Client::read_file].
    fn read_file(&self, path: &DavPath, from: u64, to: Option<u64>) -> Result<File, NoFile>;
}

impl Files for Client {
    fn read_file(&self, path: &DavPath, from: u64, to: Option<u64>) -> Result<File, NoFile> {
        Client::read_file(self, path, from, to)
    }
}

/// The tags of the song at `path`, without its cover. None for a file that
/// has none, or that doesn't give them up for a reasonable effort.
pub fn read(server: &impl Files, path: &DavPath) -> Result<Option<AudioTags>, Problem> {
    read_in(&STEPS, server, path, false)
}

/// The cover in the song at `path`.
pub fn read_cover(server: &impl Files, path: &DavPath) -> Result<Option<Vec<u8>>, Problem> {
    let tags = read_in(&COVER_STEPS, server, path, true)?;
    Ok(tags.and_then(|tags| tags.cover))
}

fn read_in(
    steps: &Steps,
    server: &impl Files,
    path: &DavPath,
    with_cover: bool,
) -> Result<Option<AudioTags>, Problem> {
    let mut file = Distant {
        steps,
        server,
        path,
        at: 0,
        size: 0,
        sends_parts: true,
        blocks: Vec::new(),
        unwanted: Vec::new(),
        asked: 0,
        problem: None,
    };
    let read = file.ask(0, steps.head).and_then(|()| {
        if !with_cover {
            let mut unwanted = tags::cover_spans(&mut file)?;
            unwanted.retain(|span| span.end - span.start >= steps.worth_leaving_out);
            file.unwanted = unwanted;
        }
        tags::read(&mut file, with_cover)
    });
    match (read, file.problem) {
        (Ok(tags), _) => Ok(tags),
        (Err(_), Some(problem)) => Err(problem),
        (Err(_), None) => Ok(None),
    }
}

/// A file on the server, as if it were here.
struct Distant<'a, F> {
    steps: &'a Steps,
    server: &'a F,
    path: &'a DavPath,
    at: u64,
    size: u64,
    /// Whether the server sends parts of files, or always the whole.
    sends_parts: bool,
    /// What was read of it, each with where it starts.
    blocks: Vec<(u64, Vec<u8>)>,
    /// What nobody looks at. It reads as zeros.
    unwanted: Vec<Range<u64>>,
    asked: usize,
    /// Why the server didn't give a part, when that is what went wrong.
    problem: Option<Problem>,
}

impl<F: Files> Distant<'_, F> {
    /// Reads `length` bytes from `from` on.
    fn ask(&mut self, from: u64, length: u64) -> io::Result<()> {
        let read: u64 = self.blocks.iter().map(|(_, b)| b.len() as u64).sum();
        // One that only sends whole files sends all that is before it too.
        let far = !self.sends_parts && from > self.steps.largest_piece;
        if far || self.asked == self.steps.most_asked || read + length > self.steps.most_read {
            return Err(io::Error::other("more than its tags are worth"));
        }
        self.asked += 1;
        let answer = self
            .server
            .read_file(self.path, from, Some(from + length - 1));
        let file = match answer {
            Ok(file) => file,
            // Empty, or shorter than it was a moment ago.
            Err(NoFile::PastTheEnd(_)) => return Err(io::ErrorKind::UnexpectedEof.into()),
            Err(NoFile::Problem(problem)) => return Err(self.failed(problem)),
        };
        let Some(size) = file.size else {
            return Err(io::Error::other("it doesn't say how long it is"));
        };
        if self.asked > 1 && size != self.size {
            return Err(io::Error::other("it is being written"));
        }
        self.size = size;
        self.sends_parts = file.is_part;
        let wanted = length.min(size.saturating_sub(from));
        let mut bytes = Vec::with_capacity(wanted as usize);
        let read = file.body.take(wanted).read_to_end(&mut bytes);
        if read.is_err() || (bytes.len() as u64) < wanted {
            return Err(self.failed(Problem::Unreachable));
        }
        let before = self
            .blocks
            .iter_mut()
            .find(|(start, block)| *start + block.len() as u64 == from);
        match before {
            Some((_, block)) => block.extend(bytes),
            None => self.blocks.push((from, bytes)),
        }
        Ok(())
    }

    fn failed(&mut self, problem: Problem) -> io::Error {
        self.problem = Some(problem);
        io::ErrorKind::ConnectionAborted.into()
    }

    /// Asks for what is at `self.at`, as much as fits between what is there
    /// already and what nobody wants.
    fn ask_here(&mut self) -> io::Result<()> {
        let at = self.at;
        let known = || {
            let blocks = self.blocks.iter();
            blocks
                .map(|(from, bytes)| *from..*from + bytes.len() as u64)
                .chain(self.unwanted.iter().cloned())
        };
        let before = known().map(|r| r.end).filter(|end| *end <= at).max();
        let after = known().map(|r| r.start).filter(|start| *start > at).min();
        let goes_on = self
            .blocks
            .iter()
            .find(|(from, bytes)| *from + bytes.len() as u64 == at);
        let piece = self.steps.piece;
        let piece = goes_on.map_or(piece, |(_, bytes)| {
            (2 * bytes.len() as u64).clamp(piece, self.steps.largest_piece)
        });
        let (mut from, mut to) = (at, at + piece);
        if self.size - at <= self.steps.tail {
            to = self.size;
            from = at.min(self.size.saturating_sub(self.steps.piece));
        }
        from = from.max(before.unwrap_or(0));
        to = to.min(after.unwrap_or(self.size)).min(self.size);
        self.ask(from, to - from)
    }
}

impl<F: Files> Read for Distant<'_, F> {
    fn read(&mut self, buf: &mut [u8]) -> io::Result<usize> {
        loop {
            let at = self.at;
            if buf.is_empty() || at >= self.size {
                return Ok(0);
            }
            let block = self
                .blocks
                .iter()
                .find_map(|(from, bytes)| {
                    bytes.get(usize::try_from(at.checked_sub(*from)?).ok()?..)
                })
                .filter(|rest| !rest.is_empty());
            let count = if let Some(rest) = block {
                let count = rest.len().min(buf.len());
                buf[..count].copy_from_slice(&rest[..count]);
                count
            } else if let Some(span) = self.unwanted.iter().find(|span| span.contains(&at)) {
                let left = usize::try_from(span.end.min(self.size) - at).unwrap_or(usize::MAX);
                let count = left.min(buf.len());
                buf[..count].fill(0);
                count
            } else {
                self.ask_here()?;
                continue;
            };
            self.at += count as u64;
            return Ok(count);
        }
    }
}

impl<F> Seek for Distant<'_, F> {
    fn seek(&mut self, to: SeekFrom) -> io::Result<u64> {
        let at = match to {
            SeekFrom::Start(at) => Some(at),
            SeekFrom::End(by) => self.size.checked_add_signed(by),
            SeekFrom::Current(by) => self.at.checked_add_signed(by),
        };
        self.at = at.ok_or(io::ErrorKind::InvalidInput)?;
        Ok(self.at)
    }
}

#[cfg(test)]
#[path = "tag_reader_test.rs"]
mod tests;
