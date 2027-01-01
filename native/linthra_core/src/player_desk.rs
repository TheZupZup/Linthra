//! What the on-device player knows and decides: which load owns playback,
//! which song the engine really holds, whether a source ended or was lost,
//! what a failure leads to, and what a call or a headset does meanwhile.
//!
//! `JustAudioPlaybackController` (lib/core/services/) keeps the engine, the
//! awaits, the timers, the streams, the tracks and the words. It tells the
//! desk each thing that happens and carries out the steps it gets back, in
//! order. A track is only a number here: two are the same song from the same
//! provider when their numbers are equal.
//!
//! Awaits are where races live, so an answer that comes back from one names
//! what it was for (a load's generation, a recovery's token), and an answer
//! something newer has overtaken gets no steps. Newer intent always wins.
//!
//! Times are microseconds, as Dart's `Duration` counts them.

use std::collections::HashSet;

use crate::audio_focus::{self, Diagnostic, FocusCommand, FocusContext, FocusEvent, FocusState};
use crate::playback_rules::{FailureKind, FocusAction, RecoveryPolicy, RecoveryStep};
use crate::stream_recovery::{
    source_end, watchdog_arms, watchdog_fails, ReconnectBudget, SourceEnd, SourceGone, StallWatch,
    Status,
};
use crate::track_end::{track_end_action, RepeatMode, TrackEndAction};

/// A track, by the number Dart gave its uri.
pub type TrackId = i32;

/// Quick reconnects a track gets for a stream that dropped: one, so a
/// transient drop recovers without looping on a real outage.
const MAX_RECONNECTS: u32 = 1;

/// The part of the volume left while another app holds a duckable focus:
/// quieter, never silent.
const DUCKED: f64 = 0.3;

/// How long a song waits for a lost audio output before each try to go on. A
/// sound server that restarts is back within the first two.
const OUTPUT_RETRY_DELAYS_MS: [u64; 3] = [500, 2_000, 5_000];

/// What the engine says it is doing (`ProcessingState`), in Dart's order.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Processing {
    Idle,
    Loading,
    Buffering,
    Ready,
    Completed,
}

/// The engine's (processing, playing) pair as a status.
///
/// Buffering while it wants to play is a stall. Before the first play it is
/// still the track being prepared.
pub fn status_for(processing: Processing, playing: bool) -> Status {
    match (processing, playing) {
        (Processing::Idle, _) => Status::Idle,
        (Processing::Loading, _) | (Processing::Buffering, false) => Status::Loading,
        (Processing::Buffering, true) => Status::Buffering,
        (Processing::Ready, true) => Status::Playing,
        (Processing::Ready, false) => Status::Paused,
        (Processing::Completed, _) => Status::Completed,
    }
}

/// How the engine under the player behaves, and what the listener gets.
#[derive(Clone, Copy, Debug, Default)]
pub struct Setup {
    /// It reports a source it lost only as an idle state (libmpv on Linux).
    pub idle_is_failure: bool,
    /// It never reports the end a paused seek moved a source to (libmpv).
    pub silent_at_paused_end: bool,
    /// The sound it makes is the cube of the level it is given (libmpv).
    pub cubic_level: bool,
    /// Retry and Try another source, per failing track, before the error
    /// stops offering them: a source that is down can't be tapped forever.
    pub listener_recoveries: u32,
}

/// What a published state says, besides its tracks.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct View {
    pub status: Status,
    pub position_us: i64,
    pub duration_us: i64,
    /// The media service stays in the foreground across a focus pause.
    pub held: bool,
    pub play_when_ready: bool,
    /// The automatic skip is counting down.
    pub counting_down: bool,
    pub volume: f64,
    pub muted: bool,
    /// A sleep of the machine now would leave something to reload.
    pub watch_sleep: bool,
}

/// Which state a [`View`] is published on.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Form {
    /// The one shown now, with the view's own fields.
    Same,
    /// The one shown now, with the change the caller asked to publish.
    Edited,
    /// The one shown now, naming the copy of the song being started. Said
    /// again even if it looks the same when the copy is another provider's.
    Copy { changed: bool },
    /// A new one for the queue's current track.
    Fresh,
    /// A new one for the track shown now.
    Stopped,
    /// A new one for the failed track an automatic step waits on.
    Waiting,
    /// A new one for the failed track, with its failure.
    Failed(Failure),
}

/// Which failure (and track) Dart is to use.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Failure {
    /// The one the caller passed.
    Given,
    /// The one the automatic step waited on.
    Pending,
    /// The one kept for the saved choice.
    Held,
}

/// A breadcrumb for the diagnostics log.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Note {
    Focus(Diagnostic),
    RegainReloads,
    Retry,
    Advance,
    AdvanceAllowed,
    Settled,
    SettledSkipOff,
    SkipCancelled,
    SystemWake,
    SleepRecovery,
}

/// Which part of the diagnostics log a [`Note`] goes to.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum NoteKind {
    Focus,
    Recovery,
    Error,
    Lifecycle,
}

impl Note {
    pub fn text(self) -> (NoteKind, &'static str) {
        use Diagnostic::*;
        use NoteKind::*;
        match self {
            Note::Focus(diagnostic) => (
                Focus,
                match diagnostic {
                    LossTransientArmed => "loss-transient:scheduled armed=true",
                    LossTransientNotArmed => "loss-transient:scheduled armed=false",
                    LossPermanent => "loss-permanent:paused",
                    Ducked => "loss-duck:ducked",
                    UnduckRestored => "unduck:restored",
                    UnduckIgnored => "unduck:ignored",
                    RegainChurnAbsorbed => "regain:churn-absorbed",
                    RegainRecoveryStarts => "regain:recovery-starts",
                    RegainResumed => "regain:resumed",
                    RegainIgnored => "regain:ignored",
                    LossTransientPaused => "loss-transient:paused",
                    LossTransientAlreadyPaused => "loss-transient:already-paused",
                    HoldExpiredAfterRegain => "hold:expired-after-regain",
                    HoldExpired => "hold:expired",
                    NoisyPaused => "noisy:paused",
                },
            ),
            Note::RegainReloads => (Focus, "regain:reload"),
            Note::Retry => (Recovery, "retry"),
            Note::Advance => (Recovery, "advance"),
            Note::AdvanceAllowed => (Recovery, "advance:allowed"),
            Note::Settled => (Recovery, "settled"),
            Note::SettledSkipOff => (Recovery, "settled:auto-skip-off"),
            Note::SkipCancelled => (Recovery, "auto-skip-cancelled"),
            Note::SystemWake => (Lifecycle, "system-wake"),
            Note::SleepRecovery => (Error, "suspend-resume-recovery"),
        }
    }
}

/// One thing for the player to do.
#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Step {
    Show(Form, View),
    Note(Note),
    /// Drop the position tick waiting to be shown.
    ForgetTick,
    ArmWatchdog,
    CancelWatchdog,
    /// Wait on a failure, then ask [`Desk::recovery_due`].
    StartWait {
        failure: Failure,
        delay_ms: u64,
        countdown: bool,
    },
    CancelWait,
    /// Keep the given failure until the saved choice is read.
    KeepFailure,
    StartPauseTimer,
    CancelPauseTimer,
    StartHoldTimer,
    CancelHoldTimer,
    /// Any focus pause or resume still queued no longer counts.
    SupersedeFocus,
    QueuePause,
    QueueResume,
    QueueVolume,
    /// Load the current track (or the copies the caller has) as this
    /// generation.
    Open {
        generation: u32,
    },
    /// The queue moves to this position.
    MoveTo(u32),
    /// The queue's current track becomes the copy the caller names.
    TakeCopy,
    EnginePlay,
    EnginePause,
    EngineSeek {
        position_us: i64,
        generation: u32,
    },
    /// Rewind the source and ask [`Desk::replay_landed`].
    Replay {
        source: u32,
    },
    /// The current track was heard to its end.
    Finished,
    /// Skip to the next track.
    Next,
    /// Start the queue over.
    Restart,
    /// The source went away: read it as an engine error.
    SourceLost,
    /// The error is the opening load's own.
    FailStart,
    /// Work out what the error means and come back with it.
    ReadError,
    /// Take back the song the engine was given to go on to.
    TakeNextBack,
}

/// What a load was asked to do.
#[derive(Clone, Copy, Debug)]
struct Plan {
    generation: u32,
    track: TrackId,
    start_us: i64,
    autoplay: bool,
    /// The automatic step it belongs to.
    step: Option<u32>,
    /// It tries other copies of a track that already failed.
    others: bool,
}

/// A load whose source has not started (or declined to start) yet.
#[derive(Clone, Copy, Debug)]
struct Loading {
    generation: u32,
    /// Where the listener sought to meanwhile, and whether the source had
    /// already reported its end.
    seek: Option<(i64, bool)>,
    /// What the track had when the load began.
    position_us: i64,
    duration_us: i64,
    played: bool,
}

/// A source the engine has opened and the load is about to start.
#[derive(Clone, Copy, Debug)]
struct Start {
    generation: u32,
    /// Where it is being moved to, and as of when.
    target_us: Option<i64>,
    attempt: u32,
    after_end: bool,
    landed_us: Option<i64>,
}

/// The quick recovery of a stream that dropped.
#[derive(Clone, Copy, Debug)]
struct StreamRecovery {
    token: u32,
    generation: u32,
    track: TrackId,
    waiting: bool,
}

/// How long before the end of a song the engine is given the next one, and
/// the least it needs to open that in time.
const FOLLOW_AHEAD_US: i64 = 10_000_000;
const FOLLOW_AT_LEAST_US: i64 = 1_000_000;

/// The next song, for the engine to go on to by itself, so that no silence
/// comes between the two.
#[derive(Clone, Copy, Debug)]
struct Follower {
    attempt: u32,
    /// The song it follows.
    source: u32,
    generation: u32,
    /// The engine has it.
    given: bool,
}

/// What becomes of a song the engine was offered to go on to.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Offer {
    Stands,
    TakeBack,
    Over,
}

