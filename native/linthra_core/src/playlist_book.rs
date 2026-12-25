//! What `SyncedPlaylistRepository` (lib/data/repositories/) knows and
//! decides: the playlists, what each edit, server answer and sign-out does
//! to them, which pushes, creates, deletes and refreshes are out, and
//! whether an answer still counts by the time it lands. Dart does the
//! waiting (the store, the servers, the turn each change waits in) and asks
//! here before and after each wait, since an edit, a delete, a sign-out or
//! another account can land in any of them.
//!
//! A change is staged, saved by Dart, then committed: one the disk refuses is
//! dropped with [Book::discard] and nothing of it is left. Only one change is
//! staged at a time, in turn.
//!
//! Every changed playlist gets a new revision, even when nothing on it
//! differs. That is how a refresh tells what happened since it went out from
//! its own older answer.

use std::collections::{HashMap, HashSet};
use std::sync::Arc;

use crate::playlist_status::{
    awaits_create, clean, create_answered, created, failed_create, step, Change, ErrorChange,
    OwnerChange, Status, Step, SyncState,
};
use crate::playlists::{
    add_tracks, migrated, plan_clear, plan_merge, rekeyed, remove_track, reordered, restore_track,
    Action, Catalog, Entry, Key, Merge, Remote, Source,
};
use crate::song_origins::{Origins, SCHEMES};

/// The error of a playlist whose create never answered.
pub const UNFINISHED_CREATE: &str =
    "Linthra closed before the server confirmed this playlist was created.";

/// A playlist, as Dart's `Playlist` but for its times.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Playlist {
    /// Empty on one just imported, until it is committed.
    pub id: Key,
    pub name: Key,
    pub description: Option<Key>,
    pub source: Source,
    pub remote_id: Option<Key>,
    pub tracks: Vec<Key>,
    pub state: SyncState,
    pub error: Option<Key>,
    pub owner: Option<Key>,
    /// Where a device playlist's remote songs were added, by uri, in the
    /// order they were recorded.
    pub origins: Vec<(Key, Key)>,
}

impl Playlist {
    fn is_remote(&self) -> bool {
        self.source != Source::Local
    }

    pub fn status(&self) -> Status {
        Status {
            source: self.source,
            state: self.state,
            error: self.error.is_some(),
            bound: self.remote_id.is_some(),
            owner: self.owner.clone(),
        }
    }

    /// With the standing `change` describes, filled in with the message, the
    /// account and the server id that came with it.
    fn with(&self, change: Change, came: Came) -> Playlist {
        Playlist {
            source: change.source,
            state: change.state,
            error: match change.error {
                ErrorChange::Keep => self.error.clone(),
                ErrorChange::Clear => None,
                ErrorChange::Set => came.error.cloned(),
            },
            owner: match change.owner {
                OwnerChange::Keep => self.owner.clone(),
                OwnerChange::Clear => None,
                OwnerChange::Account => came.account.cloned(),
            },
            remote_id: if change.bind {
                came.remote_id.cloned()
            } else {
                self.remote_id.clone()
            },
            ..self.clone()
        }
    }

    /// After `s`; none when it stays as it is.
    fn stepped(&self, s: Step, came: Came) -> Option<Playlist> {
        step(&self.status(), s).map(|change| self.with(change, came))
    }

    /// This synced playlist, which never reached a server, as the device
    /// playlist it becomes once its account is gone: this device holds the
    /// only copy, so there is nothing to drop it in favour of. Its songs keep
    /// naming its account's.
    fn as_device(&self, view: &Origins) -> Playlist {
        let mut next = self
            .stepped(Step::AsDevice, Came::default())
            .unwrap_or_else(|| self.clone());
        next.origins = Vec::new();
        if let Some(owner) = &self.owner {
            for uri in self.tracks.iter().filter(|uri| view.binds(uri)) {
                record(&mut next.origins, uri, owner);
            }
        }
        next
    }

    /// The entry origins with `added` recorded as made where its provider is
    /// signed in now. Only a device playlist keeps them: a synced one's songs
    /// are its account's.
    fn origins_with(&self, added: &[Key], view: &Origins) -> Vec<(Key, Key)> {
        let mut origins = self.origins.clone();
        if !self.is_remote() {
            for uri in added {
                if let Some(origin) = view.to_record(uri) {
                    record(&mut origins, uri, origin);
                }
            }
        }
        origins
    }
}

/// What came with an answer, for the standing it leaves.
#[derive(Debug, Clone, Copy, Default)]
struct Came<'a> {
    error: Option<&'a Key>,
    account: Option<&'a Key>,
    remote_id: Option<&'a Key>,
}

fn record(origins: &mut Vec<(Key, Key)>, uri: &[u16], origin: &[u16]) {
    match origins.iter_mut().find(|(k, _)| k == uri) {
        Some(entry) => entry.1 = origin.to_vec(),
        None => origins.push((uri.to_vec(), origin.to_vec())),
    }
}

