//! Random runs of the playlist book, over a Jellyfin and a Subsonic server
//! with two accounts each. Everything `SyncedPlaylistRepository` waits for
//! (its turn, a save, a server making a change, its answer) ends in random
//! order while playlists are created, edited and deleted, refreshes overlap,
//! and the listener signs in and out. In the runs with faults, saves are
//! refused, requests fail, answers get lost and someone else edits the
//! server.
//!
//! What must hold whatever the order:
//!
//! - a device playlist only goes when the listener deletes it, and no answer
//!   or sign-out touches one;
//! - nothing is ever sent to another account's server playlist;
//! - no two playlists are bound to the same server playlist;
//! - an answer never changes a playlist whose edit is still to be sent;
//! - without faults, an answer never undoes an edit, and a playlist deleted
//!   here is gone from its server too;
//! - once everything has ended and a refresh went through, the synced
//!   playlists are exactly the servers', and nothing is remembered about what
//!   was out;
//! - Dart's copy of the playlists, kept from the steps, is the same.

use std::collections::{BTreeMap, BTreeSet, VecDeque};

use crate::playlist_book::*;
use crate::playlist_status::SyncState;
use crate::playlists::{Key, Remote, Source};
use crate::song_origins::Origins;

/// xorshift64*: small, seeded, and the same on every machine.
struct Rng(u64);

impl Rng {
    fn below(&mut self, n: usize) -> usize {
        self.0 ^= self.0 >> 12;
        self.0 ^= self.0 << 25;
        self.0 ^= self.0 >> 27;
        (self.0.wrapping_mul(0x2545_F491_4F6C_DD1D) >> 33) as usize % n
    }

    fn one_in(&mut self, n: usize) -> bool {
        self.below(n) == 0
    }
}

fn k(text: &str) -> Key {
    text.encode_utf16().collect()
}

const SERVERS: [Source; 2] = [Source::Jellyfin, Source::Subsonic];

/// A playlist on a server.
#[derive(Debug, Clone)]
struct Listed {
    source: Source,
    account: &'static str,
    id: Key,
    name: Key,
    tracks: Vec<Key>,
    /// The playlist here whose create made it.
    made_for: Option<Key>,
}

/// A request to a server, made as the account signed in when it left.
#[derive(Debug, Clone)]
struct Request {
    source: Source,
    account: &'static str,
    what: What,
    /// What the server answered, once it has handled it.
    handled: Option<Reply>,
}

#[derive(Debug, Clone)]
enum What {
    Fetch {
        ticket: u64,
    },
    Create {
        id: Key,
        name: Key,
        tracks: Vec<Key>,
    },
    Rename {
        id: Key,
        remote: Key,
        name: Key,
    },
    Songs {
        id: Key,
        remote: Key,
        tracks: Vec<Key>,
        added: Vec<Key>,
        removed: Vec<Key>,
    },
    Delete {
        ticket: u64,
        remote: Key,
        /// The push it ends, when it is the delete of an orphaned create.
        push: Option<Key>,
    },
}

#[derive(Debug, Clone)]
enum Reply {
    Done,
    Made(Key),
    Lists(Vec<Remote>, Vec<Key>),
    Failed,
}

/// A change waiting for its turn.
#[derive(Debug, Clone)]
enum Job {
    Create { id: Key, target: Source },
    Rename(Key, Key),
    Delete(Key),
    Add(Key, Vec<Key>),
    Remove(Key, Key),
    Restore(Key, Key, Vec<i64>),
    Reorder(Key, i64, i64),
    Clear(Source),
    Merge(u64),
    Pushed { id: Key, failed: bool },
    Created { id: Key, remote: Option<Key> },
    RetryMark(Key),
}

/// A push waiting behind the ones queued before it for its playlist.
#[derive(Debug, Clone)]
enum Queued {
    Create { ticket: u64, name: Key },
    Retry { ticket: u64, rest: Vec<Key> },
    Rename(Key),
    Songs { added: Vec<Key>, removed: Vec<Key> },
}

/// A refresh out: the servers it still has to ask, and the ones it asked.
struct Refreshing {
    left: VecDeque<Source>,
    asked: Vec<Source>,
}

/// What a staged change came with.
#[derive(Default)]
struct Came {
    create: Option<u64>,
    added: Vec<Key>,
    removed: Vec<i64>,
    deleted: Option<Playlist>,
}

