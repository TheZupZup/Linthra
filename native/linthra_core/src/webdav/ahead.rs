//! Songs on this device while they play, so that a connection slower than the
//! file still gives music.
//!
//! A WebDAV server sends a file as it is and can't make a smaller one. What
//! helps is time: a song is fetched as fast as the connection goes, also while
//! the player has enough or is paused, and what came stays. Going back, or
//! opening the song again after the connection dropped, then costs nothing.
//!
//! A player goes on as soon as it has a few seconds. On a connection that
//! can't keep up that is a gap every few seconds, for the whole song. So once
//! it waits for sound it gets nothing until the rest of the song can play
//! through, or until waiting longer is worse: a few longer waits instead of
//! dozens of short ones.
//!
//! The files have no name, so nothing of them is left when the app ends,
//! however it does.

use std::fs::{self, File, OpenOptions};
use std::io;
use std::os::unix::fs::FileExt;
use std::path::Path;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Condvar, Mutex, MutexGuard};
use std::time::{Duration, Instant};

use super::client::NoFile;
use super::stream::{Facts, Flow, Source};
use crate::local_server::{lock, token};

/// How many songs are here at most: the one that plays, the next, and those
/// just played. And how large together.
const MOST_SONGS: usize = 4;
const MOST_BYTES: u64 = 512 << 20;

/// How far a fast connection reads ahead of what the player took, which is
/// already ahead of what plays.
const AHEAD: u64 = 4 << 20;

/// How long a song that was asked for is taken to be what the server has.
const CHECKED_FOR: Duration = Duration::from_secs(10 * 60);

/// The speed under which a connection is slow for any song, when it isn't
/// known how long this one plays: a CD's worth of FLAC.
const SLOW: f64 = 160.0;

/// How long the player may be kept waiting for the start of a song, and for
/// the rest of one that ran dry.
const WAIT_TO_START: Duration = Duration::from_secs(15);
const WAIT_TO_GO_ON: Duration = Duration::from_secs(25);

/// How long a read takes at least when what it gives was still on its way, and
/// how much the system holds at most for one who doesn't read.
const WAITED: Duration = Duration::from_millis(1);
const BUFFERED: usize = 8 << 20;

const CHUNK: usize = 64 * 1024;

/// How fast the server sends, in bytes a millisecond, the last few seconds
/// counting most.
#[derive(Default)]
struct Rate {
    bytes: f64,
    time: f64,
    /// The most of it that came in one go.
    largest: f64,
    /// What came since the last pause, until one of it had to be waited for.
    /// It may have come during the pause, which says nothing of the speed.
    waiting: Option<usize>,
}

impl Rate {
    /// Nothing is read for now, while the server may still be sending.
    fn pause(&mut self) {
        self.waiting = Some(0);
    }

    fn add(&mut self, bytes: usize, took: Duration) {
        if let Some(waiting) = self.waiting.as_mut() {
            *waiting += bytes;
            if took >= WAITED || *waiting > BUFFERED {
                self.waiting = None;
            }
            return;
        }
        let took = took.as_secs_f64() * 1000.0;
        let faded = 0.5_f64.powf(took / 8000.0);
        self.bytes = self.bytes * faded + bytes as f64;
        self.time = self.time * faded + took;
        self.largest = (self.largest * faded).max(bytes as f64);
    }

    /// None until enough came to tell: over less than a second, what comes in
    /// one go makes up most of it.
    fn known(&self) -> Option<f64> {
        self.is_known().then(|| self.bytes / self.time.max(0.1))
    }

    /// The same for who relies on it. Where packets get lost, what came after
    /// one of them arrives in one go with it, and says little of what follows.
    fn relied_on(&self) -> Option<f64> {
        let bytes = self.bytes - self.largest;
        self.is_known().then(|| bytes / self.time.max(0.1))
    }

    fn is_known(&self) -> bool {
        self.time >= 1000.0 || self.bytes >= 262_144.0
    }
}

