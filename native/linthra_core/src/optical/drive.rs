//! A CD drive: what is read off the disc in it, and what a read that failed
//! means. `linux.rs` is the drive itself, the tests bring their own.
//!
//! Only reads are ever asked for. Nothing ejects, locks or writes.

use std::collections::BTreeSet;
use std::io;
use std::sync::Mutex;

use super::{music_brainz_disc_id, normalized_entries, playable_tracks, AudioTrack};
use super::{Toc, TocEntry};
use crate::local_server::lock;

/// The bytes of one frame, 1/75 of a second of 16-bit stereo at 44.1 kHz.
pub const FRAME_BYTES: usize = 2352;

/// The Q sub-channel bit that marks a data track.
const DATA_TRACK: u8 = 0x04;

const CD_TEXT_HEADER: usize = 4;
const CD_TEXT_PACK: usize = 18;
/// 8 blocks of 256 packs. A drive that announces more isn't describing
/// CD-Text.
const CD_TEXT_MOST: usize = CD_TEXT_HEADER + 2048 * CD_TEXT_PACK;

/// Why a drive gave nothing. No errno and no device name: these end up on
/// screen and in bug reports.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Problem {
    /// The drive is empty or its tray is open.
    NoDisc,
    /// The disc left, or another took its place.
    DiscChanged,
    Unreadable,
    /// It is gone, or it isn't a CD drive.
    DriveUnavailable,
    PermissionDenied,
    /// There are no drives to read on this platform.
    Unsupported,
}

/// What the drive says about having a disc.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Tray {
    Disc,
    Empty,
    /// It can't tell, or is still spinning up, or fights a damaged disc.
    /// Reading is the way to find out.
    Unsure,
}

pub trait Drive {
    fn tray(&self) -> io::Result<Tray>;
    /// The first and last track numbers.
    fn track_range(&self) -> io::Result<(u8, u8)>;
    /// Where `track` starts, and its control field.
    fn track_start(&self, track: u8) -> io::Result<(i32, u8)>;
    fn lead_out(&self) -> io::Result<i32>;
    /// Asks for `length` bytes of the disc's CD-Text, and gives those that
    /// came. None when it has none, or the drive doesn't know the question.
    fn cd_text(&self, length: usize) -> Option<Vec<u8>>;
    /// Fills `out`, a whole number of frames, with the sound from `lba` on.
    fn read_audio(&self, lba: i32, out: &mut [u8]) -> io::Result<()>;
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct RawTrack {
    pub number: u8,
    pub start_lba: i32,
    pub control: u8,
}

/// The table of contents as the drive gave it.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct RawToc {
    pub first_track: u8,
    pub last_track: u8,
    pub lead_out_lba: i32,
    pub tracks: Vec<RawTrack>,
}

impl RawToc {
    /// The disc's identity, or None for one whose contents contradict
    /// themselves.
    pub fn disc_id(&self) -> Option<String> {
        self.with(music_brainz_disc_id)
    }

    /// The playable track `number`.
    pub fn audio_track(&self, number: u8) -> Option<AudioTrack> {
        self.with(|toc| {
            let ordered: Vec<TocEntry> = normalized_entries(toc)?
                .into_iter()
                .map(|at| toc.entries[at])
                .collect();
            playable_tracks(&ordered, toc.lead_out_lba)
                .into_iter()
                .find(|track| track.number == i64::from(number))
        })
    }

    fn with<T>(&self, read: impl FnOnce(&Toc) -> T) -> T {
        let entries: Vec<TocEntry> = self
            .tracks
            .iter()
            .map(|track| TocEntry {
                number: track.number.into(),
                start_lba: track.start_lba.into(),
                is_data: track.control & DATA_TRACK != 0,
            })
            .collect();
        read(&Toc {
            first_track: self.first_track.into(),
            last_track: self.last_track.into(),
            lead_out_lba: self.lead_out_lba.into(),
            entries: &entries,
        })
    }
}

/// What failed, from the system's error.
pub fn problem_of(error: &io::Error) -> Problem {
    #[cfg(unix)]
    match error.raw_os_error() {
        Some(libc::EACCES | libc::EPERM) => return Problem::PermissionDenied,
        Some(libc::ENOENT | libc::ENODEV | libc::ENXIO) => return Problem::DriveUnavailable,
        #[cfg(any(target_os = "linux", target_os = "android"))]
        Some(libc::ENOMEDIUM) => return Problem::NoDisc,
        _ => {}
    }
    let _ = error;
    Problem::Unreadable
}

