//! The player's desk for `JustAudioPlaybackController`
//! (lib/core/services/): see `player_desk`. A track crosses as the number
//! Dart gave its uri, times as microseconds, and most calls answer with the
//! steps the player carries out, in order.
//!
//! A panic stops the player: whatever was under way is dropped, the engine is
//! paused, and Play loads the current track afresh.

use flutter_rust_bridge::frb;

use crate::ffi::fail_safe;
use crate::playback_rules::{focus_action, FailureKind, RecoveryPolicy};
use crate::player_desk::{
    Desk, Failure, Form, NoteKind, Offer, Processing, Setup, Stall, Step, View,
};
use crate::stream_recovery::Status;
use crate::track_end::RepeatMode;

/// `PlaybackStatus`, in Dart's order.
pub enum PdStatus {
    Idle,
    Loading,
    Buffering,
    Reconnecting,
    Playing,
    Paused,
    Completed,
    Error,
}

/// `ProcessingState`, in just_audio's order.
pub enum PdProcessing {
    Idle,
    Loading,
    Buffering,
    Ready,
    Completed,
}

/// `PlaybackFailureKind`, in Dart's order.
pub enum PdFailureKind {
    TemporarySource,
    LocalFileUnavailable,
    SourceSignInRequired,
    UnplayableMedia,
    PlaybackEngineUnavailable,
}

/// `RepeatMode`, in Dart's order.
pub enum PdRepeat {
    Off,
    All,
    One,
}

/// Which failure a step is about (see `player_desk::Failure`).
pub enum PdFailure {
    Given,
    Pending,
    Held,
}

/// What a step asks for (see `player_desk::Step` and `player_desk::Form`).
pub enum PdStepKind {
    ShowSame,
    ShowEdited,
    /// `flag`: it is another provider's copy.
    ShowCopy,
    ShowFresh,
    ShowStopped,
    ShowWaiting,
    /// `failure`: which one.
    ShowFailed,
    /// `text`: the fixed breadcrumb.
    NoteFocus,
    NoteRecovery,
    NoteError,
    NoteLifecycle,
    ForgetTick,
    ArmWatchdog,
    CancelWatchdog,
    /// `failure`, `number` the milliseconds, `flag` for a countdown.
    StartWait,
    CancelWait,
    KeepFailure,
    StartPauseTimer,
    CancelPauseTimer,
    StartHoldTimer,
    CancelHoldTimer,
    SupersedeFocus,
    QueuePause,
    QueueResume,
    QueueVolume,
    /// `generation`.
    Open,
    /// `number`: the position.
    MoveTo,
    TakeCopy,
    EnginePlay,
    EnginePause,
    /// `number` the position, `generation`.
    EngineSeek,
    /// `number` the source.
    Replay,
    Finished,
    Next,
    Restart,
    SourceLost,
    FailStart,
    ReadError,
    TakeNextBack,
}

/// See `player_desk::View`.
pub struct PdView {
    pub status: PdStatus,
    pub position_us: i64,
    pub duration_us: i64,
    pub held: bool,
    pub play_when_ready: bool,
    pub counting_down: bool,
    pub volume: f64,
    pub muted: bool,
    pub watch_sleep: bool,
}

/// One thing to do. The fields a kind doesn't name are empty.
pub struct PdStep {
    pub kind: PdStepKind,
    pub view: Option<PdView>,
    pub text: Option<String>,
    pub failure: PdFailure,
    pub number: i64,
    pub generation: i64,
    pub flag: bool,
}

/// `PlaybackRecoveryPolicy`'s limits.
pub struct PdPolicy {
    pub retry_delay_ms: i64,
    pub advance_delay_ms: i64,
    pub max_advance_delay_ms: i64,
    pub max_consecutive_failures: i64,
}

/// See `player_desk::Offers`.
pub struct PdOffers {
    pub retry: bool,
    pub another_source: bool,
    pub skip: bool,
    pub auto_skip: bool,
}

