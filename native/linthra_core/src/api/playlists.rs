//! What the playlists' sync decides, for `SyncedPlaylistRepository`
//! (lib/data/repositories/): see `playlists`. Songs, ids, names and accounts
//! cross as UTF-16 code units, exactly as Dart has them.
//!
//! A panic decides nothing: a merge keeps every playlist as it is, an edit
//! changes nothing, and the app goes on.

use flutter_rust_bridge::frb;

use crate::ffi::fail_safe;
use crate::playlist_status::{self, ErrorChange, OwnerChange, Status, Step, SyncState};
use crate::playlists::{self, Action, Catalog, Entry, Merge, Remote, Source};

pub enum PlSource {
    Local,
    Jellyfin,
    Subsonic,
}

impl PlSource {
    fn core(&self) -> Source {
        match self {
            PlSource::Local => Source::Local,
            PlSource::Jellyfin => Source::Jellyfin,
            PlSource::Subsonic => Source::Subsonic,
        }
    }

    fn of(source: Source) -> Self {
        match source {
            Source::Local => PlSource::Local,
            Source::Jellyfin => PlSource::Jellyfin,
            Source::Subsonic => PlSource::Subsonic,
        }
    }
}

/// A playlist's stored sync state (`PlaylistSyncState`).
pub enum PlSyncState {
    LocalOnly,
    Synced,
    PendingCreate,
    PendingUpdate,
    PendingDelete,
    SyncFailed,
}

impl PlSyncState {
    fn core(&self) -> SyncState {
        match self {
            PlSyncState::LocalOnly => SyncState::LocalOnly,
            PlSyncState::Synced => SyncState::Synced,
            PlSyncState::PendingCreate => SyncState::PendingCreate,
            PlSyncState::PendingUpdate => SyncState::PendingUpdate,
            PlSyncState::PendingDelete => SyncState::PendingDelete,
            PlSyncState::SyncFailed => SyncState::SyncFailed,
        }
    }

    fn of(state: SyncState) -> Self {
        match state {
            SyncState::LocalOnly => PlSyncState::LocalOnly,
            SyncState::Synced => PlSyncState::Synced,
            SyncState::PendingCreate => PlSyncState::PendingCreate,
            SyncState::PendingUpdate => PlSyncState::PendingUpdate,
            SyncState::PendingDelete => PlSyncState::PendingDelete,
            SyncState::SyncFailed => PlSyncState::SyncFailed,
        }
    }
}

/// A playlist as a merge sees it (see `playlists::Entry`).
pub struct PlEntry {
    pub source: PlSource,
    pub owner: Option<Vec<u16>>,
    pub remote_id: Option<Vec<u16>>,
    pub pushing: bool,
    pub merged_by: Option<i64>,
    pub edited: bool,
    pub name: Vec<u16>,
    pub tracks: Vec<Vec<u16>>,
    pub state: PlSyncState,
    /// An error is kept.
    pub error: bool,
}

/// A server playlist in an answer.
pub struct PlRemote {
    pub remote_id: Vec<u16>,
    pub name: Vec<u16>,
    pub tracks: Vec<Vec<u16>>,
}

/// A playlist when the fetch went out.
pub struct PlBefore {
    pub source: PlSource,
    pub remote_id: Option<Vec<u16>>,
    pub owner: Option<Vec<u16>>,
}

/// A server playlist deleted here: the last fetch sent before the delete
/// settled, none while it is out.
pub struct PlDelete {
    pub remote_id: Vec<u16>,
    pub settled: Option<i64>,
}

pub enum PlActionKind {
    Keep,
    Drop,
    AsDevice,
    Adopt,
    Retry,
}

/// What becomes of a playlist; for `Adopt`, the answer's playlist adopted
/// and whether that changes anything.
pub struct PlAction {
    pub kind: PlActionKind,
    pub remote: u32,
    pub changed: bool,
}

pub struct PlMergePlan {
    pub actions: Vec<PlAction>,
    pub imports: Vec<u32>,
    pub changed: bool,
}

fn index(i: usize) -> u32 {
    u32::try_from(i).unwrap_or(u32::MAX)
}

fn action(a: Action) -> PlAction {
    let (kind, remote, changed) = match a {
        Action::Keep => (PlActionKind::Keep, 0, false),
        Action::Drop => (PlActionKind::Drop, 0, false),
        Action::AsDevice => (PlActionKind::AsDevice, 0, false),
        Action::Adopt { remote, changed } => (PlActionKind::Adopt, index(remote), changed),
        Action::Retry => (PlActionKind::Retry, 0, false),
    };
    PlAction {
        kind,
        remote,
        changed,
    }
}