/// One playlist of the staged list, for Dart's copy of it.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Next {
    /// Which playlist of the list before it was; none for a new one.
    pub from: Option<usize>,
    /// None when it stays as it is.
    pub change: Option<Changed>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Changed {
    pub playlist: Arc<Playlist>,
    /// Whether its songs and entry origins differ from the one before.
    pub tracks: bool,
    pub origins: bool,
    /// Its time of last change moves.
    pub touched: bool,
}

pub type Staged = Option<Vec<Next>>;

#[derive(Debug, Clone)]
struct Kept {
    rev: u64,
    playlist: Arc<Playlist>,
}

/// A playlist of the list being staged.
enum Item {
    Same(usize),
    New {
        from: Option<usize>,
        playlist: Arc<Playlist>,
        touched: bool,
    },
}

impl Item {
    fn new(from: Option<usize>, playlist: Playlist, touched: bool) -> Self {
        Item::New {
            from,
            playlist: Arc::new(playlist),
            touched,
        }
    }
}

/// A push of an edit to a synced playlist's server.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Push {
    Rename,
    Reorder,
    Songs,
}

/// A create sent to a server.
#[derive(Debug)]
struct Create {
    source: Source,
    owner: Option<Key>,
    /// Its source's sign-outs when it was queued; none until it is.
    queued: Option<u64>,
    /// And when it was sent.
    sent: u64,
}

/// A server playlist deleted here.
#[derive(Debug, Clone, PartialEq, Eq)]
struct Delete {
    source: Source,
    account: Option<Key>,
    remote_id: Key,
}

/// A provider a refresh asks, under one sign-in: an account can take over
/// without a sign-out in between, so the sign-outs alone don't tell.
#[derive(Debug, Clone, PartialEq, Eq)]
struct Ask {
    source: Source,
    account: Option<Key>,
    sign_outs: u64,
}

/// What a playlist was when a refresh went out.
#[derive(Debug)]
struct Before {
    rev: u64,
    source: Source,
    remote_id: Option<Key>,
    owner: Option<Key>,
}

/// One provider's answer to a refresh.
#[derive(Debug)]
struct Answer {
    source: Source,
    account: Key,
    fetch: i64,
    /// None while it is out.
    listing: Option<(Vec<Remote>, Vec<Key>)>,
}

#[derive(Debug)]
struct Refresh {
    asks: Vec<Ask>,
    before: HashMap<Key, Before>,
    answers: Vec<Answer>,
    failures: usize,
    complete: usize,
    total: usize,
    /// The revisions its merges left, and the fetch each came from.
    merged: Vec<(u64, i64)>,
    /// The playlists whose failed create is sent again after it.
    retries: Vec<Key>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Outcome {
    NotConfigured,
    Failed,
    /// With how many playlists the servers listed.
    Synced(usize),
}

#[derive(Debug, Default)]
pub struct Book {
    list: Vec<Kept>,
    staged: Option<Vec<Kept>>,
    /// The revisions of the staged playlists still to be named.
    imported: Vec<u64>,
    last_rev: u64,
    last_ticket: u64,
    /// How many times each provider was signed out of. An answer asked for
    /// before one is the gone account's.
    sign_outs: HashMap<Source, u64>,
    /// How many pushes of each playlist are queued or out.
    pushes: HashMap<Key, usize>,
    creates: HashMap<u64, Create>,
    /// Numbers the fetches in the order they were sent, so a newer answer can
    /// be told from an older one.
    fetches: i64,
    refreshes: HashMap<u64, Refresh>,
    /// The refresh a new one may join.
    joinable: Option<u64>,
    /// While refreshes overlap, the fetch each revision a merge left came
    /// from: how one tells the other's merge from the listener's edit.
    merged_by: HashMap<u64, i64>,
    /// Server playlists deleted here that a refresh out may still list: none
    /// while the delete is out, then the last fetch sent before it settled.
    deletes: Vec<(Delete, Option<i64>)>,
    delete_tickets: HashMap<u64, Delete>,
}

impl Book {
    fn ticket(&mut self) -> u64 {
        self.last_ticket += 1;
        self.last_ticket
    }

    fn keep(&mut self, playlist: Arc<Playlist>) -> Kept {
        self.last_rev += 1;
        Kept {
            rev: self.last_rev,
            playlist,
        }
    }

    fn sign_outs_of(&self, source: Source) -> u64 {
        self.sign_outs.get(&source).copied().unwrap_or(0)
    }

    fn at(&self, id: &Key) -> Option<usize> {
        self.list.iter().position(|k| k.playlist.id == *id)
    }

    pub fn get(&self, id: &Key) -> Option<&Playlist> {
        self.at(id).map(|i| &*self.list[i].playlist)
    }

    pub fn playlists(&self) -> impl Iterator<Item = &Playlist> {
        self.list.iter().map(|k| &*k.playlist)
    }

