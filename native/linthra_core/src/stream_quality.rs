//! How much music data to ask a server for: what the listener's choice means,
//! how fast the link has been, and what it can carry without stopping.
//!
//! Everything measured stays in this struct, in memory, for the session.
//!
//! The link's speed comes from two places. The first song on a network is
//! preceded by a short timed read of it ([Planner::measured]). After that the
//! player itself tells how fast its buffer fills ([Planner::engine]), which
//! costs no extra data and no extra request.
//!
//! The quality is decided when a stream is about to be opened, never during
//! one: a song keeps its quality to its end, unless playback had to be opened
//! again anyway.
//!
//! Times are milliseconds of a clock that never goes back, speeds are kbps.

use std::collections::VecDeque;

/// What the listener picked, in the order of Dart's `StreamingQuality`.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Quality {
    Automatic,
    DataSaver,
    Standard,
    High,
    Original,
}

/// What Automatic may ask for. 32 is below what the listener can pick: it is
/// there for a link that would keep stopping at 64.
const STEPS: [u32; 4] = [32, 64, 128, 256];

/// The link has to be this much faster than the music. Encoders overshoot
/// their target, the next song has to be fetched too, and a slow link is
/// rarely a steady one.
const HEADROOM: f64 = 1.6;
/// And this much faster again before the quality goes back up, so a link
/// right at the edge doesn't change it at every song.
const HEADROOM_UP: f64 = 1.25;

/// Assumed for an original whose size the server doesn't say: about what a CD
/// takes uncompressed.
const UNKNOWN_ORIGINAL_KBPS: f64 = 1500.0;
/// Asked for when the link couldn't be measured.
const UNMEASURED_KBPS: u32 = 128;

/// Below this a page of covers takes long enough for a song to miss it.
const SLOW_KBPS: f64 = 2_000.0;

/// How long a quality that made playback stop isn't used again, and the most
/// that grows to when it keeps happening.
const HOLD_MS: i64 = 3 * 60_000;
const HOLD_MAX_MS: i64 = 30 * 60_000;
/// A stop this soon after the last hold ended is the same problem again.
const HOLD_AGAIN_MS: i64 = 10 * 60_000;

/// How long playback has to wait for data to count as a stop, and how much of
/// the song has to have played before it: what follows a load or a seek is
/// the buffer filling, not the link falling behind.
const STALL_MS: i64 = 1_000;
const PLAYED_BEFORE_STALL_MS: i64 = 3_000;
/// The position moving this much more or less than the time that passed is a
/// seek.
const SEEK_MS: i64 = 2_000;

/// Both engines read as fast as they can until they are this far ahead
/// (Android stops at two minutes and starts again at 30 seconds; libmpv
/// stops at 32 MB), so only what comes in below it says how fast the link is.
const FILLING_MS: i64 = 25_000;
/// Below this the buffer is filling again.
const REFILL_MS: i64 = 15_000;
/// The shortest and the longest stretch of filling a speed is read from.
const WINDOW_MIN_MS: i64 = 1_000;
const WINDOW_MS: i64 = 5_000;

/// How long to wait for a server to finish converting a song.
const SETTLE_MS: i64 = 12_000;
/// How long once it has failed to [UNSETTLED_LIMIT] times in a row.
const SETTLE_SHORT_MS: i64 = 1_500;
const UNSETTLED_LIMIT: u32 = 2;

/// The next song is got ready once this one has all come in, has played for a
/// while (someone skipping through songs would fetch each of them for nothing)
/// and ends soon enough for it to be likely to follow.
const AHEAD_PLAYED_MS: i64 = 10_000;
const AHEAD_LEFT_MS: i64 = 5 * 60_000;
/// A song that was fetched ahead tells nothing about the link until its first
/// reports have said how much of it was there.
const AHEAD_SETTLE_MS: i64 = 1_000;
/// Songs that come in ahead aren't timed by the player, so the link is timed
/// again once it has been this long.
const MEASURE_AGAIN_MS: i64 = 5 * 60_000;

/// How many opened streams are remembered. The one playing and those prepared
/// after it are a handful.
const STREAMS: usize = 16;

/// A stream that was asked for.
#[derive(Debug, Clone, Copy)]
struct Stream {
    id: u32,
    /// What it takes, once known.
    kbps: Option<f64>,
    /// Whether the player was given it before the song ahead of it ended.
    ahead: bool,
}

