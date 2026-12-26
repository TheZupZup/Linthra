import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/models/playlist.dart';
import '../../../core/models/subsonic_session.dart';
import '../../../core/services/local_network/local_network_access.dart';
import '../../../core/services/remote_cache/remote_cache_key.dart';
import '../../../core/sources/music_provider.dart';
import '../../../core/sources/subsonic/subsonic_account_fingerprint.dart';
import '../../../core/sources/subsonic/subsonic_api.dart';
import '../../../core/sources/subsonic/subsonic_exception.dart';
import '../../../core/sources/subsonic/subsonic_music_source.dart';
import '../../../core/sources/subsonic/subsonic_track_mapper.dart';
import '../../../data/repositories/favorites_repository_provider.dart';
import '../../../data/repositories/playlist_repository_provider.dart';
import '../../../data/repositories/remote_cache_index_provider.dart';
import '../../../data/repositories/subsonic_session_store_provider.dart';
import '../../../data/repositories/subsonic_sync_pending_store_provider.dart';
import '../../../l10n/app_localizations.dart';
import '../../language/app_language_controller.dart';
import '../../library/source_preference_controller.dart';
import '../local_network/local_network_providers.dart';
import '../source/connection_messages.dart';
import '../source/session_changes.dart';
import 'subsonic_settings_providers.dart';
import 'subsonic_settings_state.dart';
import 'subsonic_sync_controller.dart';

/// Drives the Subsonic/Navidrome settings screen: loads any saved session,
/// tests a connection, signs in, and clears settings.
///
/// The single coordinator between the three separated concerns - the
/// authenticator (auth), the session store (persistence), and the source
/// (library access) - so the UI only ever talks to this controller and its
/// [SubsonicSettingsState], never to HTTP or storage.
///
/// The live [session] (with its salt+token) is kept privately for building the
/// source; it is never exposed through the public [state], never logged, and the
/// password handed to [signIn]/[testConnection] is forwarded once (to derive the
/// token) and never retained, unless the user opted into legacy sign-in, where
/// the session keeps it, in the encrypted store only.
class SubsonicSettingsController extends Notifier<SubsonicSettingsState> {
  SubsonicSession? _session;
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
  /// [SubsonicMusicSource]; callers must not log it.
  SubsonicSession? get session => _session;

  @override
  SubsonicSettingsState build() {
    _initialLoad = _loadPersisted();
    return const SubsonicSettingsState();
  }

  /// Completes once the persisted session has been loaded (or confirmed absent).
  /// `main` awaits this at startup so a synced Subsonic track can stream on the
  /// first tap. Idempotent.
  Future<void> ensureLoaded() => _initialLoad;

  /// Whether the startup restore couldn't read the saved session (a locked,
  /// missing or refusing keyring), as opposed to there being none to read.
  bool get restoreFailed => _restoreFailed;
  bool _restoreFailed = false;

