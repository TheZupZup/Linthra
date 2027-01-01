//! Random runs of the player's desk, over a pretend engine that behaves like
//! Android's or like libmpv. Everything `JustAudioPlaybackController` waits
//! for (a url, an open, a seek, a stop, a timer, a queued pause) ends in
//! random order while the listener plays, skips, seeks and edits the queue,
//! calls come and go, a cast takes over and the machine sleeps. In the runs
//! with faults, copies fail to resolve, open or start, streams drop, and
//! sources stall.
//!
//! What must hold whatever the order:
//!
//! - nothing starts sound the listener didn't ask for, under a cast, or for a
//!   song other than the queue's current one;
//! - no song is skipped for them unless they allowed it;
//! - a source that reached its end is finished with once, and no other is;
//! - automatic recovery runs out;
//! - once everything has ended, the player says what the engine does: no
//!   spinner that never ends, no sound under a paused, stopped or failed
//!   track, and the track shown is the queue's;
//! - and what the listener did last is what happened.

use std::collections::VecDeque;

use crate::playback_rules::{FailureKind, FocusAction, RecoveryPolicy};
use crate::player_desk::*;
use crate::stream_recovery::Status;
use crate::track_end::RepeatMode;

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

const S: i64 = 1_000_000;
const LENGTH: i64 = 180 * S;
const REFILL: i64 = 30 * S;

/// Tracks 10, 20, 30... are songs. A song's other copy is one more.
fn song(track: TrackId) -> i32 {
    track / 10
}

/// Every other song is on a second server too.
fn copies(track: TrackId) -> Vec<TrackId> {
    let main = song(track) * 10;
    if song(track) % 2 == 0 {
        vec![main, main + 1]
    } else {
        vec![main]
    }
}

/// Another copy than the one that failed, to try after it.
fn others(track: TrackId) -> Vec<TrackId> {
    copies(track).into_iter().filter(|&c| c > track).collect()
}

/// What the engine tells the player, in the order it happened.
#[derive(Clone, Copy, Debug)]
enum Said {
    State(Processing, bool),
    Position(i64),
    Duration,
    Error,
    /// It found no audio output to play through.
    NoOutput,
}

/// The source in the engine.
#[derive(Clone, Copy, Debug)]
struct Source {
    track: TrackId,
    at: i64,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Server {
    Answers,
    /// It sends nothing more, and nothing says so.
    Silent,
    /// It sends far too little to play.
    Trickles,
}

/// The audio engine: what it has, what it is doing, and what it has said that
/// the player hasn't heard yet.
#[derive(Debug)]
struct Engine {
    linux: bool,
    source: Option<Source>,
    playing: bool,
    state: Processing,
    /// libmpv keeps saying completed after a rewind.
    says_completed: bool,
    /// Times a source reached its end, or was moved there while paused.
    ends: u32,
    /// Its server stopped sending, or sends next to nothing, so a source
    /// that is buffering stays there for as long as it is to play.
    server: Server,
    said: VecDeque<Said>,
}

impl Engine {
    fn say(&mut self) {
        let state = if self.says_completed && self.state == Processing::Ready {
            Processing::Completed
        } else {
            self.state
        };
        self.said.push_back(Said::State(state, self.playing));
    }

    fn audible(&self) -> bool {
        self.source.is_some() && self.playing && self.state == Processing::Ready
    }

    fn opens(&mut self) {
        self.source = None;
        self.says_completed = false;
        self.server = Server::Answers;
        self.state = Processing::Loading;
        self.say();
    }

    fn opened(&mut self, track: TrackId) {
        self.source = Some(Source { track, at: 0 });
        self.said.push_back(Said::Position(0));
        self.said.push_back(Said::Duration);
        self.state = Processing::Ready;
        self.say();
    }

    /// Runs out of audio while the server does `server`.
    fn runs_dry(&mut self, server: Server) {
        self.server = server;
        self.says_completed = false;
        self.state = Processing::Buffering;
        self.say();
    }

    fn lets_go(&mut self) {
        self.source = None;
        self.says_completed = false;
        self.state = Processing::Idle;
        self.say();
    }

    fn plays(&mut self, playing: bool) {
        if self.playing == playing {
            return;
        }
        self.playing = playing;
        self.say();
        if playing && !self.linux {
            self.end_if_there();
        }
    }

    /// Android ends a source it is asked to play at its end.
    fn end_if_there(&mut self) {
        if self.audible() && self.source.is_some_and(|s| s.at >= LENGTH) {
            self.ends += 1;
            self.state = Processing::Completed;
            self.say();
        }
    }

    fn seeks(&mut self, to: i64) {
        let Some(source) = self.source.as_mut() else {
            return;
        };
        source.at = to.min(LENGTH);
        self.said.push_back(Said::Position(to));
        if self.linux && !self.audible() && to >= LENGTH {
            // libmpv says nothing about this one, so the player finishes it.
            self.ends += 1;
        }
        if self.state == Processing::Completed && to < LENGTH {
            self.state = Processing::Ready;
            if self.linux {
                self.says_completed = true;
            } else {
                self.say();
            }
        }
        if self.linux && self.playing && to >= LENGTH && self.state == Processing::Ready {
            self.reaches_end();
        }
        self.end_if_there();
    }

    fn reaches_end(&mut self) {
        self.ends += 1;
        self.says_completed = false;
        self.state = Processing::Completed;
        self.say();
    }

