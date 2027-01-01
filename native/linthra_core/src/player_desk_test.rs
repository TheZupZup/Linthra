//! What the player decides, one situation at a time. The desk is driven the
//! way `JustAudioPlaybackController` drives it, by hand.

use crate::audio_focus::Diagnostic;
use crate::playback_rules::{FailureKind, FocusAction, RecoveryPolicy};
use crate::player_desk::*;
use crate::stream_recovery::Status;
use crate::track_end::RepeatMode;

const S: i64 = 1_000_000;
const TEMPORARY: FailureKind = FailureKind::TemporarySource;

const ANDROID: Setup = Setup {
    idle_is_failure: false,
    silent_at_paused_end: false,
    cubic_level: false,
    listener_recoveries: 3,
};
const LINUX: Setup = Setup {
    idle_is_failure: true,
    silent_at_paused_end: true,
    cubic_level: true,
    listener_recoveries: 3,
};
const POLICY: RecoveryPolicy = RecoveryPolicy {
    retry_delay_ms: 10_000,
    advance_delay_ms: 5_000,
    max_advance_delay_ms: 5_000,
    max_consecutive_failures: 6,
};

/// A desk whose queue holds `tracks`, at the first.
fn desk(setup: Setup, tracks: &[TrackId]) -> Desk {
    let mut desk = Desk::new(setup, Some(POLICY));
    queue(&mut desk, tracks, 0);
    desk
}

fn queue(desk: &mut Desk, tracks: &[TrackId], at: usize) {
    desk.queue_is(tracks.get(at).copied(), at + 1 < tracks.len());
    desk.queue_holds(tracks.to_vec(), at);
}

fn opened(steps: &[Step]) -> Option<u32> {
    steps.iter().find_map(|s| match s {
        Step::Open { generation } => Some(*generation),
        _ => None,
    })
}

fn has(steps: &[Step], step: Step) -> bool {
    steps.contains(&step)
}

fn notes(steps: &[Step]) -> Vec<Note> {
    steps
        .iter()
        .filter_map(|s| match s {
            Step::Note(note) => Some(*note),
            _ => None,
        })
        .collect()
}

fn failed(steps: &[Step]) -> Option<Failure> {
    steps.iter().find_map(|s| match s {
        Step::Show(Form::Failed(which), _) => Some(*which),
        _ => None,
    })
}

/// Opens and starts `track` as `generation`. Returns the last steps.
fn land(desk: &mut Desk, generation: u32, track: TrackId) -> Vec<Step> {
    let attempt = desk.hand_over(generation);
    desk.engine_reports(Processing::Loading, true);
    desk.opened(attempt);
    desk.copy_starts(generation, track, true);
    start(desk, generation)
}

/// Moves the opened source to its start and starts it.
fn start(desk: &mut Desk, generation: u32) -> Vec<Step> {
    let id = desk.start_begins(generation);
    while desk.next_aim(generation).is_some() {
        desk.aim_landed(generation);
    }
    desk.start_ends(id, generation, false);
    let steps = desk.start_settles(generation);
    desk.load_ends(generation, true);
    steps
}

/// A desk playing the first of `tracks`, three minutes long, at `at_us`.
fn playing(setup: Setup, tracks: &[TrackId], at_us: i64) -> Desk {
    let mut desk = desk(setup, tracks);
    let steps = desk.play_current();
    let started = land(&mut desk, opened(&steps).unwrap(), tracks[0]);
    assert!(has(&started, Step::EnginePlay));
    desk.engine_reports(Processing::Ready, true);
    desk.duration_known(180 * S);
    desk.position_shows(at_us);
    assert_eq!(desk.view().status, Status::Playing);
    desk
}

/// The load `steps` opened found no copy that works.
fn fail(desk: &mut Desk, steps: &[Step], kind: FailureKind) -> Vec<Step> {
    desk.load_failed(opened(steps).unwrap(), kind)
}

// What the engine says.

#[test]
fn a_stall_is_buffering_only_once_the_engine_wants_to_play() {
    use Processing::*;
    assert_eq!(status_for(Idle, true), Status::Idle);
    assert_eq!(status_for(Loading, false), Status::Loading);
    assert_eq!(status_for(Loading, true), Status::Loading);
    assert_eq!(status_for(Buffering, true), Status::Buffering);
    assert_eq!(status_for(Buffering, false), Status::Loading);
    assert_eq!(status_for(Ready, true), Status::Playing);
    assert_eq!(status_for(Ready, false), Status::Paused);
    assert_eq!(status_for(Completed, true), Status::Completed);
}

#[test]
fn an_idle_of_its_own_never_stops_the_player() {
    // It would take the media service down between two songs.
    let mut desk = playing(ANDROID, &[1], 0);
    assert_eq!(desk.engine_reports(Processing::Idle, true), []);
    assert_eq!(desk.view().status, Status::Playing);
}

#[test]
fn on_linux_an_idle_nobody_asked_for_is_a_lost_source() {
    let mut desk = playing(LINUX, &[1], 60 * S);
    assert_eq!(
        desk.engine_reports(Processing::Idle, true),
        [Step::SourceLost]
    );
    // Not while a load or a stop explains it.
    desk.stop();
    assert_eq!(desk.engine_reports(Processing::Idle, false), []);
    desk.engine_stopped();
    let steps = desk.play();
    assert!(opened(&steps).is_some());
    assert_eq!(desk.engine_reports(Processing::Idle, true), []);
}

#[test]
fn on_linux_an_idle_at_the_very_end_is_the_end() {
    // The tag after the audio could not be decoded: the song was heard.
    let mut desk = playing(LINUX, &[1, 2], 179 * S);
    let steps = desk.engine_reports(Processing::Idle, true);
    assert!(has(&steps, Step::Finished));
    assert!(has(&steps, Step::Next));
}

#[test]
fn a_released_source_is_loaded_again_under_repeat_one() {
    let mut desk = playing(LINUX, &[1], 179 * S);
    desk.set_repeat(RepeatMode::One);
    let steps = desk.engine_reports(Processing::Idle, true);
    assert!(opened(&steps).is_some());
}

#[test]
fn a_stream_cut_short_on_linux_is_lost_not_played() {
    let mut desk = playing(LINUX, &[1, 2], 60 * S);
    assert_eq!(
        desk.engine_reports(Processing::Completed, true),
        [Step::SourceLost]
    );
}

#[test]
fn a_source_ends_once_however_often_it_says_so() {
    let mut desk = playing(ANDROID, &[1], 180 * S);
    let steps = desk.engine_reports(Processing::Completed, true);
    assert!(has(&steps, Step::Finished));
    assert_eq!(desk.view().status, Status::Completed);
    // A pause at the end sends it again.
    assert_eq!(desk.engine_reports(Processing::Completed, false), []);
}

#[test]
fn an_end_follows_the_repeat_mode() {
    let end = |tracks: &[TrackId], at: usize, repeat| {
        let mut desk = playing(ANDROID, &tracks[at..], 180 * S);
        desk.set_repeat(repeat);
        desk.engine_reports(Processing::Completed, true)
    };
    assert!(has(&end(&[1, 2], 0, RepeatMode::Off), Step::Next));
    assert!(has(&end(&[1, 2], 0, RepeatMode::All), Step::Next));
    assert!(has(&end(&[1, 2], 1, RepeatMode::All), Step::Restart));
    assert!(matches!(
        end(&[1, 2], 0, RepeatMode::One).last(),
        Some(Step::Replay { .. })
    ));
}

#[test]
fn a_replay_ends_again_and_its_flag_flips_are_not_ends() {
    let mut desk = playing(LINUX, &[1], 180 * S);
    desk.set_repeat(RepeatMode::One);
    let steps = desk.engine_reports(Processing::Completed, true);
    let Some(&Step::Replay { source }) = steps.last() else {
        panic!("no replay: {steps:?}");
    };
    assert_eq!(desk.view().status, Status::Playing);
    // Until the rewind lands, it is still the end just handled.
    assert_eq!(desk.engine_reports(Processing::Completed, true), []);
    assert!(has(&desk.replay_landed(source), Step::EnginePlay));
    // This engine stays on completed: a pause only flips the flag.
    desk.pause();
    desk.engine_reports(Processing::Completed, false);
    assert_eq!(desk.view().status, Status::Paused);
    assert!(has(&desk.play(), Step::EnginePlay));
    desk.engine_reports(Processing::Completed, true);
    assert_eq!(desk.view().status, Status::Playing);
    // And the replay's own end counts.
    desk.position_shows(180 * S);
    let steps = desk.engine_reports(Processing::Completed, true);
    assert!(has(&steps, Step::Finished));
}

#[test]
fn a_rewind_that_lands_after_a_skip_starts_nothing() {
    let mut desk = playing(ANDROID, &[1, 2], 180 * S);
    desk.set_repeat(RepeatMode::One);
    let steps = desk.engine_reports(Processing::Completed, true);
    let Some(&Step::Replay { source }) = steps.last() else {
        panic!("no replay");
    };
    queue(&mut desk, &[1, 2], 1);
    desk.play_current();
    assert_eq!(desk.replay_landed(source), []);
}

#[test]
fn a_pause_during_the_rewind_holds() {
    let mut desk = playing(ANDROID, &[1], 180 * S);
    desk.set_repeat(RepeatMode::One);
    let steps = desk.engine_reports(Processing::Completed, true);
    let Some(&Step::Replay { source }) = steps.last() else {
        panic!("no replay");
    };
    desk.pause();
    let landed = desk.replay_landed(source);
    assert!(!has(&landed, Step::EnginePlay));
    assert_eq!(desk.view().status, Status::Paused);
}

