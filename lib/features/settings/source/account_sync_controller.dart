import 'dart:async';

import '../../../core/models/album.dart';
import '../../../core/models/artist.dart';
import '../../../core/models/playlist.dart';
import '../../../core/models/track.dart';
import '../../../core/native/api/library_sync.dart';
import '../../../core/repositories/account_record_store.dart';
import '../../../core/repositories/music_library_repository.dart';
import '../../../core/repositories/remote_catalog_owner_store.dart';
import '../../../core/repositories/remote_sync_result.dart';
import '../../../core/sources/music_provider.dart';
import '../../../data/repositories/favorites_repository_provider.dart';
import '../../../data/repositories/music_library_repository_provider.dart';
import '../../../data/repositories/playlist_repository_provider.dart';
import '../../../data/repositories/remote_catalog_owner_store_provider.dart';
import '../../library/library_controller.dart';
import '../../player/queue_account_switch.dart';
import 'remote_sync_controller.dart';

/// The library sync of a server whose whole library belongs to the account
/// signed in (Subsonic/Navidrome, Jellyfin and WebDAV): it also brings the
/// playlists and favourites the server keeps, runs on its own after a first
/// sign-in, and keeps one account's songs from showing under another.
abstract class AccountSyncController<S, M extends Object>
    extends RemoteSyncController<S, M> {
  AccountSyncController(super.kind, super.provider, this._playlists);

  /// Null for a server that keeps neither playlists nor favourites.
  final PlaylistSource? _playlists;

  /// The account whose first sync went through last.
  AccountRecordStore get autoSynced;

  /// The songs that stay in the library after a sign-out.
  Future<bool Function(Track track)> keptSignedOut() async =>
      (Track track) => false;

  /// Runs the **first** automatic sync for a freshly connected server/account.
  ///
  /// It runs on every sign-in, so it is also where another account's songs
  /// left in the library go, before this account's sync, which may write
  /// nothing. An account that was synced before isn't synced again on its
  /// own: only its playlists and favourites come back, which signing out
  /// cleared. Never throws.
  Future<void> autoSyncIfNeeded() async {
    final M? source = connected();
    if (source == null) return;
    final SyncLive live = liveOf(source);
    final String? lastSynced = await quietly(autoSynced.read);
    // Failing to clear another account's songs, or to save that they went,
    // counts as having done it: the sync tries again before it fetches
    // anything, and reports it if it still can't.
    final bool tookOver = await quietly(() => _adopt(live)) ?? true;
    // With another account's songs gone, this account's library has to come
    // back even if it was synced once before.
    if (!tookOver && lastSynced == live.account) {
      await _loadExtras();
      return;
    }
    await run(why: SyncWhy.asked, record: live.account);
  }

  /// Called on sign-out: the songs that can't play signed out leave the
  /// library (#939). Those kept stay on record as [account]'s
  /// ([rememberCatalogOwner]), so another account signing in clears them.
  ///
  /// The account's sync record goes too, so signing back in syncs the library
  /// again. The songs leave in turn with the catalog writes, so a sync still
  /// finishing can't put them back after; the sign-out doesn't wait for that
  /// write. Never throws: the sign-out has happened.
  ///
  /// [account] is null when the saved session couldn't be read, so nobody
  /// knows whose the library was: then it's the last one that synced it.
  Future<void> leaveLibrary(String? account) async {
    final String? owner = account ?? await quietly(autoSynced.read);
    if (owner != null) await rememberCatalogOwner(owner);
    await quietly(autoSynced.clear);
    unawaited(quietly(_dropLibrary));
  }

  Future<void> _dropLibrary() async {
    unawaited(forgetRecord());
    final bool Function(Track track) stays = await keptSignedOut();
    final MusicLibraryRepository library =
        ref.read(musicLibraryRepositoryProvider);
    final bool removed = await inTurn(() async {
      final List<String> gone = <String>[
        for (final Track track in await library.getAllTracks())
          if (MusicProviders.forTrackUri(track.uri) == provider &&
              !stays(track))
            track.uri,
      ];
      if (gone.isEmpty) return false;
      await library.removeTracks(gone);
      return true;
    });
    if (removed) await ref.read(libraryControllerProvider.notifier).refresh();
  }

  /// Records the library's songs as [account]'s, so the next account to sign
  /// in clears them rather than inheriting them. Only fills in a missing
  /// record, which is what a library synced by an older version has. Never
  /// throws.
  Future<void> rememberCatalogOwner(String account) => quietly(() async {
        final RemoteCatalogOwnerStore owners =
            ref.read(remoteCatalogOwnerStoreProvider);
        if (await owners.read(provider.sourceId) == null) {
          await owners.write(provider.sourceId, account);
        }
      });

  /// Makes the library's songs of this server [live]'s before anything is
  /// written for it, and returns whether another account's had to go.
  ///
  /// A sign-out that kept some, or whose cleanup failed, leaves rows that are
  /// still the previous account's: unplayable, or worse, on a server with
  /// sequential ids, playing the new server's song with the same id under the
  /// old title.
  ///
  /// Throws when they went but the record of whose the library is now
  /// couldn't be saved: this account's songs may only be written once it says
  /// so.
  Future<bool> _adopt(SyncLive live) async {
    bool cleared = false;
    try {
      return await inTurn(() async {
        // Signed out or switched again meanwhile: the account signed in now
        // adopts the library on its own.
        if (!isLive(live)) return false;
        final RemoteCatalogOwnerStore owners =
            ref.read(remoteCatalogOwnerStoreProvider);
        final String? owner = await quietly(
          () => owners.read(provider.sourceId),
        );
        if (owner == live.account) return false;
        // Older versions never recorded the owner. Then the account whose
        // first sync landed last is the best guess, and with no guess at all
        // the songs are taken to be this account's own: nothing is removed.
        final String? previous = owner ?? await quietly(autoSynced.read);
        if (previous == null || previous == live.account) {
          await quietly(
            () => owners.write(provider.sourceId, live.account),
          );
          return false;
        }
        // Out of the play queue too, first: left there, their ids would ask
        // this account's server for its songs under the other one's titles.
        await quietly(
          () => ref.read(removeProviderSongsFromQueueProvider)(provider),
        );
        await ref.read(musicLibraryRepositoryProvider).upsertCatalog(
          sourceId: provider.sourceId,
          tracks: const <Track>[],
          albums: const <Album>[],
          artists: const <Artist>[],
        );
        cleared = true;
        // Saved with the clear, or the sync stops here: left saying the
        // other account's, the library would hold this one's songs under that
        // name, for that account to see when it is back.
        await owners.write(provider.sourceId, live.account);
        return true;
      });
    } finally {
      if (cleared) await refreshLibrary();
    }
  }

  @override
  Future<SyncAnswer> carryOut(SyncStep step, SyncRun<M>? run) async {
    switch (step.act) {
      case SyncAct.adopt:
        await _adopt(run!.live);
      case SyncAct.loadExtras:
        return _loadExtras();
      case SyncAct.recordAccount:
        await autoSynced.write(step.text!);
      default:
        return super.carryOut(step, run);
    }
    return const SyncAnswer();
  }

  /// Loads this server's playlists and favourites, not another's: the card
  /// reports what came from here. Never throws.
  Future<SyncAnswer> _loadExtras() async {
    final PlaylistSource? source = _playlists;
    if (source == null) return const SyncAnswer(playlists: 0, favorites: 0);
    final PlaylistSyncResult? playlists = await quietly(
      () => ref
          .read(playlistRepositoryProvider)
          .refreshFromRemote(source: source),
    );
    final FavoritesSyncResult? favorites = await quietly(
      () => ref
          .read(favoritesRepositoryProvider)
          .refreshFromRemote(providerScheme: '${provider.sourceId}:'),
    );
    return SyncAnswer(
      playlists: playlists == null || playlists.didFail
          ? null
          : playlists.playlistCount,
      favorites: favorites == null || favorites.didFail
          ? null
          : favorites.favoriteCount,
    );
  }

  /// What came along in [step], as "a", "a and b", or "a, b and c". Null when
  /// nothing did.
  String? syncedParts(SyncStep step) => joinParts(<String>[
        if (step.tracks > 0) l10n.ctrlSyncTracks(step.tracks),
        if (step.playlists case final int count when count > 0)
          l10n.ctrlSyncPlaylists(count),
        if (step.favorites case final int count when count > 0)
          l10n.ctrlSyncFavorites(count),
      ]);

  String? joinParts(List<String> parts) => parts.length < 2
      ? parts.firstOrNull
      : l10n.ctrlListAnd(
          parts.sublist(0, parts.length - 1).join(', '),
          parts.last,
        );
}
