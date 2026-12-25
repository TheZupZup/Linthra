//! The playlists for `SyncedPlaylistRepository` (lib/data/repositories/):
//! see `playlist_book`. Songs, ids, names and accounts cross as UTF-16 code
//! units, exactly as Dart has them, and a song list only when it changed.
//!
//! A panic decides nothing: nothing is staged, sent or merged, so every
//! playlist stays as it is.

use flutter_rust_bridge::frb;

use crate::api::playlists::PlSource;
use crate::api::song_origins::{origins, SongOriginEntry, SongOriginView};
use crate::ffi::fail_safe;
use crate::playlist_book::{self as core, Book, Next, Outcome, Playlist, Staged};
use crate::playlist_status::SyncState;
use crate::playlists::{Catalog, Remote, Source};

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

/// A server playlist in an answer.
pub struct PlRemote {
    pub remote_id: Vec<u16>,
    pub name: Vec<u16>,
    pub tracks: Vec<Vec<u16>>,
}

impl PlRemote {
    fn core(self) -> Remote {
        Remote {
            remote_id: self.remote_id,
            name: self.name,
            tracks: self.tracks,
        }
    }
}

/// A position in a song list, from 0.
pub struct PlAt {
    pub at: i64,
}

/// A stored playlist (see `playlist_book::Playlist`).
pub struct PlStored {
    pub id: Vec<u16>,
    pub name: Vec<u16>,
    pub description: Option<Vec<u16>>,
    pub source: PlSource,
    pub remote_id: Option<Vec<u16>>,
    pub tracks: Vec<Vec<u16>>,
    pub state: PlSyncState,
    pub error: Option<Vec<u16>>,
    pub owner: Option<Vec<u16>>,
    pub origins: Vec<SongOriginEntry>,
}

impl PlStored {
    fn core(self) -> Playlist {
        Playlist {
            id: self.id,
            name: self.name,
            description: self.description,
            source: self.source.core(),
            remote_id: self.remote_id,
            tracks: self.tracks,
            state: self.state.core(),
            error: self.error,
            owner: self.owner,
            origins: self
                .origins
                .into_iter()
                .map(|e| (e.key, e.origin))
                .collect(),
        }
    }
}

/// A playlist as a change leaves it. `tracks` and `origins` are none when
/// they stay as they were.
pub struct PlChanged {
    pub name: Vec<u16>,
    pub description: Option<Vec<u16>>,
    pub source: PlSource,
    pub remote_id: Option<Vec<u16>>,
    pub tracks: Option<Vec<Vec<u16>>>,
    pub state: PlSyncState,
    pub error: Option<Vec<u16>>,
    pub owner: Option<Vec<u16>>,
    pub origins: Option<Vec<SongOriginEntry>>,
    /// Its time of last change moves.
    pub touched: bool,
}

/// One playlist of the list a change leaves: which one of the list before it
/// was (none for a new one), and what changed on it, if anything.
pub struct PlNext {
    pub from: Option<u32>,
    pub change: Option<PlChanged>,
}

fn index(i: usize) -> u32 {
    u32::try_from(i).unwrap_or(u32::MAX)
}

fn next(next: Vec<Next>) -> Vec<PlNext> {
    next.into_iter()
        .map(|n| PlNext {
            from: n.from.map(index),
            change: n.change.map(|c| {
                let p = &c.playlist;
                PlChanged {
                    name: p.name.clone(),
                    description: p.description.clone(),
                    source: PlSource::of(p.source),
                    remote_id: p.remote_id.clone(),
                    tracks: c.tracks.then(|| p.tracks.clone()),
                    state: PlSyncState::of(p.state),
                    error: p.error.clone(),
                    owner: p.owner.clone(),
                    origins: c.origins.then(|| {
                        let entries = p.origins.iter().cloned();
                        entries
                            .map(|(key, origin)| SongOriginEntry { key, origin })
                            .collect()
                    }),
                    touched: c.touched,
                }
            }),
        })
        .collect()
}

fn staged(staged: Staged) -> Option<Vec<PlNext>> {
    staged.map(next)
}

/// A new playlist's list, and the ticket of the create to send for it.
pub struct PlCreated {
    pub next: Option<Vec<PlNext>>,
    pub create: Option<i64>,
}

/// Songs added: the list, and the ones added.
pub struct PlAdded {
    pub next: Option<Vec<PlNext>>,
    pub added: Vec<Vec<u16>>,
}

