import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/external_link_launcher_provider.dart';
import '../../../core/models/plex_session.dart';
import '../../../core/services/local_network/local_network_access.dart';
import '../../../core/services/local_network/local_network_permission.dart';
import '../../../core/services/remote_cache/remote_cache_key.dart';
import '../../../core/sources/music_provider.dart';
import '../../../core/sources/plex/plex_api.dart';
import '../../../core/sources/plex/plex_exception.dart';
import '../../../core/sources/plex/plex_music_source.dart';
import '../../../core/sources/plex/plex_pin_auth.dart';
import '../../../core/sources/plex/plex_tv_api.dart';
import '../../../data/repositories/plex_session_store_provider.dart';
import '../../../data/repositories/remote_cache_index_provider.dart';
import '../../../l10n/app_localizations.dart';
import '../../language/app_language_controller.dart';
import '../../library/source_preference_controller.dart';
import '../../player/queue_account_switch.dart';
import '../local_network/local_network_providers.dart';
import '../source/connection_messages.dart';
import 'plex_settings_providers.dart';
import 'plex_settings_state.dart';
import 'plex_sync_controller.dart';

/// Drives the Plex settings card: loads any saved session, runs the
/// "Connect with Plex" browser sign-in (PIN → server picker → session), tests
/// or connects a manually typed URL + token (the advanced fallback),
/// discovers the server's music libraries, saves the user's library selection
/// (kicking a background catalog sync so the Library screen follows it), and
/// disconnects (also dropping the synced Plex rows, which are unplayable
/// without a session).
///
/// The single coordinator between the separated concerns - the PIN auth flow
/// ([PlexPinAuth]), the manual authenticator (verify a URL + token against
/// `/identity`), the session store (encrypted persistence), the client
/// (library-section discovery), and the source (library access) - so the UI
/// only ever talks to this controller and its [PlexSettingsState], never to
/// HTTP or storage.
///
/// Token safety: the live [session] (with its token) is kept privately for
/// building the source; it is never exposed through the public [state], never
/// logged, and the token handed to [connect]/[testConnection] is forwarded
/// once to the authenticator and never retained here. The sign-in flow's
/// account token and token-bearing server resources live only in private
/// fields for the duration of the flow ([state] gets display-safe
/// [PlexServerChoice]s instead) and are released the moment the flow ends -
/// connected, cancelled, or failed. Every error message surfaced through the
/// state comes from a static, token-free [PlexException] factory. See
/// docs/servers/plex.md → Token safety rules.
class PlexSettingsController extends Notifier<PlexSettingsState> {
  PlexSession? _session;
  late final Future<void> _initialLoad;

  /// Monotonic id of the current connection attempt: a "Connect with Plex"
  /// flow, a manual connect or a test. Every await in it re-checks this
  /// afterwards, so a cancel / disconnect / newer attempt makes the superseded
  /// continuation drop its result instead of clobbering fresh state - the
  /// polling loop can outlive several user actions while the user is away in
  /// the browser.
  int _linkAttempt = 0;

  /// The account token granted by the sign-in, held **only** between the PIN
  /// approval and the server pick (it's what authorizes the resources call
  /// and the fallback when a server has no scoped token). Never exposed
  /// through [state], never logged, nulled by [_resetLinkFlow].
  String? _accountToken;

  /// The token-bearing server resources behind the display-safe
  /// [PlexSettingsState.servers] choices. Private for the same reason as
  /// [_accountToken]; cleared with it.
  List<PlexResource> _flowServers = const <PlexResource>[];

  /// The account's Plex Home users behind the display-safe
  /// [PlexSettingsState.users] choices, kept between fetching them and the
  /// user's pick so [selectUser] can look up the picked profile (its `admin`
  /// flag decides whether a switch is needed). Holds no token; cleared by
  /// [_resetLinkFlow] with the rest of the flow state.
  List<PlexHomeUser> _homeUsers = const <PlexHomeUser>[];

  /// The active sign-in link, kept so "Open the sign-in page again" can
  /// re-launch the same PIN's page after the user closed the browser tab.
  PlexPinLink? _activeLink;

  /// True from the moment a "Connect with Plex" flow starts until it connects,
  /// is cancelled, or is superseded - i.e. while the flow owns the card.
  ///
  /// Broader than the phase-based [PlexSettingsState.isLinkFlowActive]: it
  /// stays true through the flow's `connecting` **probe** too, which shares
  /// the `connecting` phase with the manual form and so can't be told apart by
  /// phase alone. The startup restore consults this (not the phase) so a slow
  /// secure-storage read landing mid-flow - on success **or** failure - can't
  /// clobber the visible sign-in with a restored session or a restore error.
  bool _linkFlowOwnsCard = false;

  /// Whether the music libraries were already fetched once for the current
  /// connection, so [loadSectionsIfNeeded] stays a no-op on rebuilds (and a
  /// server with zero music libraries isn't re-polled on every Settings open).
  bool _sectionsLoadAttempted = false;

  /// The selection the latest tap asked for, while its save is still going.
  /// See [toggleSection].
  List<String>? _requestedSelection;

  /// Every change to the saved session, run one at a time in the order it was
  /// asked for: a connect's write, a library selection save, the prune after a
  /// listing, and a disconnect's clear. See [_queueSessionWrite].
  Future<void> _sessionWrites = Future<void>.value();

  /// Set once a user action (connect/disconnect) has taken ownership of the
  /// session while the startup restore was still reading storage. The restore
  /// then discards its stale result instead of overwriting a fresh connect or
  /// resurrecting a just-cleared session - secure-storage reads can be slow on
  /// real devices, so this race is reachable.
  bool _restoreSuperseded = false;

  /// Whether the keyring may hold a session: true until it is known not to.
  bool _maybeSaved = true;

  /// Set when the startup restore could not read the saved session (a locked,
  /// missing or refusing keyring). The session may well still be at rest, so
  /// the next connect reads it again before replacing it (see
  /// [_completeConnect]). Cleared once a connect or disconnect settles what is
  /// stored.
  bool _savedSessionUnread = false;