/// How one source's answer folds into the playlists (see
/// `playlists::plan_merge`). A panic keeps every playlist as it is.
#[frb(sync)]
#[allow(clippy::too_many_arguments)]
pub fn plan_playlist_merge(
    current: Vec<PlEntry>,
    source: PlSource,
    account: Vec<u16>,
    answer: Vec<PlRemote>,
    unread: Vec<Vec<u16>>,
    before: Vec<PlBefore>,
    fetch: i64,
    creating: bool,
    deletes: Vec<PlDelete>,
) -> PlMergePlan {
    let count = current.len();
    fail_safe(
        || {
            let current: Vec<Entry> = current
                .into_iter()
                .map(|p| {
                    let status = Status {
                        source: p.source.core(),
                        state: p.state.core(),
                        error: p.error,
                        bound: p.remote_id.is_some(),
                        owner: None,
                    };
                    Entry {
                        source: status.source,
                        owner: p.owner,
                        remote_id: p.remote_id,
                        pushing: p.pushing,
                        merged_by: p.merged_by,
                        edited: p.edited,
                        name: p.name,
                        tracks: p.tracks,
                        clean: playlist_status::clean(&status),
                        failed_create: playlist_status::failed_create(&status),
                    }
                })
                .collect();
            let answer: Vec<Remote> = answer
                .into_iter()
                .map(|r| Remote {
                    remote_id: r.remote_id,
                    name: r.name,
                    tracks: r.tracks,
                })
                .collect();
            let before: Vec<_> = before
                .into_iter()
                .map(|b| (b.source.core(), b.remote_id, b.owner))
                .collect();
            let deletes: Vec<_> = deletes
                .into_iter()
                .map(|d| (d.remote_id, d.settled))
                .collect();
            let plan = playlists::plan_merge(
                &current,
                &Merge {
                    source: source.core(),
                    account: &account,
                    answer: &answer,
                    unread: &unread,
                    before: &before,
                    fetch,
                    creating,
                    deletes: &deletes,
                },
            );
            PlMergePlan {
                actions: plan.actions.into_iter().map(action).collect(),
                imports: plan.imports.into_iter().map(index).collect(),
                changed: plan.changed,
            }
        },
        || PlMergePlan {
            actions: (0..count)
                .map(|_| PlAction {
                    kind: PlActionKind::Keep,
                    remote: 0,
                    changed: false,
                })
                .collect(),
            imports: Vec::new(),
            changed: false,
        },
    )
}

/// A playlist as a sign-out sees it: its source, and whether it is bound
/// to a server playlist.
pub struct PlClear {
    pub source: PlSource,
    pub bound: bool,
}

/// What a sign-out from `source` (every server when none) does to each
/// playlist; none when nothing changes. A panic changes nothing.
#[frb(sync)]
pub fn plan_playlist_clear(
    current: Vec<PlClear>,
    source: Option<PlSource>,
) -> Option<Vec<PlActionKind>> {
    fail_safe(
        || {
            let current: Vec<(Source, bool)> =
                current.iter().map(|c| (c.source.core(), c.bound)).collect();
            playlists::plan_clear(&current, source.as_ref().map(PlSource::core)).map(|actions| {
                actions
                    .into_iter()
                    .map(|a| match a {
                        Action::Drop => PlActionKind::Drop,
                        Action::AsDevice => PlActionKind::AsDevice,
                        _ => PlActionKind::Keep,
                    })
                    .collect()
            })
        },
        || None,
    )
}

/// A song list with songs added, and the ones added.
pub struct PlAdded {
    pub tracks: Vec<Vec<u16>>,
    pub added: Vec<Vec<u16>>,
}

/// `tracks` with `uris` added (see `playlists::add_tracks`). A panic adds
/// none.
#[frb(sync)]
pub fn playlist_add_tracks(tracks: Vec<Vec<u16>>, uris: Vec<Vec<u16>>) -> PlAdded {
    let fallback = tracks.clone();
    fail_safe(
        || {
            let (tracks, added) = playlists::add_tracks(&tracks, &uris);
            PlAdded { tracks, added }
        },
        || PlAdded {
            tracks: fallback,
            added: Vec::new(),
        },
    )
}

/// What adding songs to a playlist would do, as positions in the offered
/// list (see `playlists::plan_add`). No song crosses back.
pub struct PlAddPlan {
    pub addable: Vec<u32>,
    pub added: Vec<u32>,
}

fn positions(at: Vec<usize>) -> Vec<u32> {
    at.into_iter()
        .map(|i| u32::try_from(i).unwrap_or(u32::MAX))
        .collect()
}