#[derive(Clone, Copy, Debug)]
struct Pending {
    track: TrackId,
    kind: FailureKind,
    generation: u32,
    advances: bool,
}

/// A failure that stopped only because the saved choice wasn't read yet.
#[derive(Clone, Copy, Debug)]
struct HeldChoice {
    track: TrackId,
    kind: FailureKind,
    delay_ms: u64,
    generation: u32,
}

#[derive(Clone, Copy, Debug)]
struct Seek {
    generation: u32,
    source: u32,
    to_us: i64,
    /// Where the track was thought to end when its length wasn't known.
    end_us: i64,
    /// Asked for while nothing was to sound.
    paused: bool,
}

/// The tracks that failed back to back, which is what bounds automatic
/// recovery.
#[derive(Clone, Debug, Default)]
struct Streak {
    failed: HashSet<TrackId>,
    failures: u32,
    retry_spent: bool,
    /// The tries spent on a lost audio output, and where it was lost last.
    output_retries: usize,
    output_lost_us: i64,
}

/// The queue as the desk needs it.
#[derive(Clone, Debug, Default)]
struct Queue {
    current: Option<TrackId>,
    has_next: bool,
    tracks: Vec<TrackId>,
    at: usize,
}

/// What a failure that dropped a stream gets.
#[derive(Clone, Debug, PartialEq)]
pub struct Recovery {
    pub token: u32,
    /// Wait and reload. Otherwise the track's other copies are tried.
    pub reconnects: bool,
    pub steps: Vec<Step>,
}

/// What the watchdog found.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Stall {
    /// Nothing is waiting any more.
    Over,
    /// Look again after as long: audio is still arriving, or something else
    /// bounds the wait for now.
    Wait,
    /// The stream is dead.
    Dead,
}

/// The recoveries an error offers now.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct Offers {
    pub retry: bool,
    pub another_source: bool,
    pub skip: bool,
    pub auto_skip: bool,
}

/// See the module docs.
#[derive(Clone, Debug)]
pub struct Desk {
    setup: Setup,
    policy: Option<RecoveryPolicy>,
    queue: Queue,
    repeat: RepeatMode,

    status: Status,
    position_us: i64,
    duration_us: i64,
    /// The track the published state names.
    shown: Option<TrackId>,
    /// Whether the source playing now is a direct stream.
    stream: bool,
    /// What the error shown now is.
    failure: Option<FailureKind>,
    volume: f64,
    muted: bool,

    /// The latest transport intent: whether a load that lands may sound.
    play_when_loaded: bool,
    suspended: bool,
    disposed: bool,
    stopping: u32,
    focus: FocusState,
    /// How often automatic recovery was called off, so a move waiting on an
    /// earlier answer gives way to anything since.
    holds: u32,

    /// Moves on with every action that changes what plays.
    generation: u32,
    /// The last generation that was a load, and the last that was a stop.
    last_load: u32,
    last_stop: u32,
    plan: Option<Plan>,
    loading: Option<Loading>,
    /// The load the listener pressed Play during, before it had a source.
    play_pressed: Option<u32>,
    starts: u32,
    start: Option<Start>,
    /// The [`Start::id`] whose source may still fail before it starts.
    starting: Option<u32>,

    /// The generation whose source the engine was last given.
    engine_source: u32,
    /// The engine's source that is no longer about the current track.
    abandoned: Option<u32>,
    /// The source whose end has been acted on.
    completed: Option<u32>,
    /// The source a replay is rewinding now.
    replaying: Option<u32>,
    /// The source a replay rewound that has reported nothing since.
    rewound: Option<u32>,
    /// The source that is at its very end, paused.
    paused_at_end: Option<u32>,
    last_report: Option<(Processing, bool)>,
    /// The engine's position since the last one shown.
    ticked_us: Option<i64>,
    /// Sources given to the engine. One load can give more than one.
    attempt: u32,
    opened: Option<u32>,
    loading_reported: Option<u32>,
    ended: Option<u32>,
    seek: Option<Seek>,

    /// How far the engine's source is buffered, once it says.
    buffered_us: Option<i64>,
    /// The wait the watchdog looks at, and the one for a source to open.
    stall: StallWatch,
    opening: StallWatch,

    /// Whether the track loaded now has made any sound.
    has_played: bool,
    reconnect: ReconnectBudget,
    tokens: u32,
    stream_recovery: Option<StreamRecovery>,
    /// The failing track Retry and Try another source are counted for.
    recoveries: Option<(TrackId, u32)>,

    streak: Streak,
    pending: Option<Pending>,
    counting_down: bool,
    /// The automatic step now running. It stays set until its load lands,
    /// even after it was told to stand down.
    running: Option<u32>,
    running_may_start: bool,
    /// The saved choice. None until it is read, which counts as off.
    skip_allowed: Option<bool>,
    held_choice: Option<HeldChoice>,

    /// The generation a system wake found playing, while its reload waits.
    sleep_recovery: Option<(u32, TrackId)>,

    followers: u32,
    follower: Option<Follower>,
    /// The source nothing can follow without a gap.
    unfollowed: Option<u32>,

    out: Vec<Step>,
}

/// Whether `status` is a wait on the way to sound.
fn busy(status: Status) -> bool {
    matches!(
        status,
        Status::Loading | Status::Buffering | Status::Reconnecting
    )
}

impl Desk {
    pub fn new(setup: Setup, policy: Option<RecoveryPolicy>) -> Self {
        Desk {
            setup,
            policy,
            queue: Queue::default(),
            repeat: RepeatMode::Off,
            status: Status::Idle,
            position_us: 0,
            duration_us: 0,
            shown: None,
            stream: false,
            failure: None,
            volume: 1.0,
            muted: false,
            play_when_loaded: false,
            suspended: false,
            disposed: false,
            stopping: 0,
            focus: FocusState::default(),
            holds: 0,
            generation: 0,
            last_load: 0,
            last_stop: 0,
            plan: None,
            loading: None,
            play_pressed: None,
            starts: 0,
            start: None,
            starting: None,
            engine_source: 0,
            abandoned: None,
            completed: None,
            replaying: None,
            rewound: None,
            paused_at_end: None,
            last_report: None,
            ticked_us: None,
            attempt: 0,
            opened: None,
            loading_reported: None,
            ended: None,
            seek: None,
            buffered_us: None,
            stall: StallWatch::default(),
            opening: StallWatch::default(),
            has_played: false,
            reconnect: ReconnectBudget::default(),
            tokens: 0,
            stream_recovery: None,
            recoveries: None,
            streak: Streak::default(),
            pending: None,
            counting_down: false,
            running: None,
            running_may_start: false,
            skip_allowed: None,
            held_choice: None,
            sleep_recovery: None,
            followers: 0,
            follower: None,
            unfollowed: None,
            out: Vec::new(),
        }
    }

    /// After a rule broke: everything under way is dropped and the player
    /// reads stopped, so the next Play loads the track afresh. The steps come
    /// with the next answer that has any.
    pub fn start_over(&mut self) {
        let mut fresh = Desk::new(self.setup, self.policy);
        fresh.queue = std::mem::take(&mut self.queue);
        fresh.repeat = self.repeat;
        fresh.shown = self.shown;
        fresh.volume = self.volume;
        fresh.muted = self.muted;
        fresh.suspended = self.suspended;
        fresh.disposed = self.disposed;
        fresh.skip_allowed = self.skip_allowed;
        // Nothing still on its way back may be taken for something new.
        fresh.generation = self.generation.wrapping_add(1);
        fresh.starts = self.starts;
        fresh.tokens = self.tokens;
        fresh.attempt = self.attempt;
        fresh.engine_source = self.engine_source;
        fresh.abandoned = Some(self.engine_source);
        fresh.followers = self.followers;
        if self.follower.is_some_and(|f| f.given) {
            fresh.out.push(Step::TakeNextBack);
        }
        *self = fresh;
        self.out.extend([
            Step::ForgetTick,
            Step::CancelWatchdog,
            Step::CancelWait,
            Step::CancelPauseTimer,
            Step::CancelHoldTimer,
            Step::SupersedeFocus,
            Step::EnginePause,
        ]);
        self.show(Form::Stopped);
    }

    pub fn take(&mut self) -> Vec<Step> {
        self.mind_follower();
        std::mem::take(&mut self.out)
    }

    // What is asked and answered on the spot.

    pub fn view(&self) -> View {
        View {
            status: self.status,
            position_us: self.position_us,
            duration_us: self.duration_us,
            held: self.focus.held,
            play_when_ready: self.play_when_loaded,
            counting_down: self.counting_down,
            volume: self.volume,
            muted: self.muted,
            watch_sleep: !self.suspended
                && !self.disposed
                && self.play_when_loaded
                && (self.status == Status::Playing || busy(self.status)),
        }
    }

    pub fn suspended(&self) -> bool {
        self.suspended
    }

    pub fn ducked(&self) -> bool {
        self.focus.ducked
    }

    /// Whether an automatic retry or move is waiting to run.
    pub fn waiting(&self) -> bool {
        self.pending.is_some()
    }

    pub fn counting_down(&self) -> bool {
        self.counting_down
    }

    pub fn skip_allowed(&self) -> Option<bool> {
        self.skip_allowed
    }

    /// Whether `generation` still owns playback.
    pub fn owns(&self, generation: u32) -> bool {
        self.generation == generation
    }

    fn underway(&self) -> bool {
        self.pending.is_some() || self.running.is_some()
    }

    fn load_in_flight(&self) -> bool {
        self.loading
            .is_some_and(|load| load.generation == self.generation)
    }

    /// Whether what the engine reports is about another track: the load in
    /// flight hasn't handed its source over yet, or a failed or stopped one
    /// left the song before it behind.
    fn holds_previous(&self) -> bool {
        (self.load_in_flight() && self.engine_source != self.generation)
            || self.abandoned == Some(self.engine_source)
    }

    /// Whether the engine is stopping the source it was last given. One it
    /// was given since goes away for its own reasons.
    fn stop_explains(&self) -> bool {
        self.stopping > 0 && self.engine_source < self.last_stop
    }

