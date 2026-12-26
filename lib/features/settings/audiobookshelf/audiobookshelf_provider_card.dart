import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/routes.dart';
import '../../../core/sources/source_availability.dart';
import '../../../l10n/l10n_context.dart';
import '../../../shared/widgets/neutral_button_style.dart';
import '../source/provider_summary_cards.dart';
import '../source/server_check.dart';
import 'audiobookshelf_settings_controller.dart';
import 'audiobookshelf_settings_section.dart';
import 'audiobookshelf_settings_state.dart';

/// The Audiobookshelf connection as a compact card on the Connections page,
/// reusing the same [ProviderSummaryCard] shape the music sources use so the
/// page reads as one list.
///
/// It sits under its own "Audiobooks" heading rather than among the music
/// sources: Audiobookshelf is not a music provider, it doesn't sync into the
/// music catalog, and nothing about the existing sources changes because it is
/// here.
class AudiobookshelfProviderCard extends ConsumerWidget {
  const AudiobookshelfProviderCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AudiobookshelfSettingsState state =
        ref.watch(audiobookshelfSettingsControllerProvider);
    final bool connected = state.isConnected;
    final SourceAvailability? server = connected
        ? ref.watch(serverCheckProvider(CheckedServer.audiobookshelf))
        : null;

    void manage() => showProviderSettingsSheet(
          context,
          child: const AudiobookshelfSettingsSection(),
        );

    String? detail;
    bool detailIsError = false;
    if (!connected) {
      detail = context.l10n.providerAbsSignInHint;
    } else if (state.errorMessage != null) {
      detail = state.errorMessage;
      detailIsError = true;
    } else if (state.isLoadingLibraries) {
      detail = context.l10n.providerLoadingYourLibraries;
    } else if (state.libraries.isNotEmpty) {
      detail = state.libraries.length == 1
          ? '1 library • ${state.libraries.first.name}'
          : '${state.libraries.length} libraries';
    } else if (state.username != null && state.username!.isNotEmpty) {
      detail = context.l10n.providerSignedInAs(state.username ?? '');
    } else {
      detail = state.baseUrl;
    }

    return ProviderSummaryCard(
      icon: Icons.headphones_outlined,
      title: context.l10n.providerAbsName,
      statusLabel: connected
          ? context.l10n.providerConnected
          : context.l10n.providerNotConnected,
      statusTone:
          connected ? ProviderStatusTone.positive : ProviderStatusTone.neutral,
      server: server,
      detail: detail,
      detailIsError: detailIsError,
      onManage: manage,
      actions: connected
          ? <Widget>[
              _ManageAction(onPressed: manage),
              if (server!.isUnavailable)
                const CheckAgainButton(server: CheckedServer.audiobookshelf)
              else
                // The way into the books themselves. Pushed, like every other
                // Settings detail page, so Back returns to this card rather
                // than to the Settings hub. It sits here only until Audiobooks
                // gets its own navigation destination, its own change agreed
                // on the tracking issue.
                FilledButton.tonal(
                  style: neutralButtonStyle(context),
                  onPressed: () => context.push(AppRoutes.audiobooks),
                  child: Text(context.l10n.providerBrowse),
                ),
            ]
          : <Widget>[
              ProviderConnectButton(onPressed: manage),
            ],
    );
  }
}

/// The card's explicit "Manage" button. The music cards pair Manage with a
/// "Sync now" action; Audiobookshelf has nothing to sync into the music
/// catalog and never will, so it pairs with "Browse" instead.
class _ManageAction extends StatelessWidget {
  const _ManageAction({required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return OutlinedButton(
        onPressed: onPressed, child: Text(context.l10n.providerManage));
  }
}