    /// Whether nothing is staged or out, and nothing is remembered about what
    /// was.
    #[cfg(test)]
    pub fn idle(&self) -> bool {
        self.staged.is_none()
            && self.imported.is_empty()
            && self.pushes.is_empty()
            && self.creates.is_empty()
            && self.refreshes.is_empty()
            && self.joinable.is_none()
            && self.merged_by.is_empty()
            && self.deletes.is_empty()
            && self.delete_tickets.is_empty()
    }

    // Staging, and what the save made of it.

    /// Stages `items`, made from the playlists.
    fn stage(&mut self, items: Vec<Item>) -> Vec<Next> {
        self.imported.clear();
        self.stage_on(self.list.clone(), items)
    }

    /// Stages `items`, made from `base`.
    fn stage_on(&mut self, base: Vec<Kept>, items: Vec<Item>) -> Vec<Next> {
        let mut list = Vec::with_capacity(items.len());
        let mut next = Vec::with_capacity(items.len());
        for item in items {
            match item {
                Item::Same(i) => {
                    list.push(base[i].clone());
                    next.push(Next {
                        from: Some(i),
                        change: None,
                    });
                }
                Item::New {
                    from,
                    playlist,
                    touched,
                } => {
                    let before = from.map(|i| &base[i].playlist);
                    let kept = self.keep(playlist);
                    next.push(Next {
                        from,
                        change: Some(Changed {
                            tracks: before.is_none_or(|b| b.tracks != kept.playlist.tracks),
                            origins: before.is_none_or(|b| b.origins != kept.playlist.origins),
                            playlist: Arc::clone(&kept.playlist),
                            touched,
                        }),
                    });
                    list.push(kept);
                }
            }
        }
        self.staged = Some(list);
        next
    }

    /// The staged list was saved (or stands whatever the disk says): it is
    /// the playlists now. `ids` name the imported ones, in order.
    pub fn commit(&mut self, ids: Vec<Key>) {
        let Some(mut list) = self.staged.take() else {
            return;
        };
        for (rev, id) in std::mem::take(&mut self.imported).into_iter().zip(ids) {
            if let Some(kept) = list.iter_mut().find(|k| k.rev == rev) {
                Arc::make_mut(&mut kept.playlist).id = id;
            }
        }
        self.list = list;
    }

    /// The staged list couldn't be saved: the playlists stay as they were.
    pub fn discard(&mut self) {
        self.staged = None;
        self.imported.clear();
    }

    /// Stages what `change` makes of the playlist `id`, and whether its time
    /// of last change moves. None when there is no such playlist, or nothing
    /// to change.
    fn edit(
        &mut self,
        id: &Key,
        change: impl FnOnce(&Playlist) -> Option<(Playlist, bool)>,
    ) -> Staged {
        let at = self.at(id)?;
        let (playlist, touched) = change(&self.list[at].playlist)?;
        let mut items: Vec<Item> = (0..self.list.len()).map(Item::Same).collect();
        items[at] = Item::new(Some(at), playlist, touched);
        Some(self.stage(items))
    }

    /// Takes in the stored playlists, once. Answers those that differ from
    /// what was stored: a create still out when the app last closed failed,
    /// no answer is coming.
    pub fn load(&mut self, stored: Vec<Playlist>) -> Vec<Next> {
        let unfinished: Key = UNFINISHED_CREATE.encode_utf16().collect();
        self.list = stored.into_iter().map(|p| self.keep(Arc::new(p))).collect();
        let came = Came {
            error: Some(&unfinished),
            ..Came::default()
        };
        let items = self
            .list
            .iter()
            .enumerate()
            .map(|(i, k)| match k.playlist.stepped(Step::Loaded, came) {
                Some(playlist) => Item::new(Some(i), playlist, false),
                None => Item::Same(i),
            })
            .collect();
        let next = self.stage(items);
        self.commit(Vec::new());
        next
    }

    // The listener's edits.

    /// Stages a new playlist, synced to `target` while signed in there as
    /// `account`. Answers the ticket of the create to send for a synced one.
    pub fn create(
        &mut self,
        id: Key,
        name: Key,
        description: Option<Key>,
        target: Source,
        account: Option<&Key>,
    ) -> (Vec<Next>, Option<u64>) {
        let playlist = Playlist {
            id,
            name,
            description,
            source: Source::Local,
            remote_id: None,
            tracks: Vec::new(),
            state: SyncState::LocalOnly,
            error: None,
            owner: None,
            origins: Vec::new(),
        }
        .with(
            created(target, account.is_some()),
            Came {
                account,
                ..Came::default()
            },
        );
        let create = playlist.is_remote().then(|| self.new_create(&playlist));
        let mut items: Vec<Item> = (0..self.list.len()).map(Item::Same).collect();
        items.push(Item::new(None, playlist, true));
        (self.stage(items), create)
    }