    /// The level for the engine, given what the track's ReplayGain asks for.
    /// The three attenuations multiply, so none can undo another.
    ///
    /// The gain and the duck are how loud it has to sound, so an engine that
    /// cubes its level gets their cube root. The listener's volume goes as it
    /// is: how a volume control feels is the engine's to say.
    pub fn level(&self, gain: f64) -> f64 {
        let volume = if self.muted { 0.0 } else { self.volume };
        let loudness = if self.focus.ducked {
            gain * DUCKED
        } else {
            gain
        };
        volume
            * if self.setup.cubic_level {
                loudness.cbrt()
            } else {
                loudness
            }
    }

    // The queue.

    /// What the queue has now.
    pub fn queue_is(&mut self, current: Option<TrackId>, has_next: bool) {
        self.queue.current = current;
        self.queue.has_next = has_next;
    }

    /// Every track in the queue, for the questions that look past the next
    /// one: what an automatic skip would land on.
    pub fn queue_holds(&mut self, tracks: Vec<TrackId>, at: usize) {
        self.queue.tracks = tracks;
        self.queue.at = at;
    }

    pub fn set_repeat(&mut self, repeat: RepeatMode) {
        self.repeat = repeat;
    }

    /// Where an automatic move would land: the first later entry that isn't
    /// `failed` and hasn't failed in this streak, from the start again under
    /// repeat-all. Repeat-one never moves.
    ///
    /// Passing over the entries that failed is what tells a song queued twice
    /// from the queue coming all the way round.
    fn next_after(&self, failed: TrackId) -> Option<usize> {
        let tracks = &self.queue.tracks;
        if self.repeat == RepeatMode::One || self.queue.current.is_none() {
            return None;
        }
        (1..tracks.len())
            .map(|step| self.queue.at + step)
            .take_while(|&i| i < tracks.len() || self.repeat == RepeatMode::All)
            .map(|i| i % tracks.len())
            .find(|&i| tracks[i] != failed && !self.streak.failed.contains(&tracks[i]))
    }

    /// The recoveries a failure of `kind` on `track` offers now. An engine
    /// that can't play anything only offers Retry, for as long as it takes.
    pub fn offers(&self, track: TrackId, kind: FailureKind, other_copies: bool) -> Offers {
        let engine = kind == FailureKind::PlaybackEngineUnavailable;
        let left = !matches!(self.recoveries, Some((t, spent))
            if t == track && spent >= self.setup.listener_recoveries);
        // A second read decodes no better, and signs nobody in.
        let worth_it = !matches!(
            kind,
            FailureKind::UnplayableMedia | FailureKind::SourceSignInRequired
        );
        Offers {
            retry: worth_it && (engine || left),
            another_source: !engine && left && other_copies,
            skip: !engine && self.queue.has_next,
            auto_skip: !engine && self.next_after(track).is_some(),
        }
    }

    /// Publishes the state again, for a change only Dart holds.
    pub fn restate(&mut self) -> Vec<Step> {
        self.show(Form::Edited);
        self.take()
    }

    /// The queue or the repeat mode changed. A countdown that has nowhere
    /// left to go settles at once rather than promising a skip.
    pub fn queue_edited(&mut self) -> Vec<Step> {
        if let (true, Some(pending)) = (self.counting_down, self.pending) {
            if self.next_after(pending.track).is_none() {
                self.note(Note::Settled);
                self.cancel_wait(true);
            }
        }
        self.show(Form::Edited);
        self.take()
    }

    // Publishing.

    fn note(&mut self, note: Note) {
        self.out.push(Step::Note(note));
    }

    fn show(&mut self, form: Form) {
        self.show_as(self.status, self.position_us, self.duration_us, form);
    }

    fn show_status(&mut self, status: Status) {
        self.show_as(status, self.position_us, self.duration_us, Form::Same);
    }

    fn forget_tick(&mut self) {
        self.ticked_us = None;
        self.out.push(Step::ForgetTick);
    }

    fn show_position(&mut self, position_us: i64) {
        self.show_as(self.status, position_us, self.duration_us, Form::Same);
    }

    fn show_as(&mut self, status: Status, position_us: i64, duration_us: i64, form: Form) {
        // A hold whose resume was used ends once the engine plays: from here
        // playing itself keeps the media service in the foreground.
        if self.focus.held && !self.focus.resume_armed && status == Status::Playing {
            self.focus_event(FocusEvent::EnginePlaying);
        }
        self.status = status;
        self.position_us = position_us;
        self.duration_us = duration_us;
        if status != Status::Error {
            self.failure = None;
        }
        match form {
            Form::Same | Form::Edited | Form::Copy { .. } => {}
            // A new state has no source until its copy opens.
            Form::Stopped | Form::Waiting | Form::Failed(_) => self.stream = false,
            Form::Fresh => {
                self.stream = false;
                self.shown = self.queue.current;
            }
        }
        let view = self.view();
        self.out.push(Step::Show(form, view));
    }

    fn show_error(&mut self, track: TrackId, kind: FailureKind, failure: Failure) {
        self.cancel_wait(false);
        self.out.push(Step::CancelWatchdog);
        // An error has nothing to resume: a call still holding playback would
        // otherwise start whatever the engine last had, under the error.
        self.focus_event(FocusEvent::Error);
        // Where the track stopped is kept, as Retry and Play resume there.
        let (position, duration) = if self.shown == Some(track) {
            (self.position_us, self.duration_us)
        } else {
            (0, 0)
        };
        self.shown = Some(track);
        self.show_as(Status::Error, position, duration, Form::Failed(failure));
        self.failure = Some(kind);
    }

    // Loading.

    /// Loads the queue's current track, as the owner of playback from here.
    /// `retry` reloads a track that was playing, and `step` is the automatic
    /// step it belongs to. Neither changes what the listener asked for.
    fn load(&mut self, start_us: i64, autoplay: bool, retry: bool, step: Option<u32>) {
        self.generation += 1;
        self.cancel_wait(false);
        if step.is_none() {
            self.running = None;
            if !retry {
                self.stream_recovery = None;
                self.play_when_loaded = autoplay;
            }
        }
        let Some(track) = self.queue.current else {
            return;
        };
        self.last_load = self.generation;
        self.forget_tick();
        self.out.push(Step::CancelWatchdog);
        if !retry {
            self.reconnect.give_back();
            self.has_played = false;
        }
        if self.suspended {
            // A cast receiver has the audio: only the track is shown.
            self.show_as(Status::Paused, 0, 0, Form::Fresh);
            return;
        }
        if retry {
            self.show_status(Status::Reconnecting);
            self.arm_watchdog();
        } else {
            let duration = if self.shown == Some(track) {
                self.duration_us
            } else {
                0
            };
            self.show_as(Status::Loading, start_us, duration, Form::Fresh);
        }
        self.open(Plan {
            generation: self.generation,
            track,
            start_us,
            autoplay,
            step,
            others: false,
        });
    }

    /// Tries the other copies of `track`, from where it stopped.
    fn load_others(&mut self, track: TrackId) {
        self.last_load = self.generation;
        self.open(Plan {
            generation: self.generation,
            track,
            start_us: self.position_us,
            autoplay: true,
            step: None,
            others: true,
        });
    }

    fn open(&mut self, plan: Plan) {
        self.loading = Some(Loading {
            generation: plan.generation,
            seek: None,
            position_us: self.position_us,
            duration_us: self.duration_us,
            played: self.has_played,
        });
        self.ended = None;
        self.plan = Some(plan);
        self.out.push(Step::Open {
            generation: plan.generation,
        });
    }

    /// The load `generation` was asked for, while it owns playback.
    fn owned_plan(&self, generation: u32) -> Option<Plan> {
        self.plan
            .filter(|plan| plan.generation == generation && self.owns(generation))
    }

    /// Whether the automatic step `step` may still start sound. A load that
    /// belongs to none always may.
    fn may_start(&self, step: Option<u32>) -> bool {
        step.is_none()
            || (self.running == step
                && self.running_may_start
                && !self.suspended
                && !self.disposed
                && !self.focus.resume_armed)
    }

    fn close_load(&mut self, generation: u32) {
        if self
            .loading
            .is_some_and(|load| load.generation == generation)
        {
            self.loading = None;
        }
    }

    /// `generation`'s source goes to the engine now. Returns the attempt.
    pub fn hand_over(&mut self, generation: u32) -> u32 {
        self.engine_source = generation;
        self.abandoned = None;
        self.next_attempt()
    }

    fn next_attempt(&mut self) -> u32 {
        self.attempt += 1;
        self.buffered_us = None;
        self.stall = StallWatch::default();
        self.opening = StallWatch::default();
        self.attempt
    }

    /// The engine cut that open short on its own, which says nothing about
    /// the source. Returns the attempt to give it once more, unless the
    /// player itself moved on.
    pub fn hand_over_again(&mut self, generation: u32, attempt: u32) -> Option<u32> {
        if attempt != self.attempt || !self.owns(generation) || self.suspended || self.disposed {
            return None;
        }
        Some(self.next_attempt())
    }

    /// Whether the engine has been given nothing since `attempt`.
    pub fn is_latest(&self, attempt: u32) -> bool {
        self.attempt == attempt
    }

    /// Whether source `attempt`, which hasn't answered for a while, gets as
    /// long again: it does while audio keeps arriving.
    pub fn open_waits(&mut self, attempt: u32) -> bool {
        self.is_latest(attempt) && self.opening.extend(self.buffered_us)
    }

    /// The engine has buffered its source up to here.
    pub fn buffers(&mut self, buffered_us: i64) {
        self.buffered_us = Some(buffered_us);
        self.stall.note(buffered_us);
        self.opening.note(buffered_us);
    }

    pub fn opened(&mut self, attempt: u32) {
        self.opened = Some(attempt);
        // Moving it to its start is the next thing waited for.
        self.opening = StallWatch::starting_at(self.buffered_us);
    }

