//! The tracks of an audio CD for the player, from an address on this device.
//!
//! libmpv opens a CD by itself only when it was built to, and then with a
//! library of its own. So it gets `http://127.0.0.1:<port>/<random
//! token>/track.wav` instead, and this reads the disc. The sound goes out
//! exactly as it is on the disc, and nothing of it is kept.
//!
//! The drive is open only while it is read: one that is held can't be
//! ejected from the desktop, and the player leaves a transfer alone for as
//! long as its buffer is full or the music is paused.

use std::collections::VecDeque;
use std::io::{self, Write};
use std::net::{Ipv4Addr, TcpStream};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

use super::drive::{check_same, contents, problem_of, Drive, Problem, RawToc, FRAME_BYTES};
use super::LEAD_IN_FRAMES;
use crate::local_server::{
    has_gone, lock, part_of, past_the_end, read_request, refuse, token, LocalServer, Open,
    PLAYER_CONNECTIONS,
};

/// How many tracks have an address at a time.
const MAX_TRACKS: usize = 64;

/// How long the player may take to send its request.
const REQUEST_TIMEOUT: Duration = Duration::from_secs(10);

/// How long the player may leave a transfer alone. One that is paused longer
/// asks again for what it misses.
const SEND_TIMEOUT: Duration = Duration::from_secs(10 * 60);

/// What is read at once: little at first, for the music to start, then four
/// seconds, for the drive to get up to speed.
const FIRST_READ: usize = 25;
const MOST_READ: usize = 300;

/// What is asked of the drive in one go.
const BATCH: usize = 25;

/// A disc can't be swapped within this time, so one read again sooner is
/// still the same.
const SAME_FOR: Duration = Duration::from_secs(1);

/// How long the frames of a damaged spot are tried one by one. The player
/// gives up on a transfer that is silent for ten seconds.
const PATIENCE: Duration = Duration::from_secs(5);

/// How much in a row may be missing, two seconds. A scratch is a gap in the
/// song, a disc that can't be read any more is not.
const MOST_MISSING: usize = 150;

const WAV_HEADER: usize = 44;

/// Opens a drive by its name.
pub type OpenDrive = dyn Fn(&str) -> Result<Box<dyn Drive>, Problem> + Send + Sync;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum NoTrack {
    Drive(Problem),
    /// The disc in the drive is another one.
    OtherDisc,
    /// The disc has no such track to play.
    Missing,
    /// This device gave no address to play it from.
    NoServer,
}

struct Track {
    device: String,
    toc: RawToc,
    number: u8,
    start_lba: i32,
    frames: usize,
    token: String,
}

impl Track {
    /// All of the WAV file, as a size.
    fn bytes(&self) -> u64 {
        (WAV_HEADER + self.frames * FRAME_BYTES) as u64
    }
}

type Tracks = Arc<Mutex<VecDeque<Arc<Track>>>>;

/// The tracks that have an address, and what answers there.
pub struct Player {
    drives: Arc<OpenDrive>,
    tracks: Tracks,
    server: LocalServer,
}

impl Player {
    pub fn start(drives: Arc<OpenDrive>) -> io::Result<Self> {
        let tracks = Tracks::default();
        let (known, serving) = (Arc::clone(&tracks), Arc::clone(&drives));
        let here = Ipv4Addr::LOCALHOST;
        let server = LocalServer::start(here, here, PLAYER_CONNECTIONS, move |to, open| {
            serve(to, open, &known, &*serving)
        })?;
        Ok(Player {
            drives,
            tracks,
            server,
        })
    }

