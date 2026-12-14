//! Where a playlist stands with its server, and what each thing that
//! happens to it does to that standing (`SyncedPlaylistRepository`,
//! lib/data/repositories/): a create sent or answered, a push landing or
//! failing, a failed create sent again, the server's copy adopted, a
//! sign-out leaving it as a device playlist, and a create the app closed
//! on.
//!
//! Dart keeps the playlist itself and fills in what only it has: the
//! error message, the account signed in and the server id a create came
//! back with. Rust says which of them change. Nothing here sees a song
//! list (test/fixtures/playlist_status_cases.txt).

use crate::playlists::{Key, Source};

/// A playlist's stored sync state (`PlaylistSyncState`).
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum SyncState {
    LocalOnly,
    Synced,
    PendingCreate,
    PendingUpdate,
    PendingDelete,
    SyncFailed,
}

/// A playlist's standing as these rules see it.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Status {
    pub source: Source,
    pub state: SyncState,
    /// An error is kept.
    pub error: bool,
    /// Bound to a server playlist (it has a server id).
    pub bound: bool,
    pub owner: Option<Key>,
}

/// What happens to the error a playlist keeps.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ErrorChange {
    Keep,
    Clear,
    /// The message of what just failed.
    Set,
}

/// What happens to the account a playlist belongs to.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum OwnerChange {
    Keep,
    Clear,
    /// The account signed in (or that answered).
    Account,
}

/// A playlist's new standing. Always a new playlist, even when nothing on
/// it differs: a refresh tells a push that landed from its own older
/// answer by that.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Change {
    pub source: Source,
    pub state: SyncState,
    pub error: ErrorChange,
    pub owner: OwnerChange,
    /// Bound to the server id that came with the answer.
    pub bind: bool,
}

impl Change {
    fn keeping(s: &Status) -> Self {
        Change {
            source: s.source,
            state: s.state,
            error: ErrorChange::Keep,
            owner: OwnerChange::Keep,
            bind: false,
        }
    }
}

/// What happened to a playlist.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Step {
    /// Read back at startup.
    Loaded,
    /// A rename or membership push landed.
    PushLanded,
    /// A rename or membership push failed.
    PushFailed,
    /// Its failed create is about to be sent again.
    RetryCreate,
    /// The server's copy is adopted (only asked when it differs).
    Adopted,
    /// Its account is gone and it never reached the server.
    AsDevice,
}

/// A new playlist's standing: synced to `target` while signed in there,
/// otherwise a device playlist.
pub fn created(target: Source, signed_in: bool) -> Change {
    let remote = target != Source::Local && signed_in;
    Change {
        source: if remote { target } else { Source::Local },
        state: if remote {
            SyncState::PendingCreate
        } else {
            SyncState::LocalOnly
        },
        error: ErrorChange::Keep,
        owner: if remote {
            OwnerChange::Account
        } else {
            OwnerChange::Keep
        },
        bind: false,
    }
}

/// Its create is out (or was when the app closed) and it has no server id.
pub fn awaits_create(s: &Status) -> bool {
    s.state == SyncState::PendingCreate && !s.bound
}

/// Synced, with no error kept: what a merge may take as matching its server.
pub fn clean(s: &Status) -> bool {
    s.state == SyncState::Synced && !s.error
}

/// A synced playlist whose create failed (or never answered), so it has no
/// server id: a refresh sends it again.
pub fn failed_create(s: &Status) -> bool {
    !s.bound && s.source != Source::Local && s.state == SyncState::SyncFailed
}

