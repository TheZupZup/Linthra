import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/dimens.dart';
import '../../core/models/theme_mode_preference.dart';
import '../../l10n/l10n_context.dart';
import '../../shared/widgets/settings_card_title.dart';
import 'appearance_labels.dart';
import 'theme_mode_controller.dart';

/// The System / Light / Dark picker, shown at the top of Settings → Appearance.
///
/// Sits above the icon/branding picker because it is the coarser choice: which
/// surfaces the app paints on, before which accent paints them.
class ThemeModeCard extends ConsumerWidget {
  const ThemeModeCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ThemeData theme = Theme.of(context);
    final ThemeModePreference selected = ref.watch(themeModeControllerProvider);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            SettingsCardTitle(
                icon: Icons.contrast_outlined,
                title: context.l10n.appearanceCardTitle),
            const SizedBox(height: AppSpacing.sm),
            Text(
              selected == ThemeModePreference.system
                  ? context.l10n.appearanceFollowsSystem
                  : context.l10n.appearanceAlwaysTheme(
                      themeModeLabel(context.l10n, selected).toLowerCase()),
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            // SegmentedButton gives the three options one clear selected state
            // and the right semantics for screen readers for free.
            SizedBox(
              width: double.infinity,
              child: SegmentedButton<ThemeModePreference>(
                segments: <ButtonSegment<ThemeModePreference>>[
                  for (final ThemeModePreference preference
                      in ThemeModePreference.values)
                    ButtonSegment<ThemeModePreference>(
                      value: preference,
                      label: Text(themeModeLabel(context.l10n, preference)),
                      icon: Icon(preference.icon),
                      tooltip: themeModeLabel(context.l10n, preference),
                    ),
                ],
                selected: <ThemeModePreference>{selected},
                showSelectedIcon: false,
                onSelectionChanged: (Set<ThemeModePreference> selection) {
                  ref
                      .read(themeModeControllerProvider.notifier)
                      .select(selection.first);
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
