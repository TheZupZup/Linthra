import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/models/webdav_session.dart';
import '../../../core/native/api/webdav.dart';
import '../../../core/sources/webdav/webdav_client.dart';
import '../../../core/sources/webdav/webdav_exception.dart';
import '../../../core/sources/webdav/webdav_music_source.dart';
import '../../../core/sources/webdav/webdav_server_url.dart';
import '../../../data/repositories/webdav_session_store_provider.dart';
import '../../../l10n/app_localizations.dart';
import '../../language/app_language_controller.dart';
import '../local_network/local_network_providers.dart';
import '../source/connection_messages.dart';
import '../source/session_changes.dart';
import 'webdav_settings_providers.dart';
import 'webdav_settings_state.dart';
import 'webdav_sync_controller.dart';

/// Connects to a WebDAV server, keeps the connection across restarts, and
/// lets go of it.
///
/// The [session], password included, stays in here and in the encrypted
/// store: [state] never carries it.
class WebDavSettingsController extends Notifier<WebDavSettingsState> {
  WebDavSession? _session;
  late final Future<void> _initialLoad;

  /// Moves on every attempt and every [clear]. An attempt that finds it moved
  /// was let go of, and drops its result.
  int _attempt = 0;

  /// Whether a connection or a [clear] has decided what the session is, so a
  /// restore still waiting on the keyring can't undo it.
  bool _restoreSuperseded = false;

  final SessionChanges _changes = SessionChanges();

  /// The connected server, null when there is none. Never log it.
  WebDavSession? get session => _session;

  /// The certificate the last attempt was refused for, after
  /// [WebDavConnectResult.needsCertificateTrust].
  WebdavCertificate? get refusedCertificate => _refusedCertificate;
  WebdavCertificate? _refusedCertificate;

  @override
  WebDavSettingsState build() {
    _initialLoad = _restore();
    return const WebDavSettingsState();
  }

  /// Completes once the saved session is loaded, or known to be absent.
  Future<void> ensureLoaded() => _initialLoad;

  AppLocalizations get _l10n => ref.read(appStringsProvider);

  Future<void> _restore() async {
    final WebDavSession? saved;
    try {
      saved = await ref.read(webDavSessionStoreProvider).read();
    } catch (error) {
      if (_restoreSuperseded || state.isBusy) return;
      state = WebDavSettingsState(
        errorMessage: _l10n.ctrlWebDavRestoreFailed(
          storageRemedyMessage(_l10n, error),
        ),
        errorKind: webDavErrorKind(error),
      );
      return;
    }
    if (_restoreSuperseded || saved == null) return;
    _session = saved;
    // An attempt already running keeps the card until it ends.
    if (!state.isBusy) state = _connected(saved);
  }

  /// Connects to the server at [url], and keeps the connection when it
  /// answers.
  ///
  /// [allowCleartext] and [trustedCertificate] are the user's answers to what
  /// an earlier attempt came back with. They belong to this one address and
  /// are never assumed.
  Future<WebDavConnectResult> connect({
    required String url,
    String username = '',
    String password = '',
    bool allowCleartext = false,
    String? trustedCertificate,
  }) async {
    final int attempt = ++_attempt;
    _refusedCertificate = null;
    state = const WebDavSettingsState(isBusy: true);
    try {
      final WebDavSession session = WebDavSession(
        address: WebDavServerUrl.normalize(url),
        username: username.trim(),
        password: password,
        allowCleartext: allowCleartext,
        pinnedCertificate: trustedCertificate,
      );
      await requireLocalNetworkFor(ref, url);
      if (attempt != _attempt) return WebDavConnectResult.failed;
      await ref.read(webDavClientFactoryProvider)(session).openFolder('');
      return await _changes.run(() => _adopt(session, attempt));
    } catch (error) {
      if (attempt != _attempt) return WebDavConnectResult.failed;
      if (error is WebDavException) {
        if (error.problem == WebdavProblem.cleartext) {
          _settle();
          return WebDavConnectResult.needsCleartextConsent;
        }
        if (error.certificate case final WebdavCertificate certificate) {
          _refusedCertificate = certificate;
          _settle();
          return WebDavConnectResult.needsCertificateTrust;
        }
      }
      _settle(
        errorMessage: webDavErrorMessage(_l10n, error),
        errorKind: webDavErrorKind(error),
      );
      return WebDavConnectResult.failed;
    }
  }

  Future<WebDavConnectResult> _adopt(WebDavSession session, int attempt) async {
    if (attempt != _attempt) return WebDavConnectResult.failed;
    if (!await _save(session, attempt)) return WebDavConnectResult.failed;
    _session = session;
    _restoreSuperseded = true;
    state = _connected(session);
    return WebDavConnectResult.connected;
  }

  /// Saves [session]. False when it couldn't be, which the card then says, or
  /// when the attempt was let go of meanwhile: the [clear] queued behind it
  /// removes what was just written.
  ///
  /// A session that can't be saved isn't used either: it would look connected
  /// until the next launch and then be gone.
  Future<bool> _save(WebDavSession session, int attempt) async {
    try {
      await ref.read(webDavSessionStoreProvider).write(session);
    } catch (error) {
      if (attempt == _attempt) {
        _settle(
          errorMessage: _l10n.ctrlWebDavSaveFailed(
            storageRemedyMessage(_l10n, error),
          ),
          errorKind: webDavErrorKind(error),
        );
      }
      return false;
    }
    return attempt == _attempt;
  }