struct World {
    rng: Rng,
    faults: bool,
    book: Book,
    /// Dart's copy.
    mirror: Vec<Playlist>,
    turn: VecDeque<Job>,
    saving: Option<(Job, Came, Vec<Playlist>, Vec<Key>)>,
    pushes: BTreeMap<Key, VecDeque<Queued>>,
    out: Vec<Request>,
    refreshes: BTreeMap<u64, Refreshing>,
    lists: Vec<Listed>,
    session: BTreeMap<&'static str, &'static str>,
    deleted: BTreeSet<Key>,
    /// How many times anyone signed in or out: what the calm checks need to
    /// be none.
    moves: usize,
    ids: usize,
}

fn name_of(source: Source) -> &'static str {
    match source {
        Source::Local => "local",
        Source::Jellyfin => "jellyfin",
        Source::Subsonic => "subsonic",
    }
}

fn copied(changed: &Changed, id: Key, before: Option<&Playlist>) -> Playlist {
    let mut playlist = (*changed.playlist).clone();
    playlist.id = id;
    if !changed.tracks {
        playlist.tracks = before.map(|b| b.tracks.clone()).unwrap_or_default();
    }
    if !changed.origins {
        playlist.origins = before.map(|b| b.origins.clone()).unwrap_or_default();
    }
    playlist
}

impl World {
    fn new(seed: u64, faults: bool) -> Self {
        World {
            rng: Rng(seed.wrapping_mul(0x9E37_79B9_7F4A_7C15) | 1),
            faults,
            book: Book::default(),
            mirror: Vec::new(),
            turn: VecDeque::new(),
            saving: None,
            pushes: BTreeMap::new(),
            out: Vec::new(),
            refreshes: BTreeMap::new(),
            lists: Vec::new(),
            session: SERVERS.iter().map(|s| (name_of(*s), "me")).collect(),
            deleted: BTreeSet::new(),
            moves: 0,
            ids: 0,
        }
    }

    fn fresh(&mut self, prefix: &str) -> Key {
        self.ids += 1;
        k(&format!("{prefix}{}", self.ids))
    }

