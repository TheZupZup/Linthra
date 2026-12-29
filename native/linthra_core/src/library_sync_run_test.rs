//! Random runs of the library syncs, with everything Dart does for the desk
//! (`RemoteSyncController`, `AccountSyncController`) ending in random order:
//! fetches, writes waiting for their turn, saved records. Meanwhile the
//! listener signs in and out of two accounts, presses Sync, picks other Plex
//! libraries and leaves the app and comes back, and the servers' libraries
//! change. In the runs with faults, requests, writes and records fail too.
//!
//! What must hold whatever the order:
//!
//! - one sync runs at a time;
//! - the library never holds one account's songs next to another's, and what
//!   the record says of whose they are is never wrong;
//! - songs only leave when the listener signs out, when another account takes
//!   the library over, or when a whole reading of the server didn't have them;
//! - signed out, only downloaded songs are left once everything has ended;
//! - an account counts as synced only once its whole library was read;
//! - a sync that reads only part of the library reads enough of it;
//! - once everything has ended nothing spins on the card, and a sync that
//!   nothing goes wrong with leaves exactly the server's library;
//! - a sync cut off by its server ends up there on the next return to the app.

use std::collections::{BTreeMap, BTreeSet, VecDeque};

use crate::library_sync::*;
use crate::sync_record::Record;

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

const ACCOUNTS: [&str; 2] = ["ada", "bob"];

type Songs = BTreeSet<u32>;

/// A server's library: each song, and at which of the library's revisions it
/// last changed.
#[derive(Clone, Default)]
struct Library {
    songs: BTreeMap<u32, i64>,
    revision: i64,
}

/// A sync as Dart carries it: who it is for, and what it has read.
#[derive(Clone)]
struct Fetching {
    live: Live,
    /// What of the server's library this fetch reads, as it was when it
    /// began, and where in the listing that starts.
    library: Option<BTreeMap<u32, i64>>,
    from: usize,
    /// The songs of it that were read.
    read: Vec<u32>,
    /// Those that were written, and those of all readings of this sync.
    seen: Songs,
    ever: Songs,
    /// A song the listing never gives, because it moved.
    hidden: Option<u32>,
    stopped: bool,
}

/// What a write does once its turn has come.
#[derive(Clone)]
enum Write {
    /// Makes the library its account's. `tells` is who waits for it.
    Adopt,
    Batch(BTreeMap<u32, i64>),
    Prune,
    /// A sign-out, or a Plex disconnect.
    Leave,
}

/// Who gets told that a write is over.
#[derive(Clone, Copy, PartialEq, Debug)]
enum For {
    Task(Lane),
    SignIn(usize),
    Nobody,
}

struct Turn {
    write: Write,
    live: Option<Live>,
    who: For,
    /// It passed its check, and is on its way to storage.
    started: bool,
}

/// One lane of the desk being carried out.
struct Task {
    lane: Lane,
    step: Step,
    reading: Option<Fetching>,
    /// Waits for a write.
    parked: bool,
    /// The record its step saves couldn't be saved.
    unsaved: bool,
}

/// The first sync after a sign-in, which adopts the library first.
struct SignIn {
    id: usize,
    live: Live,
    last_synced: Option<String>,
}

struct World {
    rng: Rng,
    provider: Provider,
    faults: bool,
    desk: Desk,
    live: Option<Live>,
    visits: i64,
    servers: BTreeMap<&'static str, Library>,
    next_song: u32,
    /// The library: each song, whose server it came from, and how it was
    /// then.
    rows: BTreeMap<u32, (String, i64)>,
    now_ms: i64,
    downloaded: Songs,
    owner: Option<String>,
    record: Option<String>,
    auto_synced: Option<String>,
    /// The accounts whose library was read to its end since they signed in.
    whole: BTreeSet<String>,
    card: Card,
    tasks: Vec<Task>,
    sign_ins: Vec<SignIn>,
    turns: VecDeque<Turn>,
}

