//! How hard a library sync leans on the connection, shared by the Subsonic
//! walk, the Jellyfin listing, the Plex one and the WebDAV scan: how much a request asks for,
//! how many are out at once, and when one that failed is asked again.
//!
//! Nothing here measures bytes. A request's own time says what matters: one
//! that comes back quickly leaves room for more, one that takes long is close
//! to the clients' timeout ([`crate::http::TIMEOUT`]), and asking for the same
//! again after a timeout only times out again.
//!
//! Playback isn't known here: `transfer_slots` says when a sync must wait for
//! it.

use std::cmp::{max, min};

/// A page that took less than this leaves room for one twice as long.
const QUICK_PAGE_MS: u32 = 2_000;

/// A page that took longer than this is cut: well under the timeout, and
/// short enough for songs to keep arriving and for playback to get a word in.
const LONG_PAGE_MS: u32 = 6_000;

/// A page no longer than this is never cut, whatever it takes.
const SMALLEST_PAGE: u32 = 25;

/// A small request (one album) under this is quick on any connection.
const QUICK_READ_MS: u32 = 1_000;

/// One over this, and far over what the connection was seen to do, waits for
/// the others that are out.
const LONG_READ_MS: u32 = 4_000;

/// Waits stop doubling here, so a connection that is back is noticed soon.
const LONGEST_WAIT_MS: u32 = 15_000;

/// The most small requests out at once, as many as a browser opens to one
/// server.
pub const MOST_OUT: u32 = 6;

/// How many songs are handed over to be saved at once. Each batch costs a
/// transaction and a pass over the whole "recently added" record, so small
/// ones make a big library's sync quadratic: at 80,000 songs, batches of 500
/// measured about 20 s of bookkeeping against 7 s at 2,000.
pub const BATCH_ITEMS: u64 = 2_000;

/// How long songs that were read wait at most for more to come.
pub const BATCH_EVERY_MS: u64 = 10_000;

/// How many items the next page asks for.
#[derive(Debug, Clone)]
pub struct PageSize {
    now: u32,
    least: u32,
    most: u32,
    /// The size and time of the page before the last cut.
    cut_from: Option<(u32, u32)>,
}

impl PageSize {
    /// Starts at `first` and stays within `most`.
    pub fn new(first: u32, most: u32) -> Self {
        let most = max(most, 1);
        PageSize {
            now: first.clamp(1, most),
            least: min(SMALLEST_PAGE, most),
            most,
            cut_from: None,
        }
    }

    pub fn now(&self) -> u32 {
        self.now
    }

    /// A page of this size came back after `took_ms`.
    pub fn read(&mut self, took_ms: u32) {
        if let Some((size, before)) = self.cut_from.take() {
            // Half the items took nearly as long: it is the server that is
            // slow to answer, not the connection, and smaller pages would
            // only be more of them.
            if took_ms > LONG_PAGE_MS && u64::from(took_ms) * 4 > u64::from(before) * 3 {
                self.now = size;
                self.least = size;
                return;
            }
        }
        if took_ms < QUICK_PAGE_MS {
            self.now = min(self.now.saturating_mul(2), self.most);
        } else if took_ms > LONG_PAGE_MS && self.now > self.least {
            self.cut_from = Some((self.now, took_ms));
            self.now = max(self.now / 2, self.least);
        }
    }

    /// A page of this size didn't come back.
    pub fn lost(&mut self) {
        self.cut_from = None;
        // One slow to answer that also drops requests gets smaller ones.
        self.least = min(SMALLEST_PAGE, self.most);
        self.now = max(self.now / 2, self.least);
    }
}

/// How many small requests may be out at once.
#[derive(Debug, Clone)]
pub struct Together {
    now: u32,
    /// The quickest answer so far: what the distance to the server costs.
    quickest_ms: Option<u32>,
    /// Quick answers in a row.
    streak: u32,
}

impl Default for Together {
    fn default() -> Self {
        Together {
            now: 1,
            quickest_ms: None,
            streak: 0,
        }
    }
}

impl Together {
    /// Starts with `now` instead of one.
    pub fn starting_at(now: u32) -> Self {
        Together {
            now: now.clamp(1, MOST_OUT),
            ..Together::default()
        }
    }

    pub fn now(&self) -> u32 {
        self.now
    }

    /// One came back after `took_ms`. A far away server is slow to answer
    /// each, which is when asking for several together helps most, so what
    /// counts is whether they slow each other down.
    pub fn read(&mut self, took_ms: u32) {
        let quickest = min(self.quickest_ms.unwrap_or(took_ms), took_ms);
        self.quickest_ms = Some(quickest);
        if took_ms <= max(QUICK_READ_MS, quickest.saturating_mul(2)) {
            self.streak += 1;
            if self.streak >= self.now {
                self.streak = 0;
                self.now = min(self.now + 1, MOST_OUT);
            }
        } else {
            self.streak = 0;
            if took_ms > max(LONG_READ_MS, quickest.saturating_mul(3)) {
                self.now = max(self.now / 2, 1);
            }
        }
    }

    /// One didn't come back.
    pub fn lost(&mut self) {
        self.streak = 0;
        self.now = 1;
    }
}

/// The waits before a request that failed in passing is asked again.
///
/// A server that has not answered yet is most likely off, and the user is
/// told soon. One that has is most likely behind a connection that dropped
/// for a moment, and what was read so far is worth waiting longer for.
#[derive(Debug, Clone)]
pub struct Patience {
    waits_ms: Vec<u32>,
    unanswered: usize,
    answered: bool,
}

