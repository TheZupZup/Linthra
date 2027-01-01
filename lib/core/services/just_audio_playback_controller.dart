import 'dart:async';
import 'dart:io' show Platform;
import 'dart:math';

import 'package:audio_session/audio_session.dart';
import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart';

import '../lifecycle/system_sleep_watcher.dart';
import '../models/playback_failure.dart';
import '../models/playback_queue.dart';
import '../models/playback_source.dart';
import '../models/playback_state.dart';
import '../models/repeat_mode.dart';
import '../models/replay_gain.dart';
import '../models/track.dart';
import '../native/api/crossfade.dart' show crossfadeBegins, crossfadeSeconds;
import '../native/api/player_desk.dart' as rust;
import '../sources/audio_cd/audio_cd_playable_uri_resolver.dart';
import 'crossfade.dart';
import 'local_playable_uri_resolver.dart';
import 'local_playback_controller.dart';
import 'playable_uri_resolver.dart';
import 'playback_candidate_source.dart';
import 'playback_controller.dart';
import 'playback_failure_classifier.dart';
import 'playback_recovery_policy.dart';
import 'stability_diagnostics.dart';
import 'stream_interruption.dart';
import 'stream_quality_service.dart';

/// Notified when a track finishes playing (reaches its natural end), so play
/// history can be recorded. Carries only the catalog [Track] - never a resolved
/// or authenticated stream URL.
typedef TrackCompletionCallback = void Function(Track track);

/// What a failed read of an on-device file turned out to be.
enum _LocalReadFailure {
  /// The path is not there any more.
  missing,

  /// The path is there, but the engine couldn't read it. That alone doesn't
  /// say why: damaged bytes, a read the permissions refused, or a drive that
  /// is mounted but failing all look the same.
  unreadable,

  /// A document whose presence can't be checked from here.
  unknown,
}

/// The song given to the engine to go on to by itself.
class _Follower {
  const _Follower(this.copy, this.resolved);

  final Track copy;
  final ResolvedPlayable resolved;
}

/// The engine stopped a source on its own, reported by an engine that says so
/// only with an idle state (see
/// [JustAudioPlaybackController.engineReportsFailureAsIdle]).
///
/// Fixed text that reads as a source error, which is what the engine's own
/// report (lost by just_audio on the way) would have been classified as: a
/// stream that dropped gets the bounded reconnect, and an on-device file is
/// looked at again to say whether it is gone or unreadable.
class _EngineLostSource implements Exception {
  const _EngineLostSource();

  @override
  String toString() => 'Source error: the engine stopped on its own';
}

/// [PlaybackController] backed by `just_audio`.
///
/// This is the only file in the app that knows `just_audio` exists. It adapts
/// the player's separate event streams (state, position, duration) into the
/// single immutable [PlaybackState] the UI renders from. Swapping the engine or
/// wrapping it for background playback later means replacing this class, not
/// the feature code.
///
/// It opens whatever URI a [PlayableUriResolver] returns rather than assuming a
/// local file path, so local files, Android SAF content URIs, and remote
/// (Jellyfin) streams all play through the same path. The default resolver
/// handles only on-device tracks; remote resolution is composed in at the
/// provider layer, keeping this class free of any source-specific knowledge.
///
/// What it knows about playback, and every decision about it, is in the Rust
/// core (native/linthra_core/src/player_desk.rs): which load owns playback,
/// which song the engine really holds, whether a source ended or was lost,
/// what a failure leads to, and what a call or a headset does meanwhile. This
/// class tells [_desk] what happens and carries out the steps it answers with
/// ([_run]). It keeps the engine, the awaits, the timers, the streams, the
/// tracks and the words. A load, a seek or a recovery that comes back from an
/// await names itself to the desk, which answers with nothing when something
/// newer has overtaken it.
class JustAudioPlaybackController implements LocalPlaybackController {
  JustAudioPlaybackController({
    AudioPlayer? player,
    PlayableUriResolver resolver = const LocalPlayableUriResolver(),
    PlaybackCandidateSource candidates = const NoFallbackCandidateSource(),
    PlayableUriResolver? streamingFallbackResolver,
    Random? random,
    TrackCompletionCallback? onTrackCompleted,
    SystemSleepWatcher? sleepWatcher,
    PlaybackRecoveryPolicy? automaticRecovery,
    LocalFilePresence localFilePresence = const IoLocalFilePresence(),
    void Function(StreamEngineReport report)? onStreamReport,
    AudioPlayer Function()? fadePlayer,
  })  : _player = player ?? defaultPlayer(),
        _resolver = resolver,
        _candidates = candidates,
        _streamingFallbackResolver = streamingFallbackResolver,
        _random = random ?? Random(),
        _onTrackCompleted = onTrackCompleted,
        _sleepWatcher = sleepWatcher,
        _automaticRecovery = automaticRecovery,
        _localFilePresence = localFilePresence,
        _onStreamReport = onStreamReport,
        _newFadePlayer = fadePlayer,
        // Own audio focus only for the engine we created. An injected player
        // (tests, or a future custom engine) keeps whatever interruption
        // handling its owner configured, so unit tests never touch the
        // audio_session platform.
        _manageAudioFocus = player == null {
    _wire();
  }

  /// The default engine, tuned for resilient remote streaming. An injected
  /// [player] (tests, or a future custom engine) bypasses this.
  ///
  /// `handleInterruptions: false` deliberately turns *off* just_audio's built-in
  /// audio-focus handling. That handler pauses on a focus loss but then calls
  /// `play()` again on focus *regain* - so after a transient interruption (a
  /// notification, another app briefly taking focus, or the focus churn some
  /// OEMs emit on screen on/off and around battery-saver/Doze) the engine
  /// resumes on its own, underneath the controller and media session. That is
  /// the "music starts/resumes by itself when the screen turns on / when I
  /// switch apps" regression. [_wireAudioFocus] takes over: it pauses on a real
  /// focus loss and *never* auto-resumes - only an explicit user / media-session
  /// play resumes.
  @protected
  static AudioPlayer defaultPlayer() => AudioPlayer(
        audioLoadConfiguration: _streamBuffering,
        handleInterruptions: false,
      );

  /// Buffering tuned for remote streams so a brief network hiccup is absorbed
  /// instead of stalling playback: a generous look-ahead (up to ~2 minutes), a
  /// healthy minimum to resume on after a stall, and a quick initial start.
  /// Applied to the default engine only - an injected player (tests, or a future
  /// custom engine) is left untouched. just_audio exposes ExoPlayer's
  /// `LoadControl` here; there is no lower-level per-request buffer-size knob, so
  /// resilience also comes from the retry/recovery and preload paths.
  static const AudioLoadConfiguration _streamBuffering = AudioLoadConfiguration(
    androidLoadControl: AndroidLoadControl(
      minBufferDuration: Duration(seconds: 30),
      maxBufferDuration: Duration(minutes: 2),
      bufferForPlaybackDuration: Duration(seconds: 2),
      bufferForPlaybackAfterRebufferDuration: Duration(seconds: 5),
      prioritizeTimeOverSizeThresholds: true,
    ),
    darwinLoadControl: DarwinLoadControl(
      automaticallyWaitsToMinimizeStalling: true,
      preferredForwardBufferDuration: Duration(minutes: 1),
    ),
  );

  /// How many listener-driven recovery attempts (Retry, Try another source) one
  /// failing track gets before the error state stops offering them.
  ///
  /// Enough attempts to cover a listener who reconnects a drive or waits out a
  /// blip, few enough that the panel stops promising a recovery that clearly
  /// isn't coming. The budget is per track and is returned in full the moment
  /// anything actually plays.
  static const int maxRecoveryAttemptsPerTrack = 3;

  /// The [SafeEventLog] breadcrumb recorded when playback stopped at the audio
  /// engine rather than at the track. A fixed structural label, like every
  /// other one: it names the shape of the failure, never the error.
  static const String engineUnavailableBreadcrumb = 'engine-unavailable';

  /// How long the engine may take to open a source, or to move one to where
  /// it starts, before it is asked whether audio is still arriving.
  ///
  /// Neither is sure to be answered. An engine that reports a lost source only
  /// as an idle state (see [engineReportsFailureAsIdle]) lets go of a stream
  /// that dropped while opening without ever answering, and any engine waits
  /// as long as a server keeps trickling. One with nothing more to show for
  /// it by then has failed, as a stall of the same length mid-song is a dead
  /// stream ([midStreamBufferingTimeout]).
  static const Duration _engineOpenTimeout = Duration(seconds: 30);

  /// The engine. Another one takes over when a song fades into the next (see
  /// [_fadeOut]).
  AudioPlayer _player;

  /// Makes the second engine a crossfade needs. Null where songs can't fade.
  final AudioPlayer Function()? _newFadePlayer;

  /// The engine that isn't playing, once there has been a fade.
  AudioPlayer? _sparePlayer;

  /// The song that is fading out, while one is.
  Crossfade? _crossfade;

  /// The engine of the last fade being stopped, until it can be used again.
  Future<void>? _releasing;

  /// The length the listener asked for, in seconds. 0 is off.
  int _crossfadeSeconds = 0;

  /// Whether the output takes sound from two engines at once, once asked, and
  /// whether it was asked for the song playing now.
  bool? _outputMixes;
  bool _askedOutput = false;

  /// The position before the last one, to see the song reach its last seconds.
  Duration _lastPosition = Duration.zero;

  /// The load that is opening is the one the song fades into.
  bool _fadingOut = false;

  /// The song the engine has open behind this one, once it does.
  _Follower? _follower;

  /// The one the engine has just gone on to, until its load takes it.
  _Follower? _arrived;

  final PlayableUriResolver _resolver;

  /// Supplies the ordered source candidates for the track being played, so a
  /// failed preferred copy can fall back to another copy of the same song. The
  /// default returns just the track itself (no fallback), so single-source
  /// playback is unchanged.
  final PlaybackCandidateSource _candidates;

  /// An optional resolver used to retry a track via streaming when its
  /// offline-cache file fails to open (reclaimed after the existence check,
  /// corrupt, or an unreadable codec). It resolves *past* the offline cache -
  /// the same router the offline-first resolver falls through to on a miss - so
  /// a cached copy that won't play falls back to the live stream instead of
  /// erroring, even for a single-source track with no sibling copy. Null (the
  /// default, and in tests) keeps the original behavior: a failed load simply
  /// moves to the next candidate.
  final PlayableUriResolver? _streamingFallbackResolver;

  final Random _random;

  /// Notices a system sleep, so a track that was playing across it is reloaded
  /// at the preserved position after the wake: audio devices and tokenized
  /// streams are often dead by then (see [_onSystemWake]). Linux only. Null on
  /// Android, where nothing restarts playback on its own.
  final SystemSleepWatcher? _sleepWatcher;

  /// What [_sleepWatcher] read when the engine's current source was handed to
  /// it, so a wake can tell a source that slept through from one loaded since.
  Duration? _timeAsleepAtHandOver;

  /// Invoked once each time a track reaches its natural end, before the repeat
  /// mode decides what plays next. Null when no listener is wired (tests, or the
  /// default engine). Used to record play history.
  final TrackCompletionCallback? _onTrackCompleted;

  /// What the player does on its own once a track has failed for good: one
  /// more try, then move along the queue, within bounds (see
  /// [PlaybackRecoveryPolicy]). Null keeps every failure on the error panel
  /// until the listener acts, which is how a bare controller behaves; the app
  /// turns it on for both Android and Linux.
  final PlaybackRecoveryPolicy? _automaticRecovery;

  /// Looks at an on-device file again when reading it fails, to tell one that
  /// is gone from one that is there but unreadable (see [_localReadFailure]).
  final LocalFilePresence _localFilePresence;

  /// The URI last handed to the engine, kept only so [_localReadFailure] can
  /// look at an on-device file again. Never logged or shown.
  Uri? _engineUri;

  /// Told how the stream in the engine is doing, whenever that changes. Null
  /// when nobody asked.
  final void Function(StreamEngineReport report)? _onStreamReport;

  /// The `ResolvedPlayable.stream` last handed to the engine, once it has
  /// opened. 0 for anything that isn't a stream to report on.
  int? _engineStream;

