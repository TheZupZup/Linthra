//! How playback remembers that a server can't be reached
//! (lib/core/services/provider_reachability.dart and
//! reachability_aware_playable_uri_resolver.dart ask these).
//!
//! A server found unreachable is remembered for a few seconds, so the next
//! tracks of an album fall straight to a cached copy or another provider
//! instead of each waiting out a connect timeout. Dart still makes the
//! requests, waits and words the failures; what is remembered, for how
//! long, and which attempt's answer counts are decided here.

use std::collections::HashMap;

/// `ReachabilityStatus`, in the Dart enum's order.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Status {
    Reachable,
    NetworkUnavailable,
    ServerUnreachable,
    AuthFailure,
    Timeout,
}

impl Status {
    /// A server-level outage, the only kind worth remembering: the device
    /// being offline is judged fresh on every attempt, and a rejected
    /// session must let a new sign-in through at once.
    pub fn is_server_outage(self) -> bool {
        matches!(self, Status::ServerUnreachable | Status::Timeout)
    }
}

/// `PlaybackResolutionErrorKind`, in the Dart enum's order.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ErrorKind {
    NotSignedIn,
    SessionExpired,
    ServerUnreachable,
    InvalidStream,
    ServerReturnedWebPage,
    StreamUnavailable,
    LocalFileMissing,
    MediaUnsupported,
    PlaybackEngineUnavailable,
}

/// What a track's failure says about its server, or nothing when it is about the track (or no server was asked).
pub fn status_for_error(kind: ErrorKind) -> Option<Status> {
    match kind {
        ErrorKind::ServerUnreachable => Some(Status::ServerUnreachable),
        ErrorKind::SessionExpired => Some(Status::AuthFailure),
        ErrorKind::NotSignedIn
        | ErrorKind::InvalidStream
        | ErrorKind::ServerReturnedWebPage
        | ErrorKind::StreamUnavailable
        | ErrorKind::LocalFileMissing
        | ErrorKind::MediaUnsupported
        | ErrorKind::PlaybackEngineUnavailable => None,
    }
}

/// The remembered status per provider key, each for `ttl` microseconds.
#[derive(Debug)]
pub struct Memory {
    ttl: i64,
    entries: HashMap<String, (Status, i64)>,
}

impl Memory {
    pub fn new(ttl_micros: i64) -> Self {
        Memory {
            ttl: ttl_micros,
            entries: HashMap::new(),
        }
    }

    /// What is remembered for `key` at `now`. An entry that has aged out is
    /// dropped, so the map can't grow without bound.
    pub fn status_of(&mut self, key: &str, now: i64) -> Option<Status> {
        let (status, at) = *self.entries.get(key)?;
        if now.saturating_sub(at) >= self.ttl {
            self.entries.remove(key);
            return None;
        }
        Some(status)
    }

    /// Remembers `status` for `key` from `now`, replacing what was there: a
    /// server that answers again is trusted at once.
    pub fn record(&mut self, key: &str, status: Status, now: i64) {
        self.entries.insert(key.to_owned(), (status, now));
    }

    pub fn forget(&mut self, key: &str) {
        self.entries.remove(key);
    }

    pub fn clear(&mut self) {
        self.entries.clear();
    }
}

/// Numbers one resolver's attempts, and keeps, per key, the newest attempt
/// whose answer was taken in. Attempts finish out of order: a request stuck
/// on a network that has since gone times out long after a newer one got
/// through, and its "unreachable" is older news than that answer.
#[derive(Debug, Default)]
pub struct Ledger {
    attempts: i64,
    newest: HashMap<String, i64>,
}

impl Ledger {
    /// The next attempt's number.
    pub fn start(&mut self) -> i64 {
        self.attempts += 1;
        self.attempts
    }

    /// Whether `attempt` is news for `key` (no later attempt was taken in
    /// yet), marking it as the newest when it is.
    pub fn take_in(&mut self, key: &str, attempt: i64) -> bool {
        if self.newest.get(key).is_some_and(|&n| n > attempt) {
            return false;
        }
        self.newest.insert(key.to_owned(), attempt);
        true
    }
}