// Loads and the song before.

#[test]
fn nothing_the_song_before_says_is_about_the_one_loading() {
    let mut desk = playing(ANDROID, &[1, 2], 170 * S);
    queue(&mut desk, &[1, 2], 1);
    let generation = opened(&desk.play_current()).unwrap();
    // It ends, plays on and ticks while the next one resolves.
    assert_eq!(desk.engine_reports(Processing::Completed, true), []);
    assert_eq!(desk.engine_reports(Processing::Ready, true), []);
    assert!(!desk.position_ticks(171 * S, 30 * S));
    assert_eq!(desk.duration_known(180 * S), []);
    assert_eq!(desk.view().status, Status::Loading);
    assert_eq!(desk.view().position_us, 0);
    assert!(has(&land(&mut desk, generation, 2), Step::EnginePlay));
}

#[test]
fn an_overtaken_load_changes_nothing() {
    let mut desk = desk(ANDROID, &[1, 2]);
    let first = opened(&desk.play_current()).unwrap();
    queue(&mut desk, &[1, 2], 1);
    let second = opened(&desk.play_current()).unwrap();
    assert!(!desk.owns(first) && desk.owns(second));
    assert_eq!(desk.copy_starts(first, 1, true), []);
    assert_eq!(desk.load_failed(first, TEMPORARY), []);
    assert_eq!(desk.start_settles(first), []);
    desk.load_ends(first, true);
    assert!(has(&land(&mut desk, second, 2), Step::EnginePlay));
}

#[test]
fn a_pause_during_a_load_keeps_it_silent() {
    let mut desk = desk(ANDROID, &[1]);
    let generation = opened(&desk.play_current()).unwrap();
    desk.pause();
    assert!(!desk.view().play_when_ready);
    assert!(!has(&land(&mut desk, generation, 1), Step::EnginePlay));
}

#[test]
fn play_during_a_restored_sessions_load_makes_it_sound() {
    let mut desk = desk(ANDROID, &[1]);
    let generation = opened(&desk.take_back(30 * S, false)).unwrap();
    assert!(!has(&desk.play(), Step::EnginePlay));
    assert!(has(&land(&mut desk, generation, 1), Step::EnginePlay));

    // Without it, it lands paused.
    let mut desk = self::desk(ANDROID, &[1]);
    let generation = opened(&desk.take_back(30 * S, false)).unwrap();
    assert!(!has(&land(&mut desk, generation, 1), Step::EnginePlay));
}

#[test]
fn a_seek_during_a_load_aims_it() {
    let mut desk = desk(ANDROID, &[1]);
    let generation = opened(&desk.take_back(30 * S, true)).unwrap();
    let steps = desk.seek(90 * S);
    assert!(!steps.iter().any(|s| matches!(s, Step::EngineSeek { .. })));
    let attempt = desk.hand_over(generation);
    desk.opened(attempt);
    desk.copy_starts(generation, 1, true);
    let id = desk.start_begins(generation);
    assert_eq!(desk.next_aim(generation), Some(90 * S));
    // One more while the engine is on its way there.
    desk.seek(100 * S);
    desk.aim_landed(generation);
    assert_eq!(desk.next_aim(generation), Some(100 * S));
    desk.aim_landed(generation);
    assert_eq!(desk.next_aim(generation), None);
    desk.start_ends(id, generation, false);
    assert!(has(&desk.start_settles(generation), Step::EnginePlay));
}

#[test]
fn a_source_that_ends_as_it_opens_is_acted_on_when_it_settles() {
    let mut desk = desk(ANDROID, &[1, 2]);
    let generation = opened(&desk.play_current()).unwrap();
    let attempt = desk.hand_over(generation);
    // The song before's end, still on its way.
    assert_eq!(desk.engine_reports(Processing::Completed, true), []);
    desk.engine_reports(Processing::Loading, true);
    // And this one's own: it is empty.
    assert_eq!(desk.engine_reports(Processing::Completed, true), []);
    desk.opened(attempt);
    desk.copy_starts(generation, 1, true);
    let steps = start(&mut desk, generation);
    assert!(has(&steps, Step::Finished) && has(&steps, Step::Next));
}

#[test]
fn an_end_from_before_the_source_opened_is_the_song_befores() {
    let mut desk = desk(ANDROID, &[1, 2]);
    let generation = opened(&desk.play_current()).unwrap();
    let attempt = desk.hand_over(generation);
    desk.engine_reports(Processing::Completed, true);
    desk.opened(attempt);
    desk.copy_starts(generation, 1, true);
    assert_eq!(start(&mut desk, generation), [Step::EnginePlay]);
}

#[test]
fn a_seek_back_during_the_start_takes_an_end_away() {
    let mut desk = desk(ANDROID, &[1, 2]);
    let generation = opened(&desk.take_back(180 * S, true)).unwrap();
    let attempt = desk.hand_over(generation);
    desk.engine_reports(Processing::Loading, true);
    desk.opened(attempt);
    desk.duration_known(180 * S);
    desk.copy_starts(generation, 1, true);
    let id = desk.start_begins(generation);
    assert_eq!(desk.next_aim(generation), Some(180 * S));
    desk.engine_reports(Processing::Completed, true);
    desk.aim_landed(generation);
    desk.seek(10 * S);
    assert_eq!(desk.next_aim(generation), Some(10 * S));
    desk.aim_landed(generation);
    desk.start_ends(id, generation, false);
    assert_eq!(desk.start_settles(generation), [Step::EnginePlay]);
}

#[test]
fn a_load_that_lands_on_its_end_paused_says_paused_and_play_moves_on() {
    let mut desk = desk(LINUX, &[1, 2]);
    let generation = opened(&desk.take_back(180 * S, false)).unwrap();
    let attempt = desk.hand_over(generation);
    desk.opened(attempt);
    desk.duration_known(180 * S);
    desk.copy_starts(generation, 1, true);
    start(&mut desk, generation);
    assert_eq!(desk.view().status, Status::Paused);
    // libmpv would sit there playing nothing.
    let steps = desk.play();
    assert!(has(&steps, Step::Finished) && has(&steps, Step::Next));
}

#[test]
fn a_source_that_fails_before_it_starts_fails_its_load() {
    let mut desk = desk(ANDROID, &[1]);
    let generation = opened(&desk.take_back(40 * S, true)).unwrap();
    let attempt = desk.hand_over(generation);
    desk.opened(attempt);
    desk.copy_starts(generation, 1, true);
    let id = desk.start_begins(generation);
    assert_eq!(desk.next_aim(generation), Some(40 * S));
    assert_eq!(desk.engine_fails(), [Step::FailStart]);
    desk.start_failed(generation);
    desk.start_ends(id, generation, true);
    desk.copy_failed(generation);
    // The next copy starts where this one was going.
    let attempt = desk.hand_over(generation);
    desk.opened(attempt);
    desk.copy_starts(generation, 2, true);
    desk.start_begins(generation);
    assert_eq!(desk.next_aim(generation), Some(40 * S));
}

#[test]
fn a_failed_open_leaves_the_track_as_it_was() {
    let mut desk = playing(ANDROID, &[1], 60 * S);
    let recovery = desk.stream_fails(true).unwrap();
    let generation = opened(&desk.reconnect_due(recovery.token)).unwrap();
    desk.hand_over(generation);
    // What the engine says while it opens is not this stream's.
    desk.position_shows(3 * S);
    desk.duration_known(5 * S);
    desk.open_failed(generation);
    assert_eq!(desk.view().position_us, 60 * S);
    assert_eq!(desk.view().duration_us, 180 * S);
}

#[test]
fn a_copy_takes_the_queues_place_and_gives_it_back() {
    let mut desk = desk(ANDROID, &[1, 5]);
    let generation = opened(&desk.play_current()).unwrap();
    let attempt = desk.hand_over(generation);
    desk.opened(attempt);
    let steps = desk.copy_starts(generation, 2, true);
    assert_eq!(steps[0], Step::TakeCopy);
    assert!(matches!(
        steps[1],
        Step::Show(Form::Copy { changed: true }, _)
    ));
    assert_eq!(desk.copy_failed(generation)[0], Step::TakeCopy);
    // The track itself changes nothing.
    let steps = desk.copy_starts(generation, 1, true);
    assert!(!has(&steps, Step::TakeCopy));
    assert_eq!(desk.copy_failed(generation), []);
}

#[test]
fn an_open_the_engine_cut_short_goes_once_more_unless_overtaken() {
    let mut desk = desk(ANDROID, &[1]);
    let first = opened(&desk.play_current()).unwrap();
    let attempt = desk.hand_over(first);
    let again = desk.hand_over_again(first, attempt).unwrap();
    assert!(desk.is_latest(again) && !desk.is_latest(attempt));
    assert_eq!(desk.hand_over_again(first, attempt), None);
    desk.stop();
    assert_eq!(desk.hand_over_again(first, again), None);
}

#[test]
fn a_failed_load_silences_the_song_before_and_play_reloads() {
    let mut desk = playing(ANDROID, &[1, 2], 60 * S);
    queue(&mut desk, &[1, 2], 1);
    let load = desk.play_current();
    let steps = fail(&mut desk, &load, FailureKind::UnplayableMedia);
    assert!(has(&steps, Step::EnginePause));
    assert_eq!(desk.view().status, Status::Error);
    // Its pause and its place are not the failed track's.
    assert_eq!(desk.engine_reports(Processing::Ready, false), []);
    assert!(!desk.position_ticks(61 * S, 30 * S));
    let steps = desk.play();
    assert!(!has(&steps, Step::EnginePlay));
    assert!(opened(&steps).is_some());
}