/// A song taken out: the list, and where it stood.
pub struct PlRemoved {
    pub next: Option<Vec<PlNext>>,
    pub positions: Vec<PlAt>,
}

/// Whether some playlist holds songs, and some device playlist does.
pub struct PlHolds {
    pub any: bool,
    pub device: bool,
}

/// A push of an edit (see `playlist_book::Push`).
pub enum PlPush {
    Rename,
    Reorder,
    Songs,
}

/// A provider a refresh asks, and the account signed in to it.
pub struct PlAsk {
    pub source: PlSource,
    pub account: Option<Vec<u16>>,
}

/// The refresh to run, or the one out already to wait for.
pub struct PlRefresh {
    pub ticket: i64,
    pub joined: bool,
}

/// What a server lists, and the ids of the playlists it couldn't read.
pub struct PlListing {
    pub playlists: Vec<PlRemote>,
    pub unread: Vec<Vec<u16>>,
}

pub enum PlOutcome {
    NotConfigured,
    Synced,
    Failed,
}

/// How a refresh went, how many playlists it read, and the ones whose
/// create is to be sent again.
pub struct PlMerged {
    pub outcome: PlOutcome,
    pub count: u32,
    pub retries: Vec<Vec<u16>>,
}

/// See `playlist_book::Book`, whose methods these are.
#[frb(opaque)]
pub struct PlaylistBook(Book);

impl PlaylistBook {
    /// Runs `rule` on the book. A panic leaves nothing staged.
    fn ask<T>(&mut self, rule: impl FnOnce(&mut Book) -> T, safe: T) -> T {
        let book = &mut self.0;
        match fail_safe(|| Some(rule(book)), || None) {
            Some(answer) => answer,
            None => {
                self.0.discard();
                safe
            }
        }
    }

    #[frb(sync)]
    pub fn new() -> Self {
        PlaylistBook(Book::default())
    }

    /// Takes in the stored playlists. None after a panic: keep them as
    /// stored.
    #[frb(sync)]
    pub fn load(&mut self, stored: Vec<PlStored>) -> Option<Vec<PlNext>> {
        let stored = stored.into_iter().map(PlStored::core).collect();
        self.ask(|b| Some(next(b.load(stored))), None)
    }

    #[frb(sync)]
    pub fn commit(&mut self, ids: Vec<Vec<u16>>) {
        self.ask(|b| b.commit(ids), ());
    }

    #[frb(sync)]
    pub fn discard(&mut self) {
        self.ask(Book::discard, ());
    }

    #[frb(sync)]
    pub fn create(
        &mut self,
        id: Vec<u16>,
        name: Vec<u16>,
        description: Option<Vec<u16>>,
        target: PlSource,
        account: Option<Vec<u16>>,
    ) -> PlCreated {
        self.ask(
            |b| {
                let (list, create) =
                    b.create(id, name, description, target.core(), account.as_ref());
                PlCreated {
                    next: Some(next(list)),
                    create: create.map(|t| t as i64),
                }
            },
            PlCreated {
                next: None,
                create: None,
            },
        )
    }

    #[frb(sync)]
    pub fn rename(
        &mut self,
        id: Vec<u16>,
        name: Vec<u16>,
        description: Option<Vec<u16>>,
    ) -> Option<Vec<PlNext>> {
        self.ask(|b| staged(b.rename(&id, name, description)), None)
    }

    #[frb(sync)]
    pub fn delete(&mut self, id: Vec<u16>) -> Option<Vec<PlNext>> {
        self.ask(|b| staged(b.delete(&id)), None)
    }

    #[frb(sync)]
    pub fn add(&mut self, id: Vec<u16>, uris: Vec<Vec<u16>>, view: SongOriginView) -> PlAdded {
        let view = origins(view);
        self.ask(
            |b| {
                let (list, added) = b.add(&id, &uris, &view);
                PlAdded {
                    next: staged(list),
                    added,
                }
            },
            PlAdded {
                next: None,
                added: Vec::new(),
            },
        )
    }

    #[frb(sync)]
    pub fn remove(&mut self, id: Vec<u16>, uri: Vec<u16>) -> PlRemoved {
        self.ask(
            |b| {
                let (list, stood) = b.remove(&id, &uri);
                PlRemoved {
                    next: staged(list),
                    positions: stood.into_iter().map(|at| PlAt { at }).collect(),
                }
            },
            PlRemoved {
                next: None,
                positions: Vec::new(),
            },
        )
    }