/// What adding `offered` to a playlist of `source` holding `songs` would
/// do. A panic adds nothing, so nothing is written.
#[frb(sync)]
pub fn playlist_add_plan(
    source: PlSource,
    songs: Vec<Vec<u16>>,
    offered: Vec<Vec<u16>>,
) -> PlAddPlan {
    fail_safe(
        || {
            let plan = playlists::plan_add(source.core(), &songs, &offered);
            PlAddPlan {
                addable: positions(plan.addable),
                added: positions(plan.added),
            }
        },
        || PlAddPlan {
            addable: Vec::new(),
            added: Vec::new(),
        },
    )
}

/// Whether a playlist of `source` takes any of `offered` (see
/// `playlists::accepts`). A panic answers no: a drop then writes nothing.
#[frb(sync)]
pub fn playlist_accepts(source: PlSource, offered: Vec<Vec<u16>>) -> bool {
    fail_safe(|| playlists::accepts(source.core(), &offered), || false)
}

/// A position in a song list, from 0.
pub struct PlAt {
    pub at: i64,
}

/// A song list with a song taken out, and where it stood.
pub struct PlRemoved {
    pub positions: Vec<PlAt>,
    pub tracks: Vec<Vec<u16>>,
}

/// `tracks` without `uri`. A panic removes nothing.
#[frb(sync)]
pub fn playlist_remove_track(tracks: Vec<Vec<u16>>, uri: Vec<u16>) -> PlRemoved {
    let fallback = tracks.clone();
    fail_safe(
        || {
            let (positions, tracks) = playlists::remove_track(&tracks, &uri);
            PlRemoved {
                positions: positions.into_iter().map(|at| PlAt { at }).collect(),
                tracks,
            }
        },
        || PlRemoved {
            positions: Vec::new(),
            tracks: fallback,
        },
    )
}

/// `tracks` with `uri` put back at `positions`; none when it is there
/// already. A panic puts nothing back.
#[frb(sync)]
pub fn playlist_restore_track(
    tracks: Vec<Vec<u16>>,
    uri: Vec<u16>,
    positions: Vec<PlAt>,
) -> Option<Vec<Vec<u16>>> {
    let positions: Vec<i64> = positions.iter().map(|p| p.at).collect();
    fail_safe(
        || playlists::restore_track(&tracks, &uri, &positions),
        || None,
    )
}

/// `tracks` with a song moved (see `playlists::reordered`); none when that
/// moves nothing. A panic moves nothing.
#[frb(sync)]
pub fn playlist_reordered(
    tracks: Vec<Vec<u16>>,
    old_index: i64,
    new_index: i64,
    shown: Option<Vec<Vec<u16>>>,
) -> Option<Vec<Vec<u16>>> {
    fail_safe(
        || playlists::reordered(&tracks, old_index, new_index, shown.as_deref()),
        || None,
    )
}

/// `tracks` with `from` moved to `to`, in place; none when it isn't
/// listed. A panic moves nothing.
#[frb(sync)]
pub fn playlist_replace_track(
    tracks: Vec<Vec<u16>>,
    from: Vec<u16>,
    to: Vec<u16>,
) -> Option<Vec<Vec<u16>>> {
    fail_safe(
        || {
            playlists::rekeyed(
                &tracks,
                |id| if *id == from { to.clone() } else { id.clone() },
            )
        },
        || None,
    )
}

/// One playlist's songs to re-key, and its server's scheme when it is
/// synced.
pub struct PlMigrate {
    pub tracks: Vec<Vec<u16>>,
    pub source_scheme: Option<Vec<u16>>,
}

/// Each playlist's songs with old bare ids re-keyed (see
/// `playlists::migrated`), none for one with nothing to re-key. The
/// catalog is its songs' ids and uris. A panic re-keys nothing.
#[frb(sync)]
pub fn playlist_migrations(
    playlists: Vec<PlMigrate>,
    schemes: Vec<Vec<u16>>,
    catalog_ids: Vec<Vec<u16>>,
    catalog_uris: Vec<Vec<u16>>,
) -> Vec<Option<Vec<Vec<u16>>>> {
    let count = playlists.len();
    fail_safe(
        || {
            let songs: Vec<_> = catalog_ids.into_iter().zip(catalog_uris).collect();
            let catalog = Catalog::new(&songs);
            playlists
                .iter()
                .map(|p| {
                    playlists::migrated(&p.tracks, &schemes, p.source_scheme.as_ref(), &catalog)
                })
                .collect()
        },
        || vec![None; count],
    )
}

/// `stored` with the song shown at `from` moved to `to` (see
/// `playlists::with_move`). A panic moves nothing.
#[frb(sync)]
pub fn playlist_with_move(
    stored: Vec<Vec<u16>>,
    shown: Vec<Vec<u16>>,
    from: i64,
    to: i64,
) -> Option<Vec<Vec<u16>>> {
    fail_safe(|| playlists::with_move(&stored, &shown, from, to), || None)
}

