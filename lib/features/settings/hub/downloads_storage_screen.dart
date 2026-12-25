import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../../app/dimens.dart';
import '../../../app/routes.dart';
import '../../../l10n/l10n_context.dart';
import '../cache/cache_settings_section.dart';
import '../network/network_settings_section.dart';
import '../precache/precache_settings_section.dart';
import 'settings_detail_scaffold.dart';

/// The "Downloads & storage" page of the Settings hub.
///
/// Everything about what Linthra keeps on the device and when it fetches it:
/// the cache-size limit (with "Free up storage"), the smart pre-cache, the
/// Wi-Fi / mobile-data policy for both, and a shortcut to the Downloads tab
/// where the offline tracks themselves are managed. The sections are the
/// existing ones, unchanged; the policy still lives in the repositories.
class DownloadsStorageScreen extends StatelessWidget {
  const DownloadsStorageScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return SettingsDetailScaffold(
      title: context.l10n.settingsDownloadsStorageTitle,
      children: <Widget>[
        const CacheSettingsSection(),
        const SizedBox(height: AppSpacing.md),
        const PrecacheSettingsSection(),
        const SizedBox(height: AppSpacing.md),
        const NetworkSettingsSection(),
        const SizedBox(height: AppSpacing.md),
        _ManageDownloadsCard(onTap: () => context.go(AppRoutes.downloads)),
      ],
    );
  }
}

/// A shortcut into the Downloads tab, where tracks kept for offline play are
/// listed and managed. Switching tabs (rather than pushing) keeps the Downloads
/// screen the single home for that list.
class _ManageDownloadsCard extends StatelessWidget {
  const _ManageDownloadsCard({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final Color muted = theme.colorScheme.onSurfaceVariant;

    return Card(
      child: ListTile(
        leading: const Icon(Icons.download_outlined),
        title: Text(context.l10n.settingsManageDownloads),
        subtitle: Text(
          context.l10n.settingsManageDownloadsHint,
          style: theme.textTheme.bodySmall?.copyWith(color: muted),
        ),
        trailing: Icon(Icons.chevron_right, color: muted),
        onTap: onTap,
      ),
    );
  }
}
