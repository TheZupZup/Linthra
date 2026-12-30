import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models/track.dart';
import '../../data/repositories/music_library_repository_provider.dart';
import '../../l10n/app_localizations.dart';
import '../../l10n/l10n_context.dart';
import '../../shared/widgets/confirm_dialog.dart';
import '../player/player_providers.dart';
import '../playlists/kept_playlists.dart';
import '../playlists/playlist_providers.dart';
import 'library_controller.dart';
import 'unified_library_providers.dart';

/// The shared, safe song remove/delete actions used by the Library and playlist
/// screens. Centralized so the confirmation wording, the currently-playing
/// guard, and the success/failure summaries stay identical everywhere.
///
/// The two enabled actions are the safe, reversible ones the spec prefers:
///  - "Remove from Linthra library" - forgets the catalog rows only; the
///    original file / server item is untouched (a re-scan can bring it back).
///  - "Remove offline copy" - deletes only Linthra's app-managed cached file;
///    the source remains streamable.
///
/// Deleting the real device file or the server item is intentionally not wired
/// here (see the provider capability model and docs/features/playlists-and-delete.md).
abstract final class SongActions {
  /// Confirms (count-aware) and removes [tracks] from Linthra's library index,
  /// then refreshes the views. Returns whether the removal ran (false on
  /// cancel). Never deletes a file or a server item.
  static Future<bool> removeFromLibrary(
    BuildContext context,
    WidgetRef ref,
    List<Track> tracks, {
    String? playlistId,
    bool expandLogicalSources = false,
  }) async {
    final AppLocalizations l10n = context.l10n;
    if (tracks.isEmpty) return false;
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    // Everything the removal needs is taken before the dialog, not read
    // through [ref] after it. The list can rebuild the row that asked while
    // the confirmation is up (a sync or a live-update rescan reloads the
    // library, a shorter window), and reading through that row's ref then
    // throws: the removal the listener confirmed would never happen. The
    // copies to forget are worked out now as well, while the library that
    // showed the row is loaded: a reload still running has none to offer.
    final List<String> uris = _removalIds(ref, tracks, expandLogicalSources);
    final ProviderContainer container =
        ProviderScope.containerOf(context, listen: false);
    final bool confirmed = await showConfirmDialog(
      context,
      title: l10n.libraryRemoveFromLinthra,
      message: tracks.length == 1
          ? l10n.libraryRemoveOneQuestion(tracks.first.title)
          : l10n.libraryRemoveManyQuestion(tracks.length),
      confirmLabel: l10n.commonRemove,
    );
    if (!confirmed) return false;

    await container.read(musicLibraryRepositoryProvider).removeTracks(uris);
    // Refresh the library view; if we're inside a playlist, re-resolve its
    // tracks so a now-removed item is reflected.
    await container.read(libraryControllerProvider.notifier).refresh();
    if (playlistId != null) {
      container.invalidate(playlistTracksProvider(playlistId));
    }

    messenger.showSnackBar(
      SnackBar(
        content: Text(
          tracks.length == 1
              ? l10n.libraryRemovedOne(tracks.first.title)
              : l10n.libraryRemovedMany(tracks.length),
        ),
      ),
    );
    return true;
  }

  /// Confirms (count-aware) and removes app-managed offline copies for [tracks].
  /// The currently-playing track is skipped (its cached file must not be deleted
  /// out from under playback) and reported in the summary. Returns whether the
  /// action ran (false on cancel).
  static Future<bool> removeOfflineCopies(
    BuildContext context,
    WidgetRef ref,
    List<Track> tracks,
  ) async {
    final AppLocalizations l10n = context.l10n;
    if (tracks.isEmpty) return false;
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    // Taken before the dialog, for the same reason as in [removeFromLibrary].
    // What is playing is still asked after it, below: the file to keep is the
    // one playing when the listener confirms.
    final playback = ref.read(playbackControllerProvider);
    final KeptPlaylistsController keeper =
        ref.read(keptPlaylistsProvider.notifier);
    final bool confirmed = await showConfirmDialog(
      context,
      title: context.l10n.libraryRemoveOfflineCopy,
      message: tracks.length == 1
          ? context.l10n.libraryRemoveOfflineOneQuestion(tracks.first.title)
          : context.l10n.libraryRemoveOfflineManyQuestion(tracks.length),
      confirmLabel: context.l10n.commonRemove,
    );
    if (!confirmed) return false;

    final String? playingUri = playback.state.currentTrack?.uri;
    int removed = 0;
    int failed = 0;
    int skipped = 0;
    for (final Track track in tracks) {
      // Never delete the cached file backing what's playing right now. Compare
      // by uri so a same-id copy from another provider isn't wrongly skipped.
      if (track.uri == playingUri) {
        skipped++;
        continue;
      }
      try {
        await keeper.removeByHand(track);
        removed++;
      } catch (_) {
        failed++;
      }
    }

    messenger.showSnackBar(
      SnackBar(content: Text(_offlineSummary(l10n, removed, failed, skipped))),
    );
    return true;
  }

  /// The track uris to forget for [tracks] (the catalog is keyed by [Track.uri]).
  /// When [expandLogicalSources] is set (library/album/artist surfaces, where
  /// each row is a logical track), a row's uri is expanded to every provider
  /// copy's uri via [logicalSourceIdsProvider] so removing the row can't leave a
  /// hidden duplicate behind. Elsewhere (a playlist's specific tracks) the uris
  /// are taken verbatim.
  static List<String> _removalIds(
    WidgetRef ref,
    List<Track> tracks,
    bool expandLogicalSources,
  ) {
    if (!expandLogicalSources) {
      return <String>[for (final Track track in tracks) track.uri];
    }
    final Map<String, List<String>> bySource =
        ref.read(logicalSourceIdsProvider);
    final List<String> uris = <String>[];
    for (final Track track in tracks) {
      uris.addAll(bySource[track.uri] ?? <String>[track.uri]);
    }
    return uris;
  }

  static String _offlineSummary(
    AppLocalizations l10n,
    int removed,
    int failed,
    int skipped,
  ) {
    final StringBuffer buffer = StringBuffer()
      ..write(
        l10n.libraryRemovedOffline(removed),
      );
    if (failed > 0) buffer.write(l10n.libraryRemovedOfflineFailed(failed));
    if (skipped > 0) buffer.write(l10n.libraryRemovedOfflineSkipped(skipped));
    return buffer.toString();
  }
}