  /// Whether the startup restore couldn't read the saved session, as opposed
  /// to there being none to read. Unlike [_savedSessionUnread], kept once set.
  bool get restoreFailed => _restoreFailed;
  bool _restoreFailed = false;

  /// Moves on every connect and disconnect, so a library listing still out
  /// from an earlier connection can tell its answer no longer applies.
  int _connection = 0;

  /// The live signed-in session, or `null` when not connected. Used to build a
  /// [PlexMusicSource]; callers must not log it ([PlexSession.toString]
  /// redacts the token regardless).
  PlexSession? get session => _session;

  @override
  PlexSettingsState build() {
    _initialLoad = _loadPersisted();
    return const PlexSettingsState();
  }

  /// Completes once the persisted session has been loaded (or confirmed
  /// absent). `main` awaits this at startup so a Plex track can stream on the
  /// first tap and `plex-thumb:` covers can resolve from the first frame.
  /// Idempotent.
  Future<void> ensureLoaded() => _initialLoad;

  /// Runs [write] once every session write asked for before it has finished.
  ///
  /// A write reads the live [_session] when its turn comes, and adopts what it
  /// wrote (or, for a disconnect, drops the session) before its turn ends. So
  /// no write can act on a session an earlier one replaced or cleared, and
  /// none can land in the keyring after one asked for later. Without this a
  /// selection save that checked the session just before Disconnect cleared
  /// the keyring wrote the token back after the clear, and set the session
  /// again while the card said Disconnected.
  ///
  /// [write] must not wait on another queued write, which would never start.
  Future<T> _queueSessionWrite<T>(Future<T> Function() write) {
    final Future<T> turn = _sessionWrites
        // Only when the earlier write ends matters here. Whoever asked for it
        // gets its result from their own future.
        .then((_) {}, onError: (Object _) {})
        .then((_) => write());
    _sessionWrites = turn;
    return turn;
  }

  Future<void> _loadPersisted() async {
    final PlexSession? saved;
    try {
      saved = await ref.read(plexSessionStoreProvider).read();
    } catch (error) {
      _savedSessionUnread = true;
      _restoreFailed = true;
      // A keyring that is missing, locked or denied must not break startup;
      // stay disconnected but say so (statically, token-free), so a user who
      // *was* connected isn't left wondering where their server went. (A
      // missing/corrupt record already reads back as null inside the store and
      // stays silent.) But if a "Connect with Plex" flow has since taken over
      // the card, leave it alone: replacing it with a disconnected restore
      // error would strip the user's Cancel/reopen controls while the poll
      // keeps running.
      if (!_restoreSuperseded && _session == null && !_linkFlowOwnsCard) {
        state = PlexSettingsState(
          errorMessage: _l10n.ctrlPlexRestoreFailed(
            storageRemedyMessage(_l10n, error),
          ),
        );
      }
      return;
    }
    // A connect/disconnect that landed while this read was in flight owns the
    // session now; applying the stale result would overwrite it.
    if (_restoreSuperseded || _session != null) {
      return;
    }
    if (saved == null) {
      _maybeSaved = false;
      return;
    }
    _session = saved;
    if (_linkFlowOwnsCard) {
      // A "Connect with Plex" flow started while this slow read was still in
      // flight and owns the card now - including its `connecting` probe, which
      // [PlexSettingsState.isLinkFlowActive] wouldn't catch. The restored
      // session stays live behind it (a cancel rebuilds the connected view
      // from it), but two things must NOT happen now: the visible state must
      // not be clobbered, and - critically - the restored client identifier
      // must NOT be published. Publishing it would swap the
      // `X-Plex-Client-Identifier` mid-flow (the running PIN is bound to the
      // id `begin()` minted with), so the browser approval could be rejected
      // or expire. The flow publishes the right id when it connects
      // ([_completeConnect]); a cancel publishes the restored one
      // ([_restoreIdleState]).
      return;
    }
    // Re-announce the identifier this install presented when it connected, so
    // the server keeps seeing the same client across restarts.
    ref
        .read(plexPersistedClientIdentifierProvider.notifier)
        .publish(saved.clientIdentifier);
    state = PlexSettingsState(
      phase: PlexConnectionPhase.connected,
      baseUrl: saved.baseUrl,
      serverName: saved.serverName,
      serverVersion: saved.serverVersion,
      selectedSectionKeys: saved.selectedSectionKeys,
      statusMessage: _connectedMessage(saved),
    );
  }

  /// Tests that [url] + [token] reach a Plex Media Server that accepts them,
  /// without persisting anything. Returns whether it succeeded; details land
  /// in [state]. The token is forwarded once and never stored.
  Future<bool> testConnection({
    required String url,
    required String token,
  }) async {
    _resetLinkFlow();
    final int attempt = _linkAttempt;
    state = PlexSettingsState(
      phase: PlexConnectionPhase.testing,
      baseUrl: url,
    );
    try {
      await requireLocalNetworkFor(ref, url);
      if (_linkAttempt != attempt) return false;
      final PlexServerIdentity identity =
          await ref.read(plexAuthenticatorProvider).testConnection(
                rawUrl: url,
                token: token,
              );
      if (_linkAttempt != attempt) return false;
      state = PlexSettingsState(
        phase: PlexConnectionPhase.tested,
        baseUrl: url,
        serverVersion: identity.version,
        statusMessage: identity.version != null
            ? _l10n.ctrlPlexTestedVersion(identity.version!)
            : _l10n.ctrlPlexTested,
      );
      return true;
    } catch (error) {
      if (_linkAttempt != attempt) return false;
      _setFailure(_typed(error), url: url);
      return false;
    }
  }