/// See `player_desk::Recovery`.
pub struct PdRecovery {
    pub token: i64,
    pub reconnects: bool,
    pub steps: Vec<PdStep>,
}

/// An automatic step that runs now, and the token to end it with.
pub struct PdDue {
    pub token: i64,
    pub steps: Vec<PdStep>,
}

/// Whether to reload after a wake.
pub struct PdWake {
    pub reloads: bool,
    pub steps: Vec<PdStep>,
}

/// What playback was when the listener answered.
pub struct PdMoment {
    pub generation: i64,
    pub holds: i64,
}

/// Where to move a source being started. None when it is there.
pub struct PdAim {
    pub position_us: i64,
}

impl PdProcessing {
    fn core(&self) -> Processing {
        match self {
            PdProcessing::Idle => Processing::Idle,
            PdProcessing::Loading => Processing::Loading,
            PdProcessing::Buffering => Processing::Buffering,
            PdProcessing::Ready => Processing::Ready,
            PdProcessing::Completed => Processing::Completed,
        }
    }
}

impl PdFailureKind {
    fn core(&self) -> FailureKind {
        match self {
            PdFailureKind::TemporarySource => FailureKind::TemporarySource,
            PdFailureKind::LocalFileUnavailable => FailureKind::LocalFileUnavailable,
            PdFailureKind::SourceSignInRequired => FailureKind::SourceSignInRequired,
            PdFailureKind::UnplayableMedia => FailureKind::UnplayableMedia,
            PdFailureKind::PlaybackEngineUnavailable => FailureKind::PlaybackEngineUnavailable,
        }
    }
}

fn status(status: Status) -> PdStatus {
    match status {
        Status::Idle => PdStatus::Idle,
        Status::Loading => PdStatus::Loading,
        Status::Buffering => PdStatus::Buffering,
        Status::Reconnecting => PdStatus::Reconnecting,
        Status::Playing => PdStatus::Playing,
        Status::Paused => PdStatus::Paused,
        Status::Completed => PdStatus::Completed,
        Status::Error => PdStatus::Error,
    }
}

fn view(view: View) -> PdView {
    PdView {
        status: status(view.status),
        position_us: view.position_us,
        duration_us: view.duration_us,
        held: view.held,
        play_when_ready: view.play_when_ready,
        counting_down: view.counting_down,
        volume: view.volume,
        muted: view.muted,
        watch_sleep: view.watch_sleep,
    }
}

fn failure(failure: Failure) -> PdFailure {
    match failure {
        Failure::Given => PdFailure::Given,
        Failure::Pending => PdFailure::Pending,
        Failure::Held => PdFailure::Held,
    }
}

fn plain(kind: PdStepKind) -> PdStep {
    PdStep {
        kind,
        view: None,
        text: None,
        failure: PdFailure::Given,
        number: 0,
        generation: 0,
        flag: false,
    }
}

