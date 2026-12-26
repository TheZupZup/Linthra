import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linthra/app/external_link_launcher_provider.dart';
import 'package:linthra/core/models/album.dart';
import 'package:linthra/core/models/artist.dart';
import 'package:linthra/core/models/plex_session.dart';
import 'package:linthra/core/models/track.dart';
import 'package:linthra/core/repositories/music_library_repository.dart';
import 'package:linthra/core/repositories/plex_session_store.dart';
import 'package:linthra/core/repositories/secure_storage_exception.dart';
import 'package:linthra/core/services/external_link_launcher.dart';
import 'package:linthra/core/services/remote_cache/remote_cache_index.dart';
import 'package:linthra/core/services/remote_cache/remote_cache_record.dart';
import 'package:linthra/core/sources/plex/plex_api.dart';
import 'package:linthra/core/sources/plex/plex_exception.dart';
import 'package:linthra/core/sources/plex/plex_music_source.dart';
import 'package:linthra/core/sources/plex/plex_pin_auth.dart';
import 'package:linthra/core/sources/plex/plex_tv_api.dart';
import 'package:linthra/data/repositories/default_provider_store_provider.dart';
import 'package:linthra/data/repositories/in_memory_default_provider_store.dart';
import 'package:linthra/data/repositories/in_memory_music_library_repository.dart';
import 'package:linthra/data/repositories/in_memory_plex_session_store.dart';
import 'package:linthra/data/repositories/in_memory_preferred_source_store.dart';
import 'package:linthra/data/repositories/music_library_repository_provider.dart';
import 'package:linthra/data/repositories/plex_session_store_provider.dart';
import 'package:linthra/data/repositories/preferred_source_store_provider.dart';
import 'package:linthra/data/repositories/remote_cache_index_provider.dart';
import 'package:linthra/features/library/source_preference_controller.dart';
import 'package:linthra/features/player/player_providers.dart';
import 'package:linthra/features/settings/plex/plex_settings_controller.dart';
import 'package:linthra/features/settings/plex/plex_settings_providers.dart';
import 'package:linthra/features/settings/plex/plex_settings_state.dart';
import 'package:linthra/features/settings/plex/plex_sync_controller.dart';
import 'package:linthra/features/settings/plex/plex_sync_state.dart';

import '../../../core/services/remote_cache/fake_remote_cache_store.dart';
import '../../../core/sources/plex/fake_plex_client.dart';
import '../../../core/sources/plex/fake_plex_tv_client.dart';
import '../../player/fake_playback_controller.dart';

const String _token = 'super-secret-plex-token';
const String _accountToken = 'super-secret-account-token';
const String _serverScopedToken = 'super-secret-server-scoped-token';

const PlexSession _session = PlexSession(
  baseUrl: 'https://plex.example.com:32400',
  token: _token,
  machineIdentifier: 'machine-abc',
  serverVersion: '1.40.1',
  clientIdentifier: 'install-1',
  selectedSectionKeys: <String>['5'],
);

const PlexDirectory _musicSection =
    PlexDirectory(key: '5', title: 'Music', type: 'artist');
const PlexDirectory _secondMusicSection =
    PlexDirectory(key: '9', title: 'Vinyl rips', type: 'artist');
const PlexDirectory _movieSection =
    PlexDirectory(key: '1', title: 'Movies', type: 'movie');

const PlexResource _officeResource = PlexResource(
  name: 'Office Server',
  clientIdentifier: 'fake-machine-id',
  provides: 'server',
  accessToken: _serverScopedToken,
  productVersion: '1.41.0',
  connections: <PlexResourceConnection>[
    PlexResourceConnection(uri: 'https://office.abc.plex.direct:32400'),
  ],
);

const PlexResource _atticResource = PlexResource(
  name: 'Attic NAS',
  clientIdentifier: 'machine-attic',
  provides: 'server',
  accessToken: 'super-secret-attic-token',
  owned: false,
  connections: <PlexResourceConnection>[
    PlexResourceConnection(uri: 'https://attic.abc.plex.direct:32400'),
  ],
);

/// The same office server but with no server-scoped token, so
/// `connectToServer` falls back to whatever account/profile token the flow
/// carries - letting a test assert the *profile* token ends up in the session.
const PlexResource _unscopedOfficeResource = PlexResource(
  name: 'Office Server',
  clientIdentifier: 'fake-machine-id',
  provides: 'server',
  connections: <PlexResourceConnection>[
    PlexResourceConnection(uri: 'https://office.abc.plex.direct:32400'),
  ],
);

const String _kidsToken = 'super-secret-kids-account-token';

const PlexHomeUser _ownerUser =
    PlexHomeUser(uuid: 'uuid-owner', title: 'Dad', admin: true);
const PlexHomeUser _kidUser =
    PlexHomeUser(uuid: 'uuid-kid', title: 'Kids', restricted: true);
const PlexHomeUser _protectedUser =
    PlexHomeUser(uuid: 'uuid-teen', title: 'Teen', protected: true);

/// An [ExternalLinkLauncher] that records what it was asked to open and
/// never touches a real browser.
class _RecordingLauncher implements ExternalLinkLauncher {
  _RecordingLauncher({this.result = true});

  bool result;
  final List<Uri> opened = <Uri>[];

  @override
  Future<bool> open(Uri url) async {
    opened.add(url);
    return result;
  }
}

/// A [FakePlexTvClient] whose PIN polls block until [gate] completes, so a
/// test can hold the controller in the `linking` phase and exercise
/// cancellation deterministically.
class _GatedPinTvClient extends FakePlexTvClient {
  _GatedPinTvClient({super.checkPinScript});

  final Completer<void> gate = Completer<void>();

  @override
  Future<String?> checkPin(int pinId) async {
    await gate.future;
    return super.checkPin(pinId);
  }
}

/// A [PlexSessionStore] whose operations can be made to throw, to prove a
/// storage failure never crashes or wedges the controller.
class _FlakyPlexSessionStore implements PlexSessionStore {
  _FlakyPlexSessionStore({
    PlexSession? initialSession,
    this.readError,
    this.writeError,
    this.clearError,
  }) : _session = initialSession;

  PlexSession? _session;
  Object? readError;
  Object? writeError;
  Object? clearError;

  @override
  Future<PlexSession?> read() async {
    final Object? error = readError;
    if (error != null) throw error;
    return _session;
  }

  @override
  Future<void> write(PlexSession session) async {
    final Object? error = writeError;
    if (error != null) throw error;
    _session = session;
  }

  @override
  Future<void> clear() async {
    final Object? error = clearError;
    if (error != null) throw error;
    _session = null;
  }
}

/// A [PlexSessionStore] whose writes wait to be let through, the way a keyring
/// write takes its time, so a second tap can land while the first is still
/// being saved. [failWrites] makes the writes let through after it fail.
class _SlowWriteStore implements PlexSessionStore {
  _SlowWriteStore(this._session);

  PlexSession? _session;
  bool holdWrites = false;
  Object? failWrites;
  final List<Completer<void>> heldWrites = <Completer<void>>[];

  @override
  Future<PlexSession?> read() async => _session;

  @override
  Future<void> write(PlexSession session) async {
    if (holdWrites) {
      final Completer<void> gate = Completer<void>();
      heldWrites.add(gate);
      await gate.future;
    }
    final Object? error = failWrites;
    if (error != null) throw error;
    _session = session;
  }

  @override
  Future<void> clear() async {
    _session = null;
  }
}

/// A [FakePlexClient] whose sections listing waits for [gate], so a test can
/// land the listing at a chosen point of another action.
class _GatedSectionsClient extends FakePlexClient {
  _GatedSectionsClient({super.sections});

  final Completer<void> gate = Completer<void>();

  @override
  Future<List<PlexDirectory>> fetchSections({
    required String baseUrl,
    required String token,
  }) async {
    await gate.future;
    return super.fetchSections(baseUrl: baseUrl, token: token);
  }
}

/// A [PlexSessionStore] that holds every write and clear until the test lets
/// it through, and applies them strictly in the order they are let through,
/// the way a keyring that queues its operations does. [releaseNext] lets the
/// oldest one through, so a test can play back the order the controller
/// issued them in.
class _FifoGatedStore implements PlexSessionStore {
  _FifoGatedStore(this._session);

  PlexSession? _session;
  final List<(Completer<void>, String)> _held = <(Completer<void>, String)>[];

  /// What each held operation is, oldest first: `write:<keys>` or `clear`.
  List<String> get pending => <String>[
        for (final (Completer<void> gate, String what) in _held)
          if (!gate.isCompleted) what,
      ];

  bool releaseNext() {
    for (final (Completer<void> gate, String _) in _held) {
      if (!gate.isCompleted) {
        gate.complete();
        return true;
      }
    }
    return false;
  }

  Future<void> _hold(String what) {
    final Completer<void> gate = Completer<void>();
    _held.add((gate, what));
    return gate.future;
  }

  @override
  Future<PlexSession?> read() async => _session;

  @override
  Future<void> write(PlexSession session) async {
    await _hold('write:${session.selectedSectionKeys.join(',')}');
    _session = session;
  }

  @override
  Future<void> clear() async {
    await _hold('clear');
    _session = null;
  }
}

/// A [PlexSessionStore] whose read blocks until released, simulating a slow
/// secure-storage read on a real device so user actions can race the startup
/// restore. The read returns what was persisted when it *started* (a stale
/// snapshot), exactly like a disk read would - or throws [readErrorAfterGate]
/// when set, to simulate a read that fails only after the race window opened.
class _GatedReadStore implements PlexSessionStore {
  _GatedReadStore(this._session, {this.readErrorAfterGate});

  PlexSession? _session;
  final Object? readErrorAfterGate;
  final Completer<void> readGate = Completer<void>();

  @override
  Future<PlexSession?> read() async {
    final PlexSession? snapshot = _session;
    await readGate.future;
    if (readErrorAfterGate != null) throw readErrorAfterGate!;
    return snapshot;
  }

  @override
  Future<void> write(PlexSession session) async {
    _session = session;
  }

  @override
  Future<void> clear() async {
    _session = null;
  }
}

/// A [FakePlexClient] whose `fetchIdentity` blocks until [identityGate]
/// completes, so a test can hold the PIN flow in its `connecting` server-probe
/// while another event (a slow startup restore) lands.
class _GatedIdentityClient extends FakePlexClient {
  _GatedIdentityClient({
    required this.identityGate,
    super.identity,
    super.sections,
  });

  final Completer<void> identityGate;

  @override
  Future<PlexServerIdentity> fetchIdentity({
    required String baseUrl,
    required String token,
  }) async {
    await identityGate.future;
    return super.fetchIdentity(baseUrl: baseUrl, token: token);
  }
}

/// A [FakePlexClient] whose first library listing waits for [gate] and then
/// answers [firstAnswer], or fails with [firstError]: a listing from a server
/// that went away hangs until its timeout. Later listings answer at once.
/// A server whose identity request fails with an error that isn't a
/// [PlexException], the way dart:io refuses a request outright.
class _UntypedIdentityFailureClient extends FakePlexClient {
  _UntypedIdentityFailureClient() : super(sections: const [_musicSection]);

  @override
  Future<PlexServerIdentity> fetchIdentity({
    required String baseUrl,
    required String token,
  }) async {
    identityCount++;
    throw ArgumentError('Invalid port');
  }
}

class _HangingSectionsClient extends FakePlexClient {
  _HangingSectionsClient({
    super.sections,
    this.firstAnswer = const <PlexDirectory>[],
    this.firstError,
  });

  final List<PlexDirectory> firstAnswer;
  final PlexException? firstError;
  final Completer<void> gate = Completer<void>();
  final Completer<void> firstAsked = Completer<void>();
  int listings = 0;

  @override
  Future<List<PlexDirectory>> fetchSections({
    required String baseUrl,
    required String token,
  }) async {
    if (listings++ > 0) {
      return super.fetchSections(baseUrl: baseUrl, token: token);
    }
    firstAsked.complete();
    await gate.future;
    final PlexException? error = firstError;
    if (error != null) throw error;
    return firstAnswer;
  }
}

/// Records catalog upserts so the disconnect/connect cleanup paths can be
/// asserted (and made to fail).
class _RecordingRepository implements MusicLibraryRepository {
  _RecordingRepository({this.upsertError});

  final Object? upsertError;

