//! Paging through a server's listing, the rule Jellyfin's and Plex's share:
//! after each page, where the next one starts, or that the listing is over.
//!
//! * The listing stops on the server's own total, or, without one, on a
//!   short page.
//! * A library that shrank between two pages (a scan on the server removed
//!   items) moved everything after them up, so as many items as were removed
//!   crossed the page boundary unread: the next page steps back over them.
//!   Read again, an item is kept once.
//! * A page with nothing in it while the server's total says there are more
//!   is a listing cut short: returned, the part read would replace the whole
//!   catalog.
//! * A listing is sorted by what its items say, so a server that is reading
//!   their files meanwhile moves them about: some come twice, and as many
//!   never. A listing that ends that way says so ([Pages::moved]).
//! * How long a page is follows how long the server takes for one, and a page
//!   that failed in passing is asked for again, shorter, after a wait
//!   ([crate::sync_pace]).
//! * What was read is handed over now and then, so it is saved, and on screen,
//!   long before the end, and a listing that was cut off can go on from
//!   there.
//! * A cap stops a server that ignores paging from looping forever.

use std::collections::HashSet;

use crate::sync_pace::{PageSize, Patience, BATCH_EVERY_MS, BATCH_ITEMS};

/// What follows a page.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Next {
    /// The page starting here.
    Fetch(u64),
    Done,
    /// Cut short of the server's own total.
    Short,
}

/// Where a listing is.
#[derive(Debug, Clone, Default)]
struct Pager {
    from: u64,
    start: u64,
    /// The entries that had no usable item in them.
    unusable: u64,
    previous_total: Option<i64>,
    listed: HashSet<String>,
}

impl Pager {
    /// A page of `asked` items read: how many entries it had (`received`, the
    /// unusable ones included; none or less means an empty page), the
    /// server's `total` when it gave one, and the usable items' ids. Which of
    /// those to keep (one already listed isn't kept again), and what follows.
    fn page(
        &mut self,
        asked: u32,
        received: i64,
        total: Option<i64>,
        ids: &[String],
    ) -> (Vec<bool>, Next) {
        let keep = ids
            .iter()
            .map(|id| self.listed.insert(id.clone()))
            .collect();
        let Ok(received) = u64::try_from(received) else {
            return (keep, self.empty(total));
        };
        if received == 0 {
            return (keep, self.empty(total));
        }
        let page_start = self.start;
        self.unusable += received.saturating_sub(ids.len() as u64);
        self.start = self.start.saturating_add(received);
        if let (Some(previous), Some(now)) = (self.previous_total, total) {
            if now < previous {
                let removed = u64::try_from(previous - now).unwrap_or(u64::MAX);
                self.start = page_start.saturating_sub(removed);
            }
        }
        self.previous_total = total.or(self.previous_total);
        let finished = match total {
            Some(total) => i64::try_from(self.start).map_or(true, |s| s >= total),
            None => received < u64::from(asked),
        };
        (
            keep,
            if finished {
                Next::Done
            } else {
                Next::Fetch(self.start)
            },
        )
    }

    /// Whether the server has more items than were listed, though every place
    /// was read.
    fn moved(&self) -> bool {
        let listed = self.from + self.listed.len() as u64 + self.unusable;
        let total = self.previous_total.and_then(|t| u64::try_from(t).ok());
        total.is_some_and(|total| listed < total)
    }

    /// An empty page: the end, unless it came after part of a listing the
    /// server's total says is longer.
    fn empty(&self, total: Option<i64>) -> Next {
        let short = total.is_some_and(|total| {
            self.start > 0 && i64::try_from(self.start).is_ok_and(|s| s < total)
        });
        if short {
            Next::Short
        } else {
            Next::Done
        }
    }
}

/// How many items the first page asks for.
const FIRST_PAGE: u32 = 200;

/// What a listing may ask for, and how long it keeps trying.
#[derive(Debug, Clone, Copy)]
pub struct Limits {
    /// The longest page.
    pub page_size: u32,
    /// The listing ends after as many items as this many of those hold.
    pub max_pages: u32,
    /// How many times a page is tried.
    pub attempts: u32,
    /// The same once the server has answered.
    pub answered_attempts: u32,
    /// The wait before the first retry, doubled for each one after it.
    pub backoff_ms: u32,
}

/// A page to ask for. `attempt` counts from 1; on a retry, wait `wait_ms`
/// first when it is set.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Page {
    pub start: u64,
    pub limit: u32,
    pub attempt: u32,
    pub wait_ms: Option<u32>,
}

/// A listing being read, page after page.
#[derive(Debug, Clone)]
pub struct Pages {
    pager: Pager,
    size: PageSize,
    patience: Patience,
    most_items: u64,
    asked: Page,
    count: u32,
    /// The items read since the last batch, and how long that took.
    waiting: u64,
    waited_ms: u64,
}