impl Patience {
    /// Waits after each failure in turn, only the first `unanswered` of them
    /// until the server has answered once.
    pub fn new(waits_ms: Vec<u32>, unanswered: u32) -> Self {
        Patience {
            waits_ms,
            unanswered: unanswered as usize,
            answered: false,
        }
    }

    /// `attempts` tries that double their wait from `first_ms`, up to
    /// [LONGEST_WAIT_MS], and `answered_attempts` once the server has
    /// answered.
    pub fn doubling(first_ms: u32, attempts: u32, answered_attempts: u32) -> Self {
        let waits = (1..max(attempts, answered_attempts))
            .map(|n| first_ms.saturating_mul(1u32.checked_shl(n - 1).unwrap_or(u32::MAX)))
            .map(|wait| min(wait, LONGEST_WAIT_MS))
            .collect();
        Patience::new(waits, attempts.saturating_sub(1))
    }

    pub fn answered(&mut self) {
        self.answered = true;
    }

    /// The wait before retry number `retry`, from 0. None when the failure
    /// stands.
    pub fn wait(&self, retry: usize) -> Option<u32> {
        if !self.answered && retry >= self.unanswered {
            return None;
        }
        self.waits_ms.get(retry).copied()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Reads pages of `total` items over a connection where a page costs
    /// `fixed` ms and `each` ms an item, and is lost past the timeout. The
    /// pages asked for, and how long it all took.
    fn read_all(total: u32, fixed: u32, each: f64) -> (Vec<u32>, u64) {
        let mut size = PageSize::new(200, 1000);
        let (mut sizes, mut left, mut spent) = (Vec::new(), total, 0u64);
        while left > 0 {
            assert!(sizes.len() < 2_000, "never ends: {:?}", &sizes[..20]);
            sizes.push(size.now());
            let items = min(size.now(), left);
            let took = fixed + (f64::from(items) * each) as u32;
            if took >= 20_000 {
                spent += 20_000;
                size.lost();
                continue;
            }
            spent += u64::from(took);
            left -= items;
            size.read(took);
        }
        (sizes, spent)
    }

    #[test]
    fn a_fast_connection_gets_long_pages() {
        let (sizes, _) = read_all(10_000, 5, 0.5);
        assert_eq!(&sizes[..4], [200, 400, 800, 1000]);
        assert_eq!(sizes.len(), 12);
    }

    /// 550 bytes an item at 25 KB/s, then at 8 KB/s (64 kbps).
    #[test]
    fn a_slow_connection_gets_pages_that_come_back_in_time() {
        for (each, longest) in [(22.0, 200), (69.0, 100)] {
            let (sizes, _) = read_all(5_000, 600, each);
            assert!(
                sizes[2..].iter().all(|s| (50..=longest).contains(s)),
                "{sizes:?}"
            );
        }
    }

    #[test]
    fn a_page_that_times_out_is_asked_for_again_smaller() {
        let (sizes, _) = read_all(1_000, 0, 150.0);
        assert_eq!(&sizes[..4], [200, 100, 50, 25]);
    }

    /// A small server sorting a huge library takes as long for ten songs as
    /// for hundreds: small pages would take hours.
    #[test]
    fn a_server_slow_to_answer_keeps_its_long_pages() {
        let (sizes, spent) = read_all(20_000, 9_000, 0.2);
        assert_eq!(&sizes[..4], [200, 100, 200, 200]);
        assert!(spent < 102 * 9_100, "{spent}");
    }

    #[test]
    fn a_connection_that_recovers_gets_long_pages_back() {
        let mut size = PageSize::new(200, 1000);
        size.lost();
        size.lost();
        assert_eq!(size.now(), 50);
        for _ in 0..5 {
            size.read(100);
        }
        assert_eq!(size.now(), 1000);
    }

    #[test]
    fn a_cap_under_the_smallest_page_holds() {
        let mut size = PageSize::new(200, 2);
        size.lost();
        assert_eq!(size.now(), 2);
        size.read(10);
        assert_eq!(size.now(), 2);
    }

    #[test]
    fn a_far_away_server_is_asked_several_at_once() {
        let mut together = Together::default();
        for _ in 0..30 {
            together.read(1_500);
        }
        assert_eq!(together.now(), MOST_OUT);
    }

    /// Each takes as long as those out share the connection.
    #[test]
    fn requests_that_slow_each_other_down_are_not_piled_up() {
        let mut together = Together::default();
        let mut most = 0;
        for _ in 0..200 {
            together.read(1_800 * together.now());
            most = max(most, together.now());
        }
        assert!(most <= 3, "{most}");
        together.lost();
        assert_eq!(together.now(), 1);
    }

    #[test]
    fn patience_grows_once_the_server_has_answered() {
        let mut patience = Patience::doubling(1_000, 3, 7);
        let waits = |p: &Patience| (0..).map_while(|n| p.wait(n)).collect::<Vec<_>>();
        assert_eq!(waits(&patience), [1_000, 2_000]);
        patience.answered();
        assert_eq!(
            waits(&patience),
            [1_000, 2_000, 4_000, 8_000, 15_000, 15_000]
        );
        assert_eq!(Patience::doubling(400, 1, 1).wait(0), None);
    }
}