    /// Plays on for a while.
    fn runs(&mut self, us: i64) {
        if !self.audible() {
            return;
        }
        let Some(source) = self.source.as_mut() else {
            return;
        };
        if source.at >= LENGTH {
            return;
        }
        source.at = (source.at + us).min(LENGTH);
        let at = source.at;
        self.said.push_back(Said::Position(at));
        if at >= LENGTH {
            self.reaches_end();
        }
    }
}

/// How far a load has come.
#[derive(Clone, Debug)]
struct Load {
    generation: u32,
    /// The track it is for, and its copies still to try.
    track: TrackId,
    left: VecDeque<TrackId>,
    /// The copy being tried.
    copy: TrackId,
}

/// Something the player waits for.
#[derive(Clone, Debug)]
enum Wait {
    Url(Load),
    Open(Load, u32),
    Level(Load, u32),
    Aim(Load, u32, i64),
    Seek(u32, i64),
    Replay(u32),
    Stop { removed: bool },
    Backoff(u32),
    AfterSleep,
    SaveSkip(TrackId, (u32, u32)),
}

/// A step on the chain that keeps focus changes in order.
#[derive(Clone, Copy, Debug)]
enum Queued {
    Pause(u32),
    Resume(u32),
    Volume,
}

fn seeks(wait: &Wait) -> bool {
    matches!(wait, Wait::Aim(..) | Wait::Seek(..) | Wait::Replay(..))
}

struct World {
    rng: Rng,
    faults: bool,
    /// Songs fade into each other, on an engine each.
    fades: bool,
    /// The next song is on its way to the engine, and the engine has it.
    offer: Option<u32>,
    next: bool,
    desk: Desk,
    engine: Engine,
    tracks: Vec<TrackId>,
    at: usize,
    repeat: RepeatMode,
    waits: Vec<Wait>,
    chain: VecDeque<Queued>,
    epoch: u32,
    /// The timers that are set.
    wait_timer: bool,
    /// Seeks out for a source the engine has let go of since.
    void: usize,
    watchdog: bool,
    /// How often in a row it was told to go on waiting.
    looks: u32,
    /// How far a server that trickles has come.
    trickled: i64,
    pause_timer: bool,
    hold_timer: bool,
    /// The automatic step whose load is out.
    step: Option<(u32, u32)>,
    /// The source being started, by its start's number.
    starting: Option<u32>,
    start_failed: bool,
    /// The recovery that is out, and the load it waits for.
    recovering: Option<(u32, Option<u32>)>,
    sleeping: Option<Option<u32>>,
    waiting_on: Option<TrackId>,
    kept: Option<TrackId>,
    tick: Option<i64>,
    shown: Option<TrackId>,
    view: View,
    allowed: Option<bool>,
    /// Whether the listener wants sound, and whether a cast has it.
    wants: bool,
    cast: bool,
    finished: u32,
    /// Loads since the listener did anything or anything played.
    automatic: u32,
    errors_heard: bool,
    /// The player gave up the source in the engine for want of an output. It
    /// may still hold it, if the loss was an older source's.
    given_up: bool,
    traced: bool,
}

fn kinds(rng: &mut Rng) -> FailureKind {
    [
        FailureKind::TemporarySource,
        FailureKind::UnplayableMedia,
        FailureKind::LocalFileUnavailable,
        FailureKind::SourceSignInRequired,
    ][rng.below(4)]
}

impl World {
    fn new(seed: u64, linux: bool, faults: bool) -> Self {
        let mut desk = Desk::new(
            Setup {
                idle_is_failure: linux,
                silent_at_paused_end: linux,
                cubic_level: linux,
                listener_recoveries: 3,
            },
            Some(RecoveryPolicy {
                retry_delay_ms: 10_000,
                advance_delay_ms: 5_000,
                max_advance_delay_ms: 5_000,
                max_consecutive_failures: 6,
            }),
        );
        desk.queue_is(None, false);
        let view = desk.view();
        World {
            rng: Rng(seed.wrapping_mul(0x9E37_79B9_7F4A_7C15) | 1),
            faults,
            fades: false,
            offer: None,
            next: false,
            desk,
            engine: Engine {
                linux,
                source: None,
                playing: false,
                state: Processing::Idle,
                says_completed: false,
                ends: 0,
                server: Server::Answers,
                said: VecDeque::new(),
            },
            tracks: Vec::new(),
            at: 0,
            repeat: RepeatMode::Off,
            waits: Vec::new(),
            chain: VecDeque::new(),
            epoch: 0,
            wait_timer: false,
            void: 0,
            watchdog: false,
            looks: 0,
            trickled: 0,
            pause_timer: false,
            hold_timer: false,
            step: None,
            starting: None,
            start_failed: false,
            recovering: None,
            sleeping: None,
            waiting_on: None,
            kept: None,
            tick: None,
            shown: None,
            view,
            allowed: None,
            wants: false,
            cast: false,
            finished: 0,
            automatic: 0,
            errors_heard: false,
            given_up: false,
            traced: false,
        }
    }

    fn current(&self) -> Option<TrackId> {
        self.tracks.get(self.at).copied()
    }

    fn tell_queue(&mut self) {
        self.desk
            .queue_is(self.current(), self.at + 1 < self.tracks.len());
    }

    fn tell_whole_queue(&mut self) {
        self.desk.queue_holds(self.tracks.clone(), self.at);
    }

    fn trace(&self, what: impl Fn() -> String) {
        if self.traced {
            eprintln!("{}", what());
        }
    }

    fn a_server(&mut self) -> Server {
        [Server::Answers, Server::Silent, Server::Trickles][self.rng.below(3)]
    }

    fn fails(&mut self, one_in: usize) -> bool {
        self.faults && self.rng.one_in(one_in)
    }

