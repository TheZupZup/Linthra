import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/dimens.dart';
import '../../app/external_link_launcher_provider.dart';
import '../../core/models/github_device_authorization.dart';
import '../../core/models/github_sponsor_status.dart';
import '../../l10n/app_localizations.dart';
import '../../l10n/l10n_context.dart';
import '../../shared/widgets/settings_card_title.dart';
import 'github_sponsor_controller.dart';
import 'github_sponsor_unlock_dialog.dart';
import 'support_action.dart';
import 'support_actions_provider.dart';

/// Voluntary support options for Linthra.
///
/// Core music features remain free. An active monthly GitHub sponsorship may
/// thank its sponsor with an optional custom color palette.
class SupportScreen extends ConsumerWidget {
  const SupportScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final List<SupportAction> actions = ref.watch(supportActionsProvider);
    final bool hasActions = actions.isNotEmpty;

    final SupportDistribution distribution =
        ref.watch(supportDistributionProvider);

    return Scaffold(
      appBar: AppBar(title: Text(context.l10n.supportTitle)),
      body: ListView(
        padding: const EdgeInsets.all(AppSpacing.md),
        children: <Widget>[
          const _IntroCard(),
          if (hasActions) ...<Widget>[
            const SizedBox(height: AppSpacing.md),
            _ActionsCard(
              actions: actions,
              onOpenLink: (SupportAction action) =>
                  _openLink(context, ref, action),
            ),
          ],
          if (distribution == SupportDistribution.play) ...<Widget>[
            const _PlayGitHubAccountCard(),
            const SizedBox(height: AppSpacing.md),
          ],
          const SizedBox(height: AppSpacing.md),
          const _CoreFeaturesNote(),
        ],
      ),
    );
  }

  Future<void> _openLink(
    BuildContext context,
    WidgetRef ref,
    SupportAction action,
  ) async {
    final AppLocalizations l10n = context.l10n;
    final Uri? url = action.uri;
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    if (!isLaunchableHttpUrl(url)) {
      messenger.showSnackBar(
        SnackBar(content: Text(l10n.settingsLinkFailed)),
      );
      return;
    }

    final bool launched =
        await ref.read(externalLinkLauncherProvider).open(url!);
    if (!launched) {
      messenger.showSnackBar(
        SnackBar(content: Text(l10n.settingsLinkFailed)),
      );
    }
  }
}

class _IntroCard extends StatelessWidget {
  const _IntroCard();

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
                icon: Icons.favorite_outline, title: context.l10n.supportFree),
            const SizedBox(height: AppSpacing.sm),
            Text(
              context.l10n.supportOptional,
              style: theme.textTheme.bodyMedium?.copyWith(color: muted),
            ),
            const SizedBox(height: AppSpacing.sm),
            Text(
              context.l10n.supportNoAds,
              style: theme.textTheme.bodyMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
            Text(
              context.l10n.supportSponsorUnlocks,
              style: theme.textTheme.bodyMedium?.copyWith(color: muted),
            ),
            const SizedBox(height: AppSpacing.md),
            Text(
              context.l10n.supportWhere,
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
            _SupportUse(
              icon: Icons.build_outlined,
              text: context.l10n.supportWhereDev,
            ),
            _SupportUse(
              icon: Icons.phone_android_outlined,
              text: context.l10n.supportWhereDevices,
            ),
            _SupportUse(
              icon: Icons.storefront_outlined,
              text: context.l10n.supportWhereStores,
            ),
            _SupportUse(
              icon: Icons.update_outlined,
              text: context.l10n.supportWhereMaintenance,
            ),
          ],
        ),
      ),
    );
  }
}

class _SupportUse extends StatelessWidget {
  const _SupportUse({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final Color muted = theme.colorScheme.onSurfaceVariant;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Icon(icon, size: 20, color: muted),
          const SizedBox(width: AppSpacing.sm),
          Expanded(child: Text(text, style: theme.textTheme.bodyMedium)),
        ],
      ),
    );
  }
}

typedef _OpenSupportLink = void Function(SupportAction action);

class _ActionsCard extends StatelessWidget {
  const _ActionsCard({required this.actions, required this.onOpenLink});

  final List<SupportAction> actions;
  final _OpenSupportLink onOpenLink;

  @override
  Widget build(BuildContext context) {
    final List<Widget> rows = <Widget>[];
    for (final SupportAction action in actions) {
      if (rows.isNotEmpty) {
        rows.add(const Divider(height: 0));
      }
      rows.add(_SupportActionRow(action: action, onOpenLink: onOpenLink));
    }

    return Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: rows,
      ),
    );
  }
}

/// The row's title in the app's language. The registry keeps its English text
/// as data; an action this does not know (none today) falls back to it.
String supportActionTitle(AppLocalizations l10n, SupportAction action) =>
    switch (action.id) {
      'github-sponsors' => l10n.supportActionSponsorsTitle,
      'supporter-model' => l10n.supportActionModelTitle,
      'source-code' => l10n.supportActionSourceTitle,
      'play-supporter' => l10n.supportActionPlayTitle,
      _ => action.title,
    };

