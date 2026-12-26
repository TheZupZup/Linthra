import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/models/album.dart';
import '../../../core/models/artist.dart';
import '../../../core/models/jellyfin_session.dart';
import '../../../core/models/playlist.dart';
import '../../../core/models/track.dart';
import '../../../core/repositories/download_store.dart';
import '../../../core/repositories/jellyfin_auto_sync_store.dart';
import '../../../core/repositories/music_library_repository.dart';
import '../../../core/repositories/remote_catalog_owner_store.dart';
import '../../../core/repositories/remote_sync_result.dart';
import '../../../core/sources/jellyfin/jellyfin_account_fingerprint.dart';
import '../../../core/sources/jellyfin/jellyfin_exception.dart';
import '../../../core/sources/jellyfin/jellyfin_music_source.dart';
import '../../../core/sources/jellyfin/jellyfin_sync_diagnostics.dart';
import '../../../core/sources/jellyfin/jellyfin_track_mapper.dart';
import '../../../core/sources/music_provider.dart';
import '../../../data/repositories/download_repository_provider.dart';
import '../../../data/repositories/favorites_repository_provider.dart';
import '../../../data/repositories/jellyfin_auto_sync_store_provider.dart';
import '../../../data/repositories/music_library_repository_provider.dart';
import '../../../data/repositories/playlist_repository_provider.dart';
import '../../../data/repositories/remote_catalog_owner_store_provider.dart';
import '../../../l10n/app_localizations.dart';
import '../../language/app_language_controller.dart';
import '../../library/library_controller.dart';
import '../../player/queue_account_switch.dart';
import '../source/connection_messages.dart';
import 'jellyfin_settings_controller.dart';
import 'jellyfin_sync_state.dart';

/// Drives the "Sync Jellyfin library" action.
///
/// Reads the signed-in [JellyfinMusicSource] (via [jellyfinMusicSourceProvider])
/// to fetch the catalog, then hands the results to the
/// `MusicLibraryRepository` under the stable `jellyfin` source id - the same
/// upsert path local scanning uses. It then refreshes the user's Jellyfin
/// playlists and favourites/liked tracks, so a single "Sync library" brings the
/// whole account across (and picks up changes made on the server since last
/// time). The Library/Playlists/Favorites screens read from those repositories,
/// so a refresh after the sync makes everything appear.
///
/// Playlist and favourite refresh are best-effort: a failure in either is
/// reported in the status but never fails the track sync that already landed, so
/// a partial outcome reads honestly ("Tracks synced, but playlists could not be
/// loaded.").
///
/// Onboarding: a fresh Jellyfin connection triggers [autoSyncIfNeeded] once, so
/// the library populates on its own without the user discovering the manual
/// "Sync library" button. It runs the exact same path as the manual [sync] and
/// is gated by a persisted per-account fingerprint, so it fires for a new
/// server/account but not on a reconnect, a rebuild, a reopened Settings screen,
/// or an app restart of an already-synced account. The manual [sync] is always
/// available.
///
/// Security: the source mints any authenticated streaming URL lazily at play
/// time, so nothing persisted here carries a token. This controller never logs
/// the session, and surfaces only friendly, secret-free messages through
/// [JellyfinSyncState].
class JellyfinSyncController extends Notifier<JellyfinSyncState> {
  /// Guards against overlapping syncs (an auto-sync racing a manual tap). Set
  /// synchronously before any await so a second concurrent call simply bails,
  /// satisfying "never run two syncs at once" without cancelling the first.
  ///
  /// Riverpod keeps this notifier instance across `ref.invalidate` (sign-out
  /// does that), so the flag can outlive the account it was set for; see
  /// [_rerunQueued].
  bool _syncing = false;

  /// The session the running sync reads with. The run drops its result once
  /// it is no longer the live one ([_isStillCurrent]), which signing back in
  /// to the same account does too: that mints a new token.
  JellyfinSession? _runningSession;

  /// Set when a sync is requested for a *different* account while one is still
  /// running (sign out, then straight into another account). The old run drops
  /// its result once its fetch returns; this makes the new account's sync run
  /// right after it instead of being dropped with it.
  bool _rerunQueued = false;
  String? _rerunRecordFingerprint;

