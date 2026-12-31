import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/dimens.dart';
import '../../core/models/playlist.dart';
import '../../l10n/l10n_context.dart';
import '../../shared/widgets/unsaved_change_notice.dart';
import '../playlists/kept_playlists.dart';
import '../playlists/playlist_providers.dart';
import '../settings/cache/cache_settings_section.dart';
import '../settings/hub/settings_detail_scaffold.dart';
import '../settings/network/network_settings_section.dart';
import '../settings/precache/precache_settings_section.dart';

/// Which playlists are kept in the car, and how much they may take.
///
/// On a phone a playlist is kept offline from its own page. There is no such
/// page in a car, so they are all listed here.
class CarOfflineScreen extends ConsumerWidget {
  const CarOfflineScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final List<Playlist> playlists =
        ref.watch(playlistsProvider).valueOrNull ?? const <Playlist>[];
    final KeptPlaylists kept = ref.watch(keptPlaylistsProvider);
    final TextTheme text = Theme.of(context).textTheme;
    return SettingsDetailScaffold(
      title: context.l10n.carOfflineTitle,
      children: <Widget>[
        Text(
          playlists.isEmpty
              ? context.l10n.carOfflineEmpty
              : context.l10n.carOfflineHint,
          style: text.bodyMedium,
        ),
        const SizedBox(height: AppSpacing.md),
        if (playlists.isNotEmpty) ...<Widget>[
          Card(
            child: Column(
              children: <Widget>[
                for (final Playlist playlist in playlists)
                  SwitchListTile(
                    title: Text(playlist.name),
                    subtitle:
                        Text(context.l10n.mediaTrackCount(playlist.length)),
                    value: kept.ids.contains(playlist.id),
                    onChanged: (bool keep) =>
                        _keep(context, ref, playlist, keep: keep),
                  ),
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.md),
        ],
        const CacheSettingsSection(),
        const SizedBox(height: AppSpacing.md),
        const PrecacheSettingsSection(),
        const SizedBox(height: AppSpacing.md),
        const NetworkSettingsSection(),
      ],
    );
  }

  static Future<void> _keep(
    BuildContext context,
    WidgetRef ref,
    Playlist playlist, {
    required bool keep,
  }) async {
    final KeptPlaylistsController controller =
        ref.read(keptPlaylistsProvider.notifier);
    await saveOrReport(
      ScaffoldMessenger.maybeOf(context),
      () => keep ? controller.keep(playlist) : controller.release(playlist.id),
    );
  }
}
