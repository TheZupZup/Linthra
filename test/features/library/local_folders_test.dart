import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:linthra/core/models/album.dart';
import 'package:linthra/core/models/artist.dart';
import 'package:linthra/core/models/track.dart';
import 'package:linthra/core/native/linthra_bridge.dart';
import 'package:linthra/core/sources/local/folder_location.dart';
import 'package:linthra/data/repositories/in_memory_music_library_repository.dart';
import 'package:linthra/data/repositories/in_memory_selected_music_folder_repository.dart';
import 'package:linthra/data/repositories/music_library_repository_provider.dart';
import 'package:linthra/data/repositories/selected_music_folder_repository_provider.dart';
import 'package:linthra/features/library/folders_screen.dart';
import 'package:linthra/features/library/library_controller.dart';
import 'package:linthra/features/library/selected_folder_controller.dart';
import 'package:linthra/features/library/widgets/track_tile.dart';
import 'package:linthra/features/player/player_providers.dart';
import 'package:linthra/l10n/app_localizations.dart';

import '../player/fake_playback_controller.dart';

// The music folders on this device in the Folders tab.

Track _song(String uri, String title) => Track(id: uri, title: title, uri: uri);

void main() {
  late InMemoryMusicLibraryRepository library;
  late FakePlaybackController player;
  late ProviderContainer app;

  Future<void> put(List<Track> tracks) => library.upsertCatalog(
        sourceId: 'local',
        tracks: tracks,
        albums: const <Album>[],
        artists: const <Artist>[],
      );

  setUpAll(LinthraBridgeLoader.ensureReady);

  /// Lets the Rust core answer, which takes real time, and shows it.
  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pumpAndSettle();
  }

  Future<void> show(WidgetTester tester, {required List<String> roots}) async {
    library = InMemoryMusicLibraryRepository();
    player = FakePlaybackController();
    await put(<Track>[
      _song('/music/Artist/Album/10 - Last.flac', 'Last'),
      _song('/music/Artist/Album/2 - Next.flac', 'Next'),
      _song('/music/loose.mp3', 'Loose'),
    ]);
    app = ProviderContainer(overrides: <Override>[
      musicLibraryRepositoryProvider.overrideWithValue(library),
      selectedMusicFolderRepositoryProvider.overrideWithValue(
          InMemorySelectedMusicFolderRepository(initialFolders: roots)),
      playbackControllerProvider.overrideWithValue(player),
    ]);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: app,
        child: MaterialApp.router(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          routerConfig: GoRouter(routes: <RouteBase>[
            GoRoute(path: '/', builder: (_, __) => const FoldersScreen()),
          ]),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  /// Before the test ends: a folder stays cached for minutes, on a timer.
  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    app.dispose();
  }

  List<String> songs(WidgetTester tester) => <String>[
        for (final TrackTile tile
            in tester.widgetList<TrackTile>(find.byType(TrackTile)))
          tile.tracks[tile.index].title,
      ];

  testWidgets('a music folder opens down to its songs, in the order of files',
      (WidgetTester tester) async {
    await show(tester, roots: <String>['/music']);
    await tester.tap(find.text('/music'));
    await settle(tester);
    expect(find.text('music'), findsOneWidget);
    expect(find.text('On this device'), findsOneWidget);
    expect(songs(tester), <String>['Loose']);

    await tester.tap(find.text('Artist'));
    await settle(tester);
    await tester.tap(find.text('Album'));
    await settle(tester);
    expect(songs(tester), <String>['Next', 'Last']);

    await tester.tap(find.text('Next'));
    await settle(tester);
    expect(player.playedTracks.single.title, 'Next');
    await player.skipToNext();
    expect(player.playedTracks.last.title, 'Last');

    await tester.binding.handlePopRoute();
    await settle(tester);
    expect(find.text('Album'), findsOneWidget);
    await close(tester);
  });

  testWidgets('a scan that finds more shows in the folder that is open',
      (WidgetTester tester) async {
    await show(tester, roots: <String>['/music']);
    await tester.tap(find.text('/music'));
    await settle(tester);

    await put(<Track>[
      _song('/music/loose.mp3', 'Loose'),
      _song('/music/new.mp3', 'New'),
    ]);
    await app.read(libraryControllerProvider.notifier).refresh();
    await settle(tester);
    expect(songs(tester), <String>['Loose', 'New']);
    expect(find.text('Artist'), findsNothing);
    await close(tester);
  });

  testWidgets('one removed from the library while it is open closes',
      (WidgetTester tester) async {
    await show(tester, roots: <String>['/music', '/other']);
    await tester.tap(find.text('/music'));
    await settle(tester);

    await app
        .read(selectedFolderControllerProvider.notifier)
        .removeAndPersist('/music');
    await settle(tester);
    expect(find.byKey(const Key('folder_browser_contents')), findsNothing);
    expect(find.text('/other'), findsOneWidget);
    await close(tester);
  });

  testWidgets("Android's own library has no folders to open",
      (WidgetTester tester) async {
    await show(
      tester,
      roots: <String>[FolderLocation.androidMediaStoreAudio],
    );
    expect(find.byIcon(Icons.chevron_right), findsNothing);
    await tester.tap(find.text('All music on this device'));
    await settle(tester);
    expect(find.byKey(const Key('folder_browser_contents')), findsNothing);
    await close(tester);
  });
}