  /// Connects with a manually typed [url] + [token] (the advanced fallback
  /// flow): verifies them against `/identity`, then persists and finishes
  /// like every connect ([_completeConnect]). Returns whether the connection
  /// succeeded (a failure to *list libraries* afterwards does not fail the
  /// connect - it surfaces as a retryable error).
  Future<bool> connect({
    required String url,
    required String token,
  }) async {
    // A manual connect supersedes any sign-in flow still polling.
    _resetLinkFlow();
    final int attempt = _linkAttempt;
    state = PlexSettingsState(
      phase: PlexConnectionPhase.connecting,
      baseUrl: url,
    );
    final PlexSession newSession;
    try {
      await requireLocalNetworkFor(ref, url);
      if (_linkAttempt != attempt) return false;
      newSession = await ref.read(plexAuthenticatorProvider).signIn(
            rawUrl: url,
            token: token,
          );
    } catch (error) {
      if (_linkAttempt != attempt) return false;
      _setFailure(_typed(error), url: url);
      return false;
    }
    if (_linkAttempt != attempt) return false;
    return _completeConnect(newSession, attempt);
  }

  /// [error] as the [PlexException] it reports. Anything else (a response
  /// that broke parsing, say) still has to end a test or connect, or the
  /// card would stay busy until a restart.
  static PlexException _typed(Object error) => error is PlexException
      ? error
      : error is LocalNetworkBlockedException
          ? PlexException.localNetworkBlocked(error.status)
          : PlexException.unsupportedResponse();

  /// Starts the "Connect with Plex" browser sign-in: mints a plex.tv PIN,
  /// opens the hosted approval page in the browser, polls until the user
  /// approves it, then fetches the account's Plex Home users (profiles) and -
  /// when there is more than one - shows the user picker ([selectUser] finishes
  /// it) so only the chosen profile's library is synced. A single-profile
  /// account skips straight to the server step: fetch the account's Plex Media
  /// Servers, connecting straight away when there is exactly one, otherwise
  /// showing the server picker ([selectServer] finishes it). Safe to call while
  /// connected: the existing session stays live (and is restored on
  /// cancel/failure) until a new one actually lands, which is what makes this
  /// the "reconnect" action for an expired token too.
  Future<void> connectWithPlex() async {
    if (state.isBusy || state.isLinkFlowActive) return;
    final int attempt = ++_linkAttempt;
    // The flow now owns the card; the startup restore must not clobber it
    // (on success or failure) until it connects, cancels, or is superseded.
    _linkFlowOwnsCard = true;

    // Immediate feedback while the PIN is minted; keep the current card
    // context (server fields, sections, selection) so a cancel or failure
    // can restore the connected view exactly as it was.
    state = state.copyWith(
      phase: PlexConnectionPhase.linking,
      servers: const <PlexServerChoice>[],
      statusMessage: _l10n.ctrlPlexContacting,
      errorMessage: null,
      errorKind: null,
    );

    final PlexPinLink link;
    try {
      link = await ref.read(plexPinAuthProvider).begin();
    } catch (error) {
      if (_linkAttempt != attempt) return;
      _resetLinkFlow();
      _setFailure(_typed(error));
      return;
    }
    if (_linkAttempt != attempt) return;
    _activeLink = link;

    final bool opened =
        await ref.read(externalLinkLauncherProvider).open(link.authUrl);
    if (_linkAttempt != attempt) return;
    if (!opened) {
      _resetLinkFlow();
      _setFailure(PlexException.browserUnavailable());
      return;
    }
    state = state.copyWith(
      statusMessage: _l10n.ctrlPlexApprove,
    );

    final String? accountToken;
    try {
      accountToken = await ref.read(plexPinAuthProvider).waitForAuthToken(
            link.pinId,
            isCancelled: () => _linkAttempt != attempt,
          );
    } catch (error) {
      if (_linkAttempt != attempt) return;
      _resetLinkFlow();
      _setFailure(_typed(error));
      return;
    }
    // Cancelled (null) or superseded: someone else owns the card now.
    if (_linkAttempt != attempt || accountToken == null) return;

    // The flow now holds the account token - only until a server is connected,
    // the flow is cancelled, or it fails.
    _accountToken = accountToken;

    // Before any sync, fetch the account's Plex Home users so the person can
    // pick whose library to use. Best-effort by contract: an account without
    // Plex Home (or a plex.tv hiccup) just skips the picker and connects as the
    // owner, exactly as before this step existed - listing profiles must never
    // gate the sign-in.
    state = state.copyWith(
      phase: PlexConnectionPhase.loadingUsers,
      statusMessage: _l10n.ctrlPlexFindingUsers,
    );
    List<PlexHomeUser> users;
    try {
      users = await ref
          .read(plexPinAuthProvider)
          .fetchHomeUsers(accountToken: accountToken);
    } catch (_) {
      users = const <PlexHomeUser>[];
    }
    if (_linkAttempt != attempt) return;

    if (users.length <= 1) {
      // Zero or one profile: nothing to choose - connect as the owner with the
      // account token.
      await _continueToServers(accountToken, attempt);
      return;
    }
    // Several profiles: let the user pick whose library to use first.
    _homeUsers = users;
    state = state.copyWith(
      phase: PlexConnectionPhase.pickingUser,
      users: _userChoicesFor(users),
      statusMessage: null,
    );
  }

  /// The shared "find and pick a server" tail of the sign-in flow, run with
  /// whichever token scopes this connection: the account (owner) token for a
  /// single-profile account, or the picked Home profile's token after a switch.
  /// One server connects directly; several show the picker; none shows the
  /// picker's clean empty state.
  Future<void> _continueToServers(String accountToken, int attempt) async {
    state = state.copyWith(
      phase: PlexConnectionPhase.loadingServers,
      statusMessage: _l10n.ctrlPlexFindingServers,
    );
    final List<PlexResource> servers;
    try {
      servers = await ref
          .read(plexPinAuthProvider)
          .fetchServers(accountToken: accountToken);
    } catch (error) {
      if (_linkAttempt != attempt) return;
      _resetLinkFlow();
      _setFailure(_typed(error));
      return;
    }
    if (_linkAttempt != attempt) return;

    // The flow now holds the connection-scoping token plus the per-server
    // tokens - only until a server is connected, the flow is cancelled, or it
    // fails.
    _accountToken = accountToken;
    _flowServers = servers;

    if (servers.length == 1) {
      // One server: nothing to choose, connect to it directly.
      await _connectToFlowServer(servers.single, attempt);
      return;
    }
    // Several servers (the user picks) - or none (the picker's empty state).
    state = state.copyWith(
      phase: PlexConnectionPhase.pickingServer,
      servers: _choicesFor(servers),
      statusMessage: null,
    );
  }

