import 'dart:async';
import 'dart:math';

import 'package:linthra/core/models/playback_queue.dart';
import 'package:linthra/core/models/playback_state.dart';
import 'package:linthra/core/models/repeat_mode.dart';
import 'package:linthra/core/models/track.dart';
import 'package:linthra/core/services/local_playback_controller.dart';

/// In-memory [LocalPlaybackController] for widget/provider tests.
///
/// Records the calls it receives, maintains a real [PlaybackQueue] so queue
/// flows behave like the production controller, and lets a test push arbitrary
/// [PlaybackState]s - all without `just_audio` or any platform plugin. It also
/// honours [suspend]/[resume] so it can stand in as the local engine behind an
/// [ActivePlaybackController] in cast-routing tests: while suspended, queue
/// changes update the current track without "playing" locally.
class FakePlaybackController implements LocalPlaybackController {
  FakePlaybackController({
    PlaybackState initial = PlaybackState.idle,
    this.onTrackCompleted,
  }) : _state = initial;

  /// Mirrors the production controller's completion callback: invoked with the
  /// finished track when [completeCurrent] runs, so play-history wiring can be
  /// exercised without `just_audio`.
  final void Function(Track track)? onTrackCompleted;

  final StreamController<PlaybackState> _states =
      StreamController<PlaybackState>.broadcast();
  PlaybackState _state;
  PlaybackQueue _queue = PlaybackQueue.empty;
  bool _shuffleEnabled = false;
  RepeatMode _repeatMode = RepeatMode.off;
  bool _suspended = false;

  /// Seeded so shuffle is deterministic across test runs.
  final Random _random = Random(1);

  final List<Track> playedTracks = <Track>[];
  int playCount = 0;
  int pauseCount = 0;
  int stopCount = 0;
  int skipCount = 0;
  int previousCount = 0;
  int clearCount = 0;
  int suspendCount = 0;
  int resumeCount = 0;
  int restartQueueCount = 0;
  Duration? lastResumeAt;
  bool? lastResumePlay;
  bool disposed = false;
  final List<Duration> seeks = <Duration>[];

  /// Pushes [next] to listeners and updates the synchronous [state], stamping
  /// the current volume/mute onto it exactly as the real controller does.
  void emit(PlaybackState next) {
    emitCount++;
    _state = next.withVolume(volume: _volume, muted: _muted);
    _states.add(_state);
  }

  /// How many states this controller has published. A queue action that touches
  /// the queue once publishes once, so a test can tell one batched change from
  /// a loop of single ones.
  int emitCount = 0;

  @override
  PlaybackState get state => _state;

  @override
  Stream<PlaybackState> get stateStream => _states.stream;

  @override
  Future<void> playTrack(Track track) => playTracks(<Track>[track]);

  @override
  Future<void> playTracks(List<Track> tracks, {int startIndex = 0}) async {
    var queue = PlaybackQueue.of(tracks, startIndex: startIndex);
    if (_shuffleEnabled) queue = queue.shuffled(_random);
    _queue = queue;
    _playCurrent();
  }

  /// Every call the single-track and batched queue actions received, in order,
  /// so a test can assert that one listener action reached the controller
  /// exactly once and carried the whole collection in its intended order.
  final List<Track> playNextCalls = <Track>[];
  final List<Track> addToQueueCalls = <Track>[];
  final List<List<Track>> playNextAllCalls = <List<Track>>[];
  final List<List<Track>> addAllToQueueCalls = <List<Track>>[];

  @override
  void playNext(Track track) {
    playNextCalls.add(track);
    final bool wasEmpty = _queue.current == null;
    _queue = _queue.enqueueNext(track);
    if (wasEmpty) {
      _playCurrent();
      return;
    }
    emit(_state.copyWith(upNext: _queue.upNext));
  }

  @override
  void addToQueue(Track track) {
    addToQueueCalls.add(track);
    final bool wasEmpty = _queue.current == null;
    _queue = _queue.appended(track);
    if (wasEmpty) {
      _playCurrent();
      return;
    }
    emit(_state.copyWith(upNext: _queue.upNext));
  }

  @override
  void playNextAll(List<Track> tracks) {
    playNextAllCalls.add(List<Track>.of(tracks));
    if (tracks.isEmpty) return;
    final bool wasEmpty = _queue.current == null;
    _queue = _queue.enqueueAllNext(tracks);
    if (wasEmpty) {
      _playCurrent();
      return;
    }
    emit(_state.copyWith(upNext: _queue.upNext));
  }

  @override
  void addAllToQueue(List<Track> tracks) {
    addAllToQueueCalls.add(List<Track>.of(tracks));
    if (tracks.isEmpty) return;
    final bool wasEmpty = _queue.current == null;
    _queue = _queue.appendedAll(tracks);
    if (wasEmpty) {
      _playCurrent();
      return;
    }
    emit(_state.copyWith(upNext: _queue.upNext));
  }