// The transport.

#[test]
fn a_stop_that_ends_after_a_new_play_does_not_say_stopped() {
    let mut desk = playing(ANDROID, &[1, 2], 60 * S);
    desk.stop();
    // The listener plays something while the engine is still stopping.
    queue(&mut desk, &[1, 2], 1);
    desk.play_current();
    desk.engine_stopped();
    assert_eq!(desk.stopped(false), []);
    assert_eq!(desk.view().status, Status::Loading);

    let mut desk = playing(ANDROID, &[1], 60 * S);
    desk.stop();
    // A seek meanwhile is no reason to stay on playing.
    desk.seek(10 * S);
    desk.engine_stopped();
    desk.stopped(false);
    assert_eq!(desk.view().status, Status::Idle);
    assert_eq!(desk.view().position_us, 0);
}

#[test]
fn a_stopped_player_keeps_a_seek_for_play() {
    let mut desk = playing(ANDROID, &[1], 60 * S);
    desk.stop();
    desk.engine_stopped();
    desk.stopped(false);
    // The engine still says where it stopped.
    assert!(!desk.position_ticks(60 * S, 30 * S));
    desk.seek(90 * S);
    let generation = opened(&desk.play()).unwrap();
    assert!(desk.owns(generation));
    assert_eq!(desk.view().position_us, 90 * S);
}

#[test]
fn play_at_the_end_of_the_queue_goes_on_or_starts_over() {
    let mut desk = playing(ANDROID, &[1], 180 * S);
    desk.engine_reports(Processing::Completed, true);
    assert_eq!(desk.play().last(), Some(&Step::Restart));
    queue(&mut desk, &[1, 2], 0);
    assert_eq!(desk.play().last(), Some(&Step::Next));
}

#[test]
fn a_seek_back_from_the_end_opens_the_track_there() {
    let mut desk = playing(ANDROID, &[1], 180 * S);
    desk.engine_reports(Processing::Completed, true);
    assert_eq!(desk.seek(180 * S), []);
    assert!(opened(&desk.seek(30 * S)).is_some());
    assert_eq!(desk.view().position_us, 30 * S);
}

#[test]
fn a_paused_seek_to_the_end_on_linux_ends_when_played() {
    let mut desk = playing(LINUX, &[1, 2], 60 * S);
    desk.pause();
    desk.engine_reports(Processing::Ready, false);
    let seek = |desk: &mut Desk, to| match desk.seek(to).last() {
        Some(&Step::EngineSeek { generation, .. }) => generation,
        other => panic!("no seek: {other:?}"),
    };
    let generation = seek(&mut desk, 180 * S);
    desk.seek_landed(generation);
    // A later seek back says again.
    let generation = seek(&mut desk, 30 * S);
    desk.seek_landed(generation);
    assert!(has(&desk.play(), Step::EnginePlay));
    desk.pause();
    let to_end = seek(&mut desk, 180 * S);
    desk.seek_landed(to_end);
    assert!(has(&desk.play(), Step::Finished));
}

#[test]
fn a_cast_silences_everything_local() {
    let mut desk = playing(ANDROID, &[1, 2], 60 * S);
    assert!(desk.suspend().is_some());
    assert!(desk.suspend().is_none());
    assert_eq!(desk.play(), []);
    assert_eq!(desk.seek(S), []);
    assert_eq!(desk.engine_reports(Processing::Completed, true), []);
    assert_eq!(desk.engine_fails(), []);
    assert!(desk.stream_fails(true).is_none());
    // A skip on the receiver only shows the track.
    queue(&mut desk, &[1, 2], 1);
    assert_eq!(opened(&desk.play_current()), None);
    assert_eq!(desk.view().status, Status::Paused);
    // And the phone takes over again, paused or not as asked.
    assert!(opened(&desk.take_back(20 * S, false)).is_some());
    assert!(!desk.view().play_when_ready);
}

#[test]
fn the_level_multiplies_what_attenuates_it() {
    let mut desk = desk(ANDROID, &[1]);
    assert_eq!(desk.level(1.0), 1.0);
    assert!(desk.set_volume(0.5));
    assert!(!desk.set_volume(0.5));
    assert_eq!(desk.level(0.5), 0.25);
    desk.interrupted(FocusAction::Duck);
    assert!((desk.level(1.0) - 0.15).abs() < 1e-9);
    desk.interrupted(FocusAction::Unduck);
    assert!(desk.set_muted(true));
    assert_eq!(desk.level(1.0), 0.0);
    // Turning it up is an unmute, and unmuting comes back to the level.
    assert!(desk.set_volume(0.7));
    assert!(!desk.view().muted);
    desk.set_muted(true);
    desk.set_muted(false);
    assert_eq!(desk.level(1.0), 0.7);
    desk.set_volume(f64::NAN);
    assert_eq!(desk.view().volume, 1.0);
    desk.set_volume(7.0);
    assert_eq!(desk.view().volume, 1.0);
}

// A stream that drops.

#[test]
fn a_gain_sounds_as_loud_on_an_engine_that_cubes_its_level() {
    let mut desk = desk(LINUX, &[1]);
    let heard = |desk: &Desk, gain: f64| desk.level(gain).powi(3);
    assert!((heard(&desk, 0.5) - 0.5).abs() < 1e-9);
    // The listener's volume keeps the engine's own curve.
    desk.set_volume(0.5);
    assert_eq!(desk.level(1.0), 0.5);
    assert!((heard(&desk, 0.5) - 0.5 * 0.125).abs() < 1e-9);
    desk.interrupted(FocusAction::Duck);
    assert!((heard(&desk, 0.5) - 0.3 * 0.5 * 0.125).abs() < 1e-9);
    desk.set_muted(true);
    assert_eq!(desk.level(0.5), 0.0);
}

#[test]
fn a_drop_reconnects_once_where_it_was() {
    let mut desk = playing(ANDROID, &[1], 60 * S);
    assert_eq!(desk.engine_fails(), [Step::ReadError]);
    let recovery = desk.stream_fails(true).unwrap();
    assert!(recovery.reconnects);
    assert_eq!(desk.view().status, Status::Reconnecting);
    // One failure is reported in several ways.
    assert!(desk.stream_fails(true).is_none());
    let generation = opened(&desk.reconnect_due(recovery.token)).unwrap();
    assert_eq!(desk.view().position_us, 60 * S);
    land(&mut desk, generation, 1);
    desk.stream_recovery_ends(recovery.token);
    desk.engine_reports(Processing::Ready, true);
    // Straight after, it is the same outage.
    assert!(!desk.stream_fails(true).unwrap().reconnects);
}

#[test]
fn a_song_opened_partway_stays_there_until_the_engine_is() {
    let mut desk = playing(ANDROID, &[1], 60 * S);
    let again = desk.play_current();
    let first = opened(&again).unwrap();
    desk.hand_over(first);
    // From its beginning, where the listener wants it.
    assert!(desk.position_ticks(0, 30 * S));

    let mut desk = playing(ANDROID, &[1], 60 * S);
    desk.stop();
    desk.engine_stopped();
    desk.stopped(false);
    desk.seek(90 * S);
    let generation = opened(&desk.play()).unwrap();
    let attempt = desk.hand_over(generation);
    // A new source says it is at 0, for as long as a dead link takes.
    assert!(!desk.position_ticks(0, 30 * S));
    desk.opened(attempt);
    assert!(!desk.position_ticks(0, 30 * S));
    let id = desk.start_begins(generation);
    assert!(!desk.position_ticks(0, 30 * S));
    assert_eq!(desk.next_aim(generation), Some(90 * S));
    desk.aim_landed(generation);
    assert!(desk.position_ticks(90 * S, 30 * S));
    desk.start_ends(id, generation, false);
    desk.start_settles(generation);
    assert!(desk.position_ticks(91 * S, 30 * S));
    assert_eq!(desk.view().position_us, 90 * S);
}

#[test]
fn a_reconnect_is_earned_back_by_playing_on() {
    let mut desk = playing(ANDROID, &[1], 60 * S);
    let recovery = desk.stream_fails(true).unwrap();
    let generation = opened(&desk.reconnect_due(recovery.token)).unwrap();
    land(&mut desk, generation, 1);
    desk.stream_recovery_ends(recovery.token);
    desk.engine_reports(Processing::Ready, true);
    for tick in 0..32 {
        assert!(desk.position_ticks((60 + tick) * S, 30 * S));
    }
    assert!(desk.stream_fails(true).unwrap().reconnects);
}

#[test]
fn a_reconnect_gives_way_to_anything_since() {
    let act: [fn(&mut Desk); 4] = [
        |d| drop(d.play_current()),
        |d| drop(d.stop()),
        |d| drop(d.seek(5 * S)),
        // The engine had the rest of the song, and it ended.
        |d| drop(d.engine_reports(Processing::Completed, true)),
    ];
    for (i, act) in act.into_iter().enumerate() {
        let mut desk = playing(ANDROID, &[1], 60 * S);
        let recovery = desk.stream_fails(true).unwrap();
        act(&mut desk);
        assert_eq!(desk.reconnect_due(recovery.token), [], "action {i}");
    }
}