  /// The catalog write most recently handed out; the next one waits for it
  /// (see [_writeInTurn]).
  ///
  /// Like [_syncing], it lives on the notifier, which Riverpod keeps across
  /// `ref.invalidate`: a sign-in's [_adoptCatalog] still takes its turn behind
  /// a write that the previous account's sync had already started.
  Future<void> _lastWrite = Future<void>.value();

  @override
  JellyfinSyncState build() => const JellyfinSyncState();

  /// The manual "Sync library" action. Pulls artists/albums/tracks and upserts
  /// them into the local catalog, then refreshes Jellyfin playlists and
  /// favourites. Reflects loading/success/error through [state]; never throws.
  Future<void> sync() => _runSync();

  /// Runs the **first** automatic sync for a freshly connected server/account.
  ///
  /// Idempotent by account: if this exact server+user has already been
  /// auto-synced before, it doesn't sync the library, so a reconnect, a
  /// provider rebuild, a reopened Settings screen, or an app restart never
  /// re-pulls the whole library on its own. It only refreshes the account's
  /// playlists and favourites, which signing out cleared. Changing the server
  /// URL or signing in as a different user is a new account, and syncs again.
  /// The manual [sync] stays available for an on-demand refresh. Never throws.
  ///
  /// It runs on every sign-in, so it is also where the library stops showing
  /// another account's tracks: signing out keeps the downloaded ones, and they
  /// go here, before this account's sync, which may write nothing.
  Future<void> autoSyncIfNeeded() async {
    final JellyfinMusicSource? source = ref.read(jellyfinMusicSourceProvider);
    if (source == null) {
      // Not connected (shouldn't happen right after a sign-in) - nothing to do.
      return;
    }
    final String fingerprint = jellyfinAccountFingerprint(source.session);
    final JellyfinAutoSyncStore store = ref.read(jellyfinAutoSyncStoreProvider);
    String? lastSynced;
    try {
      lastSynced = await store.read();
    } catch (_) {
      // A storage hiccup must never block onboarding; treat it as "not synced
      // yet" and let the sync proceed - re-running it is safe and idempotent.
      lastSynced = null;
    }
    bool tookOver;
    try {
      tookOver = await _adoptCatalog(source);
    } catch (_) {
      // Couldn't clear another account's tracks, or save that they went:
      // the sync tries again before it fetches anything, and reports it if it
      // still can't.
      tookOver = true;
    }
    // With another account's tracks gone, this account's library has to come
    // back even if it was synced once before.
    if (!tookOver && lastSynced == fingerprint) {
      // This account's first sync already happened; don't resync on its own.
      // Its playlists and favourites are another matter: this runs on a
      // sign-in, signing out cleared them, and they are cheap to pull, so they
      // come back now rather than at the next resume or launch.
      await _refreshPlaylists();
      await _refreshFavorites();
      return;
    }
    await _runSync(recordFingerprint: fingerprint);
  }

  /// The shared sync path behind both [sync] and [autoSyncIfNeeded].
  ///
  /// When [recordFingerprint] is non-null (an auto-sync), the account is
  /// remembered **only after a successful sync**, so a sync that failed is
  /// retried automatically on the next fresh connection rather than being
  /// silently marked done.
  Future<void> _runSync({String? recordFingerprint}) async {
    if (_syncing) {
      // A sync is already in flight; never stack a second concurrent one.
      _queueIfAnotherAccount(recordFingerprint);
      return;
    }
    _syncing = true;
    try {
      String? record = recordFingerprint;
      do {
        _rerunQueued = false;
        await _syncOnce(recordFingerprint: record);
        record = _rerunRecordFingerprint;
        _rerunRecordFingerprint = null;
      } while (_rerunQueued);
    } catch (_) {
      // _syncOnce settles its own failures; this only catches one raised
      // after the container was disposed (a sign-in's auto-sync still going
      // at shutdown), keeping "never throws".
    } finally {
      _syncing = false;
      _runningSession = null;
    }
  }