fn step(step: Step) -> PdStep {
    use PdStepKind as K;
    match step {
        Step::Show(form, shown) => {
            let mut out = plain(match form {
                Form::Same => K::ShowSame,
                Form::Edited => K::ShowEdited,
                Form::Copy { .. } => K::ShowCopy,
                Form::Fresh => K::ShowFresh,
                Form::Stopped => K::ShowStopped,
                Form::Waiting => K::ShowWaiting,
                Form::Failed(_) => K::ShowFailed,
            });
            out.flag = matches!(form, Form::Copy { changed: true });
            if let Form::Failed(which) = form {
                out.failure = failure(which);
            }
            out.view = Some(view(shown));
            out
        }
        Step::Note(note) => {
            let (kind, text) = note.text();
            PdStep {
                text: Some(text.to_owned()),
                ..plain(match kind {
                    NoteKind::Focus => K::NoteFocus,
                    NoteKind::Recovery => K::NoteRecovery,
                    NoteKind::Error => K::NoteError,
                    NoteKind::Lifecycle => K::NoteLifecycle,
                })
            }
        }
        Step::ForgetTick => plain(K::ForgetTick),
        Step::ArmWatchdog => plain(K::ArmWatchdog),
        Step::CancelWatchdog => plain(K::CancelWatchdog),
        Step::StartWait {
            failure: which,
            delay_ms,
            countdown,
        } => PdStep {
            failure: failure(which),
            number: i64::try_from(delay_ms).unwrap_or(i64::MAX),
            flag: countdown,
            ..plain(K::StartWait)
        },
        Step::CancelWait => plain(K::CancelWait),
        Step::KeepFailure => plain(K::KeepFailure),
        Step::StartPauseTimer => plain(K::StartPauseTimer),
        Step::CancelPauseTimer => plain(K::CancelPauseTimer),
        Step::StartHoldTimer => plain(K::StartHoldTimer),
        Step::CancelHoldTimer => plain(K::CancelHoldTimer),
        Step::SupersedeFocus => plain(K::SupersedeFocus),
        Step::QueuePause => plain(K::QueuePause),
        Step::QueueResume => plain(K::QueueResume),
        Step::QueueVolume => plain(K::QueueVolume),
        Step::Open { generation } => PdStep {
            generation: generation.into(),
            ..plain(K::Open)
        },
        Step::MoveTo(index) => PdStep {
            number: index.into(),
            ..plain(K::MoveTo)
        },
        Step::TakeCopy => plain(K::TakeCopy),
        Step::EnginePlay => plain(K::EnginePlay),
        Step::EnginePause => plain(K::EnginePause),
        Step::EngineSeek {
            position_us,
            generation,
        } => PdStep {
            number: position_us,
            generation: generation.into(),
            ..plain(K::EngineSeek)
        },
        Step::Replay { source } => PdStep {
            number: i64::from(source),
            ..plain(K::Replay)
        },
        Step::Finished => plain(K::Finished),
        Step::Next => plain(K::Next),
        Step::Restart => plain(K::Restart),
        Step::SourceLost => plain(K::SourceLost),
        Step::FailStart => plain(K::FailStart),
        Step::ReadError => plain(K::ReadError),
        Step::TakeNextBack => plain(K::TakeNextBack),
    }
}

fn steps(steps: Vec<Step>) -> Vec<PdStep> {
    steps.into_iter().map(step).collect()
}

/// A number Rust handed out, back from Dart.
fn known(number: i64) -> u32 {
    u32::try_from(number).unwrap_or(u32::MAX)
}

/// See `player_desk::Stall`.
pub enum PdStall {
    Over,
    Wait,
    Dead,
}

/// See `player_desk::Offer`.
pub enum PdOffer {
    Stands,
    TakeBack,
    Over,
}

/// See `player_desk::Desk`, whose methods these are.
#[frb(opaque)]
pub struct PlayerDesk(Desk);

impl PlayerDesk {
    fn ask(&mut self, rule: impl FnOnce(&mut Desk) -> Vec<Step>) -> Vec<PdStep> {
        let desk = &mut self.0;
        steps(match fail_safe(|| Some(rule(desk)), || None) {
            Some(answer) => answer,
            None => {
                self.0.start_over();
                self.0.take()
            }
        })
    }

    /// For the questions with an answer of their own. After a panic it is
    /// `safe`, and the player has stopped.
    fn tell<T>(&mut self, rule: impl FnOnce(&mut Desk) -> T, safe: T) -> T {
        let desk = &mut self.0;
        match fail_safe(|| Some(rule(desk)), || None) {
            Some(answer) => answer,
            None => {
                self.0.start_over();
                safe
            }
        }
    }

