import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/dimens.dart';
import '../../../core/native/api/webdav.dart';
import '../../../l10n/l10n_context.dart';
import '../../../shared/widgets/confirm_dialog.dart';
import '../../../shared/widgets/settings_card_title.dart';
import '../source/disconnect_button.dart';
import '../source/server_check.dart';
import 'webdav_certificate_dialog.dart';
import 'webdav_folder_picker.dart';
import 'webdav_settings_controller.dart';
import 'webdav_settings_state.dart';
import 'webdav_sync_controller.dart';
import 'webdav_sync_state.dart';

/// The WebDAV / NAS connection card: sign-in, then the choice of the folder
/// with the music.
///
/// It owns the text fields and the questions asked along the way; everything
/// else is [WebDavSettingsController]'s. The password leaves the field as
/// soon as it has been used.
class WebDavSettingsSection extends ConsumerStatefulWidget {
  const WebDavSettingsSection({super.key});

  @override
  ConsumerState<WebDavSettingsSection> createState() =>
      _WebDavSettingsSectionState();
}

class _WebDavSettingsSectionState extends ConsumerState<WebDavSettingsSection> {
  final TextEditingController _address = TextEditingController();
  final TextEditingController _username = TextEditingController();
  final TextEditingController _password = TextEditingController();
  bool _obscurePassword = true;

  WebDavSettingsController get _controller =>
      ref.read(webDavSettingsControllerProvider.notifier);

  @override
  void initState() {
    super.initState();
    _address.addListener(_onAddressChanged);
  }

  void _onAddressChanged() => setState(() {});

  @override
  void dispose() {
    _address.dispose();
    _username.dispose();
    _password.dispose();
    super.dispose();
  }

  /// A server can be open to anyone, so the address is all it takes.
  bool get _canConnect => _address.text.trim().isNotEmpty;

  /// Connects, and asks the user what only they can decide on the way. Each
  /// yes goes with the address it was given for.
  Future<void> _connect() async {
    FocusScope.of(context).unfocus();
    final String url = _address.text;
    final String username = _username.text;
    final String password = _password.text;
    bool allowCleartext = false;
    String? trustedCertificate;
    while (true) {
      final WebDavConnectResult result = await _controller.connect(
        url: url,
        username: username,
        password: password,
        allowCleartext: allowCleartext,
        trustedCertificate: trustedCertificate,
      );
      if (!mounted) return;
      switch (result) {
        case WebDavConnectResult.connected:
          _password.clear();
          await _chooseFolder();
          return;
        case WebDavConnectResult.failed:
          return;
        case WebDavConnectResult.needsCleartextConsent:
          if (!await showConfirmDialog(
            context,
            title: context.l10n.providerWebDavCleartextTitle,
            message: context.l10n.providerWebDavCleartextMessage,
            confirmLabel: context.l10n.providerWebDavCleartextConfirm,
          )) {
            return;
          }
          allowCleartext = true;
        case WebDavConnectResult.needsCertificateTrust:
          final WebdavCertificate? certificate = _controller.refusedCertificate;
          if (certificate == null ||
              !await showWebDavCertificateDialog(context, certificate)) {
            return;
          }
          trustedCertificate = certificate.sha256;
      }
      if (!mounted) return;
    }
  }

  Future<void> _chooseFolder() async {
    final WebDavFolderChoice? choice = await showWebDavFolderPicker(
      context,
      openFolder: _controller.openFolder,
    );
    if (choice == null || !mounted) return;
    await _controller.chooseMusicFolder(choice.path, label: choice.label);
  }

  /// Lets go of a connection that isn't made. The fields stay as typed, so
  /// trying again is one tap.
  Future<void> _disconnect() => _controller.clear();

  Future<void> _signOut() {
    _address.clear();
    _username.clear();
    _password.clear();
    return _controller.clear();
  }

