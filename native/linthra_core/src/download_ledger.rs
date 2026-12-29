//! What `CacheDownloadRepository` (lib/data/repositories/) knows and
//! decides: every offline copy, every row's status, the downloads and
//! pre-caches running, the ones the network policy holds, and what may be
//! evicted for them. Dart does the waiting (the store, the files, the
//! network, the queue for a slot) and asks here before and after each wait,
//! since a removal, a Clear all, a sign-out or another server can land in
//! any of them.
//!
//! A copy is in one of two places. In use, by its cache key (source and id):
//! it plays for its track. Set aside, by its server and its cache key: it
//! came from a server other than the one connected now, where the same id
//! names another song, so it is never served or shown, but still counts
//! toward the limit, may be evicted, and comes back with its server.
//!
//! Each download or pre-cache is an operation with a ticket of its own, so a
//! removal marks exactly the ones running when it lands. One that is
//! canceled saves nothing.
//!
//! What a call changed is left in [Ledger::take_changes], in order, for the
//! copy of it Dart shows and saves.

use std::collections::{HashMap, HashSet};

use crate::cache_eviction::{free_pre_caches, is_evictable, plan, CachedEntry, EvictionRequest};
use crate::download_state::{
    held_action, settle_canceled, CommittedCopy, DownloadStatus, HeldAction,
};
use crate::hash::sha256_hex;
use crate::ordered::OrdMap;

/// Text as Dart has it: UTF-16 code units, so an id is compared exactly.
pub type Text = Vec<u16>;

/// The cache key of `id` from `source`: joined by NUL, which neither can
/// hold, as `CachedTrack.cacheKeyFor` does.
pub fn cache_key(source: Option<&[u16]>, id: &[u16]) -> Text {
    let source = source.unwrap_or_default();
    let mut key = Vec::with_capacity(source.len() + 1 + id.len());
    key.extend_from_slice(source);
    key.push(0);
    key.extend_from_slice(id);
    key
}

/// One offline copy, as `CachedTrack`. Times are microseconds.
#[derive(Debug, Clone, PartialEq, Eq, Default)]
pub struct Copy {
    pub track_id: Text,
    /// Its file in the offline folder; none for an on-device song that is
    /// only marked as kept.
    pub file_name: Option<Text>,
    pub source: Option<Text>,
    pub size_bytes: i64,
    pub cached_at: Option<i64>,
    pub last_accessed: Option<i64>,
    pub pinned: bool,
    pub preloaded: bool,
    /// The server it came from, for a source whose ids only mean something
    /// on one server.
    pub origin: Option<Text>,
}

impl Copy {
    pub fn key(&self) -> Text {
        cache_key(self.source.as_deref(), &self.track_id)
    }

    fn aside_key(&self) -> Text {
        cache_key(self.origin.as_deref(), &self.key())
    }

    pub fn managed(&self) -> bool {
        self.file_name.as_ref().is_some_and(|f| !f.is_empty())
    }

    /// Whether a file of `size` bytes can hold all of it: never an empty
    /// one, nor one shorter than it was when it was saved.
    fn whole_at(&self, size: i64) -> bool {
        size > 0 && size >= self.size_bytes
    }

    /// Whether `other` is this copy, whatever was changed on it since. One
    /// fetched again has the same file name, but isn't the one from before.
    fn is_same_as(&self, other: &Copy) -> bool {
        self.file_name == other.file_name && self.cached_at == other.cached_at
    }

    fn status(&self) -> CommittedCopy {
        if self.preloaded {
            CommittedCopy::PreCache
        } else {
            CommittedCopy::Download
        }
    }
}

/// The server one source is connected to now.
#[derive(Debug, Clone, PartialEq, Eq, Default)]
pub struct Server {
    pub source: Text,
    /// Whether its copies belong to the server they came from.
    pub binds: bool,
    /// None while it is signed out.
    pub current: Option<Text>,
}

/// Whether a copy from `origin` may stand in for its track while `current`
/// is the server connected. One from before servers were recorded may.
pub fn belongs(binds: bool, origin: Option<&[u16]>, current: Option<&[u16]>) -> bool {
    !binds || origin.is_none() || origin == current
}

/// Who a track's provider is signed in as now.
#[derive(Debug, Clone, PartialEq, Eq, Default)]
pub struct Session {
    pub account: Option<Text>,
    pub binds: bool,
    pub server: Option<Text>,
}

/// A saved record and the size of its file now (none when it is gone).
#[derive(Debug, Clone)]
pub struct Saved {
    pub copy: Copy,
    pub size_on_disk: Option<i64>,
}

/// One change, for Dart's copy of the ledger.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Change {
    /// A row's status, or none for a row that is gone.
    Row(Text, Option<DownloadStatus>),
    InUse(Text, Option<Copy>),
    Aside(Text, Option<Copy>),
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Kind {
    Download,
    PreCache,
}

#[derive(Debug)]
struct Operation {
    key: Text,
    kind: Kind,
    /// The account and server it was asked under.
    account: Option<Text>,
    origin: Option<Text>,
    canceled: bool,
    /// It noticed it was canceled and stopped: a fresh request can't take it
    /// back any more.
    abandoned: bool,
    /// Its file is being written.
    writing: bool,
    /// Past its last check, its record being saved: canceling it takes the
    /// copy back out instead of stopping it.
    recording: bool,
    /// Where its row stands, for a request that takes it back.
    phase: Option<DownloadStatus>,
    network_changes: u64,
    /// What it wrote over, while its record is being saved.
    replaced: Option<Copy>,
    /// The copy whose file it is deleting to make room.
    victim: Option<Copy>,
    evicted: bool,
    disk: OnDisk,
}