    fn account(&self, source: Source) -> Option<&'static str> {
        self.session.get(name_of(source)).copied()
    }

    fn account_key(&self, source: Source) -> Option<Key> {
        self.account(source).map(k)
    }

    fn fault(&mut self, n: usize) -> bool {
        self.faults && self.rng.one_in(n)
    }

    fn some_songs(&mut self, source: Source) -> Vec<Key> {
        let n = 1 + self.rng.below(2);
        let scheme = source.scheme().unwrap_or("/music/");
        (0..n)
            .map(|_| k(&format!("{scheme}{}", self.rng.below(5))))
            .collect()
    }

    // What the listener, and anyone else, does.

    fn act(&mut self) {
        let any = (!self.mirror.is_empty()).then(|| {
            let at = self.rng.below(self.mirror.len());
            self.mirror[at].clone()
        });
        match (self.rng.below(14), any) {
            (0 | 1, _) => {
                let target = [Source::Local, Source::Jellyfin, Source::Subsonic][self.rng.below(3)];
                let id = self.fresh("p");
                self.turn.push_back(Job::Create { id, target });
            }
            (2, Some(p)) => {
                let name = self.fresh("name");
                self.turn.push_back(Job::Rename(p.id, name));
            }
            (3, Some(p)) => self.turn.push_back(Job::Delete(p.id)),
            (4 | 5, Some(p)) => {
                let songs = self.some_songs(p.source);
                self.turn.push_back(Job::Add(p.id, songs));
            }
            (6, Some(p)) if !p.tracks.is_empty() => {
                let song = p.tracks[self.rng.below(p.tracks.len())].clone();
                let undo = self.rng.one_in(2);
                self.turn.push_back(Job::Remove(p.id.clone(), song.clone()));
                if undo {
                    let at = self.rng.below(4) as i64;
                    self.turn.push_back(Job::Restore(p.id, song, vec![at]));
                }
            }
            (7, Some(p)) => {
                let (from, to) = (self.rng.below(4) as i64, self.rng.below(5) as i64);
                self.turn.push_back(Job::Reorder(p.id, from, to));
            }
            (8..=10, _) => {
                let one = SERVERS[self.rng.below(2)];
                let only = self.rng.one_in(3).then_some(one);
                self.refresh(only);
            }
            (11, _) if self.rng.one_in(2) => self.change_account(),
            (12, _) if self.faults => self.edit_server(),
            _ => {}
        }
    }

    fn change_account(&mut self) {
        let source = SERVERS[self.rng.below(2)];
        self.moves += 1;
        match self.rng.below(3) {
            0 => {
                self.session.remove(name_of(source));
                self.book.signed_out(&[source]);
                self.turn.push_back(Job::Clear(source));
            }
            // Another account may take over with no sign-out in between.
            n => {
                let account = ["me", "you"][n - 1];
                self.session.insert(name_of(source), account);
            }
        }
    }

    fn edit_server(&mut self) {
        let source = SERVERS[self.rng.below(2)];
        let account = ["me", "you"][self.rng.below(2)];
        let songs = self.some_songs(source);
        let name = self.fresh("theirs");
        if self.lists.is_empty() || self.rng.one_in(3) {
            let id = self.fresh(account);
            self.lists.push(Listed {
                source,
                account,
                id,
                name,
                tracks: songs,
                made_for: None,
            });
            return;
        }
        let at = self.rng.below(self.lists.len());
        match self.rng.below(3) {
            0 => {
                self.lists.remove(at);
            }
            1 => self.lists[at].name = name,
            _ => {
                let mut songs = self.some_songs(self.lists[at].source);
                songs.extend(self.lists[at].tracks.clone());
                self.lists[at].tracks = songs;
            }
        }
    }

    // Refreshing.

    fn refresh(&mut self, only: Option<Source>) {
        let connected: Vec<Source> = SERVERS
            .into_iter()
            .filter(|s| self.account(*s).is_some() && only.is_none_or(|o| o == *s))
            .collect();
        if connected.is_empty() {
            return;
        }
        let asks = connected
            .iter()
            .map(|s| (*s, self.account_key(*s)))
            .collect();
        let (ticket, joined) = self.book.refresh(asks);
        if joined {
            assert!(
                self.refreshes.contains_key(&ticket),
                "joined one that is over"
            );
            return;
        }
        self.refreshes.insert(
            ticket,
            Refreshing {
                left: connected.into(),
                asked: Vec::new(),
            },
        );
        self.ask_next(ticket);
    }

    fn ask_next(&mut self, ticket: u64) {
        loop {
            let next = self.refreshes.get_mut(&ticket).unwrap().left.pop_front();
            let Some(source) = next else {
                self.turn.push_back(Job::Merge(ticket));
                return;
            };
            let account = self.account(source);
            if self.book.asks(ticket, source, account.map(k).as_ref()) {
                self.refreshes.get_mut(&ticket).unwrap().asked.push(source);
                self.out.push(Request {
                    source,
                    account: account.unwrap(),
                    what: What::Fetch { ticket },
                    handled: None,
                });
                return;
            }
        }
    }

    // The servers.

    fn send(&mut self, source: Source, what: What) {
        let account = self.account(source).expect("sent while signed out");
        if let What::Rename { remote, .. }
        | What::Songs { remote, .. }
        | What::Delete { remote, .. } = &what
        {
            assert!(
                remote.starts_with(&k(account)),
                "sent to another account's playlist"
            );
        }
        self.out.push(Request {
            source,
            account,
            what,
            handled: None,
        });
    }

    /// The server handles one request.
    fn handle(&mut self, at: usize) {
        let request = self.out[at].clone();
        if self.fault(6) {
            self.out[at].handled = Some(Reply::Failed);
            return;
        }
        let (source, account) = (request.source, request.account);
        let found = |lists: &mut Vec<Listed>, id: &Key| lists.iter().position(|l| l.id == *id);
        let mut reply = match request.what {
            What::Fetch { .. } => {
                let mut lists = Vec::new();
                let mut unread = Vec::new();
                for i in 0..self.lists.len() {
                    let l = self.lists[i].clone();
                    if l.source != source || l.account != account {
                        continue;
                    }
                    if self.fault(8) {
                        unread.push(l.id);
                    } else {
                        lists.push(Remote {
                            remote_id: l.id,
                            name: l.name,
                            tracks: l.tracks,
                        });
                    }
                }
                Reply::Lists(lists, unread)
            }
            What::Create { id, name, tracks } => {
                let remote = self.fresh(account);
                self.lists.push(Listed {
                    source,
                    account,
                    id: remote.clone(),
                    name,
                    tracks,
                    made_for: Some(id),
                });
                Reply::Made(remote)
            }
            What::Rename { remote, name, .. } => match found(&mut self.lists, &remote) {
                Some(i) => {
                    self.lists[i].name = name;
                    Reply::Done
                }
                None => Reply::Failed,
            },
            What::Songs {
                remote,
                tracks,
                added,
                removed,
                ..
            } => match found(&mut self.lists, &remote) {
                Some(i) => {
                    let list = &mut self.lists[i].tracks;
                    if source == Source::Subsonic {
                        *list = tracks;
                    } else {
                        list.retain(|t| !removed.contains(t));
                        list.extend(added);
                    }
                    Reply::Done
                }
                None => Reply::Failed,
            },
            What::Delete { remote, .. } => {
                self.lists.retain(|l| l.id != remote);
                Reply::Done
            }
        };
        // Done, but the answer never makes it back.
        if self.fault(10) {
            reply = Reply::Failed;
        }
        self.out[at].handled = Some(reply);
    }

    /// The answer to one request comes back.
    fn answer(&mut self, at: usize) {
        let request = self.out.remove(at);
        let reply = request.handled.unwrap();
        match request.what {
            What::Fetch { ticket } => {
                let listing = match reply {
                    Reply::Lists(lists, unread) => Some((lists, unread)),
                    _ => None,
                };
                self.book.answered(ticket, request.source, listing);
                self.ask_next(ticket);
            }
            What::Create { id, .. } => {
                let remote = match reply {
                    Reply::Made(remote) => Some(remote),
                    _ => None,
                };
                self.turn.push_back(Job::Created { id, remote });
            }
            What::Rename { id, .. } | What::Songs { id, .. } => {
                let failed = matches!(reply, Reply::Failed);
                self.turn.push_back(Job::Pushed { id, failed });
            }
            What::Delete { ticket, push, .. } => {
                self.book.delete_settled(ticket);
                if let Some(id) = push {
                    self.push_over(&id);
                }
            }
        }
    }

    // The pushes of each playlist, one at a time.

    fn queue(&mut self, id: &Key, push: Queued) {
        self.book.push_queued(id);
        let queue = self.pushes.entry(id.clone()).or_default();
        queue.push_back(push);
        if queue.len() == 1 {
            self.start(id);
        }
    }

    fn start(&mut self, id: &Key) {
        match self.pushes[id][0].clone() {
            Queued::Create { ticket, name } => self.send_create(ticket, id, name, Vec::new()),
            Queued::Retry { .. } => self.turn.push_back(Job::RetryMark(id.clone())),
            Queued::Rename(name) => {
                let source = self.book.get(id).map(|p| p.source);
                let account = source.and_then(|s| self.account_key(s));
                let able = source == Some(Source::Subsonic);
                match self.book.sends(id, account.as_ref(), able) {
                    None => self.push_over(id),
                    Some(remote) => {
                        let id = id.clone();
                        self.send(source.unwrap(), What::Rename { id, remote, name });
                    }
                }
            }
            Queued::Songs { added, removed } => {
                let source = self.book.get(id).map(|p| p.source);
                let account = source.and_then(|s| self.account_key(s));
                match self.book.sends(id, account.as_ref(), true) {
                    None => self.push_over(id),
                    Some(remote) => {
                        let what = What::Songs {
                            id: id.clone(),
                            remote,
                            tracks: self.book.get(id).unwrap().tracks.clone(),
                            added,
                            removed,
                        };
                        self.send(source.unwrap(), what);
                    }
                }
            }
        }
    }

    fn send_create(&mut self, ticket: u64, id: &Key, name: Key, tracks: Vec<Key>) {
        // The gateway is the one its source had when it was queued.
        let source = self.book.create_source(ticket);
        if self
            .book
            .create_sent(ticket, self.account_key(source).as_ref())
        {
            let id = id.clone();
            self.send(source, What::Create { id, name, tracks });
        } else {
            self.push_over(id);
        }
    }

    fn push_over(&mut self, id: &Key) {
        let queue = self.pushes.get_mut(id).unwrap();
        let over = queue.pop_front().unwrap();
        let more = !queue.is_empty();
        if !more {
            self.pushes.remove(id);
        }
        self.book.push_ended(id);
        let mut rest = Vec::new();
        match over {
            Queued::Create { ticket, .. } => self.book.create_ended(ticket),
            Queued::Retry { ticket, rest: left } => {
                self.book.create_ended(ticket);
                rest = left;
            }
            _ => {}
        }
        if more {
            self.start(id);
        }
        self.retry(rest);
    }

    fn retry(&mut self, mut ids: Vec<Key>) {
        while !ids.is_empty() {
            let id = ids.remove(0);
            let Some(source) = self.book.get(&id).map(|p| p.source) else {
                continue;
            };
            let account = self.account_key(source);
            if let Some(ticket) = self.book.retry(&id, account.as_ref()) {
                self.queue(&id, Queued::Retry { ticket, rest: ids });
                return;
            }
        }
    }

    // The turn each change takes.

    fn take_turn(&mut self) {
        let job = self.turn.pop_front().unwrap();
        let view = Origins::default();
        let mut came = Came::default();
        let mut imported = Vec::new();
        let mut next = self.mirror.clone();
        let mut any = false;
        let staged = match &job {
            Job::Create { id, target } => {
                let account = self.account_key(*target);
                let (staged, create) =
                    self.book
                        .create(id.clone(), id.clone(), None, *target, account.as_ref());
                came.create = create;
                Some(staged)
            }
            Job::Rename(id, name) => self.book.rename(id, name.clone(), None),
            Job::Delete(id) => {
                came.deleted = self.book.get(id).cloned();
                self.book.delete(id)
            }
            Job::Add(id, songs) => {
                let (staged, added) = self.book.add(id, songs, &view);
                came.added = added;
                staged
            }
            Job::Remove(id, song) => {
                let (staged, positions) = self.book.remove(id, song);
                came.removed = positions;
                staged
            }
            Job::Restore(id, song, at) => self.book.restore(id, song, at, &view),
            Job::Reorder(id, from, to) => self.book.reorder(id, *from, *to, None),
            Job::Clear(source) => self.book.clear(Some(*source), &view),
            Job::Pushed { id, failed } => {
                let error = failed.then(|| k("failed"));
                self.book.push_answered(id, error)
            }
            Job::Created { id, remote } => {
                let ticket = self.create_ticket(id);
                let error = k("failed");
                self.book
                    .create_answered(ticket, id, remote.as_ref(), Some(&error))
            }
            Job::RetryMark(id) => self.book.retry_marked(id),
            Job::Merge(ticket) => {
                for source in self.refreshes[ticket].asked.clone() {
                    let account = self.account_key(source);
                    if let Some(steps) = self.book.merge(*ticket, source, account.as_ref(), &view) {
                        next = self.steps(&steps, &next, &mut imported, None);
                        any = true;
                    }
                }
                None
            }
        };
        if let Some(steps) = staged {
            let id = match &job {
                Job::Create { id, .. } => Some(id.clone()),
                _ => None,
            };
            next = self.steps(&steps, &next, &mut imported, id);
            any = true;
        }
        if any {
            self.check_change(&job, &next);
            self.saving = Some((job, came, next, imported));
        } else {
            self.after(job, came, false);
        }
    }

    /// Dart's copy after `steps`.
    fn steps(
        &mut self,
        steps: &[Next],
        before: &[Playlist],
        imported: &mut Vec<Key>,
        new: Option<Key>,
    ) -> Vec<Playlist> {
        steps
            .iter()
            .map(|step| {
                let old = step.from.map(|i| &before[i]);
                let Some(changed) = &step.change else {
                    return old.unwrap().clone();
                };
                let id = match (old, &new) {
                    (Some(old), _) => old.id.clone(),
                    (None, Some(id)) => id.clone(),
                    (None, None) => {
                        let id = self.fresh("i");
                        imported.push(id.clone());
                        id
                    }
                };
                copied(changed, id, old)
            })
            .collect()
    }

    fn create_ticket(&self, id: &Key) -> u64 {
        match &self.pushes[id][0] {
            Queued::Create { ticket, .. } | Queued::Retry { ticket, .. } => *ticket,
            other => panic!("a create answered during {other:?}"),
        }
    }

    fn saved(&mut self) {
        let (job, came, next, imported) = self.saving.take().unwrap();
        // What stands even when the disk refuses it.
        let kept = matches!(
            job,
            Job::Clear(_) | Job::Pushed { .. } | Job::Created { .. } | Job::RetryMark(_)
        );
        let refused = self.fault(8);
        if refused && !kept {
            self.book.discard();
            self.refused(job, came);
            return;
        }
        self.book.commit(imported);
        self.mirror = next;
        self.after(job, came, true);
    }

    fn refused(&mut self, job: Job, came: Came) {
        if let Some(ticket) = came.create {
            self.book.create_ended(ticket);
        }
        if let Job::Merge(ticket) = job {
            self.book.refresh_ended(ticket);
            self.refreshes.remove(&ticket);
        }
    }

    fn after(&mut self, job: Job, came: Came, changed: bool) {
        match job {
            Job::Create { id, .. } => {
                if let Some(ticket) = came.create {
                    self.book.create_queued(ticket);
                    let name = id.clone();
                    self.queue(&id, Queued::Create { ticket, name });
                }
            }
            Job::Rename(id, name) => {
                if self.queues(&id, Push::Rename) {
                    self.queue(&id, Queued::Rename(name));
                }
            }
            Job::Delete(id) => {
                let Some(p) = came.deleted else { return };
                self.deleted.insert(id);
                let (source, account) = (p.source, self.account_key(p.source));
                let (owner, remote) = (p.owner.as_ref(), p.remote_id.as_ref());
                let sent = self
                    .book
                    .delete_sent(source, owner, remote, account.as_ref());
                if let Some(ticket) = sent {
                    let remote = p.remote_id.unwrap();
                    let push = None;
                    self.send(
                        source,
                        What::Delete {
                            ticket,
                            remote,
                            push,
                        },
                    );
                }
            }
            Job::Add(id, _) if changed => self.push_songs(&id, came.added, Vec::new()),
            Job::Remove(id, song) if changed => self.push_songs(&id, Vec::new(), vec![song]),
            Job::Restore(id, song, _) if changed => {
                self.push_songs(&id, vec![song], Vec::new());
            }
            Job::Reorder(id, ..) if changed && self.queues(&id, Push::Reorder) => {
                self.push_songs(&id, Vec::new(), Vec::new());
            }
            Job::Merge(ticket) => {
                let (_, retries) = self.book.merged(ticket);
                self.book.refresh_ended(ticket);
                self.refreshes.remove(&ticket);
                self.retry(retries);
            }
            Job::Pushed { id, .. } => self.push_over(&id),
            Job::Created { id, remote } => self.created(&id, remote),
            Job::RetryMark(id) => {
                let ticket = self.create_ticket(&id);
                match self.book.get(&id).cloned() {
                    Some(p) if self.book.awaits_create(&id) => {
                        self.send_create(ticket, &id, p.name, p.tracks);
                    }
                    _ => self.push_over(&id),
                }
            }
            _ => {}
        }
    }

    fn created(&mut self, id: &Key, remote: Option<Key>) {
        let ticket = self.create_ticket(id);
        if let (None, Some(remote)) = (self.book.get(id), remote) {
            let source = self.book.create_source(ticket);
            let account = self.account_key(source);
            let orphan = self.book.create_orphaned(ticket, &remote, account.as_ref());
            if let Some(ticket) = orphan {
                let push = Some(id.clone());
                self.send(
                    source,
                    What::Delete {
                        ticket,
                        remote,
                        push,
                    },
                );
                return;
            }
        }
        self.push_over(id);
    }

    fn queues(&self, id: &Key, push: Push) -> bool {
        let Some(source) = self.book.get(id).map(|p| p.source) else {
            return false;
        };
        let able = push == Push::Songs || source == Source::Subsonic;
        self.book
            .queues(id, push, self.account_key(source).as_ref(), able)
    }

    fn push_songs(&mut self, id: &Key, added: Vec<Key>, removed: Vec<Key>) {
        if self.queues(id, Push::Songs) {
            self.queue(id, Queued::Songs { added, removed });
        }
    }

    // What must hold.

    fn check_change(&self, job: &Job, next: &[Playlist]) {
        let answer = matches!(job, Job::Merge(_));
        let merge_or_clear = answer || matches!(job, Job::Clear(_));
        for p in &self.mirror {
            let after = next.iter().find(|n| n.id == p.id);
            let deleted = matches!(job, Job::Delete(id) if *id == p.id);
            if p.source == Source::Local {
                assert!(deleted || after.is_some(), "a device playlist went");
                assert!(!merge_or_clear || after == Some(p), "one was changed");
            }
            if !answer || !self.pushes.contains_key(&p.id) {
                continue;
            }
            // Another account's goes, whatever is still to be sent.
            if p.owner == self.account_key(p.source) {
                assert_eq!(after, Some(p), "changed with an edit still to send");
            }
        }
        if !answer || self.faults || self.moves > 0 {
            return;
        }
        for p in &self.mirror {
            let after = next.iter().find(|n| n.id == p.id).expect("one went");
            let (mut had, mut has) = (p.tracks.clone(), after.tracks.clone());
            if p.source == Source::Jellyfin {
                // Its order is the server's.
                had.sort();
                has.sort();
            } else {
                assert_eq!(p.name, after.name, "a rename was undone");
            }
            assert_eq!(had, has, "an edit was undone");
        }
    }

    fn check(&self) {
        assert!(
            self.book.playlists().eq(self.mirror.iter()),
            "copies differ"
        );
        let mut bound = BTreeSet::new();
        for p in &self.mirror {
            if let Some(remote) = &p.remote_id {
                assert!(p.source != Source::Local, "a device playlist is bound");
                assert!(bound.insert(remote), "two playlists for one");
            }
        }
    }

    fn step(&mut self) {
        let mut ways = Vec::new();
        if self.saving.is_some() {
            ways.push(usize::MAX);
        } else if !self.turn.is_empty() {
            ways.push(usize::MAX - 1);
        }
        ways.extend(0..self.out.len());
        if ways.is_empty() {
            return;
        }
        match ways[self.rng.below(ways.len())] {
            usize::MAX => self.saved(),
            n if n == usize::MAX - 1 => self.take_turn(),
            at if self.out[at].handled.is_none() => self.handle(at),
            at => self.answer(at),
        }
        self.check();
    }

    fn settle(&mut self) {
        let mut left = 20_000;
        while self.saving.is_some() || !self.turn.is_empty() || !self.out.is_empty() {
            self.step();
            left -= 1;
            assert!(left > 0, "it never ends");
        }
        assert!(self.pushes.is_empty() && self.refreshes.is_empty());
        assert!(self.book.idle(), "something is still remembered");
    }

    fn check_settled(&self) {
        for source in SERVERS {
            let Some(account) = self.account(source) else {
                let left = self.mirror.iter().find(|p| p.source == source);
                assert!(left.is_none(), "one stayed after the sign-out");
                continue;
            };
            let mut here: Vec<_> = self
                .mirror
                .iter()
                .filter(|p| p.source == source)
                .map(|p| {
                    assert_eq!(p.state, SyncState::Synced, "not synced");
                    assert_eq!(p.owner, Some(k(account)), "another account's");
                    (
                        p.remote_id.clone().unwrap(),
                        p.name.clone(),
                        p.tracks.clone(),
                    )
                })
                .collect();
            let mut there: Vec<_> = self
                .lists
                .iter()
                .filter(|l| l.source == source && l.account == account)
                .map(|l| (l.id.clone(), l.name.clone(), l.tracks.clone()))
                .collect();
            here.sort();
            there.sort();
            assert_eq!(here, there, "not what the server has");
        }
    }
}