    #[frb(sync)]
    pub fn new(
        idle_is_failure: bool,
        silent_at_paused_end: bool,
        cubic_level: bool,
        listener_recoveries: i64,
        policy: Option<PdPolicy>,
    ) -> Self {
        let ms = |v: i64| u64::try_from(v).unwrap_or(0);
        PlayerDesk(Desk::new(
            Setup {
                idle_is_failure,
                silent_at_paused_end,
                cubic_level,
                listener_recoveries: u32::try_from(listener_recoveries).unwrap_or(0),
            },
            policy.map(|p| RecoveryPolicy {
                retry_delay_ms: ms(p.retry_delay_ms),
                advance_delay_ms: ms(p.advance_delay_ms),
                max_advance_delay_ms: ms(p.max_advance_delay_ms),
                max_consecutive_failures: u32::try_from(p.max_consecutive_failures).unwrap_or(1),
            }),
        ))
    }

    #[frb(sync)]
    pub fn suspended(&self) -> bool {
        self.0.suspended()
    }

    #[frb(sync)]
    pub fn ducked(&self) -> bool {
        self.0.ducked()
    }

    #[frb(sync)]
    pub fn waiting(&self) -> bool {
        self.0.waiting()
    }

    #[frb(sync)]
    pub fn counting_down(&self) -> bool {
        self.0.counting_down()
    }

    #[frb(sync)]
    pub fn skip_allowed(&self) -> Option<bool> {
        self.0.skip_allowed()
    }

    #[frb(sync)]
    pub fn owns(&self, generation: i64) -> bool {
        self.0.owns(known(generation))
    }

    #[frb(sync)]
    pub fn level(&self, gain: f64) -> f64 {
        self.0.level(gain)
    }

    #[frb(sync)]
    pub fn queue_is(&mut self, current: Option<i32>, has_next: bool) {
        self.0.queue_is(current, has_next);
    }

    #[frb(sync)]
    pub fn queue_holds(&mut self, tracks: Vec<i32>, at: i64) {
        self.0.queue_holds(tracks, usize::try_from(at).unwrap_or(0));
    }

    #[frb(sync)]
    pub fn set_repeat(&mut self, repeat: PdRepeat) {
        self.0.set_repeat(match repeat {
            PdRepeat::Off => RepeatMode::Off,
            PdRepeat::All => RepeatMode::All,
            PdRepeat::One => RepeatMode::One,
        });
    }

    #[frb(sync)]
    pub fn offers(&self, track: i32, kind: PdFailureKind, other_copies: bool) -> PdOffers {
        let offers = fail_safe(
            || self.0.offers(track, kind.core(), other_copies),
            Default::default,
        );
        PdOffers {
            retry: offers.retry,
            another_source: offers.another_source,
            skip: offers.skip,
            auto_skip: offers.auto_skip,
        }
    }

    #[frb(sync)]
    pub fn restate(&mut self) -> Vec<PdStep> {
        self.ask(Desk::restate)
    }

    #[frb(sync)]
    pub fn queue_edited(&mut self) -> Vec<PdStep> {
        self.ask(Desk::queue_edited)
    }

    #[frb(sync)]
    pub fn hand_over(&mut self, generation: i64) -> i64 {
        self.0.hand_over(known(generation)).into()
    }

    #[frb(sync)]
    pub fn hand_over_again(&mut self, generation: i64, attempt: i64) -> Option<i64> {
        self.0
            .hand_over_again(known(generation), known(attempt))
            .map(i64::from)
    }

    #[frb(sync)]
    pub fn is_latest(&self, attempt: i64) -> bool {
        self.0.is_latest(known(attempt))
    }

    #[frb(sync)]
    pub fn opened(&mut self, attempt: i64) {
        self.0.opened(known(attempt));
    }

    #[frb(sync)]
    pub fn open_failed(&mut self, generation: i64) -> Vec<PdStep> {
        self.ask(|d| d.open_failed(known(generation)))
    }