    /// The source never opened, or failed before it started. What the engine
    /// reported meanwhile was about the song before, so the track goes back
    /// to what it had. A seek the listener made stands.
    fn forget_opening(&mut self, generation: u32) {
        let Some(load) = self.loading else { return };
        if load.generation != generation || !self.owns(generation) {
            return;
        }
        self.has_played = load.played;
        self.forget_tick();
        let position = load.seek.map_or(load.position_us, |(at, _)| at);
        if self.position_us != position || self.duration_us != load.duration_us {
            self.show_as(self.status, position, load.duration_us, Form::Same);
        }
    }

    pub fn open_failed(&mut self, generation: u32) -> Vec<Step> {
        self.forget_opening(generation);
        self.take()
    }

    /// `copy`, a copy of the load's track, has opened and is about to start.
    /// Nothing when something newer owns playback.
    pub fn copy_starts(&mut self, generation: u32, copy: TrackId, stream: bool) -> Vec<Step> {
        let Some(plan) = self.owned_plan(generation) else {
            return Vec::new();
        };
        let changed = copy != plan.track;
        if changed {
            self.queue.current = Some(copy);
            self.out.push(Step::TakeCopy);
        }
        self.stream = stream;
        self.shown = Some(copy);
        self.show(Form::Copy { changed });
        self.take()
    }

    /// That copy failed before it started, so the next copy tried, or the
    /// failure, is about the song as the queue had it.
    pub fn copy_failed(&mut self, generation: u32) -> Vec<Step> {
        if let Some(plan) = self.owned_plan(generation) {
            if self.queue.current != Some(plan.track) {
                self.queue.current = Some(plan.track);
                self.shown = Some(plan.track);
                self.out.push(Step::TakeCopy);
                self.show(Form::Copy { changed: true });
            }
        }
        self.take()
    }

    /// The opened source is being moved to its start. Until
    /// [`Desk::start_ends`], an engine error is this load's failure.
    pub fn start_begins(&mut self, generation: u32) -> u32 {
        self.starts += 1;
        self.starting = Some(self.starts);
        if let Some(plan) = self.owned_plan(generation) {
            self.start = Some(Start {
                generation,
                target_us: (plan.start_us > 0).then_some(plan.start_us),
                attempt: self.attempt,
                after_end: false,
                landed_us: None,
            });
        }
        self.starts
    }

    /// Where to move the source now, if anywhere: the listener's latest seek
    /// wins over where the load was to start.
    pub fn next_aim(&mut self, generation: u32) -> Option<i64> {
        if !self.owns(generation) {
            return None;
        }
        let sought = self.loading.as_mut().and_then(|load| load.seek.take());
        let start = self.start.as_mut().filter(|s| s.generation == generation)?;
        if let Some((at, after_end)) = sought {
            start.target_us = Some(at);
            start.after_end = after_end;
        } else {
            start.after_end = false;
        }
        start.attempt = self.attempt;
        start.target_us
    }

    /// The source is where [`Desk::next_aim`] sent it. A move back puts it
    /// under way again, so an end it had reported no longer counts. With no
    /// known length only a seek made after that end is taken as one.
    pub fn aim_landed(&mut self, generation: u32) {
        let owns = self.owns(generation);
        let Some(start) = self.start.as_mut().filter(|s| s.generation == generation) else {
            return;
        };
        let Some(target) = start.target_us.take() else {
            return;
        };
        start.landed_us = Some(target);
        let back = if self.duration_us > 0 {
            target < self.duration_us
        } else {
            start.after_end
        };
        if owns && back && self.attempt == start.attempt && self.ended == Some(start.attempt) {
            self.ended = None;
            self.rewound = Some(self.engine_source);
        }
    }

    /// The source failed before it could start. The next copy starts where
    /// this one was going.
    pub fn start_failed(&mut self, generation: u32) -> Vec<Step> {
        let target = self
            .start
            .filter(|s| s.generation == generation)
            .and_then(|s| s.target_us);
        if let (Some(load), Some(target)) = (self.loading.as_mut(), target) {
            if load.generation == generation && load.seek.is_none() {
                load.seek = Some((target, false));
            }
        }
        self.forget_opening(generation);
        self.take()
    }

    /// Start `id` is over, one way or the other. The load stays open for its
    /// next copy only when this one `failed`.
    pub fn start_ends(&mut self, id: u32, generation: u32, failed: bool) {
        if self.starting == Some(id) {
            self.starting = None;
        }
        if !failed {
            self.close_load(generation);
        }
    }

    /// The source is where it should be: start it if the listener still
    /// wants sound, and act on an end it reached on the way.
    pub fn start_settles(&mut self, generation: u32) -> Vec<Step> {
        let Some(plan) = self.owned_plan(generation) else {
            return Vec::new();
        };
        if self.suspended {
            return Vec::new();
        }
        let start = (plan.autoplay || self.play_pressed == Some(generation))
            && self.play_when_loaded
            && !self.focus.held_for_transient_focus()
            && self.may_start(plan.step);
        let ended = self.ended.take() == Some(self.attempt);
        let landed = self
            .start
            .filter(|s| s.generation == generation)
            .and_then(|s| s.landed_us);
        let silent_end = !ended
            && self.setup.silent_at_paused_end
            && self.duration_us > 0
            && landed.is_some_and(|at| at >= self.duration_us);
        if !ended && !silent_end {
            if start {
                self.out.push(Step::EnginePlay);
            } else if self.status == Status::Playing
                && self.last_report.is_some_and(|(_, playing)| !playing)
            {
                // It sounded on its way here, and its pause was told as the
                // end it had reached then.
                self.show_status(Status::Paused);
            }
        } else if start {
            if self.completed != Some(self.engine_source) {
                self.completed = Some(self.engine_source);
                self.finish(false);
            }
        } else {
            self.paused_at_end = Some(self.engine_source);
            // Nothing more is coming from the engine to say it landed there.
            if busy(self.status) || self.status == Status::Playing {
                self.show_status(Status::Paused);
            }
        }
        self.take()
    }

    /// `generation`'s load went through every copy and one started, or
    /// something newer overtook it.
    pub fn load_ends(&mut self, generation: u32, started: bool) {
        let owned = self.owned_plan(generation).filter(|_| started);
        let Some(plan) = owned else {
            self.close_load(generation);
            return;
        };
        // What the listener spent on recovering it is theirs again.
        self.recoveries = None;
        if plan.others {
            // Another copy is another stream, with its own quick reconnect.
            self.reconnect.give_back();
        }
    }

    /// Every copy of the track failed.
    pub fn load_failed(&mut self, generation: u32, kind: FailureKind) -> Vec<Step> {
        self.close_load(generation);
        let Some(plan) = self.owned_plan(generation) else {
            return Vec::new();
        };
        // A load nobody asked to hear never recovers on its own, unless the
        // listener pressed Play while it loaded.
        let asked = (plan.autoplay || self.play_when_loaded) && self.may_start(plan.step);
        self.give_up(plan.track, kind, asked);
        if !plan.others && self.engine_source != generation {
            // The engine still has the song before, maybe still playing.
            self.abandoned = Some(self.engine_source);
            self.out.push(Step::EnginePause);
        }
        self.take()
    }

    // The listener's transport.

    /// The queue is new, or the listener moved within it: play what is
    /// current from its start.
    pub fn play_current(&mut self) -> Vec<Step> {
        self.start_fresh();
        self.load(0, true, false, None);
        self.take()
    }

    /// The queue starts over.
    pub fn play_again(&mut self) -> Vec<Step> {
        self.streak = Streak::default();
        self.load(0, true, false, None);
        self.take()
    }

    /// A saved session, or the end of a cast. Sounds only with `play`.
    pub fn take_back(&mut self, at_us: i64, play: bool) -> Vec<Step> {
        self.suspended = false;
        self.streak = Streak::default();
        self.load(at_us, play, false, None);
        self.take()
    }

    pub fn play(&mut self) -> Vec<Step> {
        if self.suspended {
            return Vec::new();
        }
        self.want_sound(true);
        self.focus_event(FocusEvent::Play);
        self.streak = Streak::default();
        let has_track = self.queue.current.is_some();
        let source = self.engine_source;
        // Nothing playable is in the engine: open the track again where it
        // was. Resuming would sound the wrong song, or nothing at all.
        let reload = matches!(self.status, Status::Error | Status::Idle)
            || self.underway()
            || self.abandoned == Some(source);
        if reload && has_track {
            self.reconnect.give_back();
            self.start_fresh();
            self.load(self.position_us, true, false, None);
        } else if self.status == Status::Completed && has_track {
            // Whatever was queued since the end, or the queue over again.
            self.out.push(if self.queue.has_next {
                Step::Next
            } else {
                Step::Restart
            });
        } else {
            // A load starts sound itself when it lands, or is finished with
            // if it lands at the end.
            if self.load_in_flight() {
                self.play_pressed = Some(self.generation);
            }
            if !self.holds_previous() {
                self.sound();
            }
        }
        self.take()
    }

    /// Starts the source the engine has. One that was paused at its very end
    /// has nothing left to play, and is finished with, unless a seek is
    /// already taking it back from there.
    fn sound(&mut self) {
        let source = self.engine_source;
        let at_end = self.paused_at_end == Some(source) && self.completed != Some(source);
        if at_end && !self.leaves_end() {
            self.completed = Some(source);
            self.finish(false);
            return;
        }
        if self.status == Status::Paused {
            // The pause never reached the engine, so it has nothing to say.
            // One that was out of audio still is.
            match self.last_report {
                Some((Processing::Buffering, true)) => {
                    self.show_status(Status::Buffering);
                    self.bound_wait();
                }
                Some((_, true)) => self.show_status(Status::Playing),
                _ => {}
            }
        }
        self.out.push(Step::EnginePlay);
    }

    /// The latest seek is on its way to a spot before the end.
    fn leaves_end(&self) -> bool {
        self.seek.is_some_and(|s| {
            s.source == self.engine_source && self.owns(s.generation) && s.to_us < s.end_us
        })
    }

