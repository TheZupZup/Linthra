//! Which background transfers may use the network, for `DownloadScheduler`
//! (lib/core/services/download_scheduler.dart): the downloads the listener
//! asked for and the songs warmed ahead of play.
//!
//! - A few run at once, downloads before pre-caches. A pre-cache under way
//!   gives its place to a download that waits for one.
//! - While a stream the listener wants to hear waits for sound, none does:
//!   those under way are parked until it plays.
//! - A stream that waited for long, or twice in a row, shows a connection too
//!   slow for all of them: one runs then, and one more after each minute of
//!   playback without another wait.
//!
//! A library sync takes none of the places, so a long queue of downloads
//! can't keep it from running. It only gives way to playback: its requests
//! stop while a stream waits for sound, go out one at a time while a song
//! streams, and leave the connection alone in between when it is slow. Covers
//! do the same, but only where the connection is slow.
//!
//! Nothing here runs on a timer. The limit is worked out when a transfer
//! starts, ends or asks to go on, or when playback changes, and each answer
//! says who may go on now. Dart holds the waits and the sockets. Times are
//! milliseconds on a clock that never goes back.

/// A wait for sound at least this long means the connection is too slow for
/// everything going on. A seek or a new song on a good one is shorter.
const LONG_HOLD_MS: u64 = 2_000;

/// A stream that runs dry again this soon isn't keeping up either: its waits
/// can be short only because the transfers stop for each of them.
const HOLD_AGAIN_MS: u64 = 30_000;

/// How long playback goes well before one more transfer may run.
const EASE_MS: u64 = 60_000;

/// A sync's request that takes this long beside a stream takes a share of the
/// connection the stream may miss.
const SLOW_REQUEST_MS: u64 = 1_000;

/// The longest a sync leaves the connection to a stream between two requests.
const LONGEST_REST_MS: u64 = 10_000;

/// How long a sync leaves the connection to a song that streams after a
/// request that took `took_ms`: as long again, when that was long enough to
/// matter.
pub fn rest_beside_a_song(took_ms: u64) -> u64 {
    if took_ms < SLOW_REQUEST_MS {
        0
    } else {
        took_ms.min(LONGEST_REST_MS)
    }
}

/// So many covers in a row that didn't come in time leave the connection to the
/// music for a while: they cost as much as if they had. Then one is tried, and
/// each that fails too doubles the wait, up to eight times.
const COVERS_MISSED: u32 = 2;
const COVERS_AGAIN_MS: u64 = 60_000;
const COVERS_AGAIN_DOUBLED: u32 = 3;

/// How covers may be fetched.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Covers {
    /// As many as are asked for, as a page of albums wants them.
    Together,
    /// One at a time, with a rest in between as a sync takes it.
    Alone,
    /// Not now.
    None,
}

/// A song starts with only a second or two in its buffer. One that waited this
/// long for them gets as long again before a sync asks for more, up to
/// [`HEAD_START_MS`].
const NOTICED_HOLD_MS: u64 = 1_000;
const HEAD_START_MS: u64 = 5_000;

/// What a transfer is for, first come first served within each.
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord)]
pub enum Purpose {
    Download,
    PreCache,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum Place {
    /// Has not started.
    Waiting,
    Going,
    /// Started, and stopped where it was.
    Parked,
}

#[derive(Debug)]
struct Transfer {
    id: u32,
    purpose: Purpose,
    place: Place,
}

impl Transfer {
    /// Who goes first. One that has started stays ahead of those that
    /// haven't, so a song is finished before the next one begins.
    fn rank(&self) -> (Purpose, bool, u32) {
        (self.purpose, self.place == Place::Waiting, self.id)
    }
}

/// What the player does, as far as the network is concerned.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Playback {
    /// It is loading, buffering or reconnecting.
    pub busy: bool,
    /// Sound starts once it has what it needs: the listener didn't pause it.
    pub wanted: bool,
    /// The song comes over the network, or it isn't known yet that it
    /// doesn't.
    pub streams: bool,
    /// The song is the one the report before this was about.
    pub same_track: bool,
}

/// The answer to one transfer, and the others that may go on now.
#[derive(Debug, PartialEq, Eq)]
pub struct Answer {
    pub go: bool,
    pub wake: Vec<u32>,
}

#[derive(Debug)]
pub struct TransferSlots {
    most: usize,
    transfers: Vec<Transfer>,
    last_id: u32,
    /// Whether a song is streaming, waiting for sound or not.
    streaming: bool,
    /// Since when playback has waited for sound.
    held_since: Option<u64>,
    held_until: Option<u64>,
    /// When playback last showed that the connection is too slow.
    slow_at: Option<u64>,
    /// Until when a song that just got its sound fills its buffer alone.
    head_start_until: u64,
    /// How many covers in a row didn't come, and until when that counts.
    covers_missed: u32,
    covers_again_at: u64,
}

impl TransferSlots {
    pub fn new(most: u32) -> Self {
        TransferSlots {
            most: most.max(1) as usize,
            transfers: Vec::new(),
            last_id: 0,
            streaming: false,
            held_since: None,
            held_until: None,
            slow_at: None,
            head_start_until: 0,
            covers_missed: 0,
            covers_again_at: 0,
        }
    }

