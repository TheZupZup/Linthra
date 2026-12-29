//! Listing a whole kind of item (tracks, albums, artists) page by page, as a
//! state machine: it says which page to ask for next, and is told what came
//! back. Dart makes the requests (`HttpJellyfinClient.fetchItems`), as it did
//! when the listing was written there (test/fixtures/jellyfin_flow_cases.txt).
//!
//! * A page that fails in passing (no connection, a server error, a timeout,
//!   a rate limit) is asked for again. Any other failure ends the listing:
//!   the caller keeps the catalog it has rather than commit part of one.
//! * How long pages are, how long a failed one is retried, where the next one
//!   starts, and when the listing is over, cut short or at its cap, are the
//!   rules Plex shares ([crate::paging]). A page without a list of items
//!   reads as an empty one.

use super::verdict::{self, Call, Problem, Refusal};
use crate::paging::{Limits, Next, Page, Pages};

/// What the listing asks for next.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Step {
    Fetch(Page),
    /// Read the answer that just came.
    Read,
    /// The listing failed.
    Fail(Refusal),
    /// The listing is over; `capped` when it stopped at the page cap after
    /// `pages` pages.
    Done {
        capped: bool,
        pages: u32,
    },
}

/// A listing in progress.
#[derive(Debug, Clone)]
pub struct Listing(Pages);

impl Listing {
    pub fn new(limits: Limits, start: u64) -> Self {
        Listing(Pages::new(limits, start))
    }

    /// Where it goes on from (see [Pages::position]).
    pub fn position(&self) -> u64 {
        self.0.position()
    }

    /// See [Pages::moved].
    pub fn moved(&self) -> bool {
        self.0.moved()
    }

    /// See [Pages::batch_due].
    pub fn batch_due(&mut self) -> bool {
        self.0.batch_due()
    }

    /// The first page.
    pub fn start(&mut self) -> Step {
        self.next_page()
    }

    /// The page's request failed before an answer came.
    pub fn transport_failed(&mut self) -> Step {
        self.0.lost().map_or(
            Step::Fail(Refusal {
                problem: Problem::NotReachable,
                status: None,
            }),
            Step::Fetch,
        )
    }

    /// An answer came with `status`.
    pub fn answered(&mut self, status: u16) -> Step {
        if verdict::retryable(status) {
            if let Some(page) = self.0.lost() {
                return Step::Fetch(page);
            }
        }
        match verdict::status(Call::Plain, status) {
            Ok(_) => Step::Read,
            Err(refusal) => Step::Fail(refusal),
        }
    }

    /// The page read: whether it had a list of items (`listed`), how many
    /// entries it had (`received`, the unusable ones included), the server's
    /// `total` when it gave one, the usable items' ids, and how long the page
    /// took to come. Returns which of those ids to keep (one already listed
    /// isn't kept again), and the next step.
    pub fn page_read(
        &mut self,
        listed: bool,
        received: u64,
        total: Option<i64>,
        ids: &[String],
        took_ms: u32,
    ) -> (Vec<bool>, Step) {
        // A page without a list of items reads as an empty one.
        let received = if listed {
            i64::try_from(received).unwrap_or(i64::MAX)
        } else {
            0
        };
        let (keep, next) = self.0.read(received, total, ids, took_ms);
        let step = match next {
            Next::Fetch(_) => self.next_page(),
            Next::Done => self.done(false),
            Next::Short => Step::Fail(Refusal {
                problem: Problem::UnsupportedResponse,
                status: None,
            }),
        };
        (keep, step)
    }

    fn next_page(&mut self) -> Step {
        match self.0.ask() {
            Some(page) => Step::Fetch(page),
            None => self.done(true),
        }
    }