    /// Dart pauses the engine itself after these.
    pub fn pause(&mut self) -> Vec<Step> {
        self.want_sound(false);
        self.focus_event(FocusEvent::Pause);
        self.halt(true);
        self.take()
    }

    /// Nothing the engine reports from here on is about the stopped track.
    /// Dart stops the engine after these, then says [`Desk::engine_stopped`].
    pub fn stop(&mut self) -> Vec<Step> {
        self.play_when_loaded = false;
        self.forget_tick();
        self.focus_event(FocusEvent::Stop);
        self.abandoned = Some(self.engine_source);
        self.generation += 1;
        self.last_stop = self.generation;
        self.start_fresh();
        self.stopping += 1;
        self.take()
    }

    /// The engine answered the stop, whatever it answered.
    pub fn engine_stopped(&mut self) {
        self.stopping = self.stopping.saturating_sub(1);
    }

    /// The player reads stopped now. `removed` when the current track left the
    /// queue, so what is left is shown instead of what was.
    ///
    /// A track the listener started while the engine was stopping owns
    /// playback, and must not read stopped while it loads.
    pub fn stopped(&mut self, removed: bool) -> Vec<Step> {
        if self.last_load > self.last_stop {
            return Vec::new();
        }
        self.show_as(
            Status::Idle,
            0,
            0,
            if removed { Form::Fresh } else { Form::Stopped },
        );
        self.take()
    }

    pub fn seek(&mut self, to_us: i64) -> Vec<Step> {
        if self.suspended {
            return Vec::new();
        }
        let has_track = self.queue.current.is_some();
        if self.underway() && has_track {
            // Nothing is loaded to seek in: the listener takes over from the
            // automatic step, from the spot they chose.
            self.reconnect.give_back();
            self.start_fresh();
            self.load(to_us, self.play_when_loaded, false, None);
            return self.take();
        }
        if self.stream_recovery.is_some_and(|r| r.waiting) && has_track {
            // Nor while a reconnect waits: do it now, from there.
            self.reconnect.give_back();
            self.start_fresh();
            self.show_position(to_us);
            self.load(to_us, true, true, None);
            return self.take();
        }
        self.streak = Streak::default();
        if self.status == Status::Idle && has_track {
            // Stopped: Play opens the track from here.
            self.show_position(to_us);
            return self.take();
        }
        if self.load_in_flight() {
            // The engine may still hold the song before: aim the load.
            let after_end = self.ended == Some(self.attempt);
            if let Some(load) = self.loading.as_mut() {
                load.seek = Some((to_us, after_end));
            }
            self.show_position(to_us);
            return self.take();
        }
        let end_us = if self.duration_us > 0 {
            self.duration_us
        } else {
            self.position_us
        };
        if self.status == Status::Completed && has_track {
            // Some engines stay on completed across a seek, so a spot before
            // the end is opened afresh. The end is where it already is.
            if end_us == 0 || to_us < end_us {
                self.load(to_us, self.play_when_loaded, false, None);
            }
            return self.take();
        }
        self.generation += 1;
        let source = self.engine_source;
        if self.status == Status::Error || self.abandoned == Some(source) {
            // The engine is not heard here, and moving what it still holds
            // could set it off. The spot is for Retry and Play.
            self.show_position(to_us);
            return self.take();
        }
        self.seek = Some(Seek {
            generation: self.generation,
            source,
            to_us,
            end_us,
            paused: !self.play_when_loaded || self.focus.held_for_transient_focus(),
        });
        self.out.push(Step::EngineSeek {
            position_us: to_us,
            generation: self.generation,
        });
        self.take()
    }

    /// The seek landed. Only while it is still the latest does it say
    /// whether the source is under way again.
    pub fn seek_landed(&mut self, generation: u32) -> Vec<Step> {
        let source = self.engine_source;
        let latest = self.seek.filter(|s| {
            s.generation == generation
                && s.source == source
                && self.abandoned != Some(source)
                && !self.suspended
        });
        let live = matches!(
            self.status,
            Status::Playing
                | Status::Paused
                | Status::Completed
                | Status::Buffering
                | Status::Loading
        ) && self.pending.is_none();
        let Some(seek) = latest.filter(|_| self.owns(generation) && live) else {
            if latest.is_some() {
                self.seek = None;
            }
            return Vec::new();
        };
        let end_us = if self.duration_us > 0 {
            self.duration_us
        } else {
            seek.end_us
        };
        let ended = self.completed == Some(source) || self.paused_at_end == Some(source);
        // Said now rather than at the next tick: a source that goes away in
        // between is read as over or as lost by where it was.
        self.seek = None;
        self.forget_tick();
        self.show_position(seek.to_us);
        if end_us == 0 || seek.to_us < end_us {
            self.paused_at_end = None;
            if !ended {
                return self.take();
            }
            if self.setup.silent_at_paused_end && self.status == Status::Completed {
                // It ended before the seek reached it, and libmpv won't say
                // it is playing again.
                self.load(seek.to_us, self.play_when_loaded, false, None);
                return self.take();
            }
            self.completed = None;
            self.rewound = Some(source);
        } else if self.setup.silent_at_paused_end
            && (seek.paused || self.last_report.is_some_and(|(_, playing)| !playing))
            && self.duration_us > 0
            && !ended
        {
            self.paused_at_end = Some(source);
            if self.play_when_loaded && !self.focus.held_for_transient_focus() {
                // Play was pressed while it was on its way there.
                self.sound();
            }
        }
        self.take()
    }

    /// A cast receiver takes the audio. False when one already has.
    pub fn suspend(&mut self) -> Option<Vec<Step>> {
        if self.suspended {
            return None;
        }
        self.suspended = true;
        self.focus_event(FocusEvent::Suspend);
        self.forget_tick();
        self.halt(false);
        Some(self.take())
    }

    pub fn dispose(&mut self) -> Vec<Step> {
        self.disposed = true;
        self.out.extend([
            Step::ForgetTick,
            Step::CancelWatchdog,
            Step::CancelPauseTimer,
            Step::CancelHoldTimer,
        ]);
        self.halt(false);
        self.take()
    }

    /// The listener's level. Turning it up unmutes: a slider that moved and
    /// stayed silent would look broken. False when nothing changed.
    pub fn set_volume(&mut self, volume: f64) -> bool {
        let volume = if volume.is_finite() {
            volume.clamp(0.0, 1.0)
        } else {
            1.0
        };
        let muted = self.muted && volume <= 0.0;
        let changed = volume != self.volume || muted != self.muted;
        self.volume = volume;
        self.muted = muted;
        changed
    }

    /// The level is left alone, so unmuting comes back to it.
    pub fn set_muted(&mut self, muted: bool) -> bool {
        std::mem::replace(&mut self.muted, muted) != muted
    }

    /// Sets the transport intent, and says so while the engine has nothing
    /// new to report: the media session offers Play or Pause from it.
    fn want_sound(&mut self, wanted: bool) {
        // Play pressed before the engine heard a loss's pause: it never
        // stopped, so it won't report anything.
        let kept_on = wanted && !self.play_when_loaded && self.status == Status::Playing;
        self.play_when_loaded = wanted;
        if busy(self.status) || kept_on {
            self.show(Form::Same);
        }
    }

    // The engine.

    pub fn engine_reports(&mut self, processing: Processing, playing: bool) -> Vec<Step> {
        if !self.suspended {
            self.read_report(processing, playing);
        }
        self.take()
    }

    fn read_report(&mut self, processing: Processing, playing: bool) {
        let before = self.last_report.replace((processing, playing));
        let status = status_for(processing, playing);
        let source = self.engine_source;
        if self.load_in_flight() && source == self.generation && processing == Processing::Loading {
            self.loading_reported = Some(self.attempt);
        }
        if status == Status::Idle {
            // Every load starts with an idle that means nothing, and passing
            // it on would let the system freeze the app between two songs.
            // On an engine with no other way to say it, one that no load or
            // stop explains is the source going away.
            // Nor does the load explain one that comes once its source opened.
            let opened = self.starting.is_some() && self.opened == Some(self.attempt);
            if !self.setup.idle_is_failure || self.stop_explains() {
                return;
            }
            if self.load_in_flight() {
                if opened {
                    self.out.push(Step::SourceLost);
                }
            } else if self.replaying == Some(source) {
                // It went away on its way back to the start, or to where the
                // listener sent it since. Its end was already acted on.
                let to_us = self
                    .seek
                    .filter(|s| s.source == source && self.owns(s.generation))
                    .map_or(0, |s| s.to_us);
                self.load(to_us, self.play_when_loaded, false, None);
            } else if self.gone(SourceGone::Idle) == SourceEnd::Lost {
                self.out.push(Step::SourceLost);
            } else if self.play_when_loaded {
                self.completed = Some(source);
                self.finish(true);
            } else {
                // Paused as it ended: Play opens it again for what is left.
                self.abandoned = Some(source);
                self.show_status(Status::Paused);
            }
            return;
        }
        // Finished with, and nothing takes it back from its end: a buffer that
        // fills or a pause that lands late doesn't make it a paused song.
        if self.status == Status::Completed
            && self.completed == Some(source)
            && !matches!(status, Status::Completed | Status::Playing)
            && !self.leaves_end()
        {
            return;
        }
        // After a failure the engine holds a dead or earlier source, and
        // nothing it reports is news about the failed track but real sound.
        if (self.status == Status::Error || self.pending.is_some()) && status != Status::Playing {
            return;
        }
        if self.running.is_some() && (source != self.generation || status == Status::Completed) {
            return;
        }
        if self.holds_previous() {
            return;
        }
        if status == Status::Completed && self.load_in_flight() {
            // Once the source is known to be this load's, its end is acted
            // on when the load settles. Before that it is the song before's.
            if self.opened == Some(self.attempt) || self.loading_reported == Some(self.attempt) {
                self.ended = Some(self.attempt);
            }
            return;
        }
        if self.status == Status::Reconnecting
            && matches!(status, Status::Buffering | Status::Loading)
        {
            return;
        }
        if status == Status::Playing {
            self.has_played = true;
            self.out.push(Step::CancelWatchdog);
            // It came back on its own: the step waiting on its failure must
            // not reload or skip a track that is playing.
            if self.pending.is_some() {
                self.cancel_wait(false);
            }
        }
        if watchdog_arms(status, self.status) {
            self.arm_watchdog();
        }
        if status != Status::Completed {
            self.rewound = None;
            self.show_status(status);
            return;
        }
        // A source ends once, however often the engine says so. One that went
        // back to its end is only shown there.
        if self.completed == Some(source) {
            if before.is_some_and(|(was, _)| was != Processing::Completed)
                && self.replaying != Some(source)
            {
                self.show_status(Status::Completed);
            }
            return;
        }
        // Only the playing flag flipped on a report from before the rewind:
        // the listener pausing or resuming the replay, not its end.
        let moving = self
            .seek
            .is_some_and(|s| s.source == source && self.owns(s.generation));
        if (self.rewound == Some(source) || moving)
            && before.is_some_and(|(p, was)| p == Processing::Completed && was != playing)
        {
            self.show_status(if playing {
                Status::Playing
            } else {
                Status::Paused
            });
            return;
        }
        if self.gone(SourceGone::Completed) == SourceEnd::Lost {
            self.out.push(Step::SourceLost);
            return;
        }
        if !self.play_when_loaded {
            // Paused as it ended. What comes next is a new sound, so it waits
            // for Play.
            self.paused_at_end = Some(source);
            self.show_status(Status::Paused);
            return;
        }
        self.completed = Some(source);
        self.finish(false);
    }

