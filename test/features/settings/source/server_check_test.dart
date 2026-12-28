import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linthra/core/lifecycle/app_visibility.dart';
import 'package:linthra/core/models/audiobookshelf_session.dart';
import 'package:linthra/core/models/jellyfin_session.dart';
import 'package:linthra/core/models/plex_session.dart';
import 'package:linthra/core/models/subsonic_session.dart';
import 'package:linthra/core/repositories/sync_record_store.dart';
import 'package:linthra/core/sources/audiobookshelf/audiobookshelf_api.dart';
import 'package:linthra/core/sources/audiobookshelf/audiobookshelf_exception.dart';
import 'package:linthra/core/sources/jellyfin/jellyfin_exception.dart';
import 'package:linthra/core/sources/music_provider.dart';
import 'package:linthra/core/sources/plex/plex_exception.dart';
import 'package:linthra/core/sources/source_availability.dart';
import 'package:linthra/core/sources/subsonic/subsonic_account_fingerprint.dart';
import 'package:linthra/core/sources/subsonic/subsonic_exception.dart';
import 'package:linthra/data/repositories/audiobookshelf_session_store_provider.dart';
import 'package:linthra/data/repositories/in_memory_audiobookshelf_session_store.dart';
import 'package:linthra/data/repositories/in_memory_jellyfin_session_store.dart';
import 'package:linthra/data/repositories/in_memory_plex_session_store.dart';
import 'package:linthra/data/repositories/in_memory_subsonic_session_store.dart';
import 'package:linthra/data/repositories/jellyfin_session_store_provider.dart';
import 'package:linthra/data/repositories/plex_session_store_provider.dart';
import 'package:linthra/data/repositories/subsonic_session_store_provider.dart';
import 'package:linthra/data/repositories/sync_record_store_provider.dart';
import 'package:linthra/features/settings/audiobookshelf/audiobookshelf_provider_card.dart';
import 'package:linthra/features/settings/audiobookshelf/audiobookshelf_settings_providers.dart';
import 'package:linthra/features/settings/jellyfin/jellyfin_availability_controller.dart';
import 'package:linthra/features/settings/jellyfin/jellyfin_settings_controller.dart';
import 'package:linthra/features/settings/jellyfin/jellyfin_settings_providers.dart';
import 'package:linthra/features/settings/plex/plex_settings_controller.dart';
import 'package:linthra/features/settings/plex/plex_settings_providers.dart';
import 'package:linthra/features/settings/source/provider_summary_cards.dart';
import 'package:linthra/features/settings/source/server_check.dart';
import 'package:linthra/features/settings/subsonic/subsonic_settings_controller.dart';
import 'package:linthra/features/settings/subsonic/subsonic_settings_providers.dart';
import 'package:linthra/features/settings/subsonic/subsonic_sync_controller.dart';
import 'package:linthra/features/settings/subsonic/subsonic_sync_state.dart';

import '../../../core/sources/audiobookshelf/fake_audiobookshelf_client.dart';
import '../../../core/sources/jellyfin/fake_jellyfin_client.dart';
import '../../../core/sources/plex/fake_plex_client.dart';
import '../../../core/sources/subsonic/fake_subsonic_client.dart';
import '../../../support/sync_records.dart';

const String _address = 'https://music.example.com';

const SubsonicSession _subsonic = SubsonicSession(
  baseUrl: _address,
  username: 'alice',
  salt: 'salt',
  token: 'token',
);

/// Every provider connected, each to a server a test can turn off.
class _Servers {
  final _HeldSubsonic subsonic = _HeldSubsonic();
  final FakePlexClient plex = FakePlexClient();
  final FakeJellyfinClient jellyfin = FakeJellyfinClient();
  final FakeAudiobookshelfClient audiobookshelf = FakeAudiobookshelfClient(
    serverStatus: const AudiobookshelfServerStatus(serverVersion: '2.26.0'),
  );
  final InMemorySyncRecordStore pending = InMemorySyncRecordStore();