struct Kept {
    id: u64,
    /// Another one when the song on the server changed: what belongs to one is
    /// never mixed with the other.
    file: Arc<File>,
    facts: Facts,
    size: u64,
    /// The bytes that are here, in order and apart.
    have: Vec<(u64, u64)>,
    /// How fast it is played, in bytes a millisecond.
    played: Option<f64>,
    /// As it was opened, for whoever fetches it.
    flow: Option<Flow>,
    source: Source,
    checked: Instant,
    /// Where the player last read.
    at: u64,
    was_read: bool,
    failed: Option<io::ErrorKind>,
}

impl Kept {
    /// Where the bytes that are here from `at` on end. `at` when it isn't.
    fn until(&self, at: u64) -> u64 {
        let part = self.have.iter().find(|(from, to)| *from <= at && at < *to);
        part.map_or(at, |(_, to)| *to)
    }

    fn add(&mut self, from: u64, to: u64) {
        let (mut from, mut to) = (from, to);
        self.have.retain(|&(other_from, other_to)| {
            let is_apart = other_to < from || to < other_from;
            if !is_apart {
                (from, to) = (from.min(other_from), to.max(other_to));
            }
            is_apart
        });
        let at = self.have.partition_point(|part| part.0 < from);
        self.have.insert(at, (from, to));
    }

    fn is_slow(&self, rate: &Rate) -> bool {
        let needed = self.played.map_or(SLOW, |played| played * 1.5);
        rate.known().is_some_and(|rate| rate < needed)
    }

    /// Whether playing can go on from `at` for good.
    fn is_enough(&self, at: u64, rate: &Rate) -> bool {
        let here = (self.until(at) - at) as f64;
        let left = (self.size - at) as f64;
        let Some(played) = self.played else {
            return true;
        };
        let Some(rate) = rate.relied_on() else {
            return here >= left.min(played * 10_000.0);
        };
        // While this plays, the rest comes. Connections don't hold their
        // speed, so not all of it is counted on.
        let needed = left * (1.0 - 0.95 * rate / played);
        here >= needed.max(played * 2_000.0).min(left)
    }
}

/// Someone reading a song: a request of the player.
struct Reader {
    id: u64,
    song: u64,
    from: u64,
    at: u64,
    end: u64,
}

/// The player waits for sound.
struct Hold {
    since: Instant,
    /// How long it may be kept waiting.
    most: Duration,
    is_over: bool,
    /// What it got meanwhile.
    given: u64,
}

impl Hold {
    fn new(most: Duration) -> Self {
        Hold {
            since: Instant::now(),
            most,
            is_over: false,
            given: 0,
        }
    }
}

#[derive(Default)]
struct State {
    songs: Vec<Kept>,
    /// The newest last.
    readers: Vec<Reader>,
    last_reader: u64,
    /// The song that plays.
    current: Option<u64>,
    rate: Rate,
    hold: Option<Hold>,
    /// When this device last had no room for a song.
    no_room: Option<Instant>,
    is_closed: bool,
}

impl State {
    fn song(&self, id: u64) -> Option<&Kept> {
        self.songs.iter().find(|song| song.id == id)
    }

    /// Song `id`, as long as it is the one in `file`.
    fn song_in(&mut self, id: u64, file: &Arc<File>) -> Option<&mut Kept> {
        self.song_mut(id)
            .filter(|song| Arc::ptr_eq(&song.file, file))
    }

    fn song_mut(&mut self, id: u64) -> Option<&mut Kept> {
        self.songs.iter_mut().find(|song| song.id == id)
    }

    /// Finds out which song plays: the one asked for last. libmpv opens the
    /// next one once all of this one is here, and going back in this one then
    /// doesn't stop the next.
    fn follow(&mut self) {
        let lacks = |r: &&Reader| {
            self.song(r.song)
                .is_some_and(|song| song.failed.is_none() && song.until(r.at) < r.end)
        };
        let newest = self.readers.iter().rev().find(lacks);
        let playing = newest.or(self.readers.last());
        let Some(song) = playing.map(|r| r.song).filter(|s| self.current != Some(*s)) else {
            return;
        };
        self.current = Some(song);
        if self.hold.is_some() {
            self.hold = Some(Hold::new(WAIT_TO_START));
        }
    }