  /// Whether this controller owns audio-focus handling for its engine (true only
  /// for the default engine it created; an injected player is left to its owner).
  final bool _manageAudioFocus;

  /// Everything the player knows about playback and decides about it.
  late final rust.PlayerDesk _desk = rust.PlayerDesk(
    idleIsFailure: engineReportsFailureAsIdle,
    silentAtPausedEnd: !engineReportsEndReachedWhilePaused,
    cubicLevel: engineCubesItsVolume,
    listenerRecoveries: maxRecoveryAttemptsPerTrack,
    policy: switch (_automaticRecovery) {
      null => null,
      final PlaybackRecoveryPolicy policy => rust.PdPolicy(
          retryDelayMs: policy.retryDelay.inMilliseconds,
          advanceDelayMs: policy.advanceDelay.inMilliseconds,
          maxAdvanceDelayMs: policy.maxAdvanceDelay.inMilliseconds,
          maxConsecutiveFailures: policy.maxConsecutiveFailures,
        ),
    },
  );

  /// The number each uri goes by in the core, which only ever asks whether
  /// two tracks are the same.
  final Map<String, int> _numbers = <String, int>{};

  int _numberOf(Track track) =>
      _numbers.putIfAbsent(track.uri, () => _numbers.length);

  PlaybackState _state = PlaybackState.idle;

  PlaybackQueue _queueNow = PlaybackQueue.empty;

  /// The queue [_tellWholeQueue] last told the core about.
  PlaybackQueue? _queueTold;

  PlaybackQueue get _queue => _queueNow;

  set _queue(PlaybackQueue queue) {
    _queueNow = queue;
    final Track? current = queue.current;
    _desk.queueIs(
      current: current == null ? null : _numberOf(current),
      hasNext: queue.hasNext,
    );
    _checkFollower();
  }

  /// Tells the core every track in the queue, which it needs only once a track
  /// has failed: what an automatic skip would land on.
  void _tellWholeQueue() {
    if (identical(_queueTold, _queueNow)) return;
    _queueTold = _queueNow;
    _desk.queueHolds(
      tracks: Int32List.fromList(<int>[
        for (final Track track in _queueNow.tracks) _numberOf(track),
      ]),
      at: _queueNow.currentIndex,
    );
  }

  final StreamController<PlaybackState> _states =
      StreamController<PlaybackState>.broadcast();
  final List<StreamSubscription<void>> _subscriptions =
      <StreamSubscription<void>>[];

  /// The ones to [_player].
  final List<StreamSubscription<void>> _engineSubscriptions =
      <StreamSubscription<void>>[];

  /// The audio-session subscriptions, kept so [dispose] can cancel them. Null
  /// until [_wireAudioFocus] attaches (real Android/iOS device only).
  StreamSubscription<AudioInterruptionEvent>? _interruptionSub;
  StreamSubscription<void>? _becomingNoisySub;

  /// The automatic retry or skip waiting to run, with the failure it waits on
  /// and, for a skip, the countdown stamped onto every state meanwhile.
  Timer? _waitTimer;
  ({Track track, PlaybackFailure failure})? _waitingOn;
  PendingAutoSkip? _countdown;

  /// A failure the core keeps until the saved choice is read (see
  /// [setAutomaticSkipEnabled]).
  ({Track track, PlaybackFailure failure})? _keptFailure;

  /// Fires when a mid-stream stall outlasts [midStreamBufferingTimeout],
  /// turning a silent one into a recoverable failure. Null when none is.
  Timer? _bufferingWatchdog;

  /// A transient focus loss waiting out [focusPauseDebounce] before it pauses.
  Timer? _pendingFocusPause;

  /// Ends the foreground hold when it outlives [focusHoldTimeout].
  Timer? _focusHoldExpiry;

  /// Completed with the engine's error when the source a load has opened
  /// fails before that load has started it ([_startSource]). Set for exactly
  /// that stretch, and null otherwise.
  ///
  /// setUrl has answered by then, so it can't report the failure, and on
  /// Android the load may be waiting on a seek that never will be answered: a
  /// seek is answered at the next ready, which a failed source never reaches
  /// (#832).
  Completer<Object>? _startingSourceFailed;

  // Focus events arrive in quick, messy bursts, so every pause, resume and
  // volume they ask of the engine runs through one chain, strictly in order. A
  // transport action also carries the epoch it was queued at: any newer focus
  // decision moves it on, and the older action is skipped. The engine ends up
  // where the *last* decision put it, whatever the timing.
  Future<void> _focusChain = Future<void>.value();
  int _focusEpoch = 0;

  // Shuffle and repeat are session-wide playback modes owned here (not by the
  // engine, which only ever has one source loaded at a time). They persist
  // across track changes and are mirrored onto every emitted state.
  bool _shuffleEnabled = false;
  RepeatMode _repeatMode = RepeatMode.off;

  // Whether ReplayGain volume normalization is applied. Off by default so audio
  // is never altered until the listener opts in. Mirrored onto the engine's
  // volume whenever a track loads (and immediately when toggled).
  bool _normalizeVolume = false;

  /// How far the engine is turned down for an equalizer (see
  /// [setEqualizerHeadroom]).
  double _equalizerHeadroom = 1;

  bool _disposed = false;

  // The latest engine position awaiting a coalesced flush, and the timer that
  // flushes it. The engine's positionStream can fire several times a second
  // (more in bursts during seeking/buffering); emitting a new state for every
  // raw tick floods the unified stream - and the UI, media session, and
  // pre-cache services hanging off it. These coalesce position onto a steady
  // cadence; status/duration/track changes still emit immediately.
  Duration? _pendingPosition;
  Timer? _positionFlush;
  static const Duration _positionFlushInterval = Duration(milliseconds: 250);

  /// Whether the engine reports a source it lost mid-playback only as an idle
  /// state, with nothing on [AudioPlayer.playbackEventStream].
  ///
  /// False for just_audio's own platforms, which raise the failure as an
  /// error there. The Linux engine (media_kit through the vendored
  /// just_audio_media_kit) sets an idle state with an error code that
  /// just_audio does not forward, so an idle no load or stop of ours explains
  /// is the only sign that the stream dropped or the file stopped decoding.
  @protected
  bool get engineReportsFailureAsIdle => false;

  /// Whether the engine reports the end of a source that a seek moved to its
  /// very end while it was paused, once it is asked to play there.
  ///
  /// just_audio's own platforms do (ExoPlayer ends the track). libmpv through
  /// media_kit does not: it reports nothing on such a seek and, asked to play,
  /// says it is playing while it sits at the end, in silence, for good.
  @protected
  bool get engineReportsEndReachedWhilePaused => true;

  /// Whether half the engine's volume is an eighth of the sound rather than
  /// half of it. False for just_audio's own platforms.
  @protected
  bool get engineCubesItsVolume => false;

  /// How long mid-stream buffering may last before it is treated as a dead
  /// stream, so an unreachable server can't leave the UI on "Buffering…" when
  /// the engine never surfaces an error. Tests set this to keep runs fast.
  @visibleForTesting
  Duration midStreamBufferingTimeout = const Duration(seconds: 30);

  /// Delay before the single mid-stream retry, so a brief glitch can clear and
  /// the server isn't hammered on every drop. Zero in tests.
  @visibleForTesting
  Duration streamRetryBackoff = const Duration(milliseconds: 500);

  /// Delay before the reload after a system sleep, so audio devices and the
  /// network have a chance to return after the wake. Zero in tests.
  @visibleForTesting
  Duration suspendResumeBackoff = const Duration(milliseconds: 750);

  /// How much playback after a reconnect gives the spent retry back, so a
  /// later drop on the same track reconnects quickly again. Measured on the
  /// engine's position, so time spent paused, buffering or reconnecting
  /// doesn't count. Half a minute: long enough that a stream failing again is
  /// a new failure rather than the same one coming back.
  @visibleForTesting
  Duration healthyPlaybackBeforeRetryRefill = const Duration(seconds: 30);

  /// How long a transient focus loss must persist before it actually pauses, so
  /// a brief screen-off/Doze focus blip is absorbed without pausing while a real
  /// call / another app's voice session (which holds focus) still pauses.
  /// Settable in tests to keep them fast; never changed in production.
  @visibleForTesting
  Duration focusPauseDebounce = const Duration(milliseconds: 250);

  /// How long the foreground service may be held across a transient-focus pause
  /// before it is demoted anyway.
  ///
  /// Long enough to cover what a transient loss actually is in the field - a
  /// navigation prompt, an assistant, a notification read-out, a short call - so
  /// those still recover in the background without reopening the app. Bounded so
  /// the wake lock it keeps has a worst case, including when the interrupting
  /// app dies without ever handing focus back.
  @visibleForTesting
  Duration focusHoldTimeout = const Duration(minutes: 5);

  /// What [setAutomaticSkipEnabled] last said, or null before it has said
  /// anything.
  @visibleForTesting
  bool? get automaticSkipEnabled => _desk.skipAllowed();

  /// Whether an automatic retry or move is waiting to run.
  @visibleForTesting
  bool get hasPendingAutomaticRecovery => _desk.waiting();

  /// Whether the engine volume is currently attenuated by an active duck - so a
  /// test can assert the duck/restore lifecycle.
  @visibleForTesting
  bool get isDuckedForTesting => _desk.ducked();

  @override
  PlaybackState get state => _state;

  @override
  Stream<PlaybackState> get stateStream => _states.stream;

  void _listenToEngine() {
    _engineSubscriptions.add(_player.playerStateStream.listen(
      (PlayerState state) {
        // What it says of the next song waits until that one is current.
        if (!_wentOn()) handleEngineState(state);
      },
      onError: (Object _, StackTrace __) {
        // Engine errors are recovered via [playbackEventStream] below; swallow
        // any duplicate that the player-state stream may forward so it never
        // becomes an unhandled async error (and so we never act on it twice).
      },
    ));
    _engineSubscriptions.add(_player.positionStream.listen((position) {
      if (_wentOn()) return;
      final bool ours = _desk.positionTicks(
        positionUs: position.inMicroseconds,
        refillAfterUs: healthyPlaybackBeforeRetryRefill.inMicroseconds,
      );
      if (!ours) return;
      if (_watchForFade(position)) return;
      _offerNext(position);
      // Coalesce raw position ticks onto a steady ~4 Hz flush so a high (or
      // bursty) engine tick rate can never flood the state stream with rebuilds.
      _pendingPosition = position;
      _positionFlush ??=
          Timer.periodic(_positionFlushInterval, (_) => _flushPosition());
    }));
    _engineSubscriptions.add(_player.durationStream.listen((duration) {
      if (duration == null || _wentOn()) return;
      _run(_desk.durationKnown(durationUs: duration.inMicroseconds));
    }));
    // A mid-stream failure (network drop, expired token, server gone) surfaces
    // here as a stream error. Recover gracefully rather than dying silently.
    _engineSubscriptions.add(
      _player.playbackEventStream.listen(
        (PlaybackEvent event) {
          if (_wentOn()) {
            _goOn();
            return;
          }
          _noteBuffered(event.bufferedPosition);
          _reportStream(event);
        },
        onError: _onEngineError,
      ),
    );
  }

  void _wire() {
    _listenToEngine();
    final SystemSleepWatcher? sleepWatcher = _sleepWatcher;
    if (sleepWatcher != null) {
      _subscriptions.add(sleepWatcher.wakes.listen(_onSystemWake));
    }
    _wireAudioFocus();
  }

  // --- Carrying out what the core decides ----------------------------------