impl World {
    fn new(seed: u64, provider: Provider, faults: bool) -> Self {
        let mut world = World {
            rng: Rng(seed.wrapping_mul(0x9E37_79B9_7F4A_7C15) | 1),
            provider,
            faults,
            desk: Desk::new(provider),
            live: None,
            visits: 0,
            servers: BTreeMap::new(),
            next_song: 0,
            rows: BTreeMap::new(),
            downloaded: Songs::new(),
            owner: None,
            record: None,
            now_ms: 0,
            auto_synced: None,
            whole: BTreeSet::new(),
            card: Card::Idle,
            tasks: Vec::new(),
            sign_ins: Vec::new(),
            turns: VecDeque::new(),
        };
        for account in ACCOUNTS {
            let songs = (0..world.rng.below(8)).map(|_| (world.song(), 0));
            let songs = songs.collect();
            world
                .servers
                .insert(account, Library { songs, revision: 0 });
        }
        world
    }

    fn song(&mut self) -> u32 {
        self.next_song += 1;
        self.next_song
    }

    fn fails(&mut self) -> bool {
        self.faults && self.rng.one_in(6)
    }

    fn fault(&mut self) -> Fault {
        [
            Fault::Unreachable,
            Fault::Unauthorized,
            Fault::ServerError,
            Fault::Unexpected,
            Fault::Refused,
        ][self.rng.below(5)]
    }

    // What the listener does.

    fn sign_in(&mut self) {
        let account = ACCOUNTS[self.rng.below(2)];
        if self.provider == Provider::Jellyfin {
            // Every sign-in mints a token.
            self.visits += 1;
        }
        let live = Live {
            account: account.into(),
            visit: self.visits,
        };
        self.live = Some(live.clone());
        self.whole.remove(account);
        if self.provider == Provider::Plex {
            self.ask(None, Why::Changed);
            return;
        }
        let id = self.sign_ins.last().map_or(0, |s| s.id + 1);
        self.sign_ins.push(SignIn {
            id,
            live: live.clone(),
            last_synced: self.auto_synced.clone(),
        });
        self.queue(Write::Adopt, Some(live), For::SignIn(id));
    }

    fn sign_out(&mut self) {
        let Some(live) = self.live.take() else {
            return;
        };
        self.visits += 1;
        self.card = Card::Idle;
        if self.provider != Provider::Plex {
            self.owner.get_or_insert(live.account);
            self.auto_synced = None;
        }
        self.queue(Write::Leave, None, For::Nobody);
    }

    fn change_a_server(&mut self) {
        let account = ACCOUNTS[self.rng.below(2)];
        let (adds, removes, edits) = (self.rng.one_in(2), self.rng.one_in(2), self.rng.one_in(2));
        let song = self.song();
        let library = self.servers.get_mut(account).unwrap();
        let first = library.songs.keys().next().copied();
        let last = library.songs.keys().next_back().copied();
        library.revision += 1;
        if removes {
            first.map(|first| library.songs.remove(&first));
        }
        if let Some(last) = last.filter(|s| edits && library.songs.contains_key(s)) {
            library.songs.insert(last, library.revision);
        }
        if adds && library.songs.len() < 9 {
            library.songs.insert(song, library.revision);
        }
    }

    fn ask(&mut self, record: Option<String>, why: Why) {
        let lane = if why == Why::Back {
            Lane::Resume
        } else {
            Lane::Main
        };
        let step = self.desk.begin(self.live.clone(), record, why);
        self.carry(lane, step);
    }

    // What Dart does.

    /// Takes on a new step, showing its card.
    fn take(&mut self, step: &Step, resuming: bool) {
        if let Some(card) = &step.card {
            let leaves = resuming && matches!(self.card, Card::Failed { .. });
            if !leaves {
                self.card = card.clone();
            }
        }
    }

    fn carry(&mut self, lane: Lane, step: Step) {
        self.take(&step, lane == Lane::Resume);
        match step.act {
            Act::Over => return,
            Act::Resume => return self.ask(None, Why::Back),
            _ => {}
        }
        let task = Task {
            lane,
            reading: step.begins.then(|| self.reading()),
            step,
            parked: false,
            unsaved: false,
        };
        self.tasks.push(task);
        self.save(self.tasks.len() - 1);
        let running = self.tasks.iter().filter(|t| t.lane == Lane::Main).count();
        assert!(running <= 1, "two syncs at once");
    }

