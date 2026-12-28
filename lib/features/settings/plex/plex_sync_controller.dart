import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/native/api/library_sync.dart';
import '../../../core/repositories/plex_sync_cache_store.dart';
import '../../../core/repositories/reconciling_catalog_writer.dart';
import '../../../core/sources/music_provider.dart';
import '../../../core/sources/plex/plex_exception.dart';
import '../../../core/sources/plex/plex_music_source.dart';
import '../../../data/repositories/music_library_repository_provider.dart';
import '../../../data/repositories/plex_sync_cache_store_provider.dart';
import '../source/connection_messages.dart';
import '../source/remote_sync_controller.dart';
import 'plex_library_signature.dart';
import 'plex_settings_controller.dart';
import 'plex_sync_state.dart';

/// Drives the "Sync Plex library" action (see [RemoteSyncController]), built
/// to stay smooth on large libraries (1000+ tracks).
///
/// Only **tracks** are read: the library screen derives albums and artists
/// from them. They are written in batches over the rows already there, and
/// what the server no longer lists goes once every batch has landed, so a sync
/// cut off halfway never leaves the library shorter than it was. A library
/// that comes back with the same signature as at the last sync isn't written
/// again, even on the first sync after a restart (see [PlexSyncCacheStore]).
///
/// The library mirrors the music sections picked: with none picked, or
/// nothing in them, the stored Plex songs go. The settings controller calls
/// [syncAfterSelectionChange] after every change.
class PlexSyncController
    extends RemoteSyncController<PlexSyncState, PlexMusicSource> {
  PlexSyncController() : super(SyncProvider.plex, MusicProviders.plex);

  /// Bumped whenever the synced songs are removed (a disconnect, or a switch
  /// to another server). A sync that started before then must not write: it
  /// would put back the songs the user was just told were removed.
  int _removals = 0;

  @override
  PlexSyncState build() => const PlexSyncState();

  @override
  PlexMusicSource? connected() => ref.read(plexMusicSourceProvider);

  @override
  SyncLive liveOf(PlexMusicSource source) => SyncLive(
        account: source.session.machineIdentifier,
        visit: _removals,
      );

  /// Keeps the catalog in step after a library-selection change. Changes that
  /// land while a sync is running coalesce into one more run when it ends, so
  /// toggling several checkboxes doesn't stack full library walks.
  Future<void> syncAfterSelectionChange() => run(why: SyncWhy.changed);

  /// Removes every synced Plex row from the local catalog and refreshes the
  /// Library screen. Used on disconnect (the rows are unplayable without a
  /// session) and when connecting to a different server (the old rows'
  /// ratingKeys belong to another machine).
  ///
  /// Quiet by design: the caller owns the user-facing message, so this throws
  /// on a storage failure.
  Future<void> removeSyncedCatalog() async {
    // Before anything is awaited, so a sync between two of its batches sees
    // it before it writes again. A batch already under way finishes first,
    // and the clear below takes it too.
    _removals++;
    await inTurn(
      () =>
          (ref.read(musicLibraryRepositoryProvider) as ReconcilingCatalogWriter)
              .removeTracksNotIn(
        sourceId: provider.sourceId,
        keepUris: const <String>{},
      ),
    );
    await refreshLibrary();
    // It described the rows just cleared. Best-effort: a stale one is
    // checked against the rows the library holds.
    await quietly(_cache.clear);
  }

  PlexSyncCacheStore get _cache => ref.read(plexSyncCacheStoreProvider);

  @override
  Future<SyncAnswer> fetch(SyncRun<PlexMusicSource> run) async {
    final List<String> sections = run.source.session.selectedSectionKeys;
    // Nothing picked is an empty library, and asks the server nothing.
    if (sections.isNotEmpty) {
      run.tracks = await run.source.fetchTracks(traffic: run.traffic);
    }
    return SyncAnswer(
      count: run.tracks.length,
      text: plexLibrarySignature(sections, run.tracks),
    );
  }

  @override
  Future<SyncAnswer> carryOut(
    SyncStep step,
    SyncRun<PlexMusicSource>? run,
  ) async {
    final String server = run!.live.account;
    switch (step.act) {
      case SyncAct.readSignature:
        return SyncAnswer(text: await _cache.readSignature(server));
      case SyncAct.saveSignature:
        await _cache.writeSignature(server, step.text!);
        return const SyncAnswer();
      default:
        return super.carryOut(step, run);
    }
  }

  @override
  SyncFault faultOf(Object error) =>
      error is PlexException ? SyncFault.refused : SyncFault.device;

  @override
  PlexSyncState? card(
    SyncStep step,
    Object? error, {
    required bool resuming,
  }) {
    final bool nothingPicked =
        connected()?.session.selectedSectionKeys.isEmpty ?? false;
    switch (step.shows!) {
      case SyncShows.idle:
        return const PlexSyncState();
      case SyncShows.connectFirst:
        return PlexSyncState.error(l10n.ctrlPlexSyncConnectFirst);
      case SyncShows.reading:
        return nothingPicked
            ? null
            : PlexSyncState.scanning(message: l10n.ctrlPlexScanning);
      case SyncShows.saving:
        return PlexSyncState.syncing(
          trackCount: step.tracks,
          message: l10n.ctrlPlexSaving,
        );
      case SyncShows.synced:
      case SyncShows.upToDate:
        final String tracks = l10n.ctrlSyncTracks(step.tracks);
        return PlexSyncState.done(
          trackCount: step.tracks,
          message: nothingPicked
              ? l10n.ctrlPlexSyncNoLibraries
              : step.tracks == 0
                  ? l10n.ctrlPlexSyncNoTracks
                  : step.shows == SyncShows.upToDate
                      ? l10n.ctrlPlexSyncUpToDate(tracks)
                      : l10n.ctrlPlexSynced(tracks),
        );
      case SyncShows.failed:
        return PlexSyncState.error(
          error is PlexException
              ? _friendlyMessage(error)
              : l10n.ctrlPlexSyncSaveFailed,
        );
    }
  }

  /// Turns a typed Plex failure into a friendly, actionable line. Branches on
  /// [PlexErrorKind] rather than message text, and never carries the token.
  /// The kinds not named here already carry specific, token-free wording
  /// (which port Plex listens on, the unsupported-version hint, …).
  String _friendlyMessage(PlexException error) => switch (error.kind) {
        PlexErrorKind.notReachable => l10n.ctrlPlexSyncUnreachable,
        PlexErrorKind.unauthorized => l10n.ctrlPlexSyncRejected,
        PlexErrorKind.notPlex => l10n.ctrlPlexSyncNotPlex,
        PlexErrorKind.serverError => l10n.ctrlPlexSyncServerError,
        PlexErrorKind.notFound => l10n.ctrlPlexSyncSectionMissing,
        _ => plexErrorMessage(l10n, error),
      };
}

final plexSyncControllerProvider =
    NotifierProvider<PlexSyncController, PlexSyncState>(
  PlexSyncController.new,
);