  /// Carries out [steps] in order. The named arguments are what the core only
  /// knows by its place: the [track] a failure is about, the [failure] itself,
  /// the other [copies] a load is to try, the [copy] being started and its
  /// [source], the [edit] to publish, or the engine's [error].
  ///
  /// Returns what the last step started, to be awaited by whoever's action it
  /// was, or null when nothing is left to wait for.
  Future<void>? _run(
    List<rust.PdStep> steps, {
    Track? track,
    PlaybackFailure? failure,
    List<Track>? copies,
    Track? copy,
    PlaybackSource? source,
    PlaybackState Function(PlaybackState state)? edit,
    Object? error,
  }) {
    ({Track track, PlaybackFailure failure}) failed(rust.PdFailure which) =>
        switch (which) {
          rust.PdFailure.given => (track: track!, failure: failure!),
          rust.PdFailure.pending => _waitingOn!,
          rust.PdFailure.held => _keptFailure!,
        };
    Future<void>? started;
    for (final rust.PdStep step in steps) {
      switch (step.kind) {
        case rust.PdStepKind.showSame:
          _publish(step.view!, _state);
        case rust.PdStepKind.showEdited:
          _publish(step.view!, edit == null ? _state : edit(_state));
        case rust.PdStepKind.showCopy:
          _publish(
            step.view!,
            _state.copyWith(
              currentTrack: copy,
              source: source,
              upNext: _queue.upNext,
              previous: _queue.history,
              hasPrevious: _queue.hasPrevious,
            ),
            // A same-bare-id provider swap leaves every field equal under
            // PlaybackState == (Track == is by bare id), so force the emission
            // - otherwise UI/reporting keep showing the failed provider's copy.
            force: step.flag,
          );
        case rust.PdStepKind.showFresh:
          _publish(step.view!, _freshState(_queue.current));
        case rust.PdStepKind.showStopped:
          _publish(step.view!, _freshState(_state.currentTrack));
        case rust.PdStepKind.showWaiting:
          _publish(step.view!, _freshState(_waitingOn!.track));
        case rust.PdStepKind.showFailed:
          final ({Track track, PlaybackFailure failure}) what =
              failed(step.failure);
          _publish(
            step.view!,
            _freshState(what.track, failure: what.failure),
          );
        case rust.PdStepKind.noteFocus:
          StabilityDiagnostics.audioFocus(step.text!);
        case rust.PdStepKind.noteRecovery:
          StabilityDiagnostics.playbackRecovery(step.text!);
        case rust.PdStepKind.noteError:
          StabilityDiagnostics.playbackError(step.text!);
        case rust.PdStepKind.noteLifecycle:
          StabilityDiagnostics.lifecycle(step.text!);
        case rust.PdStepKind.forgetTick:
          _resetPositionFlush();
        case rust.PdStepKind.armWatchdog:
          _bufferingWatchdog?.cancel();
          _bufferingWatchdog =
              Timer(midStreamBufferingTimeout, _onBufferingTimeout);
        case rust.PdStepKind.cancelWatchdog:
          _bufferingWatchdog?.cancel();
          _bufferingWatchdog = null;
        case rust.PdStepKind.startWait:
          final ({Track track, PlaybackFailure failure}) what =
              failed(step.failure);
          final Duration delay = Duration(milliseconds: step.number);
          _waitingOn = what;
          _countdown = step.flag
              ? PendingAutoSkip(
                  failure: what.failure,
                  skipsAt: DateTime.now().add(delay),
                  countdown: delay,
                )
              : null;
          _waitTimer?.cancel();
          _waitTimer = Timer(delay, _onWaitOver);
        case rust.PdStepKind.cancelWait:
          _waitTimer?.cancel();
          _waitTimer = null;
        case rust.PdStepKind.keepFailure:
          _keptFailure = failed(step.failure);
        case rust.PdStepKind.startPauseTimer:
          _pendingFocusPause = Timer(focusPauseDebounce, () {
            _pendingFocusPause = null;
            _run(_desk.pauseTimerFires());
          });
        case rust.PdStepKind.cancelPauseTimer:
          _pendingFocusPause?.cancel();
          _pendingFocusPause = null;
        case rust.PdStepKind.startHoldTimer:
          _focusHoldExpiry?.cancel();
          _focusHoldExpiry = Timer(focusHoldTimeout, () {
            _focusHoldExpiry = null;
            _run(_desk.holdTimerFires());
          });
        case rust.PdStepKind.cancelHoldTimer:
          _focusHoldExpiry?.cancel();
          _focusHoldExpiry = null;
        case rust.PdStepKind.supersedeFocus:
          _focusEpoch++;
        case rust.PdStepKind.queuePause:
          _endCrossfade();
          _enqueueTransport(_player.pause);
        case rust.PdStepKind.queueResume:
          // Not awaited: play()'s future completes only when playback *ends*,
          // and the chain would hold every later focus action until then.
          _enqueueTransport(() async => unawaited(_run(_desk.resumes())));
        case rust.PdStepKind.queueVolume:
          _enqueueFocusVolume();
        case rust.PdStepKind.open:
          // Whatever else is opened is not what the song was fading into. The
          // load sets the level itself.
          if (!_fadingOut) _endCrossfade(level: false);
          _askedOutput = false;
          started = _load(
            step.generation,
            copies == null ? _queue.current! : track!,
            copies,
          );
        case rust.PdStepKind.moveTo:
          // Entries passed over become history, as a jump within the queue.
          _queue = _queue.movedTo(step.number);
        case rust.PdStepKind.takeCopy:
          _queue = _queue.replaceCurrent(copy!);
        case rust.PdStepKind.enginePlay:
          // play()'s future completes when playback ends, so don't await it.
          unawaited(_player.play());
        case rust.PdStepKind.enginePause:
          unawaited(_player.pause());
        case rust.PdStepKind.engineSeek:
          _endCrossfade();
          started = _seekEngine(step);
        case rust.PdStepKind.replay:
          unawaited(_replay(step));
        case rust.PdStepKind.finished:
          // Still current here, before any advance.
          final Track? finished = _queue.current;
          if (finished != null) _onTrackCompleted?.call(finished);
        case rust.PdStepKind.next:
          started = skipToNext();
        case rust.PdStepKind.restart:
          started = restartQueue();
        case rust.PdStepKind.sourceLost:
          _onEngineError(const _EngineLostSource(), StackTrace.current);
        case rust.PdStepKind.failStart:
          final Completer<Object>? starting = _startingSourceFailed;
          if (starting != null && !starting.isCompleted) {
            starting.complete(error!);
          }
        case rust.PdStepKind.readError:
          _onStreamError(error!);
        case rust.PdStepKind.takeNextBack:
          _follower = null;
          unawaited(_takeBackNext());
      }
    }
    return started;
  }

  /// A new state for [track], with the queue around it.
  PlaybackState _freshState(Track? track, {PlaybackFailure? failure}) =>
      PlaybackState(
        currentTrack: track,
        upNext: _queue.upNext,
        previous: _queue.history,
        hasPrevious: _queue.hasPrevious,
        shuffleEnabled: _shuffleEnabled,
        repeatMode: _repeatMode,
        status: failure == null ? PlaybackStatus.idle : PlaybackStatus.error,
        failure: failure,
      );

  /// Publishes [state] with what the core says it shows. Everything a state
  /// says besides its tracks comes from [view], so no path can publish one
  /// that disagrees with the core.
  void _publish(rust.PdView view, PlaybackState state, {bool force = false}) {
    final PlaybackState next = _withCurrentRecoveries(state.copyWith(
      status: PlaybackStatus.values[view.status.index],
      position: Duration(microseconds: view.positionUs),
      duration: Duration(microseconds: view.durationUs),
    ))
        .withTransientFocusInterruption(view.held)
        .withPlayWhenReady(view.playWhenReady)
        .withVolume(volume: view.volume, muted: view.muted)
        .withAutoSkip(view.countingDown ? _countdown : null);
    if (!force && next == _state) return;
    _state = next;
    if (next.status == PlaybackStatus.playing) _crossfade?.nextPlays();
    _sleepWatcher?.watch(view.watchSleep);
    if (!_states.isClosed) _states.add(next);
  }

  /// [next] with its failure's offered recoveries worked out for the queue as
  /// it is now. The error panel stays up while the listener edits the queue,
  /// so it should offer Skip once there is something to skip to, and stop once
  /// there isn't.
  PlaybackState _withCurrentRecoveries(PlaybackState next) {
    final PlaybackFailure? failure = next.failure;
    final Track? track = next.currentTrack;
    if (failure == null || track == null) return next;
    final PlaybackFailure current = _failureFor(
      track: track,
      message: failure.message,
      reason: failure.reason,
      kind: failure.kind,
      cause: failure.cause,
      acrossSources: failure.acrossSources,
    );
    return current == failure ? next : next.copyWith(failure: current);
  }

  /// Publishes an [edit] to the queue or its modes, which leaves the current
  /// track and its audio alone.
  void _publishEdit(PlaybackState Function(PlaybackState state) edit) {
    if (_desk.countingDown()) _tellWholeQueue();
    _run(_desk.queueEdited(), edit: edit);
  }

  /// Emits the latest coalesced position. When nothing new has arrived since the
  /// last flush (paused/stopped), it stops the timer so it never ticks idly; the
  /// next position event restarts it.
  void _flushPosition() {
    final Duration? position = _pendingPosition;
    _pendingPosition = null;
    if (position == null) {
      _positionFlush?.cancel();
      _positionFlush = null;
      return;
    }
    _run(_desk.positionShows(positionUs: position.inMicroseconds));
  }

  /// Drops any pending position and stops the flush timer, so a stale tick from
  /// the previous source can't flush onto a freshly established state (a new
  /// track loading, stop, or a cast handoff).
  void _resetPositionFlush() {
    _pendingPosition = null;
    _positionFlush?.cancel();
    _positionFlush = null;
  }

  // --- Audio focus ----------------------------------------------------------

  /// Takes over audio-focus handling from just_audio (disabled via
  /// `handleInterruptions: false`) so playback follows the standard Android
  /// audio-focus contract deliberately, rather than just_audio's
  /// resume-after-any-loss behaviour.
  ///
  /// Best-effort and platform-gated: only the engine we created manages focus,
  /// and only on a real Android/iOS device - a test host or desktop has no
  /// audio_session platform, so it stays inert (and unit tests never touch the
  /// platform channel). What a change does is the core's; the
  /// loud-output guard is [_onBecomingNoisy].
  void _wireAudioFocus() {
    if (!_manageAudioFocus) return;
    if (kIsWeb || !(Platform.isAndroid || Platform.isIOS)) return;
    unawaited(_attachAudioSession());
  }

  Future<void> _attachAudioSession() async {
    try {
      final AudioSession session = await AudioSession.instance;
      // `androidWillPauseWhenDucked: true` stops the OS from *silently*
      // auto-ducking (and, on some devices, never restoring) our stream when
      // any other app grabs `AUDIOFOCUS_LOSS_TRANSIENT_CAN_DUCK` - the
      // "another app takes focus and Linthra keeps playing but goes silent"
      // bug. With it set, the duck is delivered to our interruption handler
      // instead, so we own the volume change deterministically and always
      // restore it on regain (see [_onAudioInterruption]).
      await session.configure(
        const AudioSessionConfiguration.music()
            .copyWith(androidWillPauseWhenDucked: true),
      );
      _interruptionSub =
          session.interruptionEventStream.listen(_onAudioInterruption);
      _becomingNoisySub =
          session.becomingNoisyEventStream.listen((_) => _onBecomingNoisy());
    } catch (_) {
      // No audio_session platform here: skip focus management entirely. Playback
      // still works; we simply don't pause on a focus loss on this host.
    }
  }

  /// Reacts to an audio-focus [event] for the on-device engine, following the
  /// standard Android contract - *not* just_audio's resume-after-any-loss: a
  /// transient loss pauses and resumes on the regain if we were playing, a
  /// permanent one stays paused, and a bare regain (or a screen turning on,
  /// which is no focus change at all) never starts playback.
  ///
  /// audio_session maps Android's focus changes onto the event type:
  ///  - begin + `pause`   ← `AUDIOFOCUS_LOSS_TRANSIENT` (a transient loss)
  ///  - begin + `unknown` ← `AUDIOFOCUS_LOSS` (a permanent loss; focus abandoned)
  ///  - begin + `duck`    ← `AUDIOFOCUS_LOSS_TRANSIENT_CAN_DUCK`
  ///  - end   + any       ← `AUDIOFOCUS_GAIN` (focus regained)
  ///
  /// Note: because the session is configured with `androidWillPauseWhenDucked:
  /// true` (see [_attachAudioSession]), a live Android device sends a duckable
  /// loss as a `pause`. The `duck` still comes from iOS.
  void _onAudioInterruption(AudioInterruptionEvent event) => _run(
      _desk.interrupted(begin: event.begin, interruption: event.type.index));