    fn gone(&self, gone: SourceGone) -> SourceEnd {
        source_end(
            gone,
            self.setup.idle_is_failure,
            self.stream,
            self.status,
            self.ticked_us.unwrap_or(self.position_us),
            self.duration_us,
        )
    }

    /// The current track was heard to its end. `released` when the engine
    /// let go of it, so there is nothing left to rewind.
    fn finish(&mut self, released: bool) {
        self.paused_at_end = None;
        self.out.push(Step::CancelWatchdog);
        // The source works, so the next failure gets the full recovery.
        self.start_fresh();
        self.reconnect.give_back();
        if self.queue.current.is_some() {
            self.out.push(Step::Finished);
        }
        match track_end_action(self.repeat, self.queue.has_next) {
            TrackEndAction::Replay if released => self.load(0, true, false, None),
            TrackEndAction::Replay => {
                // Said before the rewind: an engine that stays on completed
                // across it reports nothing until the replay's own end.
                let starts = self.play_when_loaded && !self.focus.held_for_transient_focus();
                self.show_status(if starts {
                    Status::Playing
                } else {
                    Status::Paused
                });
                self.replaying = Some(self.engine_source);
                self.out.push(Step::Replay {
                    source: self.engine_source,
                });
            }
            TrackEndAction::Next => self.out.push(Step::Next),
            TrackEndAction::Restart => self.out.push(Step::Restart),
            TrackEndAction::Stop => self.show_status(Status::Completed),
        }
    }

    /// The song is near enough to its end to fade into the next one: what its
    /// end would lead to happens now. Nothing when no other song follows, or
    /// when anything but plain playing is going on.
    ///
    /// Dart moves to another engine before it carries these out, and leaves
    /// this one to play the song's last seconds. Nothing it reports from here
    /// on comes to the desk.
    pub fn fades_out(&mut self) -> Vec<Step> {
        if self.status != Status::Playing || !self.plays_plainly() || !self.moves_on() {
            return Vec::new();
        }
        self.ends_early();
        self.take()
    }

    fn ends_early(&mut self) {
        self.completed = Some(self.engine_source);
        self.last_report = None;
        self.finish(false);
    }

    /// Whether the end of this song leads to another load.
    fn moves_on(&self) -> bool {
        matches!(
            track_end_action(self.repeat, self.queue.has_next),
            TrackEndAction::Next | TrackEndAction::Restart
        )
    }

    /// Whether nothing but the song itself is going on.
    fn plays_plainly(&self) -> bool {
        let source = self.engine_source;
        self.play_when_loaded
            && !self.suspended
            && !self.disposed
            && !self.focus.held_for_transient_focus()
            && !self.load_in_flight()
            && !self.holds_previous()
            && !self.underway()
            && self.stream_recovery.is_none()
            && self.sleep_recovery.is_none()
            && self.completed != Some(source)
            && self.replaying != Some(source)
            && !self
                .seek
                .is_some_and(|s| s.source == source && self.owns(s.generation))
    }

    // Going on to the next song without a gap.

    /// The number to offer the engine the next song under, when it is time.
    /// Dart resolves that song, gives it to the engine and says how it went
    /// with [`Desk::next_offered`].
    pub fn next_wanted(&mut self, position_us: i64) -> Option<u32> {
        let left = self.duration_us.saturating_sub(position_us);
        if self.follower.is_some()
            || self.unfollowed == Some(self.engine_source)
            || !(FOLLOW_AT_LEAST_US..=FOLLOW_AHEAD_US).contains(&left)
            || self.status != Status::Playing
            || !self.plays_plainly()
            || !self.moves_on()
        {
            return None;
        }
        self.followers += 1;
        self.follower = Some(Follower {
            attempt: self.followers,
            source: self.engine_source,
            generation: self.generation,
            given: false,
        });
        Some(self.followers)
    }

    /// Whether the engine `took` the song offered as `attempt`. One that
    /// didn't is not asked again for this song. Offers are answered in turn,
    /// each before the engine is given the next.
    pub fn next_offered(&mut self, attempt: u32, took: bool) -> Offer {
        match self.follower.as_mut().filter(|f| f.attempt == attempt) {
            Some(follower) if took => {
                follower.given = true;
                Offer::Stands
            }
            Some(follower) => {
                self.unfollowed = Some(follower.source);
                self.follower = None;
                Offer::Over
            }
            None if took => Offer::TakeBack,
            None => Offer::Over,
        }
    }

    /// Whether the engine has the next song, or is about to.
    pub fn next_is_out(&self) -> bool {
        self.follower.is_some()
    }

    /// Another song plays next now.
    pub fn next_changed(&mut self) -> Vec<Step> {
        self.drop_follower();
        self.take()
    }

    /// The engine went on to the next song, and what this one's end leads to
    /// happens now. Nothing when that is not what the listener wants by now:
    /// the engine is to let go of it, and this song has ended.
    pub fn goes_on(&mut self) -> Vec<Step> {
        let given = self
            .follower
            .take()
            .is_some_and(|f| f.given && f.source == self.engine_source && self.owns(f.generation));
        // Between the two songs the engine says it is out of audio.
        let sounds = matches!(self.status, Status::Playing | Status::Buffering);
        if given && sounds && self.plays_plainly() && self.moves_on() {
            self.ends_early();
        }
        self.take()
    }

    /// Any move of the listener's, a seek or a pause included, takes the next
    /// song back: its address may be too old by the time this one ends.
    fn mind_follower(&mut self) {
        let Some(follower) = self.follower else {
            return;
        };
        if follower.source != self.engine_source
            || !self.owns(follower.generation)
            || !self.plays_plainly()
        {
            self.drop_follower();
        }
    }

    fn drop_follower(&mut self) {
        if self.follower.take().is_some_and(|f| f.given) {
            self.out.push(Step::TakeNextBack);
        }
    }

    /// The rewind landed. Until then what the engine reported was still the
    /// end just handled, and from here its next end is a new one.
    /// A seek meanwhile only moves on from it.
    pub fn replay_landed(&mut self, source: u32) -> Vec<Step> {
        if self.replaying == Some(source) {
            self.replaying = None;
        }
        let live = matches!(self.status, Status::Playing | Status::Paused);
        if live && self.engine_source == source && !self.holds_previous() && !self.suspended {
            self.completed = None;
            self.rewound = Some(source);
            let starts = self.play_when_loaded && !self.focus.held_for_transient_focus();
            // The engine may say nothing of a rewind, nor of a Play or a
            // pause that came during it. One that was out of audio when it
            // was rewound still is, and says so only once it isn't.
            let dry = matches!(self.last_report, Some((Processing::Buffering, _)));
            let status = match (starts, dry) {
                (true, true) => Status::Buffering,
                (true, false) => Status::Playing,
                (false, _) => Status::Paused,
            };
            self.forget_tick();
            self.show_as(status, 0, self.duration_us, Form::Same);
            self.bound_wait();
            if starts {
                self.out.push(Step::EnginePlay);
            }
        }
        self.take()
    }

    /// The engine raised an error. [`Step::ReadError`] when it is about the
    /// stream that is playing.
    pub fn engine_fails(&mut self) -> Vec<Step> {
        if self.suspended {
            return Vec::new();
        }
        let own_load = self.load_in_flight();
        if self.starting.is_some() {
            self.out.push(Step::FailStart);
        } else if own_load || self.stop_explains() {
            // The source it replaces, or the open, which says so itself.
        } else if self.status == Status::Paused
            && (!self.play_when_loaded || self.focus.held_for_transient_focus())
        {
            // Nothing is lost yet, but it will never play again: Play, or
            // the end of a call, opens the track afresh.
            self.abandoned = Some(self.engine_source);
        } else if matches!(
            self.status,
            Status::Playing
                | Status::Paused
                | Status::Loading
                | Status::Buffering
                | Status::Reconnecting
        ) {
            self.out.push(Step::ReadError);
        }
        self.take()
    }

    /// The error said the engine itself is unusable: no reconnect or other
    /// copy would go anywhere else.
    pub fn engine_unusable(&mut self) -> Vec<Step> {
        if let Some(track) = self.queue.current {
            self.show_error(
                track,
                FailureKind::PlaybackEngineUnavailable,
                Failure::Given,
            );
        }
        self.take()
    }