impl Pages {
    /// A listing from its beginning, or on from `start`.
    pub fn new(limits: Limits, start: u64) -> Self {
        Pages {
            pager: Pager {
                from: start,
                start,
                ..Pager::default()
            },
            size: PageSize::new(FIRST_PAGE, limits.page_size),
            patience: Patience::doubling(
                limits.backoff_ms,
                limits.attempts,
                limits.answered_attempts,
            ),
            most_items: u64::from(limits.page_size.max(1)) * u64::from(limits.max_pages),
            asked: Page {
                start: 0,
                limit: 0,
                attempt: 0,
                wait_ms: None,
            },
            count: 0,
            waiting: 0,
            waited_ms: 0,
        }
    }

    /// Where the listing goes on from: everything before it was read.
    pub fn position(&self) -> u64 {
        self.pager.start
    }

    /// For a listing that is over: whether items moved while it was read, so
    /// that some may never have come.
    pub fn moved(&self) -> bool {
        self.pager.moved()
    }

    /// Whether the items read since the last batch are to be handed over now.
    /// Whatever is left when the listing ends, however it ends, is too.
    pub fn batch_due(&mut self) -> bool {
        let due =
            self.waiting >= BATCH_ITEMS || self.waiting > 0 && self.waited_ms >= BATCH_EVERY_MS;
        if due {
            self.waiting = 0;
            self.waited_ms = 0;
        }
        due
    }

    /// How many pages were asked for, retries aside.
    pub fn count(&self) -> u32 {
        self.count
    }

    /// The next page. None at the cap.
    pub fn ask(&mut self) -> Option<Page> {
        let room = self.most_items.saturating_sub(self.pager.start);
        if room == 0 {
            return None;
        }
        self.count += 1;
        self.asked = Page {
            start: self.pager.start,
            limit: self.size.now().min(u32::try_from(room).unwrap_or(u32::MAX)),
            attempt: 1,
            wait_ms: None,
        };
        Some(self.asked)
    }

    /// The page asked for failed in passing. The same place again, or none
    /// when the failure stands.
    pub fn lost(&mut self) -> Option<Page> {
        self.size.lost();
        let retry = self.asked.attempt.saturating_sub(1) as usize;
        let wait = self.patience.wait(retry)?;
        self.waited_ms += u64::from(wait);
        self.asked = Page {
            limit: self.size.now().min(self.asked.limit),
            attempt: self.asked.attempt + 1,
            wait_ms: (wait > 0).then_some(wait),
            ..self.asked
        };
        Some(self.asked)
    }