    #[frb(sync)]
    pub fn restore(
        &mut self,
        id: Vec<u16>,
        uri: Vec<u16>,
        positions: Vec<PlAt>,
        view: SongOriginView,
    ) -> Option<Vec<PlNext>> {
        let positions: Vec<i64> = positions.iter().map(|p| p.at).collect();
        let view = origins(view);
        self.ask(|b| staged(b.restore(&id, &uri, &positions, &view)), None)
    }

    #[frb(sync)]
    pub fn reorder(
        &mut self,
        id: Vec<u16>,
        from: i64,
        to: i64,
        shown: Option<Vec<Vec<u16>>>,
    ) -> Option<Vec<PlNext>> {
        self.ask(|b| staged(b.reorder(&id, from, to, shown.as_deref())), None)
    }

    #[frb(sync)]
    pub fn mark(
        &mut self,
        id: Vec<u16>,
        state: PlSyncState,
        error: Option<Vec<u16>>,
    ) -> Option<Vec<PlNext>> {
        self.ask(|b| staged(b.mark(&id, state.core(), error)), None)
    }

    #[frb(sync)]
    pub fn reassign(&mut self, from: Vec<u16>, to: Vec<u16>) -> Option<Vec<PlNext>> {
        self.ask(|b| staged(b.reassign(&from, &to)), None)
    }

    #[frb(sync)]
    pub fn holds_songs(&mut self) -> PlHolds {
        let (any, device) = self.ask(|b| b.holds_songs(), (false, false));
        PlHolds { any, device }
    }

    /// The catalog is its songs' ids and uris.
    #[frb(sync)]
    pub fn migrate(
        &mut self,
        catalog_ids: Vec<Vec<u16>>,
        catalog_uris: Vec<Vec<u16>>,
    ) -> Option<Vec<PlNext>> {
        self.ask(
            |b| {
                let songs: Vec<_> = catalog_ids.into_iter().zip(catalog_uris).collect();
                staged(b.migrate(&Catalog::new(&songs)))
            },
            None,
        )
    }

    #[frb(sync)]
    pub fn signed_out(&mut self, sources: Vec<PlSource>) {
        let sources: Vec<Source> = sources.iter().map(PlSource::core).collect();
        self.ask(|b| b.signed_out(&sources), ());
    }

    #[frb(sync)]
    pub fn clear(&mut self, source: Option<PlSource>, view: SongOriginView) -> Option<Vec<PlNext>> {
        let view = origins(view);
        self.ask(
            |b| staged(b.clear(source.as_ref().map(PlSource::core), &view)),
            None,
        )
    }

    #[frb(sync)]
    pub fn queues(
        &mut self,
        id: Vec<u16>,
        push: PlPush,
        account: Option<Vec<u16>>,
        able: bool,
    ) -> bool {
        let push = match push {
            PlPush::Rename => core::Push::Rename,
            PlPush::Reorder => core::Push::Reorder,
            PlPush::Songs => core::Push::Songs,
        };
        self.ask(|b| b.queues(&id, push, account.as_ref(), able), false)
    }

    #[frb(sync)]
    pub fn sends(
        &mut self,
        id: Vec<u16>,
        account: Option<Vec<u16>>,
        able: bool,
    ) -> Option<Vec<u16>> {
        self.ask(|b| b.sends(&id, account.as_ref(), able), None)
    }

    #[frb(sync)]
    pub fn push_queued(&mut self, id: Vec<u16>) {
        self.ask(|b| b.push_queued(&id), ());
    }

    #[frb(sync)]
    pub fn push_ended(&mut self, id: Vec<u16>) {
        self.ask(|b| b.push_ended(&id), ());
    }

    #[frb(sync)]
    pub fn push_answered(&mut self, id: Vec<u16>, error: Option<Vec<u16>>) -> Option<Vec<PlNext>> {
        self.ask(|b| staged(b.push_answered(&id, error)), None)
    }

    #[frb(sync)]
    pub fn create_queued(&mut self, ticket: i64) {
        self.ask(|b| b.create_queued(ticket as u64), ());
    }

    #[frb(sync)]
    pub fn create_ended(&mut self, ticket: i64) {
        self.ask(|b| b.create_ended(ticket as u64), ());
    }

    #[frb(sync)]
    pub fn create_sent(&mut self, ticket: i64, account: Option<Vec<u16>>) -> bool {
        self.ask(|b| b.create_sent(ticket as u64, account.as_ref()), false)
    }