  /// Connects to the picked server from the server picker. Returns whether
  /// the connection succeeded; a failure returns to the picker with a
  /// friendly error so another server (or the same one) can be tried.
  Future<bool> selectServer(String clientIdentifier) async {
    if (state.phase != PlexConnectionPhase.pickingServer) return false;
    for (final PlexResource server in _flowServers) {
      if (server.clientIdentifier == clientIdentifier) {
        return _connectToFlowServer(server, _linkAttempt);
      }
    }
    return false;
  }

  /// Connects as the picked Plex Home user from the user picker. Switches into
  /// that profile to mint its own token - so the fetched servers and the
  /// eventual sync only ever see what that profile may - then continues to the
  /// server step. The owner/admin already holds the account token, so picking
  /// them needs no switch. A protected profile needs its [pin]; a failed switch
  /// returns to the user picker with a friendly, token-free reason so another
  /// profile (or the same one with the right PIN) can be tried.
  ///
  /// Returns whether the switch step proceeded (the connection then completes
  /// through the server step); an unknown id, or a pick outside the picker, is
  /// a no-op that returns `false`.
  Future<bool> selectUser(String uuid, {String? pin}) async {
    if (state.phase != PlexConnectionPhase.pickingUser) return false;
    final String? accountToken = _accountToken;
    if (accountToken == null) return false;
    PlexHomeUser? picked;
    for (final PlexHomeUser user in _homeUsers) {
      if (user.uuid == uuid) {
        picked = user;
        break;
      }
    }
    if (picked == null) return false;
    final int attempt = _linkAttempt;

    final String who =
        picked.title.isNotEmpty ? picked.title : _l10n.ctrlPlexYourUser;
    state = state.copyWith(
      phase: PlexConnectionPhase.loadingServers,
      statusMessage: _l10n.ctrlPlexSwitching(who),
      errorMessage: null,
      errorKind: null,
    );

    final String userToken;
    if (picked.admin) {
      // The owner's profile is exactly who the account token belongs to - no
      // switch call (or PIN) needed.
      userToken = accountToken;
    } else {
      try {
        userToken = await ref.read(plexPinAuthProvider).switchToUser(
              uuid: uuid,
              accountToken: accountToken,
              pin: pin,
            );
      } catch (error) {
        if (_linkAttempt != attempt) return false;
        final PlexException failure = _typed(error);
        // Back to the user picker so another profile - or the right PIN - can
        // be tried. A protected profile's rejection is almost always the PIN.
        final bool pinIssue =
            picked.protected && failure.kind == PlexErrorKind.unauthorized;
        state = state.copyWith(
          phase: PlexConnectionPhase.pickingUser,
          statusMessage: null,
          errorMessage:
              pinIssue ? _l10n.ctrlPlexPinRejected : _failureMessage(failure),
          errorKind: failure.kind,
        );
        return false;
      }
    }
    if (_linkAttempt != attempt) return false;
    await _continueToServers(userToken, attempt);
    return true;
  }

  /// Abandons the "Connect with Plex" flow at any of its stages, releasing
  /// the in-memory account token and restoring the card to where it was
  /// (the still-live connected session, or the signed-out form).
  void cancelPlexLink() {
    // Connecting to the picked server is part of the flow too: a server that
    // never answers must not hold the card.
    if (!state.isLinkFlowActive && !_linkFlowOwnsCard) return;
    _resetLinkFlow();
    _restoreIdleState();
  }

  /// Re-opens the sign-in page for the active link - for when the user
  /// closed the browser tab before approving. The PIN (and its poll) keep
  /// running; this only re-hands the same page to the browser.
  Future<void> reopenPlexSignIn() async {
    final PlexPinLink? link = _activeLink;
    if (link == null || state.phase != PlexConnectionPhase.linking) return;
    final bool opened =
        await ref.read(externalLinkLauncherProvider).open(link.authUrl);
    if (!opened && state.phase == PlexConnectionPhase.linking) {
      final PlexException error = PlexException.browserUnavailable();
      state = state.copyWith(
        errorMessage: _failureMessage(error),
        errorKind: error.kind,
      );
    }
  }

  /// Probes and persists one of the sign-in flow's servers, preferring its
  /// server-scoped token (see [PlexPinAuth.connectToServer]).
  Future<bool> _connectToFlowServer(PlexResource server, int attempt) async {
    final String? accountToken = _accountToken;
    if (accountToken == null) return false;
    state = state.copyWith(
      phase: PlexConnectionPhase.connecting,
      servers: _choicesFor(_flowServers),
      statusMessage: _l10n.ctrlPlexConnectingTo(
        server.name.isNotEmpty ? server.name : _l10n.ctrlPlexYourServer,
      ),
      errorMessage: null,
      errorKind: null,
    );
    // The user picked this server, so this is the moment to ask for local
    // network access if any of its addresses is on their network. A refusal
    // doesn't end the attempt: the remote and relay addresses can still work.
    final LocalNetworkPermissionStatus? lanBlocker =
        await _askLocalNetworkFor(server);
    if (_linkAttempt != attempt) return false;
    final PlexSession newSession;
    try {
      newSession = await ref.read(plexPinAuthProvider).connectToServer(
            server: server,
            accountToken: accountToken,
          );
    } catch (error) {
      if (_linkAttempt != attempt) return false;
      final PlexException typed = _typed(error);
      final PlexException failure =
          lanBlocker != null && typed.kind == PlexErrorKind.notReachable
              ? PlexException.localNetworkBlocked(lanBlocker)
              : typed;
      // Back to the picker: with several servers another can be tried, and
      // with one the retry (tap it again) or Cancel is right there.
      state = state.copyWith(
        phase: PlexConnectionPhase.pickingServer,
        statusMessage: null,
        errorMessage: _failureMessage(failure),
        errorKind: failure.kind,
      );
      return false;
    }
    if (_linkAttempt != attempt) return false;
    return _completeConnect(newSession, attempt);
  }

