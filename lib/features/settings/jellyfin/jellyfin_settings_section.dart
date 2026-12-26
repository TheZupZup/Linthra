import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/dimens.dart';
import '../../../core/sources/jellyfin/jellyfin_server_capabilities.dart';
import '../../../core/sources/source_availability.dart';
import '../../../l10n/app_localizations.dart';
import '../../../l10n/l10n_context.dart';
import '../../../shared/widgets/neutral_button_style.dart';
import '../../../shared/widgets/settings_card_title.dart';
import '../../library/remote_library_refresher.dart';
import '../source/disconnect_button.dart';
import '../source/server_check.dart';
import 'jellyfin_availability_controller.dart';
import 'jellyfin_settings_controller.dart';
import 'jellyfin_settings_state.dart';
import 'jellyfin_sync_controller.dart';
import 'jellyfin_sync_state.dart';

/// The Jellyfin connection card on the Settings screen.
///
/// Owns the text fields (URL / username / password) but nothing else: every
/// action is forwarded to [JellyfinSettingsController], and everything rendered
/// comes from [JellyfinSettingsState]. The widget never touches HTTP or storage
/// directly, and the password is cleared from memory as soon as it's used.
class JellyfinSettingsSection extends ConsumerStatefulWidget {
  const JellyfinSettingsSection({super.key});

  @override
  ConsumerState<JellyfinSettingsSection> createState() =>
      _JellyfinSettingsSectionState();
}