    /// `description`: none keeps it, an empty one takes it away.
    pub fn rename(&mut self, id: &Key, name: Key, description: Option<Key>) -> Staged {
        self.edit(id, |p| {
            let description = match description {
                None => p.description.clone(),
                Some(text) => Some(text).filter(|t| !t.is_empty()),
            };
            let renamed = Playlist {
                name,
                description,
                ..p.clone()
            };
            Some((renamed, true))
        })
    }

    pub fn delete(&mut self, id: &Key) -> Staged {
        self.at(id)?;
        let items = (0..self.list.len())
            .filter(|i| self.list[*i].playlist.id != *id)
            .map(Item::Same)
            .collect();
        Some(self.stage(items))
    }

    /// Adds `uris` at the end, each once. Answers the ones added.
    pub fn add(&mut self, id: &Key, uris: &[Key], view: &Origins) -> (Staged, Vec<Key>) {
        let mut landed = Vec::new();
        let staged = self.edit(id, |p| {
            let (tracks, added) = add_tracks(&p.tracks, uris);
            if added.is_empty() {
                return None;
            }
            let origins = p.origins_with(&added, view);
            landed = added;
            let with = Playlist {
                tracks,
                origins,
                ..p.clone()
            };
            Some((with, true))
        });
        (staged, landed)
    }

    /// Takes every copy of `uri` out. Answers where they stood.
    pub fn remove(&mut self, id: &Key, uri: &Key) -> (Staged, Vec<i64>) {
        let mut stood = Vec::new();
        let staged = self.edit(id, |p| {
            let (positions, tracks) = remove_track(&p.tracks, uri);
            if positions.is_empty() {
                return None;
            }
            stood = positions;
            let listed: HashSet<&Key> = tracks.iter().collect();
            let origins = p.origins.iter().filter(|(k, _)| listed.contains(k));
            let without = Playlist {
                origins: origins.cloned().collect(),
                tracks: tracks.clone(),
                ..p.clone()
            };
            Some((without, true))
        });
        (staged, stood)
    }

    /// Puts `uri` back at `positions`, unless it is there again already.
    pub fn restore(&mut self, id: &Key, uri: &Key, positions: &[i64], view: &Origins) -> Staged {
        if uri.is_empty() || positions.is_empty() {
            return None;
        }
        self.edit(id, |p| {
            let tracks = restore_track(&p.tracks, uri, positions)?;
            let origins = p.origins_with(std::slice::from_ref(uri), view);
            let with = Playlist {
                tracks,
                origins,
                ..p.clone()
            };
            Some((with, true))
        })
    }

    /// Moves a song (see `playlists::reordered`).
    pub fn reorder(&mut self, id: &Key, from: i64, to: i64, shown: Option<&[Key]>) -> Staged {
        self.edit(id, |p| {
            let tracks = reordered(&p.tracks, from, to, shown)?;
            Some((
                Playlist {
                    tracks,
                    ..p.clone()
                },
                true,
            ))
        })
    }

    pub fn mark(&mut self, id: &Key, state: SyncState, error: Option<Key>) -> Staged {
        self.edit(id, |p| {
            Some((
                Playlist {
                    state,
                    error,
                    ..p.clone()
                },
                false,
            ))
        })
    }

    /// Carries a moved local file to its new path in every device playlist
    /// that lists it, in place (where the new path is listed already, the
    /// entry that came first stays). Not an edit: no time moves.
    pub fn reassign(&mut self, from: &Key, to: &Key) -> Staged {
        let mut changed = false;
        let items = self
            .list
            .iter()
            .enumerate()
            .map(|(i, k)| {
                let p = &k.playlist;
                if p.is_remote() {
                    return Item::Same(i);
                }
                let moved = rekeyed(&p.tracks, |t| if t == from { to } else { t }.clone());
                moved.map_or(Item::Same(i), |tracks| {
                    changed = true;
                    Item::new(
                        Some(i),
                        Playlist {
                            tracks,
                            ..(**p).clone()
                        },
                        false,
                    )
                })
            })
            .collect();
        changed.then(|| self.stage(items))
    }

    /// Whether any playlist holds a song, and any device playlist does: old
    /// bare ids to re-key, and those that need the catalog for it.
    pub fn holds_songs(&self) -> (bool, bool) {
        let mut with = self.playlists().filter(|p| !p.tracks.is_empty()).peekable();
        (
            with.peek().is_some(),
            with.any(|p| p.source == Source::Local),
        )
    }

