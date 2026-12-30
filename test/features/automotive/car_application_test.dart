import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linthra/app/car_application.dart';
import 'package:linthra/app/linthra_app.dart';
import 'package:linthra/core/lifecycle/app_visibility.dart';
import 'package:linthra/core/models/playlist.dart';
import 'package:linthra/core/models/subsonic_session.dart';
import 'package:linthra/core/models/track.dart';
import 'package:linthra/core/services/connectivity_service.dart';
import 'package:linthra/core/services/notification_permission.dart';
import 'package:linthra/data/repositories/download_repository_provider.dart';
import 'package:linthra/data/repositories/in_memory_subsonic_session_store.dart';
import 'package:linthra/data/repositories/music_library_repository_provider.dart';
import 'package:linthra/data/repositories/playlist_repository_provider.dart';
import 'package:linthra/data/repositories/subsonic_session_store_provider.dart';
import 'package:linthra/features/automotive/app_car_session.dart';
import 'package:linthra/features/library/library_controller.dart';
import 'package:linthra/features/library/remote_library_refresher.dart';
import 'package:linthra/features/playlists/kept_playlists.dart';
import 'package:linthra/features/settings/source/provider_summary_cards.dart';
import 'package:linthra/features/settings/source/resume_library_syncs.dart';
import 'package:linthra/features/settings/subsonic/subsonic_settings_section.dart';
import 'package:linthra/l10n/app_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../library/fake_music_library_repository.dart';

const Track _song = Track(id: '1', title: 'Song', uri: 'subsonic:1');

class _Network implements ConnectivityService {
  final StreamController<NetworkStatus> _status =
      StreamController<NetworkStatus>.broadcast();

  void go(NetworkStatus status) => _status.add(status);

  @override
  Stream<NetworkStatus> get statusStream => _status.stream;

  @override
  Future<NetworkStatus> currentStatus() async => NetworkStatus.offline;
}

class _Refresher implements RemoteLibraryRefresher {
  int refreshes = 0;

  @override
  Future<void> refresh({bool force = false}) async => refreshes++;
}

