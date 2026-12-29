import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:linthra/app/routes.dart';
import 'package:linthra/core/models/album.dart';
import 'package:linthra/core/models/artist.dart';
import 'package:linthra/core/models/music_folder.dart';
import 'package:linthra/core/models/playlist.dart';
import 'package:linthra/core/models/track.dart';
import 'package:linthra/core/native/api/webdav.dart';
import 'package:linthra/core/native/linthra_bridge.dart';
import 'package:linthra/core/services/folder_browsable_music_source.dart';
import 'package:linthra/core/sources/webdav/webdav_exception.dart';
import 'package:linthra/data/repositories/in_memory_music_library_repository.dart';
import 'package:linthra/data/repositories/in_memory_playlist_store.dart';
import 'package:linthra/data/repositories/in_memory_webdav_session_store.dart';
import 'package:linthra/data/repositories/music_library_repository_provider.dart';
import 'package:linthra/data/repositories/playlist_repository_provider.dart';
import 'package:linthra/data/repositories/webdav_scan_records.dart';
import 'package:linthra/data/repositories/webdav_session_store_provider.dart';
import 'package:linthra/features/library/folder_browser_providers.dart';
import 'package:linthra/features/library/folders_screen.dart';
import 'package:linthra/features/player/player_providers.dart';
import 'package:linthra/features/settings/webdav/webdav_settings_controller.dart';
import 'package:linthra/features/settings/webdav/webdav_settings_providers.dart';

import '../../core/sources/webdav/fake_webdav_client.dart';
import '../player/fake_playback_controller.dart';

// The folders of a WebDAV server in the Folders tab.