    // Carrying out the steps, as `_run` does. Returns the load they opened.

    fn run(&mut self, steps: Vec<Step>, given: Option<TrackId>, tries: &[TrackId]) -> Option<u32> {
        let mut load = None;
        for step in steps {
            self.trace(|| format!("    {step:?}"));
            match step {
                Step::Show(form, view) => {
                    match form {
                        Form::Same | Form::Edited | Form::Stopped => {}
                        Form::Copy { .. } => self.shown = given,
                        Form::Fresh => self.shown = self.current(),
                        Form::Waiting => self.shown = self.waiting_on,
                        Form::Failed(which) => self.shown = Some(self.failed(which, given)),
                    }
                    self.view = view;
                }
                Step::Note(_) => {}
                Step::ForgetTick => self.tick = None,
                Step::ArmWatchdog => {
                    self.watchdog = true;
                    self.looks = 0;
                }
                Step::CancelWatchdog => self.watchdog = false,
                Step::StartWait { failure, .. } => {
                    self.waiting_on = Some(self.failed(failure, given));
                    self.wait_timer = true;
                }
                Step::CancelWait => self.wait_timer = false,
                Step::KeepFailure => self.kept = given,
                Step::StartPauseTimer => self.pause_timer = true,
                Step::CancelPauseTimer => self.pause_timer = false,
                Step::StartHoldTimer => self.hold_timer = true,
                Step::CancelHoldTimer => self.hold_timer = false,
                Step::SupersedeFocus => self.epoch += 1,
                Step::QueuePause => {
                    self.epoch += 1;
                    self.chain.push_back(Queued::Pause(self.epoch));
                }
                Step::QueueResume => {
                    self.epoch += 1;
                    self.chain.push_back(Queued::Resume(self.epoch));
                }
                Step::QueueVolume => self.chain.push_back(Queued::Volume),
                Step::Open { generation } => {
                    self.automatic += 1;
                    assert!(self.automatic < 60, "it never stops loading");
                    load = Some(generation);
                    let track = if tries.is_empty() {
                        self.current().unwrap()
                    } else {
                        given.unwrap()
                    };
                    let mut left: VecDeque<_> = if tries.is_empty() {
                        copies(track).into()
                    } else {
                        tries.to_vec().into()
                    };
                    let copy = left.pop_front().unwrap();
                    self.waits.push(Wait::Url(Load {
                        generation,
                        track,
                        left,
                        copy,
                    }));
                }
                Step::MoveTo(at) => {
                    assert_eq!(self.allowed, Some(true), "skipped without leave");
                    self.at = at as usize;
                    self.tell_queue();
                }
                Step::TakeCopy => {
                    self.tracks[self.at] = given.unwrap();
                    self.tell_queue();
                }
                Step::EnginePlay => {
                    assert!(self.wants, "sound nobody asked for");
                    assert!(!self.cast, "sound under a cast");
                    if let Some(source) = self.engine.source {
                        assert_eq!(
                            Some(song(source.track)),
                            self.current().map(song),
                            "another song's sound"
                        );
                    }
                    self.engine.plays(true);
                }
                Step::EnginePause => self.engine.plays(false),
                Step::EngineSeek {
                    position_us,
                    generation,
                } => self.waits.push(Wait::Seek(generation, position_us)),
                Step::Replay { source } => self.waits.push(Wait::Replay(source)),
                Step::Finished => {
                    self.finished += 1;
                    self.automatic = 0;
                }
                Step::Next => load = self.skip(),
                Step::Restart => load = self.restart(),
                Step::SourceLost => self.engine_error(),
                Step::FailStart => self.start_failed = true,
                Step::ReadError => self.stream_error(),
                Step::TakeNextBack => {
                    assert!(self.next, "nothing to take back");
                    self.next = false;
                }
            }
        }
        load
    }

    fn failed(&self, which: Failure, given: Option<TrackId>) -> TrackId {
        match which {
            Failure::Given => given,
            Failure::Pending => self.waiting_on,
            Failure::Held => self.kept,
        }
        .expect("a failure the player has")
    }

    fn act(&mut self, steps: Vec<Step>) -> Option<u32> {
        self.run(steps, None, &[])
    }

    fn play_current(&mut self) -> Option<u32> {
        self.tell_queue();
        let steps = self.desk.play_current();
        self.act(steps)
    }

    fn skip(&mut self) -> Option<u32> {
        if self.at + 1 >= self.tracks.len() {
            return None;
        }
        self.at += 1;
        self.play_current()
    }

    fn restart(&mut self) -> Option<u32> {
        self.at = 0;
        self.tell_queue();
        let steps = self.desk.play_again();
        self.act(steps)
    }

    fn engine_error(&mut self) {
        self.errors_heard = true;
        let steps = self.desk.engine_fails();
        self.act(steps);
        // The start waiting on its seek hears it at once.
        if self.start_failed {
            self.start_failed = false;
            let aim = self.waits.iter().position(
                |w| matches!(w, Wait::Aim(_, id, _) | Wait::Level(_, id) if Some(*id) == self.starting),
            );
            if let Some(i) = aim {
                if seeks(&self.waits[i]) && self.void == self.seeks_out() {
                    self.void -= 1;
                }
                let (Wait::Aim(load, id, _) | Wait::Level(load, id)) = self.waits.remove(i) else {
                    unreachable!()
                };
                self.source_fails_to_start(load, id);
            }
        }
    }

    fn stream_error(&mut self) {
        let retryable = !self.rng.one_in(3);
        self.recover(retryable);
    }

