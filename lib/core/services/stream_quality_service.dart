import 'dart:async';

import '../models/streaming_quality.dart';
import '../models/track.dart';
import '../native/api/stream_quality.dart' as rust;
import 'connectivity_service.dart';

/// A stream to open for a song, picked by a [StreamQualityService].
class AdaptiveStream {
  const AdaptiveStream(this.uri, {this.stream = 0, this.provisional = false});

  /// Carries the account's credentials: never logged, never stored.
  final Uri uri;

  /// What the player's reports about it are filed under.
  final int stream;

  /// Whether this is the original only because the server wasn't done
  /// converting the song: asked again later, it may be.
  final bool provisional;
}

/// A signed-in server that can send a song in less than its original size.
abstract interface class AdaptiveStreamSource {
  /// The stream to open for [track] at the quality [quality] picks, or null
  /// when there is none.
  Future<AdaptiveStream?> resolveStream(
    Track track,
    StreamQualityService quality,
  );
}

/// How much data to ask a server for, song by song.
///
/// The listener's choice, what the connection has been measured to carry and
/// what follows from both are the Rust core's
/// (native/linthra_core/src/stream_quality.rs). This keeps the clock, passes
/// on what the player and the network report, and lets one timed read happen
/// at a time. Nothing measured leaves the device or outlives the session.
class StreamQualityService {
  StreamQualityService({
    StreamingQuality quality = StreamingQuality.original,
    Stream<NetworkStatus>? networkChanges,
    int Function()? clockMs,
  }) : _planner = rust.StreamPlanner(quality: _choice(quality)) {
    final Stopwatch watch = Stopwatch()..start();
    _nowMs = clockMs ?? () => watch.elapsedMilliseconds;
    _network = networkChanges?.listen(_onNetwork, onError: (Object _) {});
  }

  final rust.StreamPlanner _planner;
  late final int Function() _nowMs;
  StreamSubscription<NetworkStatus>? _network;
  NetworkStatus? _lastNetwork;
  String? _server;
  Future<void>? _measuring;

  static rust.StreamQualityChoice _choice(StreamingQuality quality) =>
      rust.StreamQualityChoice.values[quality.index];

  void setQuality(StreamingQuality quality) =>
      _planner.setQuality(quality: _choice(quality));

  void _onNetwork(NetworkStatus status) {
    if (status == _lastNetwork) return;
    _lastNetwork = status;
    _planner.networkChanged();
  }

  /// Says which server (a non-secret name) the next picks are for.
  void useServer(String server) {
    if (server == _server) return;
    if (_server != null) _planner.serverChanged();
    _server = server;
  }

  /// Changes whenever a stream prepared earlier may no longer be what would be
  /// picked.
  int get round => _planner.round();

  /// Whether the connection is one that other traffic takes from a song.
  bool get slowLink => _planner.slowLink();

  /// Whether the size of the original has a say in the pick.
  bool get weighsOriginal => _planner.weighsOriginal();

  /// Has [read] time a read of the song when the connection's speed isn't
  /// known yet, and returns its answer. Null when there was no need, or when
  /// another song is already being timed (its result is waited for).
  Future<T?> measureIfNeeded<T>(
    Future<T> Function(void Function(int atMs, int bytes) onProgress) read,
  ) async {
    final Future<void>? running = _measuring;
    if (running != null) await running;
    if (_measuring != null || !_planner.wantsMeasure()) return null;
    final Completer<void> done = Completer<void>();
    _measuring = done.future;
    final int round = _planner.round();
    final List<rust.StreamProgress> progress = <rust.StreamProgress>[];
    try {
      final T answer = await read((int atMs, int bytes) =>
          progress.add(rust.StreamProgress(atMs: atMs, bytes: bytes)));
      // Timed on a network that is gone since: it says nothing now.
      if (round == _planner.round()) _planner.measured(progress: progress);
      return answer;
    } finally {
      _measuring = null;
      done.complete();
    }
  }