    #[frb(sync)]
    pub fn copy_starts(&mut self, generation: i64, copy: i32, stream: bool) -> Vec<PdStep> {
        self.ask(|d| d.copy_starts(known(generation), copy, stream))
    }

    #[frb(sync)]
    pub fn copy_failed(&mut self, generation: i64) -> Vec<PdStep> {
        self.ask(|d| d.copy_failed(known(generation)))
    }

    #[frb(sync)]
    pub fn start_begins(&mut self, generation: i64) -> i64 {
        self.0.start_begins(known(generation)).into()
    }

    #[frb(sync)]
    pub fn next_aim(&mut self, generation: i64) -> Option<PdAim> {
        self.tell(|d| d.next_aim(known(generation)), None)
            .map(|position_us| PdAim { position_us })
    }

    #[frb(sync)]
    pub fn aim_landed(&mut self, generation: i64) {
        self.tell(|d| d.aim_landed(known(generation)), ());
    }

    #[frb(sync)]
    pub fn start_failed(&mut self, generation: i64) -> Vec<PdStep> {
        self.ask(|d| d.start_failed(known(generation)))
    }

    #[frb(sync)]
    pub fn start_ends(&mut self, id: i64, generation: i64, failed: bool) {
        self.0.start_ends(known(id), known(generation), failed);
    }

    #[frb(sync)]
    pub fn start_settles(&mut self, generation: i64) -> Vec<PdStep> {
        self.ask(|d| d.start_settles(known(generation)))
    }

    #[frb(sync)]
    pub fn load_ends(&mut self, generation: i64, started: bool) {
        self.0.load_ends(known(generation), started);
    }

    #[frb(sync)]
    pub fn load_failed(&mut self, generation: i64, kind: PdFailureKind) -> Vec<PdStep> {
        self.ask(|d| d.load_failed(known(generation), kind.core()))
    }

    #[frb(sync)]
    pub fn play_current(&mut self) -> Vec<PdStep> {
        self.ask(Desk::play_current)
    }

    #[frb(sync)]
    pub fn play_again(&mut self) -> Vec<PdStep> {
        self.ask(Desk::play_again)
    }

    #[frb(sync)]
    pub fn take_back(&mut self, at_us: i64, play: bool) -> Vec<PdStep> {
        self.ask(|d| d.take_back(at_us, play))
    }

    #[frb(sync)]
    pub fn play(&mut self) -> Vec<PdStep> {
        self.ask(Desk::play)
    }

    #[frb(sync)]
    pub fn pause(&mut self) -> Vec<PdStep> {
        self.ask(Desk::pause)
    }

    #[frb(sync)]
    pub fn stop(&mut self) -> Vec<PdStep> {
        self.ask(Desk::stop)
    }

    #[frb(sync)]
    pub fn engine_stopped(&mut self) {
        self.0.engine_stopped();
    }

    #[frb(sync)]
    pub fn stopped(&mut self, removed: bool) -> Vec<PdStep> {
        self.ask(|d| d.stopped(removed))
    }

    #[frb(sync)]
    pub fn seek(&mut self, to_us: i64) -> Vec<PdStep> {
        self.ask(|d| d.seek(to_us))
    }

    #[frb(sync)]
    pub fn seek_landed(&mut self, generation: i64) -> Vec<PdStep> {
        self.ask(|desk| desk.seek_landed(known(generation)))
    }

    /// None when a cast receiver had the audio already.
    #[frb(sync)]
    pub fn suspend(&mut self) -> Option<Vec<PdStep>> {
        self.tell(Desk::suspend, None).map(steps)
    }

    #[frb(sync)]
    pub fn shut_down(&mut self) -> Vec<PdStep> {
        self.ask(Desk::dispose)
    }

    #[frb(sync)]
    pub fn set_volume(&mut self, volume: f64) -> bool {
        self.0.set_volume(volume)
    }

    #[frb(sync)]
    pub fn set_muted(&mut self, muted: bool) -> bool {
        self.0.set_muted(muted)
    }