    /// The engine found no audio output to play through, and let go of its
    /// source. Nothing is wrong with the song, and the next one would fare no
    /// better, so this one waits where it is for the output to come back, a
    /// few times at most. With [`Failure::Given`] as what to show meanwhile.
    pub fn output_lost(&mut self) -> Vec<Step> {
        let waits = matches!(
            self.status,
            Status::Playing
                | Status::Paused
                | Status::Loading
                | Status::Buffering
                | Status::Reconnecting
        );
        // A load that hasn't given the engine its source yet finds out itself.
        let stale = self.load_in_flight() && self.engine_source != self.generation;
        let Some(track) = self.queue.current else {
            return self.take();
        };
        if self.suspended || self.disposed || !waits || stale || self.pending.is_some() {
            return self.take();
        }
        let position = match self.loading.filter(|l| l.generation == self.generation) {
            // Not moved to its start yet, so what was shown is where it was
            // going.
            Some(load) => load.seek.map_or(self.position_us, |(at, _)| at),
            None => self.ticked_us.unwrap_or(self.position_us),
        };
        self.generation += 1;
        self.abandoned = Some(self.engine_source);
        self.running = None;
        self.stream_recovery = None;
        self.forget_tick();
        self.out.extend([Step::CancelWatchdog, Step::EnginePause]);
        if position != self.position_us {
            self.show_position(position);
        }
        let kind = FailureKind::PlaybackEngineUnavailable;
        if !self.play_when_loaded {
            // Play opens it afresh.
            self.show_status(Status::Paused);
            return self.take();
        }
        let delay = self
            .policy
            .and_then(|_| OUTPUT_RETRY_DELAYS_MS.get(self.streak.output_retries));
        if let Some(&delay_ms) = delay {
            self.streak.output_retries += 1;
            self.streak.output_lost_us = position;
            self.note(Note::Retry);
            self.wait_on(track, kind, delay_ms, Failure::Given, false);
        } else {
            self.show_error(track, kind, Failure::Given);
        }
        self.take()
    }

    /// The engine's position. True when it is the current track's, to be
    /// shown. It also earns back a spent reconnect.
    pub fn position_ticks(&mut self, position_us: i64, refill_after_us: i64) -> bool {
        if self.suspended || self.holds_previous() || self.on_its_way() {
            return false;
        }
        let counting = self.stream_recovery.is_none() && self.status == Status::Playing;
        self.reconnect
            .note_progress(position_us, counting, refill_after_us);
        if counting && position_us - self.streak.output_lost_us >= refill_after_us {
            self.streak.output_retries = 0;
        }
        self.ticked_us = Some(position_us);
        true
    }

    /// Whether the source still has to be moved to where its song goes on.
    /// Until then the engine's position is not the song's.
    fn on_its_way(&self) -> bool {
        let landed = |generation| {
            self.start
                .is_some_and(|s| s.generation == generation && s.landed_us.is_some())
        };
        self.loading.is_some_and(|load| {
            self.owned_plan(load.generation)
                .is_some_and(|plan| plan.start_us > 0)
                && !landed(load.generation)
        })
    }

    pub fn position_shows(&mut self, position_us: i64) -> Vec<Step> {
        self.ticked_us = None;
        if !self.suspended {
            self.show_position(position_us);
        }
        self.take()
    }

    pub fn duration_known(&mut self, duration_us: i64) -> Vec<Step> {
        if !self.suspended && !self.holds_previous() {
            self.show_as(self.status, self.position_us, duration_us, Form::Same);
        }
        self.take()
    }

    // A stream that drops.

    /// The watchdog fired: whether what it was set for is a server that is
    /// gone, one that is only slow, or over.
    pub fn stall_due(&mut self) -> Stall {
        if self.suspended || !matches!(self.status, Status::Buffering | Status::Reconnecting) {
            return Stall::Over;
        }
        // An open has a bound of its own, and what it leaves the player
        // waiting on has none but this.
        if self.load_in_flight() {
            return Stall::Wait;
        }
        if !watchdog_fails(self.status, self.underway(), self.queue.current.is_some()) {
            return Stall::Over;
        }
        if self.stall.extend(self.buffered_us) {
            Stall::Wait
        } else {
            Stall::Dead
        }
    }

    /// The stream failed. Nothing when a recovery already has it.
    pub fn stream_fails(&mut self, retryable: bool) -> Option<Recovery> {
        if self.suspended || self.disposed || self.stream_recovery.is_some() || self.underway() {
            return None;
        }
        let track = self.queue.current?;
        self.tokens += 1;
        let reconnects = self.reconnect.claim(retryable, MAX_RECONNECTS);
        self.stream_recovery = Some(StreamRecovery {
            token: self.tokens,
            generation: self.generation,
            track,
            waiting: reconnects,
        });
        self.out.push(Step::CancelWatchdog);
        if reconnects {
            self.show_status(Status::Reconnecting);
            self.arm_watchdog();
        }
        Some(Recovery {
            token: self.tokens,
            reconnects,
            steps: self.take(),
        })
    }

    /// The reconnect waited long enough. A skip, a stop, a seek or an end
    /// since then owns playback instead.
    pub fn reconnect_due(&mut self, token: u32) -> Vec<Step> {
        let Some(recovery) = self.stream_recovery.as_mut().filter(|r| r.token == token) else {
            return Vec::new();
        };
        recovery.waiting = false;
        let (generation, track) = (recovery.generation, recovery.track);
        if !self.disposed && self.owns(generation) && self.queue.current == Some(track) {
            self.load(self.position_us, true, true, None);
        }
        self.take()
    }

    /// No quick reconnect is left: try the `others`, or give up.
    pub fn stream_lost(&mut self, track: TrackId, kind: FailureKind, others: bool) -> Vec<Step> {
        if others {
            self.generation += 1;
            self.show_status(Status::Buffering);
            self.arm_watchdog();
            self.load_others(track);
        } else {
            self.give_up(track, kind, true);
        }
        self.take()
    }

    /// The recovery is over. It may leave the player waiting on an engine
    /// that says nothing, so that wait is bounded.
    pub fn stream_recovery_ends(&mut self, token: u32) -> Vec<Step> {
        if self.stream_recovery.is_some_and(|r| r.token == token) {
            self.stream_recovery = None;
        }
        self.bound_wait();
        self.take()
    }

    fn arm_watchdog(&mut self) {
        // A recovery that ends after dispose must not leave a timer behind.
        if !self.disposed {
            self.stall = StallWatch::starting_at(self.buffered_us);
            self.out.push(Step::ArmWatchdog);
        }
    }

    fn bound_wait(&mut self) {
        if matches!(self.status, Status::Buffering | Status::Reconnecting) {
            self.arm_watchdog();
        }
    }

    // What a failure leads to.

    /// `track` failed and so did everything the player had to recover it.
    /// `asked` false for a load that must not start audio on its own.
    fn give_up(&mut self, track: TrackId, kind: FailureKind, asked: bool) {
        let policy = self
            .policy
            .filter(|_| asked && self.play_when_loaded && !self.suspended && !self.disposed);
        let Some(policy) = policy else {
            self.show_error(track, kind, Failure::Given);
            return;
        };
        let next = self.next_after(track).is_some();
        let (step, delay_ms) =
            policy.decide(kind, self.streak.failures, self.streak.retry_spent, next);
        match step {
            RecoveryStep::Retry => {
                self.streak.retry_spent = true;
                self.note(Note::Retry);
                self.wait_on(track, kind, delay_ms, Failure::Given, false);
            }
            RecoveryStep::Advance => {
                self.count_failure(track);
                if self.skip_allowed == Some(true) {
                    self.note(Note::Advance);
                    self.wait_on(track, kind, delay_ms, Failure::Given, true);
                    return;
                }
                // Changing songs is the listener's to allow.
                self.note(Note::SettledSkipOff);
                self.show_error(track, kind, Failure::Given);
                if self.skip_allowed.is_none() {
                    self.out.push(Step::KeepFailure);
                    self.held_choice = Some(HeldChoice {
                        track,
                        kind,
                        delay_ms,
                        generation: self.generation,
                    });
                }
            }
            RecoveryStep::Settle => {
                if kind != FailureKind::PlaybackEngineUnavailable {
                    self.count_failure(track);
                    self.note(Note::Settled);
                }
                self.show_error(track, kind, Failure::Given);
            }
        }
    }

    fn count_failure(&mut self, track: TrackId) {
        self.streak.failed.insert(track);
        self.streak.failures += 1;
    }

    /// Waits on the failure, then retries `track` or moves past it. The wait
    /// never reads as an error, so the media service stays up for it.
    fn wait_on(
        &mut self,
        track: TrackId,
        kind: FailureKind,
        delay_ms: u64,
        failure: Failure,
        advances: bool,
    ) {
        self.cancel_wait(false);
        self.out.push(Step::CancelWatchdog);
        self.pending = Some(Pending {
            track,
            kind,
            generation: self.generation,
            advances,
        });
        self.counting_down = advances;
        self.out.push(Step::StartWait {
            failure,
            delay_ms,
            countdown: advances,
        });
        // A track that never made a sound must not read as one that did.
        let status = if self.has_played {
            Status::Reconnecting
        } else {
            Status::Loading
        };
        self.shown = Some(track);
        self.show_as(status, self.position_us, self.duration_us, Form::Waiting);
    }

    /// Calls off a waiting step. With `settle` its failure is shown.
    fn cancel_wait(&mut self, settle: bool) {
        let pending = self.pending.take();
        let counted = std::mem::take(&mut self.counting_down);
        if pending.is_some() {
            self.out.push(Step::CancelWait);
        }
        match pending {
            Some(pending) if settle => {
                self.show_error(pending.track, pending.kind, Failure::Pending)
            }
            // Whoever called it off may publish nothing themselves.
            _ if counted => self.show(Form::Same),
            _ => {}
        }
    }

