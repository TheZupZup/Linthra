import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/colors.dart';
import '../../app/dimens.dart';
import '../../data/repositories/audio_quality_probe_provider.dart';
import '../../data/repositories/launcher_icon_service_provider.dart';
import '../../l10n/l10n_context.dart';
import '../../shared/widgets/settings_card_title.dart';
import '../settings/settings_panes.dart';
import '../support/supporter_entitlement.dart';
import 'app_icon_controller.dart';
import 'app_icon_variant.dart';
import 'appearance_labels.dart';
import 'custom_theme_card.dart';
import 'linthra_logo_mark.dart';
import 'show_audio_quality_card.dart';
import 'theme_mode_card.dart';

/// "App icon & branding" - reached from Settings → Appearance.
///
/// Every built-in icon theme remains free. The separate custom-palette card is
/// unlocked by a verified GitHub sponsorship and never affects
/// music functionality.
class AppearanceSettingsScreen extends ConsumerWidget {
  const AppearanceSettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final List<AppIconVariant> variants =
        ref.watch(availableAppIconVariantsProvider);
    final AppIconVariant selected = ref.watch(appIconControllerProvider);
    final bool showCustomPalette = ref.watch(customPaletteOfferedProvider);
    // Only Android can switch the real launcher icon; elsewhere the picker
    // changes the in-app mark only, so we skip the home-screen hint there.
    final bool launcherSwitchSupported =
        ref.watch(launcherIconServiceProvider).isSupported;
    return Scaffold(
      appBar: AppBar(
        title: Text(context.l10n.appearanceTitle),
        automaticallyImplyLeading: !SettingsPanesScope.isSidebarPage(context),
      ),
      body: ListView(
        padding: const EdgeInsets.all(AppSpacing.md),
        children: <Widget>[
          const ThemeModeCard(),
          const SizedBox(height: AppSpacing.lg),
          if (ref.watch(audioQualityProbeProvider).isAvailable) ...<Widget>[
            const ShowAudioQualityCard(),
            const SizedBox(height: AppSpacing.lg),
          ],
          _IntroCard(showCustomPalette: showCustomPalette),
          const SizedBox(height: AppSpacing.md),
          _VariantGrid(
            variants: variants,
            selectedId: selected.id,
            onSelect: (AppIconVariant variant) => _onSelect(
              context,
              ref,
              variant: variant,
              isNewSelection: variant.id != selected.id,
              announceLauncherChange: launcherSwitchSupported,
            ),
          ),
          if (showCustomPalette) ...<Widget>[
            const SizedBox(height: AppSpacing.lg),
            const CustomThemeCard(),
          ],
          const SizedBox(height: AppSpacing.lg),
          const _SuggestionsNote(),
        ],
      ),
    );
  }

  /// Applies the selection and, when the real launcher icon actually changes
  /// (Android, and only for a *new* pick), surfaces a brief note that some
  /// launchers need a moment or a refresh before the new icon shows.
  void _onSelect(
    BuildContext context,
    WidgetRef ref, {
    required AppIconVariant variant,
    required bool isNewSelection,
    required bool announceLauncherChange,
  }) {
    ref.read(appIconControllerProvider.notifier).select(variant);
    if (isNewSelection && announceLauncherChange) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            context.l10n.appearanceIconUpdated,
          ),
        ),
      );
    }
  }
}

/// A friendly, low-key invitation under the picker.
class _SuggestionsNote extends StatelessWidget {
  const _SuggestionsNote();

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
      child: Text(
        context.l10n.appearanceIdea,
        textAlign: TextAlign.center,
        style: theme.textTheme.bodySmall?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }
}

/// Explains the free built-in themes and, where available, the supporter palette.
class _IntroCard extends StatelessWidget {
  const _IntroCard({required this.showCustomPalette});

  final bool showCustomPalette;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final Color muted = theme.colorScheme.onSurfaceVariant;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            SettingsCardTitle(
                icon: Icons.palette_outlined,
                title: context.l10n.appearanceMakeYours),
            const SizedBox(height: AppSpacing.sm),
            Text(
              showCustomPalette
                  ? context.l10n.appearanceIntroCustom
                  : context.l10n.appearanceIntro,
              style: theme.textTheme.bodyMedium?.copyWith(color: muted),
            ),
          ],
        ),
      ),
    );
  }
}

/// The wrapping grid of selectable variant tiles.
class _VariantGrid extends StatelessWidget {
  const _VariantGrid({
    required this.variants,
    required this.selectedId,
    required this.onSelect,
  });

  final List<AppIconVariant> variants;
  final String selectedId;
  final ValueChanged<AppIconVariant> onSelect;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: AppSpacing.md,
      runSpacing: AppSpacing.md,
      alignment: WrapAlignment.center,
      children: <Widget>[
        for (final AppIconVariant variant in variants)
          _VariantTile(
            variant: variant,
            selected: variant.id == selectedId,
            onTap: () => onSelect(variant),
          ),
      ],
    );
  }
}

/// One free built-in branding variant.
class _VariantTile extends StatelessWidget {
  const _VariantTile({
    required this.variant,
    required this.selected,
    required this.onTap,
  });

  final AppIconVariant variant;
  final bool selected;
  final VoidCallback onTap;

  static const double _tileWidth = 104;
  static const double _iconBox = 72;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final Color borderColor =
        selected ? theme.colorScheme.primary : theme.colorScheme.outline;
    final Widget tile = SizedBox(
      width: _tileWidth,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppRadii.md),
        child: Padding(
          padding: const EdgeInsets.all(AppSpacing.xs),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Stack(
                clipBehavior: Clip.none,
                children: <Widget>[
                  Tooltip(
                    message: appIconHint(context.l10n, variant),
                    child: Container(
                      width: _iconBox,
                      height: _iconBox,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: AppColors.darkBackground,
                        borderRadius: BorderRadius.circular(AppRadii.md),
                        border: Border.all(
                          color: borderColor,
                          width: selected ? 2 : 1,
                        ),
                      ),
                      child: LinthraLogoMark(
                        gradient: variant.gradient,
                        bars: variant.bars,
                        size: 54,
                      ),
                    ),
                  ),
                  if (selected)
                    Positioned(
                      right: -4,
                      top: -4,
                      child: Container(
                        width: 22,
                        height: 22,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: theme.colorScheme.primary,
                          border: Border.all(
                            color: theme.colorScheme.surface,
                            width: 2,
                          ),
                        ),
                        child: Icon(
                          Icons.check,
                          size: 14,
                          color: theme.colorScheme.onPrimary,
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: AppSpacing.xs),
              Text(
                appIconLabel(context.l10n, variant),
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelMedium?.copyWith(
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                  color: selected
                      ? theme.colorScheme.primary
                      : theme.colorScheme.onSurface,
                ),
              ),
            ],
          ),
        ),
      ),
    );
    // The border and the check badge are the only signs of which icon is in
    // use, so the tile states it too, as one button.
    return Semantics(
      container: true,
      button: true,
      selected: selected,
      child: tile,
    );
  }
}
