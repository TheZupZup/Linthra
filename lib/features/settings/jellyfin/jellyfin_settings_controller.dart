import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/app_info.dart';
import '../../../core/models/jellyfin_session.dart';
import '../../../core/models/playlist.dart';
import '../../../core/services/local_network/local_network_access.dart';
import '../../../core/services/remote_cache/remote_cache_key.dart';
import '../../../core/sources/jellyfin/jellyfin_account_fingerprint.dart';
import '../../../core/sources/jellyfin/jellyfin_api.dart';
import '../../../core/sources/jellyfin/jellyfin_diagnostics.dart';
import '../../../core/sources/jellyfin/jellyfin_exception.dart';
import '../../../core/sources/jellyfin/jellyfin_music_source.dart';
import '../../../core/sources/jellyfin/jellyfin_server_capabilities.dart';
import '../../../core/sources/jellyfin/jellyfin_track_mapper.dart';
import '../../../core/sources/music_provider.dart';
import '../../../core/sources/source_availability.dart';
import '../../../data/repositories/favorites_repository_provider.dart';
import '../../../data/repositories/jellyfin_session_store_provider.dart';
import '../../../data/repositories/playlist_repository_provider.dart';
import '../../../data/repositories/remote_cache_index_provider.dart';
import '../../../l10n/app_localizations.dart';
import '../../language/app_language_controller.dart';
import '../../library/source_preference_controller.dart';
import '../local_network/local_network_providers.dart';
import '../source/connection_messages.dart';
import '../source/session_changes.dart';
import 'jellyfin_settings_providers.dart';
import 'jellyfin_settings_state.dart';
import 'jellyfin_sync_controller.dart';

/// Drives the Jellyfin settings screen: loads any saved session, tests a
/// connection, signs in, and clears settings.
///
/// It is the single coordinator between the three separated concerns - the
/// authenticator (auth), the session store (persistence), and the source
/// (library access) - so the UI only ever talks to this controller and its
/// [JellyfinSettingsState], never to HTTP or storage.
///
/// The live [session] (with its token) is kept privately for building the
/// source; it is never exposed through the public [state], never logged, and
/// the password handed to [signIn] is forwarded once and never retained.
class JellyfinSettingsController extends Notifier<JellyfinSettingsState> {
  JellyfinSession? _session;
  late final Future<void> _initialLoad;

  /// Moves on every connection test, sign-in and [clear]. An attempt that
  /// finds it moved when its server (or the keyring) finally answers was let
  /// go of, and drops its result.
  int _attempt = 0;

  /// Set once a sign-in or a [clear] has decided what the session is, so a
  /// startup restore still waiting on the keyring can't undo it.
  bool _restoreSuperseded = false;

  /// Whether the keyring may hold a session: true until it is known not to.
  bool _maybeSaved = true;

  final SessionChanges _changes = SessionChanges();

  /// The live signed-in session, or `null` when not connected. Used to build a
  /// [JellyfinMusicSource]; callers must not log it.
  JellyfinSession? get session => _session;

  @override
  JellyfinSettingsState build() {
    // Load any persisted session in the background; until it lands the UI shows
    // the disconnected state, then flips to connected if one is found. The
    // future is retained so startup can await it (see [ensureLoaded]).
    _initialLoad = _loadPersisted();
    return const JellyfinSettingsState();
  }

  /// Completes once the persisted session has been loaded (or confirmed absent).
  ///
  /// `main` awaits this at startup so the signed-in source is ready *before* the
  /// user can tap play. Without it, the first Jellyfin stream after launch could
  /// race the background load, see no session, and fail with "not signed in" -
  /// which made streaming look like it required a prior download. Idempotent:
  /// repeated calls return the same in-flight/completed load.
  Future<void> ensureLoaded() => _initialLoad;

  Future<void> _loadPersisted() async {
    final JellyfinSession? saved;
    try {
      saved = await ref.read(jellyfinSessionStoreProvider).read();
    } catch (error) {
      // A keyring that is missing, locked or denied must not break startup or
      // playback: stay disconnected, but say so (statically, token-free) so a
      // user who *was* signed in isn't left wondering where their server went.
      // A missing or corrupt record already reads back as null inside the
      // store and stays silent. Nothing is retried and nothing is written
      // anywhere else.
      //
      // Only when nothing has taken over the card in the meantime: a locked
      // keyring can block this read behind an unlock prompt for as long as the
      // user leaves it there, and a sign-in that already started (or finished)
      // in that time owns the state now.
      if (!_restoreSuperseded &&
          _session == null &&
          state.phase == JellyfinConnectionPhase.disconnected &&
          state.errorMessage == null) {
        state = JellyfinSettingsState(
          errorMessage: _l10n.ctrlJellyfinRestoreFailed(
            storageRemedyMessage(_l10n, error),
          ),
        );
      }
      return;
    }
    if (_restoreSuperseded) return;
    if (saved == null) {
      _maybeSaved = false;
      return;
    }
    _session = saved;
    state = JellyfinSettingsState(
      phase: JellyfinConnectionPhase.connected,
      baseUrl: saved.baseUrl,
      username: saved.userName,
      serverName: saved.serverName,
      serverVersion: saved.serverVersion,
      productName: saved.productName,
      statusMessage: _connectedMessage(saved),
    );
  }