    /// The wait is over. Returns the step's token, for
    /// [`Desk::recovery_ends`] once its load has landed.
    pub fn recovery_due(&mut self) -> Option<(u32, Vec<Step>)> {
        let pending = self.pending.take()?;
        self.counting_down = false;
        if self.disposed
            || self.suspended
            || !self.owns(pending.generation)
            || self.queue.current != Some(pending.track)
        {
            return None;
        }
        self.tokens += 1;
        let step = self.tokens;
        self.running = Some(step);
        self.running_may_start = true;
        if pending.advances {
            self.advance_past(pending.track, pending.kind, Failure::Pending, Some(step));
        } else {
            // One that played resumes. One that never did loads again.
            self.load(self.position_us, true, self.has_played, Some(step));
        }
        Some((step, self.take()))
    }

    pub fn recovery_ends(&mut self, step: u32) -> Vec<Step> {
        if self.running == Some(step) {
            self.running = None;
            self.bound_wait();
        }
        self.take()
    }

    /// Moves past `failed`, or settles when the queue changed and there is
    /// nowhere new to go.
    fn advance_past(
        &mut self,
        failed: TrackId,
        kind: FailureKind,
        failure: Failure,
        step: Option<u32>,
    ) {
        let Some(index) = self.next_after(failed) else {
            self.note(Note::Settled);
            self.show_error(failed, kind, failure);
            return;
        };
        self.queue.at = index;
        self.queue.current = Some(self.queue.tracks[index]);
        self.queue.has_next = index + 1 < self.queue.tracks.len();
        self.out.push(Step::MoveTo(index as u32));
        self.load(0, true, false, step);
    }

    /// Stops automatic recovery: a waiting step never runs, and one still
    /// loading lands paused.
    fn halt(&mut self, settle: bool) {
        self.holds += 1;
        self.running_may_start = false;
        self.cancel_wait(settle);
    }

    /// The listener acted, or a track played to its end: whatever failed
    /// before is history.
    fn start_fresh(&mut self) {
        self.streak = Streak::default();
        self.running = None;
        self.stream_recovery = None;
        self.halt(false);
    }

    // The error panel.

    /// Takes one of `track`'s listener recoveries, if one is left.
    fn claim_recovery(&mut self, track: TrackId) -> bool {
        let spent = match self.recoveries {
            Some((t, spent)) if t == track => spent,
            _ => 0,
        };
        self.recoveries = Some((track, self.setup.listener_recoveries.min(spent + 1)));
        spent < self.setup.listener_recoveries
    }

    /// The failed track, when there is one to recover.
    fn failed_track(&self) -> Option<TrackId> {
        self.queue
            .current
            .filter(|_| !self.suspended && self.status == Status::Error)
    }

    pub fn retry(&mut self) -> Vec<Step> {
        if let Some(track) = self.failed_track() {
            // Fixing the machine is not rationed.
            if self.failure == Some(FailureKind::PlaybackEngineUnavailable)
                || self.claim_recovery(track)
            {
                self.reconnect.give_back();
                self.start_fresh();
                self.load(self.position_us, true, false, None);
            }
        }
        self.take()
    }

    pub fn try_another_source(&mut self, other_copies: bool) -> Vec<Step> {
        if let Some(track) = self.failed_track() {
            if other_copies && self.claim_recovery(track) {
                self.start_fresh();
                self.play_when_loaded = true;
                self.generation += 1;
                if self.shown == Some(track) {
                    self.show_status(Status::Loading);
                } else {
                    // The song that failed just left the queue.
                    self.show_as(Status::Loading, 0, 0, Form::Fresh);
                }
                self.load_others(track);
            }
        }
        self.take()
    }

    pub fn cancel_skip(&mut self) -> Vec<Step> {
        if self.counting_down {
            self.note(Note::SkipCancelled);
            self.halt(true);
        }
        self.take()
    }

    /// What playback is now, for an answer still being saved.
    pub fn moment(&self) -> (u32, u32) {
        (self.generation, self.holds)
    }

    /// The listener allowed the skip on `failed`. It is theirs only if
    /// nothing happened since `moment` and skipping is still allowed.
    pub fn skip_past(&mut self, failed: TrackId, moment: (u32, u32)) -> Vec<Step> {
        if moment == self.moment()
            && self.skip_allowed == Some(true)
            && self.status == Status::Error
            && self.queue.current == Some(failed)
        {
            if let Some(kind) = self.failure {
                self.note(Note::AdvanceAllowed);
                self.advance_past(failed, kind, Failure::Given, None);
            }
        }
        self.take()
    }

    /// The saved choice, or a new one.
    pub fn allow_skip(&mut self, allowed: bool) -> Vec<Step> {
        let known = self.skip_allowed;
        let held = self.held_choice.take();
        if known == Some(allowed) {
            return Vec::new();
        }
        self.skip_allowed = Some(allowed);
        if !allowed && self.counting_down {
            self.halt(true);
        }
        // Read for the first time, and on: a failure that stopped only for
        // want of it gets its countdown, if nothing happened since. Turning
        // the setting on later never skips a track that already stopped.
        if let (true, None, Some(held)) = (allowed, known, held) {
            if self.owns(held.generation)
                && self.play_when_loaded
                && !self.suspended
                && self.status == Status::Error
                && self.queue.current == Some(held.track)
                && self.next_after(held.track).is_some()
            {
                self.note(Note::Advance);
                self.wait_on(held.track, held.kind, held.delay_ms, Failure::Held, true);
            }
        }
        self.take()
    }

    // Audio focus.

    fn focus_event(&mut self, event: FocusEvent) {
        let context = FocusContext {
            // A pause the engine has not reported yet has nothing to resume.
            playing: self.status == Status::Playing && self.play_when_loaded,
            loading_to_play: busy(self.status) && self.play_when_loaded,
            recovery_underway: self.underway(),
        };
        let (state, commands) = audio_focus::step(self.focus, event, context);
        self.focus = state;
        for audio_focus::Step(command, diagnostic) in commands {
            match command {
                FocusCommand::StartPauseTimer => self.out.push(Step::StartPauseTimer),
                FocusCommand::CancelPauseTimer => self.out.push(Step::CancelPauseTimer),
                FocusCommand::BumpEpoch => self.out.push(Step::SupersedeFocus),
                FocusCommand::EnqueuePause => self.out.push(Step::QueuePause),
                // A cast receiver has the audio while suspended.
                FocusCommand::EnqueueResume if self.suspended => {}
                FocusCommand::EnqueueResume => self.out.push(Step::QueueResume),
                FocusCommand::ApplyVolume if self.suspended => {}
                FocusCommand::ApplyVolume => self.out.push(Step::QueueVolume),
                FocusCommand::StartHoldTimer => self.out.push(Step::StartHoldTimer),
                FocusCommand::CancelHoldTimer => self.out.push(Step::CancelHoldTimer),
                FocusCommand::EmitState => self.show(Form::Same),
                FocusCommand::ClearPlayWhenLoaded => {
                    self.play_when_loaded = false;
                    self.show(Form::Same);
                }
                FocusCommand::HaltRecovery => self.halt(true),
                FocusCommand::Diagnostic => {
                    if let Some(diagnostic) = diagnostic {
                        self.note(Note::Focus(diagnostic));
                    }
                }
            }
        }
    }

    pub fn interrupted(&mut self, action: FocusAction) -> Vec<Step> {
        if !self.suspended {
            self.focus_event(FocusEvent::Interruption(action));
        }
        self.take()
    }

    pub fn unplugged(&mut self) -> Vec<Step> {
        if !self.suspended {
            self.focus_event(FocusEvent::BecomingNoisy);
        }
        self.take()
    }

    pub fn foregrounded(&mut self) -> Vec<Step> {
        if !self.suspended {
            self.focus_event(FocusEvent::AppForegrounded);
        }
        self.take()
    }

    pub fn pause_timer_fires(&mut self) -> Vec<Step> {
        self.focus_event(FocusEvent::PauseDebounceFired);
        self.take()
    }

    pub fn hold_timer_fires(&mut self) -> Vec<Step> {
        self.focus_event(FocusEvent::HoldExpired);
        self.take()
    }

    /// The queued resume's turn has come. A source that failed during the
    /// interruption is opened again, and a load in flight starts itself.
    pub fn resumes(&mut self) -> Vec<Step> {
        if self.suspended || self.disposed || !self.play_when_loaded {
            // A cast took the audio, or the listener paused, since.
            return self.take();
        }
        if self.status == Status::Completed {
            // It ended meanwhile. libmpv would say it plays, in silence.
            return self.take();
        }
        if !self.load_in_flight()
            && self.abandoned == Some(self.engine_source)
            && self.queue.current.is_some()
        {
            self.note(Note::RegainReloads);
            self.load(self.position_us, true, false, None);
        } else if !self.holds_previous() {
            self.sound();
        }
        self.take()
    }

    // The machine slept.

    /// The machine woke. True when a track was playing across the sleep and
    /// nothing has it in hand already.
    pub fn wakes(&mut self) -> (bool, Vec<Step>) {
        if self.suspended || self.disposed {
            return (false, Vec::new());
        }
        self.note(Note::SystemWake);
        let reloads = self.view().watch_sleep
            && !self.load_in_flight()
            && self.stream_recovery.is_none()
            && !self.underway();
        (reloads, self.take())
    }

    /// Takes the reload after a sleep. False when one is already waiting.
    pub fn sleep_recovery_begins(&mut self) -> bool {
        if self.sleep_recovery.is_some() {
            return false;
        }
        self.sleep_recovery = self.queue.current.map(|track| (self.generation, track));
        self.sleep_recovery.is_some()
    }

    /// The devices had their moment to come back: reload where it was,
    /// unless anything else has owned playback since.
    pub fn sleep_recovery_due(&mut self) -> Vec<Step> {
        if let Some((generation, track)) = self.sleep_recovery {
            if !self.suspended
                && !self.disposed
                && self.owns(generation)
                && self.queue.current == Some(track)
            {
                self.note(Note::SleepRecovery);
                self.reconnect.give_back();
                self.load(self.position_us, true, true, None);
            }
        }
        self.take()
    }

    pub fn sleep_recovery_ends(&mut self) {
        self.sleep_recovery = None;
    }
}