    /// Re-keys the bare ids of a store from before songs were kept by uri
    /// (see `playlists::migrated`).
    pub fn migrate(&mut self, catalog: &Catalog) -> Staged {
        let schemes: Vec<Key> = SCHEMES
            .iter()
            .map(|s| s.prefix())
            .chain(Source::Jellyfin.scheme())
            .map(|s| s.encode_utf16().collect())
            .collect();
        let mut changed = false;
        let items = self
            .list
            .iter()
            .enumerate()
            .map(|(i, k)| {
                let p = &k.playlist;
                let own: Option<Key> = p.source.scheme().map(|s| s.encode_utf16().collect());
                match migrated(&p.tracks, &schemes, own.as_ref(), catalog) {
                    None => Item::Same(i),
                    Some(tracks) => {
                        changed = true;
                        Item::new(
                            Some(i),
                            Playlist {
                                tracks,
                                ..(**p).clone()
                            },
                            false,
                        )
                    }
                }
            })
            .collect();
        changed.then(|| self.stage(items))
    }

    // Signing out.

    /// Someone signed out of each of `sources`: what was asked of them
    /// before is the gone account's.
    pub fn signed_out(&mut self, sources: &[Source]) {
        for source in sources {
            *self.sign_outs.entry(*source).or_insert(0) += 1;
        }
    }

    /// Drops `source`'s synced playlists (every provider's when none). One
    /// that never reached its server stays, as a device playlist.
    pub fn clear(&mut self, source: Option<Source>, view: &Origins) -> Staged {
        let current: Vec<(Source, bool)> = self
            .playlists()
            .map(|p| (p.source, p.remote_id.is_some()))
            .collect();
        let actions = plan_clear(&current, source)?;
        let items = actions
            .iter()
            .enumerate()
            .filter_map(|(i, action)| match action {
                Action::Keep => Some(Item::Same(i)),
                Action::AsDevice => Some(Item::new(
                    Some(i),
                    self.list[i].playlist.as_device(view),
                    true,
                )),
                _ => None,
            })
            .collect();
        Some(self.stage(items))
    }

    // Pushing edits.

    /// Whether an edit of `id` is worth queueing a push for. `account` is
    /// the one its provider is signed in to now, and `able` whether that
    /// provider takes this kind of push.
    ///
    /// A song edit waits in the queue even with no server id yet, since the
    /// create before it may bring one.
    pub fn queues(&self, id: &Key, push: Push, account: Option<&Key>, able: bool) -> bool {
        self.get(id).is_some_and(|p| {
            p.is_remote()
                && match push {
                    Push::Songs => true,
                    Push::Rename => able && belongs_to(p, account),
                    Push::Reorder => able && belongs_to(p, account) && p.remote_id.is_some(),
                }
        })
    }

    /// The server playlist to push `id` to, its turn come. None when it has
    /// none, or belongs to an account that isn't the one signed in: a server
    /// id only means something on its own account's server.
    pub fn sends(&self, id: &Key, account: Option<&Key>, able: bool) -> Option<Key> {
        let p = self.get(id)?;
        (able && p.is_remote() && belongs_to(p, account))
            .then(|| p.remote_id.clone())
            .flatten()
    }

    /// A push of `id` is queued. A refresh leaves it alone until it ended:
    /// the answer may be from before it.
    pub fn push_queued(&mut self, id: &Key) {
        *self.pushes.entry(id.clone()).or_insert(0) += 1;
    }

    pub fn push_ended(&mut self, id: &Key) {
        if let Some(out) = self.pushes.get_mut(id) {
            *out -= 1;
            if *out == 0 {
                self.pushes.remove(id);
            }
        }
    }

    /// The push of `id` landed, or failed with `error`.
    pub fn push_answered(&mut self, id: &Key, error: Option<Key>) -> Staged {
        let s = if error.is_some() {
            Step::PushFailed
        } else {
            Step::PushLanded
        };
        let came = Came {
            error: error.as_ref(),
            ..Came::default()
        };
        self.edit(id, |p| p.stepped(s, came).map(|p| (p, false)))
    }

    // Creates.

    fn new_create(&mut self, playlist: &Playlist) -> u64 {
        let ticket = self.ticket();
        self.creates.insert(
            ticket,
            Create {
                source: playlist.source,
                owner: playlist.owner.clone(),
                queued: None,
                sent: 0,
            },
        );
        ticket
    }

    /// The create `ticket` is on its way, until [Book::create_ended]: what is
    /// new on that server meanwhile may be its copy, so it isn't imported.
    pub fn create_queued(&mut self, ticket: u64) {
        let Some(source) = self.creates.get(&ticket).map(|c| c.source) else {
            return;
        };
        let sign_outs = self.sign_outs_of(source);
        if let Some(create) = self.creates.get_mut(&ticket) {
            create.queued = Some(sign_outs);
        }
    }

    #[cfg(test)]
    pub fn create_source(&self, ticket: u64) -> Source {
        self.creates[&ticket].source
    }

    pub fn create_ended(&mut self, ticket: u64) {
        self.creates.remove(&ticket);
    }

    /// Whether to send the create `ticket` now. Not when someone else signed
    /// in since: the playlist isn't theirs to have.
    pub fn create_sent(&mut self, ticket: u64, account: Option<&Key>) -> bool {
        let Some(source) = self.creates.get(&ticket).map(|c| c.source) else {
            return false;
        };
        let sign_outs = self.sign_outs_of(source);
        let Some(create) = self.creates.get_mut(&ticket) else {
            return false;
        };
        create.sent = sign_outs;
        create.owner.as_ref() == account
    }

