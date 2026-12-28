//! The library walk a Subsonic sync runs, as a state machine: it says which
//! request to make next, and is told what came back. Dart makes the requests
//! (`SubsonicMusicSource.walkTracks`), so the same walk runs over whichever
//! transport a platform uses, and its tests drive it with a scripted server.
//!
//! The album list is read first, page by page, de-duplicated by id, up to a
//! page cap. Each album is then read in turn:
//!
//!  * a transient failure (unreachable, a server error) is retried after
//!    each of the retry delays (none once [ALBUM_FAILURES_RETRIED] albums
//!    have failed);
//!  * "not found" means the album was removed while the walk ran: counted as
//!    missing and skipped;
//!  * a failure that outlasts the retries and may be about that album alone
//!    is put to the server with a ping: if it answers, the album is the
//!    problem, counted as failed and skipped; if it doesn't, the walk ends
//!    with the album's error. A ping that fails some other way ends it with
//!    the ping's;
//!  * anything else (credentials, a blocked or untrusted connection, a bad
//!    address) ends the walk with that error.
//!
//! Once every album has been read, the list is read again, and an album only
//! that reading has is read too: between two pages of the first reading, an
//! album deleted or renamed earlier in the list shifts the others, and one
//! at the page boundary is never listed. Tracks are handed over in batches of
//! whole albums; the sync can stop the walk at any batch.

use std::collections::HashSet;

/// How many albums may fail (each after its retries) before the rest get a
/// single attempt each: a server that fails several albums while answering
/// pings isn't having a blip.
pub const ALBUM_FAILURES_RETRIED: u32 = 3;

/// At most one album in this many may go missing for the walk to count as
/// complete.
const MAX_MISSING_ALBUM_RATIO: u64 = 10;

/// Why a request failed, as the Dart client reports it.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ErrorKind {
    InvalidUrl,
    NotReachable,
    CleartextBlocked,
    InsecureConnection,
    Unauthorized,
    NotSubsonic,
    ServerError,
    StreamUnavailable,
    UnsupportedResponse,
    Unexpected,
}

impl ErrorKind {
    /// Whether it can pass on its own, so a later attempt may succeed.
    fn is_transient(self) -> bool {
        matches!(self, ErrorKind::NotReachable | ErrorKind::ServerError)
    }

    /// Whether a failure to read one album can be about that album alone.
    /// Credentials, a blocked or untrusted connection and a bad address are
    /// about the whole server, whichever album hit them first.
    fn may_be_this_album(self) -> bool {
        matches!(
            self,
            ErrorKind::NotReachable
                | ErrorKind::ServerError
                | ErrorKind::NotSubsonic
                | ErrorKind::UnsupportedResponse
                | ErrorKind::Unexpected
        )
    }
}

/// What the walk asks for next.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Step {
    /// A page of the album list. `wait_ms` is set on a retry: wait that long
    /// first.
    ListPage {
        offset: u64,
        size: u32,
        wait_ms: Option<u32>,
    },
    /// One album's songs.
    ReadAlbum { id: String, wait_ms: Option<u32> },
    /// A ping: is the server still answering?
    Ping { wait_ms: Option<u32> },
    /// Hand the tracks read so far to the sync.
    DeliverBatch,
    /// End the walk with the error the last request failed with.
    FailWithLast,
    /// End the walk with the error the album being read failed with.
    FailWithAlbum,
    /// The walk is over.
    Done(Summary),
}

/// What the walk saw.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub struct Summary {
    /// Distinct albums listed, both readings together.
    pub album_count: u64,
    /// Albums listed that were then "not found".
    pub missing_album_count: u64,
    /// Albums that kept failing while the server answered.
    pub failed_album_count: u64,
    /// Tracks the sync accepted.
    pub track_count: u64,
    /// The list hit the page cap with a full last page.
    pub truncated: bool,
    /// The list was read a second time, all of it.
    pub listing_confirmed: bool,
    /// The sync stopped the walk.
    pub stopped: bool,
}

impl Summary {
    /// Whether every album the server has was read, so a track the walk did
    /// not see is gone and its row may be pruned. A few missing albums are a
    /// rescan on the server; many are something else, and the walk is not
    /// trusted to prune.
    pub fn is_complete(&self) -> bool {
        !self.stopped
            && !self.truncated
            && self.failed_album_count == 0
            && self.listing_confirmed
            && self.missing_album_count * MAX_MISSING_ALBUM_RATIO <= self.album_count
    }

