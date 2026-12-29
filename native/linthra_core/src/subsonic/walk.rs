//! The library walk a Subsonic sync runs, as a state machine: it says which
//! requests to make next, and is told what came back. Dart makes them
//! (`SubsonicMusicSource.walkTracks`), so the same walk runs over whichever
//! transport a platform uses, and its tests drive it with a scripted server.
//!
//! [Walk::next] hands out one step at a time, and says [Step::Wait] when there
//! is nothing more to do before one of the requests under way comes back. The
//! album list is read first, page by page, de-duplicated by id, up to a cap.
//! The albums are then read, several at once where that is faster:
//!
//!  * how long a page is and how many albums are read together follows how
//!    long the server takes to answer ([crate::sync_pace]); while a song
//!    streams, one request is out at a time;
//!  * a transient failure (unreachable, a server error) is retried after a
//!    wait, twice for an album (not at all once [ALBUM_FAILURES_RETRIED]
//!    albums have failed), and longer for the list;
//!  * "not found" means the album was removed while the walk ran: counted as
//!    missing and skipped;
//!  * a failure that outlasts the retries and may be about that album alone
//!    is put to the server with a ping, as patiently as the list. When it
//!    answers, the album is asked for again. One that still fails while the
//!    server answers at once is the problem itself: counted as failed and
//!    skipped. When the ping gets no answer the walk ends with the album's
//!    error. A ping that fails some other way ends it with the ping's;
//!  * anything else (credentials, a blocked or untrusted connection, a bad
//!    address) ends the walk with that error.
//!
//! Once every album has been read, the list is read again, and an album only
//! that reading has is read too: between two pages of the first reading, an
//! album deleted or renamed earlier in the list shifts the others, and one
//! at the page boundary is never listed.
//!
//! Tracks are handed over in batches of whole albums: when enough have come,
//! when the last batch was [BATCH_EVERY_MS] ago, and when the walk ends,
//! however it ends. The sync can stop the walk at any batch. With each comes
//! how far the first listing was read without a gap, so a walk that was cut
//! off can go on from there, as long as the server lists the same.

use std::collections::{BTreeMap, HashSet};

use crate::sync_pace::{PageSize, Patience, Together, BATCH_EVERY_MS};

/// How many albums may fail (each after its retries) before the rest get a
/// single attempt each: a server that fails several albums while answering
/// pings isn't having a blip.
pub const ALBUM_FAILURES_RETRIED: u32 = 3;

/// How often an album is retried before the server is asked how it is.
const ALBUM_RETRIES: usize = 2;

/// How often a server that comes and goes gets another try at one album.
const MOST_PINGS: u32 = 4;

/// How many albums the first page asks for.
const FIRST_PAGE: u32 = 200;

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
    /// Nothing until a request under way comes back.
    Wait,
    /// Hand the tracks read so far to the sync ([Walk::reached]).
    DeliverBatch,
    /// End the walk with the error this album failed with, or without one, the
    /// last page of the list or ping.
    Fail { album: Option<String> },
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
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum Stage {
    /// Reading the list: the first time, or the second.
    Listing {
        second: bool,
        offset: u64,
    },
    /// Reading the albums of one listing.
    Albums,
    Over,
}

/// A request that is out, or about to be sent.
#[derive(Debug, Clone, Default)]
struct Ask {
    out: bool,
    retry: usize,
    wait_ms: Option<u32>,
}

impl Ask {
    fn send(&mut self) -> Option<u32> {
        self.out = true;
        self.wait_ms.take()
    }

    fn again(&mut self, wait_ms: Option<u32>) {
        self.out = false;
        self.retry += 1;
        self.wait_ms = wait_ms;
    }
}

/// An album being read.
#[derive(Debug, Clone)]
struct Read {
    id: String,
    /// Its place in the listing.
    place: usize,
    ask: Ask,
    /// How often the server was found answering after this album failed.
    pings: u32,
}