  /// Called on sign-out: the library keeps only the songs downloaded on this
  /// device, which play offline without the session, and the rest leave it
  /// (#939). Those kept stay recorded as [account]'s ([rememberCatalogOwner]),
  /// so another account signing in clears them rather than inheriting them.
  ///
  /// The account's sync record goes too, so signing back in syncs the
  /// library again instead of finding the account already synced.
  ///
  /// The songs leave in turn with the catalog writes, so a sync still
  /// finishing can't put them back after; the sign-out doesn't wait for that
  /// write. Never throws: the sign-out has happened.
  ///
  /// [account] is null when the saved session couldn't be read, so nobody
  /// knows whose the library was: then it's the last one that synced it.
  Future<void> leaveLibrary(String? account) async {
    final String? owner = account ??
        await _readQuietly(ref.read(jellyfinAutoSyncStoreProvider).read);
    if (owner != null) await rememberCatalogOwner(owner);
    try {
      await ref.read(jellyfinAutoSyncStoreProvider).clear();
    } catch (_) {
      // Best-effort: signing back in then finds the account already synced.
    }
    unawaited(_dropUndownloaded());
  }

  /// Takes the Jellyfin songs that have no copy on this device out of the
  /// library. Never throws.
  Future<void> _dropUndownloaded() async {
    try {
      final Set<String> downloaded = <String>{
        ...await ref.read(downloadRepositoryProvider).downloadedTrackKeys(),
      };
      final MusicLibraryRepository library =
          ref.read(musicLibraryRepositoryProvider);
      final bool removed = await _writeInTurn(() async {
        final List<String> gone = <String>[
          for (final Track track in await library.getAllTracks())
            if (MusicProviders.forTrackUri(track.uri) ==
                    MusicProviders.jellyfin &&
                !downloaded.contains(CachedTrack.cacheKeyForTrack(track)))
              track.uri,
        ];
        if (gone.isEmpty) return false;
        await library.removeTracks(gone);
        return true;
      });
      if (removed) await ref.read(libraryControllerProvider.notifier).refresh();
    } catch (_) {
      // Best-effort: what stays is replaced by the next sync.
    }
  }

  /// Records the library's tracks as [account]'s, so the next account to sign
  /// in clears them rather than inheriting them. Only fills in a missing
  /// record, which is what a library synced by an older version has. Never
  /// throws.
  Future<void> rememberCatalogOwner(String account) async {
    try {
      final RemoteCatalogOwnerStore owners =
          ref.read(remoteCatalogOwnerStoreProvider);
      if (await owners.read(MusicProviders.jellyfin.sourceId) == null) {
        await owners.write(MusicProviders.jellyfin.sourceId, account);
      }
    } catch (_) {
      // Best-effort: without it, the next sign-in falls back to the account
      // that last auto-synced to decide whose tracks these are.
    }
  }

  /// Makes the Jellyfin slice of the catalog [source]'s account's before
  /// anything is written for it, and returns whether another account's
  /// tracks had to go.
  ///
  /// Signing out keeps the downloaded songs of the slice, which play offline,
  /// but those rows are still the previous account's, and the next account's
  /// sync only replaces them when it writes something. An empty library, or a
  /// first sync that failed, left them showing under the new account.
  ///
  /// Runs in turn with the catalog writes ([_writeInTurn]), so a write that
  /// the previous account's sync had already started lands before the clear,
  /// never after it.
  ///
  /// Throws when another account's tracks went but the record of whose the
  /// slice is now couldn't be saved: this account's tracks may only be
  /// written once it says so. The sync it is part of then fails before
  /// writing anything, and the next one tries again.
  Future<bool> _adoptCatalog(JellyfinMusicSource source) async {
    bool cleared = false;
    try {
      return await _writeInTurn(() async {
        // Signed out or switched again meanwhile: the account signed in now
        // adopts the slice on its own.
        if (!_isStillCurrent(source)) return false;
        final String account = jellyfinAccountFingerprint(source.session);
        final RemoteCatalogOwnerStore owners =
            ref.read(remoteCatalogOwnerStoreProvider);
        final String? owner = await _readQuietly(() => owners.read(source.id));
        if (owner == account) return false;
        // Older versions never recorded the owner. Then the account whose
        // first sync landed last is the best guess, and with no guess at all
        // the tracks are taken to be this account's own: nothing is removed.
        final String? previous = owner ??
            await _readQuietly(ref.read(jellyfinAutoSyncStoreProvider).read);
        if (previous == null || previous == account) {
          try {
            await owners.write(source.id, account);
          } catch (_) {
            // The tracks are this account's either way; with the record still
            // missing they are taken to be, as above.
          }
          return false;
        }
        // Out of the play queue too, first: left there, their ids would ask
        // this account's server for its songs under the other one's titles.
        await _removeSongsFromQueue();
        await ref.read(musicLibraryRepositoryProvider).upsertCatalog(
          sourceId: source.id,
          tracks: const <Track>[],
          albums: const <Album>[],
          artists: const <Artist>[],
        );
        cleared = true;
        // Saved with the clear, or the sync stops here: left saying the
        // other account's, the slice would hold this one's tracks under that
        // name, for that account to see when it is back.
        await owners.write(source.id, account);
        return true;
      });
    } finally {
      if (cleared) await ref.read(libraryControllerProvider.notifier).refresh();
    }
  }

