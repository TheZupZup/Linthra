//! Small playback rules for Dart: the volume a track's ReplayGain asks for
//! (`replay_gain`) and what the recently-played list keeps (`recent_history`).

use flutter_rust_bridge::frb;

use crate::replay_gain::Gain;
use crate::{recent_history, replay_gain};

/// The ReplayGain a track carries; each number absent when untagged.
pub struct ReplayGainValues {
    pub track_gain_db: Option<f64>,
    pub track_peak: Option<f64>,
    pub album_gain_db: Option<f64>,
    pub album_peak: Option<f64>,
}

impl From<Gain> for ReplayGainValues {
    fn from(gain: Gain) -> Self {
        ReplayGainValues {
            track_gain_db: gain.track_gain_db,
            track_peak: gain.track_peak,
            album_gain_db: gain.album_gain_db,
            album_peak: gain.album_peak,
        }
    }
}

impl From<&ReplayGainValues> for Gain {
    fn from(gain: &ReplayGainValues) -> Self {
        Gain {
            track_gain_db: gain.track_gain_db,
            track_peak: gain.track_peak,
            album_gain_db: gain.album_gain_db,
            album_peak: gain.album_peak,
        }
    }
}

/// The volume to play a track at (`0.0..=max_volume`). A panic plays the
/// track untouched, at `max_volume` held to `0.0..=1.0`.
#[frb(sync)]
pub fn replay_gain_volume(gain: ReplayGainValues, album_mode: bool, max_volume: f64) -> f64 {
    crate::ffi::fail_safe(
        || replay_gain::linear_volume(Gain::from(&gain), album_mode, max_volume),
        || max_volume.clamp(0.0, 1.0),
    )
}

/// What recording a uri keeps of the entries already there.
pub struct HistoryKeeps {
    /// Whether the uri is recorded at all (it has a logical identity).
    pub recorded: bool,
    /// The positions of the old entries that stay after the new one.
    pub keep: Vec<i32>,
}

/// What recording `uri` keeps of `existing`. A panic records nothing.
#[frb(sync)]
pub fn history_record_keeps(existing: Vec<String>, uri: String, limit: i64) -> HistoryKeeps {
    crate::ffi::fail_safe(
        || match recent_history::record(&existing, &uri, limit.max(1) as usize) {
            Some(keep) => HistoryKeeps {
                recorded: true,
                keep: keep.into_iter().map(|i| i as i32).collect(),
            },
            None => HistoryKeeps {
                recorded: false,
                keep: Vec::new(),
            },
        },
        || HistoryKeeps {
            recorded: false,
            keep: Vec::new(),
        },
    )
}