    fn recover(&mut self, retryable: bool) {
        let Some(track) = self.current() else { return };
        let Some(recovery) = self.desk.stream_fails(retryable) else {
            return;
        };
        self.recovering = Some((recovery.token, None));
        self.act(recovery.steps);
        if recovery.reconnects {
            self.waits.push(Wait::Backoff(recovery.token));
            return;
        }
        self.tell_whole_queue();
        let others = others(track);
        let kind = kinds(&mut self.rng);
        let steps = self.desk.stream_lost(track, kind, !others.is_empty());
        let load = self.run(steps, Some(track), &others);
        self.recovery_waits_for(recovery.token, load);
    }

    fn recovery_waits_for(&mut self, token: u32, load: Option<u32>) {
        if load.is_some() {
            self.recovering = Some((token, load));
        } else {
            let steps = self.desk.stream_recovery_ends(token);
            self.act(steps);
        }
    }

    // A load, from one await to the next, as `_load` does.

    /// The copy being tried doesn't work: the next one, or the failure.
    fn next_copy(&mut self, mut load: Load) {
        if let Some(copy) = load.left.pop_front() {
            load.copy = copy;
            self.waits.push(Wait::Url(load));
            return;
        }
        self.tell_whole_queue();
        let kind = kinds(&mut self.rng);
        let steps = self.desk.load_failed(load.generation, kind);
        self.run(steps, Some(load.track), &[]);
        self.load_over(load.generation);
    }

    /// Whoever awaited the load goes on.
    fn load_over(&mut self, generation: u32) {
        if let Some((token, load)) = self.step {
            if load == generation {
                self.step = None;
                let steps = self.desk.recovery_ends(token);
                self.act(steps);
            }
        }
        if let Some((token, Some(load))) = self.recovering {
            if load == generation {
                self.recovering = None;
                let steps = self.desk.stream_recovery_ends(token);
                self.act(steps);
            }
        }
        if self.sleeping == Some(Some(generation)) {
            self.sleeping = None;
            self.desk.sleep_recovery_ends();
        }
    }

    fn seeks_out(&self) -> usize {
        self.waits.iter().filter(|w| seeks(w)).count()
    }

    fn engine_seeks(&mut self, to: i64) {
        if self.void > 0 {
            self.void -= 1;
        } else {
            self.engine.seeks(to);
        }
    }

    fn hand_over(&mut self, load: Load, attempt: u32) {
        // A newer source takes the engine from one still opening.
        let cut = self.waits.iter().position(|w| matches!(w, Wait::Open(..)));
        self.engine.opens();
        self.given_up = false;
        self.void = self.seeks_out();
        self.waits.push(Wait::Open(load, attempt));
        if let Some(i) = cut {
            let Wait::Open(old, attempt) = self.waits.remove(i) else {
                unreachable!()
            };
            self.open_cut_short(old, attempt);
        }
    }

    fn open_cut_short(&mut self, load: Load, attempt: u32) {
        let again = self.desk.hand_over_again(load.generation, attempt);
        assert_eq!(again, None, "the player cut it short itself");
        self.open_fails(load);
    }

    fn open_fails(&mut self, load: Load) {
        let steps = self.desk.open_failed(load.generation);
        self.act(steps);
        if self.desk.owns(load.generation) {
            self.next_copy(load);
        } else {
            // The rest of the pass ends at its next check.
            self.overtaken(load.generation);
        }
    }

    fn overtaken(&mut self, generation: u32) {
        self.desk.load_ends(generation, false);
        self.load_over(generation);
    }

    fn source_opens(&mut self, load: Load, attempt: u32) {
        self.engine.opened(load.copy);
        if self.fails(6) {
            // It opened, and has yet to send enough to start on.
            let server = self.a_server();
            self.engine.runs_dry(server);
        }
        self.desk.opened(attempt);
        let steps = self.desk.copy_starts(load.generation, load.copy, true);
        if steps.is_empty() {
            self.desk.load_ends(load.generation, true);
            self.load_over(load.generation);
            return;
        }
        self.run(steps, Some(load.copy), &[]);
        let id = self.desk.start_begins(load.generation);
        self.starting = Some(id);
        self.waits.push(Wait::Level(load, id));
    }

    fn aim(&mut self, load: Load, id: u32) {
        if let Some(to) = self.desk.next_aim(load.generation) {
            self.waits.push(Wait::Aim(load, id, to));
            return;
        }
        self.start_over_with(id);
        self.desk.start_ends(id, load.generation, false);
        let steps = self.desk.start_settles(load.generation);
        self.act(steps);
        self.desk.load_ends(load.generation, true);
        self.load_over(load.generation);
    }

    fn start_over_with(&mut self, id: u32) {
        if self.starting == Some(id) {
            self.starting = None;
        }
    }

    fn source_fails_to_start(&mut self, load: Load, id: u32) {
        let steps = self.desk.start_failed(load.generation);
        self.act(steps);
        self.start_over_with(id);
        self.desk.start_ends(id, load.generation, true);
        let steps = self.desk.copy_failed(load.generation);
        self.run(steps, Some(load.track), &[]);
        if self.desk.owns(load.generation) {
            self.next_copy(load);
        } else {
            self.overtaken(load.generation);
        }
    }