/// What an operation takes, and took back, of the device's own space.
#[derive(Debug, Default)]
struct OnDisk {
    /// Still to be written, as far as it is known.
    coming: i64,
    /// Freed since the free space it was told was read.
    freed: i64,
    let_in: bool,
    swept: bool,
}

/// What asking for a download starts.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Begun {
    pub ticket: u64,
    /// Whether `ticket` was already running, and answers for this one too.
    pub joined: bool,
}

/// What a download that was let in still needs.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Need {
    Nothing,
    /// It was pre-cached: only its record changes.
    Promotion,
    Fetch,
}

/// How a promotion ended.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Promoted {
    Done,
    /// Its copy was removed meanwhile, and so was the request.
    Canceled,
    /// Its copy was removed meanwhile, but it is still wanted.
    Fetch,
}

/// What a finished operation leaves to do.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Finished {
    /// It was still the one its row belongs to.
    pub current: bool,
    /// It waits for the network from now on.
    pub held: bool,
    /// The connection changed while it was being decided: ask again now.
    pub ask_again: bool,
}

/// What a download needs room for, asked again before each deletion.
#[derive(Debug, Clone, Default)]
pub struct Room {
    pub incoming_bytes: i64,
    pub max_bytes: i64,
    /// Cache keys never to evict, the track playing included.
    pub protect: Vec<Text>,
    /// For a pre-cache: whether its queue is still the one playing, so it
    /// may displace other pre-caches.
    pub may_evict: bool,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum RoomStep {
    /// Delete this file, then ask again.
    Delete(Text),
    /// There is room: write it.
    Write,
    /// Give up quietly.
    Stop,
    /// Nothing safe is left to evict.
    Full,
}

/// How much more of a file arrives before the free space is looked at again,
/// and how much one of unknown size is taken to need.
const DISK_CHECK: i64 = 16 << 20;

/// What stays free on the device: a full disk breaks far more than Linthra.
/// Pre-caching is the app's own idea, so it stops well before.
fn disk_reserve(kind: Kind) -> i64 {
    match kind {
        Kind::Download => 100 << 20,
        Kind::PreCache => 500 << 20,
    }
}

/// Where a file being fetched stands on the device's disk.
#[derive(Debug, Clone, Default)]
pub struct Disk {
    /// Free on the device, as read before the first ask of this check and
    /// again after a [DiskStep::Sweep].
    pub free_bytes: i64,
    pub received: i64,
    pub total: Option<i64>,
    pub protect: Vec<Text>,
    /// As [Room::may_evict].
    pub may_evict: bool,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum DiskStep {
    /// There is room; ask again once this many bytes are there.
    GoOn(i64),
    /// Remove what earlier writes left behind, then ask again.
    Sweep,
    /// Delete this file, then ask again.
    Delete(Text),
    /// Give up quietly.
    Stop,
    /// The device is full, and no pre-cache is left to give way.
    Full,
}

#[derive(Debug, Default)]
pub struct Ledger {
    in_use: OrdMap<Text, Copy>,
    aside: OrdMap<Text, Copy>,
    rows: OrdMap<Text, DownloadStatus>,
    operations: HashMap<u64, Operation>,
    /// The operation each track's row or pre-cache belongs to. A replaced
    /// one lives on in `operations` until it finishes.
    downloading: HashMap<Text, u64>,
    pre_caching: HashMap<Text, u64>,
    /// Requests the network policy holds: the account each was asked under
    /// and the keys it must not evict.
    held: HashMap<Text, (Option<Text>, Vec<Text>)>,
    last_ticket: u64,
    /// Every connection change so far, so one that lands while a request is
    /// being decided isn't missed.
    network_changes: u64,
    /// Copies whose file a clear is deleting: nothing may bring them back.
    clearing: Vec<Copy>,
    changes: Vec<Change>,
}

impl Ledger {
    pub fn take_changes(&mut self) -> Vec<Change> {
        std::mem::take(&mut self.changes)
    }

    fn set_row(&mut self, key: &Text, status: Option<DownloadStatus>) {
        match status {
            None | Some(DownloadStatus::NotDownloaded) => {
                self.rows.remove(key);
                self.changes.push(Change::Row(key.clone(), None));
            }
            Some(s) => {
                self.rows.insert(key.clone(), s);
                self.changes.push(Change::Row(key.clone(), Some(s)));
            }
        }
    }

    /// Where a request leaves the row of `key`: at `status`, unless a
    /// download of it is in use anyway (its server came back while a request
    /// asked on another one was out).
    fn show(&mut self, key: &Text, status: Option<DownloadStatus>) {
        let downloaded = self.in_use.get(key).is_some_and(|copy| !copy.preloaded);
        self.set_row(
            key,
            if downloaded {
                Some(DownloadStatus::Downloaded)
            } else {
                status
            },
        );
    }

    fn put(&mut self, copy: Copy) {
        let key = copy.key();
        self.changes
            .push(Change::InUse(key.clone(), Some(copy.clone())));
        self.in_use.insert(key, copy);
    }

    fn take(&mut self, key: &Text) -> Option<Copy> {
        let copy = self.in_use.remove(key)?;
        self.changes.push(Change::InUse(key.clone(), None));
        Some(copy)
    }

    fn put_aside(&mut self, copy: Copy) {
        let key = copy.aside_key();
        self.changes
            .push(Change::Aside(key.clone(), Some(copy.clone())));
        self.aside.insert(key, copy);
    }

    fn take_aside(&mut self, key: &Text) -> Option<Copy> {
        let copy = self.aside.remove(key)?;
        self.changes.push(Change::Aside(key.clone(), None));
        Some(copy)
    }

