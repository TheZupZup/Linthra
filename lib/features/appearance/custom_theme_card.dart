import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/dimens.dart';
import '../../app/routes.dart';
import '../../core/models/custom_theme_settings.dart';
import '../../core/models/github_device_authorization.dart';
import '../../core/models/github_sponsor_status.dart';
import '../../l10n/app_localizations.dart';
import '../../l10n/l10n_context.dart';
import '../support/github_sponsor_controller.dart';
import '../support/github_sponsor_unlock_dialog.dart';
import '../support/supporter_entitlement.dart';
import 'custom_theme_controller.dart';

/// Appearance controls for Linthra's optional two-color custom palette.
class CustomThemeCard extends ConsumerWidget {
  const CustomThemeCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final CustomThemeSettings settings =
        ref.watch(customThemeControllerProvider);
    final SupporterEntitlement entitlement =
        ref.watch(supporterEntitlementProvider);
    final CustomThemeController controller =
        ref.read(customThemeControllerProvider.notifier);
    final bool canCustomize = entitlement.allowsCosmetics;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            _Header(entitlement: entitlement),
            const SizedBox(height: AppSpacing.sm),
            Text(
              context.l10n.customThemeIntro,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: Theme.of(context)
                        .colorScheme
                        .onSurface
                        .withValues(alpha: 0.65),
                  ),
            ),
            const SizedBox(height: AppSpacing.md),
            if (!canCustomize)
              const _GitHubSponsorLockedContent()
            else ...<Widget>[
              const _VerifiedGitHubSponsorRow(),
              SwitchListTile(
                key: const Key('custom-theme-enabled'),
                contentPadding: EdgeInsets.zero,
                title: Text(context.l10n.customThemeUse),
                subtitle: Text(
                  context.l10n.customThemeUseHint,
                ),
                value: settings.enabled,
                onChanged: (bool enabled) {
                  controller.setEnabled(enabled);
                },
              ),
              const SizedBox(height: AppSpacing.sm),
              _ColorSelector(
                label: context.l10n.customThemeIdentity,
                roleKey: 'primary',
                selectedValue: settings.primaryColorValue,
                onSelected: (int value) {
                  controller.setPrimaryColor(value);
                },
              ),
              const SizedBox(height: AppSpacing.md),
              _ColorSelector(
                label: context.l10n.customThemeAccent,
                roleKey: 'accent',
                selectedValue: settings.accentColorValue,
                onSelected: (int value) {
                  controller.setAccentColor(value);
                },
              ),
              const SizedBox(height: AppSpacing.sm),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton.icon(
                  key: const Key('custom-theme-reset'),
                  onPressed: settings == CustomThemeSettings.defaults
                      ? null
                      : () {
                          controller.reset();
                        },
                  icon: const Icon(Icons.restart_alt),
                  label: Text(context.l10n.customThemeReset),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({required this.entitlement});

  final SupporterEntitlement entitlement;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final String badge = switch (entitlement) {
      SupporterEntitlement.included => context.l10n.customThemeBadgeIncluded,
      SupporterEntitlement.unlocked => context.l10n.customThemeBadgeSponsor,
      SupporterEntitlement.locked => context.l10n.customThemeBadgeMonthly,
    };

    return Row(
      children: <Widget>[
        Icon(
          Icons.color_lens_outlined,
          color: theme.colorScheme.onSurfaceVariant,
        ),
        const SizedBox(width: AppSpacing.sm),
        Expanded(
          child: Text(
            context.l10n.customThemeTitle,
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        Container(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.sm,
            vertical: 3,
          ),
          decoration: BoxDecoration(
            color: theme.colorScheme.secondaryContainer,
            borderRadius: BorderRadius.circular(AppRadii.pill),
          ),
          child: Text(
            badge,
            style: theme.textTheme.labelSmall?.copyWith(
              color: theme.colorScheme.onSecondaryContainer,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ],
    );
  }
}

class _GitHubSponsorLockedContent extends ConsumerWidget {
  const _GitHubSponsorLockedContent();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AsyncValue<GitHubSponsorStatus> sponsor =
        ref.watch(githubSponsorControllerProvider);
    final GitHubSponsorStatus? status = sponsor.valueOrNull;
    // The launch check of a saved account is a check too: offering Connect
    // GitHub while it runs would start a second sign-in beside it.
    final bool checking =
        sponsor.isLoading || status?.access == GitHubSponsorAccess.checking;
    final bool unavailable = status?.access == GitHubSponsorAccess.unavailable;
    final String? message = status?.message;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        const _PalettePreview(),
        const SizedBox(height: AppSpacing.md),
        _LockExplanation(
          text: context.l10n.customThemeLocked,
        ),
        if (message != null) ...<Widget>[
          const SizedBox(height: AppSpacing.sm),
          Text(
            message,
            key: const Key('github-sponsor-status-message'),
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
        const SizedBox(height: AppSpacing.md),
        SizedBox(
          width: double.infinity,
          child: OutlinedButton.icon(
            key: const Key('custom-theme-github-sponsors'),
            onPressed: () => context.push(AppRoutes.settingsSupport),
            icon: const Icon(Icons.favorite_outline),
            label: Text(context.l10n.customThemeSponsor),
          ),
        ),
        const SizedBox(height: AppSpacing.sm),
        SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            key: const Key('custom-theme-connect-github'),
            onPressed: checking || unavailable
                ? null
                : () => _connectGitHub(context, ref),
            icon: checking
                ? const SizedBox.square(
                    dimension: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.login),
            label: Text(checking
                ? context.l10n.customThemeChecking
                : context.l10n.supportConnectGitHub),
          ),
        ),
        if (status?.access == GitHubSponsorAccess.inactive ||
            status?.access == GitHubSponsorAccess.error) ...<Widget>[
          const SizedBox(height: AppSpacing.sm),
          Align(
            alignment: Alignment.centerRight,
            child: Wrap(
              alignment: WrapAlignment.end,
              spacing: AppSpacing.sm,
              children: <Widget>[
                // A connected account's token is checked again at every
                // launch, so it has to be removable whatever the check said,
                // not only once a sponsorship is verified. A sign-in that
                // failed before any token was stored has nothing to remove.
                if (status?.connected ?? false)
                  TextButton.icon(
                    key: const Key('custom-theme-disconnect-github'),
                    onPressed: checking
                        ? null
                        : () => ref
                            .read(githubSponsorControllerProvider.notifier)
                            .disconnect(),
                    icon: const Icon(Icons.logout),
                    label: Text(context.l10n.supportDisconnectGitHub),
                  ),
                TextButton.icon(
                  key: const Key('custom-theme-refresh-sponsorship'),
                  onPressed: checking
                      ? null
                      : () => ref
                          .read(githubSponsorControllerProvider.notifier)
                          .refresh(),
                  icon: const Icon(Icons.refresh),
                  label: Text(context.l10n.settingsCheckAgain),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  Future<void> _connectGitHub(BuildContext context, WidgetRef ref) async {
    // Read up front: the flow has to be cancelled even when this card is
    // gone by the time GitHub answers, and ref cannot be used after that.
    final GitHubSponsorController controller =
        ref.read(githubSponsorControllerProvider.notifier);
    try {
      final GitHubDeviceAuthorization authorization =
          await controller.beginAuthorization();
      if (!context.mounted) {
        // The user left before GitHub sent a code, so no dialog will show
        // it. Without this the card would say Checking GitHub until restart.
        controller.cancelAuthorization();
        return;
      }

      final bool? unlocked = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (_) => GitHubSponsorUnlockDialog(
          authorization: authorization,
        ),
      );
      if (unlocked != true) {
        // The controller knows whether the device flow is still pending.
        // Once GitHub returned a token it is not: the token is stored, and
        // whatever its verification says (inactive, an error, or still
        // running) stays, so the user can Check again or Disconnect.
        // Closing the dialog must not hide a connected account.
        controller.cancelAuthorization();
        return;
      }
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(context.l10n.customThemeUnlocked),
        ),
      );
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

class _VerifiedGitHubSponsorRow extends ConsumerWidget {
  const _VerifiedGitHubSponsorRow();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final GitHubSponsorStatus? status =
        ref.watch(githubSponsorControllerProvider).valueOrNull;
    return ListTile(
      key: const Key('github-sponsor-verified'),
      contentPadding: EdgeInsets.zero,
      leading: Icon(
        Icons.verified_outlined,
        color: Theme.of(context).colorScheme.primary,
      ),
      title: Text(context.l10n.customThemeVerified),
      subtitle: Text(
        status?.login == null
            ? context.l10n.customThemeActive
            : context.l10n.customThemeConnectedAs(status!.login!),
      ),
      trailing: TextButton(
        onPressed: () =>
            ref.read(githubSponsorControllerProvider.notifier).disconnect(),
        child: Text(context.l10n.customThemeDisconnect),
      ),
    );
  }
}

class _LockExplanation extends StatelessWidget {
  const _LockExplanation({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Icon(
          Icons.lock_outline,
          size: 20,
          color: theme.colorScheme.onSurfaceVariant,
        ),
        const SizedBox(width: AppSpacing.sm),
        Expanded(
          child: Text(text, style: theme.textTheme.bodySmall),
        ),
      ],
    );
  }
}

class _PalettePreview extends StatelessWidget {
  const _PalettePreview();

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: AppSpacing.sm,
      runSpacing: AppSpacing.sm,
      children: _choices
          .take(6)
          .map(
            (_ColorChoice choice) => Container(
              width: 28,
              height: 28,
              decoration: BoxDecoration(
                color: choice.color,
                shape: BoxShape.circle,
                border: Border.all(
                  color: Theme.of(context).colorScheme.outline,
                ),
              ),
            ),
          )
          .toList(growable: false),
    );
  }
}

class _ColorSelector extends StatelessWidget {
  const _ColorSelector({
    required this.label,
    required this.roleKey,
    required this.selectedValue,
    required this.onSelected,
  });

  final String label;
  final String roleKey;
  final int selectedValue;
  final ValueChanged<int> onSelected;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          label,
          style: theme.textTheme.titleSmall?.copyWith(
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: AppSpacing.sm),
        Wrap(
          spacing: AppSpacing.sm,
          runSpacing: AppSpacing.sm,
          children: <Widget>[
            for (final _ColorChoice choice in _choices)
              _ColorSwatch(
                key: Key('custom-theme-$roleKey-${choice.id}'),
                choice: choice,
                selected: selectedValue == choice.value,
                onTap: () => onSelected(choice.value),
              ),
          ],
        ),
      ],
    );
  }
}

class _ColorSwatch extends StatelessWidget {
  const _ColorSwatch({
    super.key,
    required this.choice,
    required this.selected,
    required this.onTap,
  });

  final _ColorChoice choice;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Semantics(
      button: true,
      selected: selected,
      label: choice.name(context.l10n),
      // The tooltip carries the same words, and on Android a tooltip becomes
      // `tooltipText` beside the content description - the swatch announced
      // its colour name twice. The tooltip stays for the mouse; the screen
      // reader gets the label once.
      excludeSemantics: true,
      onTap: onTap,
      child: Tooltip(
        message: choice.name(context.l10n),
        child: InkResponse(
          onTap: onTap,
          radius: 24,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: choice.color,
              shape: BoxShape.circle,
              border: Border.all(
                color: selected
                    ? theme.colorScheme.onSurface
                    : theme.colorScheme.outline,
                width: selected ? 3 : 1,
              ),
              boxShadow: selected
                  ? <BoxShadow>[
                      BoxShadow(
                        color: choice.color.withValues(alpha: 0.35),
                        blurRadius: 8,
                      ),
                    ]
                  : null,
            ),
            child: selected
                ? Icon(
                    Icons.check,
                    size: 20,
                    color: ThemeData.estimateBrightnessForColor(choice.color) ==
                            Brightness.dark
                        ? Colors.white
                        : Colors.black,
                  )
                : null,
          ),
        ),
      ),
    );
  }
}

