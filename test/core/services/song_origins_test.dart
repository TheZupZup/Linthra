import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:linthra/core/repositories/song_origin_legacy_store.dart';
import 'package:linthra/core/services/song_origins.dart';
import 'package:linthra/data/repositories/in_memory_song_origin_legacy_store.dart';

import '../../support/fake_song_origins.dart';

/// A legacy record that can't be read or written.
class _BrokenStore implements SongOriginLegacyStore {
  _BrokenStore({this.failRead = false, this.failWrite = false});

  final bool failRead;
  final bool failWrite;
  int writes = 0;

  @override
  Future<Map<String, String>> read() async {
    if (failRead) throw StateError('unreadable');
    return <String, String>{};
  }

  @override
  Future<void> write(Map<String, String> settled) async {
    writes++;
    if (failWrite) throw StateError('refused');
  }
}

/// A legacy record that refuses writes while [refuse] is set.
class _RefusingStore extends InMemorySongOriginLegacyStore {
  bool refuse = true;

  @override
  Future<void> write(Map<String, String> settled) async {
    if (refuse) throw StateError('refused');
    await super.write(settled);
  }
}

/// A legacy record that refuses its first [refusals] writes, each one
/// waiting on [hold] when it is set.
class _ScriptedStore extends InMemorySongOriginLegacyStore {
  _ScriptedStore(this.refusals);

  int refusals;
  Completer<void>? hold;

  @override
  Future<void> write(Map<String, String> settled) async {
    final Completer<void>? held = hold;
    if (held != null) await held.future;
    if (refusals > 0) {
      refusals--;
      throw StateError('refused');
    }
    await super.write(settled);
  }
}