final AppLocalizations _l10n = lookupAppLocalizations(const Locale('en'));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  group('the car session', () {
    late _Network network;
    late _Refresher refresher;
    late int resumed;
    late List<Track> tracks;

    ProviderContainer container({SubsonicSession? session}) {
      final ProviderContainer container =
          ProviderContainer(overrides: <Override>[
        connectivityServiceProvider.overrideWithValue(network),
        remoteLibraryRefresherProvider.overrideWithValue(refresher),
        resumeLibrarySyncsProvider.overrideWithValue(() => resumed++),
        musicLibraryRepositoryProvider
            .overrideWithValue(FakeMusicLibraryRepository(tracks: tracks)),
        subsonicSessionStoreProvider.overrideWithValue(
            InMemorySubsonicSessionStore(initialSession: session)),
      ]);
      addTearDown(container.dispose);
      return container;
    }

    AppCarSession start(ProviderContainer container) {
      final AppCarSession car = AppCarSession(
        container,
        labels: carLabelsFor(_l10n),
        settle: const Duration(milliseconds: 20),
      );
      addTearDown(car.dispose);
      return car;
    }

    setUp(() {
      network = _Network();
      refresher = _Refresher();
      resumed = 0;
      tracks = <Track>[];
    });

    test('needs a sign-in only with no account and nothing to play', () async {
      expect(await start(container()).needsSignIn(), isTrue);

      const SubsonicSession session = SubsonicSession(
        baseUrl: 'https://music.example.org',
        username: 'me',
        token: 't',
        salt: 's',
      );
      expect(await start(container(session: session)).needsSignIn(), isFalse);

      tracks.add(_song);
      expect(await start(container()).needsSignIn(), isFalse);
    });

    test('tells the car once for a run of changes', () async {
      final ProviderContainer app = container();
      final AppCarSession car = start(app);
      int changes = 0;
      car.changes.listen((_) => changes++);
      await Future<void>.delayed(const Duration(milliseconds: 80));
      changes = 0;

      tracks.add(_song);
      final LibraryController library =
          app.read(libraryControllerProvider.notifier);
      await library.refresh();
      await library.refresh();
      await library.refresh();
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(changes, 1);
    });

    // The ignition starts Linthra before the car has a connection.
    test('refreshes when the car gets online, once', () async {
      start(container());
      network.go(NetworkStatus.offline);
      await pumpEventQueue();
      expect(refresher.refreshes, 0);

      network.go(NetworkStatus.mobile);
      network.go(NetworkStatus.wifi);
      await pumpEventQueue();
      expect(refresher.refreshes, 1);
      expect(resumed, 1);

      network.go(NetworkStatus.offline);
      network.go(NetworkStatus.mobile);
      await pumpEventQueue();
      expect(refresher.refreshes, 2);
    });

    test('nothing counts as on screen until the settings open', () async {
      final ProviderContainer app = container();
      final AppCarSession car = start(app);
      car.didChangeAppLifecycleState(AppLifecycleState.detached);
      expect(app.read(appVisibilityProvider), isFalse);
      car.didChangeAppLifecycleState(AppLifecycleState.resumed);
      expect(app.read(appVisibilityProvider), isTrue);
    });
  });

  group('the settings', () {
    Future<ProviderContainer> pump(
      WidgetTester tester, {
      Size size = const Size(1024, 768),
    }) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final ProviderContainer container = ProviderContainer(
        overrides: <Override>[
          ...carApplicationOverrides,
          musicLibraryRepositoryProvider.overrideWithValue(
              FakeMusicLibraryRepository(tracks: const <Track>[_song])),
        ],
      );
      addTearDown(container.dispose);
      await tester.pumpWidget(UncontrolledProviderScope(
        container: container,
        child: const LinthraApp(),
      ));
      await tester.pumpAndSettle();
      return container;
    }

    testWidgets(
        'open on the servers, without the welcome pages or phone-only '
        'sources', (WidgetTester tester) async {
      await pump(tester);
      expect(find.byType(SubsonicProviderCard), findsOneWidget);
      expect(find.byType(JellyfinProviderCard), findsOneWidget);
      expect(find.byType(LocalMusicProviderCard), findsNothing);
    });

    testWidgets('don\'t offer casting from a car', (WidgetTester tester) async {
      await pump(tester);
      await tester.tap(find.byType(SubsonicProviderCard));
      await tester.pumpAndSettle();
      expect(find.byType(SubsonicSettingsSection), findsOneWidget);
      expect(
          find.widgetWithIcon(Chip, Icons.play_circle_outline), findsOneWidget);
      expect(find.widgetWithIcon(Chip, Icons.cast), findsNothing);
    });

    testWidgets('close with their own button', (WidgetTester tester) async {
      await pump(tester);
      final List<String> calls = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (MethodCall call) async {
          calls.add(call.method);
          return null;
        },
      );
      await tester.tap(find.byType(CloseButton));
      expect(calls, contains('SystemNavigator.pop'));
    });

    testWidgets('keep a playlist offline', (WidgetTester tester) async {
      final ProviderContainer container =
          await pump(tester, size: const Size(800, 1280));
      final Playlist playlist = await container
          .read(playlistRepositoryProvider)
          .createPlaylist('Road trip');
      await tester.scrollUntilVisible(find.text(_l10n.carOfflineTitle), 200,
          scrollable: find.byType(Scrollable).first);
      await tester.tap(find.text(_l10n.carOfflineTitle));
      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(SwitchListTile, 'Road trip'));
      for (int i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 5)));
      }
      expect(container.read(keptPlaylistsProvider).ids, <String>{playlist.id});
      expect(
        tester
            .widget<SwitchListTile>(
                find.widgetWithText(SwitchListTile, 'Road trip'))
            .value,
        isTrue,
      );
    });
  });

  test('a car never asks for the notification permission', () async {
    final ProviderContainer container =
        ProviderContainer(overrides: carApplicationOverrides);
    addTearDown(container.dispose);
    expect(container.read(notificationPermissionProvider),
        isNot(isA<PermissionHandlerNotificationPermission>()));
  });
}