    /// Every copy on this device: what counts toward the limit and what may
    /// be evicted.
    fn all(&self) -> impl Iterator<Item = &Copy> {
        self.in_use
            .iter()
            .chain(self.aside.iter())
            .map(|(_, copy)| copy)
    }

    pub fn used_bytes(&self) -> i64 {
        self.all()
            .fold(0i64, |sum, c| sum.saturating_add(c.size_bytes))
    }

    // Loading, and moving between servers.

    /// Takes in the saved records, once, and answers whether they need
    /// saving again. A record whose file is gone or cut short is dropped,
    /// one saved without its size gets it, and one from before sources were
    /// recorded gets the source `catalog` (ids and their sources) has for
    /// its id, when only one does.
    pub fn load(
        &mut self,
        saved: Vec<Saved>,
        catalog: &[(Text, Option<Text>)],
        servers: &[Server],
    ) -> bool {
        let owners = sole_owners(catalog);
        let mut changed = false;
        for Saved {
            mut copy,
            size_on_disk,
        } in saved
        {
            if copy.source.as_ref().is_none_or(Vec::is_empty) {
                if let Some(owner) = owners.get(&copy.track_id).copied().flatten() {
                    copy.source = Some(owner.clone());
                    changed = true;
                }
            }
            if copy.managed() {
                match size_on_disk {
                    Some(size) if copy.whole_at(size) => {
                        if copy.size_bytes == 0 {
                            copy.size_bytes = size;
                            changed = true;
                        }
                    }
                    _ => {
                        changed = true;
                        continue;
                    }
                }
            }
            changed |= adopt(&mut copy, servers);
            if !in_place(&copy, servers) {
                self.put_aside(copy);
                continue;
            }
            // A pre-cache is playable but never a download: it has no row.
            if !copy.preloaded {
                self.set_row(&copy.key(), Some(DownloadStatus::Downloaded));
            }
            self.put(copy);
        }
        changed
    }

    /// Another server is connected, or a provider signed out or in: puts
    /// every copy where it belongs now, and answers whether any moved.
    pub fn servers_changed(&mut self, servers: &[Server]) -> bool {
        let mut changed = false;
        let in_use: Vec<Text> = self.in_use.keys().cloned().collect();
        for key in in_use {
            let Some(mut copy) = self.in_use.get(&key).cloned() else {
                continue;
            };
            let adopted = adopt(&mut copy, servers);
            changed |= adopted;
            if in_place(&copy, servers) {
                if adopted {
                    self.put(copy);
                }
                continue;
            }
            self.take(&key);
            if self.rows.get(&key) == Some(&DownloadStatus::Downloaded) {
                self.set_row(&key, None);
            }
            self.put_aside(copy);
            changed = true;
        }
        let aside: Vec<Text> = self.aside.keys().cloned().collect();
        for aside_key in aside {
            let Some(copy) = self.aside.get(&aside_key) else {
                continue;
            };
            let key = copy.key();
            if !in_place(copy, servers) || self.in_use.contains_key(&key) {
                continue;
            }
            let Some(copy) = self.take_aside(&aside_key) else {
                continue;
            };
            // A request still out for this track was asked on the server just
            // left, so it ends without saving and leaves this row alone.
            if !copy.preloaded {
                self.set_row(&key, Some(DownloadStatus::Downloaded));
            }
            self.put(copy);
            changed = true;
        }
        changed
    }

    // Asking for a download.

    /// Asks for `key` to be downloaded. One already running for it answers
    /// for this one too (taken back if it was canceled), unless it stopped,
    /// or was asked under an account or server that is gone: then it is
    /// dropped and this one starts afresh.
    pub fn begin_download(&mut self, key: Text, now: &Session) -> Begun {
        // Asked for now, so no longer waiting to be asked again.
        self.held.remove(&key);
        if let Some(&ticket) = self.downloading.get(&key) {
            if let Some(op) = self.operations.get_mut(&ticket) {
                let running = !op.abandoned && !(op.canceled && op.recording) && !orphaned(op, now);
                if running {
                    if op.canceled {
                        op.canceled = false;
                        if let Some(phase) = op.phase {
                            self.set_row(&key, Some(phase));
                        }
                    }
                    return Begun {
                        ticket,
                        joined: true,
                    };
                }
                op.canceled = true;
            }
        }
        let ticket = self.start(key.clone(), Kind::Download, now);
        self.downloading.insert(key, ticket);
        Begun {
            ticket,
            joined: false,
        }
    }

    /// Starts a pre-cache of `key`, unless it is already cached, being
    /// downloaded or being pre-cached.
    pub fn begin_pre_cache(&mut self, key: Text, now: &Session) -> Option<u64> {
        if self.in_use.contains_key(&key)
            || self.downloading.contains_key(&key)
            || self.pre_caching.contains_key(&key)
            || self.rows.get(&key) == Some(&DownloadStatus::Downloading)
        {
            return None;
        }
        let ticket = self.start(key.clone(), Kind::PreCache, now);
        self.pre_caching.insert(key, ticket);
        Some(ticket)
    }

    fn start(&mut self, key: Text, kind: Kind, now: &Session) -> u64 {
        self.last_ticket += 1;
        self.operations.insert(
            self.last_ticket,
            Operation {
                key,
                kind,
                account: now.account.clone(),
                origin: if now.binds { now.server.clone() } else { None },
                canceled: false,
                abandoned: false,
                writing: false,
                recording: false,
                phase: None,
                network_changes: self.network_changes,
                replaced: None,
                victim: None,
                evicted: false,
                disk: OnDisk::default(),
            },
        );
        self.last_ticket
    }