    /// Checks that the disc called `disc_id` is in `device`, and gives the
    /// address the player finds its track `number` at.
    pub fn open(&self, device: &str, disc_id: &str, number: u8) -> Result<String, NoTrack> {
        let drive = (self.drives)(device).map_err(NoTrack::Drive)?;
        let toc = contents(&*drive).map_err(NoTrack::Drive)?;
        drop(drive);
        if toc.disc_id().as_deref() != Some(disc_id) {
            return Err(NoTrack::OtherDisc);
        }
        let found = toc.audio_track(number).ok_or(NoTrack::Missing)?;
        let start = i32::try_from(found.start_frame - LEAD_IN_FRAMES);
        let (Ok(start_lba), Ok(frames)) = (start, usize::try_from(found.frame_count)) else {
            return Err(NoTrack::Missing);
        };

        let mut tracks = lock(&self.tracks);
        let known = tracks
            .iter()
            .position(|track| track.device == device && track.number == number && track.toc == toc);
        let track = match known.and_then(|at| tracks.remove(at)) {
            Some(track) => track,
            None => Arc::new(Track {
                device: device.to_owned(),
                toc,
                number,
                start_lba,
                frames,
                token: token().ok_or(NoTrack::NoServer)?,
            }),
        };
        let url = format!("http://{}/{}/track.wav", self.server.address(), track.token);
        tracks.push_back(track);
        if tracks.len() > MAX_TRACKS {
            tracks.pop_front();
        }
        Ok(url)
    }
}

fn serve(mut to: &TcpStream, open: &Open, tracks: &Tracks, drives: &OpenDrive) -> io::Result<()> {
    to.set_write_timeout(Some(SEND_TIMEOUT))?;
    let request = match read_request(to, REQUEST_TIMEOUT)? {
        Ok(request) => request,
        Err(status) => return refuse(to, status),
    };
    let asked = request.target.trim_start_matches('/').split('/').next();
    let track = lock(tracks)
        .iter()
        .find(|track| asked == Some(track.token.as_str()))
        .cloned();
    let Some(track) = track else {
        return refuse(to, "404 Not Found");
    };
    let size = track.bytes();
    let Some((from, end)) = part_of(request.range.as_deref(), size) else {
        return past_the_end(to, Some(size));
    };
    let (from, end) = (from as usize, end as usize);

    // The first sound before the answer: a disc that is gone is told as that,
    // not as a song that broke off and may go on if it is asked for again.
    let mut reading = Reading::of(&track, drives);
    let mut at = from.max(WAV_HEADER) - WAV_HEADER;
    let sound_end = end.max(WAV_HEADER) - WAV_HEADER;
    let mut frames = FIRST_READ;
    let mut sound = Vec::new();
    let mut read_on = |at: usize, sound: &mut Vec<u8>| -> io::Result<usize> {
        let first = at / FRAME_BYTES;
        let count = (sound_end.div_ceil(FRAME_BYTES) - first).min(frames);
        sound.resize(count * FRAME_BYTES, 0);
        reading.read(first, sound, &|| open.is_closed() || has_gone(to))?;
        frames = (frames * 2).min(MOST_READ);
        sound.truncate(sound_end - first * FRAME_BYTES);
        sound.drain(..at - first * FRAME_BYTES);
        Ok(at + sound.len())
    };
    let has_sound = !request.head_only && at < sound_end;
    if has_sound {
        match read_on(at, &mut sound) {
            Ok(read_to) => at = read_to,
            Err(_) => return refuse(to, "410 Gone"),
        }
    }

    let (status, part) = match request.range {
        Some(_) => (
            "206 Partial Content",
            format!("Content-Range: bytes {from}-{}/{size}\r\n", end - 1),
        ),
        None => ("200 OK", String::new()),
    };
    write!(
        to,
        "HTTP/1.1 {status}\r\nContent-Type: audio/wav\r\nAccept-Ranges: bytes\r\n\
         Content-Length: {}\r\n{part}Cache-Control: no-store\r\nConnection: close\r\n\r\n",
        end - from
    )?;
    if request.head_only {
        return Ok(());
    }
    if from < WAV_HEADER {
        let header = wav_header(track.frames * FRAME_BYTES);
        to.write_all(&header[from..end.min(WAV_HEADER)])?;
    }
    // An error from here on leaves the song short of the length it was
    // announced with, so the player can tell that it isn't the end.
    if has_sound {
        to.write_all(&sound)?;
        while at < sound_end {
            at = read_on(at, &mut sound)?;
            to.write_all(&sound)?;
        }
    }
    Ok(())
}