  /// Drives [_onAudioInterruption] from a test (an injected player turns off the
  /// real audio_session wiring), so the duck/restore and pause/resume contract
  /// can be exercised without a platform channel.
  @visibleForTesting
  void onAudioInterruption(AudioInterruptionEvent event) =>
      _onAudioInterruption(event);

  /// Headphones unplugged / the output became the phone speaker: pause for
  /// good, so audio doesn't suddenly blast out loud and never resumes on its
  /// own when they're plugged back in.
  void _onBecomingNoisy() => _run(_desk.unplugged());

  /// Drives [_onBecomingNoisy] from a test (an injected player turns off the
  /// real audio_session wiring).
  @visibleForTesting
  void onBecomingNoisyForTesting() => _onBecomingNoisy();

  /// Queues a transport action for a focus change as the latest one: any older
  /// pause or resume still queued is skipped instead of clobbering it.
  void _enqueueTransport(Future<void> Function() action) {
    final int epoch = ++_focusEpoch;
    _focusChain = _focusChain.then((_) async {
      if (epoch != _focusEpoch) return; // a newer transport superseded this one
      await action();
    }).catchError((Object _) {
      // A transport failure must never break the chain or playback.
    });
  }

  /// Queues the engine volume for the current duck state on the same serialized
  /// chain (so it never overlaps a pause/play). Not epoch-guarded, so a duck
  /// and its restore both apply in order and the last (full volume on recovery)
  /// wins - Linthra can never be left stuck ducked.
  ///
  /// The level is read when the step runs, not when it is queued: a volume
  /// change pushed to the engine in between (the listener's slider, in the
  /// same turn as the duck or its end) would otherwise be written over by the
  /// level from before it, leaving the engine at one level and the state at
  /// another.
  void _enqueueFocusVolume() {
    _focusChain = _focusChain.then((_) async {
      try {
        await _player.setVolume(_engineVolume());
      } catch (_) {
        // A volume failure must never break playback; leave the prior volume.
      }
    }).catchError((Object _) {});
  }

  /// A volume safety-net for when the app returns to the foreground.
  ///
  /// If a duck somehow lingered (e.g. an iOS duck whose unduck was never
  /// delivered), restore full volume so Linthra is never left quietly ducked.
  /// It deliberately does **not** resume playback: screen-on must never
  /// auto-start audio. The reload after a system sleep is not tied to the app
  /// coming back either; it follows the wake itself ([_onSystemWake]).
  @override
  void onAppForegrounded() => _run(_desk.foregrounded());

  // --- A system sleep -------------------------------------------------------

  /// The machine slept while this player was playing, and has woken (#799).
  ///
  /// The audio device was suspended under the engine, and a stream's
  /// connection may have died with the network, so the track is reloaded once
  /// where it was, after a short wait for both to come back. Only a source
  /// that was loaded before the sleep is: a reconnect, an automatic retry or
  /// the listener may have loaded the track again since the wake.
  void _onSystemWake(Duration _) {
    final rust.PdWake wake = _desk.wakes();
    _run(wake.steps);
    if (!wake.reloads) return;
    if (!_sleepWatcher!.sleptSince(_timeAsleepAtHandOver)) return;
    unawaited(_recoverAfterSleep());
  }

  /// Re-resolves (a fresh tokenized URL after a long sleep) and reloads on the
  /// *same* engine - never a second player, so playback cannot duplicate.
  Future<void> _recoverAfterSleep() async {
    if (!_desk.sleepRecoveryBegins()) return;
    try {
      final Duration backoff = suspendResumeBackoff;
      if (backoff > Duration.zero) await Future<void>.delayed(backoff);
      await _run(_desk.sleepRecoveryDue());
    } finally {
      _desk.sleepRecoveryEnds();
    }
  }

  // --- What the engine reports ----------------------------------------------

  /// Passes on how far the stream in the engine has got and is buffered.
  void _reportStream(PlaybackEvent event) {
    final void Function(StreamEngineReport report)? report = _onStreamReport;
    final int? stream = _engineStream;
    if (report == null || stream == null) return;
    report(StreamEngineReport(
      stream: stream,
      position: _player.position,
      buffered: event.bufferedPosition,
      duration: _state.duration,
      playing: _player.playing,
      waiting: event.processingState == ProcessingState.buffering,
    ));
  }

  /// Hands one raw engine [PlayerState] to the core, which says what it means
  /// for the track shown (see `engine_reports` there: a load's own idle, a
  /// report from the song before, a source that ended or was lost). The
  /// [_wire] player-state subscription forwards every event here; it is exposed
  /// for tests so those can be exercised without a platform channel.
  @visibleForTesting
  void handleEngineState(PlayerState playerState) => _run(_desk.engineReports(
        processing: rust.PdProcessing.values[playerState.processingState.index],
        playing: playerState.playing,
      ));

  /// The engine raised an error. The raw [error] (which can carry a tokenized
  /// URL) is never logged or surfaced - only its classification is used.
  void _onEngineError(Object error, StackTrace _) =>
      _run(_desk.engineFails(), error: error);

  /// The source that is playing failed with [error]. A transient drop gets one
  /// bounded retry that re-resolves and reloads at the preserved position; when
  /// that is exhausted, sibling source candidates are tried once at the same
  /// position. An auth/format failure (or an exhausted fallback) shows a
  /// friendly, secret-free message.
  void _onStreamError(Object error) {
    // An engine that has stopped being usable is not a stream that dropped.
    // The bounded reconnect and the walk through sibling copies would both go
    // back through the same engine, so a platform whose engine is a system
    // package gets to say so before any of that starts.
    final PlaybackResolutionException? engineFailure =
        engineUnavailableFrom(error);
    if (engineFailure != null) {
      StabilityDiagnostics.playbackError(engineUnavailableBreadcrumb);
      final Track? track = _queue.current;
      if (track == null) return;
      _run(
        _desk.engineUnusable(),
        track: track,
        failure: _failureFrom(track, engineFailure),
      );
      return;
    }
    unawaited(_recoverStream(_interruptionFor(error)));
  }

  /// The engine has no audio output to play the song through. The core keeps
  /// the song where it is and tries again shortly, a few times.
  @protected
  @visibleForTesting
  void engineLostOutput() {
    final Track? track = _queue.current;
    if (track == null || _disposed) return;
    _run(
      _desk.outputLost(),
      track: track,
      failure: _failureFor(
        track: track,
        message: noOutputMessage,
        reason: PlaybackFailureReason.noAudioOutput,
        kind: PlaybackFailureKind.playbackEngineUnavailable,
        cause: PlaybackFailureCause.audioOutputUnavailable,
      ),
    );
  }

  static const String noOutputMessage =
      'Linthra found no audio output to play through. Check that your sound '
      'server is running and your device is connected, then try again.';

  /// Whether [classified] is the engine failing to read its source (Android's
  /// "Source error" and the I/O failures the classifier files with it) rather
  /// than a decode, auth or unrecognised failure.
  static bool _isSourceError(StreamInterruption classified) =>
      classified.kind == StreamInterruptionKind.networkDropped;

  /// What a failed read of the on-device file the engine holds means.
  ///
  /// The engine's words can't say: Android reports every source exception as
  /// the same "Source error", for a file that is gone (deleted or moved, on an
  /// SD card or USB drive that was taken out, behind a revoked grant) and for
  /// one that is there but damaged or cut short. A filesystem path can be
  /// looked at again, once, now that reading it failed: that settles whether
  /// it is gone, though a path that is still there may be unreadable for a
  /// reason that clears (permissions, a failing drive). A `content://`
  /// document can't be looked at without a platform round trip, so for one
  /// this answers only what is known: it could not be read.
  _LocalReadFailure _localReadFailure() {
    final Uri? uri = _engineUri;
    if (uri == null || !uri.isScheme('file')) return _LocalReadFailure.unknown;
    return _localFilePresence.existsAt(uri.toFilePath())
        ? _LocalReadFailure.unreadable
        : _LocalReadFailure.missing;
  }

  /// Said of an on-device file that is where it should be but couldn't be
  /// read. Fixed text: never a path, a document URI or an engine error.
  static const String _unreadableFileMessage =
      "This file is still there, but Linthra couldn't read it. It may be "
      "damaged, or the drive it's on or its permissions may be getting in the "
      'way.';

  /// Said of an on-device document that couldn't be read when nothing says
  /// why: gone and damaged look the same from here. Fixed text, as above.
  static const String _unreadableDocumentMessage =
      "Linthra couldn't read this file. It may have been moved or deleted, the "
      "drive it lives on may not be connected, or the file may be damaged. If "
      'it moved, rescan your music folders.';

  /// Classifies a mid-playback engine [error] for the source that is loaded.
  ///
  /// Android raises the same "Source error" for a stream that dropped and for
  /// an on-device file it can no longer read, so for an on-device file those
  /// words say nothing about a connection, and "Reconnecting…" and a retry
  /// would point the listener at their Wi-Fi. What the failure is instead
  /// comes from [_localReadFailure]: a path that is gone is the missing file
  /// the resolver reports for a vanished path; anything else is a file that
  /// couldn't be read, worded for what is known, with Retry kept, since
  /// nothing says the bytes themselves are bad. An error that isn't a source
  /// error keeps its own classification. Another copy of the song, if there
  /// is one, is still tried at the same position.
  ///
  /// There is no quick re-open first. It would read "Reconnecting…" for a
  /// file, and a removed card or a deleted document is still gone a second
  /// later. Every other source keeps [classifyEngineError]'s answer.
  ///
  /// A CD track gets that answer with the disc named instead of a connection:
  /// opening it again says whether the disc is still there.
  StreamInterruption _interruptionFor(Object error) {
    final StreamInterruption classified = classifyEngineError(error);
    if (_state.source == PlaybackSource.audioCd && _isSourceError(classified)) {
      return StreamInterruption(
        StreamInterruptionKind.localFileUnavailable,
        AudioCdPlayableUriResolver.unreadable.message,
        retryable: classified.retryable,
        reason: PlaybackFailureReason.discUnreadable,
      );
    }
    if (_state.source != PlaybackSource.localFile ||
        !_isSourceError(classified)) {
      return classified;
    }
    return switch (_localReadFailure()) {
      _LocalReadFailure.missing => const StreamInterruption(
          StreamInterruptionKind.localFileUnavailable,
          LocalPlayableUriResolver.missingFileMessage,
          retryable: false,
          reason: PlaybackFailureReason.fileMissing,
        ),
      _LocalReadFailure.unreadable => const StreamInterruption(
          StreamInterruptionKind.localFileUnavailable,
          _unreadableFileMessage,
          retryable: false,
          reason: PlaybackFailureReason.fileUnreadable,
        ),
      _LocalReadFailure.unknown => const StreamInterruption(
          StreamInterruptionKind.localFileUnavailable,
          _unreadableDocumentMessage,
          retryable: false,
          reason: PlaybackFailureReason.documentUnreadable,
        ),
    };
  }

  /// Recovers a stream that dropped, or that a stall gave away: the quick
  /// reconnect if one is left, otherwise the song's other copies. Does nothing
  /// while another recovery has the failure.
  Future<void> _recoverStream(StreamInterruption interruption) async {
    final Track? track = _queue.current;
    final rust.PdRecovery? recovery =
        _desk.streamFails(retryable: interruption.retryable);
    if (recovery == null || track == null) return;
    StabilityDiagnostics.playbackError(interruption.kind.name);
    try {
      unawaited(_run(recovery.steps));
      if (recovery.reconnects) {
        final Duration backoff = streamRetryBackoff;
        if (backoff > Duration.zero) await Future<void>.delayed(backoff);
        await _run(_desk.reconnectDue(token: recovery.token));
        return;
      }
      await _tryOtherCopies(track, interruption);
    } finally {
      unawaited(_run(_desk.streamRecoveryEnds(token: recovery.token)));
    }
  }

  /// No quick reconnect is left for [track]: tries the source copies after the
  /// one that was playing, or gives up on it when there are none.
  Future<void> _tryOtherCopies(
    Track track,
    StreamInterruption interruption,
  ) async {
    final List<Track> candidates = _candidates.candidatesFor(track);
    final int played =
        candidates.indexWhere((Track copy) => copy.uri == track.uri);
    final List<Track> others =
        played < 0 ? const <Track>[] : candidates.sublist(played + 1);
    _tellWholeQueue();
    final PlaybackFailure failure = _failureFor(
      track: track,
      message: interruption.message,
      kind: playbackFailureKindForInterruption(interruption.kind),
      cause: playbackFailureCauseForInterruption(interruption.kind),
      reason: interruption.reason,
    );
    await _run(
      _desk.streamLost(
        track: _numberOf(track),
        kind: _kindOf(failure),
        others: others.isNotEmpty,
      ),
      track: track,
      failure: failure,
      copies: others,
    );
  }

