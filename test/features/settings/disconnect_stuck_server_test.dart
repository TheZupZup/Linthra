import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linthra/core/models/audiobookshelf_session.dart';
import 'package:linthra/core/models/jellyfin_session.dart';
import 'package:linthra/core/models/plex_session.dart';
import 'package:linthra/core/models/subsonic_session.dart';
import 'package:linthra/core/models/webdav_session.dart';
import 'package:linthra/core/sources/audiobookshelf/audiobookshelf_api.dart';
import 'package:linthra/core/sources/jellyfin/jellyfin_api.dart';
import 'package:linthra/core/sources/plex/plex_api.dart';
import 'package:linthra/core/sources/subsonic/subsonic_api.dart';
import 'package:linthra/core/sources/subsonic/subsonic_auth.dart';
import 'package:linthra/data/repositories/audiobookshelf_session_store_provider.dart';
import 'package:linthra/data/repositories/in_memory_audiobookshelf_session_store.dart';
import 'package:linthra/data/repositories/in_memory_jellyfin_session_store.dart';
import 'package:linthra/data/repositories/in_memory_plex_session_store.dart';
import 'package:linthra/data/repositories/in_memory_subsonic_session_store.dart';
import 'package:linthra/data/repositories/in_memory_webdav_session_store.dart';
import 'package:linthra/data/repositories/jellyfin_session_store_provider.dart';
import 'package:linthra/data/repositories/plex_session_store_provider.dart';
import 'package:linthra/data/repositories/subsonic_session_store_provider.dart';
import 'package:linthra/data/repositories/webdav_session_store_provider.dart';
import 'package:linthra/features/settings/audiobookshelf/audiobookshelf_settings_controller.dart';
import 'package:linthra/features/settings/audiobookshelf/audiobookshelf_settings_providers.dart';
import 'package:linthra/features/settings/audiobookshelf/audiobookshelf_settings_section.dart';
import 'package:linthra/features/settings/jellyfin/jellyfin_settings_controller.dart';
import 'package:linthra/features/settings/jellyfin/jellyfin_settings_providers.dart';
import 'package:linthra/features/settings/jellyfin/jellyfin_settings_section.dart';
import 'package:linthra/features/settings/plex/plex_settings_controller.dart';
import 'package:linthra/features/settings/plex/plex_settings_providers.dart';
import 'package:linthra/features/settings/plex/plex_settings_section.dart';
import 'package:linthra/features/settings/subsonic/subsonic_settings_controller.dart';
import 'package:linthra/features/settings/subsonic/subsonic_settings_providers.dart';
import 'package:linthra/features/settings/subsonic/subsonic_settings_section.dart';
import 'package:linthra/features/settings/webdav/webdav_settings_controller.dart';
import 'package:linthra/features/settings/webdav/webdav_settings_providers.dart';
import 'package:linthra/features/settings/webdav/webdav_settings_section.dart';
import 'package:linthra/features/settings/webdav/webdav_settings_state.dart';

import '../../core/sources/audiobookshelf/fake_audiobookshelf_client.dart';
import '../../core/sources/jellyfin/fake_jellyfin_client.dart';
import '../../core/sources/plex/fake_plex_client.dart';
import '../../core/sources/subsonic/fake_subsonic_client.dart';
import '../../core/sources/webdav/fake_webdav_client.dart';
import 'jellyfin/fake_jellyfin_authenticator.dart';

// Every provider's card can be disconnected whatever its state: while a server
// that never answers is being tested or signed in to, while the keyring is
// still saving the sign-in, after a failure, and once connected. What was let
// go of must never come back on its own.

const String _url = 'https://music.example.com';

/// Lets calls through until [hold] is set, then parks each one until released.
class _Gate {
  bool hold = false;
  final List<Completer<void>> _parked = <Completer<void>>[];

  bool get isParking => _parked.isNotEmpty;