    /// Whether `ticket` is the operation its track's row belongs to.
    pub fn is_current(&self, ticket: u64) -> bool {
        self.operations.get(&ticket).is_some_and(|op| {
            let running = match op.kind {
                Kind::Download => &self.downloading,
                Kind::PreCache => &self.pre_caching,
            };
            running.get(&op.key) == Some(&ticket)
        })
    }

    /// Whether `ticket` was canceled, as of now: until it notices, a fresh
    /// request can still take it back.
    pub fn is_canceled(&self, ticket: u64) -> bool {
        self.operations.get(&ticket).is_none_or(|op| op.canceled)
    }

    /// What `ticket` still needs, now the records are loaded.
    pub fn need(&self, ticket: u64) -> Need {
        let Some(op) = self.operations.get(&ticket) else {
            return Need::Nothing;
        };
        // Its copy is another request's, canceled while its record was being
        // saved: a clear is about to take it, so this one brings its own.
        let leaving = self
            .operations
            .values()
            .any(|other| other.key == op.key && other.recording && other.canceled);
        if leaving {
            return Need::Fetch;
        }
        // The copy and not the row: a removal still under way took the copy
        // but hasn't reset the row yet, and a song asked for again then has
        // to be fetched.
        match self.in_use.get(&op.key) {
            Some(copy) if !copy.preloaded => Need::Nothing,
            Some(copy) if copy.managed() => Need::Promotion,
            _ => Need::Fetch,
        }
    }

    /// Moves `ticket` to `status`, and its row with it while it is its own.
    pub fn set_phase(&mut self, ticket: u64, status: DownloadStatus) {
        let current = self.is_current(ticket);
        let Some(op) = self.operations.get_mut(&ticket) else {
            return;
        };
        op.phase = Some(status);
        if current {
            let key = op.key.clone();
            self.show(&key, Some(status));
        }
    }

    /// Whether `ticket` is still worth going on with. The answer is no once
    /// it was canceled, or the account or server it was asked under is gone:
    /// its bytes are the old account's item, and under the same id the new
    /// one may have another song. No is final: it gives up there.
    pub fn still_wanted(&mut self, ticket: u64, now: &Session) -> bool {
        let Some(op) = self.operations.get_mut(&ticket) else {
            return false;
        };
        if orphaned(op, now) {
            op.canceled = true;
        }
        if op.canceled {
            op.abandoned = true;
        }
        !op.canceled
    }

    /// `ticket` was refused (no room, or its record couldn't be saved).
    pub fn refused(&mut self, ticket: u64) {
        self.settle_own(ticket, None);
    }

    /// `ticket` failed. One that was canceled stays gone rather than failed.
    pub fn failed(&mut self, ticket: u64) {
        if self.operations.get(&ticket).is_some_and(|op| !op.canceled) {
            self.settle_own(ticket, Some(DownloadStatus::Failed));
        }
    }

    /// Sets the row of `ticket`'s track, unless another request took it over
    /// and is still running.
    fn settle_own(&mut self, ticket: u64, status: Option<DownloadStatus>) {
        let Some(op) = self.operations.get(&ticket) else {
            return;
        };
        if self.downloading.get(&op.key).is_none_or(|t| *t == ticket) {
            let key = op.key.clone();
            self.show(&key, status);
        }
    }

    /// `ticket` is done, however it went. `held_with` are the keys it must
    /// not evict when the network policy is what stopped it.
    ///
    /// Every way out ends here, so a cancellation is settled here: the step
    /// that noticed it left the row as it was.
    pub fn finish(&mut self, ticket: u64, held_with: Option<Vec<Text>>) -> Finished {
        let current = self.is_current(ticket);
        let Some(op) = self.operations.remove(&ticket) else {
            return Finished {
                current: false,
                held: false,
                ask_again: false,
            };
        };
        if op.kind == Kind::PreCache {
            if current {
                self.pre_caching.remove(&op.key);
            }
            return Finished {
                current,
                held: false,
                ask_again: false,
            };
        }
        if current {
            self.downloading.remove(&op.key);
            if op.canceled {
                let committed = self
                    .in_use
                    .get(&op.key)
                    .map_or(CommittedCopy::Nothing, Copy::status);
                let row = self.rows.get(&op.key).copied();
                if let Some(status) = settle_canceled(row, committed) {
                    self.set_row(&op.key, Some(status));
                }
            }
        }
        let held = match held_with {
            Some(protect) if !op.canceled => {
                self.held.insert(op.key.clone(), (op.account, protect));
                true
            }
            _ => false,
        };
        // Whatever ended it, nothing is left to move its row on.
        let in_flight = matches!(
            self.rows.get(&op.key),
            Some(DownloadStatus::Queued | DownloadStatus::Downloading)
        );
        if in_flight && !self.downloading.contains_key(&op.key) && !self.held.contains_key(&op.key)
        {
            self.show(&op.key, None);
        }
        Finished {
            current,
            held,
            ask_again: held && op.network_changes != self.network_changes,
        }
    }

    // Downloads the network policy holds.

    pub fn network_changed(&mut self) {
        self.network_changes += 1;
    }

    /// Asks again for every held download, given the account each track's
    /// provider is signed in with now. Answers the ones to ask for again,
    /// each with the keys it must not evict; the others are dropped.
    pub fn retry_held(&mut self, accounts: Vec<(Text, Option<Text>)>) -> Vec<(Text, Vec<Text>)> {
        let mut again = Vec::new();
        for (key, account) in accounts {
            let Some((asked_under, protect)) = self.held.remove(&key) else {
                continue;
            };
            match held_action(
                asked_under == account,
                self.downloading.contains_key(&key),
                self.rows.get(&key).copied(),
            ) {
                HeldAction::Retry => again.push((key, protect)),
                HeldAction::Drop => {}
                HeldAction::DropAndReset => self.set_row(&key, None),
            }
        }
        again
    }