  /// Asks for local network access when one of [server]'s addresses is on
  /// the local network, and returns what still blocks those addresses, if
  /// anything. Never throws.
  Future<LocalNetworkPermissionStatus?> _askLocalNetworkFor(
    PlexResource server,
  ) async {
    for (final PlexResourceConnection connection in server.connections) {
      if (connection.relay) continue;
      final Uri? uri = serverUriForLocalNetworkCheck(connection.uri);
      if (uri == null) continue;
      final LocalNetworkPermissionStatus? blocker = await ref
          .read(localNetworkAccessProvider)
          .blockerFor(uri, prompt: LocalNetworkPrompt.userAction);
      if (blocker != null) return blocker;
    }
    return null;
  }

  /// The shared tail of every successful verify - manual form and sign-in
  /// flow alike: stamps the announced client identifier, persists the session
  /// (token encrypted at rest), flips to connected, fetches the music
  /// libraries for the picker, and brings the synced catalog in step.
  ///
  /// Reconnecting to the **same** server (recognised by its
  /// `machineIdentifier`, e.g. after rotating or re-granting the token) keeps
  /// the existing library selection and refreshes the synced catalog against
  /// it - wiping the selection would silently empty the user's Plex library
  /// on the next sync. A different server starts with a clean (empty)
  /// selection, and any rows the previous server synced are dropped quietly:
  /// their ratingKeys belong to another machine and could never play.
  Future<bool> _completeConnect(PlexSession newSession, int attempt) async {
    PlexSession? previous = _session;
    if (previous == null && _savedSessionUnread) {
      // The keyring could not be read at launch, which is not the same as
      // nothing being saved: the session it still holds, with the libraries
      // picked in it, is what this connect is about to replace. Read it now
      // that the keyring answers, so connecting again to the same server
      // keeps them rather than starting over and dropping its synced tracks.
      previous = await _readSavedSessionQuietly();
      // A cancel, a disconnect or a newer connect owns the card now.
      if (_linkAttempt != attempt) return false;
    }
    final bool sameServer = previous != null &&
        previous.machineIdentifier == newSession.machineIdentifier;
    // Persist the client identifier the verify above announced, so every
    // later launch presents the same install to the server - and carry the
    // library selection (and any already-known server name) over a
    // same-server reconnect. A fresh name from the sign-in flow wins over a
    // remembered one (the server may have been renamed).
    final PlexSession stamped = newSession.copyWith(
      clientIdentifier: ref.read(plexClientIdentityProvider).clientIdentifier,
      serverName:
          newSession.serverName ?? (sameServer ? previous.serverName : null),
      selectedSectionKeys:
          sameServer ? previous.selectedSectionKeys : const <String>[],
    );
    try {
      final bool adopted = await _queueSessionWrite(() async {
        if (_linkAttempt != attempt) return false;
        _maybeSaved = true;
        await ref.read(plexSessionStoreProvider).write(stamped);
        if (_linkAttempt != attempt) {
          // Cancelled while the keyring was saving it: put back what it held.
          await _undoSessionWrite(_session ?? previous);
          return false;
        }
        _session = stamped;
        _savedSessionUnread = false;
        _connection++;
        return true;
      });
      if (!adopted) return false;
    } catch (error) {
      if (_linkAttempt != attempt) return false;
      // The new connection couldn't be persisted; without that it would
      // silently vanish on restart, so don't adopt it. The sign-in flow's
      // in-memory tokens are released here. A previous session, if any, is
      // untouched - the failed write didn't replace it at rest, and [_session]
      // still holds it - so restore its connected view with the error rather
      // than dropping to a disconnected card while [plexMusicSourceProvider]
      // keeps serving it ([_setFailure] rebuilds from the live [_session], or
      // shows a plain signed-out error when there is none).
      _resetLinkFlow();
      _setFailure(
        const PlexException("Couldn't save your Plex session on this device."),
        message:
            _l10n.ctrlPlexSessionSaveFailed(storageRemedyMessage(_l10n, error)),
      );
      return false;
    }
    if (previous != null && !sameServer) {
      // The old server's ratingKeys are other songs on this one: none of them
      // may stay queued to be asked of it.
      await _removeSongsFromQueue();
      // Disconnected meanwhile.
      if (!identical(_session, stamped)) return false;
    }

    // The just-connected server becomes the active/default provider for picking
    // among duplicate sources, so a song that also lives on another server now
    // prefers Plex. Persisted and best-effort - mirrors Jellyfin/Subsonic
    // sign-in (an explicit "Default source" choice still wins, see
    // SourcePreferenceController).
    unawaited(
      ref
          .read(librarySourcePriorityProvider.notifier)
          .markPreferred(MusicProviders.plex.sourceId),
    );
    _sectionsLoadAttempted = false;
    _restoreSuperseded = true;
    // The flow is complete: release the account token and the token-bearing
    // resources. Only the (encrypted) session keeps a credential now.
    _resetLinkFlow();
    ref
        .read(plexPersistedClientIdentifierProvider.notifier)
        .publish(stamped.clientIdentifier);
    // A fresh connection gets a fresh sync status - the old "Synced N tracks"
    // line described the previous session.
    ref.invalidate(plexSyncControllerProvider);
    state = PlexSettingsState(
      phase: PlexConnectionPhase.connected,
      baseUrl: stamped.baseUrl,
      serverName: stamped.serverName,
      serverVersion: stamped.serverVersion,
      selectedSectionKeys: stamped.selectedSectionKeys,
      statusMessage: _connectedMessage(stamped),
    );
    // Fetch the music libraries for the picker right away. Best-effort: a
    // listing failure keeps the connection and surfaces a retryable error.
    await refreshSections();
    if (stamped.selectedSectionKeys.isNotEmpty) {
      // Same-server reconnect with a kept selection: bring the catalog back
      // in step without blocking the connect.
      unawaited(_syncInBackground());
    } else {
      // First connect or a different server: drop any rows a previous server
      // synced. The catalog refills once the user selects libraries.
      unawaited(_clearCatalogQuietly());
    }
    return true;
  }