  Future<void> pass() async {
    if (!hold) return;
    final Completer<void> gate = Completer<void>();
    _parked.add(gate);
    await gate.future;
  }

  void release() {
    hold = false;
    for (final Completer<void> gate in _parked) {
      gate.complete();
    }
    _parked.clear();
  }
}

/// One provider, driven the same way as the others.
abstract class _Provider {
  final _Gate server = _Gate();
  final _Gate keyringRead = _Gate();
  final _Gate keyringWrite = _Gate();
  Object? saved;

  List<Override> get overrides;
  Widget get section;

  /// The card's button once connected.
  String get connectedLabel => 'Sign out & clear';

  Future<bool> test(ProviderContainer app);
  Future<bool> signIn(ProviderContainer app);
  Future<void> disconnect(ProviderContainer app);
  ({bool busy, bool connected, String? error}) state(ProviderContainer app);

  Future<T?> read<T>() async {
    final Object? found = saved;
    await keyringRead.pass();
    return found as T?;
  }

  Future<void> write(Object session) async {
    await keyringWrite.pass();
    saved = session;
  }

  Future<void> clear() async => saved = null;
}

class _SubsonicStore extends InMemorySubsonicSessionStore {
  _SubsonicStore(this.p);
  final _Provider p;
  @override
  Future<SubsonicSession?> read() => p.read<SubsonicSession>();
  @override
  Future<void> write(SubsonicSession session) => p.write(session);
  @override
  Future<void> clear() => p.clear();
}

class _SubsonicClient extends FakeSubsonicClient {
  _SubsonicClient(this.server);
  final _Gate server;
  @override
  Future<SubsonicServerInfo> ping(
    String baseUrl, {
    required String username,
    required SubsonicCredentials credentials,
  }) async {
    await server.pass();
    return super.ping(baseUrl, username: username, credentials: credentials);
  }
}

class _Subsonic extends _Provider {
  @override
  List<Override> get overrides => <Override>[
        subsonicClientProvider.overrideWithValue(_SubsonicClient(server)),
        subsonicSessionStoreProvider.overrideWithValue(_SubsonicStore(this)),
      ];
  @override
  Widget get section => const SubsonicSettingsSection();
  SubsonicSettingsController _controller(ProviderContainer app) =>
      app.read(subsonicSettingsControllerProvider.notifier);
  @override
  Future<bool> test(ProviderContainer app) =>
      _controller(app).testConnection(url: _url, username: 'a', password: 'p');
  @override
  Future<bool> signIn(ProviderContainer app) =>
      _controller(app).signIn(url: _url, username: 'a', password: 'p');
  @override
  Future<void> disconnect(ProviderContainer app) => _controller(app).clear();
  @override
  ({bool busy, bool connected, String? error}) state(ProviderContainer app) {
    final s = app.read(subsonicSettingsControllerProvider);
    return (busy: s.isBusy, connected: s.isConnected, error: s.errorMessage);
  }
}

class _JellyfinStore extends InMemoryJellyfinSessionStore {
  _JellyfinStore(this.p);
  final _Provider p;
  @override
  Future<JellyfinSession?> read() => p.read<JellyfinSession>();
  @override
  Future<void> write(JellyfinSession session) => p.write(session);
  @override
  Future<void> clear() => p.clear();
}

class _JellyfinAuthenticator extends FakeJellyfinAuthenticator {
  _JellyfinAuthenticator(this.server);
  final _Gate server;
  @override
  Future<JellyfinServerInfo> testConnection(String rawUrl) async {
    await server.pass();
    return super.testConnection(rawUrl);
  }

  @override
  Future<JellyfinSession> signIn({
    required String rawUrl,
    required String username,
    required String password,
    JellyfinServerInfo? serverInfo,
  }) async {
    await server.pass();
    return super.signIn(
      rawUrl: rawUrl,
      username: username,
      password: password,
      serverInfo: serverInfo,
    );
  }
}