  /// Takes Jellyfin's songs out of the play queue. Quietly: the library is
  /// still cleared when this fails.
  Future<void> _removeSongsFromQueue() async {
    try {
      await ref.read(removeProviderSongsFromQueueProvider)(
        MusicProviders.jellyfin,
      );
    } catch (_) {
      // Best-effort: the songs stay queued.
    }
  }

  /// Runs [write] once the catalog write handed out before it has finished,
  /// so the writes for the Jellyfin slice never overlap: [_adoptCatalog]'s
  /// clear can't be overtaken by a write that was already under way.
  Future<T> _writeInTurn<T>(Future<T> Function() write) {
    final Future<T> turn = _lastWrite.then((_) => write());
    _lastWrite = turn.then<void>((_) {}, onError: (Object _) {});
    return turn;
  }

  /// [read]'s answer, or null when the store couldn't be read.
  static Future<String?> _readQuietly(Future<String?> Function() read) async {
    try {
      return await read();
    } catch (_) {
      return null;
    }
  }

  /// A request that lands while a sync runs is normally covered by that sync.
  /// Only when the signed-in session is no longer the one being synced does it
  /// queue a fresh run (the old one drops its result on its own). That
  /// includes the same account signed in again, with a new token.
  void _queueIfAnotherAccount(String? recordFingerprint) {
    final JellyfinMusicSource? source = ref.read(jellyfinMusicSourceProvider);
    if (source == null) return;
    if (source.session == _runningSession) return;
    final String account = jellyfinAccountFingerprint(source.session);
    _rerunQueued = true;
    // A manual Sync pressed while this account's first auto-sync waits must
    // not drop its fingerprint, or that sync would go unrecorded and the
    // account would pull its whole library again on its next sign-in.
    if (recordFingerprint != null || _rerunRecordFingerprint != account) {
      _rerunRecordFingerprint = recordFingerprint;
    }
  }