#[test]
fn a_pause_during_a_reconnect_holds() {
    let mut desk = playing(ANDROID, &[1], 60 * S);
    let recovery = desk.stream_fails(true).unwrap();
    desk.pause();
    let generation = opened(&desk.reconnect_due(recovery.token)).unwrap();
    assert!(!has(&land(&mut desk, generation, 1), Step::EnginePlay));
}

#[test]
fn a_seek_while_a_reconnect_waits_reconnects_there() {
    let mut desk = playing(ANDROID, &[1], 60 * S);
    desk.stream_fails(true).unwrap();
    let steps = desk.seek(90 * S);
    assert!(opened(&steps).is_some());
    assert_eq!(desk.view().status, Status::Reconnecting);
    assert_eq!(desk.view().position_us, 90 * S);
    // Only while that reconnect is still the one waiting.
    let mut desk = playing(ANDROID, &[1, 2], 60 * S);
    desk.stream_fails(true).unwrap();
    queue(&mut desk, &[1, 2], 1);
    desk.play_current();
    assert_eq!(opened(&desk.seek(10 * S)), None);
    assert_eq!(desk.view().status, Status::Loading);
}

#[test]
fn without_a_reconnect_the_other_copies_are_tried() {
    let mut desk = playing(ANDROID, &[1], 60 * S);
    assert!(!desk.stream_fails(false).unwrap().reconnects);
    let steps = desk.stream_lost(1, TEMPORARY, true);
    let generation = opened(&steps).unwrap();
    assert!(has(&steps, Step::ArmWatchdog));
    let attempt = desk.hand_over(generation);
    desk.opened(attempt);
    desk.copy_starts(generation, 2, true);
    desk.start_begins(generation);
    assert_eq!(desk.next_aim(generation), Some(60 * S));
}

#[test]
fn a_paused_source_that_fails_is_opened_again_by_play() {
    let mut desk = playing(ANDROID, &[1], 60 * S);
    desk.pause();
    desk.engine_reports(Processing::Ready, false);
    assert_eq!(desk.engine_fails(), []);
    assert_eq!(desk.view().status, Status::Paused);
    let steps = desk.play();
    assert!(opened(&steps).is_some() && !has(&steps, Step::EnginePlay));
}

#[test]
fn every_wait_on_an_opened_source_is_bounded() {
    let mut desk = playing(ANDROID, &[1], 60 * S);
    let steps = desk.engine_reports(Processing::Buffering, true);
    assert!(has(&steps, Step::ArmWatchdog));
    assert_eq!(desk.stall_due(), Stall::Dead);
    let steps = desk.engine_reports(Processing::Ready, true);
    assert!(has(&steps, Step::CancelWatchdog));
    assert_eq!(desk.stall_due(), Stall::Over);

    // A source that opened and has not made a sound yet.
    let mut desk = self::desk(ANDROID, &[1]);
    let generation = opened(&desk.play_current()).unwrap();
    land(&mut desk, generation, 1);
    let steps = desk.engine_reports(Processing::Buffering, true);
    assert!(has(&steps, Step::ArmWatchdog));
    assert_eq!(desk.stall_due(), Stall::Dead);
    let recovery = desk.stream_fails(true).unwrap();
    assert!(recovery.reconnects);
}

#[test]
fn a_stall_that_is_filling_is_left_alone_for_a_while() {
    let mut desk = playing(ANDROID, &[1], 60 * S);
    desk.buffers(60 * S);
    desk.engine_reports(Processing::Buffering, true);
    for second in 61..=63 {
        desk.buffers(second * S);
        assert_eq!(desk.stall_due(), Stall::Wait);
    }
    desk.buffers(64 * S);
    assert_eq!(desk.stall_due(), Stall::Dead);

    // It played again since, so the next stall has its own time.
    desk.engine_reports(Processing::Ready, true);
    desk.engine_reports(Processing::Buffering, true);
    assert_eq!(desk.stall_due(), Stall::Dead);
    desk.engine_reports(Processing::Ready, true);
    desk.engine_reports(Processing::Buffering, true);
    desk.buffers(66 * S);
    assert_eq!(desk.stall_due(), Stall::Wait);
}

#[test]
fn a_replay_of_a_source_that_ran_dry_is_a_wait() {
    let mut desk = desk(LINUX, &[1]);
    desk.set_repeat(RepeatMode::One);
    let generation = opened(&desk.play_current()).unwrap();
    // Sought to the end while it opened, and it ran out of audio there.
    desk.seek(180 * S);
    let attempt = desk.hand_over(generation);
    desk.opened(attempt);
    desk.copy_starts(generation, 1, true);
    desk.duration_known(180 * S);
    desk.engine_reports(Processing::Buffering, true);
    let steps = start(&mut desk, generation);
    assert!(has(&steps, Step::Replay { source: generation }));
    let steps = desk.replay_landed(generation);
    assert_eq!(desk.view().status, Status::Buffering);
    assert!(has(&steps, Step::ArmWatchdog));
}

#[test]
fn a_wait_during_an_open_is_looked_at_again_once_it_lands() {
    let mut desk = desk(LINUX, &[1]);
    let generation = opened(&desk.play_current()).unwrap();
    let attempt = desk.hand_over(generation);
    // libmpv still says it is to play from the song before.
    let steps = desk.engine_reports(Processing::Buffering, true);
    assert!(has(&steps, Step::ArmWatchdog));
    assert_eq!(desk.stall_due(), Stall::Wait);
    // The open has a bound of its own.
    assert!(!desk.open_waits(attempt));
    desk.buffers(0);
    desk.buffers(2 * S);
    assert!(desk.open_waits(attempt));
    assert!(!desk.open_waits(attempt));
    desk.opened(attempt);
    desk.copy_starts(generation, 1, true);
    let start = desk.start_begins(generation);
    desk.start_ends(start, generation, false);
    desk.start_settles(generation);
    desk.load_ends(generation, true);
    desk.stall_due();
    assert_eq!(desk.stall_due(), Stall::Dead);
    // A newer source is no business of the old open's.
    desk.hand_over(generation);
    assert!(!desk.open_waits(attempt));
}

#[test]
fn an_unusable_engine_stops_at_once() {
    let mut desk = playing(ANDROID, &[1, 2], 60 * S);
    assert_eq!(failed(&desk.engine_unusable()), Some(Failure::Given));
    let offers = desk.offers(1, FailureKind::PlaybackEngineUnavailable, true);
    assert_eq!(
        offers,
        Offers {
            retry: true,
            ..Offers::default()
        }
    );
    // As often as it takes to fix the machine.
    for _ in 0..10 {
        let load = desk.retry();
        fail(&mut desk, &load, FailureKind::PlaybackEngineUnavailable);
    }
}

// An audio output that goes away.

/// Lets the wait for the output run out. Returns the load it leads to.
fn output_wait_over(desk: &mut Desk, token: &mut u32) -> u32 {
    let (step, steps) = desk.recovery_due().expect("it was waiting");
    *token = step;
    opened(&steps).expect("it opens the song again")
}

#[test]
fn a_lost_output_keeps_the_song_where_it_was() {
    let mut desk = playing(LINUX, &[1, 2], 60 * S);
    desk.allow_skip(true);
    desk.position_ticks(60 * S + 200_000, 30 * S);
    let steps = desk.output_lost();
    assert!(has(&steps, Step::EnginePause));
    assert!(steps.iter().any(|s| matches!(
        s,
        Step::StartWait {
            failure: Failure::Given,
            delay_ms: 500,
            countdown: false,
        }
    )));
    assert_eq!(desk.view().status, Status::Reconnecting);
    // What libmpv still says is about a source it has let go of.
    for processing in [
        Processing::Idle,
        Processing::Buffering,
        Processing::Ready,
        Processing::Completed,
    ] {
        desk.engine_reports(processing, true);
    }
    assert!(!desk.position_ticks(0, 30 * S));
    assert!(desk.waiting());
    let mut token = 0;
    let load = output_wait_over(&mut desk, &mut token);
    land(&mut desk, load, 1);
    desk.recovery_ends(token);
    desk.engine_reports(Processing::Ready, true);
    assert_eq!(desk.view().status, Status::Playing);
    assert_eq!(desk.view().position_us, 60 * S + 200_000);
}

#[test]
fn an_output_that_stays_away_is_an_error_after_three_tries() {
    let mut desk = playing(LINUX, &[1, 2], 60 * S);
    desk.allow_skip(true);
    let mut delays = Vec::new();
    for _ in 0..3 {
        let steps = desk.output_lost();
        assert_eq!(failed(&steps), None);
        delays.extend(steps.iter().find_map(|s| match s {
            Step::StartWait { delay_ms, .. } => Some(*delay_ms),
            _ => None,
        }));
        // Said twice, it counts once.
        desk.output_lost();
        let mut token = 0;
        let load = output_wait_over(&mut desk, &mut token);
        land(&mut desk, load, 1);
        desk.recovery_ends(token);
    }
    assert_eq!(delays, [500, 2_000, 5_000]);
    assert_eq!(failed(&desk.output_lost()), Some(Failure::Given));
    assert!(!desk.waiting());
    assert_eq!(desk.view().position_us, 60 * S);
    // Retry is a new start.
    let load = opened(&desk.retry()).unwrap();
    land(&mut desk, load, 1);
    desk.engine_reports(Processing::Ready, true);
    assert_eq!(failed(&desk.output_lost()), None);
}

