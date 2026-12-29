//! Finds the songs in a folder of a WebDAV server, folder by folder.
//!
//! The songs come in batches: [Scan::next] reads folders until it has enough
//! to show for it, and the next one starts only when the last batch was
//! saved. What was found is written to the [Index] first, so a scan goes on
//! where it stopped, whatever stopped it.
//!
//! A connection that drops is waited for, then what it lost is asked for
//! again. A folder that can't be read although the server still answers for
//! the music folder is left out and counted, and the scan goes on. Only a
//! scan that left nothing out may say that a song is gone.
//!
//! How many folders or songs are read at once follows how long the server
//! takes for each ([crate::sync_pace]).
//!
//! Once every folder is read, the songs go by where they are. Then the tags of
//! those that are new or have changed are read, and each comes once more with
//! what its tags say.

use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, AtomicUsize, Ordering};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

use super::client::{Client, Problem};
use super::index::{self, Index, Superseded, Untagged};
use super::multistatus::{Listing, Resource};
use super::path::DavPath;
use super::song::{self, Song};
use super::tag_reader::{self, Files};
use crate::local_server::lock;
use crate::sync_pace::{Together, MOST_OUT};
use crate::transfer_slots::rest_beside_a_song;

/// How many folders or songs are read at the same time to begin with.
const READERS: u32 = 3;

/// How many each reader reads before what was found is written down.
const ROUND: usize = 4;

/// How much is found before it is handed over, and how long a scan waits.
#[derive(Debug, Clone)]
pub struct Pace {
    /// The first batch is small, so the library shows something at once. Each
    /// costs a pass over the whole library, so the others are large.
    pub first_batch: usize,
    pub batch: usize,
    /// How long songs already found wait for more to fill the batch.
    pub first_wait: Duration,
    pub wait: Duration,
    /// The waits before a folder that failed is tried again.
    pub pauses: Vec<Duration>,
    /// The waits for a server that answered before and doesn't now.
    pub outage: Vec<Duration>,
}

impl Default for Pace {
    fn default() -> Self {
        Pace {
            first_batch: 200,
            batch: 2000,
            first_wait: Duration::from_secs(2),
            wait: Duration::from_secs(20),
            pauses: [1, 4].map(Duration::from_secs).to_vec(),
            outage: [2, 4, 8, 15, 15, 15].map(Duration::from_secs).to_vec(),
        }
    }
}

/// How long a scan that lets playback go first still waits before it reads
/// one more folder. Playback that never settles must not stop it for good.
const CRAWL: Duration = Duration::from_secs(20);

/// Where a scan reads from.
pub trait Folders: Sync {
    fn list(&self, folder: &DavPath) -> Result<Listing, Problem>;
    fn look_at(&self, folder: &DavPath) -> Result<Option<Resource>, Problem>;
}

impl Folders for Client {
    fn list(&self, folder: &DavPath) -> Result<Listing, Problem> {
        Client::list(self, folder)
    }

    fn look_at(&self, folder: &DavPath) -> Result<Option<Resource>, Problem> {
        Client::look_at(self, folder)
    }
}

/// What the app tells a running scan, from another thread.
#[derive(Debug)]
pub struct Control {
    stopped: AtomicBool,
    readers: AtomicUsize,
    /// Whether a song needs all of the connection.
    is_crowded: Arc<AtomicBool>,
}

impl Default for Control {
    fn default() -> Self {
        Control {
            stopped: AtomicBool::new(false),
            readers: AtomicUsize::new(MOST_OUT as usize),
            is_crowded: Arc::default(),
        }
    }
}

impl Control {
    /// For a scan that waits while `is_crowded` is true.
    pub fn beside(is_crowded: Arc<AtomicBool>) -> Self {
        Control {
            is_crowded,
            ..Control::default()
        }
    }

    fn readers(&self) -> usize {
        if self.is_crowded.load(Ordering::Relaxed) {
            0
        } else {
            self.readers.load(Ordering::Relaxed)
        }
    }

    /// Ends the scan. What it found so far stays for the next one.
    pub fn stop(&self) {
        self.stopped.store(true, Ordering::Relaxed);
    }

    pub fn is_stopped(&self) -> bool {
        self.stopped.load(Ordering::Relaxed)
    }

    /// Makes room for playback: the scan stops while a stream waits for
    /// sound, and reads one folder at a time while one plays.
    pub fn playback(&self, streaming: bool, waits_for_sound: bool) {
        let readers = match (streaming, waits_for_sound) {
            (true, true) => 0,
            (true, false) => 1,
            (false, _) => MOST_OUT as usize,
        };
        self.readers.store(readers, Ordering::Relaxed);
    }

    /// Whether reader number `number` may go on. The last one left waits for
    /// that, the others leave it the rest.
    pub(super) fn turn(&self, number: usize) -> bool {
        let since = Instant::now();
        while number >= self.readers() && !self.is_stopped() {
            if number > 0 {
                return false;
            }
            if since.elapsed() >= CRAWL {
                break;
            }
            std::thread::sleep(Duration::from_millis(50));
        }
        !self.is_stopped()
    }