  String? upsertedSourceId;
  List<Track> upsertedTracks = const <Track>[];
  int upsertCount = 0;

  @override
  Future<void> upsertCatalog({
    required String sourceId,
    required List<Track> tracks,
    required List<Album> albums,
    required List<Artist> artists,
  }) async {
    upsertCount++;
    if (upsertError != null) throw upsertError!;
    upsertedSourceId = sourceId;
    upsertedTracks = tracks;
  }

  @override
  Future<List<Track>> getAllTracks() async => upsertedTracks;

  @override
  Future<List<Album>> getAllAlbums() async => const <Album>[];

  @override
  Future<List<Artist>> getAllArtists() async => const <Artist>[];

  @override
  Future<Track?> getTrackByUri(String uri) async => null;

  @override
  Future<void> removeTracks(List<String> trackIds) async {}
}

Future<void> _settle() => Future<void>.delayed(Duration.zero);

ProviderContainer _container({
  FakePlexClient? client,
  PlexSessionStore? store,
  MusicLibraryRepository? repository,
  FakePlexTvClient? tvClient,
  ExternalLinkLauncher? launcher,
  RemoteCacheIndex? cacheIndex,
  List<Override> overrides = const <Override>[],
}) {
  final FakePlexClient plexClient =
      client ?? FakePlexClient(sections: const [_musicSection]);
  final container = ProviderContainer(
    overrides: <Override>[
      ...overrides,
      plexClientProvider.overrideWithValue(plexClient),
      plexSessionStoreProvider
          .overrideWithValue(store ?? InMemoryPlexSessionStore()),
      if (repository != null)
        musicLibraryRepositoryProvider.overrideWithValue(repository),
      if (cacheIndex != null)
        remoteCacheIndexProvider.overrideWithValue(cacheIndex),
      // The PIN flow on fakes, with an instant wait so the poll loop runs
      // without real delays.
      plexPinAuthProvider.overrideWith(
        (ref) => PlexPinAuth(
          tvClient: tvClient ?? FakePlexTvClient(),
          serverClient: plexClient,
          identity: ref.watch(plexClientIdentityProvider),
          wait: (_) async {},
        ),
      ),
      externalLinkLauncherProvider
          .overrideWithValue(launcher ?? _RecordingLauncher()),
      // Keep the source-priority graph fully in-memory so a connect's
      // best-effort markPreferred(plex) is deterministic and never reaches real
      // device storage.
      preferredSourceStoreProvider
          .overrideWithValue(InMemoryPreferredSourceStore()),
      defaultProviderStoreProvider
          .overrideWithValue(InMemoryDefaultProviderStore()),
    ],
  );
  addTearDown(container.dispose);
  return container;
}