#[derive(Debug, Clone, Copy)]
struct Hold {
    /// Nothing that takes this much or more.
    below: f64,
    until: i64,
    length: i64,
}

/// A stretch of the buffer filling.
#[derive(Debug, Clone, Copy)]
struct Fill {
    since: i64,
    from: i64,
    /// Whether the speed was read and the buffer is full enough.
    done: bool,
}

/// What the player last said about the stream it holds.
#[derive(Debug, Clone, Copy)]
struct Playing {
    id: u32,
    at: i64,
    position: i64,
    buffered: i64,
    /// How much has played since it was opened or last sought.
    played: i64,
    /// When it ran out of data, while it still is.
    dry_since: Option<i64>,
    fill: Option<Fill>,
    /// Whether it was time for the next song already.
    next_due: bool,
}

/// One report from the player. Positions are in the song.
#[derive(Debug, Clone, Copy)]
pub struct Report {
    pub stream: u32,
    pub position_ms: i64,
    pub buffered_ms: i64,
    /// 0 when unknown.
    pub duration_ms: i64,
    /// Whether the listener wants sound.
    pub playing: bool,
    /// Whether the engine waits for data.
    pub waiting: bool,
}

/// What to ask the server for.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Pick {
    pub stream: u32,
    /// The most the stream may take, or the original file when None.
    pub max_kbps: Option<u32>,
}

#[derive(Debug)]
pub struct Planner {
    quality: Quality,
    link: Option<f64>,
    /// When the link was last timed, None until the player has said so.
    learned_at: Option<i64>,
    /// Whether that is too long ago.
    outdated: bool,
    /// What Automatic last picked, None before it did.
    last: Option<Pick>,
    hold: Option<Hold>,
    streams: VecDeque<Stream>,
    next_stream: u32,
    playing: Option<Playing>,
    unsettled: u32,
    /// Moves on when what was picked before is no longer what would be.
    round: u32,
}

impl Planner {
    pub fn new(quality: Quality) -> Self {
        Planner {
            quality,
            link: None,
            learned_at: None,
            outdated: false,
            last: None,
            hold: None,
            streams: VecDeque::new(),
            next_stream: 1,
            playing: None,
            unsettled: 0,
            round: 0,
        }
    }

    pub fn set_quality(&mut self, quality: Quality) {
        if self.quality != quality {
            self.quality = quality;
            self.last = None;
            self.round += 1;
        }
    }

    /// The device is on another network: what was measured says nothing about
    /// it.
    pub fn network_changed(&mut self) {
        self.link = None;
        self.outdated = false;
        self.last = None;
        self.hold = None;
        self.playing = None;
        self.round += 1;
    }

    /// Another server: whether the last one converts says nothing about it.
    pub fn server_changed(&mut self) {
        self.unsettled = 0;
        self.network_changed();
    }

    /// Names what is picked for now. A stream prepared under another round is
    /// asked for again.
    pub fn round(&self) -> u32 {
        self.round
    }

    /// The link's speed as last known.
    pub fn link_kbps(&self) -> Option<f64> {
        self.link
    }

    /// Whether what else goes over the link should keep out of a song's way.
    /// False while nothing is known about it.
    pub fn slow_link(&self) -> bool {
        self.link.is_some_and(|link| link < SLOW_KBPS)
    }

    /// Whether the original's size matters to the pick, so has to be asked.
    pub fn weighs_original(&self) -> bool {
        self.quality == Quality::Automatic
    }

    /// Whether the link should be timed before the pick.
    pub fn wants_measure(&self) -> bool {
        self.quality == Quality::Automatic && (self.link.is_none() || self.outdated)
    }

    /// The timed read is over: how many bytes had come in after how long, in
    /// order, from the moment it was asked for.
    pub fn measured(&mut self, points: &[(i64, u64)]) {
        // Whatever it says: a read that failed isn't worth one more per song.
        self.outdated = false;
        self.learned_at = None;
        if let Some(kbps) = speed(points) {
            self.learn(kbps);
        }
    }