class _JellyfinSettingsSectionState
    extends ConsumerState<JellyfinSettingsSection> {
  final TextEditingController _urlController = TextEditingController();
  final TextEditingController _usernameController = TextEditingController();
  final TextEditingController _passwordController = TextEditingController();
  bool _obscurePassword = true;

  @override
  void initState() {
    super.initState();
    // Rebuild as the user types so the Test/Sign-in buttons can enable/disable.
    _urlController.addListener(_onFieldChanged);
    _usernameController.addListener(_onFieldChanged);
    // Opening the connection screen reconciles server playlists/favourites
    // (throttled, best-effort, shared with the other providers) so they're
    // current without a manual sync.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ref.read(remoteLibraryRefresherProvider).refresh();
    });
  }

  void _onFieldChanged() => setState(() {});

  @override
  void dispose() {
    _urlController.dispose();
    _usernameController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  bool get _canTest => _urlController.text.trim().isNotEmpty;

  bool get _canSignIn =>
      _urlController.text.trim().isNotEmpty &&
      _usernameController.text.trim().isNotEmpty;

  Future<void> _test() async {
    FocusScope.of(context).unfocus();
    await ref
        .read(jellyfinSettingsControllerProvider.notifier)
        .testConnection(_urlController.text);
  }

  Future<void> _signIn() async {
    FocusScope.of(context).unfocus();
    final bool ok =
        await ref.read(jellyfinSettingsControllerProvider.notifier).signIn(
              url: _urlController.text,
              username: _usernameController.text,
              password: _passwordController.text,
            );
    // Don't keep the password in memory once it's been exchanged for a token.
    if (ok) {
      _passwordController.clear();
    }
  }

  /// Lets go of a connection that isn't signed in. The fields stay as typed,
  /// so trying again is one tap.
  Future<void> _disconnect() =>
      ref.read(jellyfinSettingsControllerProvider.notifier).clear();

  Future<void> _signOut() async {
    await ref.read(jellyfinSettingsControllerProvider.notifier).clear();
    if (!mounted) return;
    _urlController.clear();
    _usernameController.clear();
    _passwordController.clear();
  }

  Future<void> _sync() async {
    await ref.read(jellyfinSyncControllerProvider.notifier).sync();
  }

  /// Copies a secret-free diagnostics report to the clipboard so the user can
  /// paste it into a bug report. The report is assembled by the controller and,
  /// by construction, carries no token, password, or full authenticated URL.
  Future<void> _copyDiagnostics() async {
    final String report =
        ref.read(jellyfinSettingsControllerProvider.notifier).diagnosticsReport(
              // The live probe result, so a saved session for a server the device
              // can't currently reach reports that instead of "connected".
              availability: ref.read(jellyfinAvailabilityProvider).status,
            );
    await Clipboard.setData(ClipboardData(text: report));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(context.l10n.providerJellyfinDiagCopied),
      ),
    );
  }

  /// The line explaining that a *configured* server can't be reached right now,
  /// or `null` when there's nothing to explain.
  ///
  /// This is what closes the loop for the user: without it, Jellyfin
  /// tracks quietly leaving the library would look like data loss. It says
  /// plainly that nothing was deleted and that the music comes back on its own,
  /// so nobody reaches for "sign out" to get a usable library again.
  static String? _availabilityNotice(
    AppLocalizations l10n,
    SourceAvailability availability,
  ) {
    switch (availability) {
      case SourceAvailability.unreachable:
        return l10n.providerJellyfinUnreachable;
      case SourceAvailability.authenticationError:
        return l10n.providerJellyfinRejected;
      case SourceAvailability.available:
      case SourceAvailability.checking:
      case SourceAvailability.notConfigured:
        return null;
    }
  }

  /// Show the diagnostics action once there's something worth reporting: a live
  /// connection, a successful test, or a failure the user might want to share.
  bool _showDiagnostics(JellyfinSettingsState state) =>
      state.isConnected ||
      state.phase == JellyfinConnectionPhase.tested ||
      state.errorMessage != null;

  @override
  Widget build(BuildContext context) {
    final JellyfinSettingsState state =
        ref.watch(jellyfinSettingsControllerProvider);
    final JellyfinSyncState syncState =
        ref.watch(jellyfinSyncControllerProvider);
    // Why the library looks short right now. Only shown for a *proven* failure,
    // so a connection that is merely being re-checked says nothing.
    final String? availabilityNotice = _availabilityNotice(
      context.l10n,
      ref.watch(jellyfinAvailabilityProvider).status,
    );
    final ThemeData theme = Theme.of(context);

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SettingsCardTitle(
                icon: Icons.cloud_outlined,
                title: context.l10n.providerJellyfinName),
            const SizedBox(height: AppSpacing.xs),
            Text(
              context.l10n.providerJellyfinIntro,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            if (state.isConnected)
              _ConnectedView(
                state: state,
                syncState: syncState,
                onSync: (state.isBusy || syncState.isSyncing) ? null : _sync,
                onSignOut: _signOut,
              )
            else
              _buildForm(theme, state),
            if (state.isConnected && availabilityNotice != null) ...[
              const SizedBox(height: AppSpacing.md),
              _StatusLine(message: availabilityNotice, isError: true),
            ],
            if (state.errorMessage != null) ...[
              const SizedBox(height: AppSpacing.md),
              _StatusLine(message: state.errorMessage!, isError: true),
            ] else if (state.statusMessage != null) ...[
              const SizedBox(height: AppSpacing.md),
              _StatusLine(message: state.statusMessage!, isError: false),
            ],
            if (_showDiagnostics(state)) ...[
              const SizedBox(height: AppSpacing.xs),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: _copyDiagnostics,
                  icon: const Icon(Icons.bug_report_outlined, size: 18),
                  label: Text(context.l10n.providerJellyfinCopyDiag),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildForm(ThemeData theme, JellyfinSettingsState state) {
    final bool busy = state.isBusy;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: _urlController,
          enabled: !busy,
          keyboardType: TextInputType.url,
          autocorrect: false,
          textInputAction: TextInputAction.next,
          decoration: InputDecoration(
            labelText: context.l10n.providerServerUrl,
            hintText: context.l10n.providerServerUrlHint,
            prefixIcon: const Icon(Icons.dns_outlined),
          ),
        ),
        const SizedBox(height: AppSpacing.sm),
        TextField(
          controller: _usernameController,
          enabled: !busy,
          autocorrect: false,
          textInputAction: TextInputAction.next,
          decoration: InputDecoration(
            labelText: context.l10n.providerUsername,
            prefixIcon: const Icon(Icons.person_outline),
          ),
        ),
        const SizedBox(height: AppSpacing.sm),
        TextField(
          controller: _passwordController,
          enabled: !busy,
          obscureText: _obscurePassword,
          autocorrect: false,
          // Keep the password out of the keyboard's suggestion/learning store
          // even while it is revealed via the eye toggle.
          enableSuggestions: false,
          textInputAction: TextInputAction.done,
          onSubmitted: (_canSignIn && !busy) ? (_) => _signIn() : null,
          decoration: InputDecoration(
            labelText: context.l10n.providerPassword,
            prefixIcon: const Icon(Icons.lock_outline),
            suffixIcon: IconButton(
              icon: Icon(
                _obscurePassword
                    ? Icons.visibility_outlined
                    : Icons.visibility_off_outlined,
              ),
              tooltip: _obscurePassword
                  ? context.l10n.providerShowPassword
                  : context.l10n.providerHidePassword,
              onPressed: () =>
                  setState(() => _obscurePassword = !_obscurePassword),
            ),
          ),
        ),
        const SizedBox(height: AppSpacing.md),
        Row(
          children: [
            Expanded(
              child: OutlinedButton(
                onPressed: (_canTest && !busy) ? _test : null,
                child: _ButtonLabel(
                  label: context.l10n.providerTestConnection,
                  busy: state.phase == JellyfinConnectionPhase.testing,
                ),
              ),
            ),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: FilledButton(
                onPressed: (_canSignIn && !busy) ? _signIn : null,
                child: _ButtonLabel(
                  label: context.l10n.providerSignIn,
                  busy: state.phase == JellyfinConnectionPhase.signingIn,
                ),
              ),
            ),
          ],
        ),
        if (state.canDisconnect) ...[
          const SizedBox(height: AppSpacing.sm),
          DisconnectButton(onPressed: _disconnect),
        ],
      ],
    );
  }
}

