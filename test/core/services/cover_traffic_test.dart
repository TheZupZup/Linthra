// Covers keep out of a song's way: the waits around the Rust rule
// (native/linthra_core/src/transfer_slots_test.rs covers the rule).
import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linthra/core/models/playback_source.dart';
import 'package:linthra/core/models/playback_state.dart';
import 'package:linthra/core/models/track.dart';
import 'package:linthra/core/services/cover_traffic.dart';
import 'package:linthra/core/services/download_scheduler.dart';

const PlaybackState _playing = PlaybackState(
  status: PlaybackStatus.playing,
  currentTrack: Track(id: 'a', title: 'a', uri: 'jellyfin:a'),
  source: PlaybackSource.streamingDirect,
);
final PlaybackState _waiting =
    _playing.copyWith(status: PlaybackStatus.buffering);

class _World {
  _World(this.async) {
    final DownloadScheduler scheduler =
        DownloadScheduler(elapsed: () => async.elapsed);
    scheduler.follow(player.stream);
    traffic = CoverTraffic(scheduler: scheduler, slow: () => slow);
  }

  final FakeAsync async;
  final StreamController<PlaybackState> player =
      StreamController<PlaybackState>();
  late final CoverTraffic traffic;
  bool slow = false;

  final List<int> started = <int>[];

  /// What each cover ended with, in the order they did.
  final List<(int, int?)> ended = <(int, int?)>[];

  void ask(
    int cover, {
    Duration takes = const Duration(milliseconds: 500),
    bool comes = true,
  }) {
    unawaited(traffic.send<int>(() async {
      started.add(cover);
      await Future<void>.delayed(takes);
      return comes ? cover : null;
    }).then((int? got) => ended.add((cover, got))));
  }

  void plays(PlaybackState state) {
    player.add(state);
    async.flushMicrotasks();
  }
}

void _run(void Function(_World world, FakeAsync async) body) =>
    fakeAsync((FakeAsync async) => body(_World(async), async));

void main() {
  test('they all go at once when nothing streams, or the connection is good',
      () {
    _run((_World world, FakeAsync async) {
      world.slow = true;
      for (int i = 0; i < 40; i++) {
        world.ask(i);
      }
      expect(world.started, hasLength(40));
      world.slow = false;
      world.plays(_playing);
      expect(world.traffic.waits, isFalse);
      world
        ..ask(40)
        ..ask(41);
      expect(world.started, hasLength(42));
    });
  });

  test('one at a time beside a song on a slow connection, last asked first',
      () {
    _run((_World world, FakeAsync async) {
      world
        ..slow = true
        ..plays(_playing);
      expect(world.traffic.waits, isTrue);
      for (int i = 0; i < 4; i++) {
        world.ask(i, takes: const Duration(seconds: 4));
      }
      async.elapse(const Duration(seconds: 1));
      expect(world.started, hasLength(1));
      // The song has the connection for as long as the cover had it.
      async.elapse(const Duration(seconds: 6));
      expect(world.started, hasLength(1));
      async.elapse(const Duration(seconds: 60));
      expect(world.started, <int>[3, 2, 1, 0]);
      expect(world.ended, <(int, int?)>[(3, 3), (2, 2), (1, 1), (0, 0)]);
    });
  });

  test('none is sent while the song waits for sound', () {
    _run((_World world, FakeAsync async) {
      world
        ..slow = true
        ..plays(_waiting)
        ..ask(0);
      async.elapse(const Duration(seconds: 10));
      expect(world.started, isEmpty);
      world.plays(_playing);
      async.elapse(const Duration(seconds: 4));
      expect(world.started, isEmpty, reason: 'the song gets some ahead first');
      async.elapse(const Duration(seconds: 16));
      expect(world.ended, <(int, int?)>[(0, 0)]);
    });
  });

  test('those waiting all go once the song is over', () {
    _run((_World world, FakeAsync async) {
      world
        ..slow = true
        ..plays(_playing);
      for (int i = 0; i < 5; i++) {
        world.ask(i, takes: const Duration(seconds: 2));
      }
      async.elapse(const Duration(seconds: 1));
      world.plays(_playing.copyWith(status: PlaybackStatus.paused));
      async.elapse(const Duration(seconds: 4));
      expect(world.ended, hasLength(5));
      expect(world.traffic.waits, isFalse);
    });
  });

  test('a long scroll drops the first ones instead of keeping them all', () {
    _run((_World world, FakeAsync async) {
      world
        ..slow = true
        ..plays(_playing);
      for (int i = 0; i < 100; i++) {
        world.ask(i);
      }
      async.flushMicrotasks();
      expect(
        world.ended.length,
        greaterThanOrEqualTo(100 - CoverTraffic.mostWaiting - 1),
      );
      expect(world.ended.every(((int, int?) e) => e.$2 == null), isTrue);
      async.elapse(const Duration(minutes: 5));
      expect(world.ended, hasLength(100));
      expect(world.started.first, 99);
    });
  });

  test('when none comes in time the song keeps the connection for a while', () {
    _run((_World world, FakeAsync async) {
      world
        ..slow = true
        ..plays(_playing);
      for (int i = 0; i < 6; i++) {
        world.ask(i, takes: const Duration(seconds: 20), comes: false);
      }
      async.elapse(const Duration(seconds: 70));
      expect(world.started, <int>[5, 4]);
      expect(world.ended, hasLength(6), reason: 'the others show none');
      world.ask(6);
      async.elapse(const Duration(seconds: 1));
      expect(world.started, hasLength(2));
      async.elapse(const Duration(minutes: 1));
      world.ask(7);
      async.elapse(const Duration(minutes: 1));
      expect(world.ended.last, (7, 7));
    });
  });

  test('a fetch that throws leaves the way open', () {
    _run((_World world, FakeAsync async) {
      world
        ..slow = true
        ..plays(_playing);
      Object? thrown;
      unawaited(world.traffic
          .send<int>(() async => throw StateError('no'))
          .then<void>((_) {}, onError: (Object e) => thrown = e));
      world.ask(1);
      async.elapse(const Duration(seconds: 30));
      expect(thrown, isStateError);
      expect(world.ended, <(int, int?)>[(1, 1)]);
    });
  });
}
