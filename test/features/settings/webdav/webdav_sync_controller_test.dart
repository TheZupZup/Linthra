import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linthra/core/models/playback_source.dart';
import 'package:linthra/core/models/playback_state.dart';
import 'package:linthra/core/models/track.dart';
import 'package:linthra/core/native/api/library_sync.dart';
import 'package:linthra/core/native/api/webdav.dart';
import 'package:linthra/core/repositories/sync_record_store.dart';
import 'package:linthra/core/sources/music_provider.dart';
import 'package:linthra/core/sources/webdav/webdav_exception.dart';
import 'package:linthra/core/sources/webdav/webdav_music_source.dart';
import 'package:linthra/data/repositories/in_memory_webdav_session_store.dart';
import 'package:linthra/data/repositories/music_library_repository_provider.dart';
import 'package:linthra/data/repositories/sync_record_store_provider.dart';
import 'package:linthra/data/repositories/webdav_scan_records.dart';
import 'package:linthra/data/repositories/webdav_session_store_provider.dart';
import 'package:linthra/features/player/player_providers.dart';
import 'package:linthra/features/settings/diagnostics/diagnostics_collector.dart';
import 'package:linthra/features/settings/webdav/webdav_settings_controller.dart';
import 'package:linthra/features/settings/webdav/webdav_settings_providers.dart';
import 'package:linthra/features/settings/webdav/webdav_sync_controller.dart';
import 'package:linthra/features/settings/webdav/webdav_sync_state.dart';

import '../../../core/sources/webdav/fake_webdav_client.dart';
import '../../player/fake_playback_controller.dart';
import '../source/recording_catalog.dart';

// How a scan goes, what it keeps and when it may leave songs out are tested in
// native/linthra_core/src/webdav/. Here: what the app does with one.

const Track _navidromeSong =
    Track(id: 'n1', uri: 'subsonic:n1', title: 'On the other server');

const WebDavException _gone = WebDavException(WebdavProblem.unreachable);