#[test]
fn an_output_that_held_for_a_while_gets_its_tries_back() {
    let mut desk = playing(LINUX, &[1], 10 * S);
    for at in [10, 50, 90, 130, 170] {
        desk.position_ticks(at * S, 30 * S);
        assert_eq!(failed(&desk.output_lost()), None, "at {at}");
        let mut token = 0;
        let load = output_wait_over(&mut desk, &mut token);
        land(&mut desk, load, 1);
        desk.recovery_ends(token);
        desk.engine_reports(Processing::Ready, true);
    }
}

#[test]
fn an_output_lost_while_paused_waits_for_play() {
    let mut desk = playing(LINUX, &[1], 60 * S);
    desk.pause();
    desk.engine_reports(Processing::Ready, false);
    desk.output_lost();
    assert!(!desk.waiting());
    desk.engine_reports(Processing::Idle, false);
    assert_eq!(desk.view().status, Status::Paused);
    assert!(opened(&desk.play()).is_some());
    assert_eq!(desk.view().position_us, 60 * S);
}

#[test]
fn an_output_lost_while_a_song_opens_goes_back_to_that_song() {
    let mut desk = playing(LINUX, &[1, 2], 60 * S);
    queue(&mut desk, &[1, 2], 1);
    let load = opened(&desk.play_current()).unwrap();
    // The song before lost it. The new one hasn't reached the engine.
    assert_eq!(desk.output_lost(), []);
    desk.hand_over(load);
    desk.output_lost();
    assert!(!desk.owns(load));
    let mut token = 0;
    let load = output_wait_over(&mut desk, &mut token);
    land(&mut desk, load, 2);
    assert_eq!(desk.view().position_us, 0);
}

#[test]
fn newer_wishes_win_over_a_lost_output() {
    let lost = || {
        let mut desk = playing(LINUX, &[1, 2], 60 * S);
        desk.output_lost();
        desk
    };
    let mut desk = lost();
    desk.pause();
    assert!(desk.recovery_due().is_none());
    let mut desk = lost();
    desk.stop();
    assert!(desk.recovery_due().is_none());
    let mut desk = lost();
    assert!(opened(&desk.seek(90 * S)).is_some());
    assert!(desk.recovery_due().is_none());
    assert_eq!(desk.view().position_us, 90 * S);
    // A receiver has the sound.
    let mut desk = playing(LINUX, &[1], 60 * S);
    desk.suspend();
    assert_eq!(desk.output_lost(), []);
}

// What a failure leads to.

#[test]
fn a_first_temporary_failure_is_retried_once_then_skipped() {
    let mut desk = desk(ANDROID, &[1, 2]);
    desk.allow_skip(true);
    let load = desk.play_current();
    let steps = fail(&mut desk, &load, TEMPORARY);
    assert_eq!(notes(&steps), [Note::Retry]);
    // Waiting never reads as an error, nor as a track that played.
    assert_eq!(desk.view().status, Status::Loading);
    let (token, retry) = desk.recovery_due().unwrap();
    let steps = fail(&mut desk, &retry, TEMPORARY);
    desk.recovery_ends(token);
    assert_eq!(notes(&steps), [Note::Advance]);
    assert!(desk.view().counting_down);
    let (_, skip) = desk.recovery_due().unwrap();
    assert!(has(&skip, Step::MoveTo(1)));
    let generation = opened(&skip).unwrap();
    assert!(has(&land(&mut desk, generation, 2), Step::EnginePlay));
}

#[test]
fn a_track_that_played_is_retried_where_it_was() {
    let mut desk = playing(ANDROID, &[1, 2], 60 * S);
    desk.stream_fails(false).unwrap();
    desk.stream_lost(1, TEMPORARY, false);
    assert_eq!(desk.view().status, Status::Reconnecting);
    desk.recovery_due().unwrap();
    assert_eq!(desk.view().position_us, 60 * S);
    assert_eq!(desk.view().status, Status::Reconnecting);
}

#[test]
fn no_song_is_skipped_without_the_listeners_leave() {
    let mut desk = desk(ANDROID, &[1, 2]);
    desk.allow_skip(false);
    let load = desk.play_current();
    let steps = fail(&mut desk, &load, FailureKind::UnplayableMedia);
    assert_eq!(notes(&steps), [Note::SettledSkipOff]);
    assert!(!has(&steps, Step::KeepFailure));
    assert_eq!(desk.view().status, Status::Error);
    // Allowing it later never skips a track that already stopped.
    assert_eq!(desk.allow_skip(true), []);
}

#[test]
fn a_failure_from_before_the_saved_choice_gets_its_countdown() {
    let stopped = || {
        let mut desk = desk(ANDROID, &[1, 2]);
        let load = desk.play_current();
        let steps = fail(&mut desk, &load, FailureKind::UnplayableMedia);
        assert!(has(&steps, Step::KeepFailure));
        desk
    };
    let mut desk = stopped();
    let steps = desk.allow_skip(true);
    assert!(steps.iter().any(|s| matches!(
        s,
        Step::StartWait {
            failure: Failure::Held,
            countdown: true,
            ..
        }
    )));
    // Not when the choice is off, or anything happened since.
    assert_eq!(stopped().allow_skip(false), []);
    let mut desk = stopped();
    desk.pause();
    assert_eq!(desk.allow_skip(true), []);
    let mut desk = stopped();
    queue(&mut desk, &[1], 0);
    assert_eq!(desk.allow_skip(true), []);
}

#[test]
fn a_streak_of_failures_ends() {
    let tracks: Vec<TrackId> = (1..=20).collect();
    let mut desk = desk(ANDROID, &tracks);
    desk.allow_skip(true);
    let mut steps = desk.play_current();
    let mut moves = 0;
    let mut running = None;
    loop {
        let failing = fail(&mut desk, &steps, FailureKind::UnplayableMedia);
        if let Some(token) = running {
            desk.recovery_ends(token);
        }
        let Some((token, next)) = desk.recovery_due() else {
            assert_eq!(notes(&failing), [Note::Settled]);
            break;
        };
        running = Some(token);
        steps = next;
        moves += 1;
    }
    assert_eq!(moves, 5);
    assert_eq!(desk.view().status, Status::Error);
}

#[test]
fn a_queue_that_failed_all_the_way_round_stops() {
    let mut desk = desk(ANDROID, &[1, 2, 1]);
    desk.set_repeat(RepeatMode::All);
    desk.allow_skip(true);
    let load = desk.play_current();
    fail(&mut desk, &load, FailureKind::UnplayableMedia);
    let (_, load) = desk.recovery_due().unwrap();
    assert!(has(&load, Step::MoveTo(1)));
    let steps = fail(&mut desk, &load, FailureKind::UnplayableMedia);
    assert_eq!(notes(&steps), [Note::Settled]);
}

#[test]
fn a_skip_passes_over_the_same_song_queued_twice() {
    let mut desk = desk(ANDROID, &[1, 1, 2]);
    desk.allow_skip(true);
    let load = desk.play_current();
    fail(&mut desk, &load, FailureKind::UnplayableMedia);
    assert!(has(&desk.recovery_due().unwrap().1, Step::MoveTo(2)));
}

#[test]
fn a_countdown_with_nowhere_left_to_go_settles() {
    let counting = || {
        let mut desk = desk(ANDROID, &[1, 2]);
        desk.allow_skip(true);
        let load = desk.play_current();
        fail(&mut desk, &load, FailureKind::UnplayableMedia);
        assert!(desk.counting_down());
        desk
    };
    let mut desk = counting();
    queue(&mut desk, &[1], 0);
    assert_eq!(failed(&desk.queue_edited()), Some(Failure::Pending));
    assert!(!desk.counting_down());
    // Repeat-one never moves either.
    let mut desk = counting();
    desk.set_repeat(RepeatMode::One);
    assert_eq!(failed(&desk.queue_edited()), Some(Failure::Pending));
    // An edit that leaves a target doesn't touch it.
    let mut desk = counting();
    queue(&mut desk, &[1, 3], 0);
    desk.queue_edited();
    assert!(desk.counting_down());
}

#[test]
fn anything_the_listener_does_calls_the_skip_off() {
    let act: [fn(&mut Desk) -> Vec<Step>; 5] = [
        Desk::pause,
        Desk::cancel_skip,
        Desk::unplugged,
        |d| d.interrupted(FocusAction::PausePermanent),
        |d| d.allow_skip(false),
    ];
    for (i, act) in act.into_iter().enumerate() {
        let mut desk = desk(ANDROID, &[1, 2]);
        desk.allow_skip(true);
        let load = desk.play_current();
        fail(&mut desk, &load, FailureKind::UnplayableMedia);
        let steps = act(&mut desk);
        assert!(has(&steps, Step::CancelWait), "action {i}");
        assert_eq!(failed(&steps), Some(Failure::Pending), "action {i}");
        assert!(desk.recovery_due().is_none(), "action {i}");
    }
}

#[test]
fn a_pause_while_a_retry_loads_keeps_it_silent() {
    let mut desk = desk(ANDROID, &[1]);
    let load = desk.play_current();
    fail(&mut desk, &load, TEMPORARY);
    let (token, retry) = desk.recovery_due().unwrap();
    desk.pause();
    let generation = opened(&retry).unwrap();
    assert!(!has(&land(&mut desk, generation, 1), Step::EnginePlay));
    desk.recovery_ends(token);
}

