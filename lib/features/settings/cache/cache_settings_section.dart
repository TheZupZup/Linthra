import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/dimens.dart';
import '../../../core/models/cache_size.dart';
import '../../../core/services/offline_cache_manager.dart';
import '../../../data/repositories/download_repository_provider.dart';
import '../../../l10n/l10n_context.dart';
import '../../../shared/widgets/settings_card_title.dart';
import '../../downloads/bulk_download_controller.dart';
import '../../downloads/download_providers.dart';
import '../../playlists/kept_playlists.dart';

/// The offline-cache card on the Settings screen.
///
/// Shows how much app-managed space is in use against the user's limit, and
/// exposes the two controls: change the limit, and clear the cache. The widget
/// never deletes files or computes eviction itself - every action is forwarded
/// to the [OfflineCacheManager] / preferences, which own that policy.
class CacheSettingsSection extends ConsumerWidget {
  const CacheSettingsSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ThemeData theme = Theme.of(context);
    final int maxBytes =
        ref.watch(maxCacheBytesControllerProvider).valueOrNull ??
            CacheSize.defaultLimit;
    final CacheSnapshot snapshot =
        ref.watch(cacheSnapshotProvider).valueOrNull ?? CacheSnapshot.empty;

    final int used = snapshot.usedBytes;
    final int available = used >= maxBytes ? 0 : maxBytes - used;
    final double fraction =
        maxBytes <= 0 ? 0 : (used / maxBytes).clamp(0.0, 1.0);

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SettingsCardTitle(
                icon: Icons.sd_storage_outlined,
                title: context.l10n.settingsCacheTitle),
            const SizedBox(height: AppSpacing.xs),
            Text(
              context.l10n.settingsCacheIntro,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            ClipRRect(
              borderRadius: BorderRadius.circular(AppRadii.pill),
              child: LinearProgressIndicator(
                value: fraction,
                minHeight: 8,
                backgroundColor: theme.colorScheme.surfaceContainerHighest,
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  '${CacheSize.formatBytes(used)} of '
                  '${CacheSize.formatBytes(maxBytes)} used',
                  style: theme.textTheme.bodyMedium,
                ),
                Text(
                  '${CacheSize.formatBytes(available)} free',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.md),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => _changeLimit(context, ref, maxBytes),
                    icon: const Icon(Icons.tune_outlined),
                    label: Text(context.l10n.settingsCacheChangeLimit),
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: OutlinedButton.icon(
                    // Copies kept for another Plex server take room without
                    // being listed, so room in use counts too.
                    onPressed:
                        snapshot.entries.isEmpty && snapshot.usedBytes == 0
                            ? null
                            : () => _clearCache(context, ref),
                    icon: const Icon(Icons.delete_sweep_outlined),
                    label: Text(context.l10n.settingsCacheFreeUp),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _changeLimit(
    BuildContext context,
    WidgetRef ref,
    int currentBytes,
  ) async {
    final int? chosen = await showDialog<int>(
      context: context,
      builder: (_) => _CacheLimitDialog(currentBytes: currentBytes),
    );
    if (chosen != null) {
      await ref.read(maxCacheBytesControllerProvider.notifier).setLimit(chosen);
    }
  }

  Future<void> _clearCache(BuildContext context, WidgetRef ref) async {
    final _ClearChoice? choice = await showDialog<_ClearChoice>(
      context: context,
      builder: (_) => const _ClearCacheDialog(),
    );
    if (choice == null) return;
    // A "Download all" still running would otherwise go on refilling what
    // this frees.
    ref.read(bulkDownloadControllerProvider.notifier).stopForClear();
    final manager = ref.read(offlineCacheManagerProvider);
    switch (choice) {
      case _ClearChoice.unpinned:
        await manager.clearUnpinned();
      case _ClearChoice.all:
        await ref.read(keptPlaylistsProvider.notifier).releaseAll();
        await manager.clearAll();
    }
  }
}

/// The "Change limit" dialog: one of the named presets. A limit saved before
/// the custom field went away still applies; the dialog just has no row for it
/// until a preset is picked.
class _CacheLimitDialog extends StatefulWidget {
  const _CacheLimitDialog({required this.currentBytes});

  final int currentBytes;

  @override
  State<_CacheLimitDialog> createState() => _CacheLimitDialogState();
}

class _CacheLimitDialogState extends State<_CacheLimitDialog> {
  late int? _selected =
      CacheSize.isPreset(widget.currentBytes) ? widget.currentBytes : null;

  @override
  Widget build(BuildContext context) {
    final int? selected = _selected;
    return AlertDialog(
      title: Text(context.l10n.settingsCacheMax),
      content: SingleChildScrollView(
        child: RadioGroup<int>(
          groupValue: selected,
          onChanged: (int? value) => setState(() => _selected = value),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final int preset in CacheSize.presets)
                RadioListTile<int>(
                  contentPadding: EdgeInsets.zero,
                  title: Text(CacheSize.formatBytes(preset)),
                  value: preset,
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(context.l10n.commonCancel),
        ),
        FilledButton(
          onPressed: selected == null
              ? null
              : () => Navigator.of(context).pop(selected),
          child: Text(context.l10n.settingsSave),
        ),
      ],
    );
  }
}

enum _ClearChoice { unpinned, all }

/// The "Clear cache" dialog: free unpinned downloads, or everything.
class _ClearCacheDialog extends StatelessWidget {
  const _ClearCacheDialog();

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(context.l10n.settingsCacheFreeUp),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.cleaning_services_outlined),
            title: Text(context.l10n.settingsCacheClear),
            subtitle: Text(
              context.l10n.settingsCacheClearHint,
            ),
            onTap: () => Navigator.of(context).pop(_ClearChoice.unpinned),
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.delete_forever_outlined),
            title: Text(context.l10n.settingsCacheClearAll),
            subtitle: Text(
              context.l10n.settingsCacheClearAllHint,
            ),
            onTap: () => Navigator.of(context).pop(_ClearChoice.all),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(context.l10n.commonCancel),
        ),
      ],
    );
  }
}