    /// Leaves the connection to a song that streams for a while, after a
    /// request that took `took`.
    fn make_way(&self, took: Duration) {
        if self.readers() == 1 {
            let rest = rest_beside_a_song(in_ms(took).into());
            self.rest(Duration::from_millis(rest));
        }
    }

    /// Sleeps for `time`, or until the scan is stopped.
    fn rest(&self, time: Duration) {
        let since = Instant::now();
        while !self.is_stopped() {
            let left = time.saturating_sub(since.elapsed());
            if left.is_zero() {
                return;
            }
            std::thread::sleep(left.min(Duration::from_millis(50)));
        }
    }
}

/// Why a scan ended early. It can be gone on with, except when it was
/// stopped for another.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Halt {
    Server(Problem),
    /// The index can't be written.
    Device,
    /// Told to, or another scan or a sign-out took over.
    Stopped,
}

impl From<rusqlite::Error> for Halt {
    fn from(_: rusqlite::Error) -> Self {
        Halt::Device
    }
}

impl From<Superseded> for Halt {
    fn from(_: Superseded) -> Self {
        Halt::Stopped
    }
}

#[derive(Debug, Default, PartialEq, Eq)]
pub struct Batch {
    pub songs: Vec<Song>,
    /// Folders found and still to be read.
    pub waiting: i64,
    /// Folders that couldn't be read.
    pub unread: i64,
    /// Songs whose tags are still to be read.
    pub untagged: i64,
    /// Nothing is left to read or to hand over.
    pub finished: bool,
}

/// What was asked about, each with what the server said.
type Answers<T, A> = Vec<(T, Result<A, Problem>)>;

fn in_ms(time: Duration) -> u32 {
    u32::try_from(time.as_millis()).unwrap_or(u32::MAX)
}

pub struct Scan<F> {
    server: F,
    file: PathBuf,
    index: Index,
    started: bool,
    first: bool,
    /// Whether every song was handed over since the last folder was read.
    shown: bool,
    pace: Pace,
    /// How many are read at once.
    together: Mutex<Together>,
}

impl<F: Folders + Files> Scan<F> {
    /// See [Index::open] for `file`, `key` and `now`.
    pub fn open(
        server: F,
        file: &Path,
        key: &str,
        root: &DavPath,
        now: i64,
        pace: Pace,
    ) -> Result<Self, Halt> {
        Ok(Scan {
            server,
            file: file.to_owned(),
            index: Index::open(file, key, root, now)?,
            started: false,
            first: true,
            shown: false,
            pace,
            together: Mutex::new(Together::starting_at(READERS)),
        })
    }

    /// Reads on, and gives the songs found.
    pub fn next(&mut self, control: &Control) -> Result<Batch, Halt> {
        let batch = self.read_on(control);
        if batch == Err(Halt::Device) {
            // Whatever is wrong with it, the next scan does better without.
            index::remove(&self.file);
        }
        batch
    }

    fn read_on(&mut self, control: &Control) -> Result<Batch, Halt> {
        if !self.started {
            let root = self.index.root().clone();
            let itself = patiently(&self.pace.pauses, control, || self.server.look_at(&root))
                .map_err(Halt::Server)?;
            self.index.start(itself.as_ref())??;
            self.started = true;
        }
        let (enough, wait) = if self.first {
            (self.pace.first_batch, self.pace.first_wait)
        } else {
            (self.pace.batch, self.pace.wait)
        };
        let since = Instant::now();
        let mut all_read = false;
        loop {
            let found = self.index.fresh(enough)?;
            if found >= enough || (found > 0 && since.elapsed() >= wait) {
                break;
            }
            let round = ROUND * lock(&self.together).now() as usize;
            let folders = self.index.next_folders(round)?;
            if !folders.is_empty() {
                self.read_folders(folders, control)?;
                continue;
            }
            let songs = self.index.next_untagged(round)?;
            if songs.is_empty() {
                all_read = true;
                break;
            }
            // Reading the tags takes longer than all before. Whoever waits
            // for the library has it whole by now.
            if !self.shown && found > 0 {
                self.shown = true;
                break;
            }
            self.shown = true;
            self.read_tags(songs, control)?;
        }
        if control.is_stopped() {
            return Err(Halt::Stopped);
        }
        self.first = false;
        // Once all is read there are fewer than that, so none is left behind.
        let files = self.index.take(enough)??;
        let finished = all_read;
        if finished {
            self.index.finish()??;
        }
        let progress = self.index.progress()?;
        let root = self.index.root();
        Ok(Batch {
            songs: files.iter().map(|file| song::found(file, root)).collect(),
            waiting: progress.waiting,
            unread: progress.unread,
            untagged: progress.untagged,
            finished,
        })
    }

    /// Reads `folders`, and writes down what is in them.
    fn read_folders(&mut self, folders: Vec<DavPath>, control: &Control) -> Result<(), Halt> {
        let answers = self.few_at_a_time(folders, control, |server, folder| server.list(folder))?;
        for (folder, answer) in answers {
            match answer {
                Ok(listing) => self.index.read(&folder, &listing)??,
                Err(problem) => self.index.skip(&folder, problem == Problem::Forbidden)??,
            }
        }
        Ok(())
    }