    /// Whether running the walk again soon could get further: not after an
    /// album kept failing while the server answered (it would fail the same
    /// way, after reading everything before it again), nor after hitting the
    /// page cap (it would again).
    pub fn worth_resuming(&self) -> bool {
        !self.stopped && !self.truncated && self.failed_album_count == 0 && !self.is_complete()
    }
}

/// Where the walk is.
#[derive(Debug, Clone, PartialEq, Eq)]
enum Stage {
    /// Reading the list: the first time, or the second.
    Listing {
        second: bool,
        page: u32,
    },
    /// Reading the albums of one listing.
    Albums,
    /// Asking the server whether it still answers after an album failed.
    Pinging,
    /// Handing over a batch; `last` when the walk ends after it.
    Delivering {
        last: bool,
    },
    Done,
}

/// A walk in progress.
#[derive(Debug, Clone)]
pub struct Walk {
    page_size: u32,
    max_pages: u32,
    batch_size: u64,
    retry_ms: Vec<u32>,
    stage: Stage,
    /// The listing being read. An album listed twice is read once: the
    /// second time it is already walked.
    reading: Vec<String>,
    /// Albums whose songs are being read, the next one's place, and whether
    /// they are the second listing's.
    queue: Vec<String>,
    next: usize,
    queue_is_second: bool,
    current: Option<String>,
    attempt: usize,
    listed: HashSet<String>,
    walked: HashSet<String>,
    pending_tracks: u64,
    summary: Summary,
}

impl Walk {
    /// A walk reading `page_size` albums a page, at most `max_pages` pages,
    /// handing over tracks in batches of about `batch_size`, retrying a
    /// transient failure after each of `retry_ms`.
    pub fn new(page_size: u32, max_pages: u32, batch_size: u64, retry_ms: Vec<u32>) -> Self {
        Walk {
            page_size,
            max_pages,
            batch_size,
            retry_ms,
            stage: Stage::Listing {
                second: false,
                page: 0,
            },
            reading: Vec::new(),
            queue: Vec::new(),
            next: 0,
            queue_is_second: false,
            current: None,
            attempt: 0,
            listed: HashSet::new(),
            walked: HashSet::new(),
            pending_tracks: 0,
            summary: Summary {
                listing_confirmed: true,
                ..Summary::default()
            },
        }
    }

    /// The first request.
    pub fn start(&mut self) -> Step {
        self.list_page(0, None)
    }

    /// A page of the list came back: its album ids, and how many entries it
    /// had, those too broken to map included.
    pub fn page_read(&mut self, album_ids: Vec<String>, entry_count: u64) -> Step {
        let Stage::Listing { second, page } = self.stage else {
            return self.misuse();
        };
        self.attempt = 0;
        self.reading.extend(album_ids);
        if entry_count < u64::from(self.page_size) {
            return self.listed(second, false);
        }
        self.list_page(page + 1, None)
    }

    /// The album being read came back with `song_count` songs, which Dart
    /// keeps for the next batch.
    pub fn album_read(&mut self, song_count: u64) -> Step {
        if self.stage != Stage::Albums {
            return self.misuse();
        }
        self.attempt = 0;
        self.pending_tracks += song_count;
        if self.pending_tracks >= self.batch_size {
            self.stage = Stage::Delivering { last: false };
            return Step::DeliverBatch;
        }
        self.next_album()
    }

    /// The ping after a failed album came back: the album is the problem.
    pub fn pinged(&mut self) -> Step {
        if self.stage != Stage::Pinging {
            return self.misuse();
        }
        self.attempt = 0;
        self.summary.failed_album_count += 1;
        self.stage = Stage::Albums;
        self.next_album()
    }

    /// The batch was handed over; `keep_going` false when the sync stopped
    /// the walk.
    pub fn batch_delivered(&mut self, keep_going: bool) -> Step {
        let Stage::Delivering { last } = self.stage else {
            return self.misuse();
        };
        if !keep_going {
            self.summary.stopped = true;
            return self.done();
        }
        self.summary.track_count += self.pending_tracks;
        self.pending_tracks = 0;
        if last {
            return self.done();
        }
        self.stage = Stage::Albums;
        self.next_album()
    }