    /// Picks what to ask for. `original_kbps` is what the original takes, when
    /// known.
    pub fn pick(&mut self, original_kbps: Option<f64>, now: i64) -> Pick {
        // Playback that ran dry and is being opened again never told that it
        // stopped waiting.
        self.settle_dry(now);
        let original = original_kbps.filter(|k| k.is_finite() && *k > 0.0);
        let max_kbps = match self.quality {
            Quality::Original => None,
            Quality::DataSaver => Some(64),
            Quality::Standard => Some(128),
            Quality::High => Some(256),
            Quality::Automatic => self.automatic(original, now),
        }
        // Converting something smaller would only make it worse.
        .filter(|&max| original.is_none_or(|k| k > f64::from(max)));
        let pick = Pick {
            stream: self.next_stream,
            max_kbps,
        };
        self.next_stream = self.next_stream.wrapping_add(1).max(1);
        if self.streams.len() == STREAMS {
            self.streams.pop_front();
        }
        self.streams.push_back(Stream {
            id: pick.stream,
            kbps: max_kbps.map(f64::from).or(original),
            ahead: false,
        });
        if self.quality == Quality::Automatic {
            self.last = Some(pick);
        }
        pick
    }

    fn automatic(&self, original: Option<f64>, now: i64) -> Option<u32> {
        let hold = self
            .hold
            .filter(|h| now < h.until)
            .map_or(f64::INFINITY, |h| h.below);
        let Some(link) = self.link else {
            return STEPS
                .into_iter()
                .rev()
                .find(|&s| s <= UNMEASURED_KBPS && f64::from(s) < hold)
                .or(Some(STEPS[0]));
        };
        // The original is above every step.
        let level = |max: Option<u32>| max.unwrap_or(u32::MAX);
        let last = self.last.map(|p| level(p.max_kbps));
        let choices = std::iter::once(None).chain(STEPS.into_iter().rev().map(Some));
        for choice in choices {
            let size = original.unwrap_or(UNKNOWN_ORIGINAL_KBPS);
            let takes = choice.map_or(size, |max| f64::from(max).min(size));
            let margin = match last {
                Some(last) if level(choice) > last => HEADROOM * HEADROOM_UP,
                _ => HEADROOM,
            };
            if takes < hold && takes * margin <= link {
                return choice;
            }
        }
        Some(STEPS[0])
    }

    /// A stream turned out to be `bytes` for a song of `duration_ms`.
    pub fn sized(&mut self, stream: u32, bytes: u64, duration_ms: i64) {
        let Some(kbps) = kbps_of(bytes, duration_ms) else {
            return;
        };
        if let Some(s) = self.streams.iter_mut().find(|s| s.id == stream) {
            s.kbps = Some(kbps);
        }
    }

    /// The original is played after all, for the stream that was picked.
    pub fn fell_back(&mut self, stream: u32, original_kbps: Option<f64>) {
        if let Some(s) = self.streams.iter_mut().find(|s| s.id == stream) {
            s.kbps = original_kbps;
        }
    }

    /// The player was given a stream before the song ahead of it has ended.
    pub fn opened_ahead(&mut self, stream: u32) {
        if let Some(s) = self.streams.iter_mut().find(|s| s.id == stream) {
            s.ahead = true;
        }
    }

    // --- Waiting for the server to convert -----------------------------------

    /// How long to wait before asking again whether the server is done
    /// converting, having waited `waited_ms`. None once that is long enough.
    pub fn settle_wait(&self, waited_ms: i64) -> Option<i64> {
        let limit = if self.unsettled >= UNSETTLED_LIMIT {
            SETTLE_SHORT_MS
        } else {
            SETTLE_MS
        };
        let left = limit - waited_ms;
        (left > 0).then(|| (250 + waited_ms / 4).min(1_000).min(left))
    }

    /// Whether the server finished converting a song in time.
    pub fn settled(&mut self, done: bool) {
        self.unsettled = if done {
            0
        } else {
            self.unsettled.saturating_add(1)
        };
    }

    // --- What the player says ------------------------------------------------

