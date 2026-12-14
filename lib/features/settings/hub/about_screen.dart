import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/dimens.dart';
import '../../../app/external_link_launcher_provider.dart';
import '../../../app/routes.dart';
import '../../../core/app_info.dart';
import '../../../data/repositories/share_service_provider.dart';
import '../../../l10n/app_localizations.dart';
import '../../../l10n/l10n_context.dart';
import '../../appearance/selected_logo_mark.dart';
import '../about/support_section.dart';
import 'settings_detail_scaffold.dart';

/// The "About" page of the Settings hub.
///
/// A calm brand panel (the Linthra mark, name, and tagline), the version/build
/// the app is running, and a short list of project links. The links open in the
/// browser through the shared [externalLinkLauncherProvider] - the same seam the
/// "Report a bug" flow uses - so every launch is an explicit tap and tests stay
/// plugin-free.
class AboutScreen extends ConsumerWidget {
  const AboutScreen({super.key});

  static const String _repoUrl = 'https://github.com/thezupzup/linthra';
  static const String _releasesUrl =
      'https://github.com/thezupzup/linthra/releases';
  static const String _licenseUrl =
      'https://github.com/thezupzup/linthra/blob/main/LICENSE';

  // Community & sharing links. Plain public pages opened in the browser, plus a
  // native share sheet - no account, login, or tracking. These are an optional
  // invitation, never a gate; every core feature works whether or not they are
  // ever tapped.
  static const String _communityUrl = 'https://reddit.com/r/Linthra';
  static const String _githubUrl = 'https://github.com/TheZupZup/Linthra';
  // "What's new" points at the latest GitHub release notes instead of copy
  // shipped in the app, so it never goes stale between builds.
  static const String _whatsNewUrl =
      'https://github.com/TheZupZup/Linthra/releases/latest';

  /// The invite handed to the system share sheet - the app's name, what it is,
  /// and its public GitHub page. No tracking parameters, nothing personal.
  static const String _shareMessage =
      'Linthra - a free, open-source, local-first music player. '
      'https://github.com/TheZupZup/Linthra';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // "Share Linthra" only appears where a native share sheet exists (Android);
    // off it, the row is simply omitted rather than offering an action that
    // can't run.
    final bool canShare = ref.watch(shareServiceProvider).isSupported;
    return SettingsDetailScaffold(
      title: context.l10n.settingsAboutTitle,
      children: <Widget>[
        const _BrandPanel(),
        const SizedBox(height: AppSpacing.md),
        const _BuildInfoCard(),
        const SizedBox(height: AppSpacing.md),
        Card(
          child: ListTile(
            leading: const Icon(Icons.auto_awesome_outlined),
            title: Text(context.l10n.settingsWelcomeTour),
            subtitle: Text(context.l10n.settingsWelcomeTourHint),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => context.push(AppRoutes.onboardingReplay),
          ),
        ),
        const SizedBox(height: AppSpacing.md),
        const SupportSection(),
        const SizedBox(height: AppSpacing.md),
        _CommunityCard(
          onJoinCommunity: () => _open(context, ref, _communityUrl),
          onShare: canShare ? () => _share(context, ref) : null,
          onOpenGitHub: () => _open(context, ref, _githubUrl),
          onOpenWhatsNew: () => _open(context, ref, _whatsNewUrl),
        ),
        const SizedBox(height: AppSpacing.md),
        _LinksCard(
          onOpenRepo: () => _open(context, ref, _repoUrl),
          onOpenReleases: () => _open(context, ref, _releasesUrl),
          onOpenLicense: () => _open(context, ref, _licenseUrl),
        ),
      ],
    );
  }

  /// Opens the system share sheet with the Linthra invite, falling back to a
  /// snackbar if the platform can't present it (the service never throws). The
  /// messenger is captured before the await so we don't touch [context] across
  /// an async gap.
  Future<void> _share(BuildContext context, WidgetRef ref) async {
    final AppLocalizations l10n = context.l10n;
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    final bool shared =
        await ref.read(shareServiceProvider).share(_shareMessage);
    if (!shared) {
      messenger.showSnackBar(
        SnackBar(content: Text(l10n.settingsShareFailed)),
      );
    }
  }

  /// Opens [url] in the browser, falling back to a snackbar if the platform
  /// can't (the launcher never throws). The messenger is captured before the
  /// await so we don't touch [context] across an async gap.
  Future<void> _open(BuildContext context, WidgetRef ref, String url) async {
    final AppLocalizations l10n = context.l10n;
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    final bool launched =
        await ref.read(externalLinkLauncherProvider).open(Uri.parse(url));
    if (!launched) {
      messenger.showSnackBar(
        SnackBar(content: Text(l10n.settingsLinkFailed)),
      );
    }
  }
}