class _Jellyfin extends _Provider {
  @override
  List<Override> get overrides => <Override>[
        jellyfinAuthenticatorProvider
            .overrideWithValue(_JellyfinAuthenticator(server)),
        jellyfinClientProvider.overrideWithValue(FakeJellyfinClient()),
        jellyfinSessionStoreProvider.overrideWithValue(_JellyfinStore(this)),
      ];
  @override
  Widget get section => const JellyfinSettingsSection();
  JellyfinSettingsController _controller(ProviderContainer app) =>
      app.read(jellyfinSettingsControllerProvider.notifier);
  @override
  Future<bool> test(ProviderContainer app) =>
      _controller(app).testConnection(_url);
  @override
  Future<bool> signIn(ProviderContainer app) =>
      _controller(app).signIn(url: _url, username: 'a', password: 'p');
  @override
  Future<void> disconnect(ProviderContainer app) => _controller(app).clear();
  @override
  ({bool busy, bool connected, String? error}) state(ProviderContainer app) {
    final s = app.read(jellyfinSettingsControllerProvider);
    return (busy: s.isBusy, connected: s.isConnected, error: s.errorMessage);
  }
}

class _AbsStore extends InMemoryAudiobookshelfSessionStore {
  _AbsStore(this.p);
  final _Provider p;
  @override
  Future<AudiobookshelfSession?> read() => p.read<AudiobookshelfSession>();
  @override
  Future<void> write(AudiobookshelfSession session) => p.write(session);
  @override
  Future<void> clear() => p.clear();
}

class _AbsClient extends FakeAudiobookshelfClient {
  _AbsClient(this.server)
      : super(
          serverStatus: const AudiobookshelfServerStatus(
            serverVersion: '2.17.0',
            isInitialized: true,
          ),
          authResult: const AudiobookshelfAuthResult(
            userId: 'user-1',
            accessToken: 'tok-1',
            userName: 'a',
          ),
        );
  final _Gate server;
  @override
  Future<AudiobookshelfServerStatus> fetchServerStatus(String baseUrl) async {
    await server.pass();
    return super.fetchServerStatus(baseUrl);
  }
}

class _Audiobookshelf extends _Provider {
  @override
  List<Override> get overrides => <Override>[
        audiobookshelfClientProvider.overrideWithValue(_AbsClient(server)),
        audiobookshelfSessionStoreProvider.overrideWithValue(_AbsStore(this)),
      ];
  @override
  Widget get section => const AudiobookshelfSettingsSection();
  AudiobookshelfSettingsController _controller(ProviderContainer app) =>
      app.read(audiobookshelfSettingsControllerProvider.notifier);
  @override
  Future<bool> test(ProviderContainer app) =>
      _controller(app).testConnection(_url);
  @override
  Future<bool> signIn(ProviderContainer app) =>
      _controller(app).signIn(url: _url, username: 'a', password: 'p');
  @override
  Future<void> disconnect(ProviderContainer app) => _controller(app).clear();
  @override
  ({bool busy, bool connected, String? error}) state(ProviderContainer app) {
    final s = app.read(audiobookshelfSettingsControllerProvider);
    return (busy: s.isBusy, connected: s.isConnected, error: s.errorMessage);
  }
}

class _PlexStore extends InMemoryPlexSessionStore {
  _PlexStore(this.p);
  final _Provider p;
  @override
  Future<PlexSession?> read() => p.read<PlexSession>();
  @override
  Future<void> write(PlexSession session) => p.write(session);
  @override
  Future<void> clear() => p.clear();
}

class _PlexClient extends FakePlexClient {
  _PlexClient(this.server);
  final _Gate server;
  @override
  Future<PlexServerIdentity> fetchIdentity({
    required String baseUrl,
    required String token,
  }) async {
    await server.pass();
    return super.fetchIdentity(baseUrl: baseUrl, token: token);
  }
}