    /// Whether the song that plays has yet to come, over a connection that
    /// has nothing to spare for anything else.
    fn is_behind(&self) -> bool {
        self.current
            .and_then(|id| self.song(id))
            .is_some_and(|song| {
                song.failed.is_none()
                    && song.until(song.at) < song.size
                    && self.readers.iter().any(|reader| reader.song == song.id)
                    && song.is_slow(&self.rate)
            })
    }

    /// What of song `id` to fetch now.
    fn wanted(&self, id: u64) -> Want {
        let Some(song) = self.song(id).filter(|_| !self.is_closed) else {
            return Want::Over;
        };
        if song.failed.is_some() {
            return Want::Nothing;
        }
        if self.current != Some(id) {
            return self.wanted_ahead(song);
        }
        let mut readers = self.readers.iter().filter(|r| r.song == id).rev();
        let Some(newest) = readers.clone().next() else {
            return Want::Nothing;
        };
        if let Some(dry) = readers.find(|r| r.at < r.end && song.until(r.at) == r.at) {
            return Want::From(dry.at);
        }
        let next = song.until(newest.at);
        if next >= song.size {
            Want::Nothing
        } else if next - newest.at < AHEAD || song.is_slow(&self.rate) {
            Want::From(next)
        } else {
            Want::Later
        }
    }

    /// The same for one that doesn't play yet: the last one opened, once all
    /// of the one that plays is here, when the connection needs a head start.
    fn wanted_ahead(&self, song: &Kept) -> Want {
        let is_next = self.songs.last().is_some_and(|last| last.id == song.id);
        let is_done = self
            .current
            .and_then(|id| self.song(id))
            .is_some_and(|playing| {
                playing.failed.is_none() && playing.until(playing.at) >= playing.size
            });
        let next = song.until(0);
        if is_next && is_done && !song.was_read && next < song.size && song.is_slow(&self.rate) {
            Want::From(next)
        } else {
            Want::Nothing
        }
    }

    /// How much `reader` may have now.
    fn allowance(&mut self, reader: usize) -> u64 {
        let (song, at) = (self.readers[reader].song, self.readers[reader].at);
        let Some(song) = self.songs.iter().find(|s| s.id == song) else {
            return 0;
        };
        let here = song.until(at).min(self.readers[reader].end) - at;
        if self.current != Some(song.id) {
            return here;
        }
        let Some(hold) = self.hold.as_mut().filter(|hold| !hold.is_over) else {
            return here;
        };
        let waited = hold.since.elapsed();
        if waited >= hold.most || song.is_enough(at, &self.rate) {
            hold.is_over = true;
            return here;
        }
        // Players give up on a connection that is silent for a few seconds.
        let played = song.played.unwrap_or(0.0);
        let trickle = (waited.as_secs() * 1000) as f64 * played / 20.0;
        here.min((trickle as u64).saturating_sub(hold.given))
    }
}

/// What to do for a song.
#[derive(Debug, PartialEq, Eq)]
enum Want {
    From(u64),
    /// Nothing now, but the same transfer goes on soon.
    Later,
    Nothing,
    /// It isn't kept any more.
    Over,
}

struct Shared {
    state: Mutex<State>,
    /// Something of it has changed.
    moved: Condvar,
    /// [State::is_behind], for others to look at.
    is_behind: Arc<AtomicBool>,
}

impl Shared {
    fn changed(&self, state: &mut State) {
        state.follow();
        self.is_behind.store(state.is_behind(), Ordering::Relaxed);
        self.moved.notify_all();
    }

