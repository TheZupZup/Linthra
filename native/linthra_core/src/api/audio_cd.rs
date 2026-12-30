//! Audio CDs for Dart (`optical::drive`, `optical::playback`): what is on the
//! disc in a drive, and an address to play a track of it from.

use std::panic::{catch_unwind, AssertUnwindSafe};
use std::sync::{Arc, Mutex};

use flutter_rust_bridge::frb;

use crate::frb_generated::StreamSink;
use crate::local_server::lock;
use crate::optical::drive::{self, Claim, Problem};
use crate::optical::playback::{NoTrack, Player};

/// Why a drive gave nothing (see `optical::drive::Problem`).
pub enum AudioCdProblem {
    NoDisc,
    DiscChanged,
    Unreadable,
    DriveUnavailable,
    PermissionDenied,
    Unsupported,
    /// The disc in the drive isn't the one the track is on, or has no such
    /// track.
    OtherDisc,
    /// The Rust core broke on this question, not the drive.
    Internal,
}

pub struct AudioCdEntry {
    pub number: i32,
    pub start_lba: i32,
    pub control: i32,
}

/// The table of contents as the drive gave it, or why it didn't: `problem`.
pub struct AudioCdContents {
    pub problem: Option<AudioCdProblem>,
    pub first_track: i32,
    pub last_track: i32,
    pub lead_out_lba: i32,
    pub tracks: Vec<AudioCdEntry>,
    /// Undecoded.
    pub cd_text: Option<Vec<u8>>,
}

/// Sends what is on the disc in `device` into `sink`, then closes it.
///
/// On a thread of its own: a drive that spins up, or fights a bad disc, holds
/// that thread and none the bridge's other calls need. While it does, the
/// same drive is not asked again.
pub fn read_audio_cd(device: String, sink: StreamSink<AudioCdContents>) {
    let run = move || {
        let read = || {
            let _claim = Claim::on(&device).ok_or(Problem::Unreadable)?;
            drive::describe(&*drive::open(&device)?)
        };
        let _ = sink.add(match catch_unwind(AssertUnwindSafe(read)) {
            Ok(Ok((toc, cd_text))) => AudioCdContents {
                problem: None,
                first_track: toc.first_track.into(),
                last_track: toc.last_track.into(),
                lead_out_lba: toc.lead_out_lba,
                tracks: toc
                    .tracks
                    .iter()
                    .map(|track| AudioCdEntry {
                        number: track.number.into(),
                        start_lba: track.start_lba,
                        control: track.control.into(),
                    })
                    .collect(),
                cd_text,
            },
            Ok(Err(problem)) => AudioCdContents::nothing(problem.into()),
            Err(_) => AudioCdContents::nothing(AudioCdProblem::Internal),
        });
    };
    let _ = std::thread::Builder::new()
        .name("linthra-cd-contents".to_owned())
        .spawn(run);
}

impl AudioCdContents {
    fn nothing(problem: AudioCdProblem) -> Self {
        AudioCdContents {
            problem: Some(problem),
            first_track: 0,
            last_track: 0,
            lead_out_lba: 0,
            tracks: Vec::new(),
            cd_text: None,
        }
    }
}

impl From<Problem> for AudioCdProblem {
    fn from(problem: Problem) -> Self {
        match problem {
            Problem::NoDisc => AudioCdProblem::NoDisc,
            Problem::DiscChanged => AudioCdProblem::DiscChanged,
            Problem::Unreadable => AudioCdProblem::Unreadable,
            Problem::DriveUnavailable => AudioCdProblem::DriveUnavailable,
            Problem::PermissionDenied => AudioCdProblem::PermissionDenied,
            Problem::Unsupported => AudioCdProblem::Unsupported,
        }
    }
}

/// Where a track plays from, or why it doesn't: `problem`.
pub struct AudioCdStream {
    pub problem: Option<AudioCdProblem>,
    pub url: Option<String>,
}

/// Plays the tracks of audio CDs. The addresses it gives work as long as it
/// lives.
#[frb(opaque)]
pub struct AudioCdPlayer(Arc<Mutex<Option<Player>>>);

impl AudioCdPlayer {
    #[frb(sync)]
    #[allow(clippy::new_without_default)]
    pub fn new() -> Self {
        AudioCdPlayer(Arc::default())
    }

    /// Checks that the disc called `disc_id` is in `device`, and sends the
    /// address of its track `number` into `sink`, then closes it. On a thread
    /// of its own, as `read_audio_cd` is.
    pub fn open(
        &self,
        device: String,
        disc_id: String,
        number: i32,
        sink: StreamSink<AudioCdStream>,
    ) {
        let player = Arc::clone(&self.0);
        let run = move || {
            let _ = sink.add(stream(|| open(&player, &device, &disc_id, number)));
        };
        let _ = std::thread::Builder::new()
            .name("linthra-cd-track".to_owned())
            .spawn(run);
    }
}

fn open(
    player: &Mutex<Option<Player>>,
    device: &str,
    disc_id: &str,
    number: i32,
) -> Result<String, NoTrack> {
    let number = u8::try_from(number).map_err(|_| NoTrack::Missing)?;
    let mut player = lock(player);
    let player = match &mut *player {
        Some(player) => player,
        none => none.insert(Player::start(Arc::new(drive::open)).map_err(|_| NoTrack::NoServer)?),
    };
    player.open(device, disc_id, number)
}

fn stream(open: impl FnOnce() -> Result<String, NoTrack>) -> AudioCdStream {
    let problem = match catch_unwind(AssertUnwindSafe(open)) {
        Ok(Ok(url)) => {
            return AudioCdStream {
                problem: None,
                url: Some(url),
            }
        }
        Ok(Err(NoTrack::Drive(problem))) => problem.into(),
        Ok(Err(NoTrack::OtherDisc | NoTrack::Missing)) => AudioCdProblem::OtherDisc,
        Ok(Err(NoTrack::NoServer)) | Err(_) => AudioCdProblem::Internal,
    };
    AudioCdStream {
        problem: Some(problem),
        url: None,
    }
}