    /// The last request failed with `kind`.
    pub fn failed(&mut self, kind: ErrorKind) -> Step {
        match self.stage.clone() {
            Stage::Listing { second, page } => {
                if let Some(wait) = self.retry(kind, false) {
                    return self.list_page(page, Some(wait));
                }
                if !second || !kind.is_transient() {
                    return self.fail(Step::FailWithLast);
                }
                // A server that only dropped out leaves what was read kept;
                // the walk just can't vouch for having seen every album.
                self.summary.listing_confirmed = false;
                self.finish()
            }
            Stage::Albums => {
                if let Some(wait) = self.retry(kind, true) {
                    let id = self.current.clone().unwrap_or_default();
                    return Step::ReadAlbum {
                        id,
                        wait_ms: Some(wait),
                    };
                }
                if kind == ErrorKind::StreamUnavailable {
                    self.attempt = 0;
                    self.summary.missing_album_count += 1;
                    return self.next_album();
                }
                if !kind.may_be_this_album() {
                    return self.fail(Step::FailWithLast);
                }
                self.attempt = 0;
                self.stage = Stage::Pinging;
                Step::Ping { wait_ms: None }
            }
            Stage::Pinging => {
                if let Some(wait) = self.retry(kind, false) {
                    return Step::Ping {
                        wait_ms: Some(wait),
                    };
                }
                // The ping found what the user has to fix: that is what they
                // hear about. A server that doesn't answer either ends the
                // walk with the album's failure, retried later.
                if kind.is_transient() {
                    self.fail(Step::FailWithAlbum)
                } else {
                    self.fail(Step::FailWithLast)
                }
            }
            Stage::Delivering { .. } | Stage::Done => self.misuse(),
        }
    }

    /// The wait before the next attempt of the current request, if a
    /// transient failure gets another.
    fn retry(&mut self, kind: ErrorKind, album: bool) -> Option<u32> {
        let budget =
            if album && self.summary.failed_album_count >= u64::from(ALBUM_FAILURES_RETRIED) {
                0
            } else {
                self.retry_ms.len()
            };
        if !kind.is_transient() || self.attempt >= budget {
            return None;
        }
        let wait = self.retry_ms.get(self.attempt).copied();
        self.attempt += 1;
        wait
    }

    fn list_page(&mut self, page: u32, wait_ms: Option<u32>) -> Step {
        let second = matches!(self.stage, Stage::Listing { second: true, .. });
        if page >= self.max_pages {
            // The cap, with a full last page: there may be more.
            return self.listed(second, true);
        }
        self.stage = Stage::Listing { second, page };
        Step::ListPage {
            offset: u64::from(page) * u64::from(self.page_size),
            size: self.page_size,
            wait_ms,
        }
    }

    /// A reading of the list is over; `truncated` when it hit the cap.
    fn listed(&mut self, second: bool, truncated: bool) -> Step {
        let ids = std::mem::take(&mut self.reading);
        self.listed.extend(ids.iter().cloned());
        self.summary.album_count = self.listed.len() as u64;
        if second {
            if truncated {
                self.summary.listing_confirmed = false;
            }
        } else {
            self.summary.truncated = truncated;
        }
        self.queue = ids;
        self.next = 0;
        self.queue_is_second = second;
        self.stage = Stage::Albums;
        self.next_album()
    }

    /// The next album of the queue not read yet, or what follows the queue.
    fn next_album(&mut self) -> Step {
        while let Some(id) = self.queue.get(self.next).cloned() {
            self.next += 1;
            if self.walked.insert(id.clone()) {
                self.current = Some(id.clone());
                return Step::ReadAlbum { id, wait_ms: None };
            }
        }
        self.current = None;
        if !self.queue_is_second && !self.summary.truncated {
            // A truncated list would only hit the page cap again.
            self.stage = Stage::Listing {
                second: true,
                page: 0,
            };
            return self.list_page(0, None);
        }
        self.finish()
    }

    /// Hands over what is left, then ends.
    fn finish(&mut self) -> Step {
        if self.pending_tracks > 0 {
            self.stage = Stage::Delivering { last: true };
            return Step::DeliverBatch;
        }
        self.done()
    }

    fn done(&mut self) -> Step {
        self.stage = Stage::Done;
        Step::Done(self.summary)
    }

    fn fail(&mut self, step: Step) -> Step {
        self.stage = Stage::Done;
        step
    }