  Future<void> _loadPersisted() async {
    final SubsonicSession? saved;
    try {
      saved = await ref.read(subsonicSessionStoreProvider).read();
    } catch (error) {
      _restoreFailed = true;
      // A keyring that is missing, locked or denied must not break startup or
      // playback: stay disconnected, but say so (statically, credential-free)
      // so a user who *was* signed in isn't left wondering where their server
      // went. A missing or corrupt record already reads back as null inside
      // the store and stays silent.
      //
      // Only when nothing has taken over the card in the meantime: a locked
      // keyring can block this read behind an unlock prompt for as long as the
      // user leaves it there, and a sign-in that already started (or finished)
      // in that time owns the state now.
      if (!_restoreSuperseded &&
          _session == null &&
          state.phase == SubsonicConnectionPhase.disconnected &&
          state.errorMessage == null) {
        state = SubsonicSettingsState(
          errorMessage: _l10n.ctrlSubsonicRestoreFailed(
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
    state = SubsonicSettingsState(
      phase: SubsonicConnectionPhase.connected,
      baseUrl: saved.baseUrl,
      username: saved.username,
      serverType: saved.serverType,
      serverVersion: saved.serverVersion,
      apiVersion: saved.apiVersion,
      isLegacy: saved.isLegacy,
      statusMessage: _connectedMessage(saved.username, saved.serverType),
    );
  }

  /// Tests that [url] + credentials reach a Subsonic server that accepts them.
  /// Returns whether it succeeded; details land in [state]. The password is
  /// forwarded once (to derive the token) and never stored.
  Future<bool> testConnection({
    required String url,
    required String username,
    required String password,
    bool useLegacy = false,
  }) async {
    final int attempt = ++_attempt;
    state = SubsonicSettingsState(
      phase: SubsonicConnectionPhase.testing,
      baseUrl: url,
      username: username,
    );
    try {
      await requireLocalNetworkFor(ref, url);
      if (attempt != _attempt) return false;
      final SubsonicServerInfo info =
          await ref.read(subsonicAuthenticatorProvider).testConnection(
                rawUrl: url,
                username: username,
                password: password,
                useLegacy: useLegacy,
              );
      if (attempt != _attempt) return false;
      state = SubsonicSettingsState(
        phase: SubsonicConnectionPhase.tested,
        baseUrl: url,
        username: username,
        serverType: info.type,
        serverVersion: info.serverVersion,
        apiVersion: info.apiVersion,
        statusMessage: info.serverVersion != null
            ? _l10n.ctrlSubsonicTestedVersion(
                info.displayProduct,
                info.serverVersion!,
              )
            : _l10n.ctrlSubsonicTested(info.displayProduct),
      );
      return true;
    } catch (error) {
      if (attempt != _attempt) return false;
      final SubsonicException failure = _typed(error);
      _setFailure(_failureMessage(error, failure),
          kind: failure.kind, url: url, username: username);
      return false;
    }
  }

  /// Signs in with [url] + [username] + [password], persists the resulting
  /// session (only its derived salt+token), and flips to connected. Returns
  /// whether it succeeded.
  Future<bool> signIn({
    required String url,
    required String username,
    required String password,
    bool useLegacy = false,
  }) async {
    final int attempt = ++_attempt;
    state = SubsonicSettingsState(
      phase: SubsonicConnectionPhase.signingIn,
      baseUrl: url,
      username: username,
    );
    try {
      await requireLocalNetworkFor(ref, url);
      if (attempt != _attempt) return false;
      final SubsonicSession newSession =
          await ref.read(subsonicAuthenticatorProvider).signIn(
                rawUrl: url,
                username: username,
                password: password,
                useLegacy: useLegacy,
              );
      final bool adopted = await _changes.run(() async {
        if (attempt != _attempt) return false;
        try {
          _maybeSaved = true;
          await ref.read(subsonicSessionStoreProvider).write(newSession);
        } catch (error) {
          if (attempt != _attempt) return false;
          // The new session couldn't reach the keyring. Adopting it anyway would
          // look signed in until the next launch and then silently be gone, so
          // don't: report it and let the user fix the keyring and retry. The
          // derived salt+token is dropped here rather than kept anywhere else.
          _setFailure(
            _l10n.ctrlSubsonicSaveFailed(storageRemedyMessage(_l10n, error)),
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
        // picking among duplicate sources: a song that also lives on Jellyfin now
        // prefers Navidrome/Subsonic. Persisted and best-effort.
        unawaited(
          ref
              .read(librarySourcePriorityProvider.notifier)
              .markPreferred(MusicProviders.subsonic.sourceId),
        );
        state = SubsonicSettingsState(
          phase: SubsonicConnectionPhase.connected,
          baseUrl: newSession.baseUrl,
          username: newSession.username,
          serverType: newSession.serverType,
          serverVersion: newSession.serverVersion,
          apiVersion: newSession.apiVersion,
          isLegacy: newSession.isLegacy,
          statusMessage:
              _connectedMessage(newSession.username, newSession.serverType),
        );
        return true;
      });
      if (!adopted) return false;
      // Onboarding: start the first library sync for this connection so the
      // library (tracks, playlists, favourites) fills in on its own, without
      // the user hunting for "Sync Navidrome library". Fire-and-forget -
      // sign-in returns now and the UI reflects the sync's progress/result
      // through SubsonicSyncState - and it only actually syncs the first time
      // for a given server/account (see autoSyncIfNeeded), so reconnecting the
      // same account won't trigger an unsolicited resync. Mirrors Jellyfin.
      unawaited(
        ref.read(subsonicSyncControllerProvider.notifier).autoSyncIfNeeded(),
      );
      return true;
    } catch (error) {
      if (attempt != _attempt) return false;
      final SubsonicException failure = _typed(error);
      _setFailure(_failureMessage(error, failure),
          kind: failure.kind, url: url, username: username);
      return false;
    }
  }

  /// The line shown for [error] ([failure] is [_typed] of it), in the app
  /// language.
  String _failureMessage(Object error, SubsonicException failure) =>
      localNetworkBlockedMessageFor(_l10n, error) ??
      subsonicErrorMessage(_l10n, failure);

  AppLocalizations get _l10n => ref.read(appStringsProvider);

  /// [error] as the [SubsonicException] it reports. Anything else (a
  /// response that broke parsing, say) still has to end a test or sign-in,
  /// or the card would stay busy until a restart.
  static SubsonicException _typed(Object error) => error is SubsonicException
      ? error
      : error is LocalNetworkBlockedException
          ? SubsonicException(error.message,
              kind: SubsonicErrorKind.notReachable)
          : SubsonicException.unsupportedResponse();

  /// Clears the saved session and resets to the disconnected state, also
  /// resetting the now-stale "Synced N tracks" status so it can't linger into a
  /// later sign-in.
  ///
  /// Drops this account's server-mirrored favourites and imported Navidrome
  /// playlists (scoped to Subsonic, so a still-connected Jellyfin account keeps
  /// its own); on-device favourites and local-only playlists are kept.
  ///
  /// The synced songs leave the library (#939): none of them can play
  /// signed out. Their downloaded files stay on this device, set aside until
  /// this server is connected again.
  ///
  /// Also lets go of a test or sign-in still waiting on its server or on the
  /// keyring: the card is usable again at once, whatever they do next, and
  /// what they answer later is dropped.
  Future<void> clear() {
    final int attempt = ++_attempt;
    _restoreSuperseded = true;
    if (_session == null) {
      state = SubsonicSettingsState(statusMessage: _l10n.ctrlConnectionStopped);
      if (!_maybeSaved) return Future<void>.value();
    }
    return _changes.run(() => _forgetServer(attempt));
  }

  Future<void> _forgetServer(int attempt) async {
    final SubsonicSession? signingOut = _session;
    try {
      await ref.read(subsonicSessionStoreProvider).clear();
    } catch (error) {
      // The credential would stay in the keyring; report it rather than
      // pretending the sign-out happened. Nothing else is torn down, so a
      // retry after unlocking the keyring completes the same sign-out.
      if (attempt != _attempt) return;
      _setFailure(
        _l10n.ctrlSubsonicRemoveFailed(storageRemedyMessage(_l10n, error)),
      );
      return;
    }
    _session = null;
    _maybeSaved = false;
    await ref.read(subsonicSyncControllerProvider.notifier).leaveLibrary(
          signingOut == null ? null : subsonicAccountFingerprint(signingOut),
        );
    try {
      await ref
          .read(favoritesRepositoryProvider)
          .clearRemote(providerScheme: SubsonicTrackMapper.uriScheme);
    } catch (_) {
      // A storage hiccup must not block sign-out; the session is already gone.
    }
    try {
      await ref
          .read(playlistRepositoryProvider)
          .clearRemote(source: PlaylistSource.subsonic);
    } catch (_) {
      // Same: never let a playlist-store hiccup block sign-out.
    }
    // Forget any unfinished sync too: it belongs to the account being signed
    // out, and the in-flight one (if any) stops at its next batch on its own.
    try {
      await ref.read(subsonicSyncPendingStoreProvider).clear();
    } catch (_) {
      // Never let a preferences hiccup block sign-out; a leftover marker is
      // dropped the next time a different account resumes.
    }
    ref.invalidate(subsonicSyncControllerProvider);
    // A new attempt started meanwhile owns the card now.
    if (attempt == _attempt) {
      state = SubsonicSettingsState(statusMessage: _l10n.ctrlSubsonicSignedOut);
    }
    // Drop this account's prepared-track records from the durable remote cache
    // index so a signed-out library leaves no footprint. Done after the visible
    // state has already returned to the signed-out form so this best-effort,
    // credential-free cleanup (removeSource never throws) can't delay sign-out.
    await ref
        .read(remoteCacheIndexProvider)
        .removeSource(RemoteCacheKey.sourceIdSubsonic);
  }

  /// Reports an error without dropping an existing connection: a failed test or
  /// re-auth keeps any session that's still valid, it just surfaces the message.
  void _setFailure(
    String message, {
    SubsonicErrorKind? kind,
    String? url,
    String? username,
  }) {
    final SubsonicSession? current = _session;
    state = SubsonicSettingsState(
      phase: current != null
          ? SubsonicConnectionPhase.connected
          : SubsonicConnectionPhase.disconnected,
      baseUrl: current?.baseUrl ?? url,
      username: current?.username ?? username,
      serverType: current?.serverType ?? state.serverType,
      serverVersion: current?.serverVersion ?? state.serverVersion,
      apiVersion: current?.apiVersion ?? state.apiVersion,
      isLegacy: current?.isLegacy ?? false,
      statusMessage: current != null
          ? _connectedMessage(current.username, current.serverType)
          : null,
      errorMessage: message,
      errorKind: kind,
    );
  }

  String _connectedMessage(String username, String? serverType) {
    return serverType != null && serverType.isNotEmpty
        ? _l10n.ctrlSubsonicSignedInOn(
            username,
            '${serverType[0].toUpperCase()}${serverType.substring(1)}',
          )
        : _l10n.ctrlSubsonicSignedIn(username);
  }
}

final subsonicSettingsControllerProvider =
    NotifierProvider<SubsonicSettingsController, SubsonicSettingsState>(
  SubsonicSettingsController.new,
);

/// The Subsonic library source for the current session, or `null` when not
/// connected.
///
/// The seam that syncs the Subsonic catalog into the `MusicLibraryRepository`
/// (via `SubsonicSyncController`) and that the playback/cast/download paths read
/// to mint URLs at use time. It rebuilds when the connection toggles, reading
/// the live session from the controller.
final subsonicMusicSourceProvider = Provider<SubsonicMusicSource?>((ref) {
  final bool connected = ref.watch(
    subsonicSettingsControllerProvider.select((s) => s.isConnected),
  );
  if (!connected) {
    return null;
  }
  final SubsonicSession? session =
      ref.read(subsonicSettingsControllerProvider.notifier).session;
  if (session == null) {
    return null;
  }
  return SubsonicMusicSource(
    session: session,
    client: ref.read(subsonicClientProvider),
  );
});