void main() {
  group('references', () {
    final FakeSongOrigins origins = FakeSongOrigins(
      signedIn: <SongScheme, String?>{
        SongScheme.subsonic: 'server-a',
        SongScheme.plex: 'pms-1',
      },
      legacy: <SongScheme, String>{
        SongScheme.subsonic: 'server-a',
        SongScheme.plex: '',
      },
    );

    bool matches(SongOrigins origins, String uri, String? origin) =>
        songRefsHereFrom(origins, <String>[uri], origin).isNotEmpty;

    test('a reference made on the server signed in now matches', () {
      expect(matches(origins, 'subsonic:1', 'server-a'), isTrue);
      expect(matches(origins, 'plex:1', 'pms-1'), isTrue);
    });

    test('one made on another server does not, whatever its id', () {
      expect(matches(origins, 'subsonic:1', 'server-b'), isFalse);
      expect(matches(origins, 'plex:1', 'pms-2'), isFalse);
    });

    test('one made while signed out matches nothing', () {
      expect(matches(origins, 'subsonic:1', noSongOrigin), isFalse);
    });

    test('an older one counts for the origin its kind was settled to', () {
      expect(matches(origins, 'subsonic:1', null), isTrue);
      // Settled to nobody: never, on any server.
      expect(matches(origins, 'plex:1', null), isFalse);
    });

    test('nothing matches while its provider is signed out', () {
      final FakeSongOrigins out = FakeSongOrigins(
        legacy: <SongScheme, String>{SongScheme.subsonic: 'server-a'},
      );
      expect(matches(out, 'subsonic:1', 'server-a'), isFalse);
      expect(matches(out, 'subsonic:1', null), isFalse);
    });

    test('local songs and Jellyfin ids are never bound', () {
      expect(matches(origins, 'jellyfin:abc', 'anything'), isTrue);
      expect(matches(origins, '/music/a.flac', null), isTrue);
      expect(
        songOriginsToRecord(origins, <String>['jellyfin:abc']),
        <String?>[null],
      );
      expect(
        songRefsBound(
          origins,
          <String>['jellyfin:abc', '/music/a.flac', 'Subsonic:1', 'plex:1'],
        ),
        <int>[3],
      );
    });

    test('what a new reference records', () {
      expect(
        songOriginsToRecord(origins, <String>['subsonic:1', 'plex:2']),
        <String?>['server-a', 'pms-1'],
      );
      expect(
        songOriginsToRecord(FakeSongOrigins(), <String>['subsonic:1']),
        <String?>[noSongOrigin],
      );
    });

    test('a device playlist entry counts by the origin it recorded', () {
      expect(
        songRefsHere(
          origins,
          <String>['subsonic:1', 'subsonic:2', 'subsonic:3', 'jellyfin:1'],
          <String, String>{'subsonic:1': 'server-a', 'subsonic:2': 'server-b'},
        ),
        // subsonic:3 recorded nothing: it counts for the settled server.
        <int>[0, 2, 3],
      );
    });

    test('nothing is bound by the data-layer default', () {
      const SongOrigins unbound = UnboundSongOrigins();
      expect(matches(unbound, 'subsonic:1', 'server-b'), isTrue);
      expect(songRefsBound(unbound, <String>['subsonic:1', 'plex:1']), isEmpty);
      expect(songHistoryKeyToRecord(unbound, 'subsonic:1'), 'subsonic:1');
    });
  });

  group('history keys', () {
    test('an unbound play is keyed by its uri, a bound one by its origin too',
        () {
      final FakeSongOrigins origins = FakeSongOrigins(
        signedIn: <SongScheme, String?>{SongScheme.subsonic: 'server-a'},
      );
      expect(songHistoryKeyToRecord(origins, '/music/a.flac'), '/music/a.flac');
      final String? key = songHistoryKeyToRecord(origins, 'subsonic:48211');
      expect(key, isNot('subsonic:48211'));
      expect(
        songHistoryHere(origins, <String>['/music/a.flac', key!]).toList(),
        <({int key, String uri})>[
          (key: 0, uri: '/music/a.flac'),
          (key: 1, uri: 'subsonic:48211'),
        ],
      );
      // Signed out: counted for nobody.
      expect(songHistoryKeyToRecord(FakeSongOrigins(), 'subsonic:1'), isNull);
    });

    test('keys stored by earlier versions still read the same', () {
      final FakeSongOrigins origins = FakeSongOrigins(
        signedIn: <SongScheme, String?>{SongScheme.subsonic: 'server-a'},
        legacy: <SongScheme, String>{SongScheme.subsonic: 'server-a'},
      );
      expect(
        songHistoryHere(origins, <String>[
          'subsonic:1\u0000server-a',
          'subsonic:2\u0000server-b',
          'subsonic:3',
          'jellyfin:1\u0000server-b',
        ]).toList(),
        <({int key, String uri})>[
          (key: 0, uri: 'subsonic:1'),
          (key: 2, uri: 'subsonic:3'),
          (key: 3, uri: 'jellyfin:1'),
        ],
      );
    });
  });

  group('SessionSongOrigins.settleLegacy', () {
    test('settles older references to the accounts restored at startup',
        () async {
      final InMemorySongOriginLegacyStore store =
          InMemorySongOriginLegacyStore();
      final SessionSongOrigins origins = SessionSongOrigins(
        signedIn: (SongScheme scheme) =>
            scheme == SongScheme.subsonic ? 'acct-alice' : null,
        legacyStore: store,
      );

      await origins.settleLegacy();

      expect(origins.legacy(SongScheme.subsonic), 'acct-alice');
      // Plex wasn't signed in: its older references are nobody's.
      expect(origins.legacy(SongScheme.plex), noSongOrigin);
      expect(store.settled, <String, String>{
        'subsonic:': 'acct-alice',
        'plex:': noSongOrigin,
      });
    });

    test('a later start with another account keeps what was settled', () async {
      final InMemorySongOriginLegacyStore store =
          InMemorySongOriginLegacyStore(<String, String>{
        'subsonic:': 'acct-alice',
        'plex:': noSongOrigin,
      });
      final SessionSongOrigins origins = SessionSongOrigins(
        signedIn: (SongScheme scheme) => 'acct-bob',
        legacyStore: store,
      );

      await origins.settleLegacy();

      expect(origins.legacy(SongScheme.subsonic), 'acct-alice');
      expect(origins.legacy(SongScheme.plex), noSongOrigin);
      expect(store.settled['subsonic:'], 'acct-alice');
    });

    test('an unreadable record settles nothing this time', () async {
      final _BrokenStore store = _BrokenStore(failRead: true);
      final SessionSongOrigins origins = SessionSongOrigins(
        signedIn: (SongScheme scheme) => 'acct-bob',
        legacyStore: store,
      );

      await origins.settleLegacy();

      expect(origins.legacy(SongScheme.subsonic), isNull);
      expect(store.writes, 0);
    });

    test('a refused write still holds for this run', () async {
      final _BrokenStore store = _BrokenStore(failWrite: true);
      final SessionSongOrigins origins = SessionSongOrigins(
        signedIn: (SongScheme scheme) => 'acct-alice',
        legacyStore: store,
      );

      await origins.settleLegacy();

      expect(origins.legacy(SongScheme.subsonic), 'acct-alice');
    });

    test(
        'a saved sign-in that could not be read is left for a start that '
        'can read it', () async {
      final InMemorySongOriginLegacyStore store =
          InMemorySongOriginLegacyStore();
      // The keyring was locked: Subsonic's saved sign-in couldn't be read,
      // Plex had none.
      final SessionSongOrigins locked = SessionSongOrigins(
        signedIn: (SongScheme scheme) => null,
        restoreFailed: (SongScheme scheme) => scheme == SongScheme.subsonic,
        legacyStore: store,
      );

      await locked.settleLegacy();

      expect(locked.legacy(SongScheme.subsonic), isNull);
      expect(songRefsHereFrom(locked, <String>['subsonic:1'], null), isEmpty);
      expect(locked.legacy(SongScheme.plex), noSongOrigin);
      expect(store.settled, <String, String>{'plex:': noSongOrigin});

      // The next start reads it.
      final SessionSongOrigins unlocked = SessionSongOrigins(
        signedIn: (SongScheme scheme) =>
            scheme == SongScheme.subsonic ? 'acct-alice' : null,
        legacyStore: store,
      );
      await unlocked.settleLegacy();

      expect(unlocked.legacy(SongScheme.subsonic), 'acct-alice');
      expect(store.settled['subsonic:'], 'acct-alice');
    });

    test(
        'a refused write is tried again when the account changes, before a '
        'later start could settle from another one', () async {
      final _RefusingStore store = _RefusingStore();
      String? signedIn = 'acct-alice';
      final SessionSongOrigins origins = SessionSongOrigins(
        signedIn: (SongScheme scheme) => signedIn,
        legacyStore: store,
      );
      await origins.settleLegacy();
      expect(store.settled, isEmpty);

      store.refuse = false;
      signedIn = null;
      origins.changed();
      await pumpEventQueue();
      signedIn = 'acct-bob';
      origins.changed();
      await pumpEventQueue();

      expect(store.settled['subsonic:'], 'acct-alice');
      final SessionSongOrigins restarted = SessionSongOrigins(
        signedIn: (SongScheme scheme) => 'acct-bob',
        legacyStore: store,
      );
      await restarted.settleLegacy();
      expect(restarted.legacy(SongScheme.subsonic), 'acct-alice');
    });

    test(
        'a change while a retried save is still out tries again after it, '
        'when that one is refused too', () async {
      final _ScriptedStore store = _ScriptedStore(2);
      String? signedIn = 'acct-alice';
      final SessionSongOrigins origins = SessionSongOrigins(
        signedIn: (SongScheme scheme) => signedIn,
        legacyStore: store,
      );
      await origins.settleLegacy(); // refused
      expect(store.settled, isEmpty);

      store.hold = Completer<void>();
      signedIn = null;
      origins.changed(); // a retry goes out and waits
      await pumpEventQueue();
      signedIn = 'acct-bob';
      origins.changed(); // while it is still out
      store.hold!.complete(); // that retry is refused too
      store.hold = null;
      await pumpEventQueue();

      expect(store.settled['subsonic:'], 'acct-alice');
    });

    test('settling announces it, so what resolves references does again',
        () async {
      final SessionSongOrigins origins = SessionSongOrigins(
        signedIn: (SongScheme scheme) => 'acct-alice',
        legacyStore: InMemorySongOriginLegacyStore(),
      );
      int heard = 0;
      origins.changes.listen((_) => heard++);

      await origins.settleLegacy();
      await origins.settleLegacy();
      await pumpEventQueue();

      expect(heard, 1);
    });
  });
}
