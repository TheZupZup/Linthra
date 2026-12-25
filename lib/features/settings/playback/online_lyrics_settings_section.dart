import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/dimens.dart';
import '../../../app/external_link_launcher_provider.dart';
import '../../../l10n/app_localizations.dart';
import '../../../l10n/l10n_context.dart';
import '../../../shared/widgets/settings_card_title.dart';
import '../../player/online_lyrics_providers.dart';

/// The "Lyrics" card: the opt-in switch for LRCLIB, what it sends, and, once
/// it is on, a way to forget what was saved and a link to LRCLIB itself.
class OnlineLyricsSettingsSection extends ConsumerWidget {
  const OnlineLyricsSettingsSection({super.key});

  static const String lrclibUrl = 'https://lrclib.net';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AsyncValue<bool> online = ref.watch(onlineLyricsControllerProvider);
    final bool isOn = online.valueOrNull ?? false;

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
                icon: Icons.lyrics_outlined,
                title: context.l10n.settingsLyricsTitle),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              secondary: const Icon(Icons.cloud_outlined),
              title: Text(context.l10n.settingsOnlineLyrics),
              subtitle: Text(context.l10n.settingsOnlineLyricsHint),
              isThreeLine: true,
              value: isOn,
              onChanged: online.isLoading
                  ? null
                  : (bool value) => ref
                      .read(onlineLyricsControllerProvider.notifier)
                      .setEnabled(value),
            ),
            if (isOn) ...<Widget>[
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.delete_sweep_outlined),
                title: Text(context.l10n.settingsOnlineLyricsClear),
                subtitle: Text(context.l10n.settingsOnlineLyricsClearHint),
                onTap: () => _clear(context, ref),
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.open_in_new),
                title: Text(context.l10n.settingsOnlineLyricsCredit),
                subtitle: Text(context.l10n.settingsOnlineLyricsCreditHint),
                onTap: () => _openLrclib(context, ref),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Future<void> _clear(BuildContext context, WidgetRef ref) async {
    final AppLocalizations l10n = context.l10n;
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    final bool cleared =
        await ref.read(onlineLyricsControllerProvider.notifier).clearSaved();
    messenger.showSnackBar(SnackBar(
      content: Text(cleared
          ? l10n.settingsOnlineLyricsCleared
          : l10n.settingsOnlineLyricsClearFailed),
    ));
  }

  Future<void> _openLrclib(BuildContext context, WidgetRef ref) async {
    final AppLocalizations l10n = context.l10n;
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    final bool launched =
        await ref.read(externalLinkLauncherProvider).open(Uri.parse(lrclibUrl));
    if (!launched) {
      messenger.showSnackBar(SnackBar(content: Text(l10n.settingsLinkFailed)));
    }
  }
}