class _Plex extends _Provider {
  @override
  List<Override> get overrides => <Override>[
        plexClientProvider.overrideWithValue(_PlexClient(server)),
        plexSessionStoreProvider.overrideWithValue(_PlexStore(this)),
      ];
  @override
  Widget get section => const PlexSettingsSection();
  @override
  String get connectedLabel => 'Disconnect Plex';
  PlexSettingsController _controller(ProviderContainer app) =>
      app.read(plexSettingsControllerProvider.notifier);
  @override
  Future<bool> test(ProviderContainer app) =>
      _controller(app).testConnection(url: _url, token: 't');
  @override
  Future<bool> signIn(ProviderContainer app) =>
      _controller(app).connect(url: _url, token: 't');
  @override
  Future<void> disconnect(ProviderContainer app) =>
      _controller(app).disconnect();
  @override
  ({bool busy, bool connected, String? error}) state(ProviderContainer app) {
    final s = app.read(plexSettingsControllerProvider);
    return (busy: s.isBusy, connected: s.isConnected, error: s.errorMessage);
  }
}

class _WebDavStore extends InMemoryWebDavSessionStore {
  _WebDavStore(this.p);
  final _Provider p;
  @override
  Future<WebDavSession?> read() => p.read<WebDavSession>();
  @override
  Future<void> write(WebDavSession session) => p.write(session);
  @override
  Future<void> clear() => p.clear();
}

class _WebDav extends _Provider {
  late final FakeWebDavServer _nas = FakeWebDavServer()
    ..before = (_) => server.pass();
  @override
  List<Override> get overrides => <Override>[
        webDavClientFactoryProvider.overrideWithValue(_nas.connect),
        webDavSessionStoreProvider.overrideWithValue(_WebDavStore(this)),
      ];
  @override
  Widget get section => const WebDavSettingsSection();
  WebDavSettingsController _controller(ProviderContainer app) =>
      app.read(webDavSettingsControllerProvider.notifier);

  /// WebDAV has the one button.
  @override
  Future<bool> test(ProviderContainer app) => signIn(app);
  @override
  Future<bool> signIn(ProviderContainer app) async =>
      await _controller(app).connect(url: _url, username: 'a', password: 'p') ==
      WebDavConnectResult.connected;
  @override
  Future<void> disconnect(ProviderContainer app) => _controller(app).clear();
  @override
  ({bool busy, bool connected, String? error}) state(ProviderContainer app) {
    final s = app.read(webDavSettingsControllerProvider);
    return (busy: s.isBusy, connected: s.isConnected, error: s.errorMessage);
  }
}