    /// Takes in a report. True once per stream: when it is time to get the
    /// next song ready.
    pub fn engine(&mut self, report: Report, now: i64) -> bool {
        let same = self.playing.filter(|p| p.id == report.stream);
        if same.is_none() {
            self.settle_dry(now);
        }
        let mut playing = same.unwrap_or(Playing {
            id: report.stream,
            at: now,
            position: report.position_ms,
            buffered: report.buffered_ms,
            played: 0,
            dry_since: None,
            fill: None,
            next_due: false,
        });
        let moved = report.position_ms - playing.position;
        let passed = now - playing.at;
        // It can move less than the time that passed: it was paused, or dry.
        let sought = moved < -SEEK_MS / 4 || moved > passed + SEEK_MS;
        if report.stream == 0 && moved < -SEEK_MS / 4 {
            // Streams without a number can't be told apart: this may be the
            // next song, back at its start.
            playing.next_due = false;
        }
        if sought {
            playing.played = 0;
            playing.dry_since = None;
            playing.fill = None;
        } else {
            playing.played += moved.max(0);
        }

        let mut dried = false;
        if report.playing && report.waiting {
            if playing.dry_since.is_none() && playing.played >= PLAYED_BEFORE_STALL_MS {
                playing.dry_since = Some(now);
            }
        } else if let Some(since) = playing.dry_since.take() {
            dried = now - since >= STALL_MS;
            playing.played = 0;
        }

        // A buffer that shrank was thrown away: a seek, or another source. And
        // a long silence is a lost connection or a device that slept.
        if report.buffered_ms < playing.buffered || passed > WINDOW_MS {
            playing.fill = None;
        }
        let stream = self.streams.iter().find(|s| s.id == report.stream);
        let learned = stream
            .filter(|s| !s.ahead || playing.played >= AHEAD_SETTLE_MS)
            .and_then(|s| s.kbps)
            .and_then(|kbps| fills(&mut playing, &report, kbps, now));
        let next_due = !playing.next_due && next_due(&playing, &report);
        playing.next_due |= next_due;
        playing.at = now;
        playing.position = report.position_ms;
        playing.buffered = report.buffered_ms;
        self.playing = Some(playing);
        let learned = match learned {
            Some(Speed::Exactly(kbps)) => Some(kbps),
            Some(Speed::AtLeast(kbps)) => self.link.is_none_or(|link| kbps > link).then_some(kbps),
            None => None,
        };
        if let Some(kbps) = learned {
            self.learn(kbps);
            self.outdated = false;
            self.learned_at = Some(now);
        }
        if dried {
            self.stopped(report.stream, now);
        }
        if next_due {
            self.look_again(now);
        }
        next_due
    }

    /// Has the link timed for the next song, if that was long ago. Nothing
    /// comes in for this one any more, so it is a good moment.
    fn look_again(&mut self, now: i64) {
        let since = *self.learned_at.get_or_insert(now);
        if self.quality == Quality::Automatic && now - since >= MEASURE_AGAIN_MS {
            self.outdated = true;
            self.round += 1;
        }
    }

    /// Counts a stream that ran dry and never came back.
    fn settle_dry(&mut self, now: i64) {
        let Some(playing) = &mut self.playing else {
            return;
        };
        let Some(since) = playing.dry_since.take() else {
            return;
        };
        playing.played = 0;
        let id = playing.id;
        if now - since >= STALL_MS {
            self.stopped(id, now);
        }
    }

    /// Playback stopped for want of data: whatever was measured, the link
    /// didn't carry this.
    fn stopped(&mut self, stream: u32, now: i64) {
        if self.quality != Quality::Automatic {
            return;
        }
        let Some(stream) = self.streams.iter().find(|s| s.id == stream) else {
            return;
        };
        let kbps = stream.kbps.unwrap_or(UNKNOWN_ORIGINAL_KBPS);
        let length = match self.hold {
            Some(h) if now < h.until + HOLD_AGAIN_MS => (h.length * 2).min(HOLD_MAX_MS),
            _ => HOLD_MS,
        };
        self.hold = Some(Hold {
            below: kbps,
            until: now + length,
            length,
        });
        self.link = Some(self.link.map_or(kbps, |link| link.min(kbps)));
        self.round += 1;
    }

    fn kbps_of_stream(&self, id: u32) -> Option<f64> {
        self.streams.iter().find(|s| s.id == id)?.kbps
    }