  late final List<Override> overrides = <Override>[
    subsonicClientProvider.overrideWithValue(subsonic),
    subsonicSessionStoreProvider.overrideWithValue(
      InMemorySubsonicSessionStore(initialSession: _subsonic),
    ),
    syncRecordStoreProvider(MusicProviders.subsonic).overrideWithValue(pending),
    plexClientProvider.overrideWithValue(plex),
    plexSessionStoreProvider.overrideWithValue(
      InMemoryPlexSessionStore(
        initialSession: const PlexSession(
          baseUrl: _address,
          token: 'token',
          machineIdentifier: 'fake-machine-id',
        ),
      ),
    ),
    jellyfinClientProvider.overrideWithValue(jellyfin),
    jellyfinSessionStoreProvider.overrideWithValue(
      InMemoryJellyfinSessionStore(
        initialSession: const JellyfinSession(
          baseUrl: _address,
          userId: 'user-1',
          accessToken: 'token',
          deviceId: 'device-1',
        ),
      ),
    ),
    audiobookshelfClientProvider.overrideWithValue(audiobookshelf),
    audiobookshelfSessionStoreProvider.overrideWithValue(
      InMemoryAudiobookshelfSessionStore(
        initialSession: const AudiobookshelfSession(
          baseUrl: _address,
          userId: 'user-1',
          accessToken: 'token',
          userName: 'alice',
        ),
      ),
    ),
  ];

  void turn({required bool on}) {
    subsonic.verifyError = on ? null : SubsonicException.notReachable();
    plex.identityError = on ? null : PlexException.notReachable();
    jellyfin.verifyError = on ? null : JellyfinException.notReachable();
    audiobookshelf.serverStatusError =
        on ? null : AudiobookshelfException.notReachable();
  }
}

/// A Subsonic server whose answer to a ping can be held back.
class _HeldSubsonic extends FakeSubsonicClient {
  Completer<void>? held;

  @override
  Future<void> verifySession(SubsonicSession session) async {
    await held?.future;
    return super.verifySession(session);
  }
}

const Map<String, Widget> _cards = <String, Widget>{
  'Jellyfin': JellyfinProviderCard(),
  'Navidrome': SubsonicProviderCard(),
  'Plex': PlexProviderCard(),
  'Audiobookshelf': AudiobookshelfProviderCard(),
};

Future<ProviderContainer> _show(
  WidgetTester tester,
  _Servers servers,
  Widget card, {
  List<Override> overrides = const <Override>[],
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: <Override>[...servers.overrides, ...overrides],
      child: MaterialApp(
        home: Scaffold(body: SingleChildScrollView(child: card)),
      ),
    ),
  );
  await tester.pump();
  await tester.pump();
  return ProviderScope.containerOf(tester.element(find.byWidget(card)));
}

