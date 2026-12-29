//! How much music data to ask a server for, for `StreamQualityService`
//! (lib/core/services/): see `stream_quality`.
//!
//! Every rule that panics answers with what played before there were any: the
//! original, asked for once, nothing measured.

use flutter_rust_bridge::frb;

use crate::ffi::fail_safe;
use crate::stream_quality::{kbps_of, Planner, Quality, Report};

/// `StreamingQuality`, in the Dart enum's order.
pub enum StreamQualityChoice {
    Automatic,
    DataSaver,
    Standard,
    High,
    Original,
}

impl From<StreamQualityChoice> for Quality {
    fn from(choice: StreamQualityChoice) -> Self {
        match choice {
            StreamQualityChoice::Automatic => Quality::Automatic,
            StreamQualityChoice::DataSaver => Quality::DataSaver,
            StreamQualityChoice::Standard => Quality::Standard,
            StreamQualityChoice::High => Quality::High,
            StreamQualityChoice::Original => Quality::Original,
        }
    }
}

/// How much had come in, how long after it was asked for.
pub struct StreamProgress {
    pub at_ms: i64,
    pub bytes: i64,
}

/// What to ask for: at most `max_kbps`, or the original without one.
pub struct StreamPick {
    /// What the player's reports call it. 0 is no stream at all.
    pub stream: u32,
    pub max_kbps: Option<u32>,
}

/// See `stream_quality::Report`.
pub struct StreamReport {
    pub stream: u32,
    pub position_ms: i64,
    pub buffered_ms: i64,
    pub duration_ms: i64,
    pub playing: bool,
    pub waiting: bool,
}

/// See `stream_quality::Planner`, whose methods these are.
#[frb(opaque)]
pub struct StreamPlanner(Planner);

impl StreamPlanner {
    fn ask<T>(&mut self, rule: impl FnOnce(&mut Planner) -> T, safe: T) -> T {
        let planner = &mut self.0;
        fail_safe(|| rule(planner), || safe)
    }

    #[frb(sync)]
    pub fn new(quality: StreamQualityChoice) -> Self {
        StreamPlanner(Planner::new(quality.into()))
    }

    #[frb(sync)]
    pub fn set_quality(&mut self, quality: StreamQualityChoice) {
        self.ask(|p| p.set_quality(quality.into()), ())
    }

    #[frb(sync)]
    pub fn network_changed(&mut self) {
        self.ask(Planner::network_changed, ())
    }

    #[frb(sync)]
    pub fn server_changed(&mut self) {
        self.ask(Planner::server_changed, ())
    }

    #[frb(sync)]
    pub fn round(&mut self) -> u32 {
        self.ask(|p| p.round(), 0)
    }

    #[frb(sync)]
    pub fn slow_link(&mut self) -> bool {
        self.ask(|p| p.slow_link(), false)
    }

    #[frb(sync)]
    pub fn weighs_original(&mut self) -> bool {
        self.ask(|p| p.weighs_original(), false)
    }

    #[frb(sync)]
    pub fn wants_measure(&mut self) -> bool {
        self.ask(|p| p.wants_measure(), false)
    }

    #[frb(sync)]
    pub fn measured(&mut self, progress: Vec<StreamProgress>) {
        self.ask(
            |p| {
                let points: Vec<(i64, u64)> = progress
                    .iter()
                    .map(|point| (point.at_ms, u64::try_from(point.bytes).unwrap_or(0)))
                    .collect();
                p.measured(&points)
            },
            (),
        )
    }

    /// `original_bytes` is the original's size, when known.
    #[frb(sync)]
    pub fn pick(
        &mut self,
        original_bytes: Option<i64>,
        duration_ms: i64,
        now_ms: i64,
    ) -> StreamPick {
        self.ask(
            |p| {
                let pick = p.pick(original_kbps(original_bytes, duration_ms), now_ms);
                StreamPick {
                    stream: pick.stream,
                    max_kbps: pick.max_kbps,
                }
            },
            StreamPick {
                stream: 0,
                max_kbps: None,
            },
        )
    }

    #[frb(sync)]
    pub fn sized(&mut self, stream: u32, bytes: i64, duration_ms: i64) {
        self.ask(
            |p| p.sized(stream, u64::try_from(bytes).unwrap_or(0), duration_ms),
            (),
        )
    }

    #[frb(sync)]
    pub fn fell_back(&mut self, stream: u32, original_bytes: Option<i64>, duration_ms: i64) {
        self.ask(
            |p| p.fell_back(stream, original_kbps(original_bytes, duration_ms)),
            (),
        )
    }

    #[frb(sync)]
    pub fn settle_wait(&mut self, waited_ms: i64) -> Option<i64> {
        self.ask(|p| p.settle_wait(waited_ms), None)
    }

    #[frb(sync)]
    pub fn settled(&mut self, done: bool) {
        self.ask(|p| p.settled(done), ())
    }

    #[frb(sync)]
    pub fn opened_ahead(&mut self, stream: u32) {
        self.ask(|p| p.opened_ahead(stream), ())
    }

    /// Whether it is time to get the next song ready.
    #[frb(sync)]
    pub fn engine(&mut self, report: StreamReport, now_ms: i64) -> bool {
        self.ask(
            |p| {
                p.engine(
                    Report {
                        stream: report.stream,
                        position_ms: report.position_ms,
                        buffered_ms: report.buffered_ms,
                        duration_ms: report.duration_ms,
                        playing: report.playing,
                        waiting: report.waiting,
                    },
                    now_ms,
                )
            },
            false,
        )
    }
}

fn original_kbps(bytes: Option<i64>, duration_ms: i64) -> Option<f64> {
    kbps_of(u64::try_from(bytes?).ok()?, duration_ms)
}
