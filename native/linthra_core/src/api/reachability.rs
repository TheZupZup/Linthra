//! How playback remembers an unreachable server, for Dart:
//! `CachingProviderReachability` and `ReachabilityAwarePlayableUriResolver`
//! (lib/core/services/) call these.

use std::sync::{Mutex, MutexGuard};

use flutter_rust_bridge::frb;

use crate::ffi::fail_safe;
use crate::reachability::{self as rules, ErrorKind, Ledger, Memory, Outcome, Status};

/// `ReachabilityStatus`, in the Dart enum's order.
#[derive(Clone, Copy)]
pub enum ReachabilityStatus {
    Reachable,
    NetworkUnavailable,
    ServerUnreachable,
    AuthFailure,
    Timeout,
}

/// `PlaybackResolutionErrorKind`, in the Dart enum's order.
#[derive(Clone, Copy)]
pub enum ResolutionErrorKind {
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

/// How one attempt ended; a failure's kind goes beside it.
#[derive(Clone, Copy)]
pub enum AttemptOutcome {
    Resolved,
    Offline,
    Failed,
}

/// What to do with an attempt's answer.
pub struct AttemptVerdict {
    pub record: Option<ReachabilityStatus>,
    pub observe: Option<ReachabilityStatus>,
}

impl From<ReachabilityStatus> for Status {
    fn from(s: ReachabilityStatus) -> Self {
        match s {
            ReachabilityStatus::Reachable => Status::Reachable,
            ReachabilityStatus::NetworkUnavailable => Status::NetworkUnavailable,
            ReachabilityStatus::ServerUnreachable => Status::ServerUnreachable,
            ReachabilityStatus::AuthFailure => Status::AuthFailure,
            ReachabilityStatus::Timeout => Status::Timeout,
        }
    }
}

impl From<Status> for ReachabilityStatus {
    fn from(s: Status) -> Self {
        match s {
            Status::Reachable => ReachabilityStatus::Reachable,
            Status::NetworkUnavailable => ReachabilityStatus::NetworkUnavailable,
            Status::ServerUnreachable => ReachabilityStatus::ServerUnreachable,
            Status::AuthFailure => ReachabilityStatus::AuthFailure,
            Status::Timeout => ReachabilityStatus::Timeout,
        }
    }
}

impl From<ResolutionErrorKind> for ErrorKind {
    fn from(k: ResolutionErrorKind) -> Self {
        match k {
            ResolutionErrorKind::NotSignedIn => ErrorKind::NotSignedIn,
            ResolutionErrorKind::SessionExpired => ErrorKind::SessionExpired,
            ResolutionErrorKind::ServerUnreachable => ErrorKind::ServerUnreachable,
            ResolutionErrorKind::InvalidStream => ErrorKind::InvalidStream,
            ResolutionErrorKind::ServerReturnedWebPage => ErrorKind::ServerReturnedWebPage,
            ResolutionErrorKind::StreamUnavailable => ErrorKind::StreamUnavailable,
            ResolutionErrorKind::LocalFileMissing => ErrorKind::LocalFileMissing,
            ResolutionErrorKind::MediaUnsupported => ErrorKind::MediaUnsupported,
            ResolutionErrorKind::PlaybackEngineUnavailable => ErrorKind::PlaybackEngineUnavailable,
        }
    }
}

fn locked<T>(m: &Mutex<T>) -> MutexGuard<'_, T> {
    // Every change here is a single insert or remove, so a lock poisoned by
    // a panic still guards a sound map.
    m.lock().unwrap_or_else(|e| e.into_inner())
}

/// `CachingProviderReachability`'s memory. Times are microseconds.
#[frb(opaque)]
pub struct ReachabilityMemory {
    inner: Mutex<Memory>,
}

impl ReachabilityMemory {
    #[frb(sync)]
    pub fn new(ttl_micros: i64) -> ReachabilityMemory {
        ReachabilityMemory {
            inner: Mutex::new(Memory::new(ttl_micros)),
        }
    }

    /// A panic remembers nothing, so the server is asked.
    #[frb(sync)]
    pub fn status_of(&self, key: String, now_micros: i64) -> Option<ReachabilityStatus> {
        fail_safe(
            || {
                locked(&self.inner)
                    .status_of(&key, now_micros)
                    .map(Into::into)
            },
            || None,
        )
    }

    #[frb(sync)]
    pub fn record(&self, key: String, status: ReachabilityStatus, now_micros: i64) {
        fail_safe(
            || locked(&self.inner).record(&key, status.into(), now_micros),
            || (),
        )
    }

    #[frb(sync)]
    pub fn forget(&self, key: String) {
        fail_safe(|| locked(&self.inner).forget(&key), || ())
    }

    #[frb(sync)]
    pub fn clear(&self) {
        fail_safe(|| locked(&self.inner).clear(), || ())
    }
}

/// One resolver's attempt numbers and the newest answer taken in per key.
#[frb(opaque)]
pub struct ReachabilityLedger {
    inner: Mutex<Ledger>,
}

#[allow(clippy::new_without_default)]
impl ReachabilityLedger {
    #[frb(sync)]
    pub fn new() -> ReachabilityLedger {
        ReachabilityLedger {
            inner: Mutex::new(Ledger::default()),
        }
    }

    #[frb(sync)]
    pub fn start(&self) -> i64 {
        fail_safe(|| locked(&self.inner).start(), || 0)
    }

    /// What `attempt`'s answer for `key` changes. `error` is the failure's
    /// kind, for [AttemptOutcome::Failed]. A panic changes nothing: the
    /// memory stays as it was and the player's own recovery still runs.
    #[frb(sync)]
    pub fn settle(
        &self,
        key: String,
        attempt: i64,
        outcome: AttemptOutcome,
        error: Option<ResolutionErrorKind>,
        remembers_outage: bool,
    ) -> AttemptVerdict {
        let verdict = fail_safe(
            || {
                let outcome = match (outcome, error) {
                    (AttemptOutcome::Resolved, _) => Outcome::Resolved,
                    (AttemptOutcome::Offline, _) => Outcome::Offline,
                    (AttemptOutcome::Failed, Some(kind)) => Outcome::Failed(kind.into()),
                    (AttemptOutcome::Failed, None) => return rules::Verdict::default(),
                };
                locked(&self.inner).settle(&key, attempt, outcome, remembers_outage)
            },
            rules::Verdict::default,
        );
        AttemptVerdict {
            record: verdict.record.map(Into::into),
            observe: verdict.observe.map(Into::into),
        }
    }
}

/// Whether a failure is tried once more after the pause. A panic doesn't
/// retry: the player's own recovery still runs.
#[frb(sync)]
pub fn reachability_retries_quickly(
    kind: ResolutionErrorKind,
    elapsed_micros: i64,
    may_retry: bool,
    has_pause: bool,
) -> bool {
    fail_safe(
        || rules::retries_quickly(kind.into(), elapsed_micros, may_retry, has_pause),
        || false,
    )
}

/// Whether a remembered status stops an attempt before it starts. A panic
/// lets it through.
#[frb(sync)]
pub fn reachability_fails_fast(remembered: Option<ReachabilityStatus>) -> bool {
    fail_safe(|| rules::fails_fast(remembered.map(Into::into)), || false)
}
