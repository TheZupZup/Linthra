import 'dart:async';

import 'download_scheduler.dart';

/// The way to the network for one library sync: every request it makes goes
/// through [send], so playback comes first and a sync nobody wants any more
/// stops at its next request.
///
/// How much each request asks for, and what happens when one fails, is up to
/// whoever makes it (native/linthra_core/src/sync_pace.rs).
class SyncTraffic {
  SyncTraffic({
    bool Function()? wanted,
    DownloadScheduler? scheduler,
  })  : _wanted = wanted ?? _always,
        _scheduler = scheduler;

  final bool Function() _wanted;
  final DownloadScheduler? _scheduler;
  Duration _lastTook = Duration.zero;

  static bool _always() => true;

  /// Whether the sync is still for the account signed in.
  bool get wanted => _wanted();

  /// Whether its requests have to go out one at a time.
  bool get alone => _scheduler?.syncAlone ?? false;

  /// Makes [request] after [waitMs], once playback leaves it room. Answers
  /// with how long it took too, waits aside.
  ///
  /// Throws [SyncCalledOff] instead of asking for something nobody wants.
  Future<(T, int)> send<T>(Future<T> Function() request, {int? waitMs}) async {
    if (waitMs != null) {
      await Future<void>.delayed(Duration(milliseconds: waitMs));
    }
    if (wanted) await _scheduler?.syncTurn(_lastTook);
    if (!wanted) throw const SyncCalledOff();
    final Stopwatch watch = Stopwatch()..start();
    try {
      final T answer = await request();
      return (answer, watch.elapsedMilliseconds);
    } finally {
      _lastTook = watch.elapsed;
    }
  }
}

/// The sync was over before its reading was: the account signed out, or
/// another one signed in.
class SyncCalledOff implements Exception {
  const SyncCalledOff();
}