  /// Invalidates any in-flight sign-in attempt (its continuations see a newer
  /// [_linkAttempt] and drop their results) and releases the flow's
  /// in-memory secrets.
  void _resetLinkFlow() {
    _linkAttempt++;
    _accountToken = null;
    _flowServers = const <PlexResource>[];
    _homeUsers = const <PlexHomeUser>[];
    _activeLink = null;
    _linkFlowOwnsCard = false;
  }

  /// Restores the card to its resting state: the connected view rebuilt from
  /// the still-live session, or the pristine signed-out state.
  void _restoreIdleState() {
    final PlexSession? current = _session;
    if (current != null) {
      // Now that the flow has yielded the card, announce the session's client
      // identifier. A mid-flow restore deliberately deferred this (publishing
      // it would have swapped the in-flight PIN's identity); it's a harmless
      // no-op for a session whose id was already published at startup.
      ref
          .read(plexPersistedClientIdentifierProvider.notifier)
          .publish(current.clientIdentifier);
      state = PlexSettingsState(
        phase: PlexConnectionPhase.connected,
        baseUrl: current.baseUrl,
        serverName: current.serverName,
        serverVersion: current.serverVersion,
        sections: state.sections,
        sectionsLoaded: state.sectionsLoaded,
        selectedSectionKeys: current.selectedSectionKeys,
        statusMessage: _connectedMessage(current),
      );
      return;
    }
    state = const PlexSettingsState();
  }

  /// The display-safe picker projections of the flow's Home users - the only
  /// shape of them that may reach [state].
  List<PlexUserChoice> _userChoicesFor(List<PlexHomeUser> users) {
    return List<PlexUserChoice>.unmodifiable(<PlexUserChoice>[
      for (final PlexHomeUser user in users)
        PlexUserChoice(
          uuid: user.uuid,
          title:
              user.title.isNotEmpty ? user.title : _l10n.ctrlPlexUserFallback,
          admin: user.admin,
          restricted: user.restricted,
          protected: user.protected,
        ),
    ]);
  }

  /// The display-safe picker projections of the flow's server resources -
  /// the only shape of them that may reach [state].
  List<PlexServerChoice> _choicesFor(List<PlexResource> servers) {
    return List<PlexServerChoice>.unmodifiable(<PlexServerChoice>[
      for (final PlexResource server in servers)
        PlexServerChoice(
          clientIdentifier: server.clientIdentifier,
          name: server.name.isNotEmpty ? server.name : 'Plex Media Server',
          productVersion: server.productVersion,
          owned: server.owned,
        ),
    ]);
  }

  /// Fetches the music libraries once for the current connection if they
  /// haven't been loaded yet. The connected settings view calls this when it
  /// appears (e.g. after a restart restored the session); rebuilds and a
  /// zero-library server stay no-ops.
  Future<void> loadSectionsIfNeeded() async {
    if (!state.isConnected ||
        state.isLoadingSections ||
        _sectionsLoadAttempted) {
      return;
    }
    await refreshSections();
  }

  /// (Re)fetches the server's library sections and keeps only the music ones
  /// for the picker. A failure stays on the connected state and surfaces a
  /// friendly, token-free error the user can retry from.
  Future<void> refreshSections() async {
    final PlexSession? current = _session;
    if (current == null || state.isLoadingSections) {
      return;
    }
    _sectionsLoadAttempted = true;
    final int connection = _connection;
    state = state.copyWith(
        isLoadingSections: true, errorMessage: null, errorKind: null);
    try {
      final List<PlexDirectory> all =
          await ref.read(plexClientProvider).fetchSections(
                baseUrl: current.baseUrl,
                token: current.token,
              );
      // Disconnected, or connected again, while it was out: this answer is
      // about a connection the card no longer shows.
      if (connection != _connection) return;
      final List<PlexLibrarySection> music = <PlexLibrarySection>[
        for (final PlexDirectory directory in all)
          if (directory.isMusic)
            PlexLibrarySection(key: directory.key, title: directory.title),
      ];
      state = state.copyWith(
        sections: music,
        isLoadingSections: false,
        sectionsLoaded: true,
      );
      await _pruneVanishedSelection(music, connection);
    } catch (error) {
      if (connection != _connection) return;
      // Anything else (a listing that broke parsing, say) still has to end
      // the load: the picker would spin, its Refresh disabled, until a
      // restart, and a connect would stop before clearing the previous
      // server's tracks.
      final PlexException failure = _typed(error);
      state = state.copyWith(
        isLoadingSections: false,
        errorMessage: _failureMessage(failure),
        errorKind: failure.kind,
      );
    }
  }

  /// Drops selected section keys that no longer exist on the server (the
  /// music library was deleted or re-created server-side), so the selection
  /// can't hold an invisible entry the picker shows no checkbox for - one
  /// that would 404 every sync with no way to deselect it.
  ///
  /// Only runs against a **successful** sections fetch: a transient listing
  /// failure must never shrink the selection. Quiet best-effort: if the
  /// pruned selection can't be persisted the stale keys simply remain until
  /// the next refresh, and no sync is kicked here - the next sync (manual or
  /// selection-driven) drops the vanished section's tracks.
  ///
  /// Runs on the session write queue, so it can't write the token back after a
  /// disconnect; [connection] is the one [music] was listed for, and a prune
  /// whose turn comes after a disconnect or another connect does nothing.
  Future<void> _pruneVanishedSelection(
    List<PlexLibrarySection> music,
    int connection,
  ) =>
      _queueSessionWrite(() => _pruneSelection(music, connection));

