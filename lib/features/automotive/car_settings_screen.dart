import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/dimens.dart';
import '../../core/app_info.dart';
import '../../l10n/l10n_context.dart';
import '../../shared/layout/adaptive_layout.dart';
import '../../shared/widgets/settings_section_header.dart';
import '../settings/local_network/local_network_access_card.dart';
import '../settings/playback/streaming_quality_section.dart';
import '../settings/source/provider_summary_cards.dart';
import 'car_routes.dart';

/// Linthra's one screen in the car: signing in, and the few settings that
/// matter there. The car's own media app is the library and the player.
///
/// It is the sign-in screen and the settings screen at once. The car only
/// opens it while parked, and leaves it as soon as it moves.
class CarSettingsScreen extends ConsumerWidget {
  const CarSettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Scaffold(
      appBar: AppBar(
        // Not every car has a Back button, so the way out is on screen.
        leading: const CloseButton(onPressed: SystemNavigator.pop),
        title: Text(context.l10n.settingsTitle),
      ),
      body: AdaptiveContentWidth(
        maxWidth: maxFormWidth,
        child: ListView(
          padding: const EdgeInsets.all(AppSpacing.md),
          children: <Widget>[
            const LocalNetworkAccessCard(),
            SettingsSectionHeader(context.l10n.settingsSectionMusic),
            const SubsonicProviderCard(),
            const SizedBox(height: AppSpacing.md),
            const JellyfinProviderCard(),
            const SizedBox(height: AppSpacing.md),
            const PlexProviderCard(),
            const SizedBox(height: AppSpacing.md),
            const WebDavProviderCard(),
            const SizedBox(height: AppSpacing.md),
            Card(
              child: ListTile(
                leading: const Icon(Icons.download_outlined),
                title: Text(context.l10n.carOfflineTitle),
                subtitle: Text(context.l10n.carOfflineSubtitle),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => context.go(CarRoutes.offline),
              ),
            ),
            if (StreamingQualitySettingsSection.isOffered(ref)) ...<Widget>[
              const SizedBox(height: AppSpacing.md),
              const StreamingQualitySettingsSection(),
            ],
            ListTile(
              title: Text(context.l10n.settingsVersion),
              subtitle: Text(AppInfo.version),
            ),
          ],
        ),
      ),
    );
  }
}
