import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:linthra/core/models/playback_queue.dart';
import 'package:linthra/core/models/track.dart';

Track _track(String id) => Track(id: id, title: 'Song $id', uri: '/$id.mp3');

PlaybackQueue _queue(String ids, {int at = 0}) => PlaybackQueue.of(
      <Track>[for (final String id in ids.split('')) _track(id)],
      startIndex: at,
    );

String _ids(Iterable<Track> tracks) =>
    <String>[for (final Track t in tracks) t.id].join();

/// The queue as a listener reads it: `history[current]up next`.
String _reads(PlaybackQueue q) =>
    '${_ids(q.history)}[${q.current?.id ?? ''}]${_ids(q.upNext)}';

/// What each edit does is Rust's to decide, and tested there
/// (queue_edits_test.rs). Here: that every method asks for its own edit, and
/// puts the right tracks back where the answer says.
void main() {
  test('starts at the given track, clamped to the list', () {
    expect(_reads(_queue('abc', at: 1)), 'a[b]c');
    expect(_reads(_queue('abc', at: 9)), 'ab[c]');
    expect(PlaybackQueue.of(const <Track>[]), PlaybackQueue.empty);
    expect(PlaybackQueue.empty.isEmpty, isTrue);
    expect(PlaybackQueue.empty.current, isNull);
    expect(PlaybackQueue.empty.hasNext, isFalse);
  });

  test('moves through the queue', () {
    final PlaybackQueue queue = _queue('abcd', at: 1);
    expect(_reads(queue.next()), 'ab[c]d');
    expect(_reads(queue.previous()), '[a]bcd');
    expect(_reads(queue.restarted()), '[a]bcd');
    expect(_reads(queue.movedTo(3)), 'abc[d]');
    expect(_reads(queue.jumpToUpNext(1)), 'abc[d]');
    expect(_reads(queue.jumpToHistory(0)), '[a]bcd');
    // A move with nowhere to go is the same queue.
    final PlaybackQueue end = _queue('ab', at: 1);
    expect(end.next(), same(end));
    expect(end.movedTo(-1), same(end));
    expect(end.jumpToUpNext(0), same(end));
    expect(end.jumpToHistory(5), same(end));
  });

  test('adds, removes and reorders', () {
    final PlaybackQueue queue = _queue('abc', at: 1);
    final List<Track> set = <Track>[_track('x'), _track('y')];
    expect(_reads(queue.enqueueNext(_track('z'))), 'a[b]zc');
    expect(_reads(queue.appended(_track('z'))), 'a[b]cz');
    expect(_reads(queue.enqueueAllNext(set)), 'a[b]xyc');
    expect(_reads(queue.appendedAll(set)), 'a[b]cxy');
    expect(_reads(queue.removeUpNextAt(0)), 'a[b]');
    expect(queue.removeUpNextAt(1), same(queue));
    expect(_reads(_queue('abcd').reorderUpNext(0, 2)), '[a]cdb');
    expect(_reads(queue.cleared()), '[b]');
    expect(PlaybackQueue.empty.cleared(), PlaybackQueue.empty);
  });

  test('adding to an empty queue starts it', () {
    final List<Track> set = <Track>[_track('x'), _track('y')];
    const PlaybackQueue empty = PlaybackQueue.empty;
    expect(_reads(empty.enqueueNext(_track('z'))), '[z]');
    expect(_reads(empty.appended(_track('z'))), '[z]');
    expect(_reads(empty.enqueueAllNext(set)), '[x]y');
    expect(_reads(empty.appendedAll(set)), '[x]y');
    expect(empty.appendedAll(const <Track>[]), same(empty));
  });

  test('shuffle and back, with tracks added in between', () {
    final PlaybackQueue shuffled = _queue('abcd', at: 1).shuffled(Random(7));
    expect(shuffled.originalOrder, isNotNull);
    expect(_reads(shuffled), startsWith('[b]'));
    expect(shuffled.tracks, unorderedEquals(_queue('abcd').tracks));
    expect(shuffled.next().originalOrder, shuffled.originalOrder);

    final PlaybackQueue added = shuffled
        .enqueueNext(_track('z'))
        .appendedAll(<Track>[_track('x'), _track('y')]);
    expect(_reads(added.unshuffled()), 'a[b]zcdxy');
    expect(added.unshuffled().originalOrder, isNull);

    final PlaybackQueue plain = _queue('ab');
    expect(plain.unshuffled(), same(plain));
    expect(PlaybackQueue.empty.shuffled(), same(PlaybackQueue.empty));
  });

  test('removedWhere takes the songs out of both orders (#767)', () {
    bool picked(Track t) => t.id == 'x';
    final PlaybackQueue queue = _queue('axbxc', at: 2);
    expect(_reads(queue.removedWhere(picked)), 'a[b]c');
    expect(
      _reads(queue.shuffled(Random(7)).removedWhere(picked).unshuffled()),
      'a[b]c',
    );
    expect(_queue('xx').removedWhere(picked), same(PlaybackQueue.empty));
    final PlaybackQueue kept = _queue('ab');
    expect(kept.removedWhere(picked), same(kept));
  });

  group('replaceCurrent (another server takes over the song)', () {
    test('swaps the current track in place', () {
      expect(_reads(_queue('abc', at: 1).replaceCurrent(_track('B'))), 'a[B]c');
      final PlaybackQueue queue = _queue('a');
      expect(queue.replaceCurrent(_track('a')), same(queue));
      expect(
        PlaybackQueue.empty.replaceCurrent(_track('a')),
        PlaybackQueue.empty,
      );
    });

    test('swaps to a copy with the same bare id', () {
      const Track jelly = Track(id: '1', title: 'Hello', uri: 'jellyfin:1');
      const Track sub = Track(id: '1', title: 'Hello', uri: 'subsonic:1');
      final PlaybackQueue replaced =
          PlaybackQueue.of(const <Track>[jelly]).replaceCurrent(sub);
      expect(replaced.current!.uri, 'subsonic:1');
    });

    test('shuffle off keeps the new copy, in the place of the one playing', () {
      // The song is queued twice (#744): only the copy playing is swapped.
      final PlaybackQueue replaced =
          _queue('abac', at: 2).shuffled(Random(2)).replaceCurrent(_track('A'));
      expect(_reads(replaced.unshuffled()), 'ab[A]c');
    });
  });

  group('the same song queued twice (#744)', () {
    test('a queue built with an original order pairs copies in turn', () {
      // Built from saved fields, with no ids: the first copy of a in tracks
      // stands for the first copy in the original order.
      final PlaybackQueue queue = PlaybackQueue(
        tracks: _queue('acab').tracks,
        currentIndex: 2,
        originalOrder: _queue('abac').tracks,
      );

      expect(queue.unshuffled().currentIndex, 2);
      expect(_reads(queue.removeUpNextAt(0).unshuffled()), 'a[a]c');
    });

    test('copies pair by uri, not by an id two servers share', () {
      const Track jelly = Track(id: '1', title: 'Alpha', uri: 'jellyfin:1');
      const Track sub = Track(id: '1', title: 'Beta', uri: 'subsonic:1');
      const PlaybackQueue queue = PlaybackQueue(
        tracks: <Track>[sub, jelly],
        currentIndex: 0,
        originalOrder: <Track>[jelly, sub],
      );
      expect(queue.unshuffled().currentIndex, 1);
      expect(
        queue.removeUpNextAt(0).unshuffled().tracks.single.uri,
        'subsonic:1',
      );
    });

    test('queues that only differ in which copy is which are not equal', () {
      // [b, a, a] shuffled: up next is either copy of a first. The queues
      // read the same, but shuffle off after Next lands somewhere else.
      final PlaybackQueue start = _queue('baa');
      final Map<int, PlaybackQueue> byLanding = <int, PlaybackQueue>{};
      for (int seed = 0; seed < 20; seed++) {
        final PlaybackQueue shuffled = start.shuffled(Random(seed));
        byLanding[shuffled.next().unshuffled().currentIndex] = shuffled;
      }
      expect(byLanding.keys, unorderedEquals(<int>[1, 2]));
      expect(byLanding[1]!.tracks, byLanding[2]!.tracks);
      expect(byLanding[1], isNot(byLanding[2]));
    });
  });

  test('equality compares tracks, position and shuffle', () {
    expect(_queue('ab'), _queue('ab'));
    expect(_queue('ab').hashCode, _queue('ab').hashCode);
    expect(_queue('ab'), isNot(_queue('ab', at: 1)));
    expect(_queue('ab'), isNot(_queue('abc')));
    expect(_queue('ab').shuffled(Random(1)), isNot(_queue('ab')));
  });
}