  Future<void> _pruneSelection(
    List<PlexLibrarySection> music,
    int connection,
  ) async {
    final PlexSession? current = _session;
    if (connection != _connection ||
        current == null ||
        current.selectedSectionKeys.isEmpty) {
      return;
    }
    final Set<String> available = <String>{
      for (final PlexLibrarySection section in music) section.key,
    };
    final List<String> kept = <String>[
      for (final String key in current.selectedSectionKeys)
        if (available.contains(key)) key,
    ];
    if (kept.length == current.selectedSectionKeys.length) {
      return;
    }
    final PlexSession updated =
        current.copyWith(selectedSectionKeys: List<String>.unmodifiable(kept));
    try {
      await ref.read(plexSessionStoreProvider).write(updated);
    } catch (_) {
      return;
    }
    _session = updated;
    state = state.copyWith(selectedSectionKeys: updated.selectedSectionKeys);
  }

  /// Includes or excludes one music library [sectionKey] and persists the
  /// updated selection into the session.
  ///
  /// Builds on the selection the latest tap asked for while its save is still
  /// going: the saved selection only has that tap in it once the keyring write
  /// lands, and a second checkbox ticked meanwhile would otherwise drop it.
  Future<void> toggleSection(String sectionKey, {required bool included}) {
    final List<String> keys =
        List<String>.of(_requestedSelection ?? state.selectedSectionKeys);
    if (included && !keys.contains(sectionKey)) {
      keys.add(sectionKey);
    } else if (!included) {
      keys.remove(sectionKey);
    }
    return setSelectedSections(keys);
  }

  /// Saves [sectionKeys] as the selected music libraries: updates the live
  /// session (which scopes every future fetch) and persists it, so the choice
  /// survives a restart. An empty list is valid - connected, nothing chosen
  /// yet.
  ///
  /// Saves run on the session write queue ([_queueSessionWrite]), each on the
  /// session as the write before it left it, so they land in the order they
  /// were asked for and the last selection asked for is the one kept. One
  /// asked for before a disconnect lands before its clear; one asked for after
  /// finds no session and saves nothing.
  Future<void> setSelectedSections(List<String> sectionKeys) {
    final PlexSession? asked = _session;
    if (asked == null) return Future<void>.value();
    final List<String> keys = List<String>.unmodifiable(sectionKeys);
    _requestedSelection = keys;
    return _queueSessionWrite(
      () => _saveSelection(keys, asked.machineIdentifier),
    );
  }

  Future<void> _saveSelection(List<String> keys, String? server) async {
    final PlexSession? current = _session;
    // Disconnected, or connected to another server, while it waited.
    if (current == null || current.machineIdentifier != server) {
      if (identical(_requestedSelection, keys)) _requestedSelection = null;
      return;
    }
    final PlexSession updated = current.copyWith(selectedSectionKeys: keys);
    try {
      await ref.read(plexSessionStoreProvider).write(updated);
    } catch (error) {
      // Keep state and store consistent: don't apply a selection that won't
      // survive a restart. The next tap builds on what was saved.
      if (identical(_requestedSelection, keys)) _requestedSelection = null;
      state = state.copyWith(
        errorMessage: _l10n
            .ctrlPlexSelectionSaveFailed(storageRemedyMessage(_l10n, error)),
        errorKind: null,
      );
      return;
    }
    if (identical(_requestedSelection, keys)) _requestedSelection = null;
    _session = updated;
    state = state.copyWith(
      selectedSectionKeys: keys,
      errorMessage: null,
      errorKind: null,
    );
    // Keep the catalog in step with the new selection without blocking the
    // checkbox tap; the sync controller coalesces rapid toggles into one
    // re-run and reports progress through its own state.
    unawaited(_syncInBackground());
  }

  /// Disconnects Plex: removes the saved session, resets to the signed-out
  /// state, resets the sync status, and removes the synced Plex tracks from
  /// the local catalog - without a session (and with no offline cache in
  /// phase 1) they are permanently unplayable rows. Other providers' data is
  /// untouched: only the Plex store and the catalog's `plex` slice change.
  /// Any sign-in flow still in flight is abandoned (and its in-memory tokens
  /// released) along the way.
  ///
  /// The clear waits its turn on the session write queue, behind every save
  /// asked for before it, so none of them can write the token back after it
  /// ([_queueSessionWrite]).
  ///
  /// The rest of the cleanup stays in that turn, so a connect started straight
  /// after waits for it instead of having its own library cleared.
  Future<void> disconnect() {
    _resetLinkFlow();
    final int attempt = _linkAttempt;
    _restoreSuperseded = true;
    if (_session == null) {
      // Nothing is connected yet: let go of the attempt at once, whatever its
      // server or the keyring does next.
      state = PlexSettingsState(statusMessage: _l10n.ctrlConnectionStopped);
      if (!_maybeSaved) return Future<void>.value();
    }
    return _queueSessionWrite(() => _forgetServer(attempt));
  }

  Future<void> _forgetServer(int attempt) async {
    try {
      await ref.read(plexSessionStoreProvider).clear();
    } catch (error) {
      if (_linkAttempt != attempt) return;
      // The token would stay in the keyring; report it rather than pretending.
      state = state.copyWith(
        errorMessage:
            _l10n.ctrlPlexRemoveFailed(storageRemedyMessage(_l10n, error)),
        errorKind: null,
      );
      return;
    }
    _session = null;
    _maybeSaved = false;
    _savedSessionUnread = false;
    _connection++;
    _sectionsLoadAttempted = false;
    ref.read(plexPersistedClientIdentifierProvider.notifier).publish(null);
    // Its songs leave the queue with the library: the next server connected
    // may be another one, whose ratingKeys are other songs.
    await _removeSongsFromQueue();
    // The old "Synced N tracks" status described the session that just ended.
    ref.invalidate(plexSyncControllerProvider);
    bool catalogCleared = true;
    try {
      await ref.read(plexSyncControllerProvider.notifier).removeSyncedCatalog();
    } catch (_) {
      // Best-effort: the session is already gone (the part that matters for
      // the token); stale rows are replaced by the next successful sync.
      catalogCleared = false;
    }
    // A new attempt started meanwhile owns the card now.
    if (_linkAttempt == attempt) {
      state = PlexSettingsState(
        statusMessage: catalogCleared
            ? _l10n.ctrlPlexDisconnectedAll
            : _l10n.ctrlPlexDisconnected,
      );
    }
    // Drop this server's prepared-track records from the durable remote cache
    // index so a disconnected library leaves no footprint. Done after the
    // visible state has already returned to the disconnected card so this
    // best-effort, credential-free cleanup (removeSource never throws) can't
    // delay disconnect.
    await ref
        .read(remoteCacheIndexProvider)
        .removeSource(RemoteCacheKey.sourceIdPlex);
  }