/// A walk in progress.
#[derive(Debug, Clone)]
pub struct Walk {
    most_albums: u64,
    batch_size: u64,
    page_size: PageSize,
    together: Together,
    patience: Patience,
    stage: Stage,
    /// The request for a page of the list, and how many albums it asked for.
    page: Ask,
    page_asked: u32,
    /// The listing being read. An album listed twice is read once: the
    /// second time it is already walked.
    reading: Vec<String>,
    /// Albums whose songs are being read, the next one's place, and whether
    /// they are the second listing's.
    queue: Vec<String>,
    next: usize,
    queue_is_second: bool,
    /// How many albums of the first listing are read, all in a row, how many
    /// songs those had, and the songs of those read past a gap.
    reached: (usize, u64),
    ahead: BTreeMap<usize, u64>,
    reads: Vec<Read>,
    /// Albums that failed and may be to blame for it, and the ping that
    /// tells, for the first of them.
    doubts: Vec<Read>,
    ping: Ask,
    listed: HashSet<String>,
    walked: HashSet<String>,
    pending_tracks: u64,
    delivering: bool,
    /// When the last batch was handed over.
    delivered_at: Option<u64>,
    /// How the walk ends, once what was read is handed over.
    ending: Option<Step>,
    summary: Summary,
}

impl Walk {
    /// A walk reading at most `page_size` albums a page and `max_pages` such
    /// pages, handing over tracks in batches of about `batch_size`, retrying
    /// a transient failure after each of `retry_ms`: only the first
    /// `unanswered_retries` of them while the server hasn't answered at all.
    pub fn new(
        page_size: u32,
        max_pages: u32,
        batch_size: u64,
        retry_ms: Vec<u32>,
        unanswered_retries: u32,
    ) -> Self {
        Walk {
            most_albums: u64::from(page_size) * u64::from(max_pages),
            batch_size,
            page_size: PageSize::new(FIRST_PAGE, page_size),
            together: Together::default(),
            patience: Patience::new(retry_ms, unanswered_retries),
            stage: Stage::Listing {
                second: false,
                offset: 0,
            },
            page: Ask::default(),
            page_asked: 0,
            reading: Vec::new(),
            queue: Vec::new(),
            next: 0,
            queue_is_second: false,
            reached: (0, 0),
            ahead: BTreeMap::new(),
            reads: Vec::new(),
            doubts: Vec::new(),
            ping: Ask::default(),
            listed: HashSet::new(),
            walked: HashSet::new(),
            pending_tracks: 0,
            delivering: false,
            delivered_at: None,
            ending: None,
            summary: Summary {
                listing_confirmed: true,
                ..Summary::default()
            },
        }
    }

    /// Leaves out the first `albums` of the listing: an earlier walk read
    /// them, and the server lists what it did then.
    pub fn after(mut self, albums: u64) -> Self {
        self.reached.0 = usize::try_from(albums).unwrap_or(usize::MAX);
        self
    }

    /// How many albums of the first listing are read, all in a row, and how
    /// many songs those had since this walk began. None in the second one: a
    /// walk can't be gone on with from there.
    pub fn reached(&self) -> Option<(u64, u64)> {
        let (albums, songs) = self.reached;
        (!self.queue_is_second).then_some((albums as u64, songs))
    }

    /// The album at `place` needs no more reading.
    fn passed(&mut self, place: usize, songs: u64) {
        if self.queue_is_second {
            return;
        }
        self.ahead.insert(place, songs);
        while let Some(songs) = self.ahead.remove(&self.reached.0) {
            self.reached.0 += 1;
            self.reached.1 += songs;
        }
    }

    /// The next step. `alone` while a song streams: one request at a time.
    /// `now_ms` is on a clock that never goes back.
    pub fn next(&mut self, alone: bool, now_ms: u64) -> Step {
        if self.stage == Stage::Over || self.delivering {
            // Asked again after the end, or before the batch was taken.
            return self.over(Step::Fail { album: None });
        }
        let delivered_at = *self.delivered_at.get_or_insert(now_ms);
        let due = self.pending_tracks >= self.batch_size
            || self.ending.is_some()
            || now_ms.saturating_sub(delivered_at) >= BATCH_EVERY_MS;
        if due && self.pending_tracks > 0 {
            self.delivering = true;
            return Step::DeliverBatch;
        }
        if let Some(end) = self.ending.take() {
            return self.over(end);
        }
        let most = if alone { 1 } else { self.together.now() };
        if self.out() >= most as usize {
            return Step::Wait;
        }
        if !self.doubts.is_empty() {
            if self.ping.out {
                return Step::Wait;
            }
            return Step::Ping {
                wait_ms: self.ping.send(),
            };
        }
        // The one that failed most goes first: when the connection is down
        // that settles it soonest, instead of every album waiting in turn.
        let again = self.reads.iter_mut().filter(|r| !r.ask.out);
        if let Some(read) = again.max_by_key(|r| r.ask.retry) {
            return Step::ReadAlbum {
                id: read.id.clone(),
                wait_ms: read.ask.send(),
            };
        }
        match self.stage {
            Stage::Listing { second, offset } => self.list(second, offset, now_ms, alone),
            _ => self.next_album(now_ms, alone),
        }
    }