  /// What is in [folder] on the connected server, for choosing where the
  /// music is. Throws as [WebDavClient.openFolder] does.
  Future<WebdavAnswer> openFolder(String folder) {
    final WebDavSession? session = _session;
    if (session == null) {
      throw const WebDavException(WebdavProblem.loginNeeded);
    }
    return ref.read(webDavClientFactoryProvider)(session).openFolder(folder);
  }

  /// Takes music from [folder] from now on, and starts looking for it there.
  /// [label] is how a person reads it.
  Future<void> chooseMusicFolder(String folder, {required String label}) {
    final int attempt = _attempt;
    return _changes.run(() async {
      final WebDavSession? session =
          _session?.withMusicFolder(folder, label: label);
      if (session == null || attempt != _attempt) return;
      if (!await _save(session, attempt)) return;
      _session = session;
      state = _connected(session);
      // Not waited for: the card shows how it goes.
      unawaited(
        ref.read(webDavSyncControllerProvider.notifier).folderChosen(),
      );
    });
  }

  /// Forgets the server and its password, and lets go of an attempt still
  /// waiting: the card is usable again at once.
  Future<void> clear() {
    final int attempt = ++_attempt;
    _restoreSuperseded = true;
    _refusedCertificate = null;
    if (_session == null) {
      state = WebDavSettingsState(statusMessage: _l10n.ctrlConnectionStopped);
    }
    return _changes.run(() async {
      final WebDavSession? signingOut = _session;
      try {
        await ref.read(webDavSessionStoreProvider).clear();
      } catch (error) {
        // The password would stay in the keyring: say so, and stay connected
        // so that trying again finishes the job.
        if (attempt != _attempt) return;
        _settle(
          errorMessage: _l10n.ctrlWebDavRemoveFailed(
            storageRemedyMessage(_l10n, error),
          ),
          errorKind: webDavErrorKind(error),
        );
        return;
      }
      _session = null;
      if (attempt == _attempt && signingOut != null) {
        state = WebDavSettingsState(statusMessage: _l10n.ctrlWebDavSignedOut);
      }
      await ref.read(webDavSyncControllerProvider.notifier).leaveLibrary(
            signingOut == null ? null : webDavAccountFingerprint(signingOut),
          );
      ref.invalidate(webDavSyncControllerProvider);
    });
  }

  /// Ends an attempt without a new connection: the one there was, if any,
  /// stays.
  void _settle({String? errorMessage, String? errorKind}) {
    final WebDavSession? session = _session;
    state = session == null
        ? WebDavSettingsState(errorMessage: errorMessage, errorKind: errorKind)
        : _connected(session, errorMessage: errorMessage, errorKind: errorKind);
  }

  static WebDavSettingsState _connected(
    WebDavSession session, {
    String? errorMessage,
    String? errorKind,
  }) =>
      WebDavSettingsState(
        address: session.address,
        username: session.username,
        musicFolder: session.musicFolderLabel,
        trustsOwnCertificate: session.pinnedCertificate != null,
        errorMessage: errorMessage,
        errorKind: errorKind,
      );
}

final webDavSettingsControllerProvider =
    NotifierProvider<WebDavSettingsController, WebDavSettingsState>(
  WebDavSettingsController.new,
);

/// The connected server, null while there is none. Songs play through it, so
/// it stays the same one until the sign-in changes: choosing another music
/// folder leaves the song that plays alone.
final webDavClientProvider = Provider<WebDavClient?>((ref) {
  final WebDavSettingsController settings =
      ref.watch(webDavSettingsControllerProvider.notifier);
  final WebDavSession? connected = settings.session;
  // Not a watch, which would only act once somebody asks for the client again:
  // a song that plays ends at the sign-out itself.
  ref.listen(webDavSettingsControllerProvider, (_, __) {
    if (_signIn(settings.session) != _signIn(connected)) ref.invalidateSelf();
  });
  if (connected == null) return null;
  final WebDavClient client = ref.read(webDavClientFactoryProvider)(connected);
  ref.onDispose(client.close);
  return client;
});

/// Everything about [session] that a request is made with.
Object? _signIn(WebDavSession? session) => session == null
    ? null
    : (
        session.address,
        session.username,
        session.password,
        session.allowCleartext,
        session.pinnedCertificate,
      );

/// The music on the connected server, null while there is none. Made anew for
/// each sign-in and folder.
final webDavMusicSourceProvider = Provider<WebDavMusicSource?>((ref) {
  final WebDavClient? client = ref.watch(webDavClientProvider);
  ref.watch(webDavSettingsControllerProvider.select((s) => s.musicFolder));
  final WebDavSession? session =
      ref.read(webDavSettingsControllerProvider.notifier).session;
  if (session == null || client == null) return null;
  return WebDavMusicSource(session: session, client: client);
});