  Future<void> _syncOnce({String? recordFingerprint}) async {
    final JellyfinMusicSource? source = ref.read(jellyfinMusicSourceProvider);
    if (source == null) {
      state = JellyfinSyncState.error(_l10n.ctrlJellyfinSyncConnectFirst);
      return;
    }

    _runningSession = source.session;
    state = JellyfinSyncState.syncing(message: _l10n.ctrlJellyfinSyncing);
    try {
      // Normally done at sign-in already. Here too, so another account's
      // tracks are gone before this sync can fail or come back empty.
      await _adoptCatalog(source);

      // One tolerant pull: tracks (the catalog that matters) plus best-effort
      // albums/artists, and a count of entries too malformed to map. A bad item
      // is skipped here, not thrown; a global failure (auth/unreachable/5xx)
      // throws below and leaves the old catalog intact.
      final JellyfinLibrarySync library = await source.fetchLibraryForSync();

      // Cancellation safety: if the user signed out or switched servers/users
      // while the (possibly long) fetch ran, the live source is gone or
      // different. Don't commit this now-stale result over the current
      // account's catalog. Reset to idle before bailing - leaving the abandoned
      // run's `syncing()` state would pin the card on a perpetual "Syncing…"
      // spinner for the *new* account (whose own sync drives the card from
      // here); the catalog the active source left is untouched.
      if (!_isStillCurrent(source)) {
        state = const JellyfinSyncState();
        return;
      }

      // Upsert only when there's something to store, so an empty (or
      // all-skipped) fetch can never wipe an existing catalog. The write
      // replaces the slice atomically, so the old library stays visible until a
      // valid new one is ready to commit. The slice is this account's (see
      // [_adoptCatalog]), so what an empty fetch keeps is its own library.
      if (library.tracks.isNotEmpty) {
        final bool wrote = await _writeInTurn(() async {
          // Asked again in turn: an account that signed in while this write
          // waited has taken the slice over.
          if (!_isStillCurrent(source)) return false;
          await ref.read(musicLibraryRepositoryProvider).upsertCatalog(
                sourceId: source.id,
                tracks: library.tracks,
                albums: library.albums,
                artists: library.artists,
              );
          return true;
        });
        if (!wrote) {
          state = const JellyfinSyncState();
          return;
        }
        // Reload the Library so the freshly synced tracks show up immediately.
        await ref.read(libraryControllerProvider.notifier).refresh();
      }

      // Pull playlists and favourites too - this is what makes a Jellyfin sync
      // bring across the user's playlists and liked tracks by default, and pick
      // up server-side changes. Both are best-effort and never throw out here.
      final PlaylistSyncResult playlists = await _refreshPlaylists();
      final FavoritesSyncResult favorites = await _refreshFavorites();

      // Switched account while those ran: this card is the new account's now,
      // and its own sync (queued behind this one) reports for it.
      if (!_isStillCurrent(source)) {
        state = const JellyfinSyncState();
        return;
      }

      state = JellyfinSyncState.success(
        trackCount: library.tracks.length,
        skippedCount: library.skippedCount,
        playlistCount: playlists.didSync ? playlists.playlistCount : 0,
        favoriteCount: favorites.didSync ? favorites.favoriteCount : 0,
        playlistsFailed: playlists.didFail,
        favoritesFailed: favorites.didFail,
        message: _composeMessage(
          trackCount: library.tracks.length,
          skippedCount: library.skippedCount,
          playlists: playlists,
          favorites: favorites,
        ),
      );

      // Remember this account only now that the sync landed, so an auto-sync
      // that failed above is retried on the next fresh connection. And only
      // when it is the account this run synced: a re-run queued for one
      // account syncs whichever is signed in by the time it starts.
      if (recordFingerprint != null &&
          recordFingerprint == jellyfinAccountFingerprint(source.session)) {
        try {
          await ref
              .read(jellyfinAutoSyncStoreProvider)
              .write(recordFingerprint);
        } catch (_) {
          // Failing to persist the marker only risks one extra (idempotent)
          // auto-sync next time - harmless, and never surfaced to the user.
        }
      }
    } on JellyfinException catch (error) {
      if (!_isStillCurrent(source)) {
        // The account this failed for is gone; say nothing on the new one's
        // card.
        state = const JellyfinSyncState();
        return;
      }
      // A typed failure. Classify it by *probing the live session*, so a
      // library-sync failure on a reachable server (a slow/large listing, a
      // transient error, a partial response) isn't mislabeled "couldn't reach
      // server" or "sign in again" - the misleading case seen in the field where
      // the app had clearly reached the server (it knew the name/version) yet
      // reported it unreachable. The probe also records a diagnostics breadcrumb.
      final JellyfinSyncFailureReason reason =
          await _classifyFailure(source, error);
      if (!_isStillCurrent(source)) {
        state = const JellyfinSyncState();
        return;
      }
      state = JellyfinSyncState.error(
        _messageForReason(reason, error),
        reason: reason,
      );
    } catch (_) {
      if (!_isStillCurrent(source)) {
        state = const JellyfinSyncState();
        return;
      }
      // A non-Jellyfin failure (e.g. the local store): keep it generic and
      // secret-free rather than dumping a raw error.
      state = JellyfinSyncState.error(_l10n.ctrlJellyfinSyncSaveFailed);
    }
  }

  /// Best-effort playlist refresh that never throws out of [sync]: a thrown
  /// error (rather than the repository's own friendly result) is mapped to a
  /// failed outcome so a single bad call can't abort a successful track sync.
  ///
  /// Jellyfin's playlists only: this card reports what came from Jellyfin,
  /// and another signed-in server answering says nothing about it.
  Future<PlaylistSyncResult> _refreshPlaylists() async {
    try {
      return await ref
          .read(playlistRepositoryProvider)
          .refreshFromRemote(source: PlaylistSource.jellyfin);
    } catch (_) {
      return const PlaylistSyncResult.failed();
    }
  }