    /// One of the things the player waits for ends.
    fn end_wait(&mut self, wait: Wait) {
        match wait {
            Wait::Url(load) => {
                if self.fails(4) {
                    self.next_copy(load);
                } else if !self.desk.owns(load.generation) {
                    self.overtaken(load.generation);
                } else {
                    let attempt = self.desk.hand_over(load.generation);
                    self.hand_over(load, attempt);
                }
            }
            Wait::Open(load, attempt) => {
                if self.fails(12) {
                    // Cut short by the engine itself, once.
                    if let Some(again) = self.desk.hand_over_again(load.generation, attempt) {
                        self.hand_over(load, again);
                        return;
                    }
                }
                if self.fails(4) {
                    self.engine.lets_go();
                    self.open_fails(load);
                } else {
                    self.source_opens(load, attempt);
                }
            }
            Wait::Level(load, id) => self.aim(load, id),
            Wait::Aim(load, id, to) => {
                self.engine_seeks(to);
                self.desk.aim_landed(load.generation);
                self.aim(load, id);
            }
            Wait::Seek(generation, to) => {
                self.engine_seeks(to);
                let steps = self.desk.seek_landed(generation);
                self.act(steps);
            }
            Wait::Replay(source) => {
                self.engine_seeks(0);
                let steps = self.desk.replay_landed(source);
                self.act(steps);
            }
            Wait::Stop { removed } => {
                self.desk.engine_stopped();
                let steps = self.desk.stopped(removed);
                self.act(steps);
            }
            Wait::Backoff(token) => {
                let steps = self.desk.reconnect_due(token);
                let load = self.act(steps);
                self.recovery_waits_for(token, load);
            }
            Wait::AfterSleep => {
                let steps = self.desk.sleep_recovery_due();
                let load = self.act(steps);
                self.sleeping = load.map(Some);
                if load.is_none() {
                    self.desk.sleep_recovery_ends();
                }
            }
            Wait::SaveSkip(failed, moment) => {
                self.tell_whole_queue();
                let steps = self.desk.skip_past(failed, moment);
                self.wants |= !steps.is_empty();
                self.run(steps, Some(failed), &[]);
            }
        }
    }

    // What can happen next.

    fn hear(&mut self) {
        let Some(said) = self.engine.said.pop_front() else {
            return;
        };
        self.trace(|| format!("{said:?}"));
        match said {
            Said::State(state, playing) => {
                if state == Processing::Completed {
                    // Positions come several times a second, so the last one
                    // is shown by now.
                    self.show_tick();
                }
                let steps = self.desk.engine_reports(state, playing);
                self.act(steps);
                if self.view.status == Status::Playing {
                    self.automatic = 0;
                }
            }
            Said::Position(at) => {
                if self.desk.position_ticks(at, REFILL) {
                    self.tick = Some(at);
                }
            }
            Said::Duration => {
                let steps = self.desk.duration_known(LENGTH);
                self.act(steps);
            }
            Said::Error => self.engine_error(),
            Said::NoOutput => {
                let track = self.current();
                let steps = self.desk.output_lost();
                self.given_up |= !steps.is_empty();
                self.run(steps, track, &[]);
            }
        }
    }

    fn show_tick(&mut self) {
        if let Some(at) = self.tick.take() {
            let steps = self.desk.position_shows(at);
            self.act(steps);
        }
    }

    fn chain_moves(&mut self) {
        match self.chain.pop_front() {
            Some(Queued::Pause(epoch)) if epoch == self.epoch => self.engine.plays(false),
            Some(Queued::Resume(epoch)) if epoch == self.epoch => {
                let steps = self.desk.resumes();
                self.act(steps);
            }
            _ => {}
        }
    }

    fn wait_over(&mut self) {
        self.wait_timer = false;
        self.tell_whole_queue();
        let Some((token, steps)) = self.desk.recovery_due() else {
            return;
        };
        match self.act(steps) {
            Some(load) => self.step = Some((token, load)),
            None => {
                let steps = self.desk.recovery_ends(token);
                self.act(steps);
            }
        }
    }

    /// Lets one thing the player waits for happen. False when there is none.
    fn settle_one(&mut self) -> bool {
        let soon = [
            !self.engine.said.is_empty(),
            !self.waits.is_empty(),
            !self.chain.is_empty(),
            self.tick.is_some(),
            self.pause_timer,
            // One that is not to play yet fills up sooner or later.
            self.engine.state == Processing::Buffering
                && (self.engine.server == Server::Answers || !self.engine.playing),
        ];
        let mut ready: Vec<usize> = (0..6).filter(|&i| soon[i]).collect();
        if ready.is_empty() {
            // The long timers only run out once nothing else is left.
            if self.wait_timer {
                ready.push(6);
            }
            if self.watchdog {
                ready.push(7);
            }
        }
        if ready.is_empty() {
            return false;
        }
        match ready[self.rng.below(ready.len())] {
            0 => self.hear(),
            1 => {
                let mut i = self.rng.below(self.waits.len());
                if seeks(&self.waits[i]) {
                    // The engine takes its seeks in turn.
                    i = self.waits.iter().position(seeks).unwrap();
                }
                let engine = seeks(&self.waits[i])
                    || matches!(self.waits[i], Wait::Open(..) | Wait::Stop { .. });
                if engine && !self.engine.said.is_empty() {
                    // It answers in order: what it said before comes first.
                    self.hear();
                    self.check();
                    return true;
                }
                let wait = self.waits.remove(i);
                self.trace(|| format!("{wait:?}"));
                self.end_wait(wait);
            }
            2 => self.chain_moves(),
            3 => self.show_tick(),
            4 => {
                self.pause_timer = false;
                let steps = self.desk.pause_timer_fires();
                self.act(steps);
            }
            5 => {
                self.engine.state = Processing::Ready;
                self.engine.say();
                self.engine.end_if_there();
            }
            6 => self.wait_over(),
            _ => {
                self.watchdog = false;
                if self.engine.server == Server::Trickles {
                    self.trickled += S;
                }
                self.desk.buffers(self.trickled);
                match self.desk.stall_due() {
                    Stall::Over => {}
                    Stall::Wait => {
                        self.looks += 1;
                        assert!(self.looks < 12, "it waits for good");
                        self.watchdog = true;
                    }
                    Stall::Dead => self.recover(true),
                }
            }
        }
        self.check();
        true
    }