void main() {
  late FakeWebDavServer server;
  late RecordingCatalog catalog;
  late InMemorySyncRecordStore record;
  late ProviderContainer app;

  setUp(() {
    server = FakeWebDavServer();
    catalog = RecordingCatalog(existing: const <Track>[_navidromeSong]);
    record = InMemorySyncRecordStore();
  });

  void start({List<Override> also = const <Override>[]}) {
    app = ProviderContainer(
      overrides: <Override>[
        webDavClientFactoryProvider.overrideWithValue(server.connect),
        webDavSessionStoreProvider
            .overrideWithValue(InMemoryWebDavSessionStore()),
        syncRecordStoreProvider(MusicProviders.webdav)
            .overrideWithValue(record),
        webDavIndexFileProvider.overrideWithValue(
          () async => '/nowhere/webdav_index.sqlite',
        ),
        musicLibraryRepositoryProvider.overrideWithValue(catalog),
        ...also,
      ],
    );
    addTearDown(app.dispose);
  }

  WebDavSettingsController settings() =>
      app.read(webDavSettingsControllerProvider.notifier);
  WebDavSyncController sync() =>
      app.read(webDavSyncControllerProvider.notifier);
  WebDavSyncState shown() => app.read(webDavSyncControllerProvider);

  Future<void> connect({String username = 'alice'}) async {
    await settings().connect(
      url: 'https://nas.example.com/dav',
      username: username,
      password: 'hunter2-not-for-showing',
    );
    expect(app.read(webDavMusicSourceProvider), isNotNull);
  }

  Future<void> until(bool Function() condition) async {
    for (int i = 0; i < 400 && !condition(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(condition(), isTrue);
  }

  /// Whether a sync is on record as cut off.
  Future<bool> cutOff() async {
    final String? left = await record.read();
    return left != null &&
        syncWasCutOff(
          record: left,
          account: webDavAccountFingerprint(
            app.read(webDavMusicSourceProvider)!.session,
          ),
        );
  }

  Set<String> webDavSongs() => <String>{
        for (final Track track in catalog.tracks)
          if (track.uri.startsWith('webdav:')) track.uri,
      };

  test('without a server, it says to connect first', () async {
    start();
    await sync().sync();
    expect(shown().isError, isTrue);
    expect(shown().message, contains('Connect to your WebDAV server'));
    expect(server.started, isEmpty);
  });

  test('songs land batch by batch, and those gone leave at the end', () async {
    start();
    await connect();
    server.scans.add(<Object>[
      songBatch(<String>['a', 'b', 'c']),
    ]);
    await sync().sync();
    expect(webDavSongs(), <String>{'webdav:a', 'webdav:b', 'webdav:c'});
    expect(shown().status, WebDavSyncStatus.synced);
    expect(shown().trackCount, 3);

    server.scans.add(<Object>[
      songBatch(<String>['a'], more: true),
      songBatch(<String>['d']),
    ]);
    await sync().sync();
    expect(webDavSongs(), <String>{'webdav:a', 'webdav:d'});
    expect(catalog.tracks, contains(_navidromeSong));
    expect(await cutOff(), isFalse);
  });

  test('songs show under their file names until their tags are read', () async {
    start();
    await connect();
    server.scans.add(<Object>[
      songBatch(<String>['a', 'b'], more: true, untagged: 2),
      songBatch(<String>['a'], more: true, untagged: 1, tagged: true),
      songBatch(<String>['b'], tagged: true),
    ]);
    final List<String?> messages = <String?>[];
    final List<Set<String>> titles = <Set<String>>[];
    app.listen(webDavSyncControllerProvider, (_, WebDavSyncState state) {
      if (!state.isSyncing) return;
      messages.add(state.message);
      titles.add(<String>{
        for (final Track track in catalog.tracks)
          if (track.uri.startsWith('webdav:')) track.title,
      });
    });
    await sync().sync();

    expect(messages, contains('Reading the tags of 2 songs…'));
    expect(titles, contains(equals(<String>{'a', 'b'})));
    expect(titles, contains(equals(<String>{'Title of a', 'b'})));
    expect(shown().status, WebDavSyncStatus.synced);
    expect(shown().trackCount, 2);
    final Track song =
        catalog.tracks.firstWhere((Track track) => track.uri == 'webdav:b');
    expect(song.title, 'Title of b');
    expect(song.albumArtistName, 'Someone');
    expect(song.duration, const Duration(seconds: 61));
  });

  test('a folder that could not be read keeps every song', () async {
    start();
    await connect();
    server.scans
      ..add(<Object>[
        songBatch(<String>['a', 'b']),
      ])
      ..add(<Object>[
        songBatch(<String>['a'], unread: 2),
      ]);
    await sync().sync();
    await sync().sync();

    expect(webDavSongs(), <String>{'webdav:a', 'webdav:b'});
    expect(shown().status, WebDavSyncStatus.incomplete);
    expect(shown().message, contains("2 folders couldn't be read"));
  });

  for (final (String what, Object error, String says)
      in <(String, Object, String)>[
    ('the server going away', _gone, 'reach'),
    (
      'a password that changed',
      const WebDavException(WebdavProblem.loginRefused, status: 401),
      'password',
    ),
    ('a full disk here', const WebDavIndexException(), 'saved'),
  ]) {
    test('$what mid-scan loses no song, and says so', () async {
      start();
      await connect();
      server.scans.add(<Object>[
        songBatch(<String>['a', 'b']),
      ]);
      await sync().sync();
      server.scans.addAll(<List<Object>>[
        for (int i = 0; i < 6; i++)
          <Object>[
            songBatch(<String>['c'], more: true),
            error,
          ],
      ]);
      await sync().sync();

      expect(webDavSongs(), <String>{'webdav:a', 'webdav:b', 'webdav:c'});
      expect(shown().isError, isTrue);
      expect(shown().message, contains(says));
      expect(shown().message, isNot(contains('hunter2')));
      expect(server.started.every((FakeWebDavScan s) => s.stopped), isTrue);
    });
  }

  test('a sync that was cut off goes on when the app is back', () async {
    start();
    await connect();
    server.scans.add(<Object>[
      songBatch(<String>['a'], more: true),
      _gone,
    ]);
    await sync().sync();
    expect(await cutOff(), isTrue);

    server.scans.add(<Object>[
      songBatch(<String>['a', 'b']),
    ]);
    await sync().resumeIncompleteSync();
    expect(webDavSongs(), <String>{'webdav:a', 'webdav:b'});
    expect(shown().status, WebDavSyncStatus.synced);
    expect(await cutOff(), isFalse);

    // Nothing is left to go on with.
    final int scans = server.started.length;
    await sync().resumeIncompleteSync();
    expect(server.started, hasLength(scans));
  });

  test('the diagnostics report says how it went, and names nothing', () async {
    start();
    Future<WebDavDiagnostics> report() => app
        .read(Provider<DiagnosticsCollector>(DiagnosticsCollector.new))
        .collectWebDav();
    expect((await report()).state, isNull);
    expect((await report()).sync, isNull);

    server.refuse =
        (_) => const WebDavException(WebdavProblem.serverError, status: 503);
    await settings().connect(
      url: 'https://nas.example.com/dav',
      username: 'alice',
      password: 'hunter2-not-for-showing',
    );
    expect((await report()).state, 'failed: serverError 503');
    expect((await report()).errorKind, 'serverError 503');

    server.refuse = null;
    await connect();
    expect((await report()).state, 'connected');
    expect((await report()).errorKind, isNull);
    server.scans.addAll(<List<Object>>[
      <Object>[
        songBatch(<String>['a', 'b']),
      ],
      <Object>[
        songBatch(<String>['a'], unread: 2),
      ],
      for (int i = 0; i < 6; i++) <Object>[_gone],
    ]);
    await sync().sync();
    expect((await report()).sync, 'ok (2 songs)');
    await sync().sync();
    expect(
      (await report()).sync,
      startsWith('incomplete (1 songs, 2 folders unread, nothing taken out'),
    );
    await sync().sync();
    expect((await report()).sync, 'failed: unreachable (0 saved, will retry)');
    expect((await report()).errorKind, 'unreachable');

    // The next run of the app only has what is on record.
    app.invalidate(webDavSyncControllerProvider);
    expect((await report()).sync, 'interrupted, will retry');
  });

  test('signing out mid-scan leaves no song behind', () async {
    start();
    await connect();
    server.scans.add(<Object>[
      songBatch(<String>['a'], more: true),
      songBatch(<String>['b']),
    ]);
    catalog.gate = Completer<void>();
    final Future<void> syncing = sync().sync();
    await until(() => catalog.parked);

    final Future<void> leaving = settings().clear();
    await until(() => server.started.single.stopped);
    catalog.gate!.complete();
    await syncing;
    await leaving;
    await until(() => webDavSongs().isEmpty);
    await pumpEventQueue();

    expect(catalog.tracks, <Track>[_navidromeSong]);
    expect(shown().status, WebDavSyncStatus.idle);
    expect(await record.read(), isNull);
  });

  test('another folder mid-scan: only its songs are left', () async {
    start();
    await connect();
    server.scans
      ..add(<Object>[
        songBatch(<String>['old'], more: true),
        songBatch(<String>['old2']),
      ])
      ..add(<Object>[
        songBatch(<String>['Music/new']),
      ]);
    catalog.gate = Completer<void>();
    final Future<void> syncing = sync().sync();
    await until(() => catalog.parked);

    await settings().chooseMusicFolder('Music', label: 'Music');
    catalog.gate!.complete();
    await syncing;
    await until(() => shown().status == WebDavSyncStatus.synced);

    expect(server.started.first.stopped, isTrue);
    expect(server.started.last.folder, 'Music');
    expect(webDavSongs(), <String>{'webdav:Music/new'});
    // The same account and server, so the index stays its own.
    expect(server.started.last.accountKey, server.started.first.accountKey);
  });

  test("another account never sees the first one's songs", () async {
    start();
    await connect();
    server.scans.add(<Object>[
      songBatch(<String>['hers']),
    ]);
    await sync().sync();
    await settings().clear();
    await connect(username: 'bob');
    server.scans.add(<Object>[
      songBatch(<String>['his'], more: true),
      _gone,
    ]);
    await sync().sync();

    expect(webDavSongs(), <String>{'webdav:his'});
    expect(
      server.started.last.accountKey,
      isNot(server.started.first.accountKey),
    );
  });

  test('the scan is told when a song streams, not when one is on disk',
      () async {
    final FakePlaybackController player = FakePlaybackController();
    start(
      also: <Override>[playbackControllerProvider.overrideWithValue(player)],
    );
    app.read(playbackControllerProvider);
    await connect();
    server.gate = Completer<void>();
    server.scans.add(<Object>[
      songBatch(<String>['a']),
    ]);
    final Future<void> syncing = sync().sync();
    await until(() => server.started.isNotEmpty);
    await pumpEventQueue();

    PlaybackState playing(PlaybackSource source) => PlaybackState(
          status: PlaybackStatus.playing,
          currentTrack: _navidromeSong,
          source: source,
        );
    player
      ..emit(playing(PlaybackSource.streamingDirect))
      ..emit(playing(PlaybackSource.offlineCache))
      ..emit(
        const PlaybackState(
          status: PlaybackStatus.buffering,
          currentTrack: _navidromeSong,
          source: PlaybackSource.streamingDirect,
          playWhenReady: true,
        ),
      );
    await pumpEventQueue();
    server.gate!.complete();
    await syncing;

    expect(server.started.single.told, <(bool, bool)>[
      (false, false),
      (true, false),
      (false, false),
      (true, true),
    ]);
  });
}