  /// Best-effort favourites refresh, mirroring [_refreshPlaylists].
  Future<FavoritesSyncResult> _refreshFavorites() async {
    try {
      return await ref
          .read(favoritesRepositoryProvider)
          .refreshFromRemote(providerScheme: JellyfinTrackMapper.uriScheme);
    } catch (_) {
      return const FavoritesSyncResult.failed();
    }
  }

  /// Builds the friendly success line from what actually synced: tracks,
  /// playlists, and favourites that came across, plus a calm note for any items
  /// skipped or any part that couldn't load - so a partial outcome reads clearly
  /// ("Some items could not be synced") rather than as a scary failure. All
  /// values are display-safe; no secret can reach here.
  String _composeMessage({
    required int trackCount,
    required int skippedCount,
    required PlaylistSyncResult playlists,
    required FavoritesSyncResult favorites,
  }) {
    final AppLocalizations l10n = _l10n;
    final List<String> synced = <String>[];
    if (trackCount > 0) synced.add(l10n.ctrlSyncTracks(trackCount));
    if (playlists.didSync && playlists.playlistCount > 0) {
      synced.add(l10n.ctrlSyncPlaylists(playlists.playlistCount));
    }
    if (favorites.didSync && favorites.favoriteCount > 0) {
      synced.add(l10n.ctrlSyncFavorites(favorites.favoriteCount));
    }

    final String? failures = playlists.didFail && favorites.didFail
        ? l10n.ctrlSyncBothFailed
        : playlists.didFail
            ? l10n.ctrlSyncPlaylistsFailed
            : favorites.didFail
                ? l10n.ctrlSyncFavoritesFailed
                : null;

    // Nothing came across, nothing was skipped, nothing failed: a genuinely
    // empty library.
    if (synced.isEmpty && skippedCount == 0 && failures == null) {
      return l10n.ctrlJellyfinSyncEmpty;
    }

    final StringBuffer message = StringBuffer();
    if (synced.isNotEmpty) {
      message.write(l10n.ctrlJellyfinSynced(_joinAnd(synced)));
    }

    // A calm, non-scary note for entries that couldn't be mapped - never a raw
    // error, just "some items could not be synced".
    if (skippedCount > 0) {
      if (message.isNotEmpty) message.write(' ');
      message.write(
        synced.isEmpty ? l10n.ctrlJellyfinSkippedAll : l10n.ctrlSyncSomeSkipped,
      );
    }

    if (failures != null) {
      if (message.isNotEmpty) message.write(' ');
      message.write(failures);
    }
    return message.toString();
  }

  /// Whether [source] is still the live Jellyfin source for the *current*
  /// account - i.e. the user hasn't signed out or switched servers/users while
  /// this sync's fetch was in flight. Compared by session value, so a sign-out
  /// (the source goes null) or a reconnect as a different account makes a
  /// mid-flight sync abort instead of committing stale data.
  bool _isStillCurrent(JellyfinMusicSource source) {
    final JellyfinMusicSource? live = ref.read(jellyfinMusicSourceProvider);
    return live != null && live.session == source.session;
  }

