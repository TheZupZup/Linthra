import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/models/album.dart';
import '../../../core/models/artist.dart';
import '../../../core/models/playlist.dart';
import '../../../core/models/track.dart';
import '../../../core/native/api/library_sync.dart';
import '../../../core/repositories/account_record_store.dart';
import '../../../core/repositories/download_store.dart';
import '../../../core/sources/jellyfin/jellyfin_account_fingerprint.dart';
import '../../../core/sources/jellyfin/jellyfin_exception.dart';
import '../../../core/sources/jellyfin/jellyfin_music_source.dart';
import '../../../core/sources/jellyfin/jellyfin_sync_diagnostics.dart';
import '../../../core/sources/music_provider.dart';
import '../../../data/repositories/download_repository_provider.dart';
import '../../../data/repositories/jellyfin_auto_sync_store_provider.dart';
import '../../../data/repositories/music_library_repository_provider.dart';
import '../source/account_sync_controller.dart';
import '../source/connection_messages.dart';
import '../source/remote_sync_controller.dart';
import 'jellyfin_settings_controller.dart';
import 'jellyfin_sync_state.dart';

/// Drives the "Sync Jellyfin library" action (see [RemoteSyncController]).
///
/// One tolerant pull of the tracks, skipping entries too broken to read. They
/// replace the library's Jellyfin songs in one go, so the old ones stay
/// visible until the new ones are ready, and only when something came back,
/// so an empty answer never wipes a library.
class JellyfinSyncController
    extends AccountSyncController<JellyfinSyncState, JellyfinMusicSource> {
  JellyfinSyncController()
      : super(
          SyncProvider.jellyfin,
          MusicProviders.jellyfin,
          PlaylistSource.jellyfin,
        );

  @override
  JellyfinSyncState build() => const JellyfinSyncState();

  @override
  JellyfinMusicSource? connected() => ref.read(jellyfinMusicSourceProvider);

  /// Signing back in to the same account mints a new token, and what was
  /// being read with the old one is dropped: a session is a visit.
  @override
  SyncLive liveOf(JellyfinMusicSource source) => SyncLive(
        account: jellyfinAccountFingerprint(source.session),
        visit: source.session.hashCode,
      );

  @override
  AccountRecordStore get autoSynced => ref.read(jellyfinAutoSyncStoreProvider);

  /// The songs downloaded on this device play offline without the session.
  @override
  Future<bool Function(Track track)> keptSignedOut() async {
    final Set<String> downloaded = <String>{
      ...await ref.read(downloadRepositoryProvider).downloadedTrackKeys(),
    };
    return (Track track) =>
        downloaded.contains(CachedTrack.cacheKeyForTrack(track));
  }

  @override
  Future<void> askServer(JellyfinMusicSource source) =>
      source.verifyReachable();

  JellyfinLibrarySync? _library;

  @override
  Future<SyncAnswer> fetch(SyncRun<JellyfinMusicSource> run) async {
    final JellyfinLibrarySync library =
        _library = await run.source.fetchLibraryForSync(traffic: run.traffic);
    return SyncAnswer(
      count: library.tracks.length,
      skipped: library.skippedCount,
    );
  }

  @override
  Future<SyncAnswer> carryOut(
    SyncStep step,
    SyncRun<JellyfinMusicSource>? run,
  ) async {
    if (step.act != SyncAct.replace) return super.carryOut(step, run);
    final JellyfinLibrarySync library = _library!;
    _library = null;
    return write(
      run!,
      () => ref.read(musicLibraryRepositoryProvider).upsertCatalog(
        sourceId: provider.sourceId,
        tracks: library.tracks,
        albums: const <Album>[],
        artists: const <Artist>[],
      ),
    );
  }

  @override
  SyncFault faultOf(Object error) => switch (error) {
        JellyfinException(kind: JellyfinErrorKind.notReachable) =>
          SyncFault.unreachable,
        JellyfinException(kind: JellyfinErrorKind.unauthorized) =>
          SyncFault.unauthorized,
        JellyfinException(kind: JellyfinErrorKind.serverError) =>
          SyncFault.serverError,
        JellyfinException() => SyncFault.refused,
        _ => SyncFault.device,
      };

  @override
  JellyfinSyncState? card(
    SyncStep step,
    Object? error, {
    required bool resuming,
  }) {
    switch (step.shows!) {
      case SyncShows.idle:
        return const JellyfinSyncState();
      case SyncShows.connectFirst:
        return JellyfinSyncState.error(l10n.ctrlJellyfinSyncConnectFirst);
      case SyncShows.reading:
      case SyncShows.saving:
        return JellyfinSyncState.syncing(message: l10n.ctrlJellyfinSyncing);
      case SyncShows.synced:
      case SyncShows.upToDate:
        return JellyfinSyncState.success(
          trackCount: step.tracks,
          skippedCount: step.skipped,
          playlistCount: step.playlists ?? 0,
          favoriteCount: step.favorites ?? 0,
          playlistsFailed: step.playlists == null,
          favoritesFailed: step.favorites == null,
          message: _syncedMessage(step),
        );
      case SyncShows.failed:
        if (error is! JellyfinException) {
          return JellyfinSyncState.error(l10n.ctrlJellyfinSyncSaveFailed);
        }
        JellyfinSyncDiagnostics.failure(
          category: error.kind.name,
          action: 'library',
          statusCode: error.statusCode,
          reachable: step.reachable,
          authOk: step.signedIn,
        );
        final (JellyfinSyncFailureReason reason, String message) =
            switch (step.reason) {
          SyncReason.serverUnreachable => (
              JellyfinSyncFailureReason.serverUnreachable,
              l10n.ctrlJellyfinSyncUnreachable,
            ),
          SyncReason.signInRequired => (
              JellyfinSyncFailureReason.signInRequired,
              l10n.ctrlJellyfinSyncSignIn,
            ),
          SyncReason.libraryOnly => (
              JellyfinSyncFailureReason.librarySyncFailed,
              l10n.ctrlJellyfinSyncPartial,
            ),
          SyncReason.retryLater => (
              JellyfinSyncFailureReason.retryLater,
              l10n.ctrlJellyfinSyncRetry,
            ),
          SyncReason.generic => (
              JellyfinSyncFailureReason.generic,
              jellyfinErrorMessage(l10n, error),
            ),
        };
        return JellyfinSyncState.error(message, reason: reason);
    }
  }

  /// What synced, plus a calm note for anything skipped or any part that
  /// couldn't load.
  String _syncedMessage(SyncStep step) {
    final String? synced = syncedParts(step);
    final List<String> lines = <String>[
      if (synced != null) l10n.ctrlJellyfinSynced(synced),
      if (step.skipped > 0)
        synced == null ? l10n.ctrlJellyfinSkippedAll : l10n.ctrlSyncSomeSkipped,
      if (step.playlists == null && step.favorites == null)
        l10n.ctrlSyncBothFailed
      else if (step.playlists == null)
        l10n.ctrlSyncPlaylistsFailed
      else if (step.favorites == null)
        l10n.ctrlSyncFavoritesFailed,
    ];
    return lines.isEmpty ? l10n.ctrlJellyfinSyncEmpty : lines.join(' ');
  }
}

final jellyfinSyncControllerProvider =
    NotifierProvider<JellyfinSyncController, JellyfinSyncState>(
  JellyfinSyncController.new,
);