  @override
  void removeFromQueue(int upNextIndex) {
    final updated = _queue.removeUpNextAt(upNextIndex);
    if (identical(updated, _queue)) return;
    _queue = updated;
    emit(_state.copyWith(upNext: _queue.upNext));
  }

  @override
  void reorderQueue(int oldIndex, int newIndex) {
    final updated = _queue.reorderUpNext(oldIndex, newIndex);
    if (identical(updated, _queue)) return;
    _queue = updated;
    emit(_state.copyWith(upNext: _queue.upNext));
  }

  @override
  Future<void> playFromQueue(int upNextIndex) async {
    final jumped = _queue.jumpToUpNext(upNextIndex);
    if (identical(jumped, _queue)) return;
    _queue = jumped;
    _playCurrent();
  }

  @override
  Future<void> playFromHistory(int previousIndex) async {
    final jumped = _queue.jumpToHistory(previousIndex);
    if (identical(jumped, _queue)) return;
    _queue = jumped;
    _playCurrent();
  }

  @override
  Future<void> skipToNext() async {
    skipCount++;
    if (!_queue.hasNext) return;
    _queue = _queue.next();
    _playCurrent();
  }

  @override
  Future<void> skipToPrevious() async {
    previousCount++;
    if (!_queue.hasPrevious) return;
    _queue = _queue.previous();
    _playCurrent();
  }

  /// How many times each listener-driven recovery was asked for, so widget
  /// tests can assert that a button reached the shared controller, and reached
  /// it exactly once.
  int retryCount = 0;
  int anotherSourceCount = 0;

  /// What [tryAnotherSource] should publish when it runs. Null (the default)
  /// records the call and changes nothing, which is what a test asserting "the
  /// button reached the controller" wants; a state here plays out a switch that
  /// worked, or one that failed again.
  PlaybackState? anotherSourceResult;

  @override
  Future<void> retryCurrentTrack() async {
    retryCount++;
  }

  /// How many times [cancelAutomaticSkip] was called.
  int cancelAutoSkipCount = 0;

  @override
  Future<void> cancelAutomaticSkip() async {
    cancelAutoSkipCount++;
  }

  /// The tracks [skipPastFailedTrack] moved past, in order: recorded once
  /// what it was told to wait for has succeeded, as the real one moves.
  final List<Track> skippedPastFailed = <Track>[];

  @override
  Future<void> skipPastFailedTrack(Track failed, {Future<void>? after}) async {
    await after;
    skippedPastFailed.add(failed);
  }

  /// The last value [setAutomaticSkipEnabled] was given, or null if never.
  bool? automaticSkipEnabled;

  @override
  void setAutomaticSkipEnabled(bool enabled) => automaticSkipEnabled = enabled;

  @override
  Future<void> tryAnotherSource() async {
    anotherSourceCount++;
    final PlaybackState? result = anotherSourceResult;
    if (result != null) emit(result);
  }

  @override
  void clearQueue() {
    clearCount++;
    _queue = _queue.cleared();
    emit(_state.copyWith(
      upNext: _queue.upNext,
      previous: _queue.history,
      hasPrevious: false,
    ));
  }

  /// How many times [removeTracksWhere] took something out.
  int removeTracksCount = 0;

  @override
  Future<void> removeTracksWhere(bool Function(Track track) test) async {
    final Track? current = _queue.current;
    final PlaybackQueue updated = _queue.removedWhere(test);
    if (identical(updated, _queue)) return;
    removeTracksCount++;
    _queue = updated;
    if (current != null && test(current)) {
      // Like the real engine: the current track's audio goes too, and what
      // is left is stopped.
      emit(PlaybackState(
        currentTrack: _queue.current,
        upNext: _queue.upNext,
        previous: _queue.history,
        hasPrevious: _queue.hasPrevious,
        shuffleEnabled: _shuffleEnabled,
        repeatMode: _repeatMode,
      ));
      return;
    }
    emit(_state.copyWith(
      upNext: _queue.upNext,
      previous: _queue.history,
      hasPrevious: _queue.hasPrevious,
    ));
  }

  @override
  void setShuffleEnabled(bool enabled) {
    if (enabled == _shuffleEnabled) return;
    _shuffleEnabled = enabled;
    _queue = enabled ? _queue.shuffled(_random) : _queue.unshuffled();
    emit(_state.copyWith(
      upNext: _queue.upNext,
      hasPrevious: _queue.hasPrevious,
      shuffleEnabled: _shuffleEnabled,
    ));
  }

  @override
  void setRepeatMode(RepeatMode mode) {
    if (mode == _repeatMode) return;
    _repeatMode = mode;
    emit(_state.copyWith(repeatMode: _repeatMode));
  }

  /// The last value passed to [setVolumeNormalizationEnabled], so wiring tests
  /// can assert the preference reaches the engine. Null until first set.
  bool? normalizeVolumeEnabled;

  @override
  void setVolumeNormalizationEnabled(bool enabled) {
    normalizeVolumeEnabled = enabled;
  }