    fn out(&self) -> usize {
        let reads = self.reads.iter().filter(|r| r.ask.out).count();
        reads + usize::from(self.ping.out) + usize::from(self.page.out)
    }

    fn list(&mut self, second: bool, offset: u64, now_ms: u64, alone: bool) -> Step {
        if self.page.out {
            return Step::Wait;
        }
        if offset >= self.most_albums {
            // The cap, with a full last page: there may be more.
            self.list_read(second, true);
            return self.next(alone, now_ms);
        }
        let room = u32::try_from(self.most_albums - offset).unwrap_or(u32::MAX);
        self.page_asked = self.page_size.now().min(room);
        Step::ListPage {
            offset,
            size: self.page_asked,
            wait_ms: self.page.send(),
        }
    }

    /// The next album of the queue not read yet, or what follows the queue.
    fn next_album(&mut self, now_ms: u64, alone: bool) -> Step {
        while let Some(id) = self.queue.get(self.next).cloned() {
            let place = self.next;
            self.next += 1;
            if self.walked.insert(id.clone()) {
                let mut ask = Ask::default();
                let wait_ms = ask.send();
                self.reads.push(Read {
                    id: id.clone(),
                    place,
                    ask,
                    pings: 0,
                });
                return Step::ReadAlbum { id, wait_ms };
            }
            self.passed(place, 0);
        }
        if !self.reads.is_empty() {
            return Step::Wait;
        }
        if !self.queue_is_second && !self.summary.truncated {
            // A truncated list would only hit the cap again.
            self.stage = Stage::Listing {
                second: true,
                offset: 0,
            };
        } else {
            self.finish();
        }
        self.next(alone, now_ms)
    }

    /// A page of the list came back after `took_ms`: its album ids, and how
    /// many entries it had, those too broken to map included.
    pub fn page_read(&mut self, album_ids: Vec<String>, entry_count: u64, took_ms: u32) {
        let Stage::Listing { second, offset } = self.stage else {
            return self.misuse();
        };
        self.page = Ask::default();
        self.patience.answered();
        self.page_size.read(took_ms);
        self.reading.extend(album_ids);
        if entry_count < u64::from(self.page_asked) {
            self.list_read(second, false);
        } else {
            self.stage = Stage::Listing {
                second,
                offset: offset + u64::from(self.page_asked),
            };
        }
    }

    /// Album `id` came back after `took_ms` with `song_count` songs, which
    /// Dart keeps for the next batch.
    pub fn album_read(&mut self, id: &str, song_count: u64, took_ms: u32) {
        let Some(read) = self.take(id) else {
            return self.misuse();
        };
        self.passed(read.place, song_count);
        self.together.read(took_ms);
        self.pending_tracks += song_count;
    }

    /// The server answered the ping.
    pub fn pinged(&mut self) {
        if self.doubts.is_empty() || !self.ping.out {
            return self.misuse();
        }
        let at_once = std::mem::take(&mut self.ping).retry == 0;
        let mut read = self.doubts.remove(0);
        read.pings += 1;
        let blamed = if self.past_retrying() { 1 } else { 2 };
        if (at_once && read.pings >= blamed) || read.pings >= MOST_PINGS {
            self.summary.failed_album_count += 1;
            return;
        }
        read.ask = Ask::default();
        self.reads.push(read);
    }

    /// The batch was handed over; `keep_going` false when the sync stopped
    /// the walk.
    pub fn batch_delivered(&mut self, keep_going: bool) {
        if !std::mem::take(&mut self.delivering) {
            return self.misuse();
        }
        self.delivered_at = None;
        if !keep_going {
            return self.stop();
        }
        self.summary.track_count += self.pending_tracks;
        self.pending_tracks = 0;
    }

