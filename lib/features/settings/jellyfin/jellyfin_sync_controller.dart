import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/models/playlist.dart';
import '../../../core/models/track.dart';
import '../../../core/native/api/library_sync.dart';
import '../../../core/repositories/account_record_store.dart';
import '../../../core/repositories/download_store.dart';
import '../../../core/services/sync_traffic.dart';
import '../../../core/sources/jellyfin/jellyfin_account_fingerprint.dart';
import '../../../core/sources/jellyfin/jellyfin_exception.dart';
import '../../../core/sources/jellyfin/jellyfin_music_source.dart';
import '../../../core/sources/jellyfin/jellyfin_sync_diagnostics.dart';
import '../../../core/sources/library_reading.dart';
import '../../../core/sources/music_provider.dart';
import '../../../data/repositories/download_repository_provider.dart';
import '../../../data/repositories/jellyfin_auto_sync_store_provider.dart';
import '../source/account_sync_controller.dart';
import '../source/connection_messages.dart';
import '../source/remote_sync_controller.dart';
import 'jellyfin_settings_controller.dart';
import 'jellyfin_sync_state.dart';

/// Drives the "Sync Jellyfin library" action (see [RemoteSyncController]).
///
/// Entries too broken to read are skipped, and an empty answer never wipes a
/// library. Jellyfin says what was saved since a given time, so a library read
/// before only has its changes read.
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

  @override
  Future<LibraryMark?> look(
    JellyfinMusicSource source,
    SyncTraffic traffic,
    String? since,
  ) =>
      source.libraryMark(traffic, since: since);

  @override
  Future<SyncAnswer> fetch(
    SyncRun<JellyfinMusicSource> run,
    LibraryReading reading,
  ) async {
    final LibraryRead read = await run.source.readLibrary(reading);
    return SyncAnswer(
      count: run.seen.length,
      total: run.ever.length,
      skipped: read.skipped,
      complete: !read.capped,
      moved: read.moved,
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
        return JellyfinSyncState.syncing(message: l10n.ctrlJellyfinSyncing);
      case SyncShows.synced:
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
          return JellyfinSyncState.error(
            withSaved(l10n.ctrlJellyfinSyncSaveFailed, step),
          );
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
        return JellyfinSyncState.error(
          withSaved(message, step),
          reason: reason,
        );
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