void main() {
  group('load', () {
    test('starts disconnected when nothing is persisted', () async {
      final container = _container();
      container.read(plexSettingsControllerProvider);
      await _settle();
      expect(
        container.read(plexSettingsControllerProvider).phase,
        PlexConnectionPhase.disconnected,
      );
      expect(container.read(plexMusicSourceProvider), isNull);
    });

    test('ensureLoaded readies the signed-in source with its selection',
        () async {
      final container = _container(
        store: InMemoryPlexSessionStore(initialSession: _session),
      );

      await container
          .read(plexSettingsControllerProvider.notifier)
          .ensureLoaded();

      final state = container.read(plexSettingsControllerProvider);
      expect(state.phase, PlexConnectionPhase.connected);
      expect(state.baseUrl, _session.baseUrl);
      expect(state.serverVersion, '1.40.1');
      expect(state.selectedSectionKeys, <String>['5']);

      final PlexMusicSource? source = container.read(plexMusicSourceProvider);
      expect(source, isNotNull);
      expect(source!.id, 'plex');
      expect(source.session.selectedSectionKeys, <String>['5']);
    });

    test('a storage failure on read stays disconnected (startup never breaks)',
        () async {
      final container = _container(
        store: _FlakyPlexSessionStore(readError: StateError('keystore gone')),
      );

      await container
          .read(plexSettingsControllerProvider.notifier)
          .ensureLoaded();

      final state = container.read(plexSettingsControllerProvider);
      expect(state.phase, PlexConnectionPhase.disconnected);
      // A user who *was* connected shouldn't wonder where the server went:
      // the failure to even read the saved session is said out loud
      // (statically - no token, no raw storage error).
      expect(state.errorMessage, contains("Couldn't restore"));
      expect(container.read(plexMusicSourceProvider), isNull);
    });

    test('the persisted client identifier feeds the announced client identity',
        () async {
      final container = _container(
        store: InMemoryPlexSessionStore(initialSession: _session),
      );
      await container
          .read(plexSettingsControllerProvider.notifier)
          .ensureLoaded();

      expect(
        container.read(plexClientIdentityProvider).clientIdentifier,
        'install-1',
      );
    });

    test('a connect that wins the slow-startup-restore race is kept', () async {
      // Secure-storage reads can be slow on real devices: the user connects
      // to a NEW server while the old session is still being read.
      final store = _GatedReadStore(_session);
      final container = _container(
        client: FakePlexClient(
          identity:
              const PlexServerIdentity(machineIdentifier: 'other-machine'),
          sections: const [_musicSection],
        ),
        store: store,
      );
      final notifier = container.read(plexSettingsControllerProvider.notifier);

      final ok = await notifier.connect(
        url: 'https://new.example.com',
        token: 'new-token',
      );
      expect(ok, isTrue);

      // The stale read lands afterwards - and is discarded.
      store.readGate.complete();
      await _settle();

      final state = container.read(plexSettingsControllerProvider);
      expect(state.baseUrl, 'https://new.example.com');
      expect(notifier.session!.machineIdentifier, 'other-machine');
      expect(notifier.session!.token, 'new-token');
    });

    test('a disconnect during the startup restore is not resurrected',
        () async {
      final store = _GatedReadStore(_session);
      final container = _container(store: store);
      final notifier = container.read(plexSettingsControllerProvider.notifier);

      await notifier.disconnect();

      // The pre-disconnect snapshot lands afterwards - and is discarded:
      // signing out must stay signed out.
      store.readGate.complete();
      await _settle();

      final state = container.read(plexSettingsControllerProvider);
      expect(state.phase, PlexConnectionPhase.disconnected);
      expect(notifier.session, isNull);
      expect(container.read(plexMusicSourceProvider), isNull);
    });
  });

  group('testConnection', () {
    test('reports the reached server on success without persisting', () async {
      final store = InMemoryPlexSessionStore();
      final client = FakePlexClient();
      final container = _container(client: client, store: store);
      final notifier = container.read(plexSettingsControllerProvider.notifier);
      await _settle();

      final ok = await notifier.testConnection(
        url: 'plex.example.com',
        token: _token,
      );

      expect(ok, isTrue);
      final state = container.read(plexSettingsControllerProvider);
      expect(state.phase, PlexConnectionPhase.tested);
      expect(state.statusMessage, contains('Plex Media Server'));
      // The bare host was normalized and the token sent on the check.
      expect(client.lastBaseUrl, 'https://plex.example.com');
      expect(client.lastToken, _token);
      // A test never persists anything.
      expect(await store.read(), isNull);
    });

    test('surfaces a friendly, token-free error when the token is rejected',
        () async {
      final container = _container(
        client: FakePlexClient(identityError: PlexException.unauthorized()),
      );
      final notifier = container.read(plexSettingsControllerProvider.notifier);
      await _settle();

      final ok = await notifier.testConnection(
        url: 'plex.example.com',
        token: 'wrong-token',
      );

      expect(ok, isFalse);
      final state = container.read(plexSettingsControllerProvider);
      expect(state.phase, PlexConnectionPhase.disconnected);
      expect(state.errorMessage, isNotNull);
      expect(state.errorKind, PlexErrorKind.unauthorized);
      expect(state.errorMessage, isNot(contains('wrong-token')));
    });

    test('rejects an unusable address before any network call', () async {
      final client = FakePlexClient();
      final container = _container(client: client);
      final notifier = container.read(plexSettingsControllerProvider.notifier);
      await _settle();

      final ok = await notifier.testConnection(url: 'ftp://x', token: _token);

      expect(ok, isFalse);
      expect(client.identityCount, 0);
      expect(
        container.read(plexSettingsControllerProvider).errorKind,
        PlexErrorKind.invalidUrl,
      );
    });
  });

  group('connect', () {
    test(
        'persists a token-bearing session, stamps the client identifier, '
        'and exposes a real source', () async {
      final store = InMemoryPlexSessionStore();
      final client = FakePlexClient(
        identity: const PlexServerIdentity(
          machineIdentifier: 'machine-abc',
          version: '1.40.1',
        ),
        sections: const [_movieSection, _musicSection],
      );
      final container = _container(client: client, store: store);
      final notifier = container.read(plexSettingsControllerProvider.notifier);
      await _settle();
      final String launchIdentifier =
          container.read(plexClientIdentityProvider).clientIdentifier;

      final ok = await notifier.connect(
        url: 'https://plex.example.com:32400',
        token: '  $_token  ',
      );

      expect(ok, isTrue);
      final state = container.read(plexSettingsControllerProvider);
      expect(state.phase, PlexConnectionPhase.connected);
      expect(state.baseUrl, 'https://plex.example.com:32400');
      expect(state.serverVersion, '1.40.1');
      expect(state.errorMessage, isNull);

      // The stored session carries the trimmed token plus the exact client
      // identifier the verify announced, so later launches present the same
      // install to the server.
      final saved = await store.read();
      expect(saved, isNotNull);
      expect(saved!.token, _token);
      expect(saved.machineIdentifier, 'machine-abc');
      expect(saved.clientIdentifier, launchIdentifier);
      expect(
        container.read(plexClientIdentityProvider).clientIdentifier,
        launchIdentifier,
      );

      // The music libraries were fetched for the picker - music only.
      expect(state.sections, const <PlexLibrarySection>[
        PlexLibrarySection(key: '5', title: 'Music'),
      ]);
      // Connected with nothing selected yet: a valid state, not an error.
      expect(state.selectedSectionKeys, isEmpty);

      final PlexMusicSource? source = container.read(plexMusicSourceProvider);
      expect(source, isNotNull);
      expect(source!.session, saved);
    });

    test('promotes Plex as the active source for duplicate resolution',
        () async {
      final container = _container();
      final notifier = container.read(plexSettingsControllerProvider.notifier);
      await _settle();

      final ok = await notifier.connect(
        url: 'https://plex.example.com:32400',
        token: _token,
      );
      await _settle();

      expect(ok, isTrue);
      // The just-connected server is promoted to the front of the automatic
      // source preference, so a song that also lives on another server now
      // prefers this Plex copy - mirroring Jellyfin/Subsonic sign-in.
      expect(
        container.read(librarySourcePriorityProvider).preferredOrder.first,
        'plex',
      );
    });

    test('does not persist anything on a rejected token', () async {
      final store = InMemoryPlexSessionStore();
      final container = _container(
        client: FakePlexClient(identityError: PlexException.unauthorized()),
        store: store,
      );
      final notifier = container.read(plexSettingsControllerProvider.notifier);
      await _settle();

      final ok = await notifier.connect(url: 'plex.example.com', token: 'bad');

      expect(ok, isFalse);
      expect(await store.read(), isNull);
      expect(
        container.read(plexSettingsControllerProvider).phase,
        PlexConnectionPhase.disconnected,
      );
      expect(container.read(plexMusicSourceProvider), isNull);
    });

    test('fails honestly when the session cannot be saved', () async {
      final container = _container(
        store: _FlakyPlexSessionStore(writeError: StateError('disk full')),
      );
      final notifier = container.read(plexSettingsControllerProvider.notifier);
      await _settle();

      final ok = await notifier.connect(url: 'plex.example.com', token: _token);

      expect(ok, isFalse);
      final state = container.read(plexSettingsControllerProvider);
      expect(state.phase, PlexConnectionPhase.disconnected);
      expect(state.errorMessage, contains("Couldn't save your Plex session"));
      expect(container.read(plexMusicSourceProvider), isNull);
    });

    test('a keyring failure is reported with what to do about it', () async {
      // The Plex card already refuses to adopt a session it could not save;
      // what a locked keyring adds is a cause the user can act on, taken from
      // the typed failure SecureSessionStorage raises (and carrying nothing
      // from the platform error, let alone the token).
      final container = _container(
        store: _FlakyPlexSessionStore(
          writeError: const SecureStorageException(
            operation: SecureStorageOperation.write,
            failure: SecureStorageFailure.locked,
          ),
        ),
      );
      final notifier = container.read(plexSettingsControllerProvider.notifier);
      await _settle();

      final ok = await notifier.connect(url: 'plex.example.com', token: _token);

      expect(ok, isFalse);
      final state = container.read(plexSettingsControllerProvider);
      expect(state.errorMessage, contains("Couldn't save your Plex session"));
      expect(state.errorMessage, contains('Unlock your keyring'));
      expect(state.errorMessage, isNot(contains(_token)));
    });

    test('a section-listing failure keeps the connection and is retryable',
        () async {
      final client = FakePlexClient(
        sectionsError: PlexException.serverError(503),
      );
      final container = _container(client: client);
      final notifier = container.read(plexSettingsControllerProvider.notifier);
      await _settle();

      final ok = await notifier.connect(url: 'plex.example.com', token: _token);

      expect(ok, isTrue);
      var state = container.read(plexSettingsControllerProvider);
      expect(state.phase, PlexConnectionPhase.connected);
      expect(state.errorMessage, contains('HTTP 503'));
      expect(state.sections, isEmpty);

      // The retry succeeds once the server recovers.
      client.sectionsError = null;
      client.sections = const [_musicSection];
      await notifier.refreshSections();
      state = container.read(plexSettingsControllerProvider);
      expect(state.errorMessage, isNull);
      expect(state.sections, hasLength(1));
    });

    test(
        'reconnecting to the same server keeps the library selection and '
        'refreshes the catalog against it', () async {
      final store = InMemoryPlexSessionStore(
        // machineIdentifier matches the fake's default identity → same server.
        initialSession: _session.copyWith(
          machineIdentifier: 'fake-machine-id',
          selectedSectionKeys: const <String>['5'],
        ),
      );
      final repo = _RecordingRepository();
      final container = _container(
        client: FakePlexClient(
          sections: const [_musicSection],
          itemsByType: const <PlexMetadataType, List<PlexMetadata>>{
            PlexMetadataType.track: <PlexMetadata>[
              PlexMetadata(ratingKey: '101', type: 'track', title: 'Aurora'),
            ],
          },
        ),
        store: store,
        repository: repo,
      );
      final notifier = container.read(plexSettingsControllerProvider.notifier);
      await notifier.ensureLoaded();

      // The user re-pastes a rotated token for the same server.
      final ok = await notifier.connect(
        url: 'https://plex.example.com:32400',
        token: 'rotated-token',
      );
      await _settle();

      expect(ok, isTrue);
      // The selection survived the reconnect - in state and at rest…
      expect(
        container.read(plexSettingsControllerProvider).selectedSectionKeys,
        <String>['5'],
      );
      final saved = await store.read();
      expect(saved!.selectedSectionKeys, <String>['5']);
      expect(saved.token, 'rotated-token');
      // …and the kept selection was re-synced in the background.
      expect(repo.upsertedSourceId, 'plex');
      expect(repo.upsertedTracks.map((Track t) => t.uri), ['plex:101']);
    });

    test(
        'connecting to a different server starts with a clean selection and '
        'drops the old server\'s rows', () async {
      final store = InMemoryPlexSessionStore(
        // A previous session for another machine, with a selection.
        initialSession: _session, // machineIdentifier: machine-abc
      );
      final repo = _RecordingRepository();
      final container = _container(
        client: FakePlexClient(
          // The new server identifies as a different machine.
          identity: const PlexServerIdentity(
            machineIdentifier: 'other-machine',
          ),
          sections: const [_musicSection],
        ),
        store: store,
        repository: repo,
      );
      final notifier = container.read(plexSettingsControllerProvider.notifier);
      await notifier.ensureLoaded();

      final ok = await notifier.connect(
        url: 'https://new.example.com:32400',
        token: 'other-token',
      );
      await _settle();

      expect(ok, isTrue);
      // The old server's selection doesn't leak onto the new one…
      expect(
        container.read(plexSettingsControllerProvider).selectedSectionKeys,
        isEmpty,
      );
      expect((await store.read())!.selectedSectionKeys, isEmpty);
      // …and the old server's synced rows (unplayable ratingKeys from another
      // machine) were cleared quietly.
      expect(repo.upsertedSourceId, 'plex');
      expect(repo.upsertedTracks, isEmpty);
    });

    test(
        'connecting again after the keyring was locked at launch keeps the '
        "same server's selection and synced tracks", () async {
      // The saved session is still in the keyring; the keyring was only
      // locked when Linthra started, so the restore could not read it. The
      // card then says to unlock it, or to connect again. The user unlocks
      // it and connects again, to the same server.
      final store = _FlakyPlexSessionStore(
        initialSession: _session.copyWith(
          machineIdentifier: 'fake-machine-id',
          selectedSectionKeys: const <String>['5'],
        ),
        readError: const SecureStorageException(
          operation: SecureStorageOperation.read,
          failure: SecureStorageFailure.locked,
        ),
      );
      final repo = _RecordingRepository();
      final container = _container(
        client: FakePlexClient(
          sections: const [_musicSection],
          itemsByType: const <PlexMetadataType, List<PlexMetadata>>{
            PlexMetadataType.track: <PlexMetadata>[
              PlexMetadata(ratingKey: '101', type: 'track', title: 'Aurora'),
            ],
          },
        ),
        store: store,
        repository: repo,
      );
      final notifier = container.read(plexSettingsControllerProvider.notifier);
      await notifier.ensureLoaded();
      expect(
        container.read(plexSettingsControllerProvider).errorMessage,
        contains("Couldn't restore"),
      );

      store.readError = null;
      final ok = await notifier.connect(
        url: 'https://plex.example.com:32400',
        token: 'token-after-unlock',
      );
      await _settle();

      expect(ok, isTrue);
      // The libraries the user picked are still picked, in state and at
      // rest...
      expect(
        container.read(plexSettingsControllerProvider).selectedSectionKeys,
        <String>['5'],
      );
      expect((await store.read())!.selectedSectionKeys, <String>['5']);
      // ...and the catalog was brought in step with them, not emptied.
      expect(repo.upsertedSourceId, 'plex');
      expect(repo.upsertedTracks.map((Track t) => t.uri), ['plex:101']);
    });
  });

  group('sections', () {
    test('refreshSections keeps only music libraries', () async {
      final client = FakePlexClient(
        sections: const [_movieSection, _musicSection, _secondMusicSection],
      );
      final container = _container(
        client: client,
        store: InMemoryPlexSessionStore(initialSession: _session),
      );
      final notifier = container.read(plexSettingsControllerProvider.notifier);
      await notifier.ensureLoaded();

      await notifier.refreshSections();

      expect(
        container.read(plexSettingsControllerProvider).sections,
        const <PlexLibrarySection>[
          PlexLibrarySection(key: '5', title: 'Music'),
          PlexLibrarySection(key: '9', title: 'Vinyl rips'),
        ],
      );
    });

    test('loadSectionsIfNeeded fetches once per connection', () async {
      final client = FakePlexClient(sections: const [_musicSection]);
      final container = _container(
        client: client,
        store: InMemoryPlexSessionStore(initialSession: _session),
      );
      final notifier = container.read(plexSettingsControllerProvider.notifier);
      await notifier.ensureLoaded();

      await notifier.loadSectionsIfNeeded();
      expect(
        container.read(plexSettingsControllerProvider).sections,
        hasLength(1),
      );

      // A repeat call must not refetch: were it to hit the server again, this
      // injected failure would surface as an error.
      client.sectionsError = PlexException.serverError(500);
      await notifier.loadSectionsIfNeeded();
      final state = container.read(plexSettingsControllerProvider);
      expect(state.errorMessage, isNull);
      expect(state.sections, hasLength(1));
    });

    test('does nothing when not connected', () async {
      final client = FakePlexClient(sections: const [_musicSection]);
      final container = _container(client: client);
      final notifier = container.read(plexSettingsControllerProvider.notifier);
      await _settle();

      await notifier.loadSectionsIfNeeded();
      await notifier.refreshSections();

      expect(container.read(plexSettingsControllerProvider).sections, isEmpty);
    });

    test(
        'sectionsLoaded distinguishes a failed listing from a server with '
        'no music libraries', () async {
      final client = FakePlexClient(
        sectionsError: PlexException.serverError(503),
      );
      final container = _container(
        client: client,
        store: InMemoryPlexSessionStore(initialSession: _session),
      );
      final notifier = container.read(plexSettingsControllerProvider.notifier);
      await notifier.ensureLoaded();

      await notifier.refreshSections();
      var state = container.read(plexSettingsControllerProvider);
      expect(state.sectionsLoaded, isFalse);
      expect(state.errorMessage, isNotNull);

      // Once a listing succeeds - even an empty one - the state says
      // "loaded", so the UI can show "no music libraries" honestly.
      client.sectionsError = null;
      client.sections = const <PlexDirectory>[_movieSection];
      await notifier.refreshSections();
      state = container.read(plexSettingsControllerProvider);
      expect(state.sectionsLoaded, isTrue);
      expect(state.sections, isEmpty);
      expect(state.errorMessage, isNull);
    });

    test('prunes selected libraries the server no longer has', () async {
      final store = InMemoryPlexSessionStore(
        initialSession:
            _session.copyWith(selectedSectionKeys: const <String>['5', '9']),
      );
      // Section 9 was deleted server-side; only 5 remains.
      final container = _container(
        client: FakePlexClient(sections: const [_musicSection]),
        store: store,
      );
      final notifier = container.read(plexSettingsControllerProvider.notifier);
      await notifier.ensureLoaded();

      await notifier.refreshSections();

      // The vanished key is dropped from the state, the live session, and
      // the persisted record - it had no checkbox left to deselect it with.
      expect(
        container.read(plexSettingsControllerProvider).selectedSectionKeys,
        <String>['5'],
      );
      expect(notifier.session!.selectedSectionKeys, <String>['5']);
      expect((await store.read())!.selectedSectionKeys, <String>['5']);
    });

    test('a failed listing never shrinks the selection', () async {
      final container = _container(
        client: FakePlexClient(sectionsError: PlexException.notReachable()),
        store: InMemoryPlexSessionStore(
          initialSession:
              _session.copyWith(selectedSectionKeys: const <String>['5', '9']),
        ),
      );
      final notifier = container.read(plexSettingsControllerProvider.notifier);
      await notifier.ensureLoaded();

      await notifier.refreshSections();

      expect(
        container.read(plexSettingsControllerProvider).selectedSectionKeys,
        <String>['5', '9'],
      );
      expect(notifier.session!.selectedSectionKeys, <String>['5', '9']);
    });

    test('a failed prune persist quietly keeps the old selection', () async {
      final store = _FlakyPlexSessionStore(
        initialSession:
            _session.copyWith(selectedSectionKeys: const <String>['5', '9']),
      );
      final container = _container(
        client: FakePlexClient(sections: const [_musicSection]),
        store: store,
      );
      final notifier = container.read(plexSettingsControllerProvider.notifier);
      await notifier.ensureLoaded();

      store.writeError = StateError('keystore busy');
      await notifier.refreshSections();

      // Not persistable → not applied (state and store stay consistent); the
      // stale key remains until a later refresh can prune it, and no error is
      // raised for this background cleanup.
      final state = container.read(plexSettingsControllerProvider);
      expect(state.selectedSectionKeys, <String>['5', '9']);
      expect(state.errorMessage, isNull);
    });
  });

  // #750: a selection save checked the session before its keyring write, so a
  // save that passed that check while Disconnect was clearing the keyring wrote
  // the token back after the clear and set the session again.
  group('Disconnect while the saved session is being written (#750)', () {
    Future<
        ({
          ProviderContainer container,
          PlexSettingsController notifier,
          _FifoGatedStore store,
        })> connected({
      List<String> selected = const <String>[],
      FakePlexClient? client,
    }) async {
      final _FifoGatedStore store =
          _FifoGatedStore(_session.copyWith(selectedSectionKeys: selected));
      final ProviderContainer container = _container(
        client: client ??
            FakePlexClient(
              sections: const <PlexDirectory>[
                _musicSection,
                _secondMusicSection,
              ],
            ),
        store: store,
      );
      final PlexSettingsController notifier =
          container.read(plexSettingsControllerProvider.notifier);
      await notifier.ensureLoaded();
      return (container: container, notifier: notifier, store: store);
    }

    /// Lets the store's held operations through one at a time, oldest first,
    /// until [actions] have all finished.
    Future<List<String>> releaseInOrder(
      _FifoGatedStore store,
      List<Future<Object?>> actions,
    ) async {
      final List<String> applied = <String>[];
      bool done = false;
      unawaited(Future.wait(actions).whenComplete(() => done = true));
      for (int i = 0; i < 100 && !done; i++) {
        await _settle();
        final List<String> pending = store.pending;
        if (pending.isNotEmpty) {
          applied.add(pending.first);
          store.releaseNext();
        }
      }
      expect(done, isTrue, reason: 'the actions never finished');
      return applied;
    }

    test('two libraries ticked then Disconnect leaves nothing to reconnect',
        () async {
      final setup = await connected();

      final Future<void> first =
          setup.notifier.toggleSection('5', included: true);
      await _settle();
      final Future<void> second =
          setup.notifier.toggleSection('9', included: true);
      await _settle();
      // The button is enabled: nothing is syncing yet.
      final Future<void> disconnect = setup.notifier.disconnect();

      final List<String> applied = await releaseInOrder(
        setup.store,
        <Future<void>>[first, second, disconnect],
      );

      expect(applied, <String>['write:5', 'write:5,9', 'clear'],
          reason: 'the clear lands after every save asked for before it');
      expect(setup.notifier.session, isNull);
      expect(await setup.store.read(), isNull,
          reason: 'the token must not be back in the keyring');
      expect(setup.container.read(plexMusicSourceProvider), isNull);
      expect(
        setup.container.read(plexSettingsControllerProvider).phase,
        isNot(PlexConnectionPhase.connected),
      );
    });

    test('a library ticked after Disconnect was tapped saves nothing',
        () async {
      final setup = await connected(selected: const <String>['5']);

      final Future<void> disconnect = setup.notifier.disconnect();
      await _settle();
      // The card still shows the libraries while the keyring clears.
      final Future<void> tick =
          setup.notifier.toggleSection('9', included: true);

      final List<String> applied = await releaseInOrder(
        setup.store,
        <Future<void>>[disconnect, tick],
      );

      expect(applied, <String>['clear']);
      expect(setup.notifier.session, isNull);
      expect(await setup.store.read(), isNull);
    });

    test('a listing that lands while Disconnect clears never writes it back',
        () async {
      // '7' is no longer on the server, so the listing prunes it.
      final _GatedSectionsClient client = _GatedSectionsClient(
        sections: const <PlexDirectory>[_musicSection],
      );
      final setup = await connected(
        selected: const <String>['5', '7'],
        client: client,
      );

      final Future<void> refresh = setup.notifier.refreshSections();
      await _settle();
      final Future<void> disconnect = setup.notifier.disconnect();
      await _settle();
      expect(setup.store.pending, <String>['clear']);
      // The listing comes back while the keyring is still clearing.
      client.gate.complete();

      final List<String> applied = await releaseInOrder(
        setup.store,
        <Future<void>>[refresh, disconnect],
      );

      expect(applied, <String>['clear']);
      expect(setup.notifier.session, isNull);
      expect(await setup.store.read(), isNull);
    });

    test('a connect to another server lands after the saves asked before it',
        () async {
      final setup = await connected();

      final Future<void> first =
          setup.notifier.toggleSection('5', included: true);
      await _settle();
      final Future<void> second =
          setup.notifier.toggleSection('9', included: true);
      await _settle();
      // The fake server answers as another machine than the saved session's.
      final Future<bool> connect =
          setup.notifier.connect(url: 'plex.other.example', token: _token);

      await releaseInOrder(
        setup.store,
        <Future<Object?>>[first, second, connect],
      );

      expect(setup.notifier.session?.machineIdentifier, 'fake-machine-id');
      expect((await setup.store.read())?.machineIdentifier, 'fake-machine-id',
          reason: "the old server's save must not overwrite the new session");
    });
  });

  group('library selection', () {
    /// Connected to a server with two music libraries, neither selected yet.
    Future<
        ({
          ProviderContainer container,
          PlexSettingsController notifier,
          _SlowWriteStore store,
        })> twoLibraries({List<String> selected = const <String>[]}) async {
      final _SlowWriteStore store =
          _SlowWriteStore(_session.copyWith(selectedSectionKeys: selected));
      final ProviderContainer container = _container(
        client: FakePlexClient(
          sections: const <PlexDirectory>[_musicSection, _secondMusicSection],
        ),
        store: store,
      );
      final PlexSettingsController notifier =
          container.read(plexSettingsControllerProvider.notifier);
      await notifier.ensureLoaded();
      return (container: container, notifier: notifier, store: store);
    }

    /// Lets [store]'s held writes land, newest first, until [taps] are done.
    Future<void> saveNewestFirst(
      _SlowWriteStore store,
      List<Future<void>> taps,
    ) async {
      bool done = false;
      unawaited(Future.wait(taps).whenComplete(() => done = true));
      for (int i = 0; i < 100 && !done; i++) {
        await _settle();
        final List<Completer<void>> waiting = <Completer<void>>[
          for (final Completer<void> gate in store.heldWrites)
            if (!gate.isCompleted) gate,
        ];
        if (waiting.isNotEmpty) waiting.last.complete();
      }
      expect(done, isTrue, reason: 'the taps never finished saving');
    }

    test('a second library ticked while the first saves keeps both', () async {
      final setup = await twoLibraries();
      setup.store.holdWrites = true;

      final Future<void> first =
          setup.notifier.toggleSection('5', included: true);
      await _settle();
      final Future<void> second =
          setup.notifier.toggleSection('9', included: true);
      setup.store.holdWrites = false;
      for (final Completer<void> gate in setup.store.heldWrites) {
        gate.complete();
      }
      await Future.wait(<Future<void>>[first, second]);

      expect(
        setup.container
            .read(plexSettingsControllerProvider)
            .selectedSectionKeys,
        unorderedEquals(<String>['5', '9']),
      );
      expect(
        (await setup.store.read())!.selectedSectionKeys,
        unorderedEquals(<String>['5', '9']),
      );
    });

    test('two libraries ticked, saved newest first, keeps both', () async {
      final setup = await twoLibraries();
      setup.store.holdWrites = true;

      final Future<void> first =
          setup.notifier.toggleSection('5', included: true);
      await _settle();
      final Future<void> second =
          setup.notifier.toggleSection('9', included: true);
      await saveNewestFirst(setup.store, <Future<void>>[first, second]);

      expect(
        setup.container
            .read(plexSettingsControllerProvider)
            .selectedSectionKeys,
        unorderedEquals(<String>['5', '9']),
      );
      expect(
        (await setup.store.read())!.selectedSectionKeys,
        unorderedEquals(<String>['5', '9']),
      );
    });

    test('two libraries unticked quickly are both unticked', () async {
      final setup = await twoLibraries(selected: const <String>['5', '9']);
      setup.store.holdWrites = true;

      final Future<void> first =
          setup.notifier.toggleSection('5', included: false);
      await _settle();
      final Future<void> second =
          setup.notifier.toggleSection('9', included: false);
      await saveNewestFirst(setup.store, <Future<void>>[first, second]);

      expect(
        setup.container
            .read(plexSettingsControllerProvider)
            .selectedSectionKeys,
        isEmpty,
      );
      expect((await setup.store.read())!.selectedSectionKeys, isEmpty);
    });

    test('after a save fails, the next tap builds on what was saved', () async {
      // Control: a tap whose save failed is not carried into the next one.
      final setup = await twoLibraries(selected: const <String>['5']);
      setup.store.failWrites = StateError('keyring locked');
      await setup.notifier.toggleSection('9', included: true);
      expect(
        setup.container
            .read(plexSettingsControllerProvider)
            .selectedSectionKeys,
        <String>['5'],
      );

      setup.store.failWrites = null;
      await setup.notifier.toggleSection('5', included: false);

      expect(
        setup.container
            .read(plexSettingsControllerProvider)
            .selectedSectionKeys,
        isEmpty,
      );
      expect((await setup.store.read())!.selectedSectionKeys, isEmpty);
    });

    test('toggleSection persists the chosen keys into the session', () async {
      final store = InMemoryPlexSessionStore();
      final container = _container(store: store);
      final notifier = container.read(plexSettingsControllerProvider.notifier);
      await _settle();
      await notifier.connect(url: 'plex.example.com', token: _token);

      await notifier.toggleSection('5', included: true);

      var state = container.read(plexSettingsControllerProvider);
      expect(state.selectedSectionKeys, <String>['5']);
      expect((await store.read())!.selectedSectionKeys, <String>['5']);

      // Deselecting persists too - back to "connected, nothing chosen".
      await notifier.toggleSection('5', included: false);
      state = container.read(plexSettingsControllerProvider);
      expect(state.selectedSectionKeys, isEmpty);
      expect((await store.read())!.selectedSectionKeys, isEmpty);
      // Still connected: an empty selection is not a sign-out.
      expect(state.phase, PlexConnectionPhase.connected);
    });

    test('the live source picks up a selection change', () async {
      final container = _container();
      final notifier = container.read(plexSettingsControllerProvider.notifier);
      await _settle();
      await notifier.connect(url: 'plex.example.com', token: _token);

      expect(
        container.read(plexMusicSourceProvider)!.session.selectedSectionKeys,
        isEmpty,
      );

      await notifier.setSelectedSections(const <String>['5', '9']);

      expect(
        container.read(plexMusicSourceProvider)!.session.selectedSectionKeys,
        <String>['5', '9'],
      );
    });

    test('a failed save keeps state and store consistent', () async {
      final store = _FlakyPlexSessionStore();
      final container = _container(store: store);
      final notifier = container.read(plexSettingsControllerProvider.notifier);
      await _settle();
      await notifier.connect(url: 'plex.example.com', token: _token);

      store.writeError = StateError('disk full');
      await notifier.setSelectedSections(const <String>['5']);

      final state = container.read(plexSettingsControllerProvider);
      expect(state.selectedSectionKeys, isEmpty);
      expect(state.errorMessage, contains("Couldn't save your library"));
      expect((await store.read())!.selectedSectionKeys, isEmpty);
    });

    test('selection is ignored when not connected', () async {
      final store = InMemoryPlexSessionStore();
      final container = _container(store: store);
      final notifier = container.read(plexSettingsControllerProvider.notifier);
      await _settle();

      await notifier.setSelectedSections(const <String>['5']);

      expect(
        container.read(plexSettingsControllerProvider).selectedSectionKeys,
        isEmpty,
      );
      expect(await store.read(), isNull);
    });
  });

  group('disconnect', () {
    test('a library listing that fails after it leaves the card alone',
        () async {
      // The server went away, so its listing hangs; the listener gives up on
      // it and disconnects before the timeout.
      final _HangingSectionsClient client =
          _HangingSectionsClient(firstError: PlexException.notReachable());
      final container = _container(
        client: client,
        store: InMemoryPlexSessionStore(initialSession: _session),
      );
      final notifier = container.read(plexSettingsControllerProvider.notifier);
      await notifier.ensureLoaded();
      final Future<void> listing = notifier.refreshSections();
      await client.firstAsked.future;

      await notifier.disconnect();
      client.gate.complete();
      await listing;

      final state = container.read(plexSettingsControllerProvider);
      expect(state.phase, PlexConnectionPhase.disconnected);
      expect(state.statusMessage, contains('Disconnected'));
      expect(state.errorMessage, isNull);
      expect(state.isLoadingSections, isFalse);
    });

    test("the server you left never lists its libraries on the next one's card",
        () async {
      final _HangingSectionsClient client = _HangingSectionsClient(
        sections: const <PlexDirectory>[_secondMusicSection],
        firstAnswer: const <PlexDirectory>[_musicSection],
      );
      final container = _container(
        client: client,
        store: InMemoryPlexSessionStore(initialSession: _session),
      );
      final notifier = container.read(plexSettingsControllerProvider.notifier);
      await notifier.ensureLoaded();
      final Future<void> listing = notifier.refreshSections();
      await client.firstAsked.future;

      await notifier.disconnect();
      expect(
        await notifier.connect(url: 'plex.example.com', token: _token),
        isTrue,
      );
      // The old server's listing finally answers.
      client.gate.complete();
      await listing;

      final state = container.read(plexSettingsControllerProvider);
      expect(state.phase, PlexConnectionPhase.connected);
      expect(
        state.sections.map((PlexLibrarySection s) => s.key),
        <String>['9'],
      );
      expect(state.errorMessage, isNull);
    });

    test('removes only the Plex session and resets to disconnected', () async {
      final store = InMemoryPlexSessionStore(initialSession: _session);
      final container = _container(store: store);
      final notifier = container.read(plexSettingsControllerProvider.notifier);
      await notifier.ensureLoaded();
      expect(container.read(plexMusicSourceProvider), isNotNull);

      await notifier.disconnect();

      expect(await store.read(), isNull);
      final state = container.read(plexSettingsControllerProvider);
      expect(state.phase, PlexConnectionPhase.disconnected);
      expect(state.statusMessage, contains('Disconnected'));
      expect(notifier.session, isNull);
      expect(container.read(plexMusicSourceProvider), isNull);
    });

    test("drops this server's prepared remote-cache records on disconnect",
        () async {
      final cacheStore = FakeRemoteCacheStore(seed: <RemoteCacheRecord>[
        fakeRemoteCacheRecord('plex:1'),
        fakeRemoteCacheRecord('plex:2'),
        fakeRemoteCacheRecord('jellyfin:a'),
      ]);
      final index = RemoteCacheIndex(store: cacheStore);
      final container = _container(
        store: InMemoryPlexSessionStore(initialSession: _session),
        cacheIndex: index,
      );
      final notifier = container.read(plexSettingsControllerProvider.notifier);
      await notifier.ensureLoaded();

      await notifier.disconnect();

      // Only Plex's prepared-track records are removed (memory + disk); another
      // provider's records are left untouched.
      expect(index.records.map((RemoteCacheRecord r) => r.value), <String>[
        'jellyfin:a',
      ]);
      expect(cacheStore.saved.map((RemoteCacheRecord r) => r.value), <String>[
        'jellyfin:a',
      ]);
    });

    test(
        'drops the synced Plex rows but leaves other sources untouched, and '
        'resets the sync status', () async {
      final repository = InMemoryMusicLibraryRepository();
      // The catalog holds rows from several sources, as on a real device.
      await repository.upsertCatalog(
        sourceId: 'jellyfin',
        tracks: const <Track>[
          Track(id: 'j1', title: 'Jelly song', uri: 'jellyfin:j1'),
        ],
        albums: const <Album>[],
        artists: const <Artist>[],
      );
      final container = _container(
        client: FakePlexClient(
          sections: const [_musicSection],
          itemsByType: const <PlexMetadataType, List<PlexMetadata>>{
            PlexMetadataType.track: <PlexMetadata>[
              PlexMetadata(ratingKey: '101', type: 'track', title: 'Aurora'),
            ],
          },
        ),
        store: InMemoryPlexSessionStore(initialSession: _session),
        repository: repository,
      );
      final notifier = container.read(plexSettingsControllerProvider.notifier);
      await notifier.ensureLoaded();
      await container.read(plexSyncControllerProvider.notifier).sync();
      expect((await repository.getAllTracks()), hasLength(2));
      expect(
        container.read(plexSyncControllerProvider).status,
        PlexSyncStatus.done,
      );

      await notifier.disconnect();

      // Without a session (and with no offline cache in phase 1) the Plex
      // rows are permanently unplayable - they're removed; Jellyfin stays.
      final tracks = await repository.getAllTracks();
      expect(tracks.map((Track t) => t.uri), <String>['jellyfin:j1']);
      expect(
        container.read(plexSettingsControllerProvider).statusMessage,
        contains('synced Plex tracks were removed'),
      );
      // The old "Synced N tracks" status described the ended session.
      expect(
        container.read(plexSyncControllerProvider).status,
        PlexSyncStatus.idle,
      );
    });

    test('a failed catalog cleanup still disconnects, with an honest message',
        () async {
      final container = _container(
        store: InMemoryPlexSessionStore(initialSession: _session),
        repository: _RecordingRepository(upsertError: StateError('db locked')),
      );
      final notifier = container.read(plexSettingsControllerProvider.notifier);
      await notifier.ensureLoaded();

      await notifier.disconnect();

      final state = container.read(plexSettingsControllerProvider);
      // The part that matters for the token - the session - is gone…
      expect(state.phase, PlexConnectionPhase.disconnected);
      expect(notifier.session, isNull);
      // …and the message doesn't claim the rows were removed when they
      // weren't.
      expect(state.statusMessage, contains('Disconnected'));
      expect(
        state.statusMessage,
        isNot(contains('synced Plex tracks were removed')),
      );
    });

    test('a failed clear stays connected and reports it', () async {
      final store = _FlakyPlexSessionStore(
        initialSession: _session,
        clearError: StateError('keystore busy'),
      );
      final container = _container(store: store);
      final notifier = container.read(plexSettingsControllerProvider.notifier);
      await notifier.ensureLoaded();

      await notifier.disconnect();

      final state = container.read(plexSettingsControllerProvider);
      expect(state.phase, PlexConnectionPhase.connected);
      expect(state.errorMessage, contains("Couldn't remove"));
      // The session is still live (and still persisted), so nothing is lost.
      expect(notifier.session, isNotNull);
    });
  });

  group('token safety', () {
    test('the state never carries the token, in any field or message',
        () async {
      final container = _container(
        client: FakePlexClient(sections: const [_musicSection]),
      );
      final notifier = container.read(plexSettingsControllerProvider.notifier);
      await _settle();

      await notifier.connect(url: 'plex.example.com', token: _token);
      await notifier.toggleSection('5', included: true);

      final state = container.read(plexSettingsControllerProvider);
      for (final String? text in <String?>[
        state.baseUrl,
        state.serverName,
        state.serverVersion,
        state.statusMessage,
        state.errorMessage,
      ]) {
        expect(text ?? '', isNot(contains(_token)));
      }
    });

    test('failure messages stay token-free on every error path', () async {
      for (final PlexException error in <PlexException>[
        PlexException.unauthorized(),
        PlexException.notReachable(),
        PlexException.notPlex(),
        PlexException.serverError(500),
      ]) {
        final container = _container(
          client: FakePlexClient(identityError: error),
        );
        final notifier =
            container.read(plexSettingsControllerProvider.notifier);
        await _settle();

        await notifier.connect(url: 'plex.example.com', token: _token);

        final state = container.read(plexSettingsControllerProvider);
        expect(state.errorMessage, isNotNull);
        expect(state.errorMessage, isNot(contains(_token)));
      }
    });

    test('the live session keeps redacting the token in toString', () async {
      final container = _container();
      final notifier = container.read(plexSettingsControllerProvider.notifier);
      await _settle();
      await notifier.connect(url: 'plex.example.com', token: _token);

      final String text = notifier.session.toString();
      expect(text, isNot(contains(_token)));
      expect(text, contains('<redacted>'));
    });
  });

  group('connect with Plex (sign-in flow)', () {
    test(
        'a single-server account connects end to end: pin → browser → poll → '
        'server-scoped session', () async {
      final store = InMemoryPlexSessionStore();
      final launcher = _RecordingLauncher();
      final tvClient = FakePlexTvClient(
        pin: const PlexPin(id: 7, code: 'pin-code'),
        checkPinScript: <Object?>[null, _accountToken],
        resources: const <PlexResource>[_officeResource],
      );
      final container = _container(
        client: FakePlexClient(sections: const [_movieSection, _musicSection]),
        store: store,
        tvClient: tvClient,
        launcher: launcher,
      );
      final notifier = container.read(plexSettingsControllerProvider.notifier);
      await _settle();

      await notifier.connectWithPlex();

      final state = container.read(plexSettingsControllerProvider);
      expect(state.phase, PlexConnectionPhase.connected);
      // The plex.tv flow knows the server's name - unlike the manual flow.
      expect(state.serverName, 'Office Server');
      expect(state.displayName, 'Plex · Office Server');
      expect(state.baseUrl, 'https://office.abc.plex.direct:32400');
      // The music libraries were fetched for the picker right away.
      expect(state.sections, const <PlexLibrarySection>[
        PlexLibrarySection(key: '5', title: 'Music'),
      ]);

      // The browser was handed the hosted sign-in page for this pin.
      final Uri opened = launcher.opened.single;
      expect(opened.host, 'app.plex.tv');
      expect(opened.fragment, contains('code=pin-code'));
      expect(tvClient.lastCheckedPinId, 7);
      // The account token authorized the resources lookup once…
      expect(tvClient.lastResourcesToken, _accountToken);

      // …but what's persisted is the narrower server-scoped token.
      final saved = await store.read();
      expect(saved!.token, _serverScopedToken);
      expect(saved.serverName, 'Office Server');
      expect(saved.selectedSectionKeys, isEmpty);
      expect(container.read(plexMusicSourceProvider), isNotNull);
    });

    test('a multi-server account gets the picker, owned servers first',
        () async {
      final container = _container(
        tvClient: FakePlexTvClient(
          checkPinScript: <Object?>[_accountToken],
          // plex.tv reports the shared server first; the picker leads with
          // the owned one anyway.
          resources: const <PlexResource>[_atticResource, _officeResource],
        ),
      );
      final notifier = container.read(plexSettingsControllerProvider.notifier);
      await _settle();

      await notifier.connectWithPlex();

      final state = container.read(plexSettingsControllerProvider);
      expect(state.phase, PlexConnectionPhase.pickingServer);
      expect(state.servers, const <PlexServerChoice>[
        PlexServerChoice(
          clientIdentifier: 'fake-machine-id',
          name: 'Office Server',
          productVersion: '1.41.0',
        ),
        PlexServerChoice(
          clientIdentifier: 'machine-attic',
          name: 'Attic NAS',
          owned: false,
        ),
      ]);
      // Nothing connected or persisted until a server is picked.
      expect(notifier.session, isNull);
    });

    test('picking a server connects to it with its own scoped token', () async {
      final store = InMemoryPlexSessionStore();
      final client = FakePlexClient(
        identity: const PlexServerIdentity(machineIdentifier: 'machine-attic'),
        sections: const [_musicSection],
      );
      final container = _container(
        client: client,
        store: store,
        tvClient: FakePlexTvClient(
          checkPinScript: <Object?>[_accountToken],
          resources: const <PlexResource>[_officeResource, _atticResource],
        ),
      );
      final notifier = container.read(plexSettingsControllerProvider.notifier);
      await _settle();
      await notifier.connectWithPlex();

      final bool ok = await notifier.selectServer('machine-attic');

      expect(ok, isTrue);
      final state = container.read(plexSettingsControllerProvider);
      expect(state.phase, PlexConnectionPhase.connected);
      expect(state.serverName, 'Attic NAS');
      expect((await store.read())!.token, 'super-secret-attic-token');
      // The picked server was probed on its own advertised address.
      expect(client.lastBaseUrl, 'https://attic.abc.plex.direct:32400');
    });

    test('a failed server connect returns to the picker, retryable', () async {
      final client = FakePlexClient(
        // Once reachable, the probe answers as the picked Attic server so the
        // identity guard accepts it.
        identity: const PlexServerIdentity(machineIdentifier: 'machine-attic'),
        identityError: PlexException.notReachable(),
        sections: const [_musicSection],
      );
      final container = _container(
        client: client,
        tvClient: FakePlexTvClient(
          checkPinScript: <Object?>[_accountToken],
          resources: const <PlexResource>[_officeResource, _atticResource],
        ),
      );
      final notifier = container.read(plexSettingsControllerProvider.notifier);
      await _settle();
      await notifier.connectWithPlex();

      final bool failed = await notifier.selectServer('machine-attic');

      expect(failed, isFalse);
      var state = container.read(plexSettingsControllerProvider);
      // Back on the picker with both servers still offered and a friendly,
      // token-free reason.
      expect(state.phase, PlexConnectionPhase.pickingServer);
      expect(state.servers, hasLength(2));
      expect(state.errorMessage, contains('addresses'));
      expect(state.errorKind, PlexErrorKind.notReachable);

      // The server comes back online; the retry succeeds.
      client.identityError = null;
      final bool ok = await notifier.selectServer('machine-attic');
      expect(ok, isTrue);
      state = container.read(plexSettingsControllerProvider);
      expect(state.phase, PlexConnectionPhase.connected);
      expect(state.errorMessage, isNull);
    });

    test('selecting an unknown server id is a no-op', () async {
      final container = _container(
        tvClient: FakePlexTvClient(
          checkPinScript: <Object?>[_accountToken],
          resources: const <PlexResource>[_officeResource, _atticResource],
        ),
      );
      final notifier = container.read(plexSettingsControllerProvider.notifier);
      await _settle();
      await notifier.connectWithPlex();

      expect(await notifier.selectServer('machine-unknown'), isFalse);
      expect(
        container.read(plexSettingsControllerProvider).phase,
        PlexConnectionPhase.pickingServer,
      );
    });

    test(
        'cancelling while waiting for the browser restores the signed-out '
        'state and discards the poll', () async {
      final store = InMemoryPlexSessionStore();
      final tvClient = _GatedPinTvClient(
        checkPinScript: <Object?>[_accountToken],
      );
      final container = _container(store: store, tvClient: tvClient);
      final notifier = container.read(plexSettingsControllerProvider.notifier);
      await _settle();

      final Future<void> flow = notifier.connectWithPlex();
      await _settle();
      expect(
        container.read(plexSettingsControllerProvider).phase,
        PlexConnectionPhase.linking,
      );

      notifier.cancelPlexLink();
      expect(
        container.read(plexSettingsControllerProvider).phase,
        PlexConnectionPhase.disconnected,
      );
      // No stale error or status from the abandoned attempt.
      expect(
        container.read(plexSettingsControllerProvider).errorMessage,
        isNull,
      );

      // The poll answers afterwards - and its granted token is discarded.
      tvClient.gate.complete();
      await flow;
      expect(
        container.read(plexSettingsControllerProvider).phase,
        PlexConnectionPhase.disconnected,
      );
      expect(await store.read(), isNull);
      expect(notifier.session, isNull);
      // The abandoned flow released its resources: nothing left to select.
      expect(await notifier.selectServer('fake-machine-id'), isFalse);
    });

    test('cancelling a reconnect restores the existing connection untouched',
        () async {
      final store = InMemoryPlexSessionStore(initialSession: _session);
      final tvClient = _GatedPinTvClient();
      final container = _container(store: store, tvClient: tvClient);
      final notifier = container.read(plexSettingsControllerProvider.notifier);
      await notifier.ensureLoaded();

      final Future<void> flow = notifier.connectWithPlex();
      await _settle();
      expect(
        container.read(plexSettingsControllerProvider).phase,
        PlexConnectionPhase.linking,
      );
      // The live session stays usable behind the flow.
      expect(notifier.session, isNotNull);
      expect(container.read(plexMusicSourceProvider), isNotNull);

      notifier.cancelPlexLink();
      tvClient.gate.complete();
      await flow;

      final state = container.read(plexSettingsControllerProvider);
      expect(state.phase, PlexConnectionPhase.connected);
      expect(state.baseUrl, _session.baseUrl);
      expect(state.selectedSectionKeys, _session.selectedSectionKeys);
      expect((await store.read()), _session);
    });

    test('an expired pin surfaces a friendly error and persists nothing',
        () async {
      final store = InMemoryPlexSessionStore();
      final container = _container(
        store: store,
        tvClient: FakePlexTvClient(
          checkPinScript: <Object?>[null, PlexException.signInExpired()],
        ),
      );
      final notifier = container.read(plexSettingsControllerProvider.notifier);
      await _settle();

      await notifier.connectWithPlex();

      final state = container.read(plexSettingsControllerProvider);
      expect(state.phase, PlexConnectionPhase.disconnected);
      expect(state.errorMessage, contains('expired'));
      expect(state.errorKind, PlexErrorKind.unauthorized);
      expect(await store.read(), isNull);
    });

    test('an unopenable browser aborts the flow before any polling', () async {
      final tvClient = FakePlexTvClient(
        checkPinScript: <Object?>[_accountToken],
      );
      final container = _container(
        tvClient: tvClient,
        launcher: _RecordingLauncher(result: false),
      );
      final notifier = container.read(plexSettingsControllerProvider.notifier);
      await _settle();

      await notifier.connectWithPlex();

      final state = container.read(plexSettingsControllerProvider);
      expect(state.phase, PlexConnectionPhase.disconnected);
      expect(state.errorMessage, contains("Couldn't open"));
      expect(tvClient.checkPinCount, 0);
    });

    test('a failed servers lookup surfaces a friendly plex.tv error', () async {
      final container = _container(
        tvClient: FakePlexTvClient(
          checkPinScript: <Object?>[_accountToken],
          resourcesError: PlexException.plexTvError(503),
        ),
      );
      final notifier = container.read(plexSettingsControllerProvider.notifier);
      await _settle();

      await notifier.connectWithPlex();

      final state = container.read(plexSettingsControllerProvider);
      expect(state.phase, PlexConnectionPhase.disconnected);
      expect(state.errorMessage, contains('plex.tv'));
      expect(state.errorKind, PlexErrorKind.serverError);
    });

    test('an account with no servers gets the picker\'s clean empty state',
        () async {
      final container = _container(
        tvClient: FakePlexTvClient(
          checkPinScript: <Object?>[_accountToken],
          resources: const <PlexResource>[],
        ),
      );
      final notifier = container.read(plexSettingsControllerProvider.notifier);
      await _settle();

      await notifier.connectWithPlex();

      final state = container.read(plexSettingsControllerProvider);
      expect(state.phase, PlexConnectionPhase.pickingServer);
      expect(state.servers, isEmpty);
      expect(state.errorMessage, isNull);

      // Backing out lands on the pristine signed-out card.
      notifier.cancelPlexLink();
      expect(
        container.read(plexSettingsControllerProvider).phase,
        PlexConnectionPhase.disconnected,
      );
    });

    test(
        'reconnecting through the flow to the same server keeps the '
        'library selection', () async {
      // The saved session points at the same machine the flow's server
      // resource identifies as (the fake client reports fake-machine-id).
      final store = InMemoryPlexSessionStore(
        initialSession: _session.copyWith(
          machineIdentifier: 'fake-machine-id',
          selectedSectionKeys: const <String>['5'],
        ),
      );
      final container = _container(
        store: store,
        tvClient: FakePlexTvClient(
          checkPinScript: <Object?>[_accountToken],
          resources: const <PlexResource>[_officeResource],
        ),
      );
      final notifier = container.read(plexSettingsControllerProvider.notifier);
      await notifier.ensureLoaded();

      await notifier.connectWithPlex();

      final state = container.read(plexSettingsControllerProvider);
      expect(state.phase, PlexConnectionPhase.connected);
      expect(state.selectedSectionKeys, <String>['5']);
      final saved = await store.read();
      expect(saved!.selectedSectionKeys, <String>['5']);
      // The token was rotated to the freshly granted server-scoped one.
      expect(saved.token, _serverScopedToken);
    });

    test(
        'a save failure during a PIN reconnect keeps the existing connection '
        'live instead of showing a disconnected card', () async {
      // A live session exists; the user reconnects through the PIN flow but
      // the store write fails.
      final store = _FlakyPlexSessionStore(
        initialSession: _session.copyWith(
          machineIdentifier: 'fake-machine-id',
          selectedSectionKeys: const <String>['5'],
        ),
      );
      final container = _container(
        store: store,
        tvClient: FakePlexTvClient(
          checkPinScript: <Object?>[_accountToken],
          resources: const <PlexResource>[_officeResource],
        ),
      );
      final notifier = container.read(plexSettingsControllerProvider.notifier);
      await notifier.ensureLoaded();
      expect(container.read(plexMusicSourceProvider), isNotNull);

      store.writeError = StateError('keystore busy');
      await notifier.connectWithPlex();

      final state = container.read(plexSettingsControllerProvider);
      // Still shown as connected to the existing server, with the save error…
      expect(state.phase, PlexConnectionPhase.connected);
      expect(state.errorMessage, contains("Couldn't save your Plex session"));
      expect(state.baseUrl, _session.baseUrl);
      expect(state.selectedSectionKeys, <String>['5']);
      // …and the old session is still live and consistent with the UI - the
      // music source keeps serving it rather than vanishing under a
      // "disconnected" card.
      expect(notifier.session, isNotNull);
      final source = container.read(plexMusicSourceProvider);
      expect(source, isNotNull);
      expect(source!.session.baseUrl, _session.baseUrl);
      // The in-memory flow tokens were still released.
      expect(await notifier.selectServer('fake-machine-id'), isFalse);
    });

    test(
        'an untyped failure connecting to the picked server goes back to the '
        'picker instead of leaving the card connecting', () async {
      final _UntypedIdentityFailureClient client =
          _UntypedIdentityFailureClient();
      final container = _container(
        client: client,
        tvClient: FakePlexTvClient(
          checkPinScript: <Object?>[_accountToken],
          resources: const <PlexResource>[_officeResource],
        ),
      );
      final notifier = container.read(plexSettingsControllerProvider.notifier);
      await notifier.ensureLoaded();

      await notifier.connectWithPlex();

      expect(client.identityCount, greaterThan(0));
      final state = container.read(plexSettingsControllerProvider);
      expect(state.phase, PlexConnectionPhase.pickingServer);
      expect(state.isBusy, isFalse);
      expect(state.errorMessage, isNotNull);
    });

    test('a second connectWithPlex while one is waiting is ignored', () async {
      final tvClient = _GatedPinTvClient();
      final container = _container(tvClient: tvClient);
      final notifier = container.read(plexSettingsControllerProvider.notifier);
      await _settle();

      final Future<void> first = notifier.connectWithPlex();
      await _settle();
      await notifier.connectWithPlex();

      expect(tvClient.createPinCount, 1);

      notifier.cancelPlexLink();
      tvClient.gate.complete();
      await first;
    });

    test('reopenPlexSignIn re-launches the same sign-in page', () async {
      final launcher = _RecordingLauncher();
      final tvClient = _GatedPinTvClient();
      final container = _container(tvClient: tvClient, launcher: launcher);
      final notifier = container.read(plexSettingsControllerProvider.notifier);
      await _settle();

      final Future<void> flow = notifier.connectWithPlex();
      await _settle();
      await notifier.reopenPlexSignIn();

      expect(launcher.opened, hasLength(2));
      expect(launcher.opened[0], launcher.opened[1]);

      notifier.cancelPlexLink();
      tvClient.gate.complete();
      await flow;
    });

    test(
        'a slow startup restore landing mid-flow keeps the flow on screen '
        'and the session live behind it', () async {
      final store = _GatedReadStore(_session);
      final tvClient = _GatedPinTvClient();
      final container = _container(store: store, tvClient: tvClient);
      final notifier = container.read(plexSettingsControllerProvider.notifier);

      final Future<void> flow = notifier.connectWithPlex();
      await _settle();
      expect(
        container.read(plexSettingsControllerProvider).phase,
        PlexConnectionPhase.linking,
      );

      // The restore lands while the user is away in the browser: the card
      // must not flip out from under the flow…
      store.readGate.complete();
      await _settle();
      expect(
        container.read(plexSettingsControllerProvider).phase,
        PlexConnectionPhase.linking,
      );

      // …but the restored session is live, so cancelling shows it connected.
      notifier.cancelPlexLink();
      expect(
        container.read(plexSettingsControllerProvider).phase,
        PlexConnectionPhase.connected,
      );
      expect(notifier.session, isNotNull);

      tvClient.gate.complete();
      await flow;
    });

    test(
        'a restore read failure landing mid-flow does not clobber the sign-in '
        'with a disconnected error', () async {
      // The slow startup read ultimately FAILS, while the user has already
      // started "Connect with Plex".
      final store = _GatedReadStore(null,
          readErrorAfterGate: StateError('keystore gone'));
      final tvClient = _GatedPinTvClient();
      final container = _container(store: store, tvClient: tvClient);
      final notifier = container.read(plexSettingsControllerProvider.notifier);

      final Future<void> flow = notifier.connectWithPlex();
      await _settle();
      expect(
        container.read(plexSettingsControllerProvider).phase,
        PlexConnectionPhase.linking,
      );

      // The failed restore must not replace the linking card with a
      // disconnected restore error (which would strip Cancel/reopen).
      store.readGate.complete();
      await _settle();
      final mid = container.read(plexSettingsControllerProvider);
      expect(mid.phase, PlexConnectionPhase.linking);
      expect(mid.errorMessage, isNull);

      // The flow's controls still work.
      notifier.cancelPlexLink();
      expect(
        container.read(plexSettingsControllerProvider).phase,
        PlexConnectionPhase.disconnected,
      );

      tvClient.gate.complete();
      await flow;
    });

    test(
        'a slow restore completing while the picked server is probed does not '
        'clobber the sign-in', () async {
      final identityGate = Completer<void>();
      final client = _GatedIdentityClient(
        identityGate: identityGate,
        identity:
            const PlexServerIdentity(machineIdentifier: 'fake-machine-id'),
        sections: const [_musicSection],
      );
      // The restore would bring back an OLD, different session.
      final store = _GatedReadStore(
        _session.copyWith(machineIdentifier: 'old-machine'),
      );
      final container = _container(
        client: client,
        store: store,
        tvClient: FakePlexTvClient(
          checkPinScript: <Object?>[_accountToken],
          resources: const <PlexResource>[_officeResource],
        ),
      );
      final notifier = container.read(plexSettingsControllerProvider.notifier);

      final Future<void> flow = notifier.connectWithPlex();
      // Advance to the connecting probe (single server auto-connects), held at
      // the gated fetchIdentity.
      await _settle();
      await _settle();
      var state = container.read(plexSettingsControllerProvider);
      expect(state.phase, PlexConnectionPhase.connecting);
      // A PIN-flow connecting (servers known) - not the manual form, which
      // `isLinkFlowActive` alone couldn't tell apart.
      expect(state.servers, isNotEmpty);

      // The slow restore completes mid-probe - it must not clobber the
      // in-progress sign-in with the old restored session.
      store.readGate.complete();
      await _settle();
      state = container.read(plexSettingsControllerProvider);
      expect(state.phase, PlexConnectionPhase.connecting);
      expect(state.baseUrl, isNull); // not the restored old base URL

      // Releasing the probe completes the flow against the picked server.
      identityGate.complete();
      await flow;
      state = container.read(plexSettingsControllerProvider);
      expect(state.phase, PlexConnectionPhase.connected);
      expect(state.serverName, 'Office Server');
      expect(notifier.session!.machineIdentifier, 'fake-machine-id');
    });

    test('a picked server that never answers can be cancelled', () async {
      final identityGate = Completer<void>();
      final store = _FlakyPlexSessionStore(initialSession: _session);
      final container = _container(
        client: _GatedIdentityClient(
          identityGate: identityGate,
          identity:
              const PlexServerIdentity(machineIdentifier: 'fake-machine-id'),
          sections: const [_musicSection],
        ),
        store: store,
        tvClient: FakePlexTvClient(
          checkPinScript: <Object?>[_accountToken],
          resources: const <PlexResource>[_officeResource],
        ),
      );
      final notifier = container.read(plexSettingsControllerProvider.notifier);
      await notifier.ensureLoaded();

      final Future<void> flow = notifier.connectWithPlex();
      await _settle();
      await _settle();
      expect(container.read(plexSettingsControllerProvider).phase,
          PlexConnectionPhase.connecting);

      notifier.cancelPlexLink();
      expect(container.read(plexSettingsControllerProvider).phase,
          PlexConnectionPhase.connected);

      // The server answers after all: the session from before stays.
      identityGate.complete();
      await flow;
      await _settle();
      expect(notifier.session!.machineIdentifier, 'machine-abc');
      expect((await store.read())!.machineIdentifier, 'machine-abc');
    });

    test('cancelling while the new session is saved puts the old one back',
        () async {
      final store = _SlowWriteStore(_session);
      final container = _container(
        client: FakePlexClient(
          identity:
              const PlexServerIdentity(machineIdentifier: 'fake-machine-id'),
          sections: const [_musicSection],
        ),
        store: store,
        tvClient: FakePlexTvClient(
          checkPinScript: <Object?>[_accountToken],
          resources: const <PlexResource>[_officeResource],
        ),
      );
      final notifier = container.read(plexSettingsControllerProvider.notifier);
      await notifier.ensureLoaded();
      store.holdWrites = true;
      final Future<void> flow = notifier.connectWithPlex();
      await pumpEventQueue();
      expect(store.heldWrites, hasLength(1));

      notifier.cancelPlexLink();
      store.holdWrites = false;
      store.heldWrites.single.complete();
      await flow;
      await pumpEventQueue();
      expect(container.read(plexSettingsControllerProvider).phase,
          PlexConnectionPhase.connected);
      expect(notifier.session!.machineIdentifier, 'machine-abc');
      expect((await store.read())!.machineIdentifier, 'machine-abc');
    });

    test(
        'a slow restore completing while a server PICKED from the multi-server '
        'list is being probed does not clobber the sign-in', () async {
      // The reviewer's exact scenario: a multi-server account, the user picks
      // a server from the list, and the slow startup restore finishes while
      // that picked server is being probed/connected.
      final identityGate = Completer<void>();
      final client = _GatedIdentityClient(
        identityGate: identityGate,
        identity: const PlexServerIdentity(machineIdentifier: 'machine-attic'),
        sections: const [_musicSection],
      );
      // The restore would bring back an OLD, different session.
      final store = _GatedReadStore(
        _session.copyWith(machineIdentifier: 'old-machine'),
      );
      final container = _container(
        client: client,
        store: store,
        tvClient: FakePlexTvClient(
          checkPinScript: <Object?>[_accountToken],
          // Two servers → the picker, no auto-connect.
          resources: const <PlexResource>[_officeResource, _atticResource],
        ),
      );
      final notifier = container.read(plexSettingsControllerProvider.notifier);

      // The whole sign-in runs to the picker (fetchIdentity isn't called until
      // a server is picked), so connectWithPlex can be awaited fully.
      await notifier.connectWithPlex();
      expect(
        container.read(plexSettingsControllerProvider).phase,
        PlexConnectionPhase.pickingServer,
      );

      // The user picks Attic; its probe is held at the gated fetchIdentity.
      final Future<bool> picked = notifier.selectServer('machine-attic');
      await _settle();
      var state = container.read(plexSettingsControllerProvider);
      expect(state.phase, PlexConnectionPhase.connecting);
      expect(state.servers, isNotEmpty);

      // The slow startup restore finishes mid-probe - it must not overwrite
      // the visible connecting state with the old restored session.
      store.readGate.complete();
      await _settle();
      state = container.read(plexSettingsControllerProvider);
      expect(state.phase, PlexConnectionPhase.connecting);
      expect(state.baseUrl, isNull); // not the restored old base URL

      // Releasing the probe completes the connection to the picked server.
      identityGate.complete();
      expect(await picked, isTrue);
      state = container.read(plexSettingsControllerProvider);
      expect(state.phase, PlexConnectionPhase.connected);
      expect(state.serverName, 'Attic NAS');
      expect(notifier.session!.machineIdentifier, 'machine-attic');
    });

    test(
        'a slow restore landing mid-flow does not swap the in-flight PIN '
        'client identity', () async {
      // The restore would bring back a session whose clientIdentifier differs
      // from the launch id the PIN flow minted its PIN with.
      final store = _GatedReadStore(
        _session.copyWith(
          machineIdentifier: 'old-machine',
          clientIdentifier: 'restored-install-id',
        ),
      );
      final tvClient =
          _GatedPinTvClient(checkPinScript: <Object?>[_accountToken])
            ..resources = const <PlexResource>[_officeResource];
      final container = _container(store: store, tvClient: tvClient);
      final notifier = container.read(plexSettingsControllerProvider.notifier);

      final launchId =
          container.read(plexClientIdentityProvider).clientIdentifier;
      expect(launchId, isNot('restored-install-id'));

      final Future<void> flow = notifier.connectWithPlex();
      await _settle();
      expect(
        container.read(plexSettingsControllerProvider).phase,
        PlexConnectionPhase.linking,
      );

      // The slow restore completes mid-flow. It must NOT publish the restored
      // client id - the in-flight PIN is bound to the launch id, so swapping
      // the X-Plex-Client-Identifier would break the approval.
      store.readGate.complete();
      await _settle();
      expect(
        container.read(plexClientIdentityProvider).clientIdentifier,
        launchId,
      );

      // The flow proceeds and connects under the identity it began with.
      tvClient.gate.complete();
      await flow;
      final state = container.read(plexSettingsControllerProvider);
      expect(state.phase, PlexConnectionPhase.connected);
      expect(notifier.session!.clientIdentifier, launchId);
      expect(
        container.read(plexClientIdentityProvider).clientIdentifier,
        launchId,
      );
    });

    test(
        'a flow failure after a deferred-publish restore announces the '
        'restored session identity', () async {
      // The slow restore brings back a session whose client id was deferred
      // (the flow owned the card); the flow then FAILS and falls back to that
      // session - its persisted client id must be announced, not left on the
      // temporary launch/PIN id.
      final store = _GatedReadStore(
        _session.copyWith(clientIdentifier: 'restored-install-id'),
      );
      // The PIN expires on the first poll, so the flow fails via _setFailure.
      final tvClient = _GatedPinTvClient(
        checkPinScript: <Object?>[PlexException.signInExpired()],
      );
      final container = _container(store: store, tvClient: tvClient);
      final notifier = container.read(plexSettingsControllerProvider.notifier);

      final launchId =
          container.read(plexClientIdentityProvider).clientIdentifier;
      expect(launchId, isNot('restored-install-id'));

      final Future<void> flow = notifier.connectWithPlex();
      await _settle();
      expect(
        container.read(plexSettingsControllerProvider).phase,
        PlexConnectionPhase.linking,
      );

      // The restore lands mid-flow: identity stays on the launch id (deferred).
      store.readGate.complete();
      await _settle();
      expect(
        container.read(plexClientIdentityProvider).clientIdentifier,
        launchId,
      );

      // The PIN expires → the flow fails and falls back to the restored
      // session as connected. That fallback must publish the restored id.
      tvClient.gate.complete();
      await flow;
      final state = container.read(plexSettingsControllerProvider);
      expect(state.phase, PlexConnectionPhase.connected);
      expect(state.errorMessage, contains('expired'));
      expect(state.baseUrl, _session.baseUrl);
      expect(
        container.read(plexClientIdentityProvider).clientIdentifier,
        'restored-install-id',
      );
      expect(notifier.session!.clientIdentifier, 'restored-install-id');
    });

    test(
        'no token - account, server-scoped, or shared - ever reaches the '
        'state through the whole flow', () async {
      final container = _container(
        tvClient: FakePlexTvClient(
          checkPinScript: <Object?>[null, _accountToken],
          resources: const <PlexResource>[_officeResource, _atticResource],
        ),
      );
      final notifier = container.read(plexSettingsControllerProvider.notifier);
      await _settle();

      const List<String> secrets = <String>[
        _accountToken,
        _serverScopedToken,
        'super-secret-attic-token',
      ];
      void expectStateTokenFree() {
        final state = container.read(plexSettingsControllerProvider);
        final List<String> texts = <String>[
          state.baseUrl ?? '',
          state.serverName ?? '',
          state.serverVersion ?? '',
          state.statusMessage ?? '',
          state.errorMessage ?? '',
          for (final PlexServerChoice server in state.servers)
            server.toString(),
        ];
        for (final String text in texts) {
          for (final String secret in secrets) {
            expect(text, isNot(contains(secret)));
          }
        }
      }

      await notifier.connectWithPlex();
      expectStateTokenFree();

      await notifier.selectServer('fake-machine-id');
      expectStateTokenFree();

      // And the live session still redacts its token when printed.
      final String text = notifier.session.toString();
      for (final String secret in secrets) {
        expect(text, isNot(contains(secret)));
      }
      expect(text, contains('<redacted>'));
    });
  });

  group('connect with Plex (user selection)', () {
    test('a multi-profile account shows the user picker before any sync',
        () async {
      final container = _container(
        tvClient: FakePlexTvClient(
          checkPinScript: <Object?>[_accountToken],
          homeUsers: const <PlexHomeUser>[_ownerUser, _kidUser],
          resources: const <PlexResource>[_officeResource],
        ),
      );
      final notifier = container.read(plexSettingsControllerProvider.notifier);
      await _settle();

      await notifier.connectWithPlex();

      final state = container.read(plexSettingsControllerProvider);
      expect(state.phase, PlexConnectionPhase.pickingUser);
      expect(state.users, const <PlexUserChoice>[
        PlexUserChoice(uuid: 'uuid-owner', title: 'Dad', admin: true),
        PlexUserChoice(uuid: 'uuid-kid', title: 'Kids', restricted: true),
      ]);
      // Nothing connected, synced, or even server-listed yet - the whole point
      // is that onboarding pauses here instead of barrelling into a sync.
      expect(state.servers, isEmpty);
      expect(notifier.session, isNull);
      expect(container.read(plexMusicSourceProvider), isNull);
    });

    test('picking the owner connects with the account token - no switch',
        () async {
      final store = InMemoryPlexSessionStore();
      final tvClient = FakePlexTvClient(
        checkPinScript: <Object?>[_accountToken],
        homeUsers: const <PlexHomeUser>[_ownerUser, _kidUser],
        resources: const <PlexResource>[_officeResource],
      );
      final container = _container(store: store, tvClient: tvClient);
      final notifier = container.read(plexSettingsControllerProvider.notifier);
      await _settle();
      await notifier.connectWithPlex();

      final ok = await notifier.selectUser('uuid-owner');

      expect(ok, isTrue);
      expect(
        container.read(plexSettingsControllerProvider).phase,
        PlexConnectionPhase.connected,
      );
      // The owner already holds the account token: no switch call was made…
      expect(tvClient.switchCount, 0);
      // …and the servers were listed as the owner.
      expect(tvClient.lastResourcesToken, _accountToken);
      expect((await store.read())!.token, _serverScopedToken);
    });

    test(
        'picking a managed profile switches into it and connects scoped to '
        'that profile', () async {
      final store = InMemoryPlexSessionStore();
      final tvClient = FakePlexTvClient(
        checkPinScript: <Object?>[_accountToken],
        homeUsers: const <PlexHomeUser>[_ownerUser, _kidUser],
        switchTokens: <String, String>{'uuid-kid': _kidsToken},
        // Unscoped, so the persisted token is the *profile* token - proof the
        // session (and so every later sync) is scoped to the picked user.
        resources: const <PlexResource>[_unscopedOfficeResource],
      );
      final container = _container(store: store, tvClient: tvClient);
      final notifier = container.read(plexSettingsControllerProvider.notifier);
      await _settle();
      await notifier.connectWithPlex();

      final ok = await notifier.selectUser('uuid-kid');

      expect(ok, isTrue);
      expect(
        container.read(plexSettingsControllerProvider).phase,
        PlexConnectionPhase.connected,
      );
      // The flow switched into the kid profile once…
      expect(tvClient.switchCount, 1);
      expect(tvClient.lastSwitchedUuid, 'uuid-kid');
      expect(tvClient.lastSwitchToken, _accountToken);
      // …and everything after the switch ran as that profile: the servers were
      // listed with the profile token, and the session carries it.
      expect(tvClient.lastResourcesToken, _kidsToken);
      expect((await store.read())!.token, _kidsToken);
    });

    test('a protected profile is switched with the entered PIN', () async {
      final tvClient = FakePlexTvClient(
        checkPinScript: <Object?>[_accountToken],
        homeUsers: const <PlexHomeUser>[_ownerUser, _protectedUser],
        switchTokens: <String, String>{'uuid-teen': 'teen-token'},
        resources: const <PlexResource>[_officeResource],
      );
      final container = _container(tvClient: tvClient);
      final notifier = container.read(plexSettingsControllerProvider.notifier);
      await _settle();
      await notifier.connectWithPlex();

      await notifier.selectUser('uuid-teen', pin: '4242');

      expect(tvClient.lastSwitchedUuid, 'uuid-teen');
      expect(tvClient.lastSwitchPin, '4242');
      expect(
        container.read(plexSettingsControllerProvider).phase,
        PlexConnectionPhase.connected,
      );
    });

    test('a wrong PIN returns to the user picker, then retries successfully',
        () async {
      final tvClient = FakePlexTvClient(
        checkPinScript: <Object?>[_accountToken],
        homeUsers: const <PlexHomeUser>[_ownerUser, _protectedUser],
        switchError: PlexException.signInRejected(),
        resources: const <PlexResource>[_officeResource],
      );
      final container = _container(tvClient: tvClient);
      final notifier = container.read(plexSettingsControllerProvider.notifier);
      await _settle();
      await notifier.connectWithPlex();

      final ok = await notifier.selectUser('uuid-teen', pin: '0000');

      expect(ok, isFalse);
      var state = container.read(plexSettingsControllerProvider);
      // Back on the picker, both profiles still offered, nothing connected.
      expect(state.phase, PlexConnectionPhase.pickingUser);
      expect(state.users, hasLength(2));
      expect(state.errorMessage, contains('PIN'));
      expect(state.errorKind, PlexErrorKind.unauthorized);
      expect(notifier.session, isNull);

      // Entering the right PIN switches and connects.
      tvClient.switchError = null;
      final retry = await notifier.selectUser('uuid-teen', pin: '4242');
      expect(retry, isTrue);
      state = container.read(plexSettingsControllerProvider);
      expect(state.phase, PlexConnectionPhase.connected);
      expect(state.errorMessage, isNull);
    });

    test('a single-profile account skips the picker entirely', () async {
      final tvClient = FakePlexTvClient(
        checkPinScript: <Object?>[_accountToken],
        // Plex Home off (or just the owner): one user, nothing to choose.
        homeUsers: const <PlexHomeUser>[_ownerUser],
        resources: const <PlexResource>[_officeResource],
      );
      final container = _container(tvClient: tvClient);
      final notifier = container.read(plexSettingsControllerProvider.notifier);
      await _settle();

      await notifier.connectWithPlex();

      // Straight to connected, as the owner - no picker, no switch.
      expect(
        container.read(plexSettingsControllerProvider).phase,
        PlexConnectionPhase.connected,
      );
      expect(tvClient.switchCount, 0);
      expect(tvClient.lastResourcesToken, _accountToken);
    });

    test('a home-users fetch failure falls back to connecting as the owner',
        () async {
      final tvClient = FakePlexTvClient(
        checkPinScript: <Object?>[_accountToken],
        homeUsersError: PlexException.plexTvError(503),
        resources: const <PlexResource>[_officeResource],
      );
      final container = _container(tvClient: tvClient);
      final notifier = container.read(plexSettingsControllerProvider.notifier);
      await _settle();

      await notifier.connectWithPlex();

      // The picker is an enhancement, never a gate: the sign-in still connects,
      // with no error from the swallowed profiles lookup.
      final state = container.read(plexSettingsControllerProvider);
      expect(state.phase, PlexConnectionPhase.connected);
      expect(state.errorMessage, isNull);
      expect(tvClient.lastResourcesToken, _accountToken);
    });

    test('cancelling from the user picker restores the signed-out card',
        () async {
      final store = InMemoryPlexSessionStore();
      final container = _container(
        store: store,
        tvClient: FakePlexTvClient(
          checkPinScript: <Object?>[_accountToken],
          homeUsers: const <PlexHomeUser>[_ownerUser, _kidUser],
          resources: const <PlexResource>[_officeResource],
        ),
      );
      final notifier = container.read(plexSettingsControllerProvider.notifier);
      await _settle();
      await notifier.connectWithPlex();
      expect(
        container.read(plexSettingsControllerProvider).phase,
        PlexConnectionPhase.pickingUser,
      );

      notifier.cancelPlexLink();

      expect(
        container.read(plexSettingsControllerProvider).phase,
        PlexConnectionPhase.disconnected,
      );
      // The abandoned flow released its profiles: picking now is a no-op.
      expect(await notifier.selectUser('uuid-kid'), isFalse);
      expect(await store.read(), isNull);
      expect(notifier.session, isNull);
    });

    test('selecting an unknown profile id is a no-op', () async {
      final container = _container(
        tvClient: FakePlexTvClient(
          checkPinScript: <Object?>[_accountToken],
          homeUsers: const <PlexHomeUser>[_ownerUser, _kidUser],
          resources: const <PlexResource>[_officeResource],
        ),
      );
      final notifier = container.read(plexSettingsControllerProvider.notifier);
      await _settle();
      await notifier.connectWithPlex();

      expect(await notifier.selectUser('uuid-nobody'), isFalse);
      expect(
        container.read(plexSettingsControllerProvider).phase,
        PlexConnectionPhase.pickingUser,
      );
    });

    test('no profile or account token ever reaches the state through the flow',
        () async {
      final container = _container(
        tvClient: FakePlexTvClient(
          checkPinScript: <Object?>[_accountToken],
          homeUsers: const <PlexHomeUser>[_ownerUser, _kidUser],
          switchTokens: <String, String>{'uuid-kid': _kidsToken},
          resources: const <PlexResource>[_unscopedOfficeResource],
        ),
      );
      final notifier = container.read(plexSettingsControllerProvider.notifier);
      await _settle();

      const List<String> secrets = <String>[_accountToken, _kidsToken];
      void expectStateTokenFree() {
        final state = container.read(plexSettingsControllerProvider);
        final List<String> texts = <String>[
          state.baseUrl ?? '',
          state.serverName ?? '',
          state.statusMessage ?? '',
          state.errorMessage ?? '',
          for (final PlexUserChoice user in state.users) user.toString(),
        ];
        for (final String text in texts) {
          for (final String secret in secrets) {
            expect(text, isNot(contains(secret)));
          }
        }
      }

      await notifier.connectWithPlex();
      expectStateTokenFree();
      await notifier.selectUser('uuid-kid');
      expectStateTokenFree();

      // The live session still redacts its (profile-scoped) token when printed.
      final String text = notifier.session.toString();
      for (final String secret in secrets) {
        expect(text, isNot(contains(secret)));
      }
    });
  });

  group("the play queue loses the old server's songs (#767)", () {
    // A ratingKey is a number its server hands out: plex:101 on another
    // server is another song.
    const Track serverA101 =
        Track(id: '101', title: 'Server A 101', uri: 'plex:101');
    const Track serverA102 =
        Track(id: '102', title: 'Server A 102', uri: 'plex:102');
    const Track onDisk = Track(id: '/m/x.flac', title: 'x', uri: '/m/x.flac');

    late FakePlaybackController player;

    setUp(() => player = FakePlaybackController());
    tearDown(() => player.dispose());

    Future<ProviderContainer> queuedOn(String server) async {
      final ProviderContainer container = _container(
        client: FakePlexClient(
          identity: PlexServerIdentity(machineIdentifier: server),
          sections: const [_musicSection],
        ),
        store: InMemoryPlexSessionStore(initialSession: _session),
        overrides: <Override>[
          localPlaybackControllerProvider.overrideWithValue(player),
        ],
      );
      await container
          .read(plexSettingsControllerProvider.notifier)
          .ensureLoaded();
      container.read(localPlaybackControllerProvider);
      await player.playTracks(<Track>[serverA101, onDisk, serverA102]);
      return container;
    }

    test('connecting to another server takes them out, the playing one too',
        () async {
      final ProviderContainer container = await queuedOn('other-machine');

      final bool ok = await container
          .read(plexSettingsControllerProvider.notifier)
          .connect(url: 'https://new.example.com:32400', token: 'other-token');
      await _settle();

      expect(ok, isTrue);
      expect(player.state.currentTrack?.uri, onDisk.uri);
      expect(player.state.upNext, isEmpty);
      expect(player.state.previous, isEmpty);
    });

    test('connecting to the same server again keeps them', () async {
      final ProviderContainer container =
          await queuedOn(_session.machineIdentifier);

      final bool ok = await container
          .read(plexSettingsControllerProvider.notifier)
          .connect(url: _session.baseUrl, token: 'new-token');
      await _settle();

      expect(ok, isTrue);
      expect(player.removeTracksCount, 0);
      expect(player.state.currentTrack?.uri, serverA101.uri);
    });

    test('disconnecting takes them out with the library', () async {
      final ProviderContainer container =
          await queuedOn(_session.machineIdentifier);

      await container
          .read(plexSettingsControllerProvider.notifier)
          .disconnect();

      expect(player.state.currentTrack?.uri, onDisk.uri);
      expect(player.state.upNext, isEmpty);
    });
  });
}
