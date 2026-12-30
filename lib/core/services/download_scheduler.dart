import 'dart:async';

import '../models/playback_source.dart';
import '../models/playback_state.dart';
import '../native/api/transfer_slots.dart' as rust;

/// Gives offline downloads and pre-caches their turn on the network, and
/// library syncs and covers theirs beside playback.
///
/// Who goes, who waits and who stops is decided in the Rust core
/// (native/linthra_core/src/transfer_slots.rs): a few at once, downloads
/// before pre-caches, and playback before both. This class holds the waits.
///
/// The download *policy* (status, dedup, cache limit, Wi-Fi) stays in the
/// repository.
class DownloadScheduler {
  DownloadScheduler({
    this.maxConcurrent = defaultMaxConcurrent,
    Duration Function()? elapsed,
  })  : assert(maxConcurrent >= 1, 'maxConcurrent must be at least 1'),
        _elapsed = elapsed ?? _sinceStart;

  /// A safe, fixed default: fast enough to feel parallel, small enough that it
  /// never floods the network or the server with requests.
  static const int defaultMaxConcurrent = 3;

  /// How often a stopped transfer takes one more piece all the same. A server
  /// drops a connection nothing is read from, and the file with it.
  static const Duration crawlEvery = Duration(seconds: 5);

  /// How long a sync waits at most for a stream to find its sound, so one
  /// that never does can't leave the sync hanging.
  static const Duration syncWaitsAtMost = Duration(seconds: 30);

  /// The most transfers allowed to fetch their bytes at the same time.
  final int maxConcurrent;

  static final Stopwatch _clock = Stopwatch()..start();
  static Duration _sinceStart() => _clock.elapsed;

  final Duration Function() _elapsed;

  late final rust.TransferSlots _slots = rust.TransferSlots(
    most: maxConcurrent,
  );

  /// The transfers told to wait, by id.
  final Map<int, Completer<void>> _waits = <int, Completer<void>>{};

  /// The syncs waiting for a stream to play.
  final List<Completer<void>> _syncWaits = <Completer<void>>[];

  PlaybackState? _playback;

  /// How many tasks are currently running (holding a slot).
  int get activeCount => _slots.going();

  /// How many tasks have not started yet.
  int get pendingCount => _slots.waiting();

  /// The time it all goes by.
  Duration get elapsed => _elapsed();

  BigInt get _now => BigInt.from(_elapsed().inMilliseconds);

  /// Runs [task] once it is its turn, and gives the turn to the next when it
  /// completes (whether it returns or throws). Returns [task]'s result or
  /// rethrows its error. A [preCache] goes after every download.
  Future<T> schedule<T>(
    Future<T> Function(TransferSlot slot) task, {
    bool preCache = false,
  }) async {
    final rust.TransferTurn turn = _slots.enter(
      preCache: preCache,
      nowMs: _now,
    );
    _wake(turn.wake);
    if (!turn.go) await (_waits[turn.id] = Completer<void>()).future;
    try {
      return await task(TransferSlot._(this, turn.id));
    } finally {
      _wake(_slots.leave(id: turn.id, nowMs: _now));
    }
  }

  /// Whether a library sync has to send its requests one at a time.
  bool get syncAlone => _slots.syncAlone();

  /// Waits until a library sync may send its next request, after one that
  /// took [lastTook].
  Future<void> syncTurn(Duration lastTook) async {
    final Duration until = _elapsed() + syncWaitsAtMost;
    int? rest = _syncRest(lastTook);
    while (rest != 0) {
      if (rest != null) {
        await Future<void>.delayed(Duration(milliseconds: rest));
      } else {
        final Completer<void> wait = Completer<void>();
        _syncWaits.add(wait);
        final Timer limit = Timer(until - _elapsed(), wait.complete);
        await wait.future;
        limit.cancel();
        _syncWaits.remove(wait);
      }
      if (_elapsed() >= until) return;
      rest = _syncRest(Duration.zero);
    }
  }

  /// How covers may be fetched now. [slowLink] is what the songs streamed so
  /// far say of the connection.
  rust.CoverPace coverPace({required bool slowLink}) =>
      _slots.covers(slowLink: slowLink, nowMs: _now);

  /// A cover fetched by itself is over.
  void coverEnded({required bool came}) =>
      _slots.coverEnded(came: came, nowMs: _now);

  int? _syncRest(Duration took) => _slots.syncRest(
        tookMs: BigInt.from(took.inMilliseconds),
        nowMs: _now,
      );

  /// Follows what the player does, so transfers stop while a stream waits for
  /// sound and slow down on a connection that can't carry both.
  StreamSubscription<PlaybackState> follow(Stream<PlaybackState> playback) =>
      playback.listen(_onPlayback);

  void _onPlayback(PlaybackState state) {
    final PlaybackState? last = _playback;
    final bool sameTrack = state.currentTrack?.uri == last?.currentTrack?.uri;
    // Position ticks change nothing here.
    if (last != null &&
        sameTrack &&
        state.status == last.status &&
        state.source == last.source &&
        state.playWhenReady == last.playWhenReady) {
      return;
    }
    _playback = state;
    _wake(_slots.playback(
      busy: state.isBusy,
      wanted: state.playWhenReady &&
          (state.isBusy || state.status == PlaybackStatus.playing),
      streams: _streams(state),
      sameTrack: sameTrack,
      nowMs: _now,
    ));
    if (_syncWaits.isEmpty || _syncRest(Duration.zero) == null) return;
    for (final Completer<void> wait in _syncWaits) {
      if (!wait.isCompleted) wait.complete();
    }
  }

  /// Whether the song comes over the network, or may: until it is resolved,
  /// only one that lives on this device is known not to.
  static bool _streams(PlaybackState state) => switch (state.source) {
        PlaybackSource.streamingDirect => true,
        PlaybackSource.localFile ||
        PlaybackSource.offlineCache ||
        PlaybackSource.audioCd =>
          false,
        null => state.currentTrack != null,
      };

  void _wake(List<int> ids) {
    for (final int id in ids) {
      _waits.remove(id)?.complete();
    }
  }

  /// See [TransferSlot.next].
  Future<void>? _next(int id) {
    final rust.TransferTurn turn = _slots.goOn(id: id, nowMs: _now);
    _wake(turn.wake);
    if (turn.go) return null;
    final Completer<void> wait = _waits[id] = Completer<void>();
    final Timer crawl = Timer(crawlEvery, () => _wake(<int>[id]));
    return wait.future.whenComplete(crawl.cancel);
  }
}

/// One transfer's place, held while its task runs.
class TransferSlot {
  const TransferSlot._(this._scheduler, this._id);

  final DownloadScheduler _scheduler;
  final int _id;

  /// Asked after each piece of the file. Null when the transfer goes straight
  /// on, otherwise a wait it owes to playback or to a download.
  Future<void>? next() => _scheduler._next(_id);
}