/// The row's description, with the same fallback as [supportActionTitle].
String supportActionDescription(AppLocalizations l10n, SupportAction action) =>
    switch (action.id) {
      'github-sponsors' => l10n.supportActionSponsorsHint,
      'supporter-model' => l10n.supportActionModelHint,
      'source-code' => l10n.supportActionSourceHint,
      'play-supporter' => l10n.supportActionPlayHint,
      _ => action.description,
    };

class _SupportActionRow extends StatelessWidget {
  const _SupportActionRow({required this.action, required this.onOpenLink});

  final SupportAction action;
  final _OpenSupportLink onOpenLink;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final Color muted = theme.colorScheme.onSurfaceVariant;

    switch (action.kind) {
      case SupportActionKind.externalLink:
        return ListTile(
          leading: Icon(action.icon),
          title: Text(supportActionTitle(context.l10n, action)),
          subtitle: Text(supportActionDescription(context.l10n, action)),
          trailing: Icon(Icons.open_in_new, size: 18, color: muted),
          onTap: () => onOpenLink(action),
        );
      case SupportActionKind.comingSoon:
        return ListTile(
          enabled: false,
          leading: Icon(action.icon, color: muted),
          title: Text(supportActionTitle(context.l10n, action)),
          subtitle: Text(supportActionDescription(context.l10n, action)),
          trailing: Text(
            context.l10n.supportComingSoon,
            style: theme.textTheme.labelSmall?.copyWith(color: muted),
          ),
        );
    }
  }
}

class _CoreFeaturesNote extends StatelessWidget {
  const _CoreFeaturesNote();

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final Color muted = theme.colorScheme.onSurfaceVariant;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Icon(Icons.lock_open_outlined, size: 18, color: muted),
        const SizedBox(width: AppSpacing.sm),
        Expanded(
          child: Text(
            context.l10n.supportAllFree,
            style: theme.textTheme.bodySmall?.copyWith(color: muted),
          ),
        ),
      ],
    );
  }
}

class _PlayGitHubAccountCard extends ConsumerWidget {
  const _PlayGitHubAccountCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sponsor = ref.watch(githubSponsorControllerProvider);
    final status = sponsor.valueOrNull;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              context.l10n.supportSponsorAccount,
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: AppSpacing.sm),
            Text(
              context.l10n.supportSponsorConnectHint,
            ),
            if (status?.hasActiveMonthlySponsorship == true)
              Text(context.l10n.supportSponsorVerified),
            if (status?.message != null) ...<Widget>[
              const SizedBox(height: AppSpacing.sm),
              Text(
                status!.message!,
                key: const Key('support-github-status-message'),
              ),
            ],
            if (status?.connected != true)
              FilledButton.icon(
                key: const Key('support-connect-github'),
                onPressed: sponsor.isLoading ||
                        status?.access == GitHubSponsorAccess.checking ||
                        status?.access == GitHubSponsorAccess.unavailable
                    ? null
                    : () => _connectGitHub(context, ref),
                icon: const Icon(Icons.login),
                label: Text(context.l10n.supportConnectGitHub),
              )
            else
              Wrap(
                spacing: AppSpacing.sm,
                children: <Widget>[
                  OutlinedButton.icon(
                    key: const Key('support-refresh-github'),
                    onPressed: sponsor.isLoading ||
                            status?.access == GitHubSponsorAccess.checking
                        ? null
                        : () => ref
                            .read(githubSponsorControllerProvider.notifier)
                            .refresh(),
                    icon: const Icon(Icons.refresh),
                    label: Text(context.l10n.settingsCheckAgain),
                  ),
                  TextButton.icon(
                    key: const Key('support-disconnect-github'),
                    onPressed: sponsor.isLoading ||
                            status?.access == GitHubSponsorAccess.checking
                        ? null
                        : () => ref
                            .read(githubSponsorControllerProvider.notifier)
                            .disconnect(),
                    icon: const Icon(Icons.logout),
                    label: Text(context.l10n.supportDisconnectGitHub),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _connectGitHub(BuildContext context, WidgetRef ref) async {
    final GitHubSponsorController controller =
        ref.read(githubSponsorControllerProvider.notifier);

    try {
      final GitHubDeviceAuthorization authorization =
          await controller.beginAuthorization();

      if (!context.mounted) {
        controller.cancelAuthorization();
        return;
      }

      final bool? verified = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (_) => GitHubSponsorUnlockDialog(
          authorization: authorization,
        ),
      );

      if (verified != true) {
        controller.cancelAuthorization();
      }
    } on Object {
      if (!context.mounted) return;

      final String message =
          ref.read(githubSponsorControllerProvider).valueOrNull?.message ??
              context.l10n.supportAuthStartFailed;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(message)),
      );
    }
  }
}
