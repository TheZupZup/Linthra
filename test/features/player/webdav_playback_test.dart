import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linthra/core/models/playback_state.dart';
import 'package:linthra/core/models/track.dart';
import 'package:linthra/core/models/webdav_session.dart';
import 'package:linthra/core/native/api/webdav.dart';
import 'package:linthra/core/native/linthra_bridge.dart';
import 'package:linthra/core/services/playable_uri_resolver.dart';
import 'package:linthra/core/sources/webdav/webdav_exception.dart';
import 'package:linthra/data/repositories/in_memory_webdav_session_store.dart';
import 'package:linthra/data/repositories/webdav_scan_records.dart';
import 'package:linthra/data/repositories/webdav_session_store_provider.dart';
import 'package:linthra/features/player/player_providers.dart';
import 'package:linthra/features/settings/webdav/webdav_settings_controller.dart';
import 'package:linthra/features/settings/webdav/webdav_settings_providers.dart';

import '../../core/sources/webdav/fake_webdav_client.dart';
import 'fake_playback_controller.dart';

// What signing in, out and elsewhere does to the songs of a WebDAV server that
// play or are about to.

const Track _track = Track(id: 'a', title: 'A', uri: 'webdav:A/01.flac');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late FakeWebDavServer server;
  late InMemoryWebDavSessionStore store;
  late ProviderContainer app;

  ProviderContainer start({List<Override> also = const <Override>[]}) {
    final ProviderContainer app = ProviderContainer(overrides: <Override>[
      webDavClientFactoryProvider.overrideWithValue(server.connect),
      webDavSessionStoreProvider.overrideWithValue(store),
      webDavIndexFileProvider.overrideWithValue(
        () async => '/nowhere/webdav_index.sqlite',
      ),
      ...also,
    ]);
    addTearDown(app.dispose);
    return app;
  }

  setUp(() async {
    await LinthraBridgeLoader.ensureReady();
    server = FakeWebDavServer();
    store = InMemoryWebDavSessionStore();
    app = start();
  });

  WebDavSettingsController settings() =>
      app.read(webDavSettingsControllerProvider.notifier);

  Future<void> signIn({String username = 'alice', String password = 'p'}) =>
      settings().connect(
        url: 'https://nas.example.com/dav',
        username: username,
        password: password,
      );

  /// The client songs play through now.
  FakeWebDavClient playing() =>
      app.read(webDavClientProvider)! as FakeWebDavClient;

  test('a song plays through the router once signed in', () async {
    final PlayableUriResolver router = app.read(remoteSourceRouterProvider);
    await expectLater(
      router.resolve(_track),
      throwsA(isA<PlaybackResolutionException>().having(
        (PlaybackResolutionException e) => e.kind,
        'kind',
        PlaybackResolutionErrorKind.notSignedIn,
      )),
    );
    await signIn();
    await router.resolve(_track);
    expect(server.opened, <String>['A/01.flac']);
  });

  test('choosing another folder leaves the song that plays alone', () async {
    await signIn();
    final FakeWebDavClient client = playing();
    await settings().chooseMusicFolder('Music', label: 'Music');
    expect(client.closed, isFalse);
    expect(playing(), same(client));
    expect(app.read(webDavMusicSourceProvider)!.session.musicFolder, 'Music');
  });

  test('a sign-in that fails leaves it alone too', () async {
    await signIn();
    final FakeWebDavClient client = playing();
    server.refuse = (WebDavSession session) => session.username == 'bob'
        ? const WebDavException(WebdavProblem.loginRefused)
        : null;
    await signIn(username: 'bob');
    expect(client.closed, isFalse);
    expect(playing(), same(client));
  });

  test('the server is told when the song waits for sound', () async {
    final FakePlaybackController player = FakePlaybackController();
    app = start(also: <Override>[
      playbackControllerProvider.overrideWithValue(player),
    ]);
    app.read(webDavPlaybackProvider);
    Future<void> emit(PlaybackStatus status, {bool plays = true}) {
      player.emit(PlaybackState(
        status: status,
        currentTrack: _track,
        playWhenReady: plays,
      ));
      return pumpEventQueue();
    }

    // Signed out, there is nobody to tell.
    await emit(PlaybackStatus.loading);
    await signIn();
    await emit(PlaybackStatus.loading);
    await emit(PlaybackStatus.playing);
    await emit(PlaybackStatus.buffering);
    await emit(PlaybackStatus.buffering, plays: false);
    expect(playing().waits, <bool>[true, false, true, false]);
  });

  test('signing out ends it at once', () async {
    await signIn();
    final FakeWebDavClient client = playing();
    await settings().clear();
    // Nothing asked for the client since.
    expect(client.closed, isTrue);
    expect(app.read(webDavClientProvider), isNull);
  });

  test('a new password makes a new connection', () async {
    await signIn();
    final FakeWebDavClient client = playing();
    await signIn(password: 'q');
    expect(playing(), isNot(same(client)));
    expect(client.closed, isTrue);
  });

  test('a prepared song is not played after a new sign-in', () async {
    await signIn();
    await app.read(remoteStreamPrebuffererProvider).preload(_track);
    expect(server.opened, hasLength(1));
    await signIn(password: 'q');

    await app.read(remoteCacheResolverProvider).resolve(_track);

    // Its address ended with the client that gave it.
    expect(server.opened, hasLength(2));
  });

  test('nor is one the player was given ahead of its turn', () async {
    await signIn();
    final int? stream =
        await app.read(remoteStreamPrebuffererProvider).openAhead(
              _track,
              startsIn: const Duration(seconds: 9),
              open: (_) async {},
            );
    expect(stream, isNotNull);
    // The same account, but the old address is gone with its client.
    await signIn(password: 'q');
    final FakeWebDavClient client = playing();
    server.opened.clear();
    await app.read(remoteCacheResolverProvider).resolve(_track);
    expect(server.opened, <String>['A/01.flac']);
    expect(client.closed, isFalse);
  });

  test('a prepared song is played without asking again', () async {
    await signIn();
    await app.read(remoteStreamPrebuffererProvider).preload(_track);
    await app.read(remoteCacheResolverProvider).resolve(_track);
    expect(server.opened, hasLength(1));
  });

  test('a server that is down is not asked for every song', () async {
    await signIn();
    server.refuse = (_) => const WebDavException(WebdavProblem.timedOut);
    final PlayableUriResolver router = app.read(remoteSourceRouterProvider);
    for (int i = 0; i < 2; i++) {
      await expectLater(
        router.resolve(_track),
        throwsA(isA<PlaybackResolutionException>()),
      );
    }
    // The first song, and its one quick retry.
    expect(server.opened, hasLength(2));
  });
}