/// How one attempt ended.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Outcome {
    /// The provider resolved the track.
    Resolved,
    /// The device had no network, so nothing was asked.
    Offline,
    /// The provider failed with this kind.
    Failed(ErrorKind),
}

/// What to do with an attempt's answer.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct Verdict {
    /// What to remember for the key.
    pub record: Option<Status>,
    /// What to tell the observer (the library's source state).
    pub observe: Option<Status>,
}

impl Ledger {
    /// What `attempt`'s answer for `key` changes, given whether an outage
    /// is remembered for it already.
    ///
    /// Only an outcome that says something about the server is taken in, so
    /// a newer attempt that failed on its track (a file the backend can't
    /// decode) doesn't hide an older one's outage. An answer older than one
    /// already taken in changes nothing.
    ///
    /// An outage already remembered keeps the moment it was first seen: no
    /// new attempt gets through while it is, so this one was already under
    /// way, and the player's own retry waits exactly the memory's length from
    /// the failure it saw. Pushed back, that retry would be answered from
    /// memory. Being offline is told but never remembered.
    pub fn settle(
        &mut self,
        key: &str,
        attempt: i64,
        outcome: Outcome,
        remembers_outage: bool,
    ) -> Verdict {
        let status = match outcome {
            Outcome::Resolved => Status::Reachable,
            Outcome::Offline => Status::NetworkUnavailable,
            Outcome::Failed(kind) => match status_for_error(kind) {
                Some(status) => status,
                None => return Verdict::default(),
            },
        };
        if !self.take_in(key, attempt) {
            return Verdict::default();
        }
        let remembered = match outcome {
            Outcome::Offline => false,
            _ => !(status.is_server_outage() && remembers_outage),
        };
        Verdict {
            record: remembered.then_some(status),
            observe: Some(status),
        }
    }
}

/// A failure that came back faster than this (microseconds) was a refused,
/// cut or reset connection, not a request that ran into its timeout.
pub const QUICK_FAILURE: i64 = 5_000_000;

/// Whether a failure is tried once more after the resolver's short pause:
/// only a server that couldn't be reached and said so quickly, only on a
/// first try, and only when the resolver has a pause set. A timeout is not
/// retried, since a second one only doubles the wait.
pub fn retries_quickly(kind: ErrorKind, elapsed: i64, may_retry: bool, has_pause: bool) -> bool {
    may_retry && has_pause && kind == ErrorKind::ServerUnreachable && elapsed < QUICK_FAILURE
}

/// Whether a remembered status stops a new attempt before it starts.
pub fn fails_fast(remembered: Option<Status>) -> bool {
    remembered.is_some_and(Status::is_server_outage)
}

#[cfg(test)]
mod tests {
    use super::*;

    const S: i64 = 1_000_000;

    #[test]
    fn remembers_for_the_ttl_and_then_forgets() {
        let mut memory = Memory::new(10 * S);
        memory.record("jellyfin", Status::ServerUnreachable, 0);
        assert_eq!(
            memory.status_of("jellyfin", 10 * S - 1),
            Some(Status::ServerUnreachable)
        );
        assert_eq!(memory.status_of("jellyfin", 10 * S), None);
        assert!(memory.entries.is_empty());
        // Another provider sharing an id is its own key.
        memory.record("plex", Status::Timeout, 0);
        assert_eq!(memory.status_of("subsonic", 0), None);
    }

    #[test]
    fn a_clock_that_goes_back_keeps_the_entry() {
        let mut memory = Memory::new(10 * S);
        memory.record("plex", Status::Timeout, 50 * S);
        assert_eq!(memory.status_of("plex", 40 * S), Some(Status::Timeout));
    }

    #[test]
    fn a_later_answer_replaces_an_outage() {
        let mut memory = Memory::new(10 * S);
        memory.record("plex", Status::ServerUnreachable, 0);
        memory.record("plex", Status::Reachable, S);
        assert_eq!(memory.status_of("plex", 2 * S), Some(Status::Reachable));
        memory.forget("plex");
        assert_eq!(memory.status_of("plex", 2 * S), None);
        memory.record("a", Status::Timeout, 0);
        memory.clear();
        assert_eq!(memory.status_of("a", 0), None);
    }