    /// A held download that started by itself didn't fit. Nobody is there
    /// to be told, so its row says so.
    pub fn retry_failed(&mut self, key: &Text) {
        self.show(key, Some(DownloadStatus::Failed));
    }

    // Recording copies.

    /// Makes the pre-cached copy of `ticket`'s track a download, used now (a
    /// pre-cache nobody played has no access time, and would be the first
    /// download evicted). False when it was evicted or removed while this
    /// waited: then it has to be fetched.
    pub fn promote(&mut self, ticket: u64, now_us: i64) -> bool {
        let Some(op) = self.operations.get_mut(&ticket) else {
            return false;
        };
        let Some(copy) = self
            .in_use
            .get(&op.key)
            .filter(|c| c.preloaded && c.managed())
        else {
            return false;
        };
        op.replaced = Some(copy.clone());
        let promoted = Copy {
            preloaded: false,
            last_accessed: Some(now_us),
            ..copy.clone()
        };
        self.put(promoted);
        true
    }

    /// The promotion couldn't be saved: it stays the pre-cache the next
    /// launch would find, unless it was removed meanwhile.
    pub fn undo_promotion(&mut self, ticket: u64) {
        let Some(op) = self.operations.get_mut(&ticket) else {
            return;
        };
        let (key, before) = (op.key.clone(), op.replaced.take());
        if let Some(before) = before.filter(|_| self.in_use.contains_key(&key)) {
            self.put(before);
        }
        self.settle_own(ticket, None);
    }

    /// The promotion was saved.
    pub fn promoted(&mut self, ticket: u64) -> Promoted {
        let Some(op) = self.operations.get_mut(&ticket) else {
            return Promoted::Canceled;
        };
        op.replaced = None;
        let key = op.key.clone();
        if self.in_use.contains_key(&key) {
            self.set_row(&key, Some(DownloadStatus::Downloaded));
            Promoted::Done
        } else if op.canceled {
            Promoted::Canceled
        } else {
            Promoted::Fetch
        }
    }

    /// Whether `ticket`, its bytes fetched and its turn come, may be saved.
    /// A pre-cache gives way to a download of the same track.
    pub fn may_commit(&mut self, ticket: u64, now: &Session) -> bool {
        if !self.still_wanted(ticket, now) {
            return false;
        }
        self.operations.get(&ticket).is_some_and(|op| {
            op.kind == Kind::Download
                || !(self.downloading.contains_key(&op.key)
                    || self.in_use.get(&op.key).is_some_and(|c| !c.preloaded))
        })
    }

    /// The next step to make room for `ticket`, worked out afresh from what
    /// is cached now each time: a copy pinned, played or removed while the
    /// last file was being deleted counts as it is. The file the last answer
    /// said to delete is gone.
    ///
    /// Only a copy in use is written over by this one. A copy of the same id
    /// from another server stays next to it, so it still counts.
    pub fn make_room(&mut self, ticket: u64, now: &Session, room: &Room) -> RoomStep {
        self.forget_victim(ticket);
        if !self.still_wanted(ticket, now) {
            return RoomStep::Stop;
        }
        if let Some(op) = self.operations.get_mut(&ticket) {
            // All of it is written by now.
            op.disk.coming = 0;
        }
        let Some(op) = self.operations.get(&ticket) else {
            return RoomStep::Stop;
        };
        let pre_cache = op.kind == Kind::PreCache;
        let keys: Vec<Text> = self.all().map(Copy::key).collect();
        let entries: Vec<CachedEntry> = self
            .all()
            .zip(&keys)
            .enumerate()
            .map(|(i, (copy, key))| CachedEntry {
                replaced: i < self.in_use.len() && *key == op.key,
                ..entry(copy, key)
            })
            .collect();
        let answer = plan(
            &entries,
            &EvictionRequest {
                incoming_bytes: room.incoming_bytes,
                max_bytes: room.max_bytes,
                protected: room.protect.iter().map(Vec::as_slice).collect(),
                only_preloaded: pre_cache,
            },
        );
        if !answer.fits {
            return if pre_cache {
                RoomStep::Stop
            } else {
                RoomStep::Full
            };
        }
        let victim = answer
            .evict
            .first()
            .and_then(|&i| self.all().nth(i))
            .cloned();
        // A pre-cache whose queue moved on may keep its copy in free space,
        // but what it would evict, or already did, is the new queue's.
        if pre_cache && !room.may_evict && (victim.is_some() || op.evicted) {
            return RoomStep::Stop;
        }
        let Some(op) = self.operations.get_mut(&ticket) else {
            return RoomStep::Stop;
        };
        let Some(victim) = victim else {
            op.writing = true;
            return RoomStep::Write;
        };
        let file = victim.file_name.clone().unwrap_or_default();
        op.victim = Some(victim);
        RoomStep::Delete(file)
    }

    /// The file `ticket` was last told to delete is gone.
    fn forget_victim(&mut self, ticket: u64) {
        let Some(op) = self.operations.get_mut(&ticket) else {
            return;
        };
        if let Some(victim) = op.victim.take() {
            op.evicted = true;
            op.disk.freed = op.disk.freed.saturating_add(victim.size_bytes);
            self.deleted(&victim);
        }
    }

    /// The bytes the other operations still have to write, as far as
    /// `kind` has to leave room for them: a download doesn't wait for a
    /// pre-cache, which stops by itself.
    fn coming_beside(&self, ticket: u64, kind: Kind) -> i64 {
        self.operations
            .iter()
            .filter(|(t, op)| **t != ticket && !op.canceled)
            .filter(|(_, op)| kind == Kind::PreCache || op.kind == Kind::Download)
            .fold(0i64, |sum, (_, op)| sum.saturating_add(op.disk.coming))
    }