  /// How far the engine's source was buffered when the core was last told.
  Duration? _buffered;

  /// Tells the core how far the source is buffered, which is what a slow
  /// stream has and a dead one doesn't. The engine says so with every event it
  /// has, most of them about something else.
  void _noteBuffered(Duration buffered) {
    if (buffered == _buffered) return;
    _buffered = buffered;
    _desk.buffers(bufferedUs: buffered.inMicroseconds);
  }

  /// A stall outlasted [midStreamBufferingTimeout]: the server is gone, if the
  /// player is still waiting on it and nothing more has arrived.
  void _onBufferingTimeout() {
    _bufferingWatchdog = null;
    switch (_desk.stallDue()) {
      case rust.PdStall.over:
        return;
      case rust.PdStall.wait:
        _bufferingWatchdog =
            Timer(midStreamBufferingTimeout, _onBufferingTimeout);
        return;
      case rust.PdStall.dead:
        break;
    }
    unawaited(_recoverStream(
      const StreamInterruption(
        StreamInterruptionKind.serverUnreachable,
        "Couldn't reach your music server. Check your connection and try again.",
        reason: PlaybackFailureReason.serverUnreachableCheckConnection,
        retryable: true,
      ),
    ));
  }

  /// Drives [_recoverStream] from a test without a platform engine error.
  @visibleForTesting
  void handleStreamFailureForTesting(StreamInterruption interruption) =>
      unawaited(_recoverStream(interruption));

  /// Like [handleStreamFailureForTesting], but awaits the shared recovery path
  /// so tests can chain failures deterministically after each attempt finishes.
  @visibleForTesting
  Future<void> handleStreamFailureForTestingAsync(
    StreamInterruption interruption,
  ) =>
      _recoverStream(interruption);

  /// Drives [_onBufferingTimeout] from a test without waiting on a timer.
  @visibleForTesting
  void onBufferingTimeoutForTesting() => _onBufferingTimeout();

  /// Seeds [PlaybackState.position] so mid-stream recovery tests can assert the
  /// preserved seek target without driving the engine position stream.
  @visibleForTesting
  void setPositionForTesting(Duration position) =>
      _run(_desk.positionShows(positionUs: position.inMicroseconds));

  /// The wait before an automatic retry or skip is over: it runs, unless
  /// anything else has happened to playback in the meantime.
  void _onWaitOver() {
    _waitTimer = null;
    _tellWholeQueue();
    final rust.PdDue? due = _desk.recoveryDue();
    if (due == null) return;
    unawaited(_untilOver(_run(due.steps))
        .whenComplete(() => _run(_desk.recoveryEnds(token: due.token))));
  }

  static Future<void> _untilOver(Future<void>? work) async => work;

  // --- The queue and the transport ------------------------------------------

  @override
  Future<void> playTrack(Track track) => playTracks(<Track>[track]);

  @override
  Future<void> playTracks(List<Track> tracks, {int startIndex = 0}) async {
    var queue = PlaybackQueue.of(tracks, startIndex: startIndex);
    // Shuffle is a persistent mode: a queue loaded while it's on starts
    // shuffled, with the chosen track kept as the one that plays first.
    if (_shuffleEnabled) queue = queue.shuffled(_random);
    await _playFrom(queue);
  }

  /// Makes [queue] the queue and plays its current track, as something the
  /// listener chose.
  Future<void> _playFrom(PlaybackQueue queue) async {
    _queue = queue;
    await _run(_desk.playCurrent());
  }

  /// Takes [queue], which only adds to the current one. What was playing goes
  /// on; when nothing was, there is nothing to play after or behind, so it
  /// starts rather than sitting there silently ([shuffled] for a set, when
  /// shuffle is on).
  void _addToQueue(PlaybackQueue queue, {bool shuffled = false}) {
    if (_queue.current == null) {
      unawaited(_playFrom(
        shuffled && _shuffleEnabled ? queue.shuffled(_random) : queue,
      ));
      return;
    }
    _queue = queue;
    _publishEdit((state) => state.copyWith(upNext: _queue.upNext));
  }

  @override
  void playNext(Track track) => _addToQueue(_queue.enqueueNext(track));

  @override
  void addToQueue(Track track) => _addToQueue(_queue.appended(track));

  @override
  void playNextAll(List<Track> tracks) {
    if (tracks.isEmpty) return;
    _addToQueue(_queue.enqueueAllNext(tracks), shuffled: true);
  }

  @override
  void addAllToQueue(List<Track> tracks) {
    if (tracks.isEmpty) return;
    _addToQueue(_queue.appendedAll(tracks), shuffled: true);
  }

  @override
  void removeFromQueue(int upNextIndex) {
    final updated = _queue.removeUpNextAt(upNextIndex);
    if (identical(updated, _queue)) return; // out of range: nothing to do
    _queue = updated;
    _publishEdit((state) => state.copyWith(upNext: _queue.upNext));
  }

  @override
  void reorderQueue(int oldIndex, int newIndex) {
    final updated = _queue.reorderUpNext(oldIndex, newIndex);
    if (identical(updated, _queue)) return;
    _queue = updated;
    _publishEdit((state) => state.copyWith(upNext: _queue.upNext));
  }

  @override
  Future<void> playFromQueue(int upNextIndex) async {
    final jumped = _queue.jumpToUpNext(upNextIndex);
    if (identical(jumped, _queue)) return;
    await _playFrom(jumped);
  }

  @override
  Future<void> playFromHistory(int previousIndex) async {
    final jumped = _queue.jumpToHistory(previousIndex);
    if (identical(jumped, _queue)) return;
    await _playFrom(jumped);
  }

  @override
  Future<void> skipToNext() async {
    if (!_queue.hasNext) return;
    await _playFrom(_queue.next());
  }

  @override
  Future<void> skipToPrevious() async {
    if (!_queue.hasPrevious) return;
    await _playFrom(_queue.previous());
  }

  @override
  Future<void> restartQueue() async {
    _queue = _queue.restarted();
    await _run(_desk.playAgain());
  }

  @override
  Future<void> retryCurrentTrack() async => _run(_desk.retry());

  @override
  Future<void> tryAnotherSource() async {
    final Track? track = _queue.current;
    if (_state.status != PlaybackStatus.error || track == null) return;
    // The same ordered candidates the automatic fallback uses, minus the copy
    // that just failed. Each is tried at most once.
    final List<Track> others = _otherCopiesOf(track);
    await _run(
      _desk.tryAnotherSource(otherCopies: others.isNotEmpty),
      track: track,
      copies: others,
    );
  }

  @override
  Future<void> cancelAutomaticSkip() async => _run(_desk.cancelSkip());

  @override
  Future<void> skipPastFailedTrack(Track failed, {Future<void>? after}) async {
    // What playback was when the listener answered. A save that fails, or
    // anything the listener does while it runs, means the move is no longer
    // theirs to make: it would override what they did, or go ahead on a choice
    // that wasn't kept.
    final rust.PdMoment moment = _desk.moment();
    if (after != null) await after;
    _tellWholeQueue();
    await _run(
      _desk.skipPast(failed: _numberOf(failed), moment: moment),
      track: failed,
      failure: _state.failure,
    );
  }

  @override
  void clearQueue() {
    _queue = _queue.cleared();
    // Clearing keeps only the current track, so both the up-next list and the
    // history collapse to empty; the current track's audio is untouched.
    _publishEdit((state) => state.copyWith(
          upNext: _queue.upNext,
          previous: _queue.history,
          hasPrevious: false,
        ));
  }

  @override
  Future<void> removeTracksWhere(bool Function(Track track) test) async {
    final Track? current = _queue.current;
    final PlaybackQueue updated = _queue.removedWhere(test);
    if (identical(updated, _queue)) return;
    _queue = updated;
    if (current == null || !test(current)) {
      // Only what plays before and after it went; the current track's audio
      // is untouched.
      _publishEdit((state) => state.copyWith(
            upNext: _queue.upNext,
            previous: _queue.history,
            hasPrevious: _queue.hasPrevious,
          ));
      return;
    }
    // The current track went too, and nothing of it may play on, be retried
    // or be loaded again: stop it, and land on what is left as a stop leaves
    // a queue, so Play loads it.
    try {
      await _stopEngine();
    } catch (_) {
      // The queue lost it all the same, and what is shown has to say so: the
      // engine's reports are ignored from the stop on, and Play loads what is
      // left. Noted for the diagnostics, by a fixed label only.
      StabilityDiagnostics.playbackError('stop');
    }
    unawaited(_run(_desk.stopped(removed: true)));
  }

  @override
  void setShuffleEnabled(bool enabled) {
    if (enabled == _shuffleEnabled) return;
    _shuffleEnabled = enabled;
    // Reorder in place: the current track keeps playing; only the up-next list
    // (and whether a previous track now exists) changes - no reload.
    _queue = enabled ? _queue.shuffled(_random) : _queue.unshuffled();
    _publishEdit((state) => state.copyWith(
          upNext: _queue.upNext,
          previous: _queue.history,
          hasPrevious: _queue.hasPrevious,
          shuffleEnabled: _shuffleEnabled,
        ));
  }

  @override
  void setRepeatMode(RepeatMode mode) {
    if (mode == _repeatMode) return;
    _takeRepeatMode(mode);
    _publishEdit((state) => state.copyWith(repeatMode: _repeatMode));
  }

  void _takeRepeatMode(RepeatMode mode) {
    _repeatMode = mode;
    _desk.setRepeat(repeat: rust.PdRepeat.values[mode.index]);
    _checkFollower();
  }

  @override
  void setAutomaticSkipEnabled(bool enabled) {
    _tellWholeQueue();
    _run(_desk.allowSkip(allowed: enabled));
  }

  @override
  bool get isSuspended => _desk.suspended();

  @override
  Future<void> suspend() async {
    final List<rust.PdStep>? steps = _desk.suspend();
    if (steps == null) return;
    unawaited(_run(steps));
    // Nor is a sleep while casting this engine's to recover from.
    _sleepWatcher?.watch(false);
    _endCrossfade(level: false);
    // Silence the engine but keep the loaded source and queue intact, so a
    // later resume can pick up the same track instantly when nothing changed.
    await _player.pause();
  }

  @override
  Future<void> resume({Duration at = Duration.zero, bool play = false}) async {
    // The current track may have changed during casting (skips re-cast onto the
    // receiver), so (re)load whatever is current rather than trusting the
    // engine's last-loaded source.
    await _run(_desk.takeBack(atUs: at.inMicroseconds, play: play));
  }

  @override
  Future<void> restoreSession({
    required List<Track> tracks,
    int startIndex = 0,
    Duration position = Duration.zero,
    bool shuffleEnabled = false,
    RepeatMode repeatMode = RepeatMode.off,
    List<Track>? originalOrder,
  }) async {
    if (tracks.isEmpty) return;
    _shuffleEnabled = shuffleEnabled;
    _takeRepeatMode(repeatMode);
    _queue = PlaybackQueue(
      tracks: List<Track>.of(tracks),
      currentIndex: startIndex.clamp(0, tracks.length - 1),
      originalOrder:
          originalOrder == null ? null : List<Track>.of(originalOrder),
    );
    // Crash restore must never surprise-start audio, even if a cast handoff
    // left the engine suspended: it loads paused.
    await _run(_desk.takeBack(atUs: position.inMicroseconds, play: false));
  }

  @override
  Future<void> play() async => _run(_desk.play());

  @override
  Future<void> pause() {
    _run(_desk.pause());
    final Future<void> paused = _player.pause();
    // After it, so the next song isn't heard at its full level on the way.
    _endCrossfade();
    return paused;
  }

  @override
  Future<void> stop() async {
    await _stopEngine();
    unawaited(_run(_desk.stopped(removed: false)));
  }

