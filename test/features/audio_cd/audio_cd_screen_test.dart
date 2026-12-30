import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:linthra/app/routes.dart';
import 'package:linthra/core/models/track.dart';
import 'package:linthra/core/services/optical/cdrom_toc_source.dart';
import 'package:linthra/data/repositories/music_library_repository_provider.dart';
import 'package:linthra/data/repositories/optical_media_provider.dart';
import 'package:linthra/features/audio_cd/audio_cd_screen.dart';
import 'package:linthra/features/library/library_screen.dart';
import 'package:linthra/features/player/player_providers.dart';
import 'package:linthra/features/player/widgets/now_playing_actions.dart';
import 'package:linthra/l10n/app_localizations.dart';
import 'package:linthra/shared/widgets/loading_indicator.dart';

import '../../support/fake_optical_drives.dart';
import '../library/fake_music_library_repository.dart';
import '../player/fake_playback_controller.dart';

void main() {
  late FakeOpticalDrives drives;
  late FakePlaybackController player;

  setUp(() {
    drives = FakeOpticalDrives();
    player = FakePlaybackController();
  });

  Future<void> pump(
    WidgetTester tester, {
    List<Track> library = const <Track>[],
    Locale locale = const Locale('en'),
  }) async {
    final GoRouter router = GoRouter(
      initialLocation: AppRoutes.library,
      routes: <RouteBase>[
        GoRoute(
          path: AppRoutes.library,
          builder: (_, __) => const LibraryScreen(),
        ),
        GoRoute(
          path: '${AppRoutes.audioCd}/:drive',
          builder: (_, GoRouterState state) =>
              AudioCdScreen(driveId: state.pathParameters['drive']!),
        ),
        GoRoute(path: AppRoutes.player, builder: (_, __) => const Scaffold()),
      ],
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: <Override>[
          opticalMediaServiceProvider.overrideWithValue(drives),
          audioCdTocServiceProvider.overrideWithValue(drives.contents),
          musicLibraryRepositoryProvider.overrideWithValue(
            FakeMusicLibraryRepository(tracks: library),
          ),
          playbackControllerProvider.overrideWithValue(player),
        ],
        child: MaterialApp.router(
          locale: locale,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          routerConfig: router,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> open(WidgetTester tester) async {
    await tester.tap(find.text('Audio CD'));
    await tester.pumpAndSettle();
  }

  testWidgets('the library shows the disc while it is in the drive',
      (tester) async {
    await pump(tester);
    expect(find.text('Audio CD'), findsNothing);

    drives.insert(audioCd('one'));
    await tester.pumpAndSettle();
    expect(find.text('Audio CD'), findsOneWidget);
    // Which is no reason to spin it up.
    expect(drives.reads, isEmpty);

    drives.eject();
    await tester.pumpAndSettle();
    expect(find.text('Audio CD'), findsNothing);
  });

  testWidgets('a disc already in at launch shows above the songs',
      (tester) async {
    drives.insert(audioCd('one'));
    await pump(
      tester,
      library: const <Track>[Track(id: 'a', title: 'Alpha', uri: '/a.flac')],
    );
    expect(find.text('Audio CD'), findsOneWidget);
    expect(find.text('Alpha'), findsOneWidget);
  });

  testWidgets('two drives are told apart', (tester) async {
    drives
      ..insert(audioCd('one'))
      ..insert(audioCd('two', drive: '/dev/sr1', title: 'Second'));
    await pump(tester);
    expect(find.text('In the drive sr0'), findsOneWidget);
    await tester.tap(find.text('In the drive sr1'));
    await tester.pumpAndSettle();
    expect(find.text('Second'), findsOneWidget);
    expect(drives.reads, <String>['/dev/sr1']);
  });

  testWidgets('a disc lists its tracks, and a tap plays it from there',
      (tester) async {
    drives.insert(
      audioCd(
        'one',
        title: 'Discovery',
        artist: 'Daft Punk',
        titles: <String>['One More Time', 'Aerodynamic'],
      ),
    );
    await pump(tester);
    await open(tester);
    expect(find.text('Discovery'), findsOneWidget);
    expect(find.text('Daft Punk'), findsOneWidget);
    expect(find.text('3 songs • 10 min'), findsOneWidget);
    expect(find.text('Track 03'), findsOneWidget);

    await tester.tap(find.text('Aerodynamic'));
    await tester.pumpAndSettle();
    expect(player.state.currentTrack?.uri, 'cdda:one/2');
    expect(player.state.hasPrevious, isTrue);
    expect(
      player.state.upNext.map((Track t) => t.uri),
      <String>['cdda:one/3'],
    );
  });

  testWidgets('a track can be queued, and not kept in a playlist',
      (tester) async {
    drives.insert(audioCd('one'));
    await pump(tester);
    await open(tester);
    await tester.tap(find.byTooltip('More actions').at(1));
    await tester.pumpAndSettle();
    expect(find.text('Add to playlist'), findsNothing);
    await tester.tap(find.text('Add to queue'));
    await tester.pumpAndSettle();
    expect(
      player.addAllToQueueCalls.single.map((Track t) => t.uri),
      <String>['cdda:one/2'],
    );
  });

  testWidgets('the page follows the drive', (tester) async {
    drives.insert(audioCd('one', title: 'First'));
    await pump(tester);
    await open(tester);
    expect(find.text('First'), findsOneWidget);

    drives.eject();
    await tester.pumpAndSettle();
    expect(find.text('No disc in the drive'), findsOneWidget);
    expect(find.text('Track 01'), findsNothing);

    drives.insert(audioCd('two', title: 'Second'));
    await tester.pumpAndSettle();
    expect(find.text('Second'), findsOneWidget);
  });

  testWidgets('a disc read too late never shows as the one in the drive',
      (tester) async {
    drives.holdsReads = Completer<void>();
    drives.insert(audioCd('one', title: 'First'));
    await pump(tester);
    await tester.tap(find.text('Audio CD'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(LoadingIndicator), findsOneWidget);

    drives.eject();
    await tester.pumpAndSettle();
    drives.holdsReads!.complete();
    await tester.pumpAndSettle();
    expect(find.text('First'), findsNothing);
    expect(find.text('No disc in the drive'), findsOneWidget);
  });

  testWidgets('a disc that could not be read can be tried again',
      (tester) async {
    drives
      ..trouble['/dev/sr0'] = CdromTocFailure.unreadable
      ..insert(audioCd('one'));
    await pump(tester);
    await open(tester);
    expect(find.text("Couldn't read this disc"), findsOneWidget);

    drives.trouble.clear();
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(find.text('Track 01'), findsOneWidget);
    expect(drives.reads, hasLength(2));
  });

  testWidgets('what the disc does not name is named in French', (tester) async {
    drives.insert(audioCd('one'));
    await pump(tester, locale: const Locale('fr'));
    await tester.tap(find.text('CD audio'));
    await tester.pumpAndSettle();
    expect(find.text('Piste 01'), findsOneWidget);
    expect(find.text('3 titres • 10 min'), findsOneWidget);
  });

  testWidgets('a CD song is no favourite, and joins no playlist',
      (tester) async {
    bool isEnabled(IconData icon) =>
        tester
            .widget<IconButton>(find.widgetWithIcon(IconButton, icon))
            .onPressed !=
        null;
    for (final (String uri, bool canKeep) in <(String, bool)>[
      ('cdda:one/1', false),
      ('/music/a.flac', true),
    ]) {
      final Track track = Track(id: uri, title: 'A', uri: uri);
      await tester.pumpWidget(
        ProviderScope(
          key: ValueKey<String>(uri),
          overrides: <Override>[
            playbackControllerProvider.overrideWithValue(player),
          ],
          child: MaterialApp(
            home: Scaffold(body: NowPlayingActions(track: track)),
          ),
        ),
      );
      await tester.pump();
      expect(isEnabled(Icons.favorite_border), canKeep, reason: uri);
      expect(isEnabled(Icons.playlist_add), canKeep, reason: uri);
      expect(isEnabled(Icons.queue_music_outlined), isTrue, reason: uri);
    }
  });
}