    fn reading(&self) -> Fetching {
        Fetching {
            live: self.live.clone().expect("a sync began signed out"),
            library: None,
            from: 0,
            read: Vec::new(),
            seen: Songs::new(),
            ever: Songs::new(),
            hidden: None,
            stopped: false,
        }
    }

    fn queue(&mut self, write: Write, live: Option<Live>, who: For) {
        self.turns.push_back(Turn {
            write,
            live,
            who,
            started: false,
        });
    }

    fn answer(&mut self, at: usize, answer: Answer) {
        let answer = Answer {
            now_ms: self.now_ms,
            ..answer
        };
        let task = &mut self.tasks[at];
        task.parked = false;
        let lane = task.lane;
        let step = self.desk.answer(lane, self.live.clone(), answer);
        self.take(&step, lane == Lane::Resume);
        match step.act {
            Act::Over => {
                self.tasks.remove(at);
                // A resume's sync was carried out within it.
                self.resume_ran(lane);
            }
            Act::Resume => {
                self.tasks.remove(at);
                self.ask(None, Why::Back);
            }
            _ => {
                let begins = step.begins.then(|| self.reading());
                let task = &mut self.tasks[at];
                task.reading = begins.or(task.reading.take());
                if let (Act::Fetch(_), Some(reading)) = (&step.act, task.reading.as_mut()) {
                    *reading = Fetching {
                        library: None,
                        read: Vec::new(),
                        seen: Songs::new(),
                        ..reading.clone()
                    };
                }
                task.step = step;
                self.save(at);
            }
        }
    }

    /// A sync ended: if a resume was waiting for one, it goes on.
    fn resume_ran(&mut self, lane: Lane) {
        if lane != Lane::Main {
            return;
        }
        let waiting = self
            .tasks
            .iter()
            .position(|t| t.lane == Lane::Resume && t.parked);
        if let Some(at) = waiting {
            self.answer(at, Answer::default());
        }
    }

    /// Records are saved in the order they are asked for, so what one says is
    /// settled at once, however long the answer takes.
    fn save(&mut self, at: usize) {
        let task = &self.tasks[at];
        let act = task.step.act.clone();
        let saves = matches!(act, Act::SaveRecord(_) | Act::RecordAccount(_));
        let unsaved = saves && self.fails();
        self.tasks[at].unsaved = unsaved;
        if unsaved {
            return;
        }
        match act {
            Act::SaveRecord(record) => self.record = record,
            Act::RecordAccount(account) => {
                assert!(
                    self.whole.contains(&account),
                    "an account counts as synced without having been"
                );
                self.auto_synced = Some(account);
            }
            _ => {}
        }
    }

    /// Carries out the step of one task that isn't waiting for a write.
    fn work(&mut self, at: usize) {
        let act = self.tasks[at].step.act.clone();
        let lane = self.tasks[at].lane;
        let who = For::Task(lane);
        let live = self.tasks[at].reading.as_ref().map(|r| r.live.clone());
        let failed = |fault| Answer {
            fault: Some(fault),
            ..Answer::default()
        };
        // Saved batch by batch, inside the fetch.
        if let Act::Fetch(what) = act {
            return self.batches(at, what);
        }
        let write = match act {
            Act::Adopt => Some(Write::Adopt),
            Act::Prune => Some(Write::Prune),
            _ => None,
        };
        if let Some(write) = write {
            self.tasks[at].parked = true;
            return self.queue(write, live, who);
        }
        if act == Act::AskServer {
            let answer = if self.fails() {
                failed(self.fault())
            } else {
                Answer::default()
            };
            return self.answer(at, answer);
        }
        if let Act::Run(account) = act {
            let covered = self.desk.syncing();
            self.ask(Some(account), Why::Resumed);
            let started = !covered && self.tasks.iter().any(|t| t.lane == Lane::Main);
            self.tasks[at].parked = started;
            if !started {
                self.answer(at, Answer::default());
            }
            return;
        }
        let reads = matches!(
            act,
            Act::ReadRecord | Act::Look(_) | Act::Count | Act::ShowLibrary
        );
        if self.tasks[at].unsaved || reads && self.fails() {
            return self.answer(at, failed(Fault::Device));
        }
        let mut answer = Answer::default();
        match act {
            Act::SaveRecord(_) | Act::RecordAccount(_) | Act::ShowLibrary => {}
            Act::ReadRecord => answer.text = self.record.clone(),
            Act::Look(since) => {
                let account = &self.tasks[at].reading.as_ref().unwrap().live.account;
                let library = &self.servers[account.as_str()];
                // A server that scans, or doesn't say.
                let tells =
                    self.provider != Provider::Webdav && (!self.faults || !self.rng.one_in(4));
                answer.text = tells.then(|| library.revision.to_string());
                if self.provider == Provider::Jellyfin {
                    answer.total = Some(library.songs.len() as i64);
                    answer.changed = since.map(|since| {
                        let since: i64 = since.parse().unwrap();
                        library.songs.values().filter(|r| **r > since).count() as i64
                    });
                }
            }
            Act::Count => answer.count = self.rows.len() as i64,
            Act::LoadExtras => {
                answer.playlists = (!self.fails()).then_some(2);
                answer.favorites = Some(0);
            }
            _ => panic!("a step nobody carries out"),
        }
        self.answer(at, answer);
    }

