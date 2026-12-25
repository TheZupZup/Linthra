import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/dimens.dart';
import '../../core/app_info.dart';
import '../../l10n/l10n_context.dart';
import '../../shared/layout/adaptive_layout.dart';
import '../../shared/layout/pane_layout.dart';
import '../../shared/widgets/settings_section_header.dart';
import '../appearance/selected_logo_mark.dart';
import '../support/support_actions_provider.dart';
import 'hub/settings_categories.dart';
import 'hub/settings_category_tile.dart';
import 'settings_panes.dart';

/// A compact Settings hub, grouped the same way as the desktop sidebar.
class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bool showSupport = ref.watch(supportLinksEnabledProvider);
    final categories = settingsCategories(context, showSupport: showSupport);

    if (SettingsPanesScope.isSplit(context)) {
      return Scaffold(
        appBar: AppBar(title: Text(context.l10n.settingsTitle)),
        body: DetailPanePlaceholder(
          icon: Icons.settings_outlined,
          message: context.l10n.settingsPickCategory,
        ),
      );
    }

    return Scaffold(
      appBar: AppBar(title: Text(context.l10n.settingsTitle)),
      body: AdaptiveContentWidth(
        maxWidth: maxFormWidth,
        child: ListView(
          padding: const EdgeInsets.all(AppSpacing.md),
          children: <Widget>[
            const SettingsBrandHeader(),
            for (final SettingsSection section in SettingsSection.values)
              _SettingsGroup(section: section, categories: categories),
            if (showSupport) ...<Widget>[
              const SizedBox(height: AppSpacing.lg),
              _SupportCard(onTap: () => context.push(categories.last.route)),
            ],
            const SizedBox(height: AppSpacing.lg),
          ],
        ),
      ),
    );
  }
}

/// Several destinations share one card instead of each taking a full card.
class _SettingsGroup extends StatelessWidget {
  const _SettingsGroup({
    required this.section,
    required this.categories,
  });

  final SettingsSection section;
  final List<SettingsCategory> categories;

  @override
  Widget build(BuildContext context) {
    final List<SettingsCategory> items = <SettingsCategory>[
      for (final SettingsCategory category in categories)
        if (category.section == section && !category.prominent) category,
    ];

    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          SettingsSectionHeader(section.title(context.l10n)),
          Card(
            margin: EdgeInsets.zero,
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: <Widget>[
                for (int i = 0; i < items.length; i++) ...<Widget>[
                  if (i > 0) const Divider(height: 1),
                  SettingsCategoryTile(
                    icon: items[i].icon,
                    title: items[i].title,
                    subtitle: items[i].subtitle,
                    onTap: () => context.push(items[i].route),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// A separate, optional invitation: a card like the others, with only its
/// heart in the accent. No popups or glowing animation.
class _SupportCard extends StatelessWidget {
  const _SupportCard({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: SettingsCategoryTile(
        icon: Icons.favorite_outline,
        iconColor: Theme.of(context).colorScheme.primary,
        title: context.l10n.settingsSupportTitle,
        subtitle: context.l10n.settingsSupportCardBody,
        onTap: onTap,
      ),
    );
  }
}

/// Linthra's identity at the top of Settings.
class SettingsBrandHeader extends StatelessWidget {
  const SettingsBrandHeader({super.key});

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.all(AppSpacing.sm),
      child: Row(
        children: <Widget>[
          const SelectedLinthraLogoMark(size: 40),
          const SizedBox(width: AppSpacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(AppInfo.name, style: theme.textTheme.titleLarge),
                const SizedBox(height: AppSpacing.xs),
                Text(
                  AppInfo.tagline,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