/// What `step` does to a playlist; none when it stays as it is.
///
/// A create that never answered before the app closed is a create that
/// failed: no answer is coming, and it must not pass for synced. A push
/// landing says nothing about an earlier one that failed, so a failed
/// playlist stays failed until a refresh reconciles it.
pub fn step(s: &Status, step: Step) -> Option<Change> {
    let keep = Change::keeping(s);
    match step {
        Step::Loaded => awaits_create(s).then_some(Change {
            state: SyncState::SyncFailed,
            error: ErrorChange::Set,
            ..keep
        }),
        Step::PushLanded => Some(if s.state == SyncState::SyncFailed {
            keep
        } else {
            Change {
                state: SyncState::Synced,
                error: ErrorChange::Clear,
                ..keep
            }
        }),
        Step::PushFailed => Some(Change {
            state: SyncState::SyncFailed,
            error: ErrorChange::Set,
            ..keep
        }),
        Step::RetryCreate => (!s.bound && s.state == SyncState::SyncFailed).then_some(Change {
            state: SyncState::PendingCreate,
            error: ErrorChange::Clear,
            ..keep
        }),
        Step::Adopted => Some(Change {
            state: SyncState::Synced,
            error: ErrorChange::Clear,
            owner: OwnerChange::Account,
            bind: !s.bound,
            ..keep
        }),
        Step::AsDevice => Some(Change {
            source: Source::Local,
            state: SyncState::LocalOnly,
            error: ErrorChange::Clear,
            owner: OwnerChange::Clear,
            bind: false,
        }),
    }
}

/// What a create's answer does to the playlist it was sent for, `sent` as
/// it was then: bound and synced when it `landed`, failed otherwise. Only
/// while it is still that create: nobody signed out since, and no other
/// account's refresh made it a device playlist. Otherwise the answer is
/// about an account that is gone and changes nothing.
pub fn create_answered(
    s: &Status,
    sent_source: Source,
    sent_owner: Option<&Key>,
    signed_out_since: bool,
    landed: bool,
) -> Option<Change> {
    let still = !signed_out_since && s.source == sent_source && s.owner.as_ref() == sent_owner;
    if !still {
        return None;
    }
    let keep = Change::keeping(s);
    Some(if landed {
        Change {
            state: SyncState::Synced,
            error: ErrorChange::Clear,
            bind: true,
            ..keep
        }
    } else {
        Change {
            state: SyncState::SyncFailed,
            error: ErrorChange::Set,
            ..keep
        }
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn key(s: &str) -> Key {
        s.encode_utf16().collect()
    }

    fn status(state: SyncState, bound: bool) -> Status {
        Status {
            source: Source::Subsonic,
            state,
            error: false,
            bound,
            owner: Some(key("a")),
        }
    }

    #[test]
    fn a_create_the_app_closed_on_reads_as_failed() {
        let change = step(&status(SyncState::PendingCreate, false), Step::Loaded).unwrap();
        assert_eq!(change.state, SyncState::SyncFailed);
        assert_eq!(change.error, ErrorChange::Set);
        assert_eq!(
            step(&status(SyncState::PendingCreate, true), Step::Loaded),
            None
        );
    }

    #[test]
    fn a_push_landing_keeps_an_earlier_failure() {
        let change = step(&status(SyncState::SyncFailed, true), Step::PushLanded).unwrap();
        assert_eq!(change.state, SyncState::SyncFailed);
        assert_eq!(change.error, ErrorChange::Keep);
    }

    #[test]
    fn a_create_answer_for_a_gone_account_changes_nothing() {
        let s = status(SyncState::PendingCreate, false);
        assert_eq!(
            create_answered(&s, Source::Subsonic, Some(&key("a")), true, true),
            None
        );
        assert_eq!(
            create_answered(&s, Source::Subsonic, Some(&key("b")), false, true),
            None
        );
        let bound = create_answered(&s, Source::Subsonic, Some(&key("a")), false, true).unwrap();
        assert!(bound.bind);
        assert_eq!(bound.state, SyncState::Synced);
    }

    #[test]
    fn only_a_failed_unbound_create_is_sent_again() {
        assert!(step(&status(SyncState::SyncFailed, false), Step::RetryCreate).is_some());
        assert!(step(&status(SyncState::SyncFailed, true), Step::RetryCreate).is_none());
        assert!(step(&status(SyncState::PendingCreate, false), Step::RetryCreate).is_none());
    }

    #[test]
    fn a_device_playlist_is_never_created_on_a_server() {
        let change = created(Source::Jellyfin, false);
        assert_eq!(change.source, Source::Local);
        assert_eq!(change.state, SyncState::LocalOnly);
        assert_eq!(created(Source::Local, true).owner, OwnerChange::Keep);
    }
}