    /// Reads the next songs of a fetch, one batch each time it is called.
    fn batches(&mut self, at: usize, what: Reading) {
        let faulty = self.fails();
        let fault = self.fault();
        let mut reading = self.tasks[at].reading.take().unwrap();
        let begins = reading.library.is_none();
        let hides = begins && self.faults && self.rng.one_in(3);
        let server = &self.servers[reading.live.account.as_str()];
        if reading.library.is_none() {
            let songs = server.songs.clone().into_iter();
            reading.from = 0;
            reading.library = Some(match &what {
                Reading::All => songs.collect(),
                Reading::From(position) => {
                    reading.from = position.parse().unwrap();
                    songs.skip(reading.from).collect()
                }
                Reading::Since(revision) => {
                    let since: i64 = revision.parse().unwrap();
                    songs.filter(|(_, revision)| *revision > since).collect()
                }
            });
        }
        let library = reading.library.as_ref().unwrap();
        if begins {
            // Never one that didn't come the last time either: nothing would
            // tell that from a server that lists some of its songs twice.
            let hidden = library.keys().nth(self.rng.below(9)).copied();
            let came = |h: &u32| reading.ever.is_empty() || reading.ever.contains(h);
            reading.hidden = hidden.filter(|h| hides && came(h));
            // It moved because the server saved it.
            let server = self.servers.get_mut(reading.live.account.as_str());
            if let (Some(hidden), Some(server)) = (reading.hidden, server) {
                server.revision += 1;
                server.songs.insert(hidden, server.revision);
            }
        }
        let batch: BTreeMap<u32, i64> = library
            .iter()
            .filter(|(song, _)| !reading.read.contains(song) && reading.hidden != Some(**song))
            .map(|(song, revision)| (*song, *revision))
            .take(2)
            .collect();
        let mut answer = None;
        if faulty {
            answer = Some(Answer {
                fault: Some(fault),
                ..Answer::default()
            });
        } else if reading.stopped {
            answer = Some(Answer {
                left_out: true,
                ..Answer::default()
            });
        } else if batch.is_empty() {
            let missed = self.faults && self.rng.one_in(3);
            self.whole.insert(reading.live.account.clone());
            answer = Some(Answer {
                count: reading.seen.len() as i64,
                total: Some(reading.ever.len() as i64),
                complete: !missed,
                moved: reading.hidden.is_some(),
                worth_resuming: missed && self.rng.one_in(2),
                ..Answer::default()
            });
        } else {
            reading.read.extend(batch.keys());
        }
        let live = reading.live.clone();
        self.tasks[at].reading = Some(reading);
        match answer {
            Some(answer) => self.answer(at, answer),
            None => {
                self.tasks[at].parked = true;
                self.queue(Write::Batch(batch), Some(live), For::Task(Lane::Main));
            }
        }
    }