    /// Whether the device has room for the file `ticket` is fetching, and
    /// what to do when it hasn't: leftovers go first, then pre-caches. Never
    /// a download, unlike under the cache limit: the listener didn't choose
    /// what else fills the disk.
    pub fn disk_step(&mut self, ticket: u64, now: &Session, disk: &Disk) -> DiskStep {
        self.forget_victim(ticket);
        if !self.still_wanted(ticket, now) {
            return DiskStep::Stop;
        }
        let Some(op) = self.operations.get(&ticket) else {
            return DiskStep::Stop;
        };
        let pre_cache = op.kind == Kind::PreCache;
        let coming = disk
            .total
            .map_or(DISK_CHECK, |total| total.saturating_sub(disk.received))
            .max(0);
        // One let in keeps its place: those after it left room for it.
        let beside = if op.disk.let_in && !pre_cache {
            0
        } else {
            self.coming_beside(ticket, op.kind)
        };
        let free = disk.free_bytes.saturating_add(op.disk.freed);
        let short = disk_reserve(op.kind)
            .saturating_add(coming)
            .saturating_add(beside)
            .saturating_sub(free);
        let (swept, evicted) = (op.disk.swept, op.evicted);
        let mut victim = None;
        if short > 0 && (pre_cache || swept) {
            let keys: Vec<Text> = self.all().map(Copy::key).collect();
            let entries: Vec<CachedEntry> =
                self.all().zip(&keys).map(|(c, k)| entry(c, k)).collect();
            let protect = disk.protect.iter().map(Vec::as_slice).collect();
            let (evict, freed) = free_pre_caches(&entries, short, &protect);
            // Nothing is deleted for a file that won't fit anyway.
            if freed < short {
                return if pre_cache {
                    DiskStep::Stop
                } else {
                    DiskStep::Full
                };
            }
            victim = evict.first().and_then(|&i| self.all().nth(i)).cloned();
        }
        if pre_cache && !disk.may_evict && (victim.is_some() || evicted) {
            return DiskStep::Stop;
        }
        let Some(op) = self.operations.get_mut(&ticket) else {
            return DiskStep::Stop;
        };
        if let Some(victim) = victim {
            let file = victim.file_name.clone().unwrap_or_default();
            op.victim = Some(victim);
            return DiskStep::Delete(file);
        }
        op.disk.freed = 0;
        if short > 0 {
            op.disk.swept = true;
            return DiskStep::Sweep;
        }
        op.disk.coming = coming;
        op.disk.let_in = true;
        DiskStep::GoOn(disk.received.saturating_add(DISK_CHECK))
    }

    /// The pre-caches to delete now the limit is `max_bytes`, each to be
    /// asked about with [Ledger::clears] first. Downloads over the limit
    /// stay: only another download takes their place.
    pub fn over_limit(&self, protect: &[Text], max_bytes: i64) -> Vec<Copy> {
        let over = self.used_bytes().saturating_sub(max_bytes);
        if over <= 0 {
            return Vec::new();
        }
        let keys: Vec<Text> = self.all().map(Copy::key).collect();
        let entries: Vec<CachedEntry> = self.all().zip(&keys).map(|(c, k)| entry(c, k)).collect();
        let protect = protect.iter().map(Vec::as_slice).collect();
        let (evict, _) = free_pre_caches(&entries, over, &protect);
        evict
            .into_iter()
            .filter_map(|i| self.all().nth(i).cloned())
            .collect()
    }

    /// `ticket`'s file is written: takes it in, to be saved. False when it
    /// is no longer wanted, and its file has to go unless a copy
    /// [Ledger::uses] it.
    pub fn record(&mut self, ticket: u64, now: &Session, mut copy: Copy) -> bool {
        if !self.still_wanted(ticket, now) {
            return false;
        }
        let Some(op) = self.operations.get_mut(&ticket) else {
            return false;
        };
        op.writing = false;
        op.recording = true;
        let stays = |c: &&Copy| !self.clearing.iter().any(|gone| gone.is_same_as(c));
        op.replaced = self.in_use.get(&op.key).filter(stays).cloned();
        copy.preloaded = op.kind == Kind::PreCache;
        copy.origin = op.origin.clone();
        if copy.preloaded {
            // Not played yet, which also keeps it ahead of played pre-caches
            // in eviction order.
            copy.last_accessed = None;
        }
        self.put(copy);
        true
    }

    /// Whether a copy here plays from `file`. A download given up after it
    /// was written leaves the file then: it wrote the same song over the
    /// copy that had it.
    pub fn uses(&self, file: &Text) -> bool {
        self.all().any(|c| c.file_name.as_ref() == Some(file))
    }

    /// `ticket`'s record in `file` couldn't be saved. Kept, it would look
    /// downloaded until the next launch, which removes a file no record
    /// names, so what it replaced comes back. Answers whether `file` has to
    /// go: not when what it replaced is in that same file, the same song.
    pub fn undo_record(&mut self, ticket: u64, file: &Text) -> bool {
        let Some(op) = self.operations.get_mut(&ticket) else {
            return true;
        };
        let (key, kind) = (op.key.clone(), op.kind);
        // A clear may be deleting the file they share.
        let replaced = op.replaced.take().filter(|before| {
            let gone = |c: &Copy| c.file_name == before.file_name;
            !self.clearing.iter().any(gone)
        });
        let mut remove_file = true;
        // Removed meanwhile, it took its file along, and nothing comes back.
        if self.holds(&key, file) {
            match replaced {
                Some(before) => {
                    remove_file = before.file_name.as_ref() != Some(file);
                    self.put(before);
                }
                None => {
                    self.take(&key);
                }
            }
        }
        if kind == Kind::Download {
            self.settle_own(ticket, None);
        }
        remove_file
    }