    /// The create `ticket` of `id` answered: the server id it got, or the
    /// error it failed with. Nothing changes when the answer is about an
    /// account that is gone.
    pub fn create_answered(
        &mut self,
        ticket: u64,
        id: &Key,
        remote_id: Option<&Key>,
        error: Option<&Key>,
    ) -> Staged {
        let create = self.creates.get(&ticket)?;
        let signed_out = self.sign_outs_of(create.source) != create.sent;
        let (source, owner) = (create.source, create.owner.clone());
        self.edit(id, |p| {
            let change = create_answered(
                &p.status(),
                source,
                owner.as_ref(),
                signed_out,
                remote_id.is_some(),
            )?;
            let came = Came {
                error,
                remote_id,
                account: None,
            };
            Some((p.with(change, came), false))
        })
    }

    /// The playlist of the create `ticket` was deleted while the server made
    /// it as `remote_id`. That delete had no server id to send, so it goes
    /// now: answers its ticket. None when another account is signed in, or
    /// this one signed out since: it stays there, as a sign-out leaves it.
    pub fn create_orphaned(
        &mut self,
        ticket: u64,
        remote_id: &Key,
        account: Option<&Key>,
    ) -> Option<u64> {
        let create = self.creates.get(&ticket)?;
        if self.sign_outs_of(create.source) != create.sent || create.owner.as_ref() != account {
            return None;
        }
        let delete = Delete {
            source: create.source,
            account: create.owner.clone(),
            remote_id: remote_id.clone(),
        };
        Some(self.delete_out(delete))
    }

    /// The failed create of `id` is to be sent again: its ticket, or none
    /// when it isn't one any more, or its account isn't signed in.
    pub fn retry(&mut self, id: &Key, account: Option<&Key>) -> Option<u64> {
        let p = self.get(id)?.clone();
        if !uncreated(&p.status()) || !belongs_to(&p, account) {
            return None;
        }
        let ticket = self.new_create(&p);
        self.create_queued(ticket);
        Some(ticket)
    }

    /// Its turn to push has come: marks `id` as being created again.
    pub fn retry_marked(&mut self, id: &Key) -> Staged {
        self.edit(id, |p| {
            p.stepped(Step::RetryCreate, Came::default())
                .map(|p| (p, false))
        })
    }

    /// Whether `id` is still there and waits for its create.
    pub fn awaits_create(&self, id: &Key) -> bool {
        self.get(id).is_some_and(|p| awaits_create(&p.status()))
    }

    // Deletes.

    fn delete_out(&mut self, delete: Delete) -> u64 {
        let ticket = self.ticket();
        match self.deletes.iter_mut().find(|(d, _)| *d == delete) {
            Some(entry) => entry.1 = None,
            None => self.deletes.push((delete.clone(), None)),
        }
        self.delete_tickets.insert(ticket, delete);
        ticket
    }

    /// The server delete to send for a playlist deleted here, as its ticket.
    /// None for one with no server copy, or whose account isn't the one
    /// signed in now.
    pub fn delete_sent(
        &mut self,
        source: Source,
        owner: Option<&Key>,
        remote_id: Option<&Key>,
        account: Option<&Key>,
    ) -> Option<u64> {
        if source == Source::Local || account.is_none() || owner != account {
            return None;
        }
        let delete = Delete {
            source,
            account: owner.cloned(),
            remote_id: remote_id?.clone(),
        };
        Some(self.delete_out(delete))
    }

    /// The delete `ticket` landed or failed. A refresh that asked the server
    /// before this may still list it; one that asks after won't, unless the
    /// delete failed: then it is back.
    pub fn delete_settled(&mut self, ticket: u64) {
        let Some(delete) = self.delete_tickets.remove(&ticket) else {
            return;
        };
        if self.refreshes.is_empty() {
            self.deletes.retain(|(d, _)| *d != delete);
        } else if let Some(entry) = self.deletes.iter_mut().find(|(d, _)| *d == delete) {
            entry.1 = Some(self.fetches);
        }
    }

    // Refreshing.