void main() {
  for (final MapEntry<String, Widget> card in _cards.entries) {
    testWidgets(
        '${card.key}: a check mark in the accent colour when the '
        'server answers', (WidgetTester tester) async {
      await _show(tester, _Servers(), card.value);
      await tester.pumpAndSettle();

      final Icon check = tester.widget<Icon>(find.byIcon(Icons.check_circle));
      expect(
        check.color,
        Theme.of(tester.element(find.byIcon(Icons.check_circle)))
            .colorScheme
            .primary,
      );
      expect(find.text('Connected'), findsOneWidget);
      expect(find.text('Check again'), findsNothing);
    });

    testWidgets(
        '${card.key}: a server that is off is said to be, and asked '
        'again on demand', (WidgetTester tester) async {
      final _Servers servers = _Servers()..turn(on: false);
      await _show(tester, servers, card.value);
      await tester.pumpAndSettle();

      expect(find.text('Server unreachable'), findsOneWidget);
      expect(
        find.text('Is the server turned on, and can this device reach it?'),
        findsOneWidget,
      );
      expect(find.byIcon(Icons.check_circle), findsNothing);

      // Still off.
      await tester.tap(find.text('Check again'));
      await tester.pumpAndSettle();
      expect(find.text('Server unreachable'), findsOneWidget);

      servers.turn(on: true);
      await tester.tap(find.text('Check again'));
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.check_circle), findsOneWidget);
      expect(find.text('Server unreachable'), findsNothing);
    });
  }

  testWidgets('a refused sign-in is not called unreachable',
      (WidgetTester tester) async {
    final _Servers servers = _Servers();
    servers.subsonic.verifyError = SubsonicException.unauthorized();
    await _show(tester, servers, const SubsonicProviderCard());
    await tester.pumpAndSettle();

    expect(find.text('Sign-in refused'), findsOneWidget);
    expect(find.text('Server unreachable'), findsNothing);
  });

  testWidgets('nothing is claimed before the server has answered',
      (WidgetTester tester) async {
    final _Servers servers = _Servers();
    servers.subsonic.held = Completer<void>();
    await _show(tester, servers, const SubsonicProviderCard());

    expect(find.byIcon(Icons.check_circle), findsNothing);
    expect(find.byIcon(Icons.pending_outlined), findsOneWidget);

    servers.subsonic.held!.complete();
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.check_circle), findsOneWidget);
  });

  testWidgets('an answer that comes after signing out is dropped',
      (WidgetTester tester) async {
    final _Servers servers = _Servers();
    servers.subsonic.held = Completer<void>();
    final ProviderContainer app =
        await _show(tester, servers, const SubsonicProviderCard());

    unawaited(
      app.read(subsonicSettingsControllerProvider.notifier).clear(),
    );
    await tester.pump();
    servers.turn(on: false);
    servers.subsonic.held!.complete();
    await tester.pumpAndSettle();

    expect(find.text('Not connected'), findsOneWidget);
    expect(find.text('Server unreachable'), findsNothing);
  });

  testWidgets('polls while the card is on screen, and only then',
      (WidgetTester tester) async {
    final _Servers servers = _Servers();
    const Duration every = Duration(seconds: 45);
    final ProviderContainer app = await _show(
      tester,
      servers,
      const SubsonicProviderCard(),
      overrides: <Override>[
        jellyfinAvailabilityPollIntervalProvider.overrideWithValue(every),
      ],
    );
    await tester.pump();
    servers.turn(on: false);
    await tester.pump(every);
    await tester.pump();
    expect(find.text('Server unreachable'), findsOneWidget);

    // Off screen, nobody asks; back on it, at once.
    app.read(appVisibilityProvider.notifier).onHidden();
    final int asked = servers.subsonic.verifyCount;
    await tester.pump(every * 3);
    expect(servers.subsonic.verifyCount, asked);
    servers.turn(on: true);
    app.read(appVisibilityProvider.notifier).onShown();
    await tester.pump();
    await tester.pump();
    expect(find.byIcon(Icons.check_circle), findsOneWidget);

    // The card is gone: so is the poll (a timer left over fails the test).
    await tester.pumpWidget(const SizedBox());
  });

  test('a sync the outage cut short goes on once the server is back', () async {
    final _Servers servers = _Servers()..turn(on: false);
    await servers.pending.write(subsonicAccountFingerprint(_subsonic));
    final ProviderContainer app =
        ProviderContainer(overrides: servers.overrides);
    addTearDown(app.dispose);
    await app.read(subsonicSettingsControllerProvider.notifier).ensureLoaded();
    final provider = serverCheckProvider(CheckedServer.subsonic);
    app.listen(provider, (_, __) {});
    await app.read(provider.notifier).check();
    expect(app.read(provider), SourceAvailability.unreachable);
    expect(app.read(subsonicSyncControllerProvider).isSyncing, isFalse);

    servers.turn(on: true);
    final Completer<void> synced = Completer<void>();
    app.listen(subsonicSyncControllerProvider, (_, SubsonicSyncState next) {
      if (next.status == SubsonicSyncStatus.success) synced.complete();
    });
    await app.read(provider.notifier).check();
    await synced.future;

    expect(app.read(provider), SourceAvailability.available);
    expect(
      await cutOff(servers.pending, subsonicAccountFingerprint(_subsonic)),
      isFalse,
    );
  });

  test('Jellyfin and Plex are looked at for one too, once back', () async {
    final _Servers servers = _Servers()..turn(on: false);
    final Map<CheckedServer, _Watched> records = <CheckedServer, _Watched>{
      CheckedServer.jellyfin: _Watched(),
      CheckedServer.plex: _Watched(),
    };
    final ProviderContainer app = ProviderContainer(overrides: <Override>[
      ...servers.overrides,
      syncRecordStoreProvider(MusicProviders.jellyfin)
          .overrideWithValue(records[CheckedServer.jellyfin]!),
      syncRecordStoreProvider(MusicProviders.plex)
          .overrideWithValue(records[CheckedServer.plex]!),
    ]);
    addTearDown(app.dispose);
    await app.read(plexSettingsControllerProvider.notifier).ensureLoaded();
    await app.read(jellyfinSettingsControllerProvider.notifier).ensureLoaded();

    for (final MapEntry<CheckedServer, _Watched> entry in records.entries) {
      servers.turn(on: false);
      final provider = serverCheckProvider(entry.key);
      app.listen(provider, (_, __) {});
      await app.read(provider.notifier).check();
      // Jellyfin's own first check may be the one that answers.
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(app.read(provider), SourceAvailability.unreachable);
      final int before = entry.value.reads;

      servers.turn(on: true);
      await app.read(provider.notifier).check();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(entry.value.reads, greaterThan(before), reason: '${entry.key}');
    }
  });
}

/// Counts how often a sync looked for one that was cut off.
class _Watched extends InMemorySyncRecordStore {
  int reads = 0;

  @override
  Future<String?> read() {
    reads++;
    return super.read();
  }
}
