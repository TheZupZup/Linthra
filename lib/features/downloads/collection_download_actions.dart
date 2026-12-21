import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/routes.dart';
import '../../core/models/bulk_download_summary.dart';
import '../../core/models/track.dart';
import '../../core/services/bulk_downloader.dart';
import '../../core/services/remote_track_downloader.dart';
import '../../data/repositories/download_repository_provider.dart';
import '../../l10n/app_localizations.dart';
import '../../l10n/l10n_context.dart';
import '../../shared/widgets/confirm_dialog.dart';
import 'bulk_download_controller.dart';
import 'download_messages.dart';

/// A batch this size is worth a second sentence in the confirmation. Well above
/// any ordinary album, and around where a playlist stops being something a user
/// can picture the size of.
const int kLargeBulkDownloadCount = 50;

/// "Download all" for a collection the user is looking at: an album, a
/// playlist, or their Favorites.
///
/// Centralized here so the promise Linthra makes about downloads is made in one
/// place: a bulk download is always **explicit**. It is offered only where the
/// user has a specific album, playlist or their Favorites open, it always asks first with the
/// exact number of songs named, and it starts nothing until they say yes. There
/// is deliberately no "download everything" entry point anywhere, so the whole
/// library can never be pulled down by one stray tap.
///
/// The work itself is not done here: the shared controller runs the batch
/// through the existing download repository, which keeps the Wi-Fi/mobile-data
/// policy, the cache limit, pinned downloads and per-track progress exactly as
/// they are for a single track.
abstract final class CollectionDownloadActions {
  /// Confirms, then downloads every track in [tracks] for offline use.
  ///
  /// Returns whether a batch was started (false when the user cancelled, the
  /// collection is empty, or another batch is already running).
  static Future<bool> downloadAll(
    BuildContext context,
    WidgetRef ref, {
    required String label,
    required List<Track> tracks,
  }) async {
    // Only the songs that actually stream from a server, deduplicated. A
    // playlist can hold the same song twice, and a mixed collection can hold
    // on-device files, whose rows deliberately offer no offline action: sending
    // those to the batch would list them as downloads for bytes already on
    // disk. Filtering here also means the number the user is shown is the
    // number the batch works on.
    final RemoteTrackDownloader downloader =
        ref.read(remoteTrackDownloaderProvider);
    final List<Track> unique = BulkDownloader.uniqueTracks(<Track>[
      for (final Track track in tracks)
        if (downloader.isRemote(track)) track,
    ]);
    if (unique.isEmpty) return false;
    final AppLocalizations l10n = context.l10n;
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    // Only to offer "View" on the started snackbar; a host without a router
    // (a test harness, or a screen shown outside the app shell) simply gets the
    // message without the shortcut rather than an error.
    final GoRouter? router = GoRouter.maybeOf(context);
    final BulkDownloadController controller =
        ref.read(bulkDownloadControllerProvider.notifier);

    if (controller.isRunning) {
      // Replace whatever is showing (usually the running batch's own "started"
      // line) so the answer to the tap the user just made is the one on screen.
      messenger
        ..removeCurrentSnackBar()
        ..showSnackBar(
          SnackBar(content: Text(l10n.downloadsBusy)),
        );
      return false;
    }

    final bool confirmed = await showConfirmDialog(
      context,
      title: l10n.downloadsDownloadAll,
      message: _confirmMessage(l10n, label, unique.length),
      confirmLabel: l10n.downloadsDownload,
      // Nothing is destroyed by downloading, so the safe default focus is the
      // action rather than Cancel.
      destructive: false,
    );
    if (!confirmed) return false;

    // The result replaces this line and nothing else. Whatever else is on
    // screen when the batch ends belongs to something the listener did since
    // (an Undo they have yet to use), and a line still waiting behind it when
    // the batch ends has nothing left to say, so it steps aside on its turn.
    bool startedShown = false;
    bool startedClosed = false;
    bool finished = false;
    late final ScaffoldFeatureController<SnackBar, SnackBarClosedReason>
        started;
    started = messenger.showSnackBar(
      SnackBar(
        // Deliberately without a number: some of the collection may already be
        // offline, so the batch works on fewer songs than the collection holds,
        // and a count here would disagree with the one on the Downloads screen.
        content: Text(l10n.downloadsStarted(label)),
        action: router == null
            ? null
            : SnackBarAction(
                label: l10n.downloadsView,
                onPressed: () => router.push(AppRoutes.downloads),
              ),
        onVisible: () {
          startedShown = true;
          if (finished) started.close();
        },
      ),
    );
    unawaited(started.closed.then((_) => startedClosed = true));

    // A batch that another screen started between the confirmation and here is
    // refused by the controller; say so rather than leaving the "downloading"
    // line up for work that never started.
    BulkDownloadSummary? summary;
    String message;
    try {
      summary = await controller.start(label: label, tracks: unique);
      message = summary == null
          ? l10n.downloadsBusy
          : bulkDownloadMessage(l10n, summary);
    } catch (_) {
      // Individual track failures are already handled inside the batch, so
      // reaching here means the batch itself could not run. Never surface the
      // raw error: it can carry a path or store detail.
      message = l10n.downloadsStartFailed;
    }
    finished = true;
    if (startedShown && !startedClosed) started.close();
    messenger.showSnackBar(SnackBar(content: Text(message)));
    return summary != null;
  }

  static String _confirmMessage(
      AppLocalizations l10n, String label, int count) {
    // "Make available offline" rather than "download all N", because songs you
    // already have offline are skipped: promising N downloads and then working
    // on fewer would read as something having gone wrong.
    final String opening = count == 1
        ? l10n.downloadsConfirmOne(label)
        : l10n.downloadsConfirmMany(count, label);
    final String size =
        count >= kLargeBulkDownloadCount ? l10n.downloadsConfirmLarge : '';
    return '$opening${l10n.downloadsConfirmPolicy}$size';
  }
}