    fn done(&self, capped: bool) -> Step {
        Step::Done {
            capped,
            pages: self.0.count(),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn fetch(start: u64, attempt: u32, wait_ms: Option<u32>) -> Step {
        Step::Fetch(Page {
            start,
            limit: 2,
            attempt,
            wait_ms,
        })
    }

    fn listing(max_pages: u32, attempts: u32, backoff_ms: u32) -> Listing {
        Listing::new(
            Limits {
                page_size: 2,
                max_pages,
                attempts,
                answered_attempts: attempts,
                backoff_ms,
            },
            0,
        )
    }

    fn ids(names: &[&str]) -> Vec<String> {
        names.iter().map(|s| s.to_string()).collect()
    }

    #[test]
    fn pages_until_the_total_and_steps_back_when_the_library_shrinks() {
        let mut l = listing(10, 1, 0);
        assert_eq!(l.start(), fetch(0, 1, None));
        assert_eq!(l.answered(200), Step::Read);
        let (keep, next) = l.page_read(true, 2, Some(5), &ids(&["a", "b"]), 100);
        assert_eq!((keep, next), (vec![true, true], fetch(2, 1, None)));
        // One item removed before this page: step back over it.
        l.answered(200);
        let (keep, next) = l.page_read(true, 2, Some(4), &ids(&["d", "e"]), 100);
        assert_eq!((keep, next), (vec![true, true], fetch(1, 1, None)));
        l.answered(200);
        let (keep, next) = l.page_read(true, 2, Some(4), &ids(&["b", "d"]), 100);
        assert_eq!(keep, vec![false, false]);
        assert_eq!(next, fetch(3, 1, None));
    }

    #[test]
    fn a_failure_in_passing_is_retried_with_a_doubling_backoff() {
        let mut l = listing(10, 4, 400);
        l.start();
        assert_eq!(l.transport_failed(), fetch(0, 2, Some(400)));
        assert_eq!(l.answered(503), fetch(0, 3, Some(800)));
        assert_eq!(l.answered(429), fetch(0, 4, Some(1600)));
        assert_eq!(
            l.answered(503),
            Step::Fail(Refusal {
                problem: Problem::ServerError,
                status: Some(503)
            })
        );
        let mut l = listing(10, 1, 400);
        l.start();
        assert!(
            matches!(l.transport_failed(), Step::Fail(r) if r.problem == Problem::NotReachable)
        );
    }

    #[test]
    fn a_request_timeout_is_retried_like_a_server_error() {
        let mut l = listing(10, 2, 0);
        l.start();
        assert_eq!(l.answered(408), fetch(0, 2, None));
        assert_eq!(
            l.answered(404).clone(),
            Step::Fail(Refusal {
                problem: Problem::NotJellyfin,
                status: None
            })
        );
    }

    #[test]
    fn a_page_without_a_total_keeps_the_last_one_for_the_step_back() {
        let mut l = listing(10, 1, 0);
        l.start();
        l.answered(200);
        l.page_read(true, 2, Some(9), &ids(&["a", "b"]), 100);
        l.answered(200);
        // No total on this page: the 9 still stands…
        let (_, next) = l.page_read(true, 2, None, &ids(&["c", "d"]), 100);
        assert_eq!(next, fetch(4, 1, None));
        l.answered(200);
        // …so a total of 8 now is one item removed: step back over it.
        let (_, next) = l.page_read(true, 2, Some(8), &ids(&["e", "f"]), 100);
        assert_eq!(next, fetch(3, 1, None));
    }

    #[test]
    fn a_listing_that_stops_short_of_its_total_fails() {
        let mut l = listing(10, 1, 0);
        l.start();
        l.answered(200);
        l.page_read(true, 2, Some(6), &ids(&["a", "b"]), 100);
        l.answered(200);
        let (_, next) = l.page_read(true, 0, Some(6), &[], 100);
        assert!(matches!(next, Step::Fail(r) if r.problem == Problem::UnsupportedResponse));
    }

    #[test]
    fn the_page_cap_stops_a_server_that_ignores_paging() {
        let mut l = listing(1, 1, 0);
        l.start();
        l.answered(200);
        let (_, next) = l.page_read(true, 2, None, &ids(&["a", "b"]), 100);
        assert_eq!(
            next,
            Step::Done {
                capped: true,
                pages: 1
            }
        );
    }
}