  /// Tests that [url] points to a reachable Jellyfin server. Returns whether it
  /// succeeded; details land in [state]. Needs no credentials.
  Future<bool> testConnection(String url) async {
    final int attempt = ++_attempt;
    state = JellyfinSettingsState(
      phase: JellyfinConnectionPhase.testing,
      baseUrl: url,
      username: state.username,
      serverName: state.serverName,
      serverVersion: state.serverVersion,
      productName: state.productName,
    );
    try {
      await requireLocalNetworkFor(ref, url);
      if (attempt != _attempt) return false;
      final JellyfinServerInfo info =
          await ref.read(jellyfinAuthenticatorProvider).testConnection(url);
      if (attempt != _attempt) return false;
      state = JellyfinSettingsState(
        phase: JellyfinConnectionPhase.tested,
        baseUrl: url,
        username: state.username,
        serverName: info.serverName,
        serverVersion: info.version,
        productName: info.productName,
        statusMessage: _l10n.ctrlJellyfinTested(info.serverName, info.version),
      );
      return true;
    } catch (error) {
      if (attempt != _attempt) return false;
      final JellyfinException failure = _typed(error);
      _setFailure(_failureMessage(error, failure),
          kind: failure.kind, url: url, username: state.username);
      return false;
    }
  }

  /// Signs in with [url] + [username] + [password], persists the resulting
  /// session, and flips to connected. Returns whether it succeeded.
  ///
  /// The password is forwarded to the authenticator once and never stored.
  Future<bool> signIn({
    required String url,
    required String username,
    required String password,
  }) async {
    // What a test learned is only about the address it tested. The field can
    // be edited between the test and this sign-in, and another server's name
    // and version would then be saved with this session and shown as its own.
    final JellyfinServerInfo? tested =
        url == state.baseUrl ? _knownServerInfo() : null;
    final int attempt = ++_attempt;
    state = JellyfinSettingsState(
      phase: JellyfinConnectionPhase.signingIn,
      baseUrl: url,
      username: username,
      serverName: state.serverName,
      serverVersion: state.serverVersion,
      productName: state.productName,
    );
    try {
      await requireLocalNetworkFor(ref, url);
      if (attempt != _attempt) return false;
      final JellyfinSession newSession =
          await ref.read(jellyfinAuthenticatorProvider).signIn(
                rawUrl: url,
                username: username,
                password: password,
                serverInfo: tested,
              );
      final bool adopted = await _changes.run(() async {
        if (attempt != _attempt) return false;
        try {
          _maybeSaved = true;
          await ref.read(jellyfinSessionStoreProvider).write(newSession);
        } catch (error) {
          if (attempt != _attempt) return false;
          // The new session couldn't reach the keyring. Adopting it anyway would
          // look signed in until the next launch and then silently be gone, so
          // don't: report it and let the user fix the keyring and retry. The
          // token is dropped here rather than kept anywhere else.
          _setFailure(
            _l10n.ctrlJellyfinSaveFailed(storageRemedyMessage(_l10n, error)),
            url: url,
            username: username,
          );
          return false;
        }
        // Let go of while the keyring was saving it: the clear queued behind
        // this removes what was just written.
        if (attempt != _attempt) return false;
        _session = newSession;
        _restoreSuperseded = true;
        // The just-signed-in server becomes the active/default provider for
        // picking among duplicate sources, so a song that also lives on another
        // server now prefers Jellyfin. Persisted and best-effort.
        unawaited(
          ref
              .read(librarySourcePriorityProvider.notifier)
              .markPreferred(MusicProviders.jellyfin.sourceId),
        );
        state = JellyfinSettingsState(
          phase: JellyfinConnectionPhase.connected,
          baseUrl: newSession.baseUrl,
          username: newSession.userName,
          serverName: newSession.serverName,
          serverVersion: newSession.serverVersion,
          productName: newSession.productName,
          statusMessage: _connectedMessage(newSession),
        );
        return true;
      });
      if (!adopted) return false;
      // Onboarding: start the first library sync for this connection so the
      // library fills in on its own, without the user hunting for "Sync
      // library". Fire-and-forget - sign-in returns now and the UI reflects the
      // sync's progress/result through JellyfinSyncState - and it only actually
      // syncs the first time for a given server/account (see autoSyncIfNeeded),
      // so reconnecting the same account won't trigger an unsolicited resync.
      unawaited(
        ref.read(jellyfinSyncControllerProvider.notifier).autoSyncIfNeeded(),
      );
      return true;
    } catch (error) {
      if (attempt != _attempt) return false;
      final JellyfinException failure = _typed(error);
      _setFailure(_failureMessage(error, failure),
          kind: failure.kind, url: url, username: username);
      return false;
    }
  }