    /// Starts a refresh of each of `connected`, or joins the one out when it
    /// asks exactly those under the same sign-ins: one from before a sign-in
    /// or a sign-out would answer for the wrong accounts. Answers its ticket
    /// and whether it was joined.
    pub fn refresh(&mut self, connected: Vec<(Source, Option<Key>)>) -> (u64, bool) {
        let asks: Vec<Ask> = connected
            .into_iter()
            .map(|(source, account)| Ask {
                source,
                account,
                sign_outs: self.sign_outs_of(source),
            })
            .collect();
        if let Some(ticket) = self.joinable {
            if self.refreshes.get(&ticket).is_some_and(|r| r.asks == asks) {
                return (ticket, true);
            }
        }
        let before = self
            .list
            .iter()
            .map(|k| {
                let p = &k.playlist;
                let before = Before {
                    rev: k.rev,
                    source: p.source,
                    remote_id: p.remote_id.clone(),
                    owner: p.owner.clone(),
                };
                (p.id.clone(), before)
            })
            .collect();
        let ticket = self.ticket();
        self.refreshes.insert(
            ticket,
            Refresh {
                asks,
                before,
                answers: Vec::new(),
                failures: 0,
                complete: 0,
                total: 0,
                merged: Vec::new(),
                retries: Vec::new(),
            },
        );
        self.joinable = Some(ticket);
        (ticket, false)
    }

    /// Whether `source` was signed out of since the refresh `ticket` started.
    fn signed_out_since(&self, ticket: u64, source: Source) -> bool {
        let asked = self
            .refreshes
            .get(&ticket)
            .and_then(|r| r.asks.iter().find(|a| a.source == source));
        asked.is_none_or(|a| a.sign_outs != self.sign_outs_of(source))
    }

    /// Whether the refresh `ticket` asks `source` now, signed in to
    /// `account` (none when it isn't): not when it was signed out of while an
    /// earlier provider answered.
    pub fn asks(&mut self, ticket: u64, source: Source, account: Option<&Key>) -> bool {
        let Some(account) = account else {
            return false;
        };
        if self.signed_out_since(ticket, source) {
            return false;
        }
        let Some(refresh) = self.refreshes.get_mut(&ticket) else {
            return false;
        };
        self.fetches += 1;
        refresh.answers.push(Answer {
            source,
            account: account.clone(),
            fetch: self.fetches,
            listing: None,
        });
        true
    }

    /// `source` answered the refresh `ticket`: what it lists, and the ids of
    /// the playlists it lists but couldn't read. None when it failed.
    pub fn answered(
        &mut self,
        ticket: u64,
        source: Source,
        listing: Option<(Vec<Remote>, Vec<Key>)>,
    ) {
        let Some(refresh) = self.refreshes.get_mut(&ticket) else {
            return;
        };
        if listing.is_none() {
            refresh.failures += 1;
        }
        if let Some(answer) = refresh.answers.iter_mut().find(|a| a.source == source) {
            answer.listing = listing;
        }
    }

    /// Stages the answer of `source` to the refresh `ticket`, on top of the
    /// ones staged before it. `account` is the one signed in now: an answer
    /// to a gone account is dropped.
    ///
    /// The server is the truth for synced playlists, but only as of the
    /// fetch: one the listener created, edited or deleted since is newer (see
    /// `playlists::plan_merge`).
    pub fn merge(
        &mut self,
        ticket: u64,
        source: Source,
        account: Option<&Key>,
        view: &Origins,
    ) -> Staged {
        let signed_out = self.signed_out_since(ticket, source);
        let refresh = self.refreshes.get_mut(&ticket)?;
        let at = refresh.answers.iter().position(|a| a.source == source)?;
        let answer = refresh.answers.remove(at);
        let (remote, unread) = answer.listing?;
        if signed_out || Some(&answer.account) != account {
            return None;
        }
        refresh.total += remote.len();
        if unread.is_empty() {
            refresh.complete += 1;
        } else {
            // What it read is merged, but it couldn't read all it lists:
            // reported like a provider that couldn't be reached.
            refresh.failures += 1;
        }

        let creating = self.creates.values().any(|c| {
            c.source == source
                && c.queued == Some(self.sign_outs_of(source))
                && c.owner.as_ref() == Some(&answer.account)
        });
        let deletes: Vec<(Key, Option<i64>)> = self
            .deletes
            .iter()
            .filter(|(d, _)| d.source == source && d.account.as_ref() == Some(&answer.account))
            .map(|(d, settled)| (d.remote_id.clone(), *settled))
            .collect();
        let refresh = self.refreshes.get(&ticket)?;
        let current = self.staged.as_ref().unwrap_or(&self.list);
        let entries: Vec<Entry> = current.iter().map(|k| self.entry(k, refresh)).collect();
        let before: Vec<_> = refresh
            .before
            .values()
            .map(|b| (b.source, b.remote_id.clone(), b.owner.clone()))
            .collect();
        let plan = plan_merge(
            &entries,
            &Merge {
                source,
                account: &answer.account,
                answer: &remote,
                unread: &unread,
                before: &before,
                fetch: answer.fetch,
                creating,
                deletes: &deletes,
            },
        );

        let mut items = Vec::with_capacity(plan.actions.len() + plan.imports.len());
        // The revision each adopted or imported playlist has: known for one
        // left as it is, and by its place among the staged for the rest.
        let mut merged = Vec::new();
        let mut placed = Vec::new();
        let mut retries = Vec::new();
        for (i, action) in plan.actions.iter().enumerate() {
            let p = &current[i].playlist;
            match action {
                Action::Keep => items.push(Item::Same(i)),
                Action::Drop => {}
                Action::AsDevice => items.push(Item::new(Some(i), p.as_device(view), true)),
                Action::Retry => {
                    retries.push(p.id.clone());
                    items.push(Item::Same(i));
                }
                Action::Adopt { changed: false, .. } => {
                    merged.push((current[i].rev, answer.fetch));
                    items.push(Item::Same(i));
                }
                Action::Adopt { remote: r, .. } => {
                    placed.push(items.len());
                    items.push(Item::new(
                        Some(i),
                        adopted(p, &remote[*r], &answer.account),
                        true,
                    ));
                }
            }
        }
        for i in &plan.imports {
            placed.push(items.len());
            items.push(Item::new(
                None,
                imported(&remote[*i], source, &answer.account),
                true,
            ));
        }
        let next = plan.changed.then(|| {
            let base = self.staged.take().unwrap_or_else(|| self.list.clone());
            self.stage_on(base, items)
        });
        if let Some(staged) = self.staged.as_ref().filter(|_| next.is_some()) {
            merged.extend(placed.iter().map(|at| (staged[*at].rev, answer.fetch)));
            let first = staged.len() - plan.imports.len();
            self.imported.extend(staged[first..].iter().map(|k| k.rev));
        }
        if let Some(refresh) = self.refreshes.get_mut(&ticket) {
            refresh.merged.extend(merged);
            refresh.retries.extend(retries);
        }
        next
    }

