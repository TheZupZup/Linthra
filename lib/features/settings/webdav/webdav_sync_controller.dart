import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/models/playback_source.dart';
import '../../../core/models/playback_state.dart';
import '../../../core/native/api/library_sync.dart';
import '../../../core/native/api/webdav.dart';
import '../../../core/native/linthra_bridge.dart';
import '../../../core/repositories/account_record_store.dart';
import '../../../core/services/local_network/local_network_access.dart';
import '../../../core/sources/music_provider.dart';
import '../../../core/sources/webdav/webdav_client.dart';
import '../../../core/sources/webdav/webdav_exception.dart';
import '../../../core/sources/webdav/webdav_music_source.dart';
import '../../../core/sources/webdav/webdav_track_mapper.dart';
import '../../../data/repositories/webdav_scan_records.dart';
import '../../player/player_providers.dart';
import '../source/account_sync_controller.dart';
import '../source/connection_messages.dart';
import '../source/remote_sync_controller.dart';
import 'webdav_settings_controller.dart';
import 'webdav_sync_state.dart';

/// Finds the songs on the connected WebDAV server and keeps the library in
/// step with them (see [RemoteSyncController]).
///
/// The scan is the Rust core's (native/linthra_core/src/webdav/scan.rs). It
/// gives the songs in batches, and keeps its place on this device, so a sync
/// that was cut off goes on where it stopped.
class WebDavSyncController
    extends AccountSyncController<WebDavSyncState, WebDavMusicSource> {
  WebDavSyncController()
      : super(SyncProvider.webdav, MusicProviders.webdav, null);

  /// Moves on a sign-out and when another folder is chosen. A sync that
  /// started before must stop: its songs are no longer the ones wanted.
  int _visit = 0;

  WebDavScan? _scan;

  /// How many songs still go by their file's name, once all are found.
  int _untagged = 0;

  /// Done when what the last account's scans found is off this device.
  Future<void>? _forgetting;

  @override
  WebDavSyncState build() => const WebDavSyncState();

  @override
  WebDavMusicSource? connected() => ref.read(webDavMusicSourceProvider);

  @override
  SyncLive liveOf(WebDavMusicSource source) => SyncLive(
        account: webDavAccountFingerprint(source.session),
        visit: _visit,
      );

  @override
  AccountRecordStore get autoSynced => ref.read(webDavAutoSyncStoreProvider);

  AccountRecordStore get _pending => ref.read(webDavSyncPendingStoreProvider);

  /// Syncs the folder just chosen, in place of a sync of the one before.
  Future<void> folderChosen() async {
    _abandon();
    final WebDavMusicSource? source = connected();
    if (source == null) return;
    await run(why: SyncWhy.asked, record: liveOf(source).account);
  }

  /// Takes the songs out of the library, and forgets what the scans found.
  @override
  Future<void> leaveLibrary(String? account) async {
    _abandon();
    await super.leaveLibrary(account);
    await quietly(_pending.clear);
    // The sign-out doesn't wait for it, the next scan does.
    _forgetting = quietly(() async {
      await LinthraBridgeLoader.ensureReady();
      await webdavForget(indexFile: await ref.read(webDavIndexFileProvider)());
    });
  }

  void _abandon() {
    _visit++;
    _scan?.stop();
  }

  /// Goes on with a sync that was cut off, if there is one for this account
  /// and the server answers. Never throws.
  Future<void> resumeIncompleteSync() =>
      run(why: SyncWhy.back, lane: SyncLane.resume);

  @override
  Future<void> askServer(WebDavMusicSource source) => source.verifyReachable();

  @override
  Future<SyncAnswer> fetch(SyncRun<WebDavMusicSource> run) async {
    await _forgetting;
    final WebDavScan scan = await run.source.scan(
      indexFile: await ref.read(webDavIndexFileProvider)(),
    );
    _scan = scan;
    _untagged = 0;
    final StreamSubscription<PlaybackState>? following = _makeRoom(scan);
    try {
      while (isLive(run.live)) {
        final WebdavBatch batch = await scan.next();
        if (batch.stopped) break;
        _untagged = batch.foldersWaiting == 0 ? batch.songsUntagged : 0;
        if (batch.songs.isNotEmpty &&
            !await saveBatch(
              run,
              batch.songs.map(WebDavTrackMapper.fromSong).toList(),
            )) {
          break;
        }
        if (batch.finished) {
          return SyncAnswer(
            count: run.seen.length,
            unreadAlbums: batch.foldersUnread,
            complete: batch.foldersUnread == 0,
          );
        }
      }
      return const SyncAnswer(leftOut: true);
    } finally {
      scan.stop();
      if (identical(_scan, scan)) _scan = null;
      unawaited(following?.cancel());
    }
  }

  /// Lets a song that streams go before [scan]. With no player built yet,
  /// nothing plays.
  StreamSubscription<PlaybackState>? _makeRoom(WebDavScan scan) {
    if (!ref.exists(playbackControllerProvider)) return null;
    void tell(PlaybackState state) {
      final bool playing = state.status == PlaybackStatus.playing;
      final bool waits = state.isBusy && state.playWhenReady;
      scan.playback(
        streaming: (playing || waits) &&
            (state.source ?? PlaybackSource.streamingDirect) ==
                PlaybackSource.streamingDirect,
        waitsForSound: waits,
      );
    }

    final controller = ref.read(playbackControllerProvider);
    tell(controller.state);
    return controller.stateStream.listen(tell);
  }

  @override
  Future<SyncAnswer> carryOut(
    SyncStep step,
    SyncRun<WebDavMusicSource>? run,
  ) async {
    switch (step.act) {
      case SyncAct.markPending:
        await _pending.write(run!.live.account);
      case SyncAct.clearPending:
        await quietly(_pending.clear);
      case SyncAct.readPending:
        return SyncAnswer(text: await _pending.read());
      default:
        return super.carryOut(step, run);
    }
    return const SyncAnswer();
  }

  @override
  SyncFault faultOf(Object error) => switch (error) {
        WebDavException(needsSignIn: true) => SyncFault.unauthorized,
        WebDavException(:final WebdavProblem problem) => switch (problem) {
            WebdavProblem.unreachable ||
            WebdavProblem.timedOut =>
              SyncFault.unreachable,
            WebdavProblem.serverError => SyncFault.serverError,
            WebdavProblem.badAnswer ||
            WebdavProblem.internal =>
              SyncFault.unexpected,
            _ => SyncFault.refused,
          },
        LocalNetworkBlockedException() => SyncFault.refused,
        _ => SyncFault.device,
      };

  @override
  WebDavSyncState? card(
    SyncStep step,
    Object? error, {
    required bool resuming,
  }) {
    switch (step.shows!) {
      case SyncShows.idle:
        return const WebDavSyncState();
      case SyncShows.connectFirst:
        return WebDavSyncState(
          status: WebDavSyncStatus.error,
          message: l10n.ctrlWebDavSyncConnectFirst,
        );
      case SyncShows.reading:
      case SyncShows.saving:
        return WebDavSyncState(
          status: WebDavSyncStatus.syncing,
          trackCount: step.tracks,
          message: _untagged == 0
              ? l10n.ctrlWebDavSyncing(step.tracks)
              : l10n.ctrlWebDavReadingTags(_untagged),
        );
      case SyncShows.synced:
      case SyncShows.upToDate:
        final String synced = step.tracks == 0
            ? l10n.ctrlWebDavSyncEmpty
            : l10n.ctrlSubsonicSynced(l10n.ctrlSyncTracks(step.tracks));
        return WebDavSyncState(
          status: step.complete
              ? WebDavSyncStatus.synced
              : WebDavSyncStatus.incomplete,
          trackCount: step.tracks,
          unreadFolders: step.unreadAlbums,
          message: step.complete
              ? synced
              : '$synced ${l10n.ctrlWebDavUnreadFolders(step.unreadAlbums)}',
        );
      case SyncShows.failed:
        // What the last sync said says more than the server not answering
        // this time.
        if (resuming && state.isError) return null;
        final String message = switch (error) {
          WebDavException() ||
          LocalNetworkBlockedException() =>
            webDavErrorMessage(l10n, error!),
          _ => l10n.ctrlSubsonicSyncSaveFailed,
        };
        return WebDavSyncState(
          status: WebDavSyncStatus.error,
          trackCount: step.tracks,
          errorKind: error == null ? null : webDavErrorKind(error),
          message: step.tracks == 0
              ? message
              : step.retried
                  ? l10n.ctrlSubsonicSavedRetry(message, step.tracks)
                  : l10n.ctrlSubsonicSavedKept(message, step.tracks),
        );
    }
  }
}

final webDavSyncControllerProvider =
    NotifierProvider<WebDavSyncController, WebDavSyncState>(
  WebDavSyncController.new,
);