    #[frb(sync)]
    pub fn engine_reports(&mut self, processing: PdProcessing, playing: bool) -> Vec<PdStep> {
        self.ask(|d| d.engine_reports(processing.core(), playing))
    }

    #[frb(sync)]
    pub fn replay_landed(&mut self, source: i64) -> Vec<PdStep> {
        self.ask(|d| d.replay_landed(known(source)))
    }

    /// Empty when the song has to play to its end instead.
    #[frb(sync)]
    pub fn fades_out(&mut self) -> Vec<PdStep> {
        self.ask(Desk::fades_out)
    }

    #[frb(sync)]
    pub fn next_wanted(&mut self, position_us: i64) -> Option<i64> {
        self.tell(|d| d.next_wanted(position_us), None)
            .map(i64::from)
    }

    #[frb(sync)]
    pub fn next_offered(&mut self, attempt: i64, took: bool) -> PdOffer {
        match self.tell(|d| d.next_offered(known(attempt), took), Offer::Over) {
            Offer::Stands => PdOffer::Stands,
            Offer::TakeBack => PdOffer::TakeBack,
            Offer::Over => PdOffer::Over,
        }
    }

    #[frb(sync)]
    pub fn next_is_out(&mut self) -> bool {
        self.tell(|d| d.next_is_out(), false)
    }

    #[frb(sync)]
    pub fn next_changed(&mut self) -> Vec<PdStep> {
        self.ask(Desk::next_changed)
    }

    /// Empty when the engine is to let go of it instead.
    #[frb(sync)]
    pub fn goes_on(&mut self) -> Vec<PdStep> {
        self.ask(Desk::goes_on)
    }

    #[frb(sync)]
    pub fn engine_fails(&mut self) -> Vec<PdStep> {
        self.ask(Desk::engine_fails)
    }

    #[frb(sync)]
    pub fn engine_unusable(&mut self) -> Vec<PdStep> {
        self.ask(Desk::engine_unusable)
    }

    #[frb(sync)]
    pub fn output_lost(&mut self) -> Vec<PdStep> {
        self.ask(Desk::output_lost)
    }

    #[frb(sync)]
    pub fn position_ticks(&mut self, position_us: i64, refill_after_us: i64) -> bool {
        self.tell(|d| d.position_ticks(position_us, refill_after_us), false)
    }

    #[frb(sync)]
    pub fn position_shows(&mut self, position_us: i64) -> Vec<PdStep> {
        self.ask(|d| d.position_shows(position_us))
    }

    #[frb(sync)]
    pub fn duration_known(&mut self, duration_us: i64) -> Vec<PdStep> {
        self.ask(|d| d.duration_known(duration_us))
    }

    #[frb(sync)]
    pub fn stall_due(&mut self) -> PdStall {
        match self.tell(Desk::stall_due, Stall::Over) {
            Stall::Over => PdStall::Over,
            Stall::Wait => PdStall::Wait,
            Stall::Dead => PdStall::Dead,
        }
    }

    #[frb(sync)]
    pub fn buffers(&mut self, buffered_us: i64) {
        self.tell(|d| d.buffers(buffered_us), ());
    }

    #[frb(sync)]
    pub fn open_waits(&mut self, attempt: i64) -> bool {
        self.tell(|d| d.open_waits(known(attempt)), false)
    }

    /// None when a recovery already has the failure.
    #[frb(sync)]
    pub fn stream_fails(&mut self, retryable: bool) -> Option<PdRecovery> {
        self.tell(|d| d.stream_fails(retryable), None)
            .map(|r| PdRecovery {
                token: r.token.into(),
                reconnects: r.reconnects,
                steps: steps(r.steps),
            })
    }

    #[frb(sync)]
    pub fn reconnect_due(&mut self, token: i64) -> Vec<PdStep> {
        self.ask(|d| d.reconnect_due(known(token)))
    }