  @override
  Widget build(BuildContext context) {
    final WebDavSettingsState state =
        ref.watch(webDavSettingsControllerProvider);
    final ThemeData theme = Theme.of(context);
    final String? message = state.errorMessage ?? state.statusMessage;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            SettingsCardTitle(
              icon: Icons.storage_outlined,
              title: context.l10n.providerWebDavName,
            ),
            const SizedBox(height: AppSpacing.xs),
            Text(
              context.l10n.providerWebDavIntro,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: AppSpacing.md),
            if (state.isConnected)
              _ConnectedView(
                state: state,
                onChooseFolder: _chooseFolder,
                onSignOut: _signOut,
              )
            else
              _form(state),
            if (message != null) ...<Widget>[
              const SizedBox(height: AppSpacing.md),
              _StatusLine(
                message: message,
                isError: state.errorMessage != null,
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _form(WebDavSettingsState state) {
    final bool busy = state.isBusy;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        TextField(
          controller: _address,
          enabled: !busy,
          keyboardType: TextInputType.url,
          autocorrect: false,
          textInputAction: TextInputAction.next,
          decoration: InputDecoration(
            labelText: context.l10n.providerWebDavAddress,
            hintText: 'https://music.example.com/dav',
            helperText: context.l10n.providerWebDavAddressHelp,
            helperMaxLines: 3,
            prefixIcon: const Icon(Icons.storage_outlined),
          ),
        ),
        const SizedBox(height: AppSpacing.sm),
        TextField(
          controller: _username,
          enabled: !busy,
          autocorrect: false,
          textInputAction: TextInputAction.next,
          decoration: InputDecoration(
            labelText: context.l10n.providerWebDavUsername,
            prefixIcon: const Icon(Icons.person_outline),
          ),
        ),
        const SizedBox(height: AppSpacing.sm),
        TextField(
          controller: _password,
          enabled: !busy,
          obscureText: _obscurePassword,
          autocorrect: false,
          // Keeps the password out of what the keyboard learns, also while
          // it is shown.
          enableSuggestions: false,
          textInputAction: TextInputAction.done,
          onSubmitted: (_canConnect && !busy) ? (_) => _connect() : null,
          decoration: InputDecoration(
            labelText: context.l10n.providerPassword,
            helperText: context.l10n.providerWebDavPasswordNote,
            helperMaxLines: 4,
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
        FilledButton(
          onPressed: (_canConnect && !busy) ? _connect : null,
          child: busy
              ? const SizedBox.square(
                  dimension: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Text(context.l10n.providerConnect),
        ),
        if (state.canDisconnect) ...<Widget>[
          const SizedBox(height: AppSpacing.sm),
          DisconnectButton(onPressed: _disconnect),
        ],
      ],
    );
  }
}

/// Which server, which folder, and the way out.
class _ConnectedView extends StatelessWidget {
  const _ConnectedView({
    required this.state,
    required this.onChooseFolder,
    required this.onSignOut,
  });

  final WebDavSettingsState state;
  final VoidCallback onChooseFolder;
  final VoidCallback onSignOut;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final TextStyle? small = theme.textTheme.bodySmall;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Row(
          children: <Widget>[
            Consumer(
              builder: (BuildContext context, WidgetRef ref, _) =>
                  ServerCheckIcon(
                availability:
                    ref.watch(serverCheckProvider(CheckedServer.webdav)),
              ),
            ),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    state.username.isEmpty
                        ? context.l10n.providerWebDavNoAccount
                        : context.l10n.providerSignedInAs(state.username),
                    style: theme.textTheme.titleSmall,
                  ),
                  Text(
                    state.address!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: small?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  if (state.trustsOwnCertificate)
                    Text(
                      context.l10n.providerWebDavOwnCertificate,
                      style: small,
                    ),
                  Text(
                    context.l10n.providerWebDavMusicFolder(
                      state.musicFolder.isEmpty
                          ? context.l10n.providerWebDavEverything
                          : state.musicFolder,
                    ),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: small,
                  ),
                ],
              ),
            ),
          ],
        ),
        const ServerCheckNotice(server: CheckedServer.webdav),
        const SizedBox(height: AppSpacing.md),
        const _SyncView(),
        const SizedBox(height: AppSpacing.sm),
        OutlinedButton.icon(
          onPressed: onChooseFolder,
          icon: const Icon(Icons.folder_open_outlined),
          label: Text(context.l10n.providerWebDavChooseFolder),
        ),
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

/// The library sync: its button, and how the last one went.
class _SyncView extends ConsumerWidget {
  const _SyncView();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final WebDavSyncState sync = ref.watch(webDavSyncControllerProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        FilledButton.icon(
          onPressed: sync.isSyncing
              ? null
              : ref.read(webDavSyncControllerProvider.notifier).sync,
          icon: sync.isSyncing
              ? const SizedBox.square(
                  dimension: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.sync_outlined),
          label: Text(
            sync.isSyncing
                ? context.l10n.providerSyncing
                : context.l10n.providerSyncLibrary,
          ),
        ),
        if (sync.message case final String message) ...<Widget>[
          const SizedBox(height: AppSpacing.sm),
          _StatusLine(message: message, isError: sync.isError),
        ],
      ],
    );
  }
}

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
      children: <Widget>[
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
