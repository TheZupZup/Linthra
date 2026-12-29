import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/dimens.dart';
import '../../../core/models/streaming_quality.dart';
import '../../../l10n/l10n_context.dart';
import '../../../shared/widgets/settings_card_title.dart';
import '../jellyfin/jellyfin_settings_controller.dart';
import '../plex/plex_settings_controller.dart';
import '../subsonic/subsonic_settings_controller.dart';
import 'streaming_quality_controller.dart';

/// The "Streaming quality" card on the Music & playback settings page: how much
/// data a streamed song may take. It applies from the next song on.
class StreamingQualitySettingsSection extends ConsumerWidget {
  const StreamingQualitySettingsSection({super.key});

  /// Whether a server the choice applies to is connected. Without one the card
  /// would change nothing, so it takes no space.
  static bool isOffered(WidgetRef ref) {
    final bool subsonic = ref.watch(
      subsonicSettingsControllerProvider.select((s) => s.isConnected),
    );
    final bool jellyfin = ref.watch(
      jellyfinSettingsControllerProvider.select((s) => s.isConnected),
    );
    final bool plex = ref.watch(
      plexSettingsControllerProvider.select((s) => s.isConnected),
    );
    return subsonic || jellyfin || plex;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!isOffered(ref)) return const SizedBox.shrink();
    final ThemeData theme = Theme.of(context);
    final AsyncValue<StreamingQuality> quality =
        ref.watch(streamingQualityControllerProvider);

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
              icon: Icons.network_check,
              title: context.l10n.streamingQualityTitle,
            ),
            const SizedBox(height: AppSpacing.xs),
            Text(
              context.l10n.streamingQualityIntro,
              style: theme.textTheme.bodySmall
                  ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
            const SizedBox(height: AppSpacing.xs),
            RadioGroup<StreamingQuality>(
              groupValue: quality.valueOrNull,
              onChanged: (StreamingQuality? value) {
                if (value == null) return;
                ref
                    .read(streamingQualityControllerProvider.notifier)
                    .choose(value);
              },
              child: Column(
                children: <Widget>[
                  for (final StreamingQuality option in StreamingQuality.values)
                    RadioListTile<StreamingQuality>(
                      contentPadding: EdgeInsets.zero,
                      value: option,
                      enabled: !quality.isLoading,
                      title: Text(_title(context, option)),
                      subtitle: Text(_hint(context, option)),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  static String _title(BuildContext context, StreamingQuality quality) =>
      switch (quality) {
        StreamingQuality.automatic => context.l10n.streamingQualityAutomatic,
        StreamingQuality.dataSaver => context.l10n.streamingQualityDataSaver,
        StreamingQuality.standard => context.l10n.streamingQualityStandard,
        StreamingQuality.high => context.l10n.streamingQualityHigh,
        StreamingQuality.original => context.l10n.streamingQualityOriginal,
      };

  static String _hint(BuildContext context, StreamingQuality quality) =>
      switch (quality) {
        StreamingQuality.automatic =>
          context.l10n.streamingQualityAutomaticHint,
        StreamingQuality.dataSaver => context.l10n.streamingQualityKbps(64),
        StreamingQuality.standard => context.l10n.streamingQualityKbps(128),
        StreamingQuality.high => context.l10n.streamingQualityKbps(256),
        StreamingQuality.original => context.l10n.streamingQualityOriginalHint,
      };
}
