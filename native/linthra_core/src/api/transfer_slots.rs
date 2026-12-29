//! The background transfers' turns for `DownloadScheduler`
//! (lib/core/services/): see `transfer_slots`.
//!
//! A rule that panics lets every transfer go on: they then compete with
//! playback, but none is left waiting for good.

use flutter_rust_bridge::frb;

use crate::ffi::fail_safe;
use crate::transfer_slots::{self as core, Answer, Covers, Playback, Purpose};

/// Whether transfer `id` may go on, and the others that may go on now.
pub struct TransferTurn {
    pub id: u32,
    pub go: bool,
    pub wake: Vec<u32>,
}

/// See `transfer_slots::Covers`.
pub enum CoverPace {
    Together,
    Alone,
    None,
}

/// See `transfer_slots::TransferSlots`, whose methods these are.
#[frb(opaque)]
pub struct TransferSlots(core::TransferSlots);

impl TransferSlots {
    fn turn(
        &mut self,
        id: u32,
        rule: impl FnOnce(&mut core::TransferSlots) -> (u32, Answer),
    ) -> TransferTurn {
        let slots = &mut self.0;
        let answer = fail_safe(|| Some(rule(slots)), || None);
        let (id, Answer { go, wake }) = answer.unwrap_or_else(|| {
            let wake = self.0.stopped();
            (id, Answer { go: true, wake })
        });
        TransferTurn { id, go, wake }
    }

    fn wake(&mut self, rule: impl FnOnce(&mut core::TransferSlots) -> Vec<u32>) -> Vec<u32> {
        let slots = &mut self.0;
        fail_safe(|| Some(rule(slots)), || None).unwrap_or_else(|| self.0.stopped())
    }

    #[frb(sync)]
    pub fn new(most: u32) -> Self {
        TransferSlots(core::TransferSlots::new(most))
    }

    #[frb(sync)]
    pub fn enter(&mut self, pre_cache: bool, now_ms: u64) -> TransferTurn {
        let purpose = if pre_cache {
            Purpose::PreCache
        } else {
            Purpose::Download
        };
        self.turn(0, |slots| slots.enter(purpose, now_ms))
    }

    #[frb(sync)]
    pub fn go_on(&mut self, id: u32, now_ms: u64) -> TransferTurn {
        self.turn(id, |slots| (id, slots.go_on(id, now_ms)))
    }

    #[frb(sync)]
    pub fn leave(&mut self, id: u32, now_ms: u64) -> Vec<u32> {
        self.wake(|slots| slots.leave(id, now_ms))
    }

    #[frb(sync)]
    pub fn playback(
        &mut self,
        busy: bool,
        wanted: bool,
        streams: bool,
        same_track: bool,
        now_ms: u64,
    ) -> Vec<u32> {
        let playback = Playback {
            busy,
            wanted,
            streams,
            same_track,
        };
        self.wake(|slots| slots.playback(playback, now_ms))
    }

    #[frb(sync)]
    pub fn sync_alone(&self) -> bool {
        self.0.sync_alone()
    }

    /// Milliseconds, or none while playback waits for sound.
    #[frb(sync)]
    pub fn sync_rest(&self, took_ms: u64, now_ms: u64) -> Option<u32> {
        let slots = &self.0;
        fail_safe(|| slots.sync_rest(took_ms, now_ms), || Some(0))
            .map(|ms| u32::try_from(ms).unwrap_or(u32::MAX))
    }

    #[frb(sync)]
    pub fn covers(&self, slow_link: bool, now_ms: u64) -> CoverPace {
        let slots = &self.0;
        match fail_safe(|| slots.covers(slow_link, now_ms), || Covers::Together) {
            Covers::Together => CoverPace::Together,
            Covers::Alone => CoverPace::Alone,
            Covers::None => CoverPace::None,
        }
    }

    #[frb(sync)]
    pub fn cover_ended(&mut self, came: bool, now_ms: u64) {
        let slots = &mut self.0;
        fail_safe(|| slots.cover_ended(came, now_ms), || ())
    }

    #[frb(sync)]
    pub fn going(&self) -> u32 {
        self.0.going() as u32
    }

    #[frb(sync)]
    pub fn waiting(&self) -> u32 {
        self.0.waiting() as u32
    }
}