/// The summary shown once a session exists: which server/user, plus the action
/// to sign out and clear the saved settings.
class _ConnectedView extends StatelessWidget {
  const _ConnectedView({
    required this.state,
    required this.syncState,
    required this.onSync,
    required this.onSignOut,
  });

  final JellyfinSettingsState state;
  final JellyfinSyncState syncState;
  final VoidCallback? onSync;
  final VoidCallback onSignOut;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final String title =
        (state.serverName != null && state.serverName!.isNotEmpty)
            ? state.serverName!
            : context.l10n.providerConnected;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Consumer(
              builder: (BuildContext context, WidgetRef ref, _) =>
                  ServerCheckIcon(
                availability:
                    ref.watch(serverCheckProvider(CheckedServer.jellyfin)),
              ),
            ),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: theme.textTheme.titleSmall),
                  if (state.username != null && state.username!.isNotEmpty)
                    Text(
                      context.l10n.providerSignedInAs(state.username ?? ''),
                      style: theme.textTheme.bodySmall,
                    ),
                  if (state.baseUrl != null)
                    Text(
                      state.baseUrl!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  if (state.serverVersion != null &&
                      state.serverVersion!.isNotEmpty)
                    Text(
                      _serverVersionLine(context.l10n, state),
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
        if (state.serverVersion != null &&
            jellyfinServerSupportFor(state.serverVersion) ==
                JellyfinServerSupport.untested) ...[
          const SizedBox(height: AppSpacing.sm),
          _StatusLine(
            message: context.l10n.providerJellyfinOld,
            isError: false,
          ),
        ],
        if (state.serverVersion != null &&
            jellyfinServerSupportFor(state.serverVersion) ==
                JellyfinServerSupport.newerUntested) ...[
          const SizedBox(height: AppSpacing.sm),
          _StatusLine(
            message: context.l10n.providerJellyfinNew,
            isError: false,
          ),
        ],
        const SizedBox(height: AppSpacing.md),
        // The manual "Sync library" stays available at all times (disabled only
        // while a sync is running). After sign-in the first sync starts on its
        // own down the same path, so this button doubles as the on-demand
        // refresh - and, after a failure, the retry below points back to it.
        FilledButton.tonalIcon(
          style: neutralButtonStyle(context),
          onPressed: onSync,
          icon: syncState.isSyncing
              ? const SizedBox.square(
                  dimension: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.sync_outlined),
          label: Text(syncState.isSyncing
              ? context.l10n.providerSyncing
              : context.l10n.providerSyncLibrary),
        ),
        if (syncState.isError) ...[
          const SizedBox(height: AppSpacing.sm),
          // Keep the connection plainly intact ("you're still signed in"), then
          // the specific, secret-free reason from the sync controller. For a
          // rejected session we frame it as "needs refreshing" and point at
          // sign-in; when the server is reachable but the library sync failed we
          // reassure the existing library is intact; every other failure is
          // transient and offers Retry.
          _StatusLine(
            message: syncState.needsSignIn
                ? context.l10n.providerJellyfinRefresh
                : syncState.connectionOkButSyncFailed
                    ? context.l10n.providerSyncUnfinishedKept
                    : context.l10n.providerSyncUnfinished,
            isError: true,
          ),
          if (syncState.message != null) ...[
            const SizedBox(height: AppSpacing.xs),
            _StatusLine(message: syncState.message!, isError: true),
          ],
          const SizedBox(height: AppSpacing.sm),
          // A rejected session won't be fixed by re-running the same sync, so
          // point at the "Sign out & clear" action below instead of a Retry
          // that would just fail again. Every other failure is transient.
          if (!syncState.needsSignIn)
            Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton.icon(
                onPressed: onSync,
                icon: const Icon(Icons.refresh, size: 18),
                label: Text(context.l10n.providerRetrySync),
              ),
            ),
        ] else if (syncState.message != null) ...[
          // Syncing ("Syncing your Jellyfin library…") or the success summary
          // ("Synced N tracks…", possibly "Some items could not be synced");
          // both read as friendly status, not an error.
          const SizedBox(height: AppSpacing.sm),
          _StatusLine(message: syncState.message!, isError: false),
        ],
        const SizedBox(height: AppSpacing.sm),
        OutlinedButton.icon(
          onPressed: onSignOut,
          icon: const Icon(Icons.logout_outlined),
          label: Text(context.l10n.providerSignOutClear),
        ),
      ],
    );
  }
}