fn run(seed: u64, faults: bool) {
    let mut world = World::new(seed, faults);
    let steps = 20 + world.rng.below(120);
    for _ in 0..steps {
        if world.rng.one_in(3) {
            world.act();
        } else {
            world.step();
        }
    }
    world.settle();
    if !faults && world.moves == 0 {
        for l in &world.lists {
            let made_for = l.made_for.as_ref().unwrap();
            assert!(!world.deleted.contains(made_for), "a deleted one is left");
        }
    }
    // Everything works again: one refresh sends the failed creates, and
    // another reads what they made.
    world.faults = false;
    world.moves = 1;
    for _ in 0..2 {
        world.refresh(None);
        world.settle();
    }
    world.check_settled();
}

fn runs(faults: bool) {
    // PLAYLIST_RUNS widens the range: rare orders need a --release run of a
    // few hundred thousand.
    let count = std::env::var("PLAYLIST_RUNS")
        .ok()
        .and_then(|n| n.parse().ok())
        .unwrap_or(1500);
    for seed in 0..count {
        if std::panic::catch_unwind(|| run(seed, faults)).is_err() {
            panic!("seed {seed}, faults {faults}");
        }
    }
}

#[test]
fn edits_answers_and_sign_ins_in_any_order_keep_the_playlists_right() {
    runs(false);
}

#[test]
fn and_so_with_failures_and_edits_on_the_server() {
    runs(true);
}