  /// [error] as the [JellyfinException] it reports. Anything else (a
  /// response that broke parsing, say) still has to end a test or sign-in,
  /// or the card would stay busy until a restart.
  static JellyfinException _typed(Object error) => error is JellyfinException
      ? error
      : error is LocalNetworkBlockedException
          ? JellyfinException(error.message,
              kind: JellyfinErrorKind.notReachable)
          : JellyfinException.unsupportedResponse();

  /// The line shown for [error] ([failure] is [_typed] of it), in the app
  /// language.
  String _failureMessage(Object error, JellyfinException failure) =>
      localNetworkBlockedMessageFor(_l10n, error) ??
      jellyfinErrorMessage(_l10n, failure);

  AppLocalizations get _l10n => ref.read(appStringsProvider);

  /// Clears the saved session and resets to the disconnected state.
  ///
  /// Also tears down this account's *derived* state so nothing lingers - or
  /// crosses over to a different account on the next sign-in: the server-synced
  /// favourites and imported Jellyfin playlists are dropped (on-device
  /// favourites and local-only playlists are kept), and the now-stale
  /// "Synced N tracks" status is reset.
  ///
  /// Of the synced library, the songs downloaded on this device stay and
  /// play offline; the rest leave it (#939). What stays is this account's: a
  /// different account signing in next clears it before its own sync.
  ///
  /// Also lets go of a test or sign-in still waiting on its server or on the
  /// keyring: the card is usable again at once, whatever they do next, and
  /// what they answer later is dropped.
  Future<void> clear() {
    final int attempt = ++_attempt;
    _restoreSuperseded = true;
    if (_session == null) {
      state = JellyfinSettingsState(statusMessage: _l10n.ctrlConnectionStopped);
      if (!_maybeSaved) return Future<void>.value();
    }
    return _changes.run(() => _forgetServer(attempt));
  }

  Future<void> _forgetServer(int attempt) async {
    final JellyfinSession? signingOut = _session;
    try {
      await ref.read(jellyfinSessionStoreProvider).clear();
    } catch (error) {
      // The token would stay in the keyring; report it rather than pretending
      // the sign-out happened. Nothing else is torn down, so a retry after
      // unlocking the keyring completes the same sign-out.
      if (attempt != _attempt) return;
      _setFailure(
        _l10n.ctrlJellyfinRemoveFailed(storageRemedyMessage(_l10n, error)),
      );
      return;
    }
    _session = null;
    _maybeSaved = false;
    await ref.read(jellyfinSyncControllerProvider.notifier).leaveLibrary(
          signingOut == null ? null : jellyfinAccountFingerprint(signingOut),
        );
    try {
      // Scope the drop to Jellyfin so a still-connected Subsonic/Navidrome
      // account keeps its server hearts and imported playlists.
      await ref
          .read(favoritesRepositoryProvider)
          .clearRemote(providerScheme: JellyfinTrackMapper.uriScheme);
    } catch (_) {
      // A storage hiccup must not block sign-out; the session is already gone.
    }
    try {
      await ref
          .read(playlistRepositoryProvider)
          .clearRemote(source: PlaylistSource.jellyfin);
    } catch (_) {
      // Same: never let a playlist-store hiccup block sign-out.
    }
    ref.invalidate(jellyfinSyncControllerProvider);
    // A new attempt started meanwhile owns the card now.
    if (attempt == _attempt) {
      state = JellyfinSettingsState(statusMessage: _l10n.ctrlJellyfinSignedOut);
    }
    // Drop this account's prepared-track records from the durable remote cache
    // index so a signed-out library leaves no footprint. Done after the visible
    // state has already returned to the signed-out form so this best-effort,
    // credential-free cleanup (removeSource never throws) can't delay sign-out.
    await ref
        .read(remoteCacheIndexProvider)
        .removeSource(RemoteCacheKey.sourceIdJellyfin);
  }

