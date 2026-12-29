//! Random runs of the download ledger, with everything
//! `CacheDownloadRepository` waits for (the network, a body, a deletion, a
//! save) ending in random order, or failing, while songs are asked for,
//! warmed, removed, pinned and played, the cache is cleared, and the
//! listener moves between servers and accounts.
//!
//! What must hold whatever the order:
//!
//! - a pinned song, or the one playing, is never evicted, and a pre-cache
//!   never evicts a download;
//! - the cache never goes over the limit a download was fitted under;
//! - bytes fetched from one server or account never play for another;
//! - once everything has ended, every record has its file and every file its
//!   record, a row reads downloaded exactly when its download is there, and
//!   none is stuck at queued (unless held) or downloading;
//! - Dart's copy of the ledger, kept from its changes, is the same.

use std::collections::{BTreeMap, BTreeSet};

use crate::download_ledger::*;
use crate::download_state::DownloadStatus;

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

fn t(text: &str) -> Text {
    text.encode_utf16().collect()
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
struct Song {
    source: &'static str,
    id: &'static str,
}

impl Song {
    fn key(self) -> Text {
        cache_key(Some(&t(self.source)), &t(self.id))
    }

    fn size(self) -> i64 {
        60 + 40 * i64::from(self.id.as_bytes()[0] % 4)
    }
}

/// Who a file was fetched as: the bytes of the same id differ by server.
type FetchedFrom = (&'static str, Option<&'static str>);

/// Where an operation waits, each an `await` in the Dart repository.
#[derive(Debug, Clone, PartialEq, Eq)]
enum Wait {
    Started,
    PromotionTurn,
    PromotionSaved,
    Network,
    Slot,
    Body,
    DiskTurn,
    DiskFreed,
    CommitTurn,
    Limit,
    Evicted,
    Published(Text),
    RecordSaved(Text),
}

struct Fetch {
    ticket: u64,
    song: Song,
    pre_cache: bool,
    from: FetchedFrom,
    limit: i64,
    wait: Wait,
}

/// A removal or a clear, which don't wait for their turn to commit.
enum Removal {
    Deleted(Song),
    Saved(Song),
    /// Its copies, the next one, and whether the one before was deleted.
    Clearing(Vec<Copy>, usize, bool),
    Cleared(Vec<Copy>),
    /// As a clear, for a lower limit, but in its turn to commit.
    Trimming(Vec<Copy>, usize, bool),
}

/// Holds the turn to commit while the cache is trimmed. No ticket is 0.
const TRIM: u64 = 0;

struct World {
    rng: Rng,
    ledger: Ledger,
    fetches: Vec<Fetch>,
    removals: Vec<Removal>,
    /// The ticket committing now.
    committing: Option<u64>,
    held: Vec<Song>,
    disk: BTreeMap<Text, FetchedFrom>,
    server: Option<&'static str>,
    account: &'static str,
    playing: Option<Song>,
    limit: i64,
    /// Taken on the device by everything else.
    others: i64,
    faults: bool,
    clock: i64,
    rows: BTreeMap<Text, DownloadStatus>,
    in_use: BTreeMap<Text, Copy>,
    aside: BTreeMap<Text, Copy>,
}

const IDS: [&str; 5] = ["a", "b", "c", "d", "e"];

impl World {
    fn new(seed: u64, faults: bool) -> Self {
        World {
            rng: Rng(seed.wrapping_mul(0x9E37_79B9_7F4A_7C15) | 1),
            ledger: Ledger::default(),
            fetches: Vec::new(),
            removals: Vec::new(),
            committing: None,
            held: Vec::new(),
            disk: BTreeMap::new(),
            server: Some("home"),
            account: "me",
            playing: None,
            limit: 400,
            others: 0,
            faults,
            clock: 0,
            rows: BTreeMap::new(),
            in_use: BTreeMap::new(),
            aside: BTreeMap::new(),
        }
    }

    fn song(&mut self) -> Song {
        Song {
            source: ["plex", "jellyfin"][self.rng.below(2)],
            id: IDS[self.rng.below(IDS.len())],
        }
    }

    fn session(&self, song: Song) -> Session {
        let binds = song.source == "plex";
        Session {
            account: Some(t(self.account)),
            binds,
            server: self.server.filter(|_| binds).map(t),
        }
    }

    fn servers(&self) -> Vec<Server> {
        vec![Server {
            source: t("plex"),
            binds: true,
            current: self.server.map(t),
        }]
    }

    fn fails(&mut self) -> bool {
        self.faults && self.rng.one_in(8)
    }

    fn sync(&mut self) {
        for change in self.ledger.take_changes() {
            match change {
                Change::Row(key, None) => drop(self.rows.remove(&key)),
                Change::Row(key, Some(s)) => drop(self.rows.insert(key, s)),
                Change::InUse(key, None) => drop(self.in_use.remove(&key)),
                Change::InUse(key, Some(c)) => drop(self.in_use.insert(key, c)),
                Change::Aside(key, None) => drop(self.aside.remove(&key)),
                Change::Aside(key, Some(c)) => drop(self.aside.insert(key, c)),
            }
        }
    }

    fn start(&mut self, song: Song, ticket: u64, pre_cache: bool) {
        self.fetches.push(Fetch {
            ticket,
            song,
            pre_cache,
            from: (self.account, None),
            limit: 0,
            wait: Wait::Started,
        });
    }

    fn ask(&mut self, song: Song) {
        self.held.retain(|s| *s != song);
        let begun = self.ledger.begin_download(song.key(), &self.session(song));
        if begun.joined {
            assert!(self.fetches.iter().any(|f| f.ticket == begun.ticket));
        } else {
            self.start(song, begun.ticket, false);
        }
    }

    fn warm(&mut self, song: Song) {
        let now = self.session(song);
        if let Some(ticket) = self.ledger.begin_pre_cache(song.key(), &now) {
            self.start(song, ticket, true);
        }
    }

    fn retry_held(&mut self) {
        let held = std::mem::take(&mut self.held);
        let accounts = held
            .iter()
            .map(|s| (s.key(), Some(t(self.account))))
            .collect();
        for (key, _) in self.ledger.retry_held(accounts) {
            let song = *held.iter().find(|s| s.key() == key).unwrap();
            self.ask(song);
        }
    }

    fn act(&mut self) {
        let song = self.song();
        match self.rng.below(40) {
            0..=15 => self.ask(song),
            16..=21 => self.warm(song),
            22..=25 => {
                self.held.retain(|s| *s != song);
                let copy = self.ledger.remove(&song.key());
                match copy {
                    Some(copy) if self.fails() => self.ledger.put_back(copy),
                    copy => {
                        self.delete(copy.as_ref());
                        self.removals.push(Removal::Deleted(song));
                    }
                }
            }
            26 => {
                self.ledger.cancel_all();
                self.held.clear();
                let keep_pinned = self.rng.one_in(2);
                let victims = self.ledger.clear(keep_pinned);
                self.removals.push(Removal::Clearing(victims, 0, false));
            }
            27..=30 => {
                let pinned = self.rng.one_in(2);
                self.ledger.set_pinned(&song.key(), pinned);
            }
            31 | 32 => {
                self.playing = Some(song);
                self.ledger.played(&song.key(), self.clock);
            }
            33 if self.rng.one_in(2) => self.others = [0, 300, 500][self.rng.below(3)],
            33 if self.committing.is_none() => {
                self.committing = Some(TRIM);
                self.limit = [150, 250, 400, 600][self.rng.below(4)];
                let protect: Vec<Text> = self.playing.iter().map(|s| s.key()).collect();
                let victims = self.ledger.over_limit(&protect, self.limit);
                for victim in &victims {
                    assert!(victim.preloaded && !victim.pinned, "trimmed a download");
                    assert!(!protect.contains(&victim.key()), "trimmed the song playing");
                }
                self.removals.push(Removal::Trimming(victims, 0, false));
            }
            34 | 35 => {
                self.ledger.network_changed();
                self.retry_held();
            }
            36 => self.account = ["me", "you"][self.rng.below(2)],
            // Moves copies in the commit chain, so not in the middle of one.
            _ if self.committing.is_none() => {
                self.server = [Some("home"), Some("work"), None][self.rng.below(3)];
                self.ledger.servers_changed(&self.servers());
            }
            _ => {}
        }
    }

    fn delete(&mut self, copy: Option<&Copy>) {
        if let Some(file) = copy.and_then(|c| c.file_name.as_ref()) {
            self.disk.remove(file);
        }
    }

    /// Forgets the last of `victims` when it was deleted, and deletes the next
    /// one if it is still there: whether it was, or none after the last.
    fn delete_next(&mut self, victims: &[Copy], at: usize, was_deleted: bool) -> Option<bool> {
        if was_deleted {
            self.ledger.deleted(&victims[at - 1]);
        }
        let victim = victims.get(at)?;
        let mine = self.ledger.clears(victim);
        if mine {
            self.delete(Some(victim));
        }
        Some(mine)
    }

    /// One step of a removal or a clear.
    fn go_on_removing(&mut self) {
        let i = self.rng.below(self.removals.len());
        let next = match self.removals.swap_remove(i) {
            Removal::Deleted(song) => Some(Removal::Saved(song)),
            Removal::Saved(song) => {
                self.ledger.removed(&song.key());
                None
            }
            Removal::Clearing(victims, at, was_deleted) => {
                match self.delete_next(&victims, at, was_deleted) {
                    Some(mine) => Some(Removal::Clearing(victims, at + 1, mine)),
                    None => Some(Removal::Cleared(victims)),
                }
            }
            Removal::Trimming(victims, at, was_deleted) => {
                let mine = self.delete_next(&victims, at, was_deleted);
                if mine.is_none() {
                    self.committing = None;
                }
                mine.map(|mine| Removal::Trimming(victims, at + 1, mine))
            }
            Removal::Cleared(victims) => {
                if self.fails() {
                    self.ledger.clear_not_saved(victims);
                }
                None
            }
        };
        self.removals.extend(next);
    }

    /// One step of a download or a pre-cache.
    fn go_on_fetching(&mut self) {
        let i = self.rng.below(self.fetches.len());
        let mut f = self.fetches.swap_remove(i);
        let turn = matches!(
            f.wait,
            Wait::PromotionTurn | Wait::DiskTurn | Wait::CommitTurn
        );
        if turn && self.committing.is_some() {
            self.fetches.push(f);
            return;
        }
        match self.step(&mut f) {
            Some(next) => {
                f.wait = next;
                self.fetches.push(f);
            }
            None => {
                if self.committing == Some(f.ticket) {
                    self.committing = None;
                }
                if self.ledger.finish(f.ticket, None).held {
                    unreachable!("held without being asked to");
                }
            }
        }
    }

    /// What `f` waits for has come: goes on to the next wait, or ends.
    fn step(&mut self, f: &mut Fetch) -> Option<Wait> {
        let now = self.session(f.song);
        let ticket = f.ticket;
        match f.wait.clone() {
            Wait::Started if f.pre_cache => Some(Wait::Slot),
            Wait::Started => match self.ledger.need(ticket) {
                Need::Nothing => None,
                Need::Promotion => Some(Wait::PromotionTurn),
                Need::Fetch => Some(Wait::Network),
            },
            Wait::PromotionTurn => {
                if !self.ledger.promote(ticket, self.clock) {
                    return Some(Wait::Network);
                }
                self.committing = Some(ticket);
                Some(Wait::PromotionSaved)
            }
            Wait::PromotionSaved => {
                self.committing = None;
                if self.fails() {
                    self.ledger.undo_promotion(ticket);
                    return None;
                }
                match self.ledger.promoted(ticket) {
                    Promoted::Done | Promoted::Canceled => None,
                    Promoted::Fetch => Some(Wait::Network),
                }
            }
            Wait::Network => {
                self.ledger.set_phase(ticket, DownloadStatus::Queued);
                if self.rng.one_in(6) {
                    let done = self.ledger.finish(ticket, Some(Vec::new()));
                    if done.held {
                        self.held.push(f.song);
                    }
                    if done.ask_again {
                        self.retry_held();
                    }
                    return None;
                }
                Some(Wait::Slot)
            }
            Wait::Slot => {
                if !self.ledger.still_wanted(ticket, &now) {
                    return None;
                }
                if !f.pre_cache {
                    self.ledger.set_phase(ticket, DownloadStatus::Downloading);
                }
                f.from = (self.account, self.server.filter(|_| now.binds));
                Some(Wait::Body)
            }
            Wait::Body => {
                if !self.ledger.still_wanted(ticket, &now) {
                    return None;
                }
                if self.fails() {
                    self.ledger.failed(ticket);
                    return None;
                }
                Some(Wait::DiskTurn)
            }
            Wait::DiskTurn | Wait::DiskFreed => self.disk_step(f, &now),
            Wait::CommitTurn => {
                if !self.ledger.may_commit(ticket, &now) {
                    return None;
                }
                self.committing = Some(ticket);
                f.limit = self.limit;
                Some(Wait::Limit)
            }
            Wait::Limit | Wait::Evicted => self.make_room(f, &now),
            Wait::Published(file) => {
                let copy = Copy {
                    track_id: t(f.song.id),
                    file_name: Some(file.clone()),
                    source: Some(t(f.song.source)),
                    size_bytes: f.song.size(),
                    cached_at: Some(self.clock),
                    last_accessed: Some(self.clock),
                    ..Copy::default()
                };
                if !self.ledger.record(ticket, &now, copy) {
                    if !self.ledger.uses(&file) {
                        self.disk.remove(&file);
                    }
                    return None;
                }
                assert!(self.ledger.used_bytes() <= f.limit, "over the limit");
                Some(Wait::RecordSaved(file))
            }
            Wait::RecordSaved(file) => {
                if !self.fails() {
                    self.ledger.recorded(ticket, &file);
                } else if self.ledger.undo_record(ticket, &file) {
                    self.disk.remove(&file);
                }
                None
            }
        }
    }

    fn disk_step(&mut self, f: &Fetch, now: &Session) -> Option<Wait> {
        self.committing = Some(f.ticket);
        // What the app has is freed whole, so its size is all that differs.
        let reserve: i64 = if f.pre_cache { 500 } else { 100 };
        let disk = Disk {
            free_bytes: (reserve << 20) + 600 - self.others - self.ledger.used_bytes(),
            received: 0,
            total: Some(f.song.size()),
            protect: self.playing.iter().map(|s| s.key()).collect(),
            may_evict: !self.rng.one_in(6),
        };
        match self.ledger.disk_step(f.ticket, now, &disk) {
            DiskStep::GoOn(_) => {
                self.committing = None;
                Some(Wait::CommitTurn)
            }
            DiskStep::Sweep => Some(Wait::DiskFreed),
            DiskStep::Delete(file) => {
                self.evict(&file, true, &disk.protect);
                Some(Wait::DiskFreed)
            }
            DiskStep::Stop => None,
            DiskStep::Full => {
                assert!(!f.pre_cache, "a pre-cache complained");
                self.ledger.refused(f.ticket);
                None
            }
        }
    }

    fn evict(&mut self, file: &Text, only_pre_caches: bool, protect: &[Text]) {
        self.sync();
        let mut copies = self.in_use.values().chain(self.aside.values());
        let victim = copies
            .find(|c| c.file_name.as_ref() == Some(file))
            .expect("evicted a copy nobody has");
        assert!(!victim.pinned, "evicted a pinned song");
        assert!(!protect.contains(&victim.key()), "evicted the song playing");
        assert!(!only_pre_caches || victim.preloaded, "evicted a download");
        self.disk.remove(file);
    }

    fn make_room(&mut self, f: &Fetch, now: &Session) -> Option<Wait> {
        let room = Room {
            incoming_bytes: f.song.size(),
            max_bytes: f.limit,
            protect: self.playing.iter().map(|s| s.key()).collect(),
            may_evict: !self.rng.one_in(6),
        };
        match self.ledger.make_room(f.ticket, now, &room) {
            RoomStep::Delete(file) => {
                self.evict(&file, f.pre_cache, &room.protect);
                Some(Wait::Evicted)
            }
            RoomStep::Write => {
                let source = t(f.song.source);
                let mut file = self
                    .ledger
                    .file_base_name(f.ticket, Some(&source), &t(f.song.id));
                file.extend(t(".mp3"));
                self.disk.insert(file.clone(), f.from);
                Some(Wait::Published(file))
            }
            RoomStep::Stop => None,
            RoomStep::Full => {
                assert!(!f.pre_cache, "a pre-cache complained");
                self.ledger.refused(f.ticket);
                None
            }
        }
    }

    fn check(&mut self) {
        self.sync();
        let copies = || self.in_use.values().chain(self.aside.values());
        assert_eq!(
            self.ledger.used_bytes(),
            copies().map(|c| c.size_bytes).sum::<i64>(),
            "Dart's copy differs"
        );
        for (key, copy) in &self.in_use {
            assert_eq!(*key, copy.key());
            if self.committing.is_none() && copy.source == Some(t("plex")) {
                assert_eq!(copy.origin, self.server.map(t), "from another server");
            }
        }
        for copy in copies() {
            let from = copy.file_name.as_ref().and_then(|f| self.disk.get(f));
            if let Some((_, server)) = from {
                assert_eq!(copy.origin, server.map(t), "filed under another server");
            }
        }
    }

    fn check_at_rest(&self) {
        let recorded: BTreeSet<&Text> = self
            .in_use
            .values()
            .chain(self.aside.values())
            .filter_map(|c| c.file_name.as_ref())
            .collect();
        assert_eq!(recorded, self.disk.keys().collect(), "records and files");
        for (key, copy) in &self.in_use {
            if !copy.preloaded {
                assert_eq!(
                    self.rows.get(key),
                    Some(&DownloadStatus::Downloaded),
                    "{}",
                    String::from_utf16_lossy(key)
                );
            }
        }
        for (key, row) in &self.rows {
            match row {
                DownloadStatus::Downloaded => {
                    let copy = self.in_use.get(key).expect("downloaded, but no copy");
                    assert!(!copy.preloaded, "a pre-cache reads downloaded");
                }
                DownloadStatus::Queued => {
                    assert!(self.held.iter().any(|s| s.key() == *key), "stuck at queued");
                }
                DownloadStatus::Failed => {}
                other => panic!("stuck at {other:?} {}", String::from_utf16_lossy(key)),
            }
        }
    }

    fn run(&mut self) {
        for _ in 0..4 {
            for _ in 0..60 {
                self.clock += 1;
                if self.rng.one_in(3) {
                    self.act();
                } else {
                    self.go_on();
                }
                self.check();
            }
            while !(self.fetches.is_empty() && self.removals.is_empty()) {
                self.clock += 1;
                self.go_on();
                self.check();
            }
            self.check_at_rest();
        }
    }

    fn go_on(&mut self) {
        let (removals, fetches) = (self.removals.len(), self.fetches.len());
        if removals + fetches == 0 {
            return;
        }
        if self.rng.below(removals + fetches) < removals {
            self.go_on_removing();
        } else {
            self.go_on_fetching();
        }
    }
}

fn play(first: u64, faults: bool) {
    // LEDGER_RUNS widens the range: rare orders need a --release run of a
    // few million.
    let count = std::env::var("LEDGER_RUNS")
        .ok()
        .and_then(|n| n.parse().ok())
        .unwrap_or(1500);
    for seed in first..first + count {
        let run = std::panic::catch_unwind(|| World::new(seed, faults).run());
        assert!(run.is_ok(), "seed {seed} (faults: {faults})");
    }
}

#[test]
fn holds_whatever_lands_first() {
    play(0, false);
}

#[test]
fn holds_when_files_and_saves_fail_too() {
    play(10_000, true);
}