/// `Jellyfin {version}` plus the product name when the server reported one.
String _serverVersionLine(
  AppLocalizations l10n,
  JellyfinSettingsState state,
) {
  final StringBuffer line =
      StringBuffer(l10n.providerJellyfinVersion(state.serverVersion ?? ''));
  final String? product = state.productName;
  if (product != null && product.isNotEmpty && product != 'Jellyfin Server') {
    line.write(' · $product');
  }
  return line.toString();
}

/// A button label that swaps to a small spinner while its action runs.
class _ButtonLabel extends StatelessWidget {
  const _ButtonLabel({required this.label, required this.busy});

  final String label;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    if (!busy) {
      return Text(label);
    }
    return const SizedBox.square(
      dimension: 18,
      child: CircularProgressIndicator(strokeWidth: 2),
    );
  }
}

/// A friendly one-line status or error message under the form.
class _StatusLine extends StatelessWidget {
  const _StatusLine({required this.message, required this.isError});

  final String message;
  final bool isError;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final Color color =
        isError ? theme.colorScheme.error : theme.colorScheme.onSurfaceVariant;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(
          isError ? Icons.error_outline : Icons.info_outline,
          size: 18,
          color: color,
        ),
        const SizedBox(width: AppSpacing.sm),
        Expanded(
          child: Text(
            message,
            style: theme.textTheme.bodySmall?.copyWith(color: color),
          ),
        ),
      ],
    );
  }
}