#[test]
fn a_stream_that_comes_back_calls_its_retry_off() {
    let mut desk = playing(ANDROID, &[1], 60 * S);
    desk.stream_fails(false).unwrap();
    desk.stream_lost(1, TEMPORARY, false);
    assert!(desk.waiting());
    let steps = desk.engine_reports(Processing::Ready, true);
    assert!(has(&steps, Step::CancelWait));
    assert_eq!(desk.view().status, Status::Playing);
}

#[test]
fn a_load_nobody_asked_to_hear_never_recovers_by_itself() {
    let mut desk = desk(ANDROID, &[1]);
    let load = desk.take_back(0, false);
    assert!(fail(&mut desk, &load, TEMPORARY)
        .iter()
        .any(|s| matches!(s, Step::Show(Form::Failed(_), _))));
}

#[test]
fn the_error_keeps_the_place_for_retry() {
    let mut desk = playing(ANDROID, &[1, 2], 60 * S);
    desk.pause();
    desk.engine_reports(Processing::Ready, false);
    let generation = opened(&desk.take_back(60 * S, false)).unwrap();
    desk.load_failed(generation, TEMPORARY);
    assert_eq!(desk.view().position_us, 60 * S);
    desk.seek(90 * S);
    assert!(opened(&desk.retry()).is_some());
    assert_eq!(desk.view().position_us, 90 * S);
}

#[test]
fn the_listeners_recoveries_run_out_until_something_plays() {
    let mut desk = desk(ANDROID, &[1]);
    let load = desk.take_back(0, false);
    fail(&mut desk, &load, FailureKind::LocalFileUnavailable);
    for left in (0..3).rev() {
        let load = if left % 2 == 0 {
            desk.retry()
        } else {
            desk.try_another_source(true)
        };
        fail(&mut desk, &load, FailureKind::LocalFileUnavailable);
        let offers = desk.offers(1, FailureKind::LocalFileUnavailable, true);
        assert_eq!(offers.retry, left > 0);
        assert_eq!(offers.another_source, left > 0);
    }
    assert_eq!(desk.retry(), []);
    assert_eq!(desk.try_another_source(true), []);
    // Play is not rationed, and playing gives them back.
    let generation = opened(&desk.play()).unwrap();
    land(&mut desk, generation, 1);
    assert!(desk.offers(1, TEMPORARY, true).another_source);
}

#[test]
fn an_error_offers_what_can_help() {
    let desk = desk(ANDROID, &[1, 2]);
    let offers = |kind, copies| {
        let o = desk.offers(1, kind, copies);
        (o.retry, o.another_source, o.skip, o.auto_skip)
    };
    assert_eq!(offers(TEMPORARY, false), (true, false, true, true));
    assert_eq!(
        offers(FailureKind::UnplayableMedia, true),
        (false, true, true, true)
    );
    assert_eq!(
        offers(FailureKind::SourceSignInRequired, false),
        (false, false, true, true)
    );
}

#[test]
fn a_skip_allowed_on_the_failed_track_goes_only_if_nothing_happened_since() {
    let asked = || {
        let mut desk = desk(ANDROID, &[1, 2]);
        desk.allow_skip(false);
        let load = desk.play_current();
        fail(&mut desk, &load, FailureKind::UnplayableMedia);
        let moment = desk.moment();
        desk.allow_skip(true);
        (desk, moment)
    };
    let (mut desk, moment) = asked();
    let steps = desk.skip_past(1, moment);
    assert!(has(&steps, Step::MoveTo(1)) && opened(&steps).is_some());
    let (mut desk, moment) = asked();
    desk.pause();
    assert_eq!(desk.skip_past(1, moment), []);
    let (mut desk, moment) = asked();
    desk.allow_skip(false);
    assert_eq!(desk.skip_past(1, moment), []);
}

// Audio focus.

#[test]
fn a_call_pauses_and_the_regain_resumes() {
    let mut desk = playing(ANDROID, &[1], 60 * S);
    let steps = desk.interrupted(FocusAction::PauseTransient);
    assert!(has(&steps, Step::StartPauseTimer));
    assert!(desk.view().held);
    assert!(has(&desk.pause_timer_fires(), Step::QueuePause));
    desk.engine_reports(Processing::Ready, false);
    let steps = desk.interrupted(FocusAction::Resume);
    assert!(has(&steps, Step::QueueResume));
    assert_eq!(desk.resumes(), [Step::EnginePlay]);
    // The hold bridges it until the engine plays.
    assert!(desk.view().held);
    desk.engine_reports(Processing::Ready, true);
    assert!(!desk.view().held);
}

#[test]
fn a_load_that_lands_during_a_call_waits_for_the_regain() {
    let mut desk = playing(ANDROID, &[1, 2], 60 * S);
    desk.interrupted(FocusAction::PauseTransient);
    desk.pause_timer_fires();
    queue(&mut desk, &[1, 2], 1);
    let generation = opened(&desk.play_current()).unwrap();
    assert_eq!(land(&mut desk, generation, 2), []);
    desk.interrupted(FocusAction::Resume);
    assert_eq!(desk.resumes(), [Step::EnginePlay]);
}

#[test]
fn a_resume_never_starts_the_song_before() {
    let mut desk = playing(ANDROID, &[1, 2], 60 * S);
    desk.interrupted(FocusAction::PauseTransient);
    desk.pause_timer_fires();
    queue(&mut desk, &[1, 2], 1);
    desk.play_current();
    desk.interrupted(FocusAction::Resume);
    assert_eq!(desk.resumes(), []);
}

#[test]
fn a_source_lost_during_a_call_is_opened_again_on_the_regain() {
    let mut desk = playing(ANDROID, &[1], 60 * S);
    desk.interrupted(FocusAction::PauseTransient);
    desk.pause_timer_fires();
    desk.engine_reports(Processing::Ready, false);
    desk.engine_fails();
    desk.interrupted(FocusAction::Resume);
    let steps = desk.resumes();
    assert_eq!(notes(&steps), [Note::RegainReloads]);
    assert!(opened(&steps).is_some());
}

#[test]
fn a_loss_for_good_never_resumes() {
    let mut desk = playing(ANDROID, &[1], 60 * S);
    let steps = desk.interrupted(FocusAction::PausePermanent);
    assert!(has(&steps, Step::QueuePause));
    assert!(!desk.view().play_when_ready);
    let steps = desk.interrupted(FocusAction::Resume);
    assert_eq!(steps, [Step::Note(Note::Focus(Diagnostic::RegainIgnored))]);
}

#[test]
fn an_error_ends_the_hold_of_a_call() {
    let mut desk = playing(ANDROID, &[1], 60 * S);
    desk.interrupted(FocusAction::PauseTransient);
    assert!(desk.view().held);
    desk.engine_unusable();
    assert!(!desk.view().held);
    let steps = desk.interrupted(FocusAction::Resume);
    assert!(!has(&steps, Step::QueueResume));
}

// A sleep of the machine.

#[test]
fn a_wake_reloads_what_was_playing_once() {
    let mut desk = playing(LINUX, &[1], 60 * S);
    assert!(desk.view().watch_sleep);
    assert!(desk.wakes().0);
    assert!(desk.sleep_recovery_begins());
    assert!(!desk.sleep_recovery_begins());
    assert!(opened(&desk.sleep_recovery_due()).is_some());
    assert_eq!(desk.view().position_us, 60 * S);
    desk.sleep_recovery_ends();
    // A load is in hand already.
    assert!(!desk.wakes().0);
}

#[test]
fn a_wake_leaves_a_paused_player_alone() {
    let mut desk = playing(LINUX, &[1], 60 * S);
    assert!(desk.sleep_recovery_begins());
    desk.stop();
    assert_eq!(desk.sleep_recovery_due(), []);
    let mut desk = playing(LINUX, &[1], 60 * S);
    desk.pause();
    desk.engine_reports(Processing::Ready, false);
    assert!(!desk.view().watch_sleep);
    assert!(!desk.wakes().0);
}

// When a rule breaks.

#[test]
fn starting_over_stops_and_lets_play_load_again() {
    let mut desk = playing(ANDROID, &[1, 2], 60 * S);
    let recovery = desk.stream_fails(true).unwrap();
    let (generation, _) = desk.moment();
    desk.start_over();
    let steps = desk.take();
    assert!(has(&steps, Step::EnginePause));
    assert_eq!(desk.view().status, Status::Idle);
    // Nothing on its way back is taken for something new.
    assert!(!desk.owns(generation));
    assert_eq!(desk.reconnect_due(recovery.token), []);
    assert!(opened(&desk.play()).is_some());
}

// Races the random runs found.

#[test]
fn a_pause_as_the_song_ends_waits_for_play() {
    let mut desk = playing(ANDROID, &[1, 2], 180 * S);
    desk.pause();
    // The end was already on its way.
    let steps = desk.engine_reports(Processing::Completed, true);
    assert!(!has(&steps, Step::Next));
    assert_eq!(desk.view().status, Status::Paused);
    let steps = desk.play();
    assert!(has(&steps, Step::Finished) && has(&steps, Step::Next));

    // libmpv let go of it instead: what is left is opened by Play.
    let mut desk = playing(LINUX, &[1, 2], 179 * S);
    desk.pause();
    let steps = desk.engine_reports(Processing::Idle, true);
    assert!(!has(&steps, Step::Next));
    assert_eq!(desk.view().status, Status::Paused);
    assert!(opened(&desk.play()).is_some());
}