  /// Settles which stream to open for a song of [duration] on [server] (a
  /// non-secret name).
  ///
  /// [probe] looks at the [original], and [measure] does so while timing the
  /// connection. [check] takes the answer: it throws for a song that can't be
  /// played and returns the original's size where known. [convert] has the
  /// server convert the song down to that many kbps and returns where, or null
  /// when it can't: the original is opened then.
  Future<AdaptiveStream> open<P>({
    required String server,
    required Duration duration,
    required Uri original,
    required Future<P> Function() probe,
    required Future<P> Function(void Function(int atMs, int bytes) onProgress)
        measure,
    required int? Function(P answer) check,
    required Future<Uri?> Function(rust.StreamPick pick, int maxKbps) convert,
  }) async {
    useServer(server);
    int? originalBytes;
    final bool weighed = weighsOriginal;
    if (weighed) {
      originalBytes = check(await measureIfNeeded(measure) ?? await probe());
    }
    final rust.StreamPick picked =
        pick(originalBytes: originalBytes, duration: duration);
    final int? maxKbps = picked.maxKbps;
    if (maxKbps != null) {
      final Uri? converted = await convert(picked, maxKbps);
      if (converted != null) {
        return AdaptiveStream(converted, stream: picked.stream);
      }
      fellBack(picked, originalBytes: originalBytes, duration: duration);
    }
    if (!weighed) check(await probe());
    return AdaptiveStream(
      original,
      stream: picked.stream,
      provisional: maxKbps != null,
    );
  }

  rust.StreamPick pick({int? originalBytes, required Duration duration}) =>
      _planner.pick(
        originalBytes: originalBytes,
        durationMs: duration.inMilliseconds,
        nowMs: _nowMs(),
      );

  /// Waits for a server to finish converting the song it was asked for.
  ///
  /// [ask] answers the whole size once it is done, 0 when it can't be done,
  /// and null while it is under way. True once it is done; false when it can't
  /// be, or takes longer than the core allows.
  Future<bool> waitForConversion(
    rust.StreamPick pick,
    Duration duration,
    Future<int?> Function() ask,
  ) async {
    final int asked = _nowMs();
    int? bytes;
    while (true) {
      // The answers take their share of the time too, all the more from a
      // distant server, and one that never comes must not hold the song.
      final int? wait = _planner.settleWait(waitedMs: _nowMs() - asked);
      if (wait == null) break;
      bytes = await ask().timeout(answerTime, onTimeout: () => 0);
      if (bytes != null) break;
      await Future<void>.delayed(Duration(milliseconds: wait));
    }
    final bool done = bytes != null && bytes > 0;
    _planner.settled(done: done);
    if (done) {
      _planner.sized(
        stream: pick.stream,
        bytes: bytes,
        durationMs: duration.inMilliseconds,
      );
    }
    return done;
  }

  /// The longest one answer about a conversion is waited for.
  static const Duration answerTime = Duration(seconds: 6);

  /// The original is opened after all for [pick].
  void fellBack(
    rust.StreamPick pick, {
    int? originalBytes,
    required Duration duration,
  }) =>
      _planner.fellBack(
        stream: pick.stream,
        originalBytes: originalBytes,
        durationMs: duration.inMilliseconds,
      );

  /// The player was given [stream] before the song ahead of it has ended.
  void openedAhead(int stream) => _planner.openedAhead(stream: stream);

  /// What the player says about what it holds. True when it is time to get the
  /// next song ready.
  bool onEngine(StreamEngineReport report) => _planner.engine(
        report: rust.StreamReport(
          stream: report.stream,
          positionMs: report.position.inMilliseconds,
          bufferedMs: report.buffered.inMilliseconds,
          durationMs: report.duration.inMilliseconds,
          playing: report.playing,
          waiting: report.waiting,
        ),
        nowMs: _nowMs(),
      );

  Future<void> dispose() async => _network?.cancel();
}

/// One report from the player about the stream it holds.
class StreamEngineReport {
  const StreamEngineReport({
    required this.stream,
    required this.position,
    required this.buffered,
    required this.duration,
    required this.playing,
    required this.waiting,
  });

  /// The [AdaptiveStream.stream] it was opened as, 0 for a file on the device.
  final int stream;
  final Duration position;
  final Duration buffered;
  final Duration duration;

  /// Whether sound is wanted.
  final bool playing;

  /// Whether the engine waits for data.
  final bool waiting;
}
