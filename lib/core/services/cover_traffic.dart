import 'dart:async';

import '../native/api/transfer_slots.dart' as rust;
import 'download_scheduler.dart';

/// The way to the network for covers, so that a page of them doesn't take a
/// slow connection away from the song that streams over it.
///
/// Whether they come together, one at a time or not at all is the Rust core's
/// to say (native/linthra_core/src/transfer_slots.rs). This holds those that
/// wait, and lets the last one asked for go first: it is the one on screen.
class CoverTraffic {
  CoverTraffic({required DownloadScheduler scheduler, bool Function()? slow})
      : _scheduler = scheduler,
        _slow = slow ?? _never;

  /// How many wait at most. Scrolling past more than that drops the first
  /// ones, which are asked for again when they are back on screen.
  static const int mostWaiting = 24;

  final DownloadScheduler _scheduler;

  /// Whether the songs streamed so far showed a slow connection.
  final bool Function() _slow;
  final List<Completer<bool>> _waiting = <Completer<bool>>[];
  bool _draining = false;
  Completer<void>? _going;

  static bool _never() => false;

  rust.CoverPace get _pace => _scheduler.coverPace(slowLink: _slow());

  /// Whether a cover asked for now would have to wait for others.
  bool get waits => _waiting.isNotEmpty || _pace != rust.CoverPace.together;

  /// [fetch]es a cover once it is its turn. Null when it doesn't come, or
  /// can't be had for now.
  Future<T?> send<T>(Future<T?> Function() fetch) async {
    if (!waits) return fetch();
    final Completer<bool> turn = Completer<bool>();
    _waiting.add(turn);
    if (_waiting.length > mostWaiting) _waiting.removeAt(0).complete(false);
    unawaited(_drain());
    if (!await turn.future) return null;
    final Completer<void>? going = _going;
    T? cover;
    try {
      return cover = await fetch();
    } finally {
      if (going != null) {
        _scheduler.coverEnded(came: cover != null);
        going.complete();
      }
    }
  }

  Future<void> _drain() async {
    if (_draining) return;
    _draining = true;
    Duration lastTook = Duration.zero;
    while (_waiting.isNotEmpty) {
      await _scheduler.syncTurn(lastTook);
      switch (_pace) {
        case rust.CoverPace.together:
          _release(true);
        case rust.CoverPace.none:
          _release(false);
        case rust.CoverPace.alone when _waiting.isNotEmpty:
          final Completer<void> going = _going = Completer<void>();
          final Duration since = _scheduler.elapsed;
          _waiting.removeLast().complete(true);
          await going.future;
          lastTook = _scheduler.elapsed - since;
          _going = null;
        case rust.CoverPace.alone:
          break;
      }
    }
    _draining = false;
  }

  void _release(bool go) {
    for (final Completer<bool> turn in _waiting) {
      turn.complete(go);
    }
    _waiting.clear();
  }
}