    #[frb(sync)]
    pub fn create_answered(
        &mut self,
        ticket: i64,
        id: Vec<u16>,
        remote_id: Option<Vec<u16>>,
        error: Option<Vec<u16>>,
    ) -> Option<Vec<PlNext>> {
        self.ask(
            |b| {
                let (remote_id, error) = (remote_id.as_ref(), error.as_ref());
                staged(b.create_answered(ticket as u64, &id, remote_id, error))
            },
            None,
        )
    }

    #[frb(sync)]
    pub fn create_orphaned(
        &mut self,
        ticket: i64,
        remote_id: Vec<u16>,
        account: Option<Vec<u16>>,
    ) -> Option<i64> {
        self.ask(
            |b| b.create_orphaned(ticket as u64, &remote_id, account.as_ref()),
            None,
        )
        .map(|t| t as i64)
    }

    #[frb(sync)]
    pub fn retry(&mut self, id: Vec<u16>, account: Option<Vec<u16>>) -> Option<i64> {
        self.ask(|b| b.retry(&id, account.as_ref()), None)
            .map(|t| t as i64)
    }

    #[frb(sync)]
    pub fn retry_marked(&mut self, id: Vec<u16>) -> Option<Vec<PlNext>> {
        self.ask(|b| staged(b.retry_marked(&id)), None)
    }

    #[frb(sync)]
    pub fn awaits_create(&mut self, id: Vec<u16>) -> bool {
        self.ask(|b| b.awaits_create(&id), false)
    }

    #[frb(sync)]
    pub fn delete_sent(
        &mut self,
        source: PlSource,
        owner: Option<Vec<u16>>,
        remote_id: Option<Vec<u16>>,
        account: Option<Vec<u16>>,
    ) -> Option<i64> {
        self.ask(
            |b| {
                b.delete_sent(
                    source.core(),
                    owner.as_ref(),
                    remote_id.as_ref(),
                    account.as_ref(),
                )
            },
            None,
        )
        .map(|t| t as i64)
    }

    #[frb(sync)]
    pub fn delete_settled(&mut self, ticket: i64) {
        self.ask(|b| b.delete_settled(ticket as u64), ());
    }

    /// A panic starts one that asks nobody (no refresh has ticket 0).
    #[frb(sync)]
    pub fn refresh(&mut self, connected: Vec<PlAsk>) -> PlRefresh {
        let connected = connected
            .into_iter()
            .map(|a| (a.source.core(), a.account))
            .collect();
        let (ticket, joined) = self.ask(|b| b.refresh(connected), (0, false));
        PlRefresh {
            ticket: ticket as i64,
            joined,
        }
    }

    #[frb(sync)]
    pub fn asks(&mut self, ticket: i64, source: PlSource, account: Option<Vec<u16>>) -> bool {
        self.ask(
            |b| b.asks(ticket as u64, source.core(), account.as_ref()),
            false,
        )
    }

    /// `listing` is none when the server couldn't be reached.
    #[frb(sync)]
    pub fn answered(&mut self, ticket: i64, source: PlSource, listing: Option<PlListing>) {
        let listing = listing.map(|l| {
            let playlists = l.playlists.into_iter().map(PlRemote::core).collect();
            (playlists, l.unread)
        });
        self.ask(|b| b.answered(ticket as u64, source.core(), listing), ());
    }

    #[frb(sync)]
    pub fn merge(
        &mut self,
        ticket: i64,
        source: PlSource,
        account: Option<Vec<u16>>,
        view: SongOriginView,
    ) -> Option<Vec<PlNext>> {
        let view = origins(view);
        self.ask(
            |b| staged(b.merge(ticket as u64, source.core(), account.as_ref(), &view)),
            None,
        )
    }

    #[frb(sync)]
    pub fn merged(&mut self, ticket: i64) -> PlMerged {
        let (outcome, retries) =
            self.ask(|b| b.merged(ticket as u64), (Outcome::Failed, Vec::new()));
        let (outcome, count) = match outcome {
            Outcome::NotConfigured => (PlOutcome::NotConfigured, 0),
            Outcome::Failed => (PlOutcome::Failed, 0),
            Outcome::Synced(count) => (PlOutcome::Synced, index(count)),
        };
        PlMerged {
            outcome,
            count,
            retries,
        }
    }

    #[frb(sync)]
    pub fn refresh_ended(&mut self, ticket: i64) {
        self.ask(|b| b.refresh_ended(ticket as u64), ());
    }
}
