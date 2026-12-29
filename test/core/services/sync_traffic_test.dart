// A library sync's requests go out after playback, and stop when nobody wants
// the sync any more (native/linthra_core/src/transfer_slots_test.rs covers how
// long one rests while a song streams).
import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linthra/core/models/playback_source.dart';
import 'package:linthra/core/models/playback_state.dart';
import 'package:linthra/core/models/track.dart';
import 'package:linthra/core/services/download_scheduler.dart';
import 'package:linthra/core/services/sync_traffic.dart';

const PlaybackState _playing = PlaybackState(
  status: PlaybackStatus.playing,
  currentTrack: Track(id: 'a', title: 'a', uri: 'jellyfin:a'),
  source: PlaybackSource.streamingDirect,
);
final PlaybackState _buffering =
    _playing.copyWith(status: PlaybackStatus.buffering);

/// A sync asking for one thing after another, each taking 100 ms.
class _Sync {
  _Sync(this.async) {
    final DownloadScheduler scheduler =
        DownloadScheduler(elapsed: () => async.elapsed);
    scheduler.follow(_player.stream);
    traffic = SyncTraffic(wanted: () => wanted, scheduler: scheduler);
  }

  final FakeAsync async;
  final StreamController<PlaybackState> _player =
      StreamController<PlaybackState>();
  late final SyncTraffic traffic;
  bool wanted = true;
  int sent = 0;
  bool calledOff = false;

  void start() {
    unawaited(() async {
      try {
        while (true) {
          await traffic.send(() {
            sent++;
            return Future<void>.delayed(const Duration(milliseconds: 100));
          });
        }
      } on SyncCalledOff {
        calledOff = true;
      }
    }());
  }

  void plays(PlaybackState state) {
    _player.add(state);
    async.flushMicrotasks();
  }

  int over(Duration time) {
    final int before = sent;
    async.elapse(time);
    return sent - before;
  }
}

void main() {
  test('nothing is asked for while a stream waits for sound', () {
    fakeAsync((FakeAsync async) {
      final _Sync sync = _Sync(async)..start();
      expect(sync.over(const Duration(seconds: 10)), greaterThan(99));

      sync.plays(_buffering);
      expect(sync.over(const Duration(seconds: 20)), lessThanOrEqualTo(1));

      sync.plays(_playing);
      // The song gets a few seconds ahead first.
      expect(sync.over(const Duration(seconds: 4)), 0);
      expect(sync.over(const Duration(seconds: 2)), greaterThan(0));
    });
  });

  test('a stream that never finds its sound holds the sync up, not back', () {
    fakeAsync((FakeAsync async) {
      final _Sync sync = _Sync(async)
        ..plays(_buffering)
        ..start();
      expect(sync.over(const Duration(seconds: 29)), 0);
      expect(sync.over(const Duration(minutes: 5)), inInclusiveRange(8, 11));
    });
  });

  test('one request at a time while a song streams', () {
    fakeAsync((FakeAsync async) {
      final _Sync sync = _Sync(async);
      expect(sync.traffic.alone, isFalse);
      sync.plays(_playing);
      expect(sync.traffic.alone, isTrue);
      sync.plays(_playing.copyWith(source: PlaybackSource.offlineCache));
      expect(sync.traffic.alone, isFalse);
      sync.plays(PlaybackState.idle);
      expect(sync.traffic.alone, isFalse);
    });
  });

  test('on a slow connection a song gets the time a request took', () {
    fakeAsync((FakeAsync async) {
      final StreamController<PlaybackState> player =
          StreamController<PlaybackState>();
      final DownloadScheduler scheduler =
          DownloadScheduler(elapsed: () => async.elapsed)
            ..follow(player.stream);
      player.add(_playing);
      async.flushMicrotasks();
      bool turn = false;
      unawaited(scheduler
          .syncTurn(const Duration(seconds: 4))
          .then((_) => turn = true));
      async.elapse(const Duration(milliseconds: 3900));
      expect(turn, isFalse);
      async.elapse(const Duration(milliseconds: 200));
      expect(turn, isTrue);
    });
  });

  test('a sync nobody wants any more asks for nothing else', () {
    fakeAsync((FakeAsync async) {
      final _Sync sync = _Sync(async)..start();
      async.elapse(const Duration(seconds: 1));
      sync.wanted = false;
      expect(sync.over(const Duration(seconds: 10)), 0);
      expect(sync.calledOff, isTrue);
    });
  });

  test('nor after the wait before a retry', () {
    fakeAsync((FakeAsync async) {
      final _Sync sync = _Sync(async);
      bool asked = false;
      Object? thrown;
      unawaited(sync.traffic
          .send(() async => asked = true, waitMs: 5000)
          .then<void>((_) {}, onError: (Object e) => thrown = e));
      async.elapse(const Duration(seconds: 1));
      sync.wanted = false;
      async.elapse(const Duration(seconds: 5));
      expect(asked, isFalse);
      expect(thrown, isA<SyncCalledOff>());
    });
  });

  test('the time a request took leaves the waits out', () {
    fakeAsync((FakeAsync async) {
      (int, int)? answer;
      unawaited(SyncTraffic()
          .send(() async => 7, waitMs: 5000)
          .then((value) => answer = value));
      async.elapse(const Duration(seconds: 5));
      expect(answer, isNotNull);
      expect(answer!.$1, 7);
      expect(answer!.$2, lessThan(1000));
    });
  });
}