    /// The write whose turn it is starts, or lands.
    fn turn(&mut self) {
        let Some(turn) = self.turns.front_mut() else {
            return;
        };
        if !turn.started {
            turn.started = true;
            if turn.live.is_some() && turn.live != self.live {
                let turn = self.turns.pop_front().unwrap();
                self.landed(&turn, true, false);
            }
            return;
        }
        let turn = self.turns.pop_front().unwrap();
        if self.fails() && !matches!(turn.write, Write::Leave) {
            return self.landed(&turn, false, true);
        }
        self.write(turn);
    }

    fn write(&mut self, turn: Turn) {
        let account = turn.live.as_ref().map(|l| l.account.clone());
        let reading = self
            .tasks
            .iter()
            .find(|t| t.lane == Lane::Main)
            .and_then(|t| t.reading.clone());
        let mut fails = false;
        match &turn.write {
            Write::Leave => {
                let kept = match self.provider {
                    Provider::Jellyfin => self.downloaded.clone(),
                    _ => Songs::new(),
                };
                self.rows.retain(|song, _| kept.contains(song));
                self.record = None;
            }
            Write::Adopt => {
                let account = account.unwrap();
                match self.owner.clone().or(self.auto_synced.clone()) {
                    Some(previous) if previous != account => {
                        self.rows.clear();
                        // Without the record nothing may be written.
                        fails = self.fails();
                        if !fails {
                            self.owner = Some(account);
                        }
                    }
                    _ => self.owner = Some(account),
                }
            }
            Write::Batch(songs) => {
                for (song, revision) in songs {
                    self.rows
                        .insert(*song, (account.clone().unwrap(), *revision));
                }
            }
            Write::Prune => {
                let reading = reading.unwrap();
                let library = reading.library.unwrap();
                assert!(
                    library.keys().all(|song| reading.seen.contains(song)),
                    "a partial reading took songs out"
                );
                self.rows.retain(|song, _| reading.seen.contains(song));
            }
        }
        self.landed(&turn, false, fails);
        self.check();
    }

    /// Tells whoever waits for a write how it went.
    fn landed(&mut self, turn: &Turn, left_out: bool, fails: bool) {
        let answer = Answer {
            fault: fails.then_some(Fault::Device),
            // An account that isn't signed in any more adopts nothing, and
            // that is no failure.
            left_out: left_out && !matches!(turn.write, Write::Adopt),
            ..Answer::default()
        };
        match turn.who {
            For::Nobody => {}
            For::SignIn(id) => {
                let at = self.sign_ins.iter().position(|s| s.id == id).unwrap();
                let sign_in = self.sign_ins.remove(at);
                // It took over, or may have.
                let took_over = fails || (self.rows.is_empty() && !left_out);
                let account = sign_in.live.account;
                if took_over || sign_in.last_synced.as_deref() != Some(&account) {
                    self.ask(Some(account), Why::Asked);
                }
            }
            For::Task(_) => {
                let at = self
                    .tasks
                    .iter()
                    .position(|t| t.lane == Lane::Main)
                    .unwrap();
                let Write::Batch(songs) = &turn.write else {
                    return self.answer(at, answer);
                };
                self.tasks[at].parked = false;
                if fails {
                    return self.answer(at, answer);
                }
                let live = self.live.clone();
                let reading = self.tasks[at].reading.as_mut().unwrap();
                if left_out {
                    reading.stopped = true;
                    return;
                }
                reading.seen.extend(songs.keys());
                reading.ever.extend(songs.keys());
                let count = reading.seen.len() as i64;
                let saved = Answer {
                    count,
                    text: Some((reading.from + reading.seen.len()).to_string()),
                    ..Answer::default()
                };
                let step = self.desk.answer(Lane::Batch, live, saved);
                if let Some(record) = &step.record {
                    if !self.fails() {
                        self.record = Some(record.clone());
                    }
                }
                if step.act == Act::Stop {
                    self.tasks[at].reading.as_mut().unwrap().stopped = true;
                }
                self.take(&step, false);
            }
        }
    }

    fn check(&self) {
        let of: BTreeSet<&String> = self.rows.values().map(|(of, _)| of).collect();
        assert!(of.len() <= 1, "two accounts' songs: {:?}", self.rows);
        if self.provider == Provider::Plex {
            return;
        }
        if let Some(account) = of.first() {
            assert_eq!(self.owner.as_ref(), Some(*account), "whose songs");
        }
    }