/// The Linthra mark, name, and tagline - the same calm brand footer the old
/// settings screen carried, promoted to the top of the About page.
class _BrandPanel extends StatelessWidget {
  const _BrandPanel();

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final Color muted = theme.colorScheme.onSurface.withValues(alpha: 0.6);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: Row(
          children: <Widget>[
            const SelectedLinthraLogoMark(size: 48),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    AppInfo.name,
                    style: theme.textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.3,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    AppInfo.tagline,
                    style: theme.textTheme.bodySmall?.copyWith(color: muted),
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

/// Version and build details, read from [AppInfo] (the single in-app source of
/// truth, kept in lockstep with `pubspec.yaml`).
class _BuildInfoCard extends StatelessWidget {
  const _BuildInfoCard();

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Column(
        children: <Widget>[
          // AppInfo.version is a runtime getter, so this row can't be const.
          _InfoRow(
            icon: Icons.info_outline,
            label: context.l10n.settingsVersion,
            value: AppInfo.version,
          ),
          const Divider(height: 0),
          // Derived from AppInfo.version (the single source of truth) rather
          // than hardcoded, so the stable 0.1.8 build reads "Stable" and a
          // future pre-release reads its tier - never a stale "Alpha".
          _InfoRow(
            icon: Icons.flag_outlined,
            label: context.l10n.settingsReleaseChannel,
            value: AppInfo.releaseChannel,
          ),
        ],
      ),
    );
  }
}

/// A read-only label/value row inside the build-info card.
class _InfoRow extends StatelessWidget {
  const _InfoRow({
    required this.icon,
    required this.label,
    required this.value,
  });

  final IconData icon;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final Color muted = theme.colorScheme.onSurface.withValues(alpha: 0.6);
    return ListTile(
      leading: Icon(icon, color: theme.colorScheme.primary),
      title: Text(label),
      trailing: Text(
        value,
        style: theme.textTheme.bodyMedium?.copyWith(color: muted),
      ),
    );
  }
}

/// Optional community & sharing links.
///
/// Joining the community, opening GitHub, and "What's new" (the latest release)
/// open public pages in the browser; "Share Linthra" hands the system share
/// sheet a short invite. Everything here is voluntary and quiet - no popups, no account
/// or login, no tracking - an invitation, never a gate. The "Share Linthra" row
/// is shown only when [onShare] is non-null (a device with a native share
/// sheet); otherwise it is omitted.
class _CommunityCard extends StatelessWidget {
  const _CommunityCard({
    required this.onJoinCommunity,
    required this.onShare,
    required this.onOpenGitHub,
    required this.onOpenWhatsNew,
  });

  final VoidCallback onJoinCommunity;
  final VoidCallback? onShare;
  final VoidCallback onOpenGitHub;
  final VoidCallback onOpenWhatsNew;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Column(
        children: <Widget>[
          _LinkRow(
            icon: Icons.forum_outlined,
            label: context.l10n.settingsJoinCommunity,
            onTap: onJoinCommunity,
          ),
          if (onShare != null) ...<Widget>[
            const Divider(height: 0),
            _LinkRow(
              icon: Icons.share_outlined,
              label: context.l10n.settingsShareLinthra,
              trailingIcon: Icons.ios_share,
              onTap: onShare!,
            ),
          ],
          const Divider(height: 0),
          _LinkRow(
            icon: Icons.code_outlined,
            label: context.l10n.settingsGitHub,
            onTap: onOpenGitHub,
          ),
          const Divider(height: 0),
          _LinkRow(
            icon: Icons.new_releases_outlined,
            label: context.l10n.settingsWhatsNew,
            onTap: onOpenWhatsNew,
          ),
        ],
      ),
    );
  }
}

/// External project links, each opening in the browser.
class _LinksCard extends StatelessWidget {
  const _LinksCard({
    required this.onOpenRepo,
    required this.onOpenReleases,
    required this.onOpenLicense,
  });

  final VoidCallback onOpenRepo;
  final VoidCallback onOpenReleases;
  final VoidCallback onOpenLicense;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Column(
        children: <Widget>[
          _LinkRow(
            icon: Icons.code_outlined,
            label: context.l10n.settingsSourceCode,
            onTap: onOpenRepo,
          ),
          const Divider(height: 0),
          _LinkRow(
            icon: Icons.new_releases_outlined,
            label: context.l10n.settingsReleases,
            onTap: onOpenReleases,
          ),
          const Divider(height: 0),
          _LinkRow(
            icon: Icons.gavel_outlined,
            label: context.l10n.settingsLicense,
            onTap: onOpenLicense,
          ),
        ],
      ),
    );
  }
}

/// A single tappable link row inside a links card.
///
/// Defaults to the "open in browser" affordance; rows that do something else
/// (e.g. open the share sheet) pass their own [trailingIcon].
class _LinkRow extends StatelessWidget {
  const _LinkRow({
    required this.icon,
    required this.label,
    required this.onTap,
    this.trailingIcon = Icons.open_in_new,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final IconData trailingIcon;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final Color muted = theme.colorScheme.onSurface.withValues(alpha: 0.6);
    return ListTile(
      leading: Icon(icon, color: theme.colorScheme.primary),
      title: Text(label),
      trailing: Icon(trailingIcon, size: 18, color: muted),
      onTap: onTap,
    );
  }
}