#[test]
fn a_call_just_after_a_pause_has_nothing_to_resume() {
    let mut desk = playing(ANDROID, &[1], 60 * S);
    desk.pause();
    // The engine has not said it paused.
    desk.interrupted(FocusAction::PauseTransient);
    desk.pause_timer_fires();
    let steps = desk.interrupted(FocusAction::Resume);
    assert!(!has(&steps, Step::QueueResume));
}

#[test]
fn nothing_on_its_way_sounds_once_a_cast_took_over() {
    let mut desk = playing(ANDROID, &[1], 60 * S);
    desk.interrupted(FocusAction::PauseTransient);
    desk.pause_timer_fires();
    desk.interrupted(FocusAction::Resume);
    desk.suspend();
    assert_eq!(desk.resumes(), []);

    let mut desk = playing(ANDROID, &[1], 180 * S);
    desk.set_repeat(RepeatMode::One);
    let steps = desk.engine_reports(Processing::Completed, true);
    let Some(&Step::Replay { source }) = steps.last() else {
        panic!("no replay");
    };
    desk.suspend();
    assert_eq!(desk.replay_landed(source), []);
}

#[test]
fn a_song_paused_at_its_end_moves_on_when_the_call_is_over() {
    let mut desk = desk(LINUX, &[1, 2]);
    let generation = opened(&desk.take_back(180 * S, true)).unwrap();
    let attempt = desk.hand_over(generation);
    desk.opened(attempt);
    desk.duration_known(180 * S);
    desk.interrupted(FocusAction::PauseTransient);
    desk.pause_timer_fires();
    desk.copy_starts(generation, 1, true);
    start(&mut desk, generation);
    desk.interrupted(FocusAction::Resume);
    // libmpv would say it plays, in silence.
    let steps = desk.resumes();
    assert!(has(&steps, Step::Finished) && has(&steps, Step::Next));
}

#[test]
fn a_seek_back_that_lands_after_the_end_plays_from_there() {
    let mut desk = playing(LINUX, &[1], 170 * S);
    let Some(&Step::EngineSeek { generation, .. }) = desk.seek(30 * S).last() else {
        panic!("no seek");
    };
    desk.position_shows(180 * S);
    desk.engine_reports(Processing::Completed, true);
    assert_eq!(desk.view().status, Status::Completed);
    assert!(opened(&desk.seek_landed(generation)).is_some());
    assert_eq!(desk.view().position_us, 30 * S);
}

#[test]
fn a_late_error_does_not_reconnect_a_stopped_player() {
    let mut desk = playing(ANDROID, &[1], 60 * S);
    desk.stop();
    assert_eq!(desk.engine_fails(), []);
}

#[test]
fn the_song_befores_error_is_not_the_opening_songs() {
    let mut desk = playing(ANDROID, &[1, 2], 60 * S);
    queue(&mut desk, &[1, 2], 1);
    let generation = opened(&desk.play_current()).unwrap();
    desk.hand_over(generation);
    // The old source plays on for a moment, then fails.
    desk.engine_reports(Processing::Ready, true);
    assert_eq!(desk.engine_fails(), []);
}

#[test]
fn a_source_lost_while_play_is_pressed_reconnects() {
    let mut desk = playing(ANDROID, &[1], 60 * S);
    desk.pause();
    desk.engine_reports(Processing::Ready, false);
    desk.play();
    assert_eq!(desk.engine_fails(), [Step::ReadError]);
}

#[test]
fn a_source_lost_before_its_start_fails_the_start_on_linux() {
    let mut desk = desk(LINUX, &[1]);
    let generation = opened(&desk.play_current()).unwrap();
    let attempt = desk.hand_over(generation);
    // Every load begins with an idle that means nothing.
    assert_eq!(desk.engine_reports(Processing::Idle, false), []);
    desk.opened(attempt);
    desk.copy_starts(generation, 1, true);
    desk.start_begins(generation);
    assert_eq!(
        desk.engine_reports(Processing::Idle, false),
        [Step::SourceLost]
    );
    assert_eq!(desk.engine_fails(), [Step::FailStart]);
}

#[test]
fn another_source_started_while_stopping_is_not_shown_stopped() {
    let mut desk = desk(ANDROID, &[1]);
    let load = desk.play_current();
    desk.stop();
    desk.load_failed(opened(&load).unwrap(), TEMPORARY);
    desk.engine_stopped();
    desk.stopped(false);
    let load = desk.play();
    fail(&mut desk, &load, FailureKind::UnplayableMedia);
    desk.stop();
    assert!(opened(&desk.try_another_source(true)).is_some());
    desk.engine_stopped();
    assert_eq!(desk.stopped(false), []);
    assert_eq!(desk.view().status, Status::Loading);
}

#[test]
fn a_seek_under_an_error_leaves_the_engine_alone() {
    let mut desk = playing(LINUX, &[1], 60 * S);
    desk.engine_unusable();
    let steps = desk.seek(30 * S);
    assert!(!steps.iter().any(|s| matches!(s, Step::EngineSeek { .. })));
    assert_eq!(desk.view().position_us, 30 * S);
}

#[test]
fn play_pressed_during_a_load_that_was_not_to_play_counts_at_its_end() {
    let mut desk = desk(LINUX, &[1, 2]);
    let generation = opened(&desk.take_back(20 * S, false)).unwrap();
    desk.play();
    let attempt = desk.hand_over(generation);
    desk.opened(attempt);
    desk.duration_known(180 * S);
    desk.copy_starts(generation, 1, true);
    desk.start_begins(generation);
    desk.engine_reports(Processing::Ready, true);
    desk.seek(180 * S);
    assert_eq!(desk.next_aim(generation), Some(180 * S));
    desk.engine_reports(Processing::Completed, true);
    desk.aim_landed(generation);
    let steps = desk.start_settles(generation);
    assert!(has(&steps, Step::Finished) && has(&steps, Step::Next));
}

#[test]
fn a_source_lost_as_it_rewinds_opens_again_and_is_not_over_twice() {
    for (seek, from) in [(None, 0), (Some(90 * S), 90 * S)] {
        let mut desk = playing(LINUX, &[1], 180 * S);
        desk.set_repeat(RepeatMode::One);
        assert!(has(
            &desk.engine_reports(Processing::Completed, true),
            Step::Finished
        ));
        if let Some(to) = seek {
            desk.seek(to);
        }
        let steps = desk.engine_reports(Processing::Idle, false);
        assert!(!has(&steps, Step::Finished));
        assert!(opened(&steps).is_some());
        assert_eq!(desk.view().position_us, from);
    }
}

#[test]
fn another_source_for_the_song_after_a_removed_one_shows_that_song() {
    let mut desk = desk(ANDROID, &[1, 2]);
    let load = desk.play_current();
    fail(&mut desk, &load, FailureKind::UnplayableMedia);
    queue(&mut desk, &[2], 0);
    desk.stop();
    let steps = desk.try_another_source(true);
    assert!(steps
        .iter()
        .any(|s| matches!(s, Step::Show(Form::Fresh, v) if v.status == Status::Loading)));
    desk.engine_stopped();
    assert_eq!(desk.stopped(true), []);
}

#[test]
fn a_source_lost_is_read_by_where_it_was_not_by_what_was_last_shown() {
    let mut desk = playing(LINUX, &[1, 2], 180 * S);
    // The song before's last position was shown late. This one is at its start.
    assert!(desk.position_ticks(S, S));
    assert_eq!(
        desk.engine_reports(Processing::Idle, true),
        [Step::SourceLost]
    );

    let mut desk = playing(LINUX, &[1, 2], 60 * S);
    assert!(desk.position_ticks(180 * S, S));
    assert!(has(
        &desk.engine_reports(Processing::Idle, true),
        Step::Finished
    ));
}

#[test]
fn play_pressed_before_a_loss_paused_the_engine_reads_as_playing() {
    let mut desk = playing(ANDROID, &[1], 60 * S);
    desk.interrupted(FocusAction::PausePermanent);
    assert!(!desk.view().play_when_ready);
    let steps = desk.play();
    assert!(steps
        .iter()
        .any(|s| matches!(s, Step::Show(_, v) if v.play_when_ready)));
}

#[test]
fn play_pressed_while_a_seek_leaves_the_end_plays_from_there() {
    for setup in [ANDROID, LINUX] {
        let mut desk = playing(setup, &[1, 2], 180 * S);
        desk.pause();
        // The end was already on its way.
        desk.engine_reports(Processing::Completed, true);
        assert_eq!(desk.view().status, Status::Paused);
        let Some(&Step::EngineSeek { generation, .. }) = desk.seek(30 * S).last() else {
            panic!("no seek");
        };
        let steps = desk.play();
        assert!(!has(&steps, Step::Finished) && !has(&steps, Step::Next));
        assert!(has(&steps, Step::EnginePlay));
        desk.seek_landed(generation);
        desk.engine_reports(Processing::Ready, true);
        assert_eq!(desk.view().status, Status::Playing);
        assert_eq!(desk.view().position_us, 30 * S);
    }
}

#[test]
fn a_source_out_of_audio_reads_as_buffering_when_it_resumes() {
    // It ran dry on its way to its end, where it opened paused.
    let mut desk = desk(LINUX, &[1]);
    let generation = opened(&desk.take_back(180 * S, true)).unwrap();
    let attempt = desk.hand_over(generation);
    desk.opened(attempt);
    desk.duration_known(180 * S);
    desk.interrupted(FocusAction::PauseTransient);
    desk.pause_timer_fires();
    desk.copy_starts(generation, 1, true);
    desk.engine_reports(Processing::Buffering, true);
    start(&mut desk, generation);
    assert_eq!(desk.view().status, Status::Paused);
    let Some(&Step::EngineSeek { generation, .. }) = desk.seek(30 * S).last() else {
        panic!("no seek");
    };
    desk.seek_landed(generation);
    desk.interrupted(FocusAction::Resume);
    let steps = desk.resumes();
    assert_eq!(desk.view().status, Status::Buffering);
    assert!(has(&steps, Step::ArmWatchdog));
}