    fn settle(&mut self) {
        for _ in 0..3000 {
            if !self.settle_one() {
                return;
            }
        }
        panic!("it never settles");
    }

    /// What always holds.
    fn check(&self) {
        assert_eq!(self.desk.waiting(), self.wait_timer, "the wait's timer");
        assert!(self.finished <= self.engine.ends, "finished twice");
        assert!(!self.next || self.desk.next_is_out(), "left in the engine");
        let now = self.desk.view();
        assert_eq!(
            (now.status, now.position_us, now.duration_us),
            (
                self.view.status,
                self.view.position_us,
                self.view.duration_us
            ),
            "what was last published"
        );
    }

    // The listener, and the rest of the world.

    fn acts(&mut self) {
        self.automatic = 0;
    }

    fn listener(&mut self) {
        let what = self.rng.below(100);
        self.trace(|| format!("listener {what}"));
        match what {
            0..=13 => self.presses_play(),
            14..=24 => self.presses_pause(),
            25..=38 => self.skips(),
            39..=52 => {
                let to = [0, 30 * S, 90 * S, LENGTH][self.rng.below(4)];
                self.seeks(to);
            }
            53..=57 => self.stops(),
            58..=66 => self.picks_a_queue(),
            67..=69 => {
                self.repeat =
                    [RepeatMode::Off, RepeatMode::All, RepeatMode::One][self.rng.below(3)];
                self.desk.set_repeat(self.repeat);
                self.edited();
                self.other_next();
            }
            70..=73 => {
                let track = (1 + self.rng.below(8)) as i32 * 10;
                if !self.tracks.is_empty() {
                    self.tracks.push(track);
                    self.tell_queue();
                    self.edited();
                    self.other_next();
                }
            }
            74..=76 => {
                self.tracks.truncate(self.at + 1);
                self.tell_queue();
                self.edited();
                self.other_next();
            }
            77..=79 => self.removes_current(),
            80..=83 => {
                if self.view.status == Status::Error && !self.cast {
                    self.acts();
                    self.wants = true;
                }
                let steps = self.desk.retry();
                self.act(steps);
            }
            84..=86 => {
                if let (Status::Error, Some(track)) = (self.view.status, self.current()) {
                    self.acts();
                    let others = others(track);
                    if !others.is_empty() && !self.cast {
                        self.wants = true;
                    }
                    let steps = self.desk.try_another_source(!others.is_empty());
                    self.run(steps, Some(track), &others);
                }
            }
            87..=92 => {
                let allowed = !self.rng.one_in(3);
                self.allowed = Some(allowed);
                self.tell_whole_queue();
                let failed = self.shown.filter(|_| self.view.status == Status::Error);
                let moment = self.desk.moment();
                let steps = self.desk.allow_skip(allowed);
                self.act(steps);
                if let (Some(failed), true) = (failed, self.rng.one_in(2)) {
                    self.waits.push(Wait::SaveSkip(failed, moment));
                }
            }
            93..=94 => {
                let steps = self.desk.cancel_skip();
                self.act(steps);
            }
            _ => self.casts(),
        }
    }

    fn edited(&mut self) {
        if self.desk.counting_down() {
            self.tell_whole_queue();
        }
        let steps = self.desk.queue_edited();
        self.act(steps);
    }

    fn presses_play(&mut self) {
        if !self.cast {
            self.acts();
            self.wants = true;
        }
        let steps = self.desk.play();
        self.act(steps);
    }

    fn presses_pause(&mut self) {
        self.acts();
        self.wants = false;
        let steps = self.desk.pause();
        self.act(steps);
        self.engine.plays(false);
    }

    fn skips(&mut self) {
        if self.at + 1 < self.tracks.len() {
            self.acts();
            self.wants = true;
            self.skip();
        }
    }

    fn picks_a_queue(&mut self) {
        self.acts();
        self.wants = true;
        let n = 1 + self.rng.below(5);
        self.tracks = (0..n)
            .map(|_| (1 + self.rng.below(8)) as i32 * 10)
            .collect();
        self.at = self.rng.below(n);
        self.play_current();
    }

    fn seeks(&mut self, to: i64) {
        self.acts();
        let steps = self.desk.seek(to);
        self.act(steps);
    }

    fn stop_engine(&mut self, removed: bool) {
        self.acts();
        self.wants = false;
        let steps = self.desk.stop();
        self.act(steps);
        self.engine.playing = false;
        self.engine.lets_go();
        self.waits.push(Wait::Stop { removed });
        if let Some(i) = self.waits.iter().position(|w| matches!(w, Wait::Open(..))) {
            let Wait::Open(load, attempt) = self.waits.remove(i) else {
                unreachable!()
            };
            self.open_cut_short(load, attempt);
        }
    }

    fn stops(&mut self) {
        self.stop_engine(false);
    }

    fn removes_current(&mut self) {
        if self.tracks.is_empty() {
            return;
        }
        self.tracks.remove(self.at);
        self.at = self.at.min(self.tracks.len().saturating_sub(1));
        self.tell_queue();
        self.stop_engine(true);
    }