/// Reads the table of contents. `saw_disc` is set once anything proves that
/// there is a disc.
fn read_contents(drive: &dyn Drive, saw_disc: &mut bool) -> Result<RawToc, Problem> {
    let failed = |error: io::Error| problem_of(&error);
    match drive.tray().map_err(failed)? {
        Tray::Empty => return Err(Problem::NoDisc),
        Tray::Disc => *saw_disc = true,
        Tray::Unsure => {}
    }
    let (first, last) = drive.track_range().map_err(failed)?;
    *saw_disc = true;
    if first < 1 || last < first || last > 99 {
        return Err(Problem::Unreadable);
    }
    let mut tracks = Vec::new();
    for number in first..=last {
        let (start_lba, control) = drive.track_start(number).map_err(failed)?;
        tracks.push(RawTrack {
            number,
            start_lba,
            control,
        });
    }
    Ok(RawToc {
        first_track: first,
        last_track: last,
        lead_out_lba: drive.lead_out().map_err(failed)?,
        tracks,
    })
}

/// The table of contents of the disc in `drive`.
pub fn contents(drive: &dyn Drive) -> Result<RawToc, Problem> {
    let mut saw_disc = false;
    read_contents(drive, &mut saw_disc).map_err(|problem| match problem {
        // "No disc" after there was one means it left while this read it. A
        // drive that never vouched for one is just empty.
        Problem::NoDisc if saw_disc => Problem::DiscChanged,
        problem => problem,
    })
}

/// Whether the disc in `drive` is still the one `toc` came from. The whole
/// table is compared: two discs can share a track count and a length.
pub fn check_same(drive: &dyn Drive, toc: &RawToc) -> Result<(), Problem> {
    match contents(drive) {
        Ok(now) if now == *toc => Ok(()),
        Ok(_) | Err(Problem::NoDisc) => Err(Problem::DiscChanged),
        // A drive unplugged meanwhile, or a disc it fails on the second
        // time, is not another disc.
        Err(problem) => Err(problem),
    }
}

/// The table of contents and the CD-Text, if there is any.
pub fn describe(drive: &dyn Drive) -> Result<(RawToc, Option<Vec<u8>>), Problem> {
    let toc = contents(drive)?;
    let text = cd_text(drive);
    // The disc can be swapped at any point above, and CD-Text takes longest.
    check_same(drive, &toc)?;
    Ok((toc, text))
}

/// The header first, for how much there is: some drives refuse a question for
/// far more than they hold.
fn cd_text(drive: &dyn Drive) -> Option<Vec<u8>> {
    let header = whole_packs(drive.cd_text(CD_TEXT_HEADER)?)?;
    // The length counts all that comes after itself.
    let total = usize::from(u16::from_be_bytes([header[0], header[1]])) + 2;
    if total <= CD_TEXT_HEADER || total > CD_TEXT_MOST {
        return None;
    }
    whole_packs(drive.cd_text(total)?).filter(|text| text.len() > CD_TEXT_HEADER)
}

/// Cuts a short answer back to the packs that came whole.
fn whole_packs(mut answer: Vec<u8>) -> Option<Vec<u8>> {
    let packs = answer.len().checked_sub(CD_TEXT_HEADER)? / CD_TEXT_PACK;
    answer.truncate(CD_TEXT_HEADER + packs * CD_TEXT_PACK);
    Some(answer)
}

/// The drives something reads the contents of.
///
/// Whoever waits can give up, but not the read: a drive that fights a bad
/// disc keeps its thread until it is done. So there is one at a time for each,
/// however often it is asked.
static BUSY: Mutex<BTreeSet<String>> = Mutex::new(BTreeSet::new());

/// Holds a drive while it lives.
pub struct Claim(String);

impl Claim {
    pub fn on(device: &str) -> Option<Self> {
        lock(&BUSY)
            .insert(device.to_owned())
            .then(|| Claim(device.to_owned()))
    }
}

impl Drop for Claim {
    fn drop(&mut self) {
        lock(&BUSY).remove(&self.0);
    }
}

/// Whether `device` is named like a CD drive. What it opens is checked again:
/// a name is only a name.
pub fn is_drive_name(device: &str) -> bool {
    ["/dev/sr", "/dev/scd"]
        .iter()
        .find_map(|start| device.strip_prefix(start))
        .is_some_and(|number| {
            (1..=3).contains(&number.len()) && number.bytes().all(|b| b.is_ascii_digit())
        })
}

/// Opens the drive called `device`.
#[cfg(target_os = "linux")]
pub fn open(device: &str) -> Result<Box<dyn Drive>, Problem> {
    if !is_drive_name(device) {
        return Err(Problem::DriveUnavailable);
    }
    Ok(Box::new(super::linux::LinuxDrive::open(device)?))
}

#[cfg(not(target_os = "linux"))]
pub fn open(_: &str) -> Result<Box<dyn Drive>, Problem> {
    Err(Problem::Unsupported)
}

#[cfg(test)]
#[path = "drive_test.rs"]
mod tests;
