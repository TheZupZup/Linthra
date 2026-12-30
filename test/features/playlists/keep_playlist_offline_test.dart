import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linthra/core/models/playlist.dart';
import 'package:linthra/core/models/track.dart';
import 'package:linthra/core/repositories/local_store_write_exception.dart';
import 'package:linthra/core/services/remote_track_downloader.dart';
import 'package:linthra/data/repositories/download_repository_provider.dart';
import 'package:linthra/data/repositories/in_memory_kept_playlists_store.dart';
import 'package:linthra/data/repositories/in_memory_playlist_store.dart';
import 'package:linthra/data/repositories/kept_playlists_store_provider.dart';
import 'package:linthra/data/repositories/music_library_repository_provider.dart';
import 'package:linthra/data/repositories/playlist_repository_provider.dart';
import 'package:linthra/features/player/player_providers.dart';
import 'package:linthra/features/playlists/kept_playlists.dart';
import 'package:linthra/features/playlists/playlist_detail_screen.dart';
import 'package:linthra/features/playlists/playlists_screen.dart';

import '../downloads/fake_download_repository.dart';
import '../library/fake_music_library_repository.dart';
import '../player/fake_playback_controller.dart';

const List<Track> _tracks = <Track>[
  Track(id: 'a', title: 'Song A', uri: 'jellyfin:a'),
  Track(id: 'b', title: 'Song B', uri: 'jellyfin:b'),
  Track(id: 'l', title: 'Local', uri: 'file:///l.mp3'),
];

class _Remote implements RemoteTrackDownloader {
  const _Remote();

  @override
  bool isRemote(Track track) => track.uri.startsWith('jellyfin:');

  @override
  Future<RemoteTrackData> fetch(
    Track track, {
    void Function(int received, int? total)? onProgress,
  }) =>
      throw UnimplementedError();
}

class _RefusingStore extends InMemoryKeptPlaylistsStore {
  @override
  Future<void> save(String document) async =>
      throw const LocalStoreWriteException(LocalStoreArea.playlists);
}

void main() {
  late FakeDownloadRepository downloads;

  Future<ProviderContainer> pump(
    WidgetTester tester, {
    List<String> songs = const <String>[
      'jellyfin:a',
      'jellyfin:b',
      'file:///l.mp3',
    ],
    InMemoryKeptPlaylistsStore? marks,
    Widget screen = const PlaylistDetailScreen(playlistId: 'mix'),
  }) async {
    downloads = FakeDownloadRepository();
    final InMemoryPlaylistStore store = InMemoryPlaylistStore();
    await store.save(<Playlist>[
      Playlist(id: 'mix', name: 'Mix', trackIds: songs),
    ]);
    final FakePlaybackController player = FakePlaybackController();
    addTearDown(player.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: <Override>[
          playlistStoreProvider.overrideWithValue(
            store,
          ),
          musicLibraryRepositoryProvider.overrideWithValue(
            FakeMusicLibraryRepository(tracks: _tracks),
          ),
          playbackControllerProvider.overrideWithValue(player),
          remoteTrackDownloaderProvider.overrideWithValue(const _Remote()),
          downloadRepositoryProvider.overrideWithValue(downloads),
          keptPlaylistsStoreProvider
              .overrideWithValue(marks ?? InMemoryKeptPlaylistsStore()),
        ],
        child: MaterialApp(home: screen),
      ),
    );
    await tester.pumpAndSettle();
    return ProviderScope.containerOf(tester.element(find.byType(Scaffold)));
  }

  Future<void> choose(WidgetTester tester, String entry) async {
    await tester.tap(find.byTooltip('Playlist actions'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(entry));
    await tester.pumpAndSettle();
  }

  testWidgets('it asks first, then downloads the songs that stream',
      (WidgetTester tester) async {
    final ProviderContainer app = await pump(tester);
    await choose(tester, 'Always keep offline');
    expect(find.textContaining('The 2 songs in "Mix"'), findsOneWidget);
    expect(app.read(keptPlaylistsProvider).ids, isEmpty);

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(app.read(keptPlaylistsProvider).ids, isEmpty);

    await choose(tester, 'Always keep offline');
    await tester.tap(find.text('Keep offline'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(downloads.requested, <String>['jellyfin:a', 'jellyfin:b']);
    expect(find.text('Kept offline: 0 of 2 songs'), findsOneWidget);

    // Ticked in the menu, where "Download all" has nothing left to add.
    await tester.tap(find.byTooltip('Playlist actions'));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.check), findsOneWidget);
    expect(find.text('Download all'), findsNothing);
    await tester.tap(find.text('Always keep offline'));
    await tester.pumpAndSettle();
    expect(app.read(keptPlaylistsProvider).ids, isEmpty);
    expect(find.textContaining('already offline stay'), findsOneWidget);
    expect(downloads.removed, isEmpty);
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('it is not offered where nothing streams',
      (WidgetTester tester) async {
    await pump(tester, songs: <String>['file:///l.mp3']);
    await tester.tap(find.byTooltip('Playlist actions'));
    await tester.pumpAndSettle();
    expect(find.text('Always keep offline'), findsNothing);
  });

  testWidgets('a refused save says so and keeps nothing',
      (WidgetTester tester) async {
    final ProviderContainer app = await pump(tester, marks: _RefusingStore());
    await choose(tester, 'Always keep offline');
    await tester.tap(find.text('Keep offline'));
    await tester.pumpAndSettle();
    expect(app.read(keptPlaylistsProvider).ids, isEmpty);
    expect(find.byType(SnackBar), findsOneWidget);
    expect(downloads.requested, isEmpty);
  });

  testWidgets('the list of playlists says which are kept',
      (WidgetTester tester) async {
    await pump(
      tester,
      marks: InMemoryKeptPlaylistsStore('[{"id":"mix"}]'),
      screen: const PlaylistsScreen(),
    );
    expect(find.text('3 songs · Kept offline'), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
  });
}