    /// A cast takes the audio, or gives it back.
    fn casts(&mut self) {
        self.acts();
        if let Some(steps) = self.desk.suspend() {
            self.cast = true;
            self.wants = false;
            self.act(steps);
            self.engine.plays(false);
            return;
        }
        self.cast = false;
        self.wants = self.rng.one_in(2);
        self.tell_queue();
        let steps = self.desk.take_back(20 * S, self.wants);
        self.act(steps);
    }

    fn interrupted(&mut self, action: FocusAction) {
        if action == FocusAction::PausePermanent && !self.cast {
            self.wants = false;
        }
        let steps = self.desk.interrupted(action);
        self.act(steps);
    }

    fn surroundings(&mut self) {
        let what = self.rng.below(12);
        self.trace(|| format!("surroundings {what}"));
        match what {
            0..=2 => self.interrupted(FocusAction::PauseTransient),
            3..=5 => self.interrupted(FocusAction::Resume),
            6 => self.interrupted(FocusAction::PausePermanent),
            7 => self.interrupted(FocusAction::Duck),
            8 => self.interrupted(FocusAction::Unduck),
            9 => {
                if !self.cast {
                    self.wants = false;
                }
                let steps = self.desk.unplugged();
                self.act(steps);
            }
            10 => {
                let (reloads, steps) = self.desk.wakes();
                self.act(steps);
                if reloads && self.desk.sleep_recovery_begins() {
                    self.sleeping = Some(None);
                    self.waits.push(Wait::AfterSleep);
                }
            }
            _ => {
                let steps = self.desk.foregrounded();
                self.act(steps);
                // The hold runs out long after the pause it goes with.
                if self.hold_timer && !self.pause_timer && self.rng.one_in(3) {
                    self.hold_timer = false;
                    let steps = self.desk.hold_timer_fires();
                    self.act(steps);
                }
            }
        }
    }

    /// The source playing drops, stalls, or fails while paused.
    fn engine_acts_up(&mut self) {
        let under_way = self.engine.source.is_some_and(|s| s.at < LENGTH);
        if !under_way || self.engine.state != Processing::Ready {
            return;
        }
        self.trace(|| "engine acts up".into());
        if self.rng.one_in(3) {
            let server = self.a_server();
            self.engine.runs_dry(server);
            return;
        }
        if self.engine.linux && self.rng.one_in(3) {
            self.engine.said.push_back(Said::NoOutput);
        }
        self.engine.lets_go();
        if !self.engine.linux {
            self.engine.said.push_back(Said::Error);
        }
    }

    /// Another song plays next than what the engine was given, or none does.
    fn other_next(&mut self) {
        if self.desk.next_is_out() {
            let steps = self.desk.next_changed();
            self.act(steps);
        }
    }

    /// The next song is given to the engine, a step at a time, and the engine
    /// goes on to it.
    fn follows(&mut self) {
        if let Some(offer) = self.offer.take() {
            let took = self.rng.below(4) > 0;
            match self.desk.next_offered(offer, took) {
                Offer::Stands => {
                    assert!(!self.next, "it had one");
                    self.next = true;
                }
                Offer::TakeBack => assert!(took && !self.next),
                Offer::Over => {}
            }
        } else if self.next {
            if self.engine.audible() && self.engine.said.is_empty() {
                let steps = self.desk.engine_reports(Processing::Buffering, true);
                self.act(steps);
                if self.next {
                    self.next = false;
                    let steps = self.desk.goes_on();
                    assert!(!steps.is_empty(), "it was still wanted");
                    self.leaves(steps);
                }
            }
        } else {
            self.offer = self.desk.next_wanted(LENGTH - 5 * S);
        }
    }

    /// The song plays into its last seconds, and the next one starts on the
    /// other engine meanwhile. This one is heard no more.
    fn fades_out(&mut self) {
        self.show_tick();
        let steps = self.desk.fades_out();
        if steps.is_empty() {
            return;
        }
        self.leaves(steps);
    }

    /// The song playing is heard no more, and another engine is given the one
    /// that comes next.
    fn leaves(&mut self, steps: Vec<Step>) {
        self.trace(|| "goes on".into());
        let opening = self.waits.iter().any(|w| matches!(w, Wait::Open(..)));
        assert!(!opening && self.starting.is_none(), "a load is out");
        self.engine = Engine {
            source: None,
            playing: false,
            state: Processing::Idle,
            says_completed: false,
            ends: self.engine.ends + 1,
            server: Server::Answers,
            said: VecDeque::new(),
            ..self.engine
        };
        self.engine.say();
        self.void = self.seeks_out();
        let load = self.act(steps);
        assert!(load.is_some(), "nothing to fade into");
    }

    fn anything(&mut self) {
        match self.rng.below(100) {
            0..=21 => self.listener(),
            22..=27 => self.surroundings(),
            28..=40 => {
                // A source is on its way to its start for a moment only.
                // So is one on its way back to it.
                let rewinds = self.waits.iter().any(|w| matches!(w, Wait::Replay(_)));
                let us = match self.starting {
                    Some(_) => S,
                    None if rewinds => S,
                    None => [S, 20 * S, 40 * S, LENGTH][self.rng.below(4)],
                };
                self.engine.runs(us);
            }
            41..=43 if self.faults => self.engine_acts_up(),
            44..=47 if self.fades => self.fades_out(),
            48..=56 if self.fades => self.follows(),
            _ => {
                self.settle_one();
            }
        }
        self.check();
    }

    // Once everything has ended.

