import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/dimens.dart';
import '../../../core/sources/music_provider.dart';
import '../../../l10n/app_localizations.dart';
import '../../../l10n/l10n_context.dart';
import '../../../shared/widgets/settings_card_title.dart';
import '../../library/selected_folder_controller.dart';
import '../../library/source_preference_controller.dart';
import '../jellyfin/jellyfin_settings_controller.dart';
import '../plex/plex_settings_controller.dart';
import '../subsonic/subsonic_settings_controller.dart';
import '../webdav/webdav_settings_controller.dart';

/// The sources the user has set up right now: signed-in servers and, when a
/// folder is chosen, local music.
final connectedMusicSourceIdsProvider = Provider<Set<String>>((ref) {
  final List<String> folders =
      ref.watch(selectedFolderControllerProvider).valueOrNull ??
          const <String>[];
  return <String>{
    if (ref.watch(jellyfinSettingsControllerProvider).isConnected)
      MusicProviders.jellyfin.sourceId,
    if (ref.watch(subsonicSettingsControllerProvider).isConnected)
      MusicProviders.subsonic.sourceId,
    if (ref.watch(plexSettingsControllerProvider).isConnected)
      MusicProviders.plex.sourceId,
    if (ref.watch(webDavSettingsControllerProvider).isConnected)
      MusicProviders.webdav.sourceId,
    if (folders.isNotEmpty) MusicProviders.local.sourceId,
  };
});

/// One choice of default source. A null [id] is "Automatic".
typedef DefaultSourceOption = ({String? id, String title, String? subtitle});

/// What there is to choose from: Automatic, the sources that are set up, and a
/// saved choice whose source is gone, so that choice stays visible.
List<DefaultSourceOption> defaultSourceOptions(
  AppLocalizations l10n,
  WidgetRef ref,
) {
  final String? selected = ref.watch(defaultProviderControllerProvider);
  final Set<String> connected = ref.watch(connectedMusicSourceIdsProvider);
  return <DefaultSourceOption>[
    (
      id: null,
      title: l10n.providerAutomatic,
      subtitle: l10n.providerAutomaticHint,
    ),
    for (final MusicProvider provider in const <MusicProvider>[
      MusicProviders.jellyfin,
      MusicProviders.subsonic,
      MusicProviders.plex,
      MusicProviders.webdav,
      MusicProviders.local,
    ])
      if (provider.sourceId == selected ||
          connected.contains(provider.sourceId))
        (
          id: provider.sourceId,
          title: provider.displayName,
          subtitle: provider.sourceId == MusicProviders.local.sourceId
              ? l10n.providerPreferLocal
              : null,
        ),
  ];
}

/// The "Default source" card on the Settings screen.
///
/// Lets the user choose which provider to prefer when the same song is available
/// from more than one place (a common self-hosting setup where Jellyfin and
/// Navidrome expose the same library). The choice only changes *which* copy of a
/// duplicated song plays - never whether a song is de-duplicated, and never the
/// audio engine. When the chosen source doesn't have a given song, Linthra falls
/// back to the next available copy.
///
/// "Automatic" (the default) keeps Linthra's behaviour of preferring the server
/// the user most recently signed into.
///
/// With fewer than two sources set up there is nothing to choose between, so
/// the card takes no space.
class DefaultProviderSettingsSection extends ConsumerWidget {
  const DefaultProviderSettingsSection({super.key});

  /// Whether the card has anything to offer.
  static bool isOffered(WidgetRef ref) =>
      ref.watch(connectedMusicSourceIdsProvider).length >= 2;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ThemeData theme = Theme.of(context);
    final Color muted = theme.colorScheme.onSurfaceVariant;
    if (!isOffered(ref)) return const SizedBox.shrink();
    final String? selected = ref.watch(defaultProviderControllerProvider);
    final List<DefaultSourceOption> options =
        defaultSourceOptions(context.l10n, ref);

    void choose(String? sourceId) {
      ref
          .read(defaultProviderControllerProvider.notifier)
          .setDefaultProvider(sourceId);
    }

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
                icon: Icons.library_music_outlined,
                title: context.l10n.providerDefaultSource),
            const SizedBox(height: AppSpacing.xs),
            Text(
              context.l10n.providerDefaultSourceHint,
              style: theme.textTheme.bodySmall?.copyWith(color: muted),
            ),
            const SizedBox(height: AppSpacing.xs),
            RadioGroup<String?>(
              groupValue: selected,
              onChanged: choose,
              child: Column(
                children: [
                  for (final DefaultSourceOption option in options)
                    RadioListTile<String?>(
                      contentPadding: EdgeInsets.zero,
                      value: option.id,
                      title: Text(option.title),
                      subtitle: option.subtitle == null
                          ? null
                          : Text(option.subtitle!),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