    /// `ticket`'s record in `file` was saved.
    pub fn recorded(&mut self, ticket: u64, file: &Text) {
        let Some(op) = self.operations.get_mut(&ticket) else {
            return;
        };
        op.replaced = None;
        // One removed while it was being saved took its file along.
        if op.kind == Kind::Download {
            let key = op.key.clone();
            if self.holds(&key, file) {
                self.set_row(&key, Some(DownloadStatus::Downloaded));
            } else {
                self.settle_own(ticket, None);
            }
        }
    }

    fn holds(&self, key: &Text, file: &Text) -> bool {
        self.in_use
            .get(key)
            .is_some_and(|c| c.file_name.as_ref() == Some(file))
    }

    /// The room a pre-cache may take: what is free under `max_bytes` and on
    /// the device (`free_bytes`, where it is known), plus the pre-caches it
    /// may displace.
    pub fn pre_cache_room(&self, protect: &[Text], max_bytes: i64, free_bytes: Option<i64>) -> i64 {
        let protect: HashSet<&[u16]> = protect.iter().map(Vec::as_slice).collect();
        let reclaimable = self
            .all()
            .filter(|copy| is_evictable(&entry(copy, &copy.key()), &protect, true))
            .fold(0i64, |sum, c| sum.saturating_add(c.size_bytes));
        let under_limit = max_bytes.saturating_sub(self.used_bytes());
        let on_disk = free_bytes.map_or(i64::MAX, |free| {
            free.saturating_sub(disk_reserve(Kind::PreCache))
                .saturating_sub(self.coming_beside(0, Kind::PreCache))
        });
        under_limit.min(on_disk).saturating_add(reclaimable)
    }

    /// The name `ticket`'s file is built from: its source, its id, and for a
    /// copy bound to a server a short hash of that server, so the same id
    /// from another server never writes over it.
    pub fn file_base_name(&self, ticket: u64, source: Option<&[u16]>, id: &[u16]) -> Text {
        let mut name: Text = source.map_or_else(|| utf16("local"), <[u16]>::to_vec);
        name.push(u16::from(b'_'));
        if let Some(origin) = self
            .operations
            .get(&ticket)
            .and_then(|op| op.origin.as_ref())
        {
            let tag = sha256_hex(String::from_utf16_lossy(origin).as_bytes());
            name.extend(utf16(&tag[..12]));
            name.push(u16::from(b'_'));
        }
        name.extend_from_slice(id);
        name
    }

    // On-device songs: a record and no file.

    /// Keeps an on-device song offline, to be saved.
    pub fn keep_on_device(&mut self, copy: Copy) {
        self.put(copy);
    }

    /// Its record was saved, or not. Unsaved, the next launch wouldn't know
    /// of it, so it isn't kept now either. False when it isn't kept.
    pub fn kept_on_device(&mut self, key: &Text, saved: bool) -> bool {
        if !self.in_use.get(key).is_some_and(|c| !c.managed()) {
            return false;
        }
        if saved {
            self.set_row(key, Some(DownloadStatus::Downloaded));
        } else {
            self.take(key);
        }
        saved
    }

    // Removing.

    /// Takes the copy of `key` out, with whatever is running or held for it,
    /// and answers it so its file can be deleted.
    pub fn remove(&mut self, key: &Text) -> Option<Copy> {
        self.held.remove(key);
        let copy = self.take(key);
        for ticket in [self.downloading.get(key), self.pre_caching.get(key)] {
            if let Some(op) = ticket.and_then(|t| self.operations.get_mut(t)) {
                op.canceled = true;
                // Being written over that copy, it loses its file with it.
                op.abandoned |= op.writing && copy.is_some();
            }
        }
        copy
    }

    /// `copy` couldn't be removed after all: it is back, unless another one
    /// took its place. What was held for it is still gone.
    pub fn put_back(&mut self, copy: Copy) {
        let key = copy.key();
        if self.rows.get(&key) == Some(&DownloadStatus::Queued)
            && !self.downloading.contains_key(&key)
        {
            self.set_row(&key, None);
        }
        if !self.in_use.contains_key(&key) {
            self.put(copy);
        }
    }

    /// The removal of `key` is done. A song asked for again since then shows
    /// where that stands instead, down to downloaded.
    pub fn removed(&mut self, key: &Text) {
        let asked_since = self
            .downloading
            .get(key)
            .and_then(|t| self.operations.get(t))
            .filter(|op| !op.canceled);
        // One not that far yet leaves a row waiting for the network as it is,
        // rather than blinking off and on.
        let waiting = Some(DownloadStatus::Queued);
        let phase = asked_since.and_then(|op| {
            op.phase
                .or(waiting.filter(|_| self.rows.get(key).copied() == waiting))
        });
        self.show(key, phase);
    }

    /// Cancels everything running, for a Clear all. An operation running
    /// has no copy saved yet, so nothing in it is pinned.
    pub fn cancel_all(&mut self) {
        for op in self.operations.values_mut() {
            op.canceled = true;
        }
    }

    /// Resets the rows of what [Ledger::cancel_all] canceled (not of one
    /// asked again since) and of what was held, and answers the copies to
    /// delete, those set aside included. A row that reads downloaded goes
    /// with its copy, not here: a pinned one may stay.
    pub fn clear(&mut self, keep_pinned: bool) -> Vec<Copy> {
        let held = std::mem::take(&mut self.held);
        let mut reset: Vec<Text> = self
            .downloading
            .iter()
            .filter(|(_, t)| self.operations.get(t).is_some_and(|op| op.canceled))
            .map(|(key, _)| key.clone())
            .collect();
        reset.extend(
            held.into_keys()
                .filter(|key| !self.downloading.contains_key(key)),
        );
        for key in reset {
            if self
                .rows
                .get(&key)
                .is_some_and(|row| *row != DownloadStatus::Downloaded)
            {
                self.set_row(&key, None);
            }
        }
        self.all()
            .filter(|c| !(keep_pinned && c.pinned))
            .cloned()
            .collect()
    }