  /// Everything [stop] does but say so: what is left stopped is up to the
  /// caller.
  Future<void> _stopEngine() async {
    unawaited(_run(_desk.stop()));
    _endCrossfade(level: false);
    try {
      await _player.stop();
    } finally {
      _desk.engineStopped();
    }
  }

  @override
  Future<void> seek(Duration position) async =>
      _run(_desk.seek(toUs: position.inMicroseconds));

  Future<void> _seekEngine(rust.PdStep step) async {
    await _player.seek(Duration(microseconds: step.number));
    await _run(_desk.seekLanded(generation: step.generation));
  }

  /// Plays the current track again from the start without re-resolving its
  /// URI, so repeat-one never re-mints a stream URL or re-hits the cache.
  Future<void> _replay(rust.PdStep step) async {
    await _player.seek(Duration.zero);
    unawaited(_run(_desk.replayLanded(source: step.number)));
  }

  // --- Volume ---------------------------------------------------------------

  @override
  void setVolumeNormalizationEnabled(bool enabled) {
    if (enabled == _normalizeVolume) return;
    _normalizeVolume = enabled;
    // Re-level whatever is loaded so toggling takes effect now, not only on the
    // next track. Best-effort and silent: a volume tweak must never surface as a
    // playback error or interrupt audio.
    unawaited(_applyVolume());
  }

  @override
  void setEqualizerHeadroom(double volume) {
    if (volume == _equalizerHeadroom) return;
    _equalizerHeadroom = volume;
    unawaited(_applyVolume());
  }

  @override
  Stream<int?> get audioSessionIds => _player.androidAudioSessionIdStream;

  @override
  void setVolume(double volume) {
    if (_desk.setVolume(volume: volume)) _publishVolume();
  }

  @override
  void setMuted(bool muted) {
    if (_desk.setMuted(muted: muted)) _publishVolume();
  }

  /// Pushes a volume/mute change to the engine and re-stamps the state so the
  /// UI (and MPRIS) follow immediately.
  void _publishVolume() {
    // Best-effort and silent, like the normalization toggle: a volume tweak must
    // never surface as a playback error or interrupt audio.
    unawaited(_applyVolume());
    _run(_desk.restate());
  }

  /// The engine volume (0.0–1.0) to use for [track] given whether normalization
  /// is on. With it off, or no track loaded, returns 1.0 (full, untouched).
  /// With it on, returns the track's safe ReplayGain multiplier - attenuation
  /// only and clip-safe (see [ReplayGain.linearVolume]).
  @visibleForTesting
  static double volumeFor(Track? track, {required bool normalizeVolume}) {
    if (!normalizeVolume || track == null) return 1.0;
    return track.replayGain.linearVolume();
  }

  /// What the engine should actually be set to right now: the current track's
  /// ReplayGain when normalization is on, times the room an equalizer needs,
  /// times the listener's level (zero while muted), times the duck while
  /// another app holds a duckable focus.
  ///
  /// One definition, read by both the load path and the focus chain, so a duck
  /// landing mid-track and a track loading mid-duck agree on the answer.
  double _engineVolume() => _desk.level(
        gain: volumeFor(_queue.current, normalizeVolume: _normalizeVolume) *
            _equalizerHeadroom *
            (_crossfade?.incoming ?? 1),
      );

  /// Pushes the target volume for the current track onto the engine. A cast
  /// receiver owns its own volume while suspended, so this is a no-op then.
  Future<void> _applyVolume() async {
    if (_desk.suspended()) return;
    final Crossfade? fade = _crossfade;
    if (fade != null) unawaited(_applyOutgoingVolume(fade));
    try {
      await _player.setVolume(_engineVolume());
    } catch (_) {
      // A volume failure must never break playback; leave the prior volume.
    }
  }

  // --- Crossfade ------------------------------------------------------------

  @override
  void setCrossfade(int seconds) {
    _crossfadeSeconds = crossfadeSeconds(wanted: seconds);
    _checkFollower();
  }

  @override
  bool get fadesIntoNext => _outputMixes != false && _fadeLength() != null;

  /// Whether what plays the sound can play two engines at once. One that
  /// can't, such as a sound card opened directly, would leave the next song
  /// without an output.
  @protected
  Future<bool> outputMixes() async => false;

  /// How long the song playing now fades into the one after it, or null when
  /// it doesn't.
  Duration? _fadeLength() {
    if (_crossfadeSeconds == 0 || _newFadePlayer == null) return null;
    final Track? current = _queue.current;
    final Track? next = _trackAfterThis();
    if (current == null || next == null) return null;
    return crossfadeLength(
      _crossfadeSeconds,
      // What the engine says it lasts is what it plays.
      current.copyWith(duration: _state.duration),
      next,
    );
  }

  Track? _trackAfterThis() {
    final List<Track> tracks = _queue.tracks;
    if (_repeatMode == RepeatMode.one) return null;
    if (_queue.hasNext) return tracks[_queue.currentIndex + 1];
    return _repeatMode == RepeatMode.all && tracks.length > 1
        ? tracks.first
        : null;
  }

  /// How long before a fade the output is asked whether it can play it.
  static const Duration _askOutputAhead = Duration(seconds: 2);

  /// Follows the song towards its last seconds, and has it fade out once it
  /// plays into them. True when it does.
  bool _watchForFade(Duration position) {
    final Duration before = _lastPosition;
    _lastPosition = position;
    if (_crossfadeSeconds == 0 || _newFadePlayer == null) return false;
    final Duration duration = _state.duration;
    final Duration left = duration - position;
    if (left > Duration(seconds: _crossfadeSeconds) + _askOutputAhead) {
      return false;
    }
    final Duration? length = _fadeLength();
    if (length == null) return false;
    if (!_askedOutput && left <= length + _askOutputAhead) {
      _askedOutput = true;
      unawaited(_askOutput());
    }
    if (_outputMixes != true ||
        !crossfadeBegins(
          beforeUs: before.inMicroseconds,
          nowUs: position.inMicroseconds,
          durationUs: duration.inMicroseconds,
          lengthUs: length.inMicroseconds,
        )) {
      return false;
    }
    return _fadeOut(length);
  }

  Future<void> _askOutput() async {
    bool mixes;
    try {
      mixes = await outputMixes();
    } catch (_) {
      mixes = false;
    }
    _outputMixes = mixes;
  }

  /// Leaves the song its engine for its last [length], and goes on to the next
  /// one on the other. For everything but the sound, the song is over: this is
  /// what its end does, only earlier.
  bool _fadeOut(Duration length) {
    // A song this short comes after a fade that isn't over yet.
    if (_crossfade != null || _releasing != null) return false;
    final Track? track = _queue.current;
    if (track == null) return false;
    final List<rust.PdStep> steps = _desk.fadesOut();
    if (steps.isEmpty) return false;
    final AudioPlayer outgoing = _player;
    for (final StreamSubscription<void> old in _engineSubscriptions) {
      unawaited(old.cancel());
    }
    _engineSubscriptions.clear();
    _engineStream = null;
    _player = _sparePlayer ?? _newFadePlayer!();
    _sparePlayer = null;
    _lastPosition = Duration.zero;
    _crossfade = Crossfade(
      player: outgoing,
      track: track,
      length: length,
      onLevels: () => unawaited(_applyVolume()),
      onOver: _endCrossfade,
    );
    _listenToEngine();
    _fadingOut = true;
    try {
      unawaited(_run(steps));
    } finally {
      _fadingOut = false;
    }
    return true;
  }

  /// Ends the fade there is, wherever it is: the song that was ending stops,
  /// and the one playing is as loud as it should be, unless something else
  /// sets its [level].
  void _endCrossfade({bool level = true}) {
    final Crossfade? fade = _crossfade;
    if (fade == null) return;
    _crossfade = null;
    fade.close();
    _releasing = _release(fade.player);
    if (level) unawaited(_applyVolume());
  }

  Future<void> _release(AudioPlayer player) async {
    try {
      await player.stop();
      _sparePlayer = player;
    } catch (_) {
      // One that won't stop is not used again.
      unawaited(player.dispose().catchError((Object _) {}));
    } finally {
      _releasing = null;
    }
  }

  Future<void> _applyOutgoingVolume(Crossfade fade) async {
    try {
      await fade.player.setVolume(_desk.level(
        gain: volumeFor(fade.track, normalizeVolume: _normalizeVolume) *
            _equalizerHeadroom *
            fade.outgoing,
      ));
    } catch (_) {
      // As above.
    }
  }

  // --- Going on without a gap -----------------------------------------------

  @override
  bool get opensNextItself => _desk.nextIsOut();

  /// Gives the engine, which plays [current], the song at [next] to go on to
  /// by itself, so no silence comes between them. False when it can't.
  ///
  /// It goes on in the same output, and says so with a
  /// [AudioPlayer.currentIndex] above zero.
  @protected
  Future<bool> engineTakesNext(Uri current, Uri next) async => false;

  /// Takes back what [engineTakesNext] gave it, except the song it plays.
  /// True when that is already the next one.
  @protected
  Future<bool> engineLetsGoOfNext() async => false;

  /// Whether the engine can be given a song to go on to at all.
  @protected
  bool get engineGoesOn => false;

  /// Whether the engine plays the next song while this one is still current.
  bool _wentOn() => _follower != null && (_player.currentIndex ?? 0) > 0;

  /// Offers the engine the next song when the core says it is time.
  void _offerNext(Duration position) {
    if (!engineGoesOn || fadesIntoNext) return;
    final int? offer = _desk.nextWanted(positionUs: position.inMicroseconds);
    if (offer == null) return;
    // One after the other, so the engine never holds two.
    _giving = _giving.then((_) => _giveNext(offer));
  }

  Future<void> _giving = Future<void>.value();

  Future<void> _giveNext(int offer) async {
    final Track? next = _trackAfterThis();
    _Follower? follower;
    try {
      if (next != null) follower = await _giveEngine(next);
    } catch (_) {
      // It is opened as usual once it is its turn.
    }
    switch (_desk.nextOffered(attempt: offer, took: follower != null)) {
      case rust.PdOffer.stands:
        _follower = follower;
        if (_wentOn()) _goOn();
      case rust.PdOffer.takeBack:
        await _takeBackNext();
      case rust.PdOffer.over:
        break;
    }
  }

  Future<_Follower?> _giveEngine(Track next) async {
    final Track? current = _queue.current;
    final Uri? playing = _engineUri;
    if (current == null || playing == null) return null;
    final Track copy = _candidates.candidatesFor(next).first;
    // A part of a file has its own start and end, which the engine only takes
    // when it opens it.
    if (_isPart(current) || _isPart(copy)) return null;
    final ResolvedPlayable resolved = await _resolver.resolve(copy);
    // What came of the offer meanwhile is up to the core, but the engine may
    // hold another song by now.
    if (_engineUri != playing) return null;
    return await engineTakesNext(playing, resolved.uri)
        ? _Follower(copy, resolved)
        : null;
  }

  static bool _isPart(Track track) =>
      track.cueStart != null || track.cueEnd != null;

  /// Tells the core when something else plays next than what the engine was
  /// offered.
  void _checkFollower() {
    if (_arrived != null || !_desk.nextIsOut()) return;
    final Track? next = _trackAfterThis();
    final _Follower? follower = _follower;
    if (follower != null &&
        next != null &&
        !fadesIntoNext &&
        _candidates.candidatesFor(next).first.uri == follower.copy.uri) {
      return;
    }
    _run(_desk.nextChanged());
  }

  Future<void> _takeBackNext() async {
    final int source = _sourceNow;
    try {
      if (!await engineLetsGoOfNext()) return;
    } catch (_) {
      return;
    }
    // Too late: this song is over, and what plays is not what comes next.
    if (source == _sourceNow) _endOfSong();
  }

  /// The engine has gone on to the next song. What this one's end leads to
  /// happens now, and finds that song open already.
  void _goOn() {
    final _Follower follower = _follower!;
    _follower = null;
    // One it couldn't open is opened the usual way, which says why.
    final bool opens = _player.processingState != ProcessingState.idle;
    final List<rust.PdStep> steps =
        opens ? _desk.goesOn() : _desk.nextChanged();
    if (!opens || steps.isEmpty) {
      _run(steps);
      if (opens) {
        unawaited(_takeBackNext());
      } else {
        _endOfSong();
      }
      return;
    }
    _arrived = follower;
    try {
      unawaited(_run(steps));
    } finally {
      _arrived = null;
    }
  }