    fn entry(&self, kept: &Kept, refresh: &Refresh) -> Entry {
        let p = &kept.playlist;
        let status = p.status();
        Entry {
            source: p.source,
            owner: p.owner.clone(),
            remote_id: p.remote_id.clone(),
            pushing: self.pushes.contains_key(&p.id),
            merged_by: self.merged_by.get(&kept.rev).copied(),
            edited: refresh.before.get(&p.id).map(|b| b.rev) != Some(kept.rev),
            name: p.name.clone(),
            tracks: p.tracks.clone(),
            clean: clean(&status),
            failed_create: uncreated(&status),
        }
    }

    /// What the refresh `ticket` merged is committed. Answers how it went,
    /// and the playlists whose failed create is to be sent again.
    pub fn merged(&mut self, ticket: u64) -> (Outcome, Vec<Key>) {
        let overlaps = self.refreshes.len() > 1;
        let Some(refresh) = self.refreshes.get_mut(&ticket) else {
            return (Outcome::Failed, Vec::new());
        };
        if overlaps {
            // Another one is out, and will ask what set these.
            self.merged_by.extend(refresh.merged.drain(..));
        }
        let outcome = if refresh.complete > 0 {
            Outcome::Synced(refresh.total)
        } else if refresh.failures > 0 {
            Outcome::Failed
        } else {
            Outcome::NotConfigured
        };
        (outcome, std::mem::take(&mut refresh.retries))
    }

    /// The refresh `ticket` is over, however it went.
    pub fn refresh_ended(&mut self, ticket: u64) {
        self.refreshes.remove(&ticket);
        if self.joinable == Some(ticket) {
            self.joinable = None;
        }
        if self.refreshes.is_empty() {
            self.merged_by.clear();
            self.deletes.retain(|(_, settled)| settled.is_none());
        }
    }
}

/// Whether `p` belongs to the account signed in now. Never one from before
/// accounts were recorded: nothing of it is pushed until a refresh adopts it.
fn belongs_to(p: &Playlist, account: Option<&Key>) -> bool {
    account.is_some() && p.owner.as_ref() == account
}

/// Whether a synced playlist's create failed, or was never sent (someone else
/// was signed in when its turn came). One still out reads the same, but keeps
/// its playlist's pushes busy, and so out of a merge.
fn uncreated(s: &Status) -> bool {
    failed_create(s) || (s.source != Source::Local && awaits_create(s))
}

/// `p` with the server's name and songs, as `account`'s. A create that
/// landed after all (its answer never came back) has no server id yet: the
/// copy found is that create, so it binds to it.
fn adopted(p: &Playlist, r: &Remote, account: &Key) -> Playlist {
    let came = Came {
        account: Some(account),
        remote_id: Some(&r.remote_id),
        error: None,
    };
    Playlist {
        name: r.name.clone(),
        tracks: r.tracks.clone(),
        ..p.stepped(Step::Adopted, came).unwrap_or_else(|| p.clone())
    }
}

fn imported(r: &Remote, source: Source, account: &Key) -> Playlist {
    Playlist {
        id: Key::new(),
        name: r.name.clone(),
        description: None,
        source,
        remote_id: Some(r.remote_id.clone()),
        tracks: r.tracks.clone(),
        state: SyncState::Synced,
        error: None,
        owner: Some(account.clone()),
        origins: Vec::new(),
    }
}