  /// Reports an error without dropping an existing connection: a failed test or
  /// re-auth keeps any session that's still valid, it just surfaces the message
  /// (and the error [kind] for the diagnostics report).
  void _setFailure(
    String message, {
    JellyfinErrorKind? kind,
    String? url,
    String? username,
  }) {
    final JellyfinSession? current = _session;
    state = JellyfinSettingsState(
      phase: current != null
          ? JellyfinConnectionPhase.connected
          : JellyfinConnectionPhase.disconnected,
      baseUrl: current?.baseUrl ?? url,
      username: current?.userName ?? username,
      // While a session still stands, keep its server identity; when
      // disconnected, drop any previously-known server so a failed test of a
      // *different* address can't report the old server in diagnostics.
      serverName: current?.serverName,
      serverVersion: current?.serverVersion,
      productName: current?.productName,
      statusMessage: current != null ? _connectedMessage(current) : null,
      errorMessage: message,
      errorKind: kind,
    );
  }

  /// The server info already known from a prior connection test or the loaded
  /// session, so sign-in needn't re-read it. Null when nothing is known yet.
  JellyfinServerInfo? _knownServerInfo() {
    final String? name = state.serverName;
    final String? version = state.serverVersion;
    if (name == null || name.isEmpty || version == null || version.isEmpty) {
      return null;
    }
    return JellyfinServerInfo(
      serverName: name,
      version: version,
      productName: state.productName,
    );
  }

  /// A secret-free diagnostics report for the "Copy Jellyfin diagnostics"
  /// action, assembled from display-safe state only - never the token,
  /// password, or a full authenticated URL (the address is reduced to its host).
  ///
  /// [availability] is the live result of the last reachability probe, passed in
  /// by the caller (the settings section) rather than read here, so this
  /// controller keeps no dependency on the availability notifier that watches
  /// it. When it is supplied, a configured connection reports what the server
  /// actually answered instead of a flat "connected" - the whole point of
  /// separating *configured* from *reachable*.
  String diagnosticsReport({SourceAvailability? availability}) {
    final String? version = state.serverVersion;
    return JellyfinDiagnostics.describe(
      appVersion: AppInfo.version,
      connectionState: _connectionStateLabel(availability),
      serverHost: JellyfinDiagnostics.hostOnly(state.baseUrl),
      serverName: state.serverName,
      serverVersion: version,
      productName: state.productName,
      versionSupport:
          version != null ? jellyfinServerSupportFor(version) : null,
      lastErrorKind: state.errorKind?.name,
    );
  }

  String _connectionStateLabel(SourceAvailability? availability) {
    switch (state.phase) {
      case JellyfinConnectionPhase.connected:
        return availability == null
            ? 'connected'
            : configuredSourceAvailabilityLabel(availability);
      case JellyfinConnectionPhase.tested:
        return 'tested (not signed in)';
      case JellyfinConnectionPhase.testing:
        return 'testing';
      case JellyfinConnectionPhase.signingIn:
        return 'signing in';
      case JellyfinConnectionPhase.disconnected:
        return 'disconnected';
    }
  }

  String _connectedMessage(JellyfinSession session) {
    final String who =
        (session.userName != null && session.userName!.isNotEmpty)
            ? session.userName!
            : _l10n.ctrlSignedInYou;
    final String? server = session.serverName;
    return server != null && server.isNotEmpty
        ? _l10n.ctrlJellyfinSignedInOn(who, server)
        : _l10n.ctrlJellyfinSignedIn(who);
  }
}

final jellyfinSettingsControllerProvider =
    NotifierProvider<JellyfinSettingsController, JellyfinSettingsState>(
  JellyfinSettingsController.new,
);

/// The Jellyfin library source for the current session, or `null` when not
/// connected.
///
/// This is the seam that syncs the Jellyfin catalog into the
/// `MusicLibraryRepository` (via `JellyfinSyncController`) and that the playback
/// resolver reads to mint streaming URLs at play time. It rebuilds when the
/// connection toggles, reading the live session from the controller.
final jellyfinMusicSourceProvider = Provider<JellyfinMusicSource?>((ref) {
  final bool connected = ref.watch(
    jellyfinSettingsControllerProvider.select((s) => s.isConnected),
  );
  if (!connected) {
    return null;
  }
  final JellyfinSession? session =
      ref.read(jellyfinSettingsControllerProvider.notifier).session;
  if (session == null) {
    return null;
  }
  return JellyfinMusicSource(
    session: session,
    client: ref.read(jellyfinClientProvider),
  );
});