class _ColorChoice {
  const _ColorChoice(this.id, this.label, this.value);

  final String id;
  final String label;
  final int value;

  Color get color => Color(value);

  String name(AppLocalizations l10n) => switch (id) {
        'violet' => l10n.colorViolet,
        'orange' => l10n.colorOrange,
        'cyan' => l10n.colorCyan,
        'blue' => l10n.colorBlue,
        'teal' => l10n.colorTeal,
        'green' => l10n.colorGreen,
        'gold' => l10n.colorGold,
        'pink' => l10n.colorPink,
        'red' => l10n.colorRed,
        'white' => l10n.colorWhite,
        _ => label,
      };
}

const List<_ColorChoice> _choices = <_ColorChoice>[
  _ColorChoice('violet', 'Violet', 0xFF7C5CFF),
  _ColorChoice('orange', 'Orange', 0xFFFF9F43),
  _ColorChoice('cyan', 'Cyan', 0xFF34C5FF),
  _ColorChoice('blue', 'Blue', 0xFF4D7CFE),
  _ColorChoice('teal', 'Teal', 0xFF22C7A9),
  _ColorChoice('green', 'Green', 0xFF54C46F),
  _ColorChoice('gold', 'Gold', 0xFFF5C518),
  _ColorChoice('pink', 'Pink', 0xFFFF5DA2),
  _ColorChoice('red', 'Red', 0xFFE85D68),
  _ColorChoice('white', 'White', 0xFFFFFFFF),
];
