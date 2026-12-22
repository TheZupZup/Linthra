import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/dimens.dart';
import '../../core/models/track.dart';
import '../../data/repositories/download_repository_provider.dart';
import '../../l10n/l10n_context.dart';
import '../../shared/widgets/empty_state.dart';
import '../../shared/widgets/loading_indicator.dart';
import '../downloads/collection_download_actions.dart';
import '../library/widgets/alphabet_track_list.dart';
import 'favorites_controller.dart';

/// The Favorites library view: every track the user has liked, local or
/// Jellyfin. Reads entirely from [favoriteTracksProvider] and reuses the same
/// [AlphabetTrackList]/`TrackTile` rows as the main library, so tapping a
/// favourite plays it and queues the rest behind it - unchanged from the
/// library. Shows an honest empty state when nothing is favourited yet.
///
/// The app bar offers "Download all" through the same
/// [CollectionDownloadActions] an album or playlist uses, so the favourites
/// are confirmed with their count and fetched under the same Wi-Fi and cache
/// rules. It is offered only when a favourite streams from a server: on-device
/// files are already on disk.
class FavoritesScreen extends ConsumerWidget {
  const FavoritesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final favorites = ref.watch(favoriteTracksProvider);
    final List<Track> tracks = favorites.valueOrNull ?? const <Track>[];
    final bool canDownloadAll =
        tracks.any(ref.watch(remoteTrackDownloaderProvider).isRemote);
    return Scaffold(
      appBar: AppBar(
        title: Text(context.l10n.favoritesTitle),
        actions: <Widget>[
          if (canDownloadAll)
            IconButton(
              icon: const Icon(Icons.download_outlined),
              tooltip: context.l10n.libraryDownloadAll,
              onPressed: () => CollectionDownloadActions.downloadAll(
                context,
                ref,
                label: context.l10n.favoritesTitle,
                tracks: tracks,
              ),
            ),
        ],
      ),
      body: favorites.when(
        // Recomputed whenever a heart or the library changes: keep the list on
        // screen until the new one is ready, rather than blanking it and
        // bringing it back at the top.
        skipLoadingOnReload: true,
        loading: () => LoadingIndicator(label: context.l10n.favoritesLoading),
        error: (_, __) => const _FavoritesError(),
        data: (tracks) => tracks.isEmpty
            ? EmptyState(
                icon: Icons.favorite_border,
                title: context.l10n.favoritesNone,
                message: context.l10n.favoritesNoneHint,
              )
            : AlphabetTrackList(tracks: tracks),
      ),
    );
  }
}

class _FavoritesError extends StatelessWidget {
  const _FavoritesError();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.error_outline, size: 48, color: theme.colorScheme.error),
            const SizedBox(height: AppSpacing.md),
            Text(
              context.l10n.favoritesLoadFailed,
              style: theme.textTheme.titleMedium,
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }
}