    /// The page asked for was read, and took `took_ms` to come: which of its
    /// items to keep, and what follows.
    pub fn read(
        &mut self,
        received: i64,
        total: Option<i64>,
        ids: &[String],
        took_ms: u32,
    ) -> (Vec<bool>, Next) {
        self.patience.answered();
        self.size.read(took_ms);
        let (keep, next) = self.pager.page(self.asked.limit, received, total, ids);
        self.waiting += keep.iter().filter(|kept| **kept).count() as u64;
        self.waited_ms += u64::from(took_ms);
        (keep, next)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const LIMITS: Limits = Limits {
        page_size: 1_000,
        max_pages: 100,
        attempts: 3,
        answered_attempts: 8,
        backoff_ms: 1_000,
    };

    /// Lists `library` items over a connection where each costs `each_ms`, a
    /// page past the timeout is lost, and every page asked for while `down`
    /// says so is too. The items kept, the pages that were lost, and how long
    /// it took; or nothing when it gave up.
    fn list_over(
        library: usize,
        each_ms: f64,
        with_total: bool,
        down: impl Fn(u64) -> bool,
    ) -> Option<(Vec<usize>, u32, u64)> {
        let mut pages = Pages::new(LIMITS, 0);
        let (mut kept, mut lost, mut now) = (Vec::new(), 0, 0u64);
        let mut page = pages.ask()?;
        loop {
            now += u64::from(page.wait_ms.unwrap_or(0));
            let start = usize::try_from(page.start).unwrap();
            let items: Vec<usize> = (start..library).take(page.limit as usize).collect();
            let took = 300 + (items.len() as f64 * each_ms) as u64;
            if down(now) || took >= 20_000 {
                now += took.min(20_000);
                lost += 1;
                page = pages.lost()?;
                continue;
            }
            now += took;
            let ids: Vec<String> = items.iter().map(usize::to_string).collect();
            let total = with_total.then_some(library as i64);
            let (keep, next) = pages.read(items.len() as i64, total, &ids, took as u32);
            kept.extend(items.iter().zip(keep).filter(|(_, k)| *k).map(|(i, _)| *i));
            match next {
                Next::Fetch(_) => page = pages.ask()?,
                Next::Done => return Some((kept, lost, now)),
                Next::Short => return None,
            }
        }
    }

    fn all(library: usize) -> Vec<usize> {
        (0..library).collect()
    }

    /// 550 bytes a song at 10 MB/s, 25 KB/s and 8 KB/s, and one so slow that
    /// even the first page times out.
    #[test]
    fn the_whole_library_is_listed_whatever_the_connection() {
        for (each_ms, most_lost) in [(0.05, 0), (22.0, 0), (69.0, 0), (250.0, 4)] {
            for with_total in [true, false] {
                let (kept, lost, _) = list_over(3_000, each_ms, with_total, |_| false).unwrap();
                assert_eq!(kept, all(3_000), "{each_ms}");
                assert!(lost <= most_lost, "{each_ms}: {lost}");
            }
        }
    }

    #[test]
    fn a_connection_down_for_a_minute_is_waited_for() {
        let down = |now| (4_000..55_000).contains(&now);
        let (kept, lost, _) = list_over(5_000, 2.0, true, down).unwrap();
        assert_eq!(kept, all(5_000));
        assert_eq!(lost, 6);
    }

    #[test]
    fn one_that_never_answers_is_given_up_on_within_seconds() {
        let mut pages = Pages::new(LIMITS, 0);
        pages.ask();
        assert_eq!(pages.lost().map(|p| p.wait_ms), Some(Some(1_000)));
        assert_eq!(pages.lost().map(|p| p.wait_ms), Some(Some(2_000)));
        assert_eq!(pages.lost(), None);
    }

    #[test]
    fn a_connection_that_stays_down_ends_the_listing() {
        assert_eq!(list_over(50_000, 1.0, true, |now| now > 2_000), None);
    }

    /// The server renames item 1 between two pages, and it now sorts last.
    #[test]
    fn a_listing_whose_items_moved_says_so() {
        let ids = |ns: &[u32]| ns.iter().map(u32::to_string).collect::<Vec<_>>();
        for (from, first, second, moved) in [
            (0, vec![0, 1, 2], vec![4, 5, 1], true),
            (0, vec![0, 1, 2], vec![3, 4, 5], false),
            (10, vec![0, 1, 2], vec![4, 5, 1], true),
            (10, vec![0, 1, 2], vec![3, 4, 5], false),
            // One entry can't be used: it isn't missing.
            (0, vec![0, 1, 2], vec![3, 4], false),
        ] {
            let mut pages = Pages::new(LIMITS, from);
            let total = Some(from as i64 + 6);
            pages.ask();
            pages.read(3, total, &ids(&first), 100);
            pages.ask();
            let (_, next) = pages.read(3, total, &ids(&second), 100);
            assert_eq!((next, pages.moved()), (Next::Done, moved), "{second:?}");
        }
    }

    /// The cap counts items: short pages must not end a long library early,
    /// or the rest of it would look removed from the server.
    #[test]
    fn short_pages_dont_reach_the_cap_sooner() {
        let mut pages = Pages::new(
            Limits {
                max_pages: 2,
                ..LIMITS
            },
            0,
        );
        let mut start = 0u64;
        while let Some(page) = pages.ask() {
            assert_eq!(page.start, start);
            start += u64::from(page.limit);
            let ids: Vec<String> = (page.start..start).map(|n| n.to_string()).collect();
            pages.read(i64::from(page.limit), None, &ids, 5_000);
        }
        assert_eq!(start, 2_000);
        assert!(pages.count() > 2);
    }

    /// A quick listing hands over few big batches, a slow one a batch about
    /// every ten seconds; going on from the last one reads the rest.
    #[test]
    fn what_was_read_is_handed_over_and_gone_on_from() {
        for (took_ms, batches) in [(50, 2), (4_000, 7)] {
            let mut pages = Pages::new(LIMITS, 0);
            let mut positions = Vec::new();
            loop {
                let page = pages.ask().unwrap();
                let end = (page.start + u64::from(page.limit)).min(5_000);
                let ids: Vec<String> = (page.start..end).map(|n| n.to_string()).collect();
                let (_, next) = pages.read(ids.len() as i64, Some(5_000), &ids, took_ms);
                if pages.batch_due() {
                    positions.push(pages.position());
                    assert_eq!(pages.position(), end);
                }
                if next == Next::Done {
                    break;
                }
            }
            assert!(positions.len().abs_diff(batches) <= 1, "{positions:?}");
            let mut rest = Pages::new(LIMITS, positions[0]);
            assert_eq!(rest.ask().unwrap().start, positions[0]);
        }
    }
}
