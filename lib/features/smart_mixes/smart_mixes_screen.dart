import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/routes.dart';
import '../../core/native/api/smart_mixes.dart';
import '../../l10n/l10n_context.dart';
import '../../shared/widgets/empty_state.dart';
import '../../shared/widgets/loading_indicator.dart';
import 'smart_mix_labels.dart';
import 'smart_mix_providers.dart';

/// The "Smart mixes" section: automatic, Made-by-Linthra collections built from
/// on-device signals (library timestamps, play history, favourites, the offline
/// cache, the catalog). Each row opens the mix's tracks with Play / Shuffle.
class SmartMixesScreen extends ConsumerWidget {
  const SmartMixesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AsyncValue<List<SmartMixSummary>> mixes =
        ref.watch(smartMixesProvider);
    return Scaffold(
      appBar: AppBar(title: Text(context.l10n.mixesTitle)),
      body: mixes.when(
        // Recomputed on every play, heart, download and library change: keep
        // the mixes on screen until the new counts are ready.
        skipLoadingOnReload: true,
        loading: () => LoadingIndicator(label: context.l10n.mixesLoading),
        error: (_, __) => EmptyState(
          icon: Icons.error_outline,
          title: context.l10n.mixesBuildFailed,
          message: context.l10n.commonTryAgainInAMoment,
        ),
        data: (List<SmartMixSummary> items) => ListView.builder(
          padding: const EdgeInsets.only(bottom: 88),
          itemCount: items.length,
          itemBuilder: (context, index) => _SmartMixTile(summary: items[index]),
        ),
      ),
    );
  }
}

class _SmartMixTile extends StatelessWidget {
  const _SmartMixTile({required this.summary});

  final SmartMixSummary summary;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final Color accent = theme.colorScheme.primary;
    final int count = summary.trackCount;
    return ListTile(
      leading: CircleAvatar(
        backgroundColor: accent.withValues(alpha: 0.12),
        child: Icon(iconFor(summary.kind), color: accent),
      ),
      title: Text(
        smartMixTitle(context.l10n, summary.kind),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Text(
        '${smartMixDescription(context.l10n, summary.kind)} · '
        '${context.l10n.playlistSongCount(count)}',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: const Icon(Icons.chevron_right),
      onTap: () => context.push(AppRoutes.smartMixPath(summary.kind.name)),
    );
  }

  /// The glyph for each mix.
  static IconData iconFor(MixKind kind) {
    switch (kind) {
      case MixKind.recentlyAdded:
        return Icons.library_add_outlined;
      case MixKind.recentlyPlayed:
        return Icons.history;
      case MixKind.mostPlayed:
        return Icons.trending_up;
      case MixKind.favorites:
        return Icons.favorite;
      case MixKind.downloaded:
        return Icons.download_done;
      case MixKind.random:
        return Icons.shuffle;
      case MixKind.neverPlayed:
        return Icons.auto_awesome;
    }
  }
}