    /// How many may run at `now`.
    pub fn limit(&self, now: u64) -> usize {
        if self.held_since.is_some() {
            return 0;
        }
        match self.slow_at {
            Some(slow_at) if self.streaming => {
                let eased = now.saturating_sub(slow_at) / EASE_MS;
                self.most.min(1 + eased as usize)
            }
            _ => self.most,
        }
    }

    pub fn going(&self) -> usize {
        self.count(Place::Going)
    }

    pub fn waiting(&self) -> usize {
        self.count(Place::Waiting)
    }

    fn count(&self, place: Place) -> usize {
        self.transfers.iter().filter(|t| t.place == place).count()
    }

    /// Every transfer that isn't going on.
    pub fn stopped(&self) -> Vec<u32> {
        self.transfers
            .iter()
            .filter(|t| t.place != Place::Going)
            .map(|t| t.id)
            .collect()
    }

    /// A transfer asks for a place. Its id, and whether it has one already.
    pub fn enter(&mut self, purpose: Purpose, now: u64) -> (u32, Answer) {
        self.last_id += 1;
        let id = self.last_id;
        self.transfers.push(Transfer {
            id,
            purpose,
            place: Place::Waiting,
        });
        (id, self.answer(id, now))
    }

    /// `id` has a piece of its file and asks for the next. When it may not go
    /// on, it is parked, and its place is free.
    pub fn go_on(&mut self, id: u32, now: u64) -> Answer {
        let limit = self.limit(now);
        if let Some(at) = self.transfers.iter().position(|t| t.id == id) {
            let rank = self.transfers[at].rank();
            let ahead = self.transfers.iter().filter(|t| t.rank() < rank).count();
            if ahead >= limit {
                self.transfers[at].place = Place::Parked;
            }
        }
        self.answer(id, now)
    }

    /// `id` ended, however it did.
    pub fn leave(&mut self, id: u32, now: u64) -> Vec<u32> {
        self.transfers.retain(|t| t.id != id);
        self.settle(now)
    }

    /// The player did something. Asked for each change, not each tick.
    pub fn playback(&mut self, playback: Playback, now: u64) -> Vec<u32> {
        self.streaming = playback.streams && playback.wanted;
        let holds = self.streaming && playback.busy;
        match self.held_since {
            None if holds => {
                let again = self
                    .held_until
                    .is_some_and(|until| now.saturating_sub(until) < HOLD_AGAIN_MS);
                if playback.same_track && again {
                    self.slow_at = Some(now);
                }
                self.held_since = Some(now);
            }
            // Another song: its own wait starts here.
            Some(_) if holds && !playback.same_track => self.held_since = Some(now),
            Some(since) if !holds => {
                let held = now.saturating_sub(since);
                if held >= LONG_HOLD_MS {
                    self.slow_at = Some(now);
                }
                if held >= NOTICED_HOLD_MS {
                    self.head_start_until = now + held.min(HEAD_START_MS);
                }
                self.held_since = None;
                self.held_until = Some(now);
            }
            _ => {}
        }
        self.settle(now)
    }

    /// Whether a sync has to send its requests one at a time.
    pub fn sync_alone(&self) -> bool {
        self.streaming
    }

    /// How covers may come at `now`. `slow_link` is what the streams say of
    /// the connection.
    pub fn covers(&self, slow_link: bool, now: u64) -> Covers {
        let slow = slow_link || self.limit(now) < self.most;
        if !self.streaming || !slow {
            Covers::Together
        } else if self.covers_missed >= COVERS_MISSED && now < self.covers_again_at {
            Covers::None
        } else {
            Covers::Alone
        }
    }

    /// A cover asked for alone came, or didn't.
    pub fn cover_ended(&mut self, came: bool, now: u64) {
        self.covers_missed = if came { 0 } else { self.covers_missed + 1 };
        let doubled = self.covers_missed.saturating_sub(COVERS_MISSED);
        self.covers_again_at = now + (COVERS_AGAIN_MS << doubled.min(COVERS_AGAIN_DOUBLED));
    }

    /// How long a sync whose last request took `took_ms` leaves the
    /// connection alone before the next: as long again where that counts, so
    /// a stream has it to itself half of the time, and at least until a song
    /// that was slow to start has some ahead. None while playback waits for
    /// sound.
    pub fn sync_rest(&self, took_ms: u64, now: u64) -> Option<u64> {
        if self.held_since.is_some() {
            return None;
        }
        if !self.streaming {
            return Some(0);
        }
        let rest = if self.limit(now) < self.most {
            took_ms.min(LONGEST_REST_MS)
        } else {
            rest_beside_a_song(took_ms)
        };
        Some(rest.max(self.head_start_until.saturating_sub(now)))
    }

    fn answer(&mut self, id: u32, now: u64) -> Answer {
        let mut wake = self.settle(now);
        wake.retain(|&other| other != id);
        let go = !self
            .transfers
            .iter()
            .any(|t| t.id == id && t.place != Place::Going);
        Answer { go, wake }
    }

    /// Fills the free places. The ids that got one.
    fn settle(&mut self, now: u64) -> Vec<u32> {
        let free = self.limit(now).saturating_sub(self.going());
        let mut woken = Vec::new();
        while woken.len() < free {
            let next = self
                .transfers
                .iter_mut()
                .filter(|t| t.place != Place::Going)
                .min_by_key(|t| t.rank());
            let Some(next) = next else { break };
            next.place = Place::Going;
            woken.push(next.id);
        }
        woken
    }
}