/// Where in `songs` the song shown at `index` (in `shown`) is: the same
/// copy of it, the last when there are fewer, or -1. A panic finds none.
#[frb(sync)]
pub fn playlist_index_of_shown(songs: Vec<Vec<u16>>, shown: Vec<Vec<u16>>, index: u32) -> i64 {
    fail_safe(
        || {
            let i = usize::try_from(index).unwrap_or(usize::MAX);
            shown
                .get(i)
                .and_then(|song| {
                    playlists::index_of_copy(&songs, song, playlists::copies_before(&shown, i))
                })
                .map_or(-1, |at| i64::try_from(at).unwrap_or(-1))
        },
        || -1,
    )
}

/// A playlist's standing with its server (see `playlist_status::Status`).
pub struct PlStatus {
    pub source: PlSource,
    pub state: PlSyncState,
    /// An error is kept.
    pub error: bool,
    /// It has a server id.
    pub bound: bool,
    pub owner: Option<Vec<u16>>,
}

impl PlStatus {
    fn core(self) -> Status {
        Status {
            source: self.source.core(),
            state: self.state.core(),
            error: self.error,
            bound: self.bound,
            owner: self.owner,
        }
    }
}

/// What happened to a playlist (see `playlist_status::Step`).
pub enum PlStep {
    Loaded,
    PushLanded,
    PushFailed,
    RetryCreate,
    Adopted,
    AsDevice,
}

impl PlStep {
    fn core(&self) -> Step {
        match self {
            PlStep::Loaded => Step::Loaded,
            PlStep::PushLanded => Step::PushLanded,
            PlStep::PushFailed => Step::PushFailed,
            PlStep::RetryCreate => Step::RetryCreate,
            PlStep::Adopted => Step::Adopted,
            PlStep::AsDevice => Step::AsDevice,
        }
    }
}

/// What happens to the error a playlist keeps: kept, cleared, or set to
/// the message of what just failed.
pub enum PlErrorChange {
    Keep,
    Clear,
    Message,
}

/// What happens to a playlist's account: kept, cleared, or set to the
/// account signed in.
pub enum PlOwnerChange {
    Keep,
    Clear,
    Account,
}

/// A playlist's new standing; `bind` binds it to the server id the answer
/// came with.
pub struct PlStatusChange {
    pub source: PlSource,
    pub state: PlSyncState,
    pub error: PlErrorChange,
    pub owner: PlOwnerChange,
    pub bind: bool,
}

fn status_change(c: playlist_status::Change) -> PlStatusChange {
    PlStatusChange {
        source: PlSource::of(c.source),
        state: PlSyncState::of(c.state),
        error: match c.error {
            ErrorChange::Keep => PlErrorChange::Keep,
            ErrorChange::Clear => PlErrorChange::Clear,
            ErrorChange::Set => PlErrorChange::Message,
        },
        owner: match c.owner {
            OwnerChange::Keep => PlOwnerChange::Keep,
            OwnerChange::Clear => PlOwnerChange::Clear,
            OwnerChange::Account => PlOwnerChange::Account,
        },
        bind: c.bind,
    }
}

/// A new playlist's standing (see `playlist_status::created`). A panic
/// makes it a device playlist, which never reaches a server.
#[frb(sync)]
pub fn playlist_new_status(target: PlSource, signed_in: bool) -> PlStatusChange {
    fail_safe(
        || status_change(playlist_status::created(target.core(), signed_in)),
        || PlStatusChange {
            source: PlSource::Local,
            state: PlSyncState::LocalOnly,
            error: PlErrorChange::Keep,
            owner: PlOwnerChange::Keep,
            bind: false,
        },
    )
}

/// What `step` does to a playlist (see `playlist_status::step`); none when
/// it stays as it is. A panic changes nothing.
#[frb(sync)]
pub fn playlist_status_step(status: PlStatus, step: PlStep) -> Option<PlStatusChange> {
    fail_safe(
        || playlist_status::step(&status.core(), step.core()).map(status_change),
        || None,
    )
}

/// What a create's answer does to the playlist it was sent for (see
/// `playlist_status::create_answered`). A panic changes nothing.
#[frb(sync)]
pub fn playlist_create_answered(
    status: PlStatus,
    sent_source: PlSource,
    sent_owner: Option<Vec<u16>>,
    signed_out_since: bool,
    landed: bool,
) -> Option<PlStatusChange> {
    fail_safe(
        || {
            playlist_status::create_answered(
                &status.core(),
                sent_source.core(),
                sent_owner.as_ref(),
                signed_out_since,
                landed,
            )
            .map(status_change)
        },
        || None,
    )
}

/// Whether a playlist's create is out and it has no server id yet. A panic
/// answers no, so no second create goes out.
#[frb(sync)]
pub fn playlist_awaits_create(status: PlStatus) -> bool {
    fail_safe(|| playlist_status::awaits_create(&status.core()), || false)
}