    /// Told something that doesn't answer what it asked: ends the walk on
    /// the last error rather than guess.
    fn misuse(&mut self) -> Step {
        self.fail(Step::FailWithLast)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn list(offset: u64, wait_ms: Option<u32>) -> Step {
        Step::ListPage {
            offset,
            size: 2,
            wait_ms,
        }
    }

    fn album(id: &str, wait_ms: Option<u32>) -> Step {
        Step::ReadAlbum {
            id: id.to_string(),
            wait_ms,
        }
    }

    fn ids(names: &[&str]) -> Vec<String> {
        names.iter().map(|s| s.to_string()).collect()
    }

    /// A walk over `a, b` (one page of two, then an empty one), read once
    /// and listed again.
    fn listed_ab(walk: &mut Walk) {
        assert_eq!(walk.start(), list(0, None));
        assert_eq!(walk.page_read(ids(&["a", "b"]), 2), list(2, None));
        assert_eq!(walk.page_read(Vec::new(), 0), album("a", None));
    }

    #[test]
    fn a_transient_failure_is_retried_after_each_wait_then_ends_the_walk() {
        let mut walk = Walk::new(2, 10, 100, vec![2000, 5000]);
        assert_eq!(walk.start(), list(0, None));
        assert_eq!(walk.failed(ErrorKind::NotReachable), list(0, Some(2000)));
        assert_eq!(walk.failed(ErrorKind::ServerError), list(0, Some(5000)));
        assert_eq!(walk.failed(ErrorKind::NotReachable), Step::FailWithLast);
    }

    /// Albums that were listed but not read yet are no part of a library.
    #[test]
    fn a_later_page_that_keeps_failing_ends_the_walk_before_any_album() {
        let mut walk = Walk::new(2, 10, 100, vec![2000, 5000]);
        assert_eq!(walk.start(), list(0, None));
        assert_eq!(walk.page_read(ids(&["a", "b"]), 2), list(2, None));
        assert_eq!(walk.failed(ErrorKind::ServerError), list(2, Some(2000)));
        assert_eq!(walk.failed(ErrorKind::ServerError), list(2, Some(5000)));
        assert_eq!(walk.failed(ErrorKind::ServerError), Step::FailWithLast);
    }

    #[test]
    fn credentials_end_the_walk_at_once() {
        let mut walk = Walk::new(2, 10, 100, vec![0, 0]);
        listed_ab(&mut walk);
        assert_eq!(walk.failed(ErrorKind::Unauthorized), Step::FailWithLast);
    }

    #[test]
    fn an_album_that_keeps_failing_is_put_to_the_server() {
        let mut walk = Walk::new(2, 10, 100, vec![0]);
        listed_ab(&mut walk);
        assert_eq!(walk.failed(ErrorKind::ServerError), album("a", Some(0)));
        assert_eq!(
            walk.failed(ErrorKind::ServerError),
            Step::Ping { wait_ms: None }
        );
        // The server answers: the album is the problem, the walk goes on.
        assert_eq!(walk.pinged(), album("b", None));
        assert_eq!(walk.album_read(0), list(0, None));
        assert_eq!(walk.page_read(ids(&["a", "b"]), 2), list(2, None));
        match walk.page_read(Vec::new(), 0) {
            Step::Done(s) => {
                assert_eq!(s.failed_album_count, 1);
                assert!(!s.is_complete() && !s.worth_resuming());
            }
            other => panic!("{other:?}"),
        }
    }

    #[test]
    fn a_server_that_stops_answering_ends_the_walk_with_the_album_failure() {
        let mut walk = Walk::new(2, 10, 100, Vec::new());
        listed_ab(&mut walk);
        assert_eq!(
            walk.failed(ErrorKind::NotSubsonic),
            Step::Ping { wait_ms: None }
        );
        assert_eq!(walk.failed(ErrorKind::NotReachable), Step::FailWithAlbum);

        let mut walk = Walk::new(2, 10, 100, Vec::new());
        listed_ab(&mut walk);
        assert_eq!(
            walk.failed(ErrorKind::NotSubsonic),
            Step::Ping { wait_ms: None }
        );
        assert_eq!(walk.failed(ErrorKind::Unauthorized), Step::FailWithLast);
    }

    #[test]
    fn after_three_failed_albums_the_rest_get_one_attempt() {
        let mut walk = Walk::new(2, 10, 100, vec![0]);
        assert_eq!(walk.start(), list(0, None));
        assert_eq!(walk.page_read(ids(&["a", "b"]), 2), list(2, None));
        assert_eq!(walk.page_read(ids(&["c", "d"]), 2), list(4, None));
        assert_eq!(walk.page_read(Vec::new(), 0), album("a", None));
        for (failing, next) in [("a", "b"), ("b", "c"), ("c", "d")] {
            assert_eq!(walk.failed(ErrorKind::ServerError), album(failing, Some(0)));
            assert_eq!(
                walk.failed(ErrorKind::ServerError),
                Step::Ping { wait_ms: None }
            );
            assert_eq!(walk.pinged(), album(next, None));
        }
        // Three have failed: "d" gets no retry.
        assert_eq!(
            walk.failed(ErrorKind::ServerError),
            Step::Ping { wait_ms: None }
        );
    }

    #[test]
    fn the_second_listing_finds_an_album_the_first_missed() {
        let mut walk = Walk::new(2, 10, 100, Vec::new());
        listed_ab(&mut walk);
        assert_eq!(walk.album_read(1), album("b", None));
        assert_eq!(walk.failed(ErrorKind::StreamUnavailable), list(0, None));
        assert_eq!(walk.page_read(ids(&["a", "c"]), 2), list(2, None));
        assert_eq!(walk.page_read(Vec::new(), 0), album("c", None));
        assert_eq!(walk.album_read(2), Step::DeliverBatch);
        match walk.batch_delivered(true) {
            Step::Done(s) => {
                assert_eq!(
                    (s.album_count, s.missing_album_count, s.track_count),
                    (3, 1, 3)
                );
                assert!(!s.is_complete(), "one album in three missing");
                assert!(s.worth_resuming());
            }
            other => panic!("{other:?}"),
        }
    }

    #[test]
    fn a_truncated_list_is_not_read_again() {
        let mut walk = Walk::new(2, 1, 100, Vec::new());
        assert_eq!(walk.start(), list(0, None));
        assert_eq!(walk.page_read(ids(&["a", "b"]), 2), album("a", None));
        assert_eq!(walk.album_read(0), album("b", None));
        match walk.album_read(0) {
            Step::Done(s) => assert!(s.truncated && !s.worth_resuming()),
            other => panic!("{other:?}"),
        }
    }

    #[test]
    fn a_second_listing_cut_off_by_the_cap_is_not_confirmed() {
        let mut walk = Walk::new(2, 1, 100, Vec::new());
        assert_eq!(walk.start(), list(0, None));
        // One album: the first reading ends short of the cap.
        assert_eq!(walk.page_read(ids(&["a"]), 1), album("a", None));
        assert_eq!(walk.album_read(0), list(0, None));
        // A second album appeared: the page is full, and it is the last one.
        assert_eq!(walk.page_read(ids(&["a", "b"]), 2), album("b", None));
        match walk.album_read(0) {
            Step::Done(s) => {
                assert!(!s.truncated && !s.listing_confirmed);
                assert_eq!(s.album_count, 2);
            }
            other => panic!("{other:?}"),
        }
    }

    #[test]
    fn an_album_listed_twice_is_read_once() {
        let mut walk = Walk::new(2, 10, 100, Vec::new());
        assert_eq!(walk.start(), list(0, None));
        assert_eq!(walk.page_read(ids(&["a", "b"]), 2), list(2, None));
        assert_eq!(walk.page_read(ids(&["b"]), 1), album("a", None));
        assert_eq!(walk.album_read(0), album("b", None));
        assert_eq!(walk.album_read(0), list(0, None));
    }

    #[test]
    fn the_sync_can_stop_the_walk_at_a_batch() {
        let mut walk = Walk::new(2, 10, 2, Vec::new());
        listed_ab(&mut walk);
        assert_eq!(walk.album_read(3), Step::DeliverBatch);
        match walk.batch_delivered(false) {
            Step::Done(s) => assert!(s.stopped && s.track_count == 0),
            other => panic!("{other:?}"),
        }
    }

    #[test]
    fn a_dropped_second_listing_keeps_what_was_read() {
        let mut walk = Walk::new(2, 10, 100, Vec::new());
        listed_ab(&mut walk);
        assert_eq!(walk.album_read(1), album("b", None));
        assert_eq!(walk.album_read(1), list(0, None));
        assert_eq!(walk.failed(ErrorKind::NotReachable), Step::DeliverBatch);
        match walk.batch_delivered(true) {
            Step::Done(s) => assert!(!s.listing_confirmed && s.worth_resuming()),
            other => panic!("{other:?}"),
        }
    }
}