  /// Waits for the song the engine has gone on to to have opened.
  Future<void> _untilItPlays() async {
    await for (final PlaybackEvent event in _player.playbackEventStream) {
      if (event.processingState == ProcessingState.ready) return;
      if (event.processingState == ProcessingState.idle) break;
    }
    throw const _EngineLostSource();
  }

  /// The engine only reports changes, and going on was none for it.
  void _tellWhatPlays() {
    final Duration? duration = _player.duration;
    if (duration != null) {
      _run(_desk.durationKnown(durationUs: duration.inMicroseconds));
    }
    handleEngineState(_player.playerState);
  }

  void _endOfSong() => handleEngineState(
      PlayerState(_player.playing, ProcessingState.completed));

  /// Counts what the engine was given.
  int _sourceNow = 0;

  // --- Loading --------------------------------------------------------------

  /// Resolves, opens and starts [track] as the load [generation], trying its
  /// copies in deterministic, most-preferred-first order ([copies] when the
  /// caller has them) until one works.
  ///
  /// Resolution (local path / content URI / remote stream) happens through the
  /// [PlayableUriResolver]. A resolution failure carries its own friendly,
  /// secret-free message; a load failure after a successful resolve falls back
  /// to a generic one.
  Future<void> _load(int generation, Track track, List<Track>? copies) async {
    final _Follower? arrived = _arrived;
    final List<Track> candidates = copies ?? _candidates.candidatesFor(track);
    final bool started;
    try {
      started =
          await _startFirstWorking(track, candidates, generation, arrived);
    } on PlaybackResolutionException catch (error) {
      _tellWholeQueue();
      final PlaybackFailure failure = _failureFrom(track, error);
      unawaited(_run(
        _desk.loadFailed(generation: generation, kind: _kindOf(failure)),
        track: track,
        failure: failure,
      ));
      return;
    } catch (_) {
      _desk.loadEnds(generation: generation, started: false);
      rethrow;
    }
    _desk.loadEnds(generation: generation, started: started);
  }

  /// Tries [candidates] in order - **at most once each** - resolving, opening
  /// and starting the first that works. A copy works once it has started: one
  /// that opens and then fails before it starts is moved on from like one that
  /// won't open. Throws a single, safe [PlaybackResolutionException] when every
  /// candidate fails.
  ///
  /// A one-candidate list (the common, single-source case) rethrows that
  /// candidate's own specific failure, so single-source playback errors are
  /// worded exactly as before; only a genuine multi-source all-fail collapses to
  /// the generic "any available source" message.
  ///
  /// A copy the engine has [arrived] at by itself is not resolved or opened
  /// again.
  ///
  /// Returns false instead - without loading anything - when something newer
  /// overtakes [generation] before a resolved candidate reaches the engine, so
  /// a stale rapid-skip can't hand the engine a track the user has already
  /// moved past.
  Future<bool> _startFirstWorking(
    Track track,
    List<Track> candidates,
    int generation,
    _Follower? arrived,
  ) async {
    // One audio engine serves every candidate, so an engine that cannot take a
    // source at all is settled here, before anything is resolved: no network
    // round trip, no second copy of the song, one classified failure.
    final PlaybackResolutionException? unavailable = engineUnavailableFailure();
    if (unavailable != null) {
      StabilityDiagnostics.playbackError(engineUnavailableBreadcrumb);
      throw unavailable;
    }
    final List<PlaybackResolutionException> failures =
        <PlaybackResolutionException>[];
    for (final Track candidate in candidates) {
      final ResolvedPlayable resolved;
      final bool playing = candidate.uri == arrived?.copy.uri;
      try {
        resolved =
            playing ? arrived!.resolved : await _resolver.resolve(candidate);
      } on PlaybackResolutionException catch (error) {
        // A resolver failure carries its own friendly, secret-free message.
        StabilityDiagnostics.playbackError('resolution');
        failures.add(error);
        continue;
      } catch (_) {
        // An unexpected error before we even know the source: stay generic.
        StabilityDiagnostics.playbackError('resolution-unknown');
        failures.add(const PlaybackResolutionException(
          "Couldn't play this track.",
          reason: PlaybackFailureReason.cantPlay,
          kind: PlaybackResolutionErrorKind.streamUnavailable,
        ));
        continue;
      }
      // Checked after the resolve await (which is where the time goes) and
      // before touching the shared engine.
      if (!_desk.owns(generation: generation)) return false;
      final PlaybackResolutionException? failure = await _openAndStart(
          track, candidate, resolved, generation,
          arrived: playing);
      if (failure == null) return true;
      // A cached file that won't open or start (reclaimed after the existence
      // check, corrupt, or an unreadable codec) must not strand a
      // single-source track on an error: re-resolve the same copy past the
      // offline cache and try the live stream once before moving on.
      if (await _startFromStream(track, candidate, resolved, generation)) {
        return true;
      }
      if (!_desk.owns(generation: generation)) return false;
      failures.add(failure);
    }
    if (failures.length == 1) throw failures.first;
    // Every copy failed the same way (all unreachable, none decodable): keep
    // that kind so the error offers the recovery that fits, with wording that
    // doesn't pin it on one provider. Mixed causes stay generic.
    final bool sameKind = failures.isNotEmpty &&
        failures.every((PlaybackResolutionException failure) =>
            failure.kind == failures.first.kind);
    throw PlaybackResolutionException(
      "Couldn't play this track from any available source.",
      reason: PlaybackFailureReason.cantPlayAnySource,
      kind: sameKind
          ? failures.first.kind
          : PlaybackResolutionErrorKind.streamUnavailable,
      acrossSources: true,
    );
  }

  /// Re-resolves [candidate] through the streaming fallback resolver and opens
  /// and starts it, for when its first resolution was an offline-cache file
  /// the engine wouldn't open or start (#832). This is the "a cache failure
  /// falls back to streaming" guarantee - it works even for a single-source
  /// track with no sibling copy, because it re-resolves the *same* track past
  /// the cache.
  ///
  /// False when there is no fallback resolver, the failed load was *not* a
  /// cache hit (a stream that won't open is a real source failure handled by
  /// the normal candidate fallback), something newer overtook [generation], or
  /// the stream itself can't resolve or open. The one failure it does *not*
  /// absorb is an unavailable engine: that is thrown, because it is true of
  /// every source rather than of this one.
  Future<bool> _startFromStream(
    Track track,
    Track candidate,
    ResolvedPlayable failed,
    int generation,
  ) async {
    final PlayableUriResolver? streamResolver = _streamingFallbackResolver;
    if (streamResolver == null ||
        failed.source != PlaybackSource.offlineCache) {
      return false;
    }
    final ResolvedPlayable streamed;
    try {
      streamed = await streamResolver.resolve(candidate);
    } catch (_) {
      // The cached copy failed *and* the stream can't be resolved (offline, or
      // the session/server is down): let the caller record the cache-load
      // failure and try the next candidate.
      return false;
    }
    if (!_desk.owns(generation: generation)) return false;
    return await _openAndStart(track, candidate, streamed, generation) == null;
  }

  /// Hands [resolved] to the engine for [generation] and starts it. Returns
  /// null once it has started, otherwise why it could not be opened or failed
  /// before it started (#832): either way the copy didn't work, and the caller
  /// moves on from it alike.
  ///
  /// An engine that turned out to be unusable only once it was handed bytes
  /// is thrown instead, ending the pass. The streaming fallback and every
  /// remaining candidate go through the same engine, so they would fail
  /// identically, and proving it costs the listener a network round trip and
  /// reads as "this song is broken" rather than "this machine is".
  Future<PlaybackResolutionException?> _openAndStart(
    Track track,
    Track candidate,
    ResolvedPlayable resolved,
    int generation, {
    bool arrived = false,
  }) async {
    final int attempt;
    try {
      // setUrl handles file://, content:// (Android), and https:// URIs alike,
      // so local files, SAF documents, and remote streams share one path. The
      // resolver guarantees this is never a bare `jellyfin:`/`subsonic:` scheme
      // - that is turned into an authenticated stream URL before it gets here.
      _engineUri = resolved.uri;
      _engineStream = null;
      attempt = await _handOver(resolved.uri, generation, candidate,
          arrived: arrived);
      if (_desk.owns(generation: generation)) _engineStream = resolved.stream;
    } catch (error) {
      unawaited(_run(_desk.openFailed(generation: generation)));
      // Resolved (and, for streams, probed) OK but the engine couldn't open
      // it: a start failure. Word it for the source.
      final PlaybackResolutionException failure =
          loadFailureFor(error, resolved.source);
      if (failure.kind ==
          PlaybackResolutionErrorKind.playbackEngineUnavailable) {
        StabilityDiagnostics.playbackError(engineUnavailableBreadcrumb);
        throw failure;
      }
      StabilityDiagnostics.playbackError(loadFailureBreadcrumb(error, failure));
      return failure;
    }
    try {
      await _startCopy(
        track,
        candidate,
        resolved.source,
        generation,
        attempt,
      );
      if (arrived && _desk.owns(generation: generation)) _tellWhatPlays();
      return null;
    } on PlaybackResolutionException catch (failure) {
      if (failure.kind ==
          PlaybackResolutionErrorKind.playbackEngineUnavailable) {
        StabilityDiagnostics.playbackError(engineUnavailableBreadcrumb);
        rethrow;
      }
      return failure;
    }
  }

  /// Hands [uri] to the engine for [generation], as a new source attempt, and
  /// waits for it to open.
  ///
  /// The engine can cut an open short on its own. One handed over while the
  /// engine's first open (at startup, after a stop or a failed open) is still
  /// bringing its native player up goes to that player, and when that first
  /// open fails and the player is let go, this one fails with it: on Android
  /// with just_audio's [PlayerInterruptedException], on Linux with media_kit
  /// refusing the player it let go ([engineCutOpenShort]). That says nothing
  /// about this source, and the engine is free again by then, so it is handed
  /// over once more. An open cut short by the controller itself (a newer
  /// source, a stop, a cast taking over) is left to that.
  ///
  /// Returns the attempt that opened.
  Future<int> _handOver(
    Uri uri,
    int generation,
    Track track, {
    bool arrived = false,
  }) async {
    _sourceNow++;
    _timeAsleepAtHandOver = _sleepWatcher?.timeAsleep();
    _buffered = null;
    int attempt = _desk.handOver(generation: generation);
    if (arrived) {
      await _answered(_untilItPlays(), attempt);
      _desk.opened(attempt: attempt);
      unawaited(engineLetsGoOfNext().catchError((Object _) => false));
      return attempt;
    }
    try {
      await _openInEngine(uri, attempt, track);
    } catch (error) {
      final int? again = engineCutOpenShort(error)
          ? _desk.handOverAgain(generation: generation, attempt: attempt)
          : null;
      if (again == null) rethrow;
      attempt = again;
      _buffered = null;
      await _openInEngine(uri, attempt, track);
    }
    _desk.opened(attempt: attempt);
    return attempt;
  }

  /// Whether [error], from an open, is the engine cutting that open short
  /// rather than the source failing to open (see [_handOver]).
  @protected
  bool engineCutOpenShort(Object error) => error is PlayerInterruptedException;

  /// Hands [uri] to the engine as source [attempt] and waits for it to open.
  ///
  /// The wait is bounded ([_answered]): past it the source is taken as lost.
  /// The engine is paused then, so an open that answers after all can't start
  /// sound under the failure, unless a newer source has gone in since.
  Future<void> _openInEngine(Uri uri, int attempt, Track track) {
    final Duration? start = track.cueStart;
    final Duration? end = track.cueEnd;
    final Future<Duration?> opening;
    if (start != null || end != null) {
      opening = _player.setAudioSource(
        ClippingAudioSource(
          child: AudioSource.uri(uri),
          start: start,
          end: end,
        ),
      );
    } else {
      opening = _player.setUrl(uri.toString());
    }
    return _answered(opening, attempt);
  }

