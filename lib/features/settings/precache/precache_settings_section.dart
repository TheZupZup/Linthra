import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/dimens.dart';
import '../../../core/repositories/download_preferences.dart'
    show kDefaultPrecacheCount;
import '../../../l10n/l10n_context.dart';
import '../../../shared/widgets/settings_card_title.dart';
import '../../downloads/download_providers.dart';

/// The smart pre-cache card on the Settings screen.
///
/// Exposes the pre-cache on/off choice (it always warms the next
/// [kDefaultPrecacheCount] tracks) and explains the distinction the feature lives or dies on: smart
/// pre-cache is **automatic and evictable** (it may be removed automatically to
/// stay under the cache limit), whereas **Keep offline** (a manual download) is
/// **protected** and never removed automatically. The widget never caches or
/// evicts anything itself - it only writes the user's choices back through the
/// preference controllers; the `SmartPrecacheService` and cache policy do the
/// rest, honouring the cache limit and the mobile data setting.
class PrecacheSettingsSection extends ConsumerWidget {
  const PrecacheSettingsSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ThemeData theme = Theme.of(context);
    final Color muted = theme.colorScheme.onSurfaceVariant;

    final AsyncValue<bool> enabled = ref.watch(smartPrecacheEnabledProvider);
    final bool isOn = enabled.valueOrNull ?? true;

    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.md,
          AppSpacing.md,
          AppSpacing.md,
          AppSpacing.sm,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SettingsCardTitle(
                icon: Icons.auto_awesome_outlined,
                title: context.l10n.settingsPrecache),
            const SizedBox(height: AppSpacing.xs),
            Text(
              context.l10n.settingsPrecacheIntro,
              style: theme.textTheme.bodySmall?.copyWith(color: muted),
            ),
            const SizedBox(height: AppSpacing.sm),
            Text(
              context.l10n.settingsPrecacheOff,
              style: theme.textTheme.bodySmall?.copyWith(color: muted),
            ),
            const SizedBox(height: AppSpacing.sm),
            Text(
              context.l10n.settingsPrecacheKeep,
              style: theme.textTheme.bodySmall?.copyWith(color: muted),
            ),
            const SizedBox(height: AppSpacing.xs),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              secondary: const Icon(Icons.bolt_outlined),
              title: Text(context.l10n.settingsPrecacheToggle),
              subtitle: Text(context.l10n.settingsPrecacheToggleHint),
              value: isOn,
              onChanged: enabled.isLoading
                  ? null
                  : (bool value) => ref
                      .read(smartPrecacheEnabledProvider.notifier)
                      .setEnabled(value),
            ),
          ],
        ),
      ),
    );
  }
}