    fn wait<'a>(&self, state: MutexGuard<'a, State>, time: Duration) -> MutexGuard<'a, State> {
        let waited = self.moved.wait_timeout(state, time);
        waited.unwrap_or_else(|broken| broken.into_inner()).0
    }
}

/// The songs that are here, or on their way.
#[derive(Clone)]
pub struct Ahead(Arc<Shared>);

impl Ahead {
    /// `is_behind` tells others when to leave the connection to the song.
    pub fn new(is_behind: Arc<AtomicBool>) -> Self {
        Ahead(Arc::new(Shared {
            state: Mutex::default(),
            moved: Condvar::new(),
            is_behind,
        }))
    }

    /// Whether song `id` can start without asking the server for it.
    pub fn is_ready(&self, id: u64) -> bool {
        let mut state = lock(&self.0.state);
        let is_ready = state.song(id).is_some_and(|song| {
            song.failed.is_none()
                && song.checked.elapsed() < CHECKED_FOR
                && (song.until(0) > 0 || song.flow.is_some())
        });
        if is_ready {
            // Again the one opened last.
            if let Some(at) = state.songs.iter().position(|song| song.id == id) {
                let song = state.songs.remove(at);
                state.songs.push(song);
            }
        }
        is_ready
    }

    /// Keeps song `id` in a file in `folder` as `flow` brings it, which starts
    /// at its beginning. It plays for `duration`, if that is known. Gives
    /// `flow` back when that can't be.
    pub fn keep(
        &self,
        id: u64,
        flow: Flow,
        duration: Option<Duration>,
        folder: &Path,
    ) -> Option<Flow> {
        let facts = flow.facts().clone();
        let Some(size) = facts.size.filter(|size| (1..=MOST_BYTES).contains(size)) else {
            return Some(flow);
        };
        let played = duration
            .filter(|duration| *duration >= Duration::from_secs(1))
            .map(|duration| size as f64 / duration.as_millis() as f64);
        let mut state = lock(&self.0.state);
        let is_full = |at: Instant| at.elapsed() < CHECKED_FOR;
        if state.is_closed || state.no_room.is_some_and(is_full) {
            return Some(flow);
        }
        if let Some(at) = state.songs.iter().position(|song| song.id == id) {
            let mut song = state.songs.remove(at);
            if song.facts.is_same(&facts) {
                song.checked = Instant::now();
                song.failed = None;
                song.played = played.or(song.played);
                if song.until(0) == 0 {
                    song.flow = Some(flow);
                }
                state.songs.push(song);
                self.0.changed(&mut state);
                return None;
            }
        }
        let Some(file) = unnamed(folder) else {
            return Some(flow);
        };
        let current = state.current;
        while state.songs.len() >= MOST_SONGS
            || state.songs.iter().map(|song| song.size).sum::<u64>() + size > MOST_BYTES
        {
            let Some(oldest) = state.songs.iter().position(|song| Some(song.id) != current) else {
                // Only the one that plays is left, and it stays.
                return Some(flow);
            };
            state.songs.remove(oldest);
        }
        let file = Arc::new(file);
        for song in &mut state.songs {
            // Those the player never came for hold a connection each.
            song.flow = None;
        }
        state.songs.push(Kept {
            id,
            file: Arc::clone(&file),
            facts,
            size,
            have: Vec::new(),
            played,
            source: flow.source().clone(),
            flow: Some(flow),
            checked: Instant::now(),
            at: 0,
            was_read: false,
            failed: None,
        });
        self.0.changed(&mut state);
        drop(state);
        let shared = Arc::clone(&self.0);
        let fetching = std::thread::Builder::new()
            .name("linthra-webdav-ahead".into())
            .spawn(move || fetch(&shared, id, &file));
        if fetching.is_err() {
            let mut state = lock(&self.0.state);
            let at = state.songs.iter().position(|song| song.id == id);
            let flow = at.and_then(|at| state.songs.remove(at).flow);
            return flow;
        }
        None
    }

