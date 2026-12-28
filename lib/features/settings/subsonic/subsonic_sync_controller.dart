import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/models/playlist.dart';
import '../../../core/native/api/library_sync.dart';
import '../../../core/repositories/account_record_store.dart';
import '../../../core/sources/music_provider.dart';
import '../../../core/sources/subsonic/subsonic_account_fingerprint.dart';
import '../../../core/sources/subsonic/subsonic_catalog_walk.dart';
import '../../../core/sources/subsonic/subsonic_exception.dart';
import '../../../core/sources/subsonic/subsonic_music_source.dart';
import '../../../data/repositories/subsonic_auto_sync_store_provider.dart';
import '../../../data/repositories/subsonic_sync_pending_store_provider.dart';
import '../source/account_sync_controller.dart';
import '../source/connection_messages.dart';
import '../source/remote_sync_controller.dart';
import 'subsonic_settings_controller.dart';
import 'subsonic_sync_state.dart';

/// Drives the "Sync Navidrome library" action (see [RemoteSyncController]).
///
/// A Navidrome library of ~80k tracks takes thousands of requests to read,
/// long enough for Android to freeze or kill the app partway. So each batch is
/// saved as soon as it arrives, nothing is deleted up front, and a sync that
/// was cut off is on record (`SubsonicSyncPendingStore`) for
/// [resumeIncompleteSync] to run again. Songs the walk did not see go only
/// after a walk that is provably complete ([SubsonicCatalogWalk.isComplete]).
class SubsonicSyncController
    extends AccountSyncController<SubsonicSyncState, SubsonicMusicSource> {
  SubsonicSyncController()
      : super(
          SyncProvider.subsonic,
          MusicProviders.subsonic,
          PlaylistSource.subsonic,
        );

  /// Tracks per batch. Each batch costs a transaction plus a pass over the
  /// whole "recently added" record (the Recording repository loads and saves
  /// it per write), so small batches make a big library's sync quadratic: at
  /// 80k tracks, 500-track batches measured ~20 s of bookkeeping against
  /// ~7 s at 2000. On a slow connection the walk hands over what it has every
  /// ten seconds instead.
  static const int syncBatchSize = 2000;

  /// Counts the sign-outs. Signing out takes the songs out of the library, so
  /// a walk started before one must stop even when the same account is back:
  /// the songs it had already saved are gone.
  int _signOuts = 0;

  @override
  SubsonicSyncState build() => const SubsonicSyncState();

  @override
  SubsonicMusicSource? connected() => ref.read(subsonicMusicSourceProvider);

  @override
  SyncLive liveOf(SubsonicMusicSource source) => SyncLive(
        account: subsonicAccountFingerprint(source.session),
        visit: _signOuts,
      );

  @override
  AccountRecordStore get autoSynced => ref.read(subsonicAutoSyncStoreProvider);

  /// None of the songs can play signed out. A Subsonic id only means something
  /// on its own server, so even a downloaded copy is set aside until that
  /// server is connected again (see `OfflineCopyOrigins`); the file stays on
  /// this device and comes back with the server.
  @override
  Future<void> leaveLibrary(String? account) {
    _signOuts++;
    return super.leaveLibrary(account);
  }

  /// Re-runs a sync that started for the signed-in account but never finished:
  /// the app was frozen, backgrounded or killed partway, or the server dropped
  /// out. Called on launch and on every resume; a no-op unless such a sync is
  /// on record for *this* account and the server answers. Never throws.
  Future<void> resumeIncompleteSync() =>
      run(why: SyncWhy.back, lane: SyncLane.resume);

  @override
  Future<void> askServer(SubsonicMusicSource source) =>
      source.verifyReachable();

  @override
  Future<SyncAnswer> fetch(SyncRun<SubsonicMusicSource> run) async {
    final SubsonicCatalogWalk walk = await run.source.walkTracks(
      batchSize: syncBatchSize,
      traffic: run.traffic,
      retryDelays: ref.read(subsonicSyncRetryDelaysProvider),
      onBatch: (batch) => saveBatch(run, batch),
    );
    return SyncAnswer(
      leftOut: walk.stopped,
      count: run.seen.length,
      unreadAlbums: walk.failedAlbumCount,
      complete: walk.isComplete,
      worthResuming: walk.worthResuming,
    );
  }

  @override
  Future<SyncAnswer> carryOut(
    SyncStep step,
    SyncRun<SubsonicMusicSource>? run,
  ) async {
    final AccountRecordStore pending =
        ref.read(subsonicSyncPendingStoreProvider);
    switch (step.act) {
      case SyncAct.markPending:
        await pending.write(run!.live.account);
      case SyncAct.clearPending:
        await quietly(pending.clear);
      case SyncAct.readPending:
        return SyncAnswer(text: await pending.read());
      default:
        return super.carryOut(step, run);
    }
    return const SyncAnswer();
  }

  @override
  SyncFault faultOf(Object error) => switch (error) {
        SubsonicException(kind: SubsonicErrorKind.notReachable) =>
          SyncFault.unreachable,
        SubsonicException(kind: SubsonicErrorKind.unauthorized) =>
          SyncFault.unauthorized,
        SubsonicException(kind: SubsonicErrorKind.serverError) =>
          SyncFault.serverError,
        SubsonicException(kind: SubsonicErrorKind.unexpected) =>
          SyncFault.unexpected,
        SubsonicException() => SyncFault.refused,
        _ => SyncFault.device,
      };

  @override
  SubsonicSyncState? card(
    SyncStep step,
    Object? error, {
    required bool resuming,
  }) {
    switch (step.shows!) {
      case SyncShows.idle:
        return const SubsonicSyncState();
      case SyncShows.connectFirst:
        return SubsonicSyncState.error(l10n.ctrlSubsonicSyncConnectFirst);
      case SyncShows.reading:
      case SyncShows.saving:
        return SubsonicSyncState.syncing(
          savedTrackCount: step.tracks,
          message: l10n.ctrlSubsonicSyncing,
        );
      case SyncShows.synced:
      case SyncShows.upToDate:
        return SubsonicSyncState.success(
          trackCount: step.tracks,
          complete: step.complete,
          unreadAlbumCount: step.unreadAlbums,
          playlistCount: step.playlists ?? 0,
          favoriteCount: step.favorites ?? 0,
          playlistsFailed: step.playlists == null,
          favoritesFailed: step.favorites == null,
          message: _syncedMessage(step),
        );
      case SyncShows.failed:
        // What the last sync said (how much it saved, say) says more than
        // the server not answering this time.
        if (resuming && state.isError) return null;
        final String message = error is SubsonicException
            ? _friendlyMessage(error)
            : l10n.ctrlSubsonicSyncSaveFailed;
        return SubsonicSyncState.error(
          step.tracks == 0
              ? message
              : step.retried
                  ? l10n.ctrlSubsonicSavedRetry(message, step.tracks)
                  : l10n.ctrlSubsonicSavedKept(message, step.tracks),
          errorKind: error is SubsonicException
              ? error.kind.name
              : SubsonicSyncState.unexpectedErrorKind,
          savedTrackCount: step.tracks,
        );
    }
  }

  /// What synced, plus a calm note for any part that couldn't load, so a
  /// partial outcome reads clearly rather than as a scary failure.
  String _syncedMessage(SyncStep step) {
    final String? synced = syncedParts(step);
    final String? failures = joinParts(<String>[
      if (step.playlists == null) l10n.ctrlSubsonicPlaylistsPart,
      if (step.favorites == null) l10n.ctrlSubsonicFavoritesPart,
    ]);
    return <String>[
      if (synced != null)
        l10n.ctrlSubsonicSynced(synced)
      else
        l10n.ctrlSubsonicSyncEmpty,
      if (step.unreadAlbums > 0)
        l10n.ctrlSubsonicUnreadAlbums(step.unreadAlbums)
      else if (!step.complete)
        l10n.ctrlSubsonicIncomplete,
      if (failures != null) l10n.ctrlSubsonicSomeFailed(failures),
    ].join(' ');
  }

  /// Turns a typed Subsonic failure into a friendly, actionable line. Branches
  /// on [SubsonicErrorKind] rather than message text. The kinds not named here
  /// already carry specific wording (which scheme to use, the certificate
  /// hint, …).
  String _friendlyMessage(SubsonicException error) => switch (error.kind) {
        SubsonicErrorKind.notReachable => l10n.ctrlSubsonicSyncUnreachable,
        SubsonicErrorKind.unauthorized => l10n.ctrlSubsonicSyncRejected,
        SubsonicErrorKind.notSubsonic => l10n.ctrlSubsonicSyncNotSubsonic,
        SubsonicErrorKind.serverError => l10n.ctrlSubsonicServerError,
        _ => subsonicErrorMessage(l10n, error),
      };
}

final subsonicSyncControllerProvider =
    NotifierProvider<SubsonicSyncController, SubsonicSyncState>(
  SubsonicSyncController.new,
);

/// The waits between attempts when a sync request fails transiently. Its own
/// provider so tests can run the retry path without real delays.
final subsonicSyncRetryDelaysProvider = Provider<List<Duration>>(
  (ref) => SubsonicMusicSource.defaultRetryDelays,
);