    fn check_settled(&self) {
        if self.cast {
            // The receiver says what plays from here.
            assert!(!self.engine.playing, "sound under a cast");
            return;
        }
        let status = self.view.status;
        assert!(
            matches!(
                status,
                Status::Idle | Status::Playing | Status::Paused | Status::Completed | Status::Error
            ),
            "left on {status:?}"
        );
        // Asked to play at its very end, libmpv says it does, in silence. The
        // player still believes it for a source sent there while it was out of
        // audio.
        let silent = self.engine.source.is_some_and(|s| s.at >= LENGTH)
            && !(self.engine.server != Server::Answers && status == Status::Playing);
        let sounds = self.engine.audible() && !silent;
        assert_eq!(
            sounds,
            status == Status::Playing,
            "what it says is not what it does: {status:?}, {:?}",
            self.engine
        );
        assert!(
            self.wants || !self.engine.audible(),
            "sound nobody asked for"
        );
        assert!(
            self.view.play_when_ready || status != Status::Playing,
            "the media session is told it won't play"
        );
        if self.current().is_some() {
            assert_eq!(self.shown, self.current(), "the track shown");
        }
        if let (Status::Playing | Status::Paused, Some(source)) = (status, self.engine.source) {
            if !self.given_up {
                assert_eq!(Some(source.track), self.current(), "the track loaded");
                assert_eq!(self.view.position_us, source.at, "where it is");
            }
        }
    }

    /// It plays, or played what was left of the queue's last song.
    fn sounds(&self) -> bool {
        self.engine.audible()
            || (self.view.status == Status::Completed && self.view.position_us >= LENGTH)
    }

    /// The listener does one last thing, everything works, and it is what
    /// happened.
    fn last_word(&mut self) {
        if self.cast {
            self.casts();
            self.settle();
        }
        self.interrupted(FocusAction::Resume);
        self.settle();
        // Give the errors on their way a chance to be over first.
        if self.tracks.is_empty() {
            self.picks_a_queue();
        }
        let what = self.rng.below(7);
        self.trace(|| format!("last word {what}"));
        self.errors_heard = false;
        match what {
            0 => {
                self.presses_play();
                self.settle();
                assert!(self.sounds(), "Play: {:?}", self.view);
            }
            1 => {
                self.presses_pause();
                self.settle();
                assert!(!self.engine.playing, "Pause");
            }
            2 => {
                self.stops();
                self.settle();
                assert_eq!(self.view.status, Status::Idle, "Stop");
                assert_eq!(self.view.position_us, 0);
            }
            3 => {
                self.seeks(70 * S);
                self.settle();
                assert_eq!(self.view.position_us, 70 * S, "Seek: {:?}", self.view);
                if self.given_up {
                    self.presses_play();
                    self.settle();
                    assert!(self.sounds(), "Play after the loss: {:?}", self.view);
                    assert_eq!(self.view.position_us, 70 * S, "opened where it was");
                }
            }
            4 => {
                self.picks_a_queue();
                self.seeks(70 * S);
                self.settle();
                assert!(self.sounds(), "Pick: {:?}", self.view);
                assert_eq!(self.view.position_us, 70 * S, "Pick and seek");
            }
            5 => {
                self.picks_a_queue();
                self.presses_pause();
                self.settle();
                assert!(!self.engine.playing, "Pick and pause");
                self.presses_play();
                self.settle();
                assert!(self.sounds(), "and play: {:?}", self.view);
            }
            _ => {
                self.picks_a_queue();
                self.settle();
                self.interrupted(FocusAction::PauseTransient);
                self.settle();
                assert!(!self.engine.playing, "a call");
                if self.rng.one_in(2) {
                    self.picks_a_queue();
                }
                self.settle();
                assert!(!self.engine.playing, "a pick during a call");
                self.interrupted(FocusAction::Resume);
                self.settle();
                assert!(self.sounds(), "after the call: {:?}", self.view);
            }
        }
        self.check_settled();
    }
}

fn run(seed: u64, linux: bool, faults: bool, fades: bool) {
    let mut world = World::new(seed, linux, faults);
    world.fades = fades;
    let traced = std::env::var("PLAYER_SEED").is_ok_and(|s| s.parse() == Ok(seed));
    world.traced = traced;
    if world.rng.one_in(2) {
        world.allowed = Some(true);
        world.desk.allow_skip(true);
    }
    world.picks_a_queue();
    for _ in 0..40 + world.rng.below(80) {
        world.anything();
    }
    world.settle();
    world.check_settled();
    world.faults = false;
    world.last_word();
}

fn runs(linux: bool, faults: bool, fades: bool) {
    // PLAYER_RUNS widens the range: rare orders need a --release run of a
    // few hundred thousand.
    let count = std::env::var("PLAYER_RUNS")
        .ok()
        .and_then(|n| n.parse().ok())
        .unwrap_or(1500);
    for seed in 0..count {
        if std::panic::catch_unwind(|| run(seed, linux, faults, fades)).is_err() {
            panic!("seed {seed}, linux {linux}, faults {faults}, fades {fades}");
        }
    }
}

#[test]
fn whatever_the_order_the_player_does_what_was_asked_last() {
    runs(false, false, false);
}

#[test]
fn and_so_when_copies_fail_and_streams_drop() {
    runs(false, true, false);
}

#[test]
fn and_so_over_libmpv() {
    runs(true, false, false);
}

#[test]
fn and_so_over_libmpv_with_failures() {
    runs(true, true, false);
}

#[test]
fn and_so_when_songs_fade_into_each_other() {
    runs(true, false, true);
}

#[test]
fn and_so_when_a_song_that_fades_in_fails() {
    runs(true, true, true);
}