/// The reads of one transfer.
struct Reading<'a> {
    track: &'a Track,
    drives: &'a OpenDrive,
    /// When the disc was last known to be the right one.
    checked: Option<Instant>,
    /// The frames in a row that couldn't be read, up to here.
    missing: usize,
}

impl<'a> Reading<'a> {
    fn of(track: &'a Track, drives: &'a OpenDrive) -> Self {
        Reading {
            track,
            drives,
            checked: None,
            missing: 0,
        }
    }

    /// Fills `out` with the track's sound from its frame `first` on. What is
    /// scratched is silent.
    fn read(&mut self, first: usize, out: &mut [u8], is_over: &dyn Fn() -> bool) -> io::Result<()> {
        let drive = (self.drives)(&self.track.device).map_err(gone)?;
        if self.checked.is_none_or(|then| then.elapsed() >= SAME_FOR) {
            check_same(&*drive, &self.track.toc).map_err(gone)?;
        }
        let mut lba = self.track.start_lba + first as i32;
        for batch in out.chunks_mut(BATCH * FRAME_BYTES) {
            if is_over() {
                return Err(io::ErrorKind::ConnectionAborted.into());
            }
            match drive.read_audio(lba, batch) {
                Ok(()) => self.missing = 0,
                Err(error) => {
                    // A read that failed may well be the disc on its way out.
                    if problem_of(&error) != Problem::Unreadable {
                        return Err(error);
                    }
                    check_same(&*drive, &self.track.toc).map_err(gone)?;
                    self.read_around(&*drive, lba, batch, is_over)?;
                }
            }
            lba += (batch.len() / FRAME_BYTES) as i32;
        }
        self.checked = Some(Instant::now());
        Ok(())
    }

    /// Reads what can be read of `batch`, frame by frame.
    fn read_around(
        &mut self,
        drive: &dyn Drive,
        lba: i32,
        batch: &mut [u8],
        is_over: &dyn Fn() -> bool,
    ) -> io::Result<()> {
        let since = Instant::now();
        for (at, frame) in batch.chunks_mut(FRAME_BYTES).enumerate() {
            if is_over() {
                return Err(io::ErrorKind::ConnectionAborted.into());
            }
            let is_read =
                since.elapsed() < PATIENCE && drive.read_audio(lba + at as i32, frame).is_ok();
            if is_read {
                self.missing = 0;
                continue;
            }
            frame.fill(0);
            self.missing += 1;
            if self.missing > MOST_MISSING {
                return Err(io::ErrorKind::InvalidData.into());
            }
        }
        Ok(())
    }
}

fn gone(_: Problem) -> io::Error {
    io::ErrorKind::NotFound.into()
}

/// The head of a WAV file with `bytes` of a CD's sound in it.
fn wav_header(bytes: usize) -> [u8; WAV_HEADER] {
    const RATE: u32 = 44_100;
    const BLOCK: u16 = 4;
    let bytes = bytes as u32;
    let mut header = [0; WAV_HEADER];
    let parts: [&[u8]; 13] = [
        b"RIFF",
        &(bytes + 36).to_le_bytes(),
        b"WAVE",
        b"fmt ",
        &16u32.to_le_bytes(),
        &1u16.to_le_bytes(), // PCM
        &2u16.to_le_bytes(),
        &RATE.to_le_bytes(),
        &(RATE * u32::from(BLOCK)).to_le_bytes(),
        &BLOCK.to_le_bytes(),
        &16u16.to_le_bytes(),
        b"data",
        &bytes.to_le_bytes(),
    ];
    header.copy_from_slice(&parts.concat());
    header
}

#[cfg(test)]
#[path = "playback_test.rs"]
mod tests;
