import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/dimens.dart';
import '../../../core/models/equalizer_settings.dart';
import '../../../core/services/equalizer/equalizer_service.dart';
import '../../../l10n/l10n_context.dart';
import '../../../shared/widgets/settings_card_title.dart';
import '../../player/cast/cast_providers.dart';
import '../../player/equalizer_providers.dart';
import 'equalizer_controller.dart';

/// The "Equalizer" card on the Music & playback settings page: a switch, and
/// once it is on, the presets and the five bands. Moving a band makes the
/// curve the listener's own.
class EqualizerSettingsSection extends ConsumerWidget {
  const EqualizerSettingsSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ThemeData theme = Theme.of(context);
    final Color muted = theme.colorScheme.onSurfaceVariant;
    final EqualizerSettings? settings =
        ref.watch(equalizerControllerProvider).valueOrNull;
    final EqualizerStatus status = ref.watch(equalizerStatusProvider);
    final bool casting =
        ref.watch(castStateProvider).valueOrNull?.isConnected ??
            ref.watch(castServiceProvider).state.isConnected;
    final bool supported = status != EqualizerStatus.unsupported;
    final bool on = supported && (settings?.enabled ?? false);
    final String? note = switch (status) {
      EqualizerStatus.unsupported => context.l10n.equalizerUnsupported,
      EqualizerStatus.refused when on => context.l10n.equalizerRefused,
      _ when on && casting => context.l10n.equalizerCasting,
      _ => null,
    };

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
          children: <Widget>[
            SettingsCardTitle(
              icon: Icons.equalizer,
              title: context.l10n.equalizerTitle,
            ),
            const SizedBox(height: AppSpacing.xs),
            Text(
              context.l10n.equalizerIntro,
              style: theme.textTheme.bodySmall?.copyWith(color: muted),
            ),
            const SizedBox(height: AppSpacing.xs),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(context.l10n.equalizerUse),
              subtitle: note == null ? null : Text(note),
              value: on,
              onChanged: settings == null || !supported
                  ? null
                  : ref.read(equalizerControllerProvider.notifier).setEnabled,
            ),
            if (on && settings != null) ...<Widget>[
              const SizedBox(height: AppSpacing.sm),
              _Presets(chosen: settings.preset),
              const SizedBox(height: AppSpacing.sm),
              _Bands(gains: settings.gains),
            ],
          ],
        ),
      ),
    );
  }
}

class _Presets extends ConsumerWidget {
  const _Presets({required this.chosen});

  final EqualizerPreset chosen;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Wrap(
      spacing: AppSpacing.sm,
      runSpacing: AppSpacing.xs,
      children: <Widget>[
        for (final EqualizerPreset preset in EqualizerPreset.values)
          ChoiceChip(
            label: Text(_name(context, preset)),
            selected: preset == chosen,
            onSelected: (_) =>
                ref.read(equalizerControllerProvider.notifier).choose(preset),
          ),
      ],
    );
  }

  static String _name(BuildContext context, EqualizerPreset preset) =>
      switch (preset) {
        EqualizerPreset.flat => context.l10n.equalizerFlat,
        EqualizerPreset.bassBoost => context.l10n.equalizerBassBoost,
        EqualizerPreset.trebleBoost => context.l10n.equalizerTrebleBoost,
        EqualizerPreset.vocal => context.l10n.equalizerVocal,
        EqualizerPreset.custom => context.l10n.equalizerCustom,
      };
}

/// One slider per band, under its own labels so that it keeps the full width
/// on a narrow phone and at any text size.
class _Bands extends ConsumerWidget {
  const _Bands({required this.gains});

  final List<double> gains;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final TextStyle? style = Theme.of(context).textTheme.bodyMedium;
    final EqualizerController controller =
        ref.read(equalizerControllerProvider.notifier);
    final double most = EqualizerSettings.maxGain;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        for (final (int band, double frequency)
            in EqualizerSettings.frequencies.indexed) ...<Widget>[
          // The slider says both to a screen reader.
          ExcludeSemantics(
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              spacing: AppSpacing.sm,
              children: <Widget>[
                Text(_frequency(context, frequency), style: style),
                Text(_gain(context, gains[band]), style: style),
              ],
            ),
          ),
          MergeSemantics(
            child: Semantics(
              label: _frequency(context, frequency),
              child: Slider(
                min: -most,
                max: most,
                divisions: (most * 2).round(),
                value: gains[band],
                semanticFormatterCallback: (double gain) =>
                    _gain(context, gain),
                onChanged: (double gain) => controller.moveBand(band, gain),
                onChangeEnd: (_) => controller.save(),
              ),
            ),
          ),
        ],
      ],
    );
  }

  static String _frequency(BuildContext context, double hertz) => hertz < 1000
      ? context.l10n.equalizerHertz(hertz)
      : context.l10n.equalizerKilohertz(hertz / 1000);

  static String _gain(BuildContext context, double gain) {
    final int rounded = gain.round();
    return context.l10n.equalizerGain(rounded > 0 ? '+$rounded' : '$rounded');
  }
}