  @override
  void setEqualizerHeadroom(double volume) {}

  @override
  void setCrossfade(int seconds) {}

  @override
  bool get fadesIntoNext => false;

  @override
  bool get opensNextItself => false;

  @override
  Stream<int?> get audioSessionIds => const Stream<int?>.empty();

  /// How many times the foreground audio-focus safety restore was invoked, so
  /// cast-routing tests can assert it runs only off the cast path.
  int foregroundedCount = 0;

  @override
  void onAppForegrounded() {
    foregroundedCount++;
  }

  int restoreSessionCount = 0;
  Duration? lastRestorePosition;
  bool? lastRestoreAutoplay;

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
    restoreSessionCount++;
    lastRestorePosition = position;
    lastRestoreAutoplay = false;
    _suspended = false;
    _shuffleEnabled = shuffleEnabled;
    _repeatMode = repeatMode;
    final int index = startIndex.clamp(0, tracks.length - 1);
    _queue = PlaybackQueue(
      tracks: List<Track>.of(tracks),
      currentIndex: index,
      originalOrder:
          originalOrder == null ? null : List<Track>.of(originalOrder),
    );
    // Mirror production: load the current track paused at [position], never
    // autoplay after a crash restore.
    playedTracks.add(_queue.current!);
    emit(PlaybackState(
      status: PlaybackStatus.paused,
      currentTrack: _queue.current,
      upNext: _queue.upNext,
      previous: _queue.history,
      hasPrevious: _queue.hasPrevious,
      position: position,
      duration: _queue.current?.duration ?? Duration.zero,
      shuffleEnabled: _shuffleEnabled,
      repeatMode: _repeatMode,
    ));
  }

  /// Test seam mirroring the production controller's completion handling: drives
  /// what plays when the current track finishes, honouring the repeat mode.
  void completeCurrent() {
    // The finished track is still current here, before any advance - matching
    // JustAudioPlaybackController._onCompleted.
    final Track? finished = _queue.current;
    if (finished != null) onTrackCompleted?.call(finished);
    switch (_repeatMode) {
      case RepeatMode.one:
        _playCurrent();
      case RepeatMode.all:
        _queue = _queue.hasNext ? _queue.next() : _queue.restarted();
        _playCurrent();
      case RepeatMode.off:
        if (_queue.hasNext) {
          _queue = _queue.next();
          _playCurrent();
        } else {
          emit(_state.copyWith(status: PlaybackStatus.completed));
        }
    }
  }

  void _playCurrent() {
    final track = _queue.current;
    if (track == null) return;
    if (_suspended) {
      // A cast output owns audio: reflect the queue/track without "playing"
      // locally, mirroring the real controller's suspended path.
      emit(PlaybackState(
        status: PlaybackStatus.paused,
        currentTrack: track,
        upNext: _queue.upNext,
        previous: _queue.history,
        hasPrevious: _queue.hasPrevious,
        shuffleEnabled: _shuffleEnabled,
        repeatMode: _repeatMode,
      ));
      return;
    }
    playedTracks.add(track);
    final playing = PlaybackState(
      status: PlaybackStatus.playing,
      currentTrack: track,
      upNext: _queue.upNext,
      previous: _queue.history,
      hasPrevious: _queue.hasPrevious,
      shuffleEnabled: _shuffleEnabled,
      repeatMode: _repeatMode,
    );
    emit(playing);
  }

  @override
  bool get isSuspended => _suspended;

  @override
  Future<void> suspend() async {
    suspendCount++;
    _suspended = true;
  }

  @override
  Future<void> resume({Duration at = Duration.zero, bool play = false}) async {
    resumeCount++;
    lastResumeAt = at;
    lastResumePlay = play;
    _suspended = false;
    _playCurrent();
  }

  @override
  Future<void> restartQueue() async {
    restartQueueCount++;
    _queue = _queue.restarted();
    _playCurrent();
  }

  /// The listener's volume and mute, mirrored from production: the level is
  /// kept across a mute so unmute restores it, and every emitted state carries
  /// both so widget tests read them the same way the UI does.
  double _volume = 1.0;
  bool _muted = false;

  @override
  void setVolume(double volume) {
    final double next = PlaybackState.sanitizeVolume(volume);
    final bool nextMuted = _muted && next <= 0.0;
    if (next == _volume && nextMuted == _muted) return;
    _volume = next;
    _muted = nextMuted;
    emit(_state);
  }

  @override
  void setMuted(bool muted) {
    if (muted == _muted) return;
    _muted = muted;
    emit(_state);
  }

  @override
  Future<void> play() async {
    playCount++;
  }

  @override
  Future<void> pause() async {
    pauseCount++;
  }

  @override
  Future<void> stop() async {
    stopCount++;
  }

  @override
  Future<void> seek(Duration position) async {
    seeks.add(position);
  }

  @override
  Future<void> dispose() async {
    disposed = true;
    await _states.close();
  }
}