    /// What is known of song `id`, when it is kept.
    pub fn facts(&self, id: u64) -> Option<Facts> {
        lock(&self.0.state).song(id).map(|song| song.facts.clone())
    }

    /// Starts to read song `id` from the byte `from` up to `end`. None when it
    /// isn't kept.
    pub fn read(&self, id: u64, from: u64, end: u64) -> Option<Reading> {
        let mut state = lock(&self.0.state);
        let song = state.song_mut(id)?;
        song.at = from;
        song.was_read = true;
        // Whoever asks again after it failed has it tried again.
        song.failed = None;
        let file = Arc::clone(&song.file);
        if state.current == Some(id) {
            if let Some(hold) = state.hold.as_mut() {
                // It was sought in.
                hold.most = WAIT_TO_START;
            }
        }
        state.last_reader += 1;
        let reader = state.last_reader;
        state.readers.push(Reader {
            id: reader,
            song: id,
            from,
            at: from,
            end,
        });
        self.0.changed(&mut state);
        Some(Reading {
            shared: Arc::clone(&self.0),
            id: reader,
            file,
        })
    }

    /// Whether the player waits for sound.
    pub fn playback(&self, waits_for_sound: bool) {
        let mut state = lock(&self.0.state);
        if waits_for_sound == state.hold.is_some() {
            return;
        }
        state.hold = waits_for_sound.then(|| {
            let has_played = state.readers.last().is_some_and(|r| r.at > r.from);
            Hold::new(if has_played {
                WAIT_TO_GO_ON
            } else {
                WAIT_TO_START
            })
        });
        self.0.changed(&mut state);
    }

    /// Lets go of every song, and ends those that are read.
    pub fn close(&self) {
        let mut state = lock(&self.0.state);
        state.is_closed = true;
        state.songs.clear();
        self.0.changed(&mut state);
    }
}

/// A new file in `folder` that nobody else finds. None when there is none to
/// be had.
fn unnamed(folder: &Path) -> Option<File> {
    fs::create_dir_all(folder).ok()?;
    let path = folder.join(format!("song-{}", token()?));
    let file = OpenOptions::new()
        .read(true)
        .write(true)
        .create_new(true)
        .open(&path)
        .ok()?;
    fs::remove_file(&path).ok()?;
    Some(file)
}

/// Fetches song `id` for as long as it is kept in `file`.
fn fetch(shared: &Shared, id: u64, file: &Arc<File>) {
    let mut flow: Option<Flow> = None;
    let mut buffer = vec![0; CHUNK];
    let mut is_paused = false;
    loop {
        let mut state = lock(&shared.state);
        let from = loop {
            if state.song_in(id, file).is_none() {
                return;
            }
            match state.wanted(id) {
                Want::From(from) => break from,
                Want::Later => {}
                Want::Nothing => flow = None,
                Want::Over => return,
            }
            is_paused = true;
            state = shared.wait(state, Duration::from_secs(60));
        };
        let Some(song) = state.song_mut(id) else {
            return;
        };
        if let Some(opened) = song.flow.take() {
            flow = Some(opened);
            is_paused = true;
        }
        let (source, facts) = (song.source.clone(), song.facts.clone());
        if std::mem::take(&mut is_paused) {
            state.rate.pause();
        }
        drop(state);

        let got = match flow.take().filter(|flow| flow.at() == from) {
            Some(flow) => Ok(flow),
            None => again(&source, &facts, from),
        }
        .and_then(|mut opened| {
            let since = Instant::now();
            let is_over = || !matches!(lock(&shared.state).wanted(id), Want::From(_));
            let read = opened.read_on(&mut buffer, is_over)?;
            if read == 0 {
                return Err(io::ErrorKind::UnexpectedEof.into());
            }
            let took = since.elapsed();
            file.write_all_at(&buffer[..read], from)
                .map_err(|_| io::ErrorKind::StorageFull)?;
            flow = Some(opened);
            Ok((read, took))
        });

        let mut state = lock(&shared.state);
        match got {
            Ok((read, took)) => {
                state.rate.add(read, took);
                if let Some(song) = state.song_in(id, file) {
                    song.add(from, from + read as u64);
                }
            }
            Err(error) => {
                flow = None;
                // It was left in the middle, for another song say.
                let is_kept = state.song_in(id, file).is_some();
                if is_kept && matches!(state.wanted(id), Want::From(_)) {
                    fail(&mut state, id, error.kind());
                }
            }
        }
        shared.changed(&mut state);
    }
}