#[test]
fn a_resume_whose_turn_comes_after_the_end_starts_nothing() {
    let mut desk = playing(LINUX, &[1], 170 * S);
    desk.interrupted(FocusAction::PauseTransient);
    desk.pause_timer_fires();
    assert!(has(
        &desk.interrupted(FocusAction::Resume),
        Step::QueueResume
    ));
    desk.engine_reports(Processing::Completed, true);
    assert_eq!(desk.view().status, Status::Completed);
    assert_eq!(desk.resumes(), []);
}

#[test]
fn a_song_sent_to_its_end_during_a_call_is_over_when_the_call_is() {
    let mut desk = playing(LINUX, &[1, 2], 60 * S);
    desk.interrupted(FocusAction::PauseTransient);
    desk.pause_timer_fires();
    desk.engine_reports(Processing::Ready, false);
    let Some(&Step::EngineSeek { generation, .. }) = desk.seek(180 * S).last() else {
        panic!("no seek");
    };
    desk.seek_landed(generation);
    desk.interrupted(FocusAction::Resume);
    let steps = desk.resumes();
    assert!(has(&steps, Step::Finished) && has(&steps, Step::Next));
}

#[test]
fn a_pause_before_a_seek_to_the_end_lands_leaves_play_to_finish_it() {
    let mut desk = playing(LINUX, &[1, 2], 60 * S);
    let Some(&Step::EngineSeek { generation, .. }) = desk.seek(180 * S).last() else {
        panic!("no seek");
    };
    desk.pause();
    desk.engine_reports(Processing::Ready, false);
    desk.seek_landed(generation);
    assert!(has(&desk.play(), Step::Finished));
}

#[test]
fn a_seek_that_landed_while_buffering_does_not_hide_the_end() {
    let mut desk = playing(ANDROID, &[1, 2], 60 * S);
    let Some(&Step::EngineSeek { generation, .. }) = desk.seek(30 * S).last() else {
        panic!("no seek");
    };
    desk.engine_reports(Processing::Buffering, true);
    desk.seek_landed(generation);
    desk.engine_reports(Processing::Ready, true);
    desk.position_shows(180 * S);
    desk.pause();
    desk.engine_reports(Processing::Completed, true);
    desk.engine_reports(Processing::Completed, false);
    assert!(has(&desk.play(), Step::Finished));
}

#[test]
fn a_late_buffer_report_leaves_a_finished_song_finished() {
    let mut desk = playing(LINUX, &[1], 180 * S);
    desk.engine_reports(Processing::Completed, true);
    assert_eq!(desk.view().status, Status::Completed);
    desk.engine_reports(Processing::Buffering, false);
    desk.engine_reports(Processing::Ready, false);
    assert_eq!(desk.view().status, Status::Completed);
}

#[test]
fn a_song_that_fades_out_is_finished_and_the_next_one_opens() {
    let mut desk = playing(LINUX, &[1, 2], 175 * S);
    let steps = desk.fades_out();
    assert!(has(&steps, Step::Finished) && has(&steps, Step::Next));
    // The next engine says it has nothing, which is no song that was lost.
    queue(&mut desk, &[1, 2], 1);
    let steps = desk.play_current();
    assert_eq!(desk.engine_reports(Processing::Idle, false), []);
    assert!(!desk.position_ticks(0, S));
    assert!(has(
        &land(&mut desk, opened(&steps).unwrap(), 2),
        Step::EnginePlay
    ));
    desk.engine_reports(Processing::Ready, true);
    assert_eq!(desk.view().status, Status::Playing);
}

#[test]
fn a_song_fades_only_when_another_one_follows() {
    let fades = |tracks: &[TrackId], repeat| {
        let mut desk = playing(LINUX, tracks, 175 * S);
        desk.set_repeat(repeat);
        desk.fades_out()
    };
    assert_eq!(fades(&[1], RepeatMode::Off), []);
    assert_eq!(fades(&[1, 2], RepeatMode::One), []);
    assert!(has(&fades(&[1, 2], RepeatMode::All), Step::Next));
    assert!(has(&fades(&[1], RepeatMode::All), Step::Restart));
}

#[test]
fn a_song_fades_only_while_it_plainly_plays() {
    let mut desk = playing(LINUX, &[1, 2], 175 * S);
    desk.seek(178 * S);
    assert_eq!(desk.fades_out(), [], "a seek is on its way");

    let mut desk = playing(LINUX, &[1, 2], 175 * S);
    desk.pause();
    assert_eq!(desk.fades_out(), [], "paused");

    let mut desk = playing(LINUX, &[1, 2], 175 * S);
    desk.engine_reports(Processing::Buffering, true);
    assert_eq!(desk.fades_out(), [], "out of audio");

    let mut desk = playing(LINUX, &[1, 2], 175 * S);
    desk.suspend();
    assert_eq!(desk.fades_out(), [], "a cast has it");

    let mut desk = playing(LINUX, &[1, 2], 175 * S);
    assert!(!desk.fades_out().is_empty());
    assert_eq!(desk.fades_out(), [], "once");
}

#[test]
fn the_engine_goes_on_to_the_song_it_was_given() {
    let mut desk = playing(LINUX, &[1, 2], 170 * S);
    assert_eq!(desk.next_wanted(169 * S), None, "too early");
    let offer = desk.next_wanted(171 * S).unwrap();
    assert!(desk.next_is_out());
    assert_eq!(desk.next_wanted(172 * S), None, "one at a time");
    assert_eq!(desk.next_offered(offer, true), Offer::Stands);

    // Between the two songs the engine says it is out of audio.
    desk.engine_reports(Processing::Buffering, true);
    let steps = desk.goes_on();
    assert!(has(&steps, Step::Finished) && has(&steps, Step::Next));
    assert!(!has(&steps, Step::TakeNextBack));
    queue(&mut desk, &[1, 2], 1);
    let steps = desk.play_current();
    land(&mut desk, opened(&steps).unwrap(), 2);
    desk.engine_reports(Processing::Ready, true);
    assert_eq!(desk.view().status, Status::Playing);
    assert!(!desk.next_is_out());
}

#[test]
fn the_next_song_is_only_offered_near_the_end_and_when_one_follows() {
    let wanted = |tracks: &[TrackId], repeat, at| {
        let mut desk = playing(LINUX, tracks, 170 * S);
        desk.set_repeat(repeat);
        desk.next_wanted(at).is_some()
    };
    assert!(wanted(&[1, 2], RepeatMode::Off, 175 * S));
    assert!(!wanted(&[1, 2], RepeatMode::Off, 180 * S - 1));
    assert!(!wanted(&[1], RepeatMode::Off, 175 * S));
    assert!(!wanted(&[1, 2], RepeatMode::One, 175 * S));
    assert!(wanted(&[1, 2], RepeatMode::All, 175 * S));
}

#[test]
fn whatever_the_listener_does_takes_the_next_song_back() {
    type Act = fn(&mut Desk) -> Vec<Step>;
    let acts: [(&str, Act); 7] = [
        ("pause", Desk::pause),
        ("seek", |d| d.seek(10 * S)),
        ("stop", Desk::stop),
        ("play something", Desk::play_current),
        ("cast", |d| d.suspend().unwrap()),
        ("another next song", Desk::next_changed),
        ("unplug the headphones", Desk::unplugged),
    ];
    for (what, act) in acts {
        let mut desk = playing(LINUX, &[1, 2], 175 * S);
        let offer = desk.next_wanted(175 * S).unwrap();
        desk.next_offered(offer, true);
        assert!(has(&act(&mut desk), Step::TakeNextBack), "{what}");
        assert!(!desk.next_is_out(), "{what}");
        assert_eq!(desk.goes_on(), [], "{what}");

        // The same while the engine is still being given it.
        let mut desk = playing(LINUX, &[1, 2], 175 * S);
        let offer = desk.next_wanted(175 * S).unwrap();
        assert!(!has(&act(&mut desk), Step::TakeNextBack), "{what}");
        assert_eq!(desk.next_offered(offer, true), Offer::TakeBack, "{what}");
    }
}

#[test]
fn an_offer_the_engine_turns_down_is_not_made_again_for_that_song() {
    let mut desk = playing(LINUX, &[1, 2], 175 * S);
    let offer = desk.next_wanted(175 * S).unwrap();
    assert_eq!(desk.next_offered(offer, false), Offer::Over);
    assert_eq!(desk.next_wanted(176 * S), None);
    // It ends as every song does.
    let steps = desk.engine_reports(Processing::Completed, true);
    assert!(has(&steps, Step::Next));
}

#[test]
fn an_offer_is_taken_back_before_a_later_one_is_made_good() {
    let mut desk = playing(LINUX, &[1, 2, 3], 175 * S);
    let first = desk.next_wanted(175 * S).unwrap();
    desk.next_changed();
    let second = desk.next_wanted(175 * S).unwrap();
    assert_eq!(desk.next_offered(first, true), Offer::TakeBack);
    assert_eq!(desk.next_offered(second, true), Offer::Stands);
}