  /// Runs the catalog sync for the current selection without blocking the
  /// caller. Failures are swallowed here on purpose: the sync controller
  /// reports its own progress and errors through `PlexSyncState`, and a
  /// backgrounded kick must never surface a raw error past this seam.
  Future<void> _syncInBackground() async {
    try {
      await ref
          .read(plexSyncControllerProvider.notifier)
          .syncAfterSelectionChange();
    } catch (_) {
      // Reported through PlexSyncState; nothing to add here.
    }
  }

  /// Puts [previous] back in the session store after a connect cancelled while
  /// it was being saved. Best-effort: a failure leaves the cancelled
  /// connection saved, to be connected again at the next launch.
  Future<void> _undoSessionWrite(PlexSession? previous) async {
    try {
      final store = ref.read(plexSessionStoreProvider);
      if (previous == null) {
        await store.clear();
      } else {
        await store.write(previous);
      }
    } catch (_) {
      // Nothing more to try here; Disconnect removes it.
    }
  }

  /// What the session store holds right now, or null when it holds nothing or
  /// still cannot be read (the connect then goes ahead as a first one).
  Future<PlexSession?> _readSavedSessionQuietly() async {
    try {
      return await ref.read(plexSessionStoreProvider).read();
    } catch (_) {
      return null;
    }
  }

  /// Removes the synced Plex rows from the catalog without reporting through
  /// any state - used when a connect made them stale (different server).
  Future<void> _clearCatalogQuietly() async {
    try {
      await ref.read(plexSyncControllerProvider.notifier).removeSyncedCatalog();
    } catch (_) {
      // Best-effort: stale rows are replaced by the next successful sync.
    }
  }

  /// Takes Plex's songs out of the play queue. Quietly: connecting or
  /// disconnecting goes on when this fails.
  Future<void> _removeSongsFromQueue() async {
    try {
      await ref.read(removeProviderSongsFromQueueProvider)(MusicProviders.plex);
    } catch (_) {
      // Best-effort: the songs stay queued.
    }
  }

  AppLocalizations get _l10n => ref.read(appStringsProvider);

  /// [error] in the app language.
  String _failureMessage(PlexException error) => plexErrorMessage(_l10n, error);

  /// Reports a failure without dropping an existing connection: a failed test
  /// or re-connect attempt keeps any session that's still valid - the
  /// connected state is rebuilt from the live session - and just surfaces the
  /// (token-free) message.
  void _setFailure(PlexException error, {String? url, String? message}) {
    final String text = message ?? _failureMessage(error);
    final PlexSession? current = _session;
    if (current != null) {
      // Announce the session's client identifier before showing it as the
      // active connection. A mid-flow restore deferred publishing it (a
      // publish would have swapped the in-flight PIN's identity); if that
      // flow now fails back to this session, this is where it's restored -
      // otherwise later Plex requests would run under the temporary PIN/launch
      // id instead of the session's persisted one. Idempotent (a no-op when
      // the id was already published at startup or connect).
      ref
          .read(plexPersistedClientIdentifierProvider.notifier)
          .publish(current.clientIdentifier);
      state = PlexSettingsState(
        phase: PlexConnectionPhase.connected,
        baseUrl: current.baseUrl,
        serverName: current.serverName,
        serverVersion: current.serverVersion,
        sections: state.sections,
        sectionsLoaded: state.sectionsLoaded,
        selectedSectionKeys: current.selectedSectionKeys,
        statusMessage: _connectedMessage(current),
        errorMessage: text,
        errorKind: error.kind,
      );
      return;
    }
    state = PlexSettingsState(
      baseUrl: url,
      errorMessage: text,
      errorKind: error.kind,
    );
  }

  String _connectedMessage(PlexSession session) {
    final String? version = session.serverVersion;
    final String where =
        (session.serverName != null && session.serverName!.isNotEmpty)
            ? session.serverName!
            : _l10n.ctrlPlexYourServer;
    return version != null && version.isNotEmpty
        ? _l10n.ctrlPlexConnectedVersion(where, version)
        : _l10n.ctrlPlexConnected(where);
  }
}

final plexSettingsControllerProvider =
    NotifierProvider<PlexSettingsController, PlexSettingsState>(
  PlexSettingsController.new,
);

/// The Plex library source for the current session, or `null` when not
/// connected.
///
/// The "register the provider" seam of the Plex design
/// (docs/servers/plex.md): the playback router and the render-time artwork
/// resolver read this, so `plex:<ratingKey>` track URIs and `plex-thumb:`
/// artwork references resolve end to end once a session exists. With no
/// session it stays `null`: every `plex:` track fails resolution with a
/// friendly "not signed in", and every `plex-thumb:` reference keeps its
/// placeholder.
///
/// Watches the whole settings state (not just the connected flag) because a
/// library-selection change also swaps the session behind the source - the
/// selected section keys scope every fetch. Rebuilds are cheap: the source is
/// a thin orchestrator over the shared client.
final plexMusicSourceProvider = Provider<PlexMusicSource?>((ref) {
  ref.watch(plexSettingsControllerProvider);
  final PlexSession? session =
      ref.read(plexSettingsControllerProvider.notifier).session;
  if (session == null) {
    return null;
  }
  return PlexMusicSource(
    session: session,
    client: ref.read(plexClientProvider),
  );
});