  /// [asked], what the engine was asked about source [attempt], or an
  /// [_EngineLostSource] once it has gone [_engineOpenTimeout] without an
  /// answer or more audio. The core says when that is.
  Future<void> _answered(Future<void> asked, int attempt) {
    final Completer<void> answer = Completer<void>();
    late Timer timer;
    void look() {
      if (_desk.openWaits(attempt: attempt)) {
        timer = Timer(_engineOpenTimeout, look);
        return;
      }
      if (_desk.isLatest(attempt: attempt)) unawaited(_player.pause());
      answer.completeError(const _EngineLostSource());
    }

    timer = Timer(_engineOpenTimeout, look);
    asked.then(
      (_) {
        timer.cancel();
        if (!answer.isCompleted) answer.complete();
      },
      onError: (Object error, StackTrace stackTrace) {
        timer.cancel();
        if (!answer.isCompleted) answer.completeError(error, stackTrace);
      },
    );
    return answer.future;
  }

  /// Starts [copy], the copy of [track] that has just opened for [generation].
  ///
  /// It becomes the queue's current entry first, so the queue, the
  /// mini-player and the "Playing from …" indicator all name the copy that is
  /// starting, not a preferred one that failed. A copy that fails before it
  /// starts puts [track] back, so the next copy tried, or the failure, is about
  /// the song as the queue had it.
  Future<void> _startCopy(
    Track track,
    Track copy,
    PlaybackSource source,
    int generation,
    int attempt,
  ) async {
    final List<rust.PdStep> steps = _desk.copyStarts(
      generation: generation,
      copy: _numberOf(copy),
      // A disc that is ejected or can't be read ends short too, and a cut
      // stream is what tells that from the song's end.
      stream: source == PlaybackSource.streamingDirect ||
          source == PlaybackSource.audioCd,
    );
    // Something newer owns the queue and the engine now.
    if (steps.isEmpty) return;
    unawaited(_run(steps, copy: copy, source: source));
    try {
      await _startSource(generation, source, attempt);
    } on PlaybackResolutionException {
      unawaited(_run(_desk.copyFailed(generation: generation), copy: track));
      rethrow;
    }
  }

  /// The last step of every load, once [generation]'s source is in the engine:
  /// level it (its ReplayGain, the listener's volume), move it to where it
  /// should start (where it stopped, the end of a cast, or wherever the
  /// listener sought meanwhile), and start it if they still want sound.
  ///
  /// Throws a [PlaybackResolutionException], as a failed open does, when the
  /// source fails before it could be started (see [_startingSourceFailed]).
  /// [source] is what kind of source it is, to word that failure. The next
  /// copy of the song then starts where this one was going.
  Future<void> _startSource(
    int generation,
    PlaybackSource source,
    int attempt,
  ) async {
    final Completer<Object> failed = _startingSourceFailed = Completer();
    final int start = _desk.startBegins(generation: generation);
    bool failedToStart = false;
    try {
      await _applyVolume();
      // One pass, and another for each seek that arrives during one.
      for (rust.PdAim? aim;
          (aim = _desk.nextAim(generation: generation)) != null;) {
        await Future.any<void>(<Future<void>>[
          _answered(
            _player.seek(Duration(microseconds: aim!.positionUs)),
            attempt,
          ).catchError(
            (Object error) {
              if (!failed.isCompleted) failed.complete(error);
            },
            test: (Object error) => error is _EngineLostSource,
          ),
          failed.future,
        ]);
        if (failed.isCompleted) break;
        _desk.aimLanded(generation: generation);
      }
      if (failed.isCompleted) {
        final Object error = await failed.future;
        unawaited(_run(_desk.startFailed(generation: generation)));
        final PlaybackResolutionException failure =
            loadFailureFor(error, source);
        StabilityDiagnostics.playbackError(
            loadFailureBreadcrumb(error, failure));
        failedToStart = true;
        throw failure;
      }
    } finally {
      if (identical(_startingSourceFailed, failed)) {
        _startingSourceFailed = null;
      }
      _desk.startEnds(
        id: start,
        generation: generation,
        failed: failedToStart,
      );
    }
    unawaited(_run(_desk.startSettles(generation: generation)));
  }

  /// Whether the audio engine can take a source at all, checked before one is
  /// resolved for it.
  ///
  /// Null means yes, and that is the answer on every platform that ships its
  /// engine inside the app: the engine is there because the app is. A platform
  /// whose engine is a system package can override this to answer with the
  /// failure to record instead (Linux, where libmpv is installed by the
  /// distribution and can be absent, broken or incompatible). Keeping the
  /// check here rather than in each play method means every path that loads a
  /// track (play, restore, retry, the automatic fallback) is covered by one
  /// hook.
  @protected
  PlaybackResolutionException? engineUnavailableFailure() => null;

  /// Whether [error] says the *engine* has become unusable rather than this
  /// stream or these bytes, or null when it says no such thing.
  ///
  /// The companion to [engineUnavailableFailure] for errors that arrive with
  /// something to read: a failed load, and an error the engine raises
  /// mid-playback. Null on every platform that ships its engine in the app,
  /// so nothing here changes for them; a platform whose engine is a system
  /// package overrides it and every path into the engine gets the same
  /// verdict.
  @protected
  PlaybackResolutionException? engineUnavailableFrom(Object error) => null;

  /// The failure to record when the engine cannot open an already-resolved
  /// source.
  ///
  /// The engine's raw [error] is *classified*, never echoed (it can carry the
  /// tokenized stream URL), and only to answer one question: were these bytes
  /// undecodable, or did the source stop answering? They take different
  /// recoveries (another copy of the song vs. trying again), so the error UI
  /// needs them apart. For an on-device file, a source that won't open is
  /// told apart further by [_localReadFailure] (see below). For any other
  /// source, anything the classifier can't place keeps the previous wording
  /// and kind.
  ///
  /// Overridable for the same reason [engineUnavailableFailure] exists: a
  /// native runtime that loads but is the wrong one fails here, at the first
  /// source, rather than at registration, and that is a verdict on the engine
  /// rather than on the track.
  @protected
  PlaybackResolutionException loadFailureFor(
    Object error,
    PlaybackSource source,
  ) {
    if (classifyEngineError(error).kind ==
        StreamInterruptionKind.formatUnsupported) {
      return const PlaybackResolutionException(
        "This track's format isn't supported on this device.",
        reason: PlaybackFailureReason.formatUnsupported,
        kind: PlaybackResolutionErrorKind.mediaUnsupported,
      );
    }
    // An on-device file the engine could not open. Android says "Source error"
    // for a document that was deleted or moved, sits on a card or drive that
    // was taken out, or lost its grant, and those documents aren't probed
    // before the load (see [LocalPlayableUriResolver]), so this is where a
    // missing one shows up. It says the same for a file that is there but
    // can't be read, so [_localReadFailure] decides what can be said: missing
    // only when the path is gone, otherwise a file that couldn't be read,
    // still worth a Retry. Neither is a stream that couldn't start. A load cut
    // short by a newer one says nothing about the file, so it keeps the
    // generic failure.
    if (source == PlaybackSource.localFile &&
        error is! PlayerInterruptedException &&
        _isSourceError(classifyEngineError(error))) {
      return switch (_localReadFailure()) {
        _LocalReadFailure.missing => LocalPlayableUriResolver.missingFile,
        _LocalReadFailure.unreadable => const PlaybackResolutionException(
            _unreadableFileMessage,
            reason: PlaybackFailureReason.fileUnreadable,
            kind: PlaybackResolutionErrorKind.localFileMissing,
          ),
        _LocalReadFailure.unknown => const PlaybackResolutionException(
            _unreadableDocumentMessage,
            reason: PlaybackFailureReason.documentUnreadable,
            kind: PlaybackResolutionErrorKind.localFileMissing,
          ),
      };
    }
    if (source == PlaybackSource.audioCd &&
        error is! PlayerInterruptedException) {
      return AudioCdPlayableUriResolver.unreadable;
    }
    return PlaybackResolutionException(
      _loadErrorFor(source),
      reason: source == PlaybackSource.streamingDirect
          ? PlaybackFailureReason.cantStream
          : PlaybackFailureReason.cantPlay,
      kind: PlaybackResolutionErrorKind.streamUnavailable,
    );
  }

  /// The diagnostics breadcrumb for an engine load failure.
  ///
  /// `load` for an ordinary failure to open a source. For audio this device
  /// cannot decode it is `unsupported-format`, plus the sample MIME type the
  /// engine named (`unsupported-format:audio/flac`), so a report like #674 says
  /// what could not be decoded instead of a bare "load" (or, before the engine
  /// reported it at all, nothing).
  ///
  /// The MIME type is the only engine-supplied text that can reach a report,
  /// and only when it is shaped like one: never a message, path or URL.
  @visibleForTesting
  static String loadFailureBreadcrumb(
    Object error,
    PlaybackResolutionException failure,
  ) {
    if (failure.kind != PlaybackResolutionErrorKind.mediaUnsupported) {
      return 'load';
    }
    final Object? mimeType =
        error is PlayerException ? error.details['mimeType'] : null;
    if (mimeType is String && _safeMimeType.hasMatch(mimeType)) {
      return 'unsupported-format:$mimeType';
    }
    return 'unsupported-format';
  }

  static final RegExp _safeMimeType =
      RegExp(r'^[a-z0-9][a-z0-9.+-]{0,31}/[a-z0-9][a-z0-9.+-]{0,63}$');

  /// The generic message for an engine load failure *after* a successful
  /// resolve, worded for the resolved [source] (a direct stream "couldn't
  /// stream", an on-device/cached file "couldn't play").
  static String _loadErrorFor(PlaybackSource source) =>
      source == PlaybackSource.streamingDirect
          ? "Couldn't stream this track."
          : "Couldn't play this track.";

  // --- What a failure says --------------------------------------------------

  /// The user-facing failure for a resolution/load [error] on [track].
  PlaybackFailure _failureFrom(
          Track track, PlaybackResolutionException error) =>
      _failureFor(
        track: track,
        message: error.message,
        reason: error.reason,
        kind: playbackFailureKindForResolution(error.kind),
        cause: playbackFailureCauseForResolution(error.kind),
        acrossSources: error.acrossSources,
      );

  /// Builds the failure the error UI renders: the classified [kind], its
  /// friendly [message], and the recoveries that are actually valid *now*.
  ///
  /// Those are decided by the core rather than in the UI because it knows what
  /// failed, whether the bounded attempt budget still has room and what is left
  /// in the queue. A track with no sibling copy never offers "another source"; a
  /// last-in-queue track never offers Skip; a spent budget offers neither Retry
  /// nor another source, which is what keeps the panel from becoming a loop.
  PlaybackFailure _failureFor({
    required Track track,
    required String message,
    required PlaybackFailureKind kind,
    PlaybackFailureCause? cause,
    PlaybackFailureReason? reason,
    bool acrossSources = false,
  }) {
    _tellWholeQueue();
    final rust.PdOffers offers = _desk.offers(
      track: _numberOf(track),
      kind: rust.PdFailureKind.values[kind.index],
      otherCopies: _otherCopiesOf(track).isNotEmpty,
    );
    return PlaybackFailure(
      kind: kind,
      message: message,
      reason: reason,
      cause: cause,
      acrossSources: acrossSources,
      canRetry: offers.retry,
      canTryAnotherSource: offers.anotherSource,
      canSkip: offers.skip,
      canAutoSkip: offers.autoSkip,
    );
  }

  static rust.PdFailureKind _kindOf(PlaybackFailure failure) =>
      rust.PdFailureKind.values[failure.kind.index];

  /// The other provider copies of [track]'s song, most-preferred first and
  /// without the copy that is loaded (and failing) right now. Empty for the
  /// everyday single-source track.
  List<Track> _otherCopiesOf(Track track) => <Track>[
        for (final Track candidate in _candidates.candidatesFor(track))
          if (candidate.uri != track.uri) candidate,
      ];

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    unawaited(_run(_desk.shutDown()));
    await _interruptionSub?.cancel();
    await _becomingNoisySub?.cancel();
    for (final subscription in _subscriptions) {
      await subscription.cancel();
    }
    for (final subscription in _engineSubscriptions) {
      await subscription.cancel();
    }
    await _sleepWatcher?.dispose();
    await _states.close();
    _endCrossfade(level: false);
    await _releasing;
    await _sparePlayer?.dispose();
    await _player.dispose();
  }
}