void main() {
  late FakeWebDavServer server;
  late InMemoryMusicLibraryRepository library;
  late ProviderContainer app;

  setUp(() {
    server = FakeWebDavServer();
    library = InMemoryMusicLibraryRepository();
    app = ProviderContainer(overrides: <Override>[
      webDavClientFactoryProvider.overrideWithValue(server.connect),
      webDavSessionStoreProvider
          .overrideWithValue(InMemoryWebDavSessionStore()),
      webDavIndexFileProvider.overrideWithValue(
        () async => '/nowhere/webdav_index.sqlite',
      ),
      musicLibraryRepositoryProvider.overrideWithValue(library),
      playlistStoreProvider.overrideWithValue(InMemoryPlaylistStore()),
      playbackControllerProvider.overrideWithValue(FakePlaybackController()),
    ]);
    addTearDown(app.dispose);
  });

  WebDavSettingsController settings() =>
      app.read(webDavSettingsControllerProvider.notifier);

  Future<void> signIn({String folder = 'Music/Jazz', String label = ''}) async {
    await LinthraBridgeLoader.ensureReady();
    await settings().connect(
      url: 'https://nas.example.com/dav',
      username: 'alice',
      password: 'p',
    );
    await settings().chooseMusicFolder(folder, label: label);
  }

  FolderBrowsableMusicSource? source() =>
      app.read(webDavFolderBrowserSourceProvider);

  test('there are folders for as long as someone is signed in', () async {
    expect(source(), isNull);
    await signIn();
    expect(source()?.displayName, 'WebDAV / NAS');
    await settings().clear();
    expect(source(), isNull);
  });

  test('it starts at the music folder, called what it is called', () async {
    await signIn(folder: 'Music/Free%20Jazz', label: 'Music/Free Jazz');
    expect(
      await source()!.fetchRootFolders(),
      const <MusicFolder>[
        MusicFolder(id: 'Music/Free%20Jazz', name: 'Free Jazz')
      ],
    );
    await settings().chooseMusicFolder('', label: '');
    expect(
      await source()!.fetchRootFolders(),
      const <MusicFolder>[MusicFolder(id: '', name: 'nas.example.com')],
    );
  });

  test('a song is the one of the library, once that has it', () async {
    server.songs = <String, int>{'Music/Jazz': 2};
    await library.upsertCatalog(
      sourceId: 'webdav',
      tracks: const <Track>[
        Track(id: 'a', title: 'So What', uri: 'webdav:Music/Jazz/2.mp3'),
      ],
      albums: const <Album>[],
      artists: const <Artist>[],
    );
    await signIn();
    final MusicFolderListing open = await source()!.fetchFolder('Music/Jazz');
    expect(
      open.tracks.map((Track track) => track.title),
      <String>['1', 'So What'],
    );
  });

  /// The Folders tab, open at the music folder.
  Future<void> show(WidgetTester tester) async {
    await tester.runAsync(() => signIn(folder: 'Music', label: 'Music'));
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: app,
        child: MaterialApp.router(
          routerConfig: GoRouter(routes: <RouteBase>[
            GoRoute(path: '/', builder: (_, __) => const FoldersScreen()),
            GoRoute(
              path: '${AppRoutes.playlistDetail}/:id',
              builder: (_, GoRouterState state) =>
                  Text('playlist ${state.pathParameters['id']}'),
            ),
          ]),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  /// What was opened is kept for some minutes after it leaves the screen.
  Future<void> leave(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(folderListingCacheDuration);
  }

  testWidgets('its folders open one after the other', (tester) async {
    await show(tester);
    expect(find.text('WebDAV / NAS'), findsOneWidget);

    await tester.tap(find.text('Music'));
    await tester.pumpAndSettle();
    server.refuse = (_) => const WebDavException(WebdavProblem.timedOut);
    await tester.tap(find.text('Jazz'));
    await tester.pumpAndSettle();
    // A server that sleeps is asked again.
    server.refuse = null;
    await tester.tap(find.byIcon(Icons.refresh));
    await tester.pumpAndSettle();
    expect(find.text('1'), findsOneWidget);
    expect(find.text('Jazz'), findsOneWidget);
    await leave(tester);
  });

  group('a playlist file', () {
    setUp(() async {
      server.playlists = <String, List<String>>{
        'Music/Sunday.m3u8': <String>['webdav:b', 'webdav:a', 'webdav:b'],
        'Music/Some.m3u': <String>['webdav:a', 'webdav:gone'],
        'Music/None.m3u': <String>['webdav:gone'],
      };
      await library.upsertCatalog(
        sourceId: 'webdav',
        tracks: const <Track>[
          Track(id: 'a', title: 'A', uri: 'webdav:a'),
          Track(id: 'b', title: 'B', uri: 'webdav:b'),
        ],
        albums: const <Album>[],
        artists: const <Artist>[],
      );
    });

    Future<void> tap(WidgetTester tester, String file) async {
      await tester.tap(find.text(file));
      await tester.runAsync(pumpEventQueue);
      await tester.pumpAndSettle();
    }

    Future<List<Playlist>> saved(WidgetTester tester) async =>
        (await tester.runAsync(
          app.read(playlistRepositoryProvider).getAllPlaylists,
        ))!;

    testWidgets('becomes a playlist of this device, once', (tester) async {
      await show(tester);
      await tester.tap(find.text('Music'));
      await tester.pumpAndSettle();

      await tap(tester, 'Sunday.m3u8');
      expect(find.text('Imported 2 songs to “Sunday”.'), findsOneWidget);
      await tap(tester, 'Sunday.m3u8');
      expect(
        find.text('“Sunday” is already in your playlists.'),
        findsOneWidget,
      );
      final Playlist playlist = (await saved(tester)).single;
      expect(playlist.source, PlaylistSource.local);
      expect(playlist.trackIds, <String>['webdav:b', 'webdav:a']);

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(find.text('playlist ${playlist.id}'), findsOneWidget);
      await leave(tester);
    });

    testWidgets('says what it could not find', (tester) async {
      await show(tester);
      await tester.tap(find.text('Music'));
      await tester.pumpAndSettle();

      await tap(tester, 'Some.m3u');
      expect(
        find.text("Imported “Some”. 1 of its songs isn't in your library."),
        findsOneWidget,
      );
      await tap(tester, 'None.m3u');
      expect(
          find.textContaining('None of the songs in “None”'), findsOneWidget);
      server.refuse = (_) => const WebDavException(WebdavProblem.timedOut);
      await tap(tester, 'Sunday.m3u8');
      expect(find.textContaining('read “Sunday.m3u8”'), findsOneWidget);
      expect(
          (await saved(tester)).map((Playlist p) => p.name), <String>['Some']);
      await leave(tester);
    });
  });
}