void main() {
  final Map<String, _Provider Function()> providers =
      <String, _Provider Function()>{
    'Subsonic': _Subsonic.new,
    'Jellyfin': _Jellyfin.new,
    'Audiobookshelf': _Audiobookshelf.new,
    'Plex': _Plex.new,
    'WebDAV': _WebDav.new,
  };

  for (final MapEntry<String, _Provider Function()> entry
      in providers.entries) {
    group(entry.key, () {
      late _Provider p;
      late ProviderContainer app;

      setUp(() {
        p = entry.value();
        app = ProviderContainer(overrides: p.overrides);
        addTearDown(app.dispose);
      });

      void expectDisconnected() {
        final s = p.state(app);
        expect(s.busy, isFalse);
        expect(s.connected, isFalse);
        expect(s.error, isNull);
      }

      test('a test the server never answers can be dropped', () async {
        p.state(app);
        await pumpEventQueue();
        p.server.hold = true;
        final Future<bool> testing = p.test(app);
        await pumpEventQueue();
        expect(p.state(app).busy, isTrue);

        await p.disconnect(app);
        expectDisconnected();

        p.server.release();
        expect(await testing, isFalse);
        expectDisconnected();
      });

      test('a sign-in the server never answers can be dropped and tried again',
          () async {
        p.state(app);
        await pumpEventQueue();
        p.server.hold = true;
        final Future<bool> stuck = p.signIn(app);
        await pumpEventQueue();
        expect(p.state(app).busy, isTrue);

        await p.disconnect(app);
        expectDisconnected();

        // The first attempt is still out there while the second succeeds.
        p.server.hold = false;
        expect(await p.signIn(app), isTrue);
        final Object? session = p.saved;
        expect(session, isNotNull);

        p.server.release();
        expect(await stuck, isFalse);
        await pumpEventQueue();
        expect(p.state(app).connected, isTrue);
        expect(p.saved, same(session));
      });

      test('a late answer to a dropped sign-in saves nothing', () async {
        p.state(app);
        await pumpEventQueue();
        p.server.hold = true;
        final Future<bool> stuck = p.signIn(app);
        await pumpEventQueue();
        await p.disconnect(app);

        p.server.release();
        expect(await stuck, isFalse);
        await pumpEventQueue();
        expectDisconnected();
        expect(p.saved, isNull);
      });

      test('disconnecting while the keyring saves leaves nothing saved',
          () async {
        p.state(app);
        await pumpEventQueue();
        p.keyringWrite.hold = true;
        final Future<bool> stuck = p.signIn(app);
        await pumpEventQueue();
        expect(p.keyringWrite.isParking, isTrue);

        final Future<void> disconnecting = p.disconnect(app);
        // At once, without waiting for the keyring.
        expectDisconnected();

        p.keyringWrite.release();
        expect(await stuck, isFalse);
        await disconnecting;
        await pumpEventQueue();
        expectDisconnected();
        expect(p.saved, isNull);
      });

      test('a sign-in started while that clear waits still goes through',
          () async {
        p.state(app);
        await pumpEventQueue();
        p.keyringWrite.hold = true;
        final Future<bool> stuck = p.signIn(app);
        await pumpEventQueue();
        final Future<void> disconnecting = p.disconnect(app);
        final Future<bool> retry = p.signIn(app);
        await pumpEventQueue();
        expect(p.state(app).busy, isTrue);

        p.keyringWrite.release();
        expect(await stuck, isFalse);
        await disconnecting;
        expect(await retry, isTrue);
        await pumpEventQueue();
        expect(p.state(app).connected, isTrue);
        expect(p.saved, isNotNull);
      });

      test('a slow startup restore does not bring back a disconnected server',
          () async {
        expect(await p.signIn(app), isTrue);
        final ProviderContainer next = ProviderContainer(
          overrides: p.overrides,
        );
        addTearDown(next.dispose);
        app = next;
        p.keyringRead.hold = true;
        p.state(app);
        await pumpEventQueue();
        await p.disconnect(app);
        expect(p.saved, isNull);

        p.keyringRead.release();
        await pumpEventQueue();
        expectDisconnected();
      });

      testWidgets('the card offers it while connecting, and once connected',
          (WidgetTester tester) async {
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: app,
            child: MaterialApp(
              home: Scaffold(body: SingleChildScrollView(child: p.section)),
            ),
          ),
        );
        await tester.pump();
        final Finder disconnect =
            find.widgetWithText(OutlinedButton, 'Disconnect');
        // Nothing to disconnect from yet.
        expect(disconnect, findsNothing);

        p.server.hold = true;
        final Future<bool> stuck = p.signIn(app);
        await tester.pump();
        await tester.ensureVisible(disconnect);
        await tester.tap(disconnect);
        await tester.pump();
        expect(p.state(app).busy, isFalse);
        expect(find.text('Disconnected. You can try again.'), findsOneWidget);
        expect(disconnect, findsNothing);
        p.server.release();
        await tester.pump();
        expect(await stuck, isFalse);

        final Future<bool> retry = p.signIn(app);
        await tester.pump();
        await tester.pump();
        expect(await retry, isTrue);
        await tester.pump();
        expect(
          tester
              .widget<OutlinedButton>(
                find.widgetWithText(OutlinedButton, p.connectedLabel),
              )
              .onPressed,
          isNotNull,
        );
      });
    });
  }
}