    fn tick(&mut self) {
        let ready: Vec<usize> = (0..self.tasks.len())
            .filter(|at| !self.tasks[*at].parked)
            .collect();
        let choices = ready.len() + usize::from(!self.turns.is_empty());
        if choices == 0 {
            return;
        }
        match ready.get(self.rng.below(choices)) {
            Some(at) => self.work(*at),
            None => self.turn(),
        }
    }

    fn drain(&mut self) {
        for _ in 0..2000 {
            if self.tasks.is_empty() && self.turns.is_empty() {
                return;
            }
            self.tick();
        }
        panic!("never settled");
    }

    fn event(&mut self) {
        match self.rng.below(12) {
            0 | 1 => self.sign_out(),
            2..=4 if self.live.is_none() => self.sign_in(),
            5 | 6 => self.ask(None, Why::Asked),
            7 if self.provider == Provider::Plex => self.ask(None, Why::Changed),
            7 | 8 => self.ask(None, Why::Back),
            9 => self.change_a_server(),
            10 => {
                let first = self.rows.keys().next().copied();
                self.downloaded.extend(first);
            }
            11 => self.now_ms += 4 * 24 * 60 * 60 * 1000,
            _ => {}
        }
    }

    fn settled(&mut self) {
        self.drain();
        assert!(!self.desk.syncing());
        assert!(
            !matches!(self.card, Card::Reading { .. }),
            "the card spins on: {:?}",
            self.card
        );
        self.check();
        let held: Songs = self.rows.keys().copied().collect();
        if self.live.is_none() {
            let kept = self.provider == Provider::Jellyfin;
            assert!(if kept {
                held.is_subset(&self.downloaded)
            } else {
                held.is_empty()
            });
        }
    }

    /// Nothing goes wrong any more: a sync brings the library in step.
    fn finishes(&mut self) {
        self.faults = false;
        if self.live.is_none() {
            self.sign_in();
            self.settled();
        }
        let account = self.live.clone().unwrap().account;
        let left = self.record.as_deref().map(Record::read);
        let resumes = left.is_some_and(|l| l.pending && l.account == account);
        let why = if resumes { Why::Back } else { Why::Asked };
        self.ask(None, why);
        self.settled();
        let library = self.servers[account.as_str()].songs.clone();
        // An empty answer takes nothing out, except on Plex.
        if !library.is_empty() || self.provider == Provider::Plex {
            let held: BTreeMap<u32, i64> = self.rows.iter().map(|(s, (_, r))| (*s, *r)).collect();
            assert_eq!(held, library, "after {why:?}");
        }
        assert!(
            matches!(self.card, Card::Synced { tracks, .. } if tracks == library.len() as i64),
            "{:?}",
            self.card
        );
        assert!(!Record::read(self.record.as_deref().unwrap()).pending);
    }
}

fn runs(provider: Provider, faults: bool) {
    for seed in 0..3000 {
        let run = std::panic::catch_unwind(|| {
            let mut world = World::new(seed, provider, faults);
            world.sign_in();
            for _ in 0..4 {
                for _ in 0..40 {
                    if world.rng.one_in(4) {
                        world.event();
                    } else {
                        world.tick();
                    }
                }
                world.settled();
            }
            world.finishes();
            // And again, with little to read this time.
            world.change_a_server();
            world.finishes();
            world.finishes();
        });
        assert!(run.is_ok(), "{provider:?} seed {seed}, faults: {faults}");
    }
}

#[test]
fn navidrome_syncs_in_any_order() {
    runs(Provider::Subsonic, false);
    runs(Provider::Subsonic, true);
}

#[test]
fn jellyfin_syncs_in_any_order() {
    runs(Provider::Jellyfin, false);
    runs(Provider::Jellyfin, true);
}

#[test]
fn webdav_syncs_in_any_order() {
    runs(Provider::Webdav, false);
    runs(Provider::Webdav, true);
}

#[test]
fn plex_syncs_in_any_order() {
    runs(Provider::Plex, false);
    runs(Provider::Plex, true);
}
