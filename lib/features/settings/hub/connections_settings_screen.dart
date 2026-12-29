import 'package:flutter/material.dart';

import '../../../app/dimens.dart';
import '../../../l10n/l10n_context.dart';
import '../../../shared/widgets/settings_section_header.dart';
import '../audiobookshelf/audiobookshelf_provider_card.dart';
import '../local_network/local_network_access_card.dart';
import '../source/provider_summary_cards.dart';
import 'settings_detail_scaffold.dart';

/// The "Connections" page of the Settings hub.
///
/// Stacks the existing music-source cards - Jellyfin, Navidrome/Subsonic, Plex,
/// WebDAV and Local music - each of which already shows status and offers edit /
/// reconnect / remove behind its own "Manage" sheet, then the audiobook
/// connection under its own heading. This page only groups the cards; how a
/// source connects or syncs is unchanged.
class ConnectionsSettingsScreen extends StatelessWidget {
  const ConnectionsSettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return SettingsDetailScaffold(
      title: context.l10n.settingsConnectionsTitle,
      children: <Widget>[
        // Empty unless Android 17's local network access is missing for a
        // server the user set up on their own network.
        const LocalNetworkAccessCard(),
        SettingsSectionHeader(context.l10n.settingsSectionMusic),
        const JellyfinProviderCard(),
        const SizedBox(height: AppSpacing.md),
        const SubsonicProviderCard(),
        const SizedBox(height: AppSpacing.md),
        // Plex supports streaming, lyrics, and offline caching; advanced
        // features (cast, favorites, playlists) are not offered until they ship.
        const PlexProviderCard(),
        const SizedBox(height: AppSpacing.md),
        const WebDavProviderCard(),
        const SizedBox(height: AppSpacing.md),
        // Local music is a connection here, deliberately kept away from the
        // offline-downloads page so it is not confused with offline downloads.
        const LocalMusicProviderCard(),
        const SizedBox(height: AppSpacing.lg),
        // Audiobooks are their own thing, not a music source: Audiobookshelf
        // has its own session and never syncs into the music catalog, so it
        // gets its own heading instead of sitting in the list above.
        SettingsSectionHeader(context.l10n.settingsSectionAudiobooks),
        const AudiobookshelfProviderCard(),
      ],
    );
  }
}