    #[frb(sync)]
    pub fn stream_lost(&mut self, track: i32, kind: PdFailureKind, others: bool) -> Vec<PdStep> {
        self.ask(|d| d.stream_lost(track, kind.core(), others))
    }

    #[frb(sync)]
    pub fn stream_recovery_ends(&mut self, token: i64) -> Vec<PdStep> {
        self.ask(|d| d.stream_recovery_ends(known(token)))
    }

    /// None when something else has happened to playback since.
    #[frb(sync)]
    pub fn recovery_due(&mut self) -> Option<PdDue> {
        self.tell(Desk::recovery_due, None)
            .map(|(token, due)| PdDue {
                token: token.into(),
                steps: steps(due),
            })
    }

    #[frb(sync)]
    pub fn recovery_ends(&mut self, token: i64) -> Vec<PdStep> {
        self.ask(|d| d.recovery_ends(known(token)))
    }

    #[frb(sync)]
    pub fn retry(&mut self) -> Vec<PdStep> {
        self.ask(Desk::retry)
    }

    #[frb(sync)]
    pub fn try_another_source(&mut self, other_copies: bool) -> Vec<PdStep> {
        self.ask(|d| d.try_another_source(other_copies))
    }

    #[frb(sync)]
    pub fn cancel_skip(&mut self) -> Vec<PdStep> {
        self.ask(Desk::cancel_skip)
    }

    #[frb(sync)]
    pub fn moment(&self) -> PdMoment {
        let (generation, holds) = self.0.moment();
        PdMoment {
            generation: generation.into(),
            holds: holds.into(),
        }
    }

    #[frb(sync)]
    pub fn skip_past(&mut self, failed: i32, moment: PdMoment) -> Vec<PdStep> {
        let moment = (known(moment.generation), known(moment.holds));
        self.ask(|d| d.skip_past(failed, moment))
    }

    #[frb(sync)]
    pub fn allow_skip(&mut self, allowed: bool) -> Vec<PdStep> {
        self.ask(|d| d.allow_skip(allowed))
    }

    /// `begin` and `AudioInterruptionType`'s index, from audio_session.
    #[frb(sync)]
    pub fn interrupted(&mut self, begin: bool, interruption: u8) -> Vec<PdStep> {
        match focus_action(begin, interruption) {
            Some(action) => self.ask(|d| d.interrupted(action)),
            None => Vec::new(),
        }
    }

    #[frb(sync)]
    pub fn unplugged(&mut self) -> Vec<PdStep> {
        self.ask(Desk::unplugged)
    }

    #[frb(sync)]
    pub fn foregrounded(&mut self) -> Vec<PdStep> {
        self.ask(Desk::foregrounded)
    }

    #[frb(sync)]
    pub fn pause_timer_fires(&mut self) -> Vec<PdStep> {
        self.ask(Desk::pause_timer_fires)
    }

    #[frb(sync)]
    pub fn hold_timer_fires(&mut self) -> Vec<PdStep> {
        self.ask(Desk::hold_timer_fires)
    }

    #[frb(sync)]
    pub fn resumes(&mut self) -> Vec<PdStep> {
        self.ask(Desk::resumes)
    }

    #[frb(sync)]
    pub fn wakes(&mut self) -> PdWake {
        let (reloads, wake) = self.tell(Desk::wakes, (false, Vec::new()));
        PdWake {
            reloads,
            steps: steps(wake),
        }
    }

    #[frb(sync)]
    pub fn sleep_recovery_begins(&mut self) -> bool {
        self.0.sleep_recovery_begins()
    }

    #[frb(sync)]
    pub fn sleep_recovery_due(&mut self) -> Vec<PdStep> {
        self.ask(Desk::sleep_recovery_due)
    }

    #[frb(sync)]
    pub fn sleep_recovery_ends(&mut self) {
        self.0.sleep_recovery_ends();
    }
}