    /// The sync is over before the walk is: nothing more is handed over.
    pub fn stop(&mut self) {
        self.summary.stopped = true;
        self.pending_tracks = 0;
        self.ending = Some(Step::Done(self.summary));
    }

    /// Album `album` failed with `kind`, or without one, the page of the list
    /// or the ping that was out.
    pub fn failed(&mut self, album: Option<&str>, kind: ErrorKind) {
        match album {
            Some(id) => self.album_failed(id, kind),
            None if self.ping.out => self.ping_failed(kind),
            None => self.page_failed(kind),
        }
    }

    fn page_failed(&mut self, kind: ErrorKind) {
        let Stage::Listing { second, .. } = self.stage else {
            return self.misuse();
        };
        if kind.is_transient() {
            self.page_size.lost();
            if let Some(wait) = self.patience.wait(self.page.retry) {
                return self.page.again(Some(wait));
            }
            if second {
                // A server that only dropped out leaves what was read kept;
                // the walk just can't vouch for having seen every album.
                self.summary.listing_confirmed = false;
                return self.finish();
            }
        }
        self.end(Step::Fail { album: None });
    }

    fn album_failed(&mut self, id: &str, kind: ErrorKind) {
        let Some(mut read) = self.take(id) else {
            return self.misuse();
        };
        if kind.is_transient() {
            self.together.lost();
            let retries = if read.pings > 0 || self.past_retrying() {
                0
            } else {
                ALBUM_RETRIES
            };
            if read.ask.retry < retries {
                if let Some(wait) = self.patience.wait(read.ask.retry) {
                    read.ask.again(Some(wait));
                    return self.reads.push(read);
                }
            }
        }
        if kind == ErrorKind::StreamUnavailable {
            self.summary.missing_album_count += 1;
            self.passed(read.place, 0);
        } else if kind.may_be_this_album() {
            self.doubts.push(read);
        } else {
            self.end(Step::Fail {
                album: Some(read.id),
            });
        }
    }

    fn ping_failed(&mut self, kind: ErrorKind) {
        if kind.is_transient() {
            if let Some(wait) = self.patience.wait(self.ping.retry) {
                return self.ping.again(Some(wait));
            }
        }
        // The ping found what the user has to fix: that is what they hear
        // about. A server that doesn't answer either ends the walk with the
        // album's failure, retried later.
        self.end(match self.doubts.first() {
            Some(read) if kind.is_transient() => Step::Fail {
                album: Some(read.id.clone()),
            },
            _ => Step::Fail { album: None },
        });
    }

    fn past_retrying(&self) -> bool {
        self.summary.failed_album_count >= u64::from(ALBUM_FAILURES_RETRIED)
    }

    /// The album `id`, whose request is no longer out.
    fn take(&mut self, id: &str) -> Option<Read> {
        let at = self.reads.iter().position(|r| r.ask.out && r.id == id)?;
        Some(self.reads.remove(at))
    }

    /// A reading of the list is over; `truncated` when it hit the cap.
    fn list_read(&mut self, second: bool, truncated: bool) {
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
        if !second {
            self.next = self.reached.0.min(self.queue.len());
            self.walked.extend(self.queue[..self.next].iter().cloned());
        }
        self.queue_is_second = second;
        self.stage = Stage::Albums;
    }

    /// Ends the walk once what was read is handed over. The first reason
    /// stands: what else fails until then doesn't replace it.
    fn end(&mut self, step: Step) {
        self.ending.get_or_insert(step);
    }

    fn finish(&mut self) {
        // What is still to be handed over is counted by then.
        let track_count = self.summary.track_count + self.pending_tracks;
        self.end(Step::Done(Summary {
            track_count,
            ..self.summary
        }));
    }

    fn over(&mut self, step: Step) -> Step {
        self.stage = Stage::Over;
        step
    }

    /// Told something that doesn't answer what it asked: ends the walk on
    /// the last error rather than guess.
    fn misuse(&mut self) {
        self.end(Step::Fail { album: None });
    }
}

#[cfg(test)]
#[path = "walk_test.rs"]
mod tests;