  /// Classifies a sync [error] into the calm next step the UI should offer, by
  /// *probing the live session* rather than blindly trusting the sync error's
  /// kind.
  ///
  /// This is the fix for the misleading field case: a slow/large listing that
  /// times out mid-sync throws [JellyfinErrorKind.notReachable] even though the
  /// server is plainly up (we just identified its name/version). Mapping that
  /// straight to "server unreachable" is wrong. So instead:
  ///  - an auth failure on the sync call is already definitive → sign in again;
  ///  - otherwise the tiny `/Users/Me` reachability probe gives ground truth:
  ///    it succeeds → the server/session are fine and only the *library sync*
  ///    failed (keep the library, retry) → [librarySyncFailed]; the probe
  ///    reports 401 → [signInRequired]; the probe can't reach it either →
  ///    [serverUnreachable]; any other probe failure → the sync error's own
  ///    static mapping.
  /// A secret-free diagnostics breadcrumb records the category, status, and the
  /// reachability/auth outcome either way.
  Future<JellyfinSyncFailureReason> _classifyFailure(
    JellyfinMusicSource source,
    JellyfinException error,
  ) async {
    if (error.kind == JellyfinErrorKind.unauthorized) {
      _recordFailure(error, reachable: true, authOk: false);
      return JellyfinSyncFailureReason.signInRequired;
    }
    try {
      await source.verifyReachable();
      _recordFailure(error, reachable: true, authOk: true);
      return JellyfinSyncFailureReason.librarySyncFailed;
    } on JellyfinException catch (probe) {
      switch (probe.kind) {
        case JellyfinErrorKind.unauthorized:
          _recordFailure(error, reachable: true, authOk: false);
          return JellyfinSyncFailureReason.signInRequired;
        case JellyfinErrorKind.notReachable:
          _recordFailure(error, reachable: false, authOk: null);
          return JellyfinSyncFailureReason.serverUnreachable;
        default:
          _recordFailure(error, reachable: null, authOk: null);
          return _staticReason(error.kind);
      }
    }
  }

  /// Drops a secret-free diagnostics breadcrumb for a classified sync failure.
  void _recordFailure(
    JellyfinException error, {
    required bool? reachable,
    required bool? authOk,
  }) {
    JellyfinSyncDiagnostics.failure(
      category: error.kind.name,
      action: 'library',
      statusCode: error.statusCode,
      reachable: reachable,
      authOk: authOk,
    );
  }

  /// Maps a typed Jellyfin failure straight to a reason without probing - the
  /// fallback used when the reachability probe itself failed inconclusively.
  JellyfinSyncFailureReason _staticReason(JellyfinErrorKind kind) {
    switch (kind) {
      case JellyfinErrorKind.notReachable:
        return JellyfinSyncFailureReason.serverUnreachable;
      case JellyfinErrorKind.unauthorized:
        return JellyfinSyncFailureReason.signInRequired;
      case JellyfinErrorKind.serverError:
        return JellyfinSyncFailureReason.retryLater;
      case JellyfinErrorKind.invalidUrl:
      case JellyfinErrorKind.notJellyfin:
      case JellyfinErrorKind.webPage:
      case JellyfinErrorKind.notAudioStream:
      case JellyfinErrorKind.streamUnavailable:
      case JellyfinErrorKind.unsupportedResponse:
      case JellyfinErrorKind.unexpected:
        return JellyfinSyncFailureReason.generic;
    }
  }

  /// Joins parts with commas and a trailing "and": `["a"]` → "a";
  /// `["a", "b"]` → "a and b"; `["a", "b", "c"]` → "a, b and c".
  String _joinAnd(List<String> parts) {
    if (parts.length == 1) return parts.first;
    final String head = parts.sublist(0, parts.length - 1).join(', ');
    return _l10n.ctrlListAnd(head, parts.last);
  }

  AppLocalizations get _l10n => ref.read(appStringsProvider);

  /// The friendly, secret-free line for a classified failure [reason]. Branches
  /// on the *reason* (the probe-informed classification) rather than the raw
  /// error kind, so the message always matches the next step the UI offers -
  /// and a connected-but-sync-failed never reads as "couldn't reach server".
  String _messageForReason(
    JellyfinSyncFailureReason reason,
    JellyfinException error,
  ) {
    switch (reason) {
      case JellyfinSyncFailureReason.serverUnreachable:
        return _l10n.ctrlJellyfinSyncUnreachable;
      case JellyfinSyncFailureReason.signInRequired:
        return _l10n.ctrlJellyfinSyncSignIn;
      case JellyfinSyncFailureReason.librarySyncFailed:
        return _l10n.ctrlJellyfinSyncPartial;
      case JellyfinSyncFailureReason.retryLater:
        return _l10n.ctrlJellyfinSyncRetry;
      case JellyfinSyncFailureReason.generic:
        // Fall back to the typed error's own friendly, secret-free message
        // (e.g. "doesn't look like a Jellyfin server").
        return jellyfinErrorMessage(_l10n, error);
    }
  }
}

final jellyfinSyncControllerProvider =
    NotifierProvider<JellyfinSyncController, JellyfinSyncState>(
  JellyfinSyncController.new,
);