    /// Takes in a measured speed. Bad news counts for more than good.
    fn learn(&mut self, kbps: f64) {
        if !kbps.is_finite() || kbps <= 0.0 {
            return;
        }
        self.link = Some(match self.link {
            None => kbps,
            Some(link) if kbps < link => link * 0.3 + kbps * 0.7,
            Some(link) => link * 0.6 + kbps * 0.4,
        });
        // What is prepared for later was picked for a faster link.
        let last = self
            .last
            .filter(|p| p.max_kbps != Some(STEPS[0]))
            .and_then(|p| self.kbps_of_stream(p.stream));
        if last.is_some_and(|k| Some(k) > self.link) {
            self.last = None;
            self.round += 1;
        }
    }
}

enum Speed {
    Exactly(f64),
    /// The buffer was full before the time was up, so it may have been faster.
    AtLeast(f64),
}

/// Whether the end of the song is in the buffer.
fn whole(report: &Report) -> bool {
    report.duration_ms > 0 && report.buffered_ms >= report.duration_ms - 2_000
}

fn next_due(playing: &Playing, report: &Report) -> bool {
    let left = report.duration_ms - report.position_ms;
    whole(report)
        && report.playing
        && !report.waiting
        && (playing.played >= AHEAD_PLAYED_MS || left <= AHEAD_PLAYED_MS)
        && left <= AHEAD_LEFT_MS
}

/// Reads the link's speed from how far a stream of `kbps` has been buffered.
fn fills(playing: &mut Playing, report: &Report, kbps: f64, now: i64) -> Option<Speed> {
    let ahead = report.buffered_ms - report.position_ms;
    let whole = whole(report);
    let full = whole || ahead >= FILLING_MS;
    let Some(fill) = &mut playing.fill else {
        playing.fill = Some(Fill {
            since: now,
            from: report.buffered_ms,
            done: full,
        });
        return None;
    };
    if fill.done {
        if !whole && ahead < REFILL_MS {
            playing.fill = None;
        }
        return None;
    }
    let took = now - fill.since;
    let grew = report.buffered_ms - fill.from;
    if !full && took < WINDOW_MS {
        return None;
    }
    *fill = Fill {
        since: now,
        from: report.buffered_ms,
        done: full,
    };
    // Nothing at all came in: that is a lost connection, not a slow one.
    if grew <= 0 {
        return None;
    }
    let speed = kbps * grew as f64 / took.max(1) as f64;
    Some(if full && (whole || took < WINDOW_MIN_MS) {
        Speed::AtLeast(speed)
    } else {
        Speed::Exactly(speed)
    })
}

/// What `bytes` over `duration_ms` takes.
pub fn kbps_of(bytes: u64, duration_ms: i64) -> Option<f64> {
    (bytes > 0 && duration_ms > 0).then_some(bytes as f64 * 8.0 / duration_ms as f64)
}

/// The speed a timed read shows.
///
/// The wait for the first bytes is the server's and the distance's, so it is
/// left out where more came after. A connection also starts slow and speeds
/// up, all the more on a distant server, so the second half of the read is
/// looked at on its own and the better of the two counts.
fn speed(points: &[(i64, u64)]) -> Option<f64> {
    let (&first, &last) = (points.first()?, points.last()?);
    if last.1 == 0 {
        return None;
    }
    let between = |a: (i64, u64), b: (i64, u64)| {
        let ms = (b.0 - a.0).max(1) as f64;
        (b.1 > a.1).then(|| (b.1 - a.1) as f64 * 8.0 / ms)
    };
    // Links let the first few packets through at once, so a read that was cut
    // short after them says little: it counts as if it had taken a second.
    let least = if last.1 < 32 * 1024 { 1_000 } else { 1 };
    let from_request = last.1 as f64 * 8.0 / last.0.max(least) as f64;
    // All of it in one go, or next to it: only the request itself can be timed.
    if last.0 - first.0 < 20 || last.1 - first.1 < 4 * 1024 {
        return Some(from_request);
    }
    let whole = between(first, last)?;
    let middle = first.0 + (last.0 - first.0) / 2;
    // From before the middle, not after: where the read was held up there (a
    // lost packet), what comes next is all that waited behind it.
    let half = points.iter().copied().rfind(|p| p.0 <= middle)?;
    // Too short a stretch to say anything by itself.
    let late = (last.0 - half.0 >= 300)
        .then(|| between(half, last))
        .flatten();
    // What came in quickly may have been waiting, on a device that is busy
    // starting the app. The first song isn't worth betting on that.
    Some(
        late.map_or(whole, |late| whole.max(late))
            .min(from_request * 2.0),
    )
}