    /// Reads the tags of `songs`, and writes them down.
    fn read_tags(&mut self, songs: Vec<Untagged>, control: &Control) -> Result<(), Halt> {
        let answers = self.few_at_a_time(songs, control, |server, song| {
            tag_reader::read(server, &song.path)
        })?;
        for (song, answer) in answers {
            let tags = answer.ok().map(Option::unwrap_or_default);
            self.index.tag(&song, tags.as_ref())??;
        }
        Ok(())
    }

    /// Gives what `ask` says about each of `these`. Those that failed are
    /// asked about again first, where that may help. Once one still fails, the
    /// rest is left for later: the server may be gone.
    ///
    /// Fails when the server doesn't answer for the music folder either.
    fn few_at_a_time<T: Send, A: Send>(
        &self,
        these: Vec<T>,
        control: &Control,
        ask: impl Fn(&F, &T) -> Result<A, Problem> + Sync,
    ) -> Result<Answers<T, A>, Halt> {
        let (send, answers) = std::sync::mpsc::channel();
        let left = Mutex::new(these.into_iter());
        let failing = AtomicBool::new(false);
        let next = || {
            let done = failing.load(Ordering::Relaxed);
            (!done).then(|| lock(&left).next()).flatten()
        };
        let (server, together) = (&self.server, &self.together);
        let timed = |this: &T| {
            let since = Instant::now();
            let answer = ask(server, this);
            let took = since.elapsed();
            let mut together = lock(together);
            if answer.as_ref().is_err_and(may_pass) {
                together.lost();
            } else {
                together.read(in_ms(took));
            }
            drop(together);
            control.make_way(took);
            answer
        };
        let is_wanted = |number: usize| number < lock(together).now() as usize;
        std::thread::scope(|threads| {
            for number in (0..MOST_OUT as usize).filter(|number| is_wanted(*number)) {
                let (send, next, timed, failing) = (send.clone(), &next, &timed, &failing);
                let pauses = &self.pace.pauses;
                threads.spawn(move || {
                    while is_wanted(number) && control.turn(number) {
                        let Some(this) = next() else { return };
                        let answer = patiently(pauses, control, || timed(&this));
                        if answer.as_ref().is_err_and(may_pass) {
                            failing.store(true, Ordering::Relaxed);
                        }
                        let _ = send.send((this, answer));
                    }
                });
            }
        });
        drop(send);
        if control.is_stopped() {
            return Err(Halt::Stopped);
        }
        let answers: Answers<T, A> = answers.into_iter().collect();
        let says_no = |p: &Problem| matches!(p, Problem::Forbidden | Problem::Missing);
        let is_odd = |a: &Result<A, Problem>| a.as_ref().is_err_and(|p| !says_no(p));
        if !answers.iter().any(|(_, answer)| is_odd(answer)) {
            return Ok(answers);
        }
        // A name or password that was changed fails like one folder, too.
        self.still_answers(control)?;
        let answers = answers.into_iter().map(|(this, answer)| {
            if !answer.as_ref().is_err_and(may_pass) || control.is_stopped() {
                return (this, answer);
            }
            // It may have been the connection.
            let again = timed(&this);
            (this, again)
        });
        let answers: Answers<T, A> = answers.collect();
        if answers.iter().any(|(_, a)| a.as_ref().is_err_and(may_pass)) {
            self.still_answers(control)?;
        }
        if control.is_stopped() {
            return Err(Halt::Stopped);
        }
        Ok(answers)
    }

    /// Asks for the music folder, for as long as a connection that dropped
    /// may take to come back.
    fn still_answers(&self, control: &Control) -> Result<(), Halt> {
        let root = self.index.root();
        let answer = patiently(&self.pace.outage, control, || self.server.look_at(root));
        if control.is_stopped() {
            return Err(Halt::Stopped);
        }
        answer.map(|_| ()).map_err(Halt::Server)
    }
}

/// Asks again after each of the `pauses` when the answer may be better then.
fn patiently<T>(
    pauses: &[Duration],
    control: &Control,
    ask: impl Fn() -> Result<T, Problem>,
) -> Result<T, Problem> {
    let mut answer = ask();
    for pause in pauses {
        if !answer.as_ref().is_err_and(may_pass) {
            break;
        }
        control.rest(*pause);
        if control.is_stopped() {
            break;
        }
        answer = ask();
    }
    answer
}

/// Whether a problem can go away by itself.
fn may_pass(problem: &Problem) -> bool {
    match problem {
        Problem::Unreachable | Problem::TimedOut | Problem::BadAnswer | Problem::ServerError(_) => {
            true
        }
        Problem::BadAddress
        | Problem::Insecure(_)
        | Problem::CertificateChanged(_)
        | Problem::Cleartext
        | Problem::LoginNeeded
        | Problem::LoginRefused
        | Problem::LoginUnsupported
        | Problem::Forbidden
        | Problem::Missing
        | Problem::NotWebdav
        | Problem::Redirected => false,
    }
}