/// Song `id` can't be fetched on. What is here of it stays, unless it isn't of
/// one file.
fn fail(state: &mut State, id: u64, kind: io::ErrorKind) {
    let is_full = kind == io::ErrorKind::StorageFull;
    if is_full {
        state.no_room = Some(Instant::now());
    }
    // It is another file by now.
    if is_full || kind == io::ErrorKind::InvalidData {
        state.songs.retain(|song| song.id != id);
    } else if let Some(song) = state.song_mut(id) {
        song.failed = Some(kind);
    }
}

/// The song from `from` on, when it is still the one of `facts`.
fn again(source: &Source, facts: &Facts, from: u64) -> io::Result<Flow> {
    let flow = Flow::open(source.clone(), from, None).map_err(|no_file| match no_file {
        NoFile::PastTheEnd(_) => io::ErrorKind::InvalidData,
        NoFile::Problem(_) => io::ErrorKind::ConnectionAborted,
    })?;
    if !flow.facts().is_same(facts) {
        return Err(io::ErrorKind::InvalidData.into());
    }
    Ok(flow)
}

/// One request of the player for a song.
pub struct Reading {
    shared: Arc<Shared>,
    id: u64,
    file: Arc<File>,
}

impl Reading {
    /// The next bytes, once they are here and it is time for them. 0 at the
    /// end of what was asked for.
    pub fn read_on(&self, buffer: &mut [u8], is_over: impl Fn() -> bool) -> io::Result<usize> {
        let mut state = lock(&self.shared.state);
        loop {
            let at = state.readers.iter().position(|r| r.id == self.id);
            let Some(at) = at else {
                return Err(io::ErrorKind::NotFound.into());
            };
            let (song, from, end) = {
                let reader = &state.readers[at];
                (reader.song, reader.at, reader.end)
            };
            if from >= end {
                return Ok(0);
            }
            let Some(kept) = state.song_in(song, &self.file) else {
                return Err(io::ErrorKind::NotFound.into());
            };
            let failed = kept.failed;
            let is_dry = kept.until(from) == from;
            let most = state.allowance(at).min(buffer.len() as u64) as usize;
            if most > 0 {
                drop(state);
                let read = self.file.read_at(&mut buffer[..most], from)?;
                if read == 0 {
                    return Err(io::ErrorKind::UnexpectedEof.into());
                }
                let mut state = lock(&self.shared.state);
                if let Some(reader) = state.readers.iter_mut().find(|r| r.id == self.id) {
                    reader.at += read as u64;
                }
                if let Some(hold) = state.hold.as_mut() {
                    hold.given += read as u64;
                }
                if let Some(song) = state.song_mut(song) {
                    song.at = from + read as u64;
                }
                self.shared.changed(&mut state);
                return Ok(read);
            }
            if let Some(kind) = failed.filter(|_| is_dry) {
                return Err(kind.into());
            }
            state = self.shared.wait(state, Duration::from_millis(200));
            if is_over() {
                return Err(io::ErrorKind::ConnectionAborted.into());
            }
        }
    }
}

impl Drop for Reading {
    fn drop(&mut self) {
        let mut state = lock(&self.shared.state);
        state.readers.retain(|reader| reader.id != self.id);
        self.shared.changed(&mut state);
    }
}

#[cfg(test)]
#[path = "ahead_test.rs"]
mod tests;