    #[test]
    fn an_older_attempt_is_not_news() {
        let mut ledger = Ledger::default();
        let first = ledger.start();
        let second = ledger.start();
        assert!(ledger.take_in("jellyfin", second));
        assert!(!ledger.take_in("jellyfin", first));
        // Keys are independent.
        assert!(ledger.take_in("plex", first));
        // The same attempt twice is still news (the offline path and a
        // failure both settle once each, never twice, but nothing breaks).
        assert!(ledger.take_in("jellyfin", second));
    }

    #[test]
    fn settles_like_the_resolver() {
        let mut l = Ledger::default();
        let a = l.start();
        assert_eq!(
            l.settle("k", a, Outcome::Resolved, true),
            Verdict {
                record: Some(Status::Reachable),
                observe: Some(Status::Reachable)
            }
        );
        let a = l.start();
        assert_eq!(
            l.settle("k", a, Outcome::Offline, false),
            Verdict {
                record: None,
                observe: Some(Status::NetworkUnavailable)
            }
        );
        let unreachable = Outcome::Failed(ErrorKind::ServerUnreachable);
        let a = l.start();
        assert_eq!(
            l.settle("k", a, unreachable, false).record,
            Some(Status::ServerUnreachable)
        );
        // The outage already remembered keeps its first moment.
        let a = l.start();
        assert_eq!(
            l.settle("k", a, unreachable, true),
            Verdict {
                record: None,
                observe: Some(Status::ServerUnreachable)
            }
        );
        // A rejected session is always recorded.
        let a = l.start();
        assert_eq!(
            l.settle("k", a, Outcome::Failed(ErrorKind::SessionExpired), true)
                .record,
            Some(Status::AuthFailure)
        );
    }

    #[test]
    fn a_track_failure_is_not_taken_in() {
        let mut l = Ledger::default();
        let older = l.start();
        let newer = l.start();
        let unsupported = Outcome::Failed(ErrorKind::MediaUnsupported);
        assert_eq!(l.settle("k", newer, unsupported, false), Verdict::default());
        // The newer attempt said nothing about the server, so the older
        // one's outage is still news.
        assert_eq!(
            l.settle(
                "k",
                older,
                Outcome::Failed(ErrorKind::ServerUnreachable),
                false
            )
            .record,
            Some(Status::ServerUnreachable)
        );
        // And once the newer one is taken in, the older one is not.
        let newest = l.start();
        l.settle("k", newest, Outcome::Resolved, false);
        assert_eq!(
            l.settle("k", newer, Outcome::Resolved, false),
            Verdict::default()
        );
    }

    #[test]
    fn only_a_server_failure_says_anything_about_the_server() {
        use ErrorKind::*;
        assert_eq!(
            status_for_error(ServerUnreachable),
            Some(Status::ServerUnreachable)
        );
        // Not an outage: signing in again has to work right away.
        assert_eq!(status_for_error(SessionExpired), Some(Status::AuthFailure));
        // These are about the track, or no server was asked. Taking them for
        // an outage would skip good copies of the next one.
        for kind in [
            NotSignedIn,
            InvalidStream,
            ServerReturnedWebPage,
            StreamUnavailable,
            LocalFileMissing,
            MediaUnsupported,
            PlaybackEngineUnavailable,
        ] {
            assert_eq!(status_for_error(kind), None, "{kind:?}");
        }
    }

    #[test]
    fn retries_only_a_quick_unreachable_once() {
        let kind = ErrorKind::ServerUnreachable;
        assert!(retries_quickly(kind, QUICK_FAILURE - 1, true, true));
        assert!(!retries_quickly(kind, QUICK_FAILURE, true, true));
        assert!(!retries_quickly(kind, 0, false, true));
        assert!(!retries_quickly(kind, 0, true, false));
        assert!(!retries_quickly(ErrorKind::SessionExpired, 0, true, true));
    }

    #[test]
    fn fails_fast_only_on_a_server_outage() {
        assert!(fails_fast(Some(Status::ServerUnreachable)));
        assert!(fails_fast(Some(Status::Timeout)));
        assert!(!fails_fast(Some(Status::AuthFailure)));
        assert!(!fails_fast(Some(Status::NetworkUnavailable)));
        assert!(!fails_fast(Some(Status::Reachable)));
        assert!(!fails_fast(None));
    }
}