    /// Whether the file of `copy`, one [Ledger::clear] answered, is still
    /// there to delete. The song may have been removed and fetched again into
    /// the same file since, and that one isn't the clear's to take. One being
    /// fetched over it right now has the file already: only the record goes.
    pub fn clears(&mut self, copy: &Copy) -> bool {
        let here = self
            .aside
            .get(&copy.aside_key())
            .is_some_and(|c| c.is_same_as(copy))
            || self
                .in_use
                .get(&copy.key())
                .is_some_and(|c| c.is_same_as(copy));
        let key = copy.key();
        let written_over = here
            && self
                .operations
                .values()
                .any(|op| op.writing && op.key == key && op.origin == copy.origin);
        if written_over {
            self.deleted(copy);
        }
        let deletes = here && !written_over;
        if deletes && !self.clearing.iter().any(|c| c.is_same_as(copy)) {
            self.clearing.push(copy.clone());
        }
        deletes
    }

    /// The file of `copy` was just deleted: forgets it wherever it is now,
    /// since a change of server can have moved it meanwhile. Another copy in
    /// its place stays: another server's, or the same song fetched again
    /// since.
    pub fn deleted(&mut self, copy: &Copy) {
        self.clearing.retain(|c| !c.is_same_as(copy));
        let aside_key = copy.aside_key();
        if self
            .aside
            .get(&aside_key)
            .is_some_and(|c| c.is_same_as(copy))
        {
            self.take_aside(&aside_key);
            return;
        }
        let key = copy.key();
        if self.in_use.get(&key).is_none_or(|c| !c.is_same_as(copy)) {
            return;
        }
        self.take(&key);
        // Any other status is the listener's own request for the song, which
        // a pre-cached copy going doesn't change.
        if self.rows.get(&key) == Some(&DownloadStatus::Downloaded) {
            self.set_row(&key, None);
        }
    }

    /// A clear couldn't be saved. Files are gone, and so are their records
    /// at the next launch, but an on-device song's record is all there is:
    /// it would be found kept, so it stays kept.
    pub fn clear_not_saved(&mut self, cleared: Vec<Copy>) {
        for copy in cleared {
            let key = copy.key();
            if copy.managed() || self.in_use.contains_key(&key) {
                continue;
            }
            if !copy.preloaded {
                self.set_row(&key, Some(DownloadStatus::Downloaded));
            }
            self.put(copy);
        }
    }

    // Small changes to a copy.

    /// False when nothing changed.
    pub fn set_pinned(&mut self, key: &Text, pinned: bool) -> bool {
        self.update(key, |copy| {
            std::mem::replace(&mut copy.pinned, pinned) != pinned
        })
    }

    /// False when the track isn't cached.
    pub fn played(&mut self, key: &Text, now_us: i64) -> bool {
        self.update(key, |copy| {
            copy.last_accessed = Some(now_us);
            true
        })
    }

    fn update(&mut self, key: &Text, change: impl FnOnce(&mut Copy) -> bool) -> bool {
        let Some(mut copy) = self.in_use.get(key).cloned() else {
            return false;
        };
        let changed = change(&mut copy);
        if changed {
            self.put(copy);
        }
        changed
    }
}

fn utf16(text: &str) -> Text {
    text.encode_utf16().collect()
}

fn entry<'a>(copy: &Copy, key: &'a [u16]) -> CachedEntry<'a> {
    CachedEntry {
        key,
        managed: copy.managed(),
        size_bytes: copy.size_bytes,
        last_accessed: copy.last_accessed,
        cached_at: copy.cached_at,
        pinned: copy.pinned,
        preloaded: copy.preloaded,
        replaced: false,
    }
}

/// Whether `op` was asked under an account that signed out or was replaced
/// (a download; a pre-cache has its own check), or for a server that isn't
/// the one connected, or was never known.
fn orphaned(op: &Operation, now: &Session) -> bool {
    (now.binds && (op.origin.is_none() || op.origin != now.server))
        || (op.kind == Kind::Download && op.account != now.account)
}

fn server_of<'a>(copy: &Copy, servers: &'a [Server]) -> Option<&'a Server> {
    let source = copy.source.as_ref()?;
    servers.iter().find(|s| s.source == *source && s.binds)
}

/// Gives a bound copy from before servers were recorded the one connected
/// now, which it was made on unless the listener switched before this ran.
fn adopt(copy: &mut Copy, servers: &[Server]) -> bool {
    if copy.origin.is_some() {
        return false;
    }
    copy.origin = server_of(copy, servers).and_then(|s| s.current.clone());
    copy.origin.is_some()
}

fn in_place(copy: &Copy, servers: &[Server]) -> bool {
    server_of(copy, servers)
        .is_none_or(|s| belongs(s.binds, copy.origin.as_deref(), s.current.as_deref()))
}

/// The source of each id in `catalog`, or none for an id two tracks have.
fn sole_owners(catalog: &[(Text, Option<Text>)]) -> HashMap<&Text, Option<&Text>> {
    let mut owners: HashMap<&Text, Option<&Text>> = HashMap::new();
    for (id, source) in catalog {
        owners
            .entry(id)
            .and_modify(|owner| *owner = None)
            .or_insert(source.as_ref());
    }
    owners
}
