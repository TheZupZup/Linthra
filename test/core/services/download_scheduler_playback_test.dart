// Playback goes before downloads and pre-caches: the waits around the Rust
// rules (native/linthra_core/src/transfer_slots_test.rs covers the rules).
import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linthra/core/models/playback_source.dart';
import 'package:linthra/core/models/playback_state.dart';
import 'package:linthra/core/models/track.dart';
import 'package:linthra/core/services/download_scheduler.dart';

const Track _song = Track(id: 'a', title: 'a', uri: 'jellyfin:a');

const PlaybackState _playing = PlaybackState(
  status: PlaybackStatus.playing,
  currentTrack: _song,
  source: PlaybackSource.streamingDirect,
);
final PlaybackState _buffering =
    _playing.copyWith(status: PlaybackStatus.buffering);

class _World {
  _World(this.async, {int maxConcurrent = 3}) {
    scheduler = DownloadScheduler(
      maxConcurrent: maxConcurrent,
      elapsed: () => async.elapsed,
    );
    scheduler.follow(player.stream);
  }

  final FakeAsync async;
  final StreamController<PlaybackState> player =
      StreamController<PlaybackState>();
  late final DownloadScheduler scheduler;

  /// How many pieces each transfer has taken, one every 100 ms.
  final Map<String, int> pieces = <String, int>{};

  void transfer(String name, {int length = 1 << 30, bool preCache = false}) {
    unawaited(scheduler.schedule<void>(preCache: preCache, (slot) async {
      for (int i = 0; i < length; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
        pieces[name] = (pieces[name] ?? 0) + 1;
        await slot.next();
      }
    }));
  }

  void plays(PlaybackState state) {
    player.add(state);
    async.flushMicrotasks();
  }

  /// The pieces taken over the next [time].
  Map<String, int> over(Duration time) {
    final Map<String, int> before = Map<String, int>.of(pieces);
    async.elapse(time);
    return <String, int>{
      for (final MapEntry<String, int> e in pieces.entries)
        if (e.value > (before[e.key] ?? 0))
          e.key: e.value - (before[e.key] ?? 0),
    };
  }
}

void main() {
  test('downloads only keep their connection while a stream waits for sound',
      () {
    fakeAsync((FakeAsync async) {
      final _World world = _World(async);
      world.plays(_playing);
      world.transfer('one');
      world.transfer('two');
      expect(world.over(const Duration(seconds: 10)),
          <String, int>{'one': 100, 'two': 100});

      world.plays(_buffering);
      async.elapse(const Duration(seconds: 1));
      // One piece every five seconds each, so no server hangs up on them.
      final Map<String, int> crawl = world.over(const Duration(seconds: 50));
      expect(crawl.keys, <String>['one', 'two']);
      expect(crawl.values, everyElement(inInclusiveRange(9, 10)));

      // It took far too long, so one of them goes on first, then the other.
      world.plays(_playing);
      final Map<String, int> after = world.over(const Duration(seconds: 50));
      expect(after['one'], greaterThan(490));
      expect(after['two'], lessThanOrEqualTo(10));
      async.elapse(const Duration(seconds: 15));
      expect(world.over(const Duration(seconds: 10)),
          <String, int>{'one': 100, 'two': 100});
    });
  });

  test('nothing starts while a stream waits, and all of it does after', () {
    fakeAsync((FakeAsync async) {
      final _World world = _World(async);
      world.plays(_buffering);
      world.transfer('download', length: 5);
      world.transfer('next song', length: 5, preCache: true);
      expect(world.over(const Duration(seconds: 1)), isEmpty);
      expect(world.scheduler.pendingCount, 2);

      world.plays(_playing);
      expect(world.over(const Duration(seconds: 1)),
          <String, int>{'download': 5, 'next song': 5});
      expect(world.scheduler.activeCount, 0);
    });
  });

  test('a song from this device, or one paused, holds nothing back', () {
    fakeAsync((FakeAsync async) {
      final _World world = _World(async);
      world.transfer('download');
      for (final PlaybackState state in <PlaybackState>[
        _buffering.copyWith(source: PlaybackSource.offlineCache),
        _buffering.copyWith(playWhenReady: false),
        PlaybackState.idle,
      ]) {
        world.plays(state);
        expect(world.over(const Duration(seconds: 1)),
            <String, int>{'download': 10});
      }
    });
  });

  test('a pre-cache under way lets a download go first, then finishes', () {
    fakeAsync((FakeAsync async) {
      final _World world = _World(async, maxConcurrent: 1);
      world.transfer('next song', length: 20, preCache: true);
      async.elapse(const Duration(seconds: 1));
      world.transfer('download', length: 20);
      async.elapse(const Duration(milliseconds: 100));
      expect(world.over(const Duration(seconds: 2)),
          <String, int>{'download': 20});
      async.elapse(const Duration(seconds: 2));
      expect(world.pieces['next song'], 20);
      expect(world.scheduler.activeCount, 0);
    });
  });

  test('no timer is left once everything has ended', () {
    fakeAsync((FakeAsync async) {
      final _World world = _World(async);
      world.transfer('download', length: 3);
      async.elapse(const Duration(milliseconds: 150));
      world.plays(_buffering);
      async.elapse(const Duration(seconds: 1));
      world.plays(_playing);
      async.elapse(const Duration(seconds: 1));
      expect(world.pieces['download'], 3);
      expect(async.pendingTimers, isEmpty);
    });
  });
}
