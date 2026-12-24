import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/dimens.dart';
import '../../../core/platform/host_platform.dart';
import '../../../core/sources/local/android_media_library.dart';
import '../../../core/sources/local/folder_location.dart';
import '../../../core/sources/local/local_music_roots.dart';
import '../../../core/sources/local/local_root_fault.dart';
import '../../../core/sources/local/local_scan_report.dart';
import '../../../data/repositories/host_platform_provider.dart';
import '../../../l10n/app_localizations.dart';
import '../../../l10n/l10n_context.dart';
import '../../library/library_providers.dart';
import '../../library/local_root_problem.dart';
import '../../library/local_scan_report_provider.dart';
import '../../library/selected_folder_controller.dart';
import '../../library/widgets/local_root_problem_panel.dart';
import 'local_music_controller.dart';

/// Settings home for music already stored on the device.
///
/// Android deliberately exposes two privacy levels: device-wide MediaStore
/// access, or a targeted SAF folder grant. Android 13+ names the device-wide
/// runtime permission "Music and audio"; Android 12 and older use the legacy
/// shared-storage read permission instead. The UI states that distinction so
/// no local access is a "ghost" setting.
class LocalMusicSettingsSection extends ConsumerWidget {
  const LocalMusicSettingsSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ThemeData theme = Theme.of(context);
    final Color muted = theme.colorScheme.onSurface.withValues(alpha: 0.6);
    final List<String> folders =
        ref.watch(selectedFolderControllerProvider).valueOrNull ?? <String>[];
    final LocalScanReport? report = ref.watch(localScanReportProvider);
    final LocalMusicActionState action =
        ref.watch(localMusicControllerProvider);
    // Not just "is it reachable?" but "what is wrong with it?", so a folder
    // that went away gets the recovery that actually applies instead of one
    // sentence covering three different problems.
    final Map<String, LocalRootFault> faults =
        ref.watch(localRootFaultsProvider);
    final bool hasFolder = folders.isNotEmpty;
    final HostPlatform host = ref.watch(hostPlatformProvider);
    final FolderLocation? location =
        hasFolder ? FolderLocation.parse(folders.first) : null;
    final AndroidMusicPermissionStatus? musicPermission = host.isAndroid
        ? ref.watch(androidMusicPermissionStatusProvider).valueOrNull
        : null;
    final LocalMusicController controller =
        ref.read(localMusicControllerProvider.notifier);

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(
                  Icons.folder_special_outlined,
                  color: theme.colorScheme.primary,
                ),
                const SizedBox(width: AppSpacing.sm),
                Text(context.l10n.providerLocalName,
                    style: theme.textTheme.titleMedium),
              ],
            ),
            const SizedBox(height: AppSpacing.xs),
            Text(
              _blurbFor(context.l10n, host),
              style: theme.textTheme.bodySmall?.copyWith(color: muted),
            ),
            if (host.isAndroid) ...[
              const SizedBox(height: AppSpacing.md),
              _AndroidPrivacyStatus(
                permission: musicPermission,
                location: location,
                onOpenSettings: controller.openAndroidPermissions,
                onRefresh: controller.refreshAndroidPermissionStatus,
              ),
            ],
            const SizedBox(height: AppSpacing.md),
            if (hasFolder)
              _SelectedFoldersView(
                folders: folders,
                faults: faults,
                report: report,
                host: host,
                // While a command is in flight the card's own actions are a
                // spinner, and these must go the same way: a second Retry, a
                // second folder chooser or a Remove landing on top of the
                // first would race it, and the scan that lost the race would
                // still be the one reporting.
                onRetry: action.busy ? null : controller.retryFolder,
                onReselect: action.busy ? null : controller.reselectFolder,
                onConfirmEmpty:
                    action.busy ? null : controller.confirmFolderEmpty,
                // Android's device-wide library is a mode, not a folder:
                // "Forget local music" is how it goes.
                onRemove:
                    action.busy || (location?.isAndroidMediaStore ?? false)
                        ? null
                        : controller.removeFolder,
              )
            else
              Text(
                context.l10n.localNoSource,
                style: theme.textTheme.bodyMedium?.copyWith(color: muted),
              ),
            const SizedBox(height: AppSpacing.md),
            if (action.busy)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: AppSpacing.sm),
                child: Center(
                  child: SizedBox.square(
                    dimension: 22,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                ),
              )
            else if (hasFolder)
              _FolderActions(
                onRescan: controller.rescan,
                onChange: controller.pickFolder,
                // Not beside the device-wide library, which already holds
                // every folder.
                onAdd:
                    location!.isAndroidMediaStore ? null : controller.addFolder,
                onForget: controller.forget,
                onUseAllDeviceMusic:
                    host.isAndroid && !location.isAndroidMediaStore
                        ? controller.useAllDeviceMusic
                        : null,
                host: host,
              )
            else if (host.isAndroid)
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  FilledButton.icon(
                    onPressed: controller.useAllDeviceMusic,
                    icon: const Icon(Icons.library_music_outlined),
                    label: Text(context.l10n.providerLocalAll),
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  OutlinedButton.icon(
                    onPressed: controller.pickFolder,
                    icon: const Icon(Icons.create_new_folder_outlined),
                    label: Text(context.l10n.providerSelectFolder),
                  ),
                ],
              )
            else
              FilledButton.icon(
                onPressed: controller.pickFolder,
                icon: const Icon(Icons.create_new_folder_outlined),
                label: Text(context.l10n.providerSelectFolder),
              ),
            if (action.message != null) ...[
              const SizedBox(height: AppSpacing.sm),
              _StatusLine(message: action.message!, isError: action.isError),
            ],
          ],
        ),
      ),
    );
  }
}

String _blurbFor(AppLocalizations l10n, HostPlatform host) {
  if (host.isAndroid) {
    return l10n.localBlurbAndroid;
  }
  return l10n.localBlurbDesktop;
}

class _AndroidPrivacyStatus extends StatelessWidget {
  const _AndroidPrivacyStatus({
    required this.permission,
    required this.location,
    required this.onOpenSettings,
    required this.onRefresh,
  });

  final AndroidMusicPermissionStatus? permission;
  final FolderLocation? location;
  final VoidCallback onOpenSettings;
  final VoidCallback onRefresh;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final Color muted = theme.colorScheme.onSurface.withValues(alpha: 0.6);
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border.all(color: theme.colorScheme.outlineVariant),
        borderRadius: BorderRadius.circular(AppRadii.md),
      ),
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.sm),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(context.l10n.localPrivacy, style: theme.textTheme.titleSmall),
            const SizedBox(height: AppSpacing.xs),
            Text(
              context.l10n
                  .localAccessLine(_permissionLabel(context.l10n, permission)),
              style: theme.textTheme.bodyMedium,
            ),
            const SizedBox(height: AppSpacing.xs),
            Text(
              _accessExplanation(context.l10n, location),
              style: theme.textTheme.bodySmall?.copyWith(color: muted),
            ),
            const SizedBox(height: AppSpacing.xs),
            Wrap(
              spacing: AppSpacing.sm,
              children: [
                TextButton(
                  onPressed: onOpenSettings,
                  child: Text(context.l10n.localAndroidSettings),
                ),
                TextButton(
                  onPressed: onRefresh,
                  child: Text(context.l10n.localRefreshStatus),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  static String _permissionLabel(
    AppLocalizations l10n,
    AndroidMusicPermissionStatus? status,
  ) {
    switch (status) {
      case AndroidMusicPermissionStatus.allowed:
        return l10n.localPermAllowed;
      case AndroidMusicPermissionStatus.denied:
        return l10n.localPermDenied;
      case AndroidMusicPermissionStatus.notRequested:
        return l10n.localPermNotRequested;
      case AndroidMusicPermissionStatus.unavailable:
        return l10n.localPermUnavailable;
      case null:
        return l10n.localPermChecking;
    }
  }

  static String _accessExplanation(
    AppLocalizations l10n,
    FolderLocation? location,
  ) {
    if (location?.isAndroidMediaStore ?? false) {
      return l10n.localAccessMediaStore;
    }
    if (location?.isContentUri ?? false) {
      return l10n.localAccessSaf;
    }
    return l10n.localAccessNote;
  }
}

/// The folders the user has selected, one row each, with the access problems
/// attached to the folder they belong to rather than to the library as a whole.
class _SelectedFoldersView extends StatelessWidget {
  const _SelectedFoldersView({
    required this.folders,
    required this.faults,
    required this.report,
    required this.host,
    this.onRetry,
    this.onReselect,
    this.onRemove,
    this.onConfirmEmpty,
  });

  final List<String> folders;

  /// Why each unreachable folder is unreachable. A folder that is fine, and one
  /// nothing has answered for yet, are simply absent.
  final Map<String, LocalRootFault> faults;
  final LocalScanReport? report;
  final HostPlatform host;

  /// The three ways out of a folder problem. Null while another local-music
  /// command is running: the folder is being worked on, so it is not also
  /// something to act on.
  final void Function(String folder)? onRetry;
  final void Function(String folder)? onReselect;
  final void Function(String folder)? onRemove;

  /// The way out of a folder found empty while the library has music from it,
  /// when the user emptied it on purpose.
  final void Function(String folder)? onConfirmEmpty;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (folders.length > 1) ...[
          Text(
            '${folders.length} folders',
            style: theme.textTheme.titleSmall,
          ),
          const SizedBox(height: AppSpacing.xs),
        ],
        for (final String folder in folders)
          Padding(
            padding: const EdgeInsets.only(bottom: AppSpacing.xs),
            child: _SelectedFolderRow(
              location: FolderLocation.parse(folder),
              // Faults are keyed by the canonical spelling; the selection is
              // whatever was stored. A folder saved as "/media/usb/Music/"
              // would otherwise look perfectly healthy while its drive is out,
              // with none of the ways to fix it on screen.
              fault: faults[LocalMusicRoots.canonicalize(folder)],
              onRetry: onRetry == null ? null : () => onRetry!(folder),
              onReselect: onReselect == null ? null : () => onReselect!(folder),
              onRemove: onRemove == null ? null : () => onRemove!(folder),
              onConfirmEmpty:
                  onConfirmEmpty == null ? null : () => onConfirmEmpty!(folder),
            ),
          ),
        if (report != null) ...[
          const SizedBox(height: AppSpacing.sm),
          _ScanSummary(report: report!, host: host),
        ],
      ],
    );
  }
}

class _SelectedFolderRow extends StatelessWidget {
  const _SelectedFolderRow({
    required this.location,
    required this.fault,
    this.onRetry,
    this.onReselect,
    this.onRemove,
    this.onConfirmEmpty,
  });

  final FolderLocation location;

  /// Why this folder cannot be read right now, or null when it can.
  final LocalRootFault? fault;
  final VoidCallback? onRetry;
  final VoidCallback? onReselect;
  final VoidCallback? onRemove;
  final VoidCallback? onConfirmEmpty;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final Color muted = theme.colorScheme.onSurface.withValues(alpha: 0.6);
    final bool isDeviceLibrary = location.isAndroidMediaStore;
    final LocalRootFault? fault = this.fault;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              isDeviceLibrary
                  ? Icons.library_music_outlined
                  : Icons.folder_outlined,
              size: 20,
              color: muted,
            ),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: Text(
                location.displayLabel,
                style: theme.textTheme.bodyMedium,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            // The compact remove affordance for a folder that is *fine*. A
            // folder with a problem gets the full panel below instead, where
            // Remove sits next to the two fixes that do not throw anything
            // away. So the same row never offers two Removes.
            if (onRemove != null && fault == null)
              IconButton(
                onPressed: onRemove,
                icon: const Icon(Icons.close, size: 18),
                tooltip: context.l10n.localRemoveFolder,
              ),
          ],
        ),
        if (fault != null) ...[
          const SizedBox(height: AppSpacing.xs),
          LocalRootProblemPanel(
            presentation: localRootProblemPresentation(
              context.l10n,
              fault,
              location: location,
            ),
            dense: true,
            onRetry: onRetry,
            onReselect: onReselect,
            onRemove: onRemove,
            onConfirmEmpty: onConfirmEmpty,
          ),
        ],
      ],
    );
  }
}

/// The recap of the last scan.
///
/// It describes *the scan the report came from*, not whatever source happens to
/// be selected right now: trying device-wide mode and failing leaves the old
/// folder selected while the newest report is a MediaStore one, and telling
/// that user to reselect a folder Linthra never scanned would be nonsense. So
/// the source kind is read off the report itself.
class _ScanSummary extends StatelessWidget {
  const _ScanSummary({required this.report, required this.host});

  final LocalScanReport report;
  final HostPlatform host;

  bool get isDeviceLibrary => report.isDeviceLibrary;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final Color muted = theme.colorScheme.onSurface.withValues(alpha: 0.6);
    final String? counts =
        report.hadError ? null : _counts(context.l10n, report);
    final String? hint = _hint(context.l10n, report, host, isDeviceLibrary);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          _headline(context.l10n, report, isDeviceLibrary),
          style: theme.textTheme.bodyMedium,
        ),
        if (counts != null) ...[
          const SizedBox(height: AppSpacing.xs),
          Text(
            counts,
            style: theme.textTheme.bodySmall?.copyWith(color: muted),
          ),
        ],
        if (hint != null) ...[
          const SizedBox(height: AppSpacing.xs),
          _ScanHintLine(message: hint),
        ],
      ],
    );
  }

  static String _headline(
    AppLocalizations l10n,
    LocalScanReport report,
    bool isDeviceLibrary,
  ) {
    if (report.hadError) return l10n.localScanFailed;
    if (report.importedTracks > 0) {
      return l10n.localScanAdded(report.importedTracks);
    }
    return isDeviceLibrary ? l10n.localScanNoMusic : l10n.localScanNoTracks;
  }

  static String _counts(AppLocalizations l10n, LocalScanReport report) {
    final List<String> parts = <String>[
      if (report.rootsScanned > 1)
        l10n.localCountFoldersRead(report.rootsAvailable, report.rootsScanned),
      if (report.foldersVisited > 0)
        l10n.localCountFolders(report.foldersVisited),
      l10n.localCountFiles(report.filesVisited),
      l10n.localCountAudio(report.audioCandidates),
    ];
    if (report.skippedUnsupported > 0) {
      parts.add(l10n.localCountSkipped(report.skippedUnsupported));
    }
    if (report.readFailures > 0) {
      parts.add(l10n.localCountUnreadable(report.readFailures));
    }
    if (report.unopenableNames > 0) {
      parts.add(l10n.localCountBadNames(report.unopenableNames));
    }
    return parts.join(' · ');
  }

  static String? _hint(
    AppLocalizations l10n,
    LocalScanReport report,
    HostPlatform host,
    bool isDeviceLibrary,
  ) {
    // A partial scan is the multi-folder case worth explaining first: some
    // folders were refreshed, one was not, and the music of the one that was
    // not is still there. Said before the "no tracks" advice below, because it
    // is the reason the counts look short.
    if (report.isPartial) {
      return l10n.localHintPartial(
        report.rootsUnavailable,
        report.rootsScanned,
      );
    }
    // Left out rather than shown as songs that never play. Renaming
    // them is the fix, and nothing else here would say so.
    if (report.unopenableNames > 0) {
      return l10n.localHintBadNames(report.unopenableNames);
    }
    if (report.importedTracks > 0) return null;
    // A revoked Music and audio permission is recovered in Android's app
    // settings, whichever source is selected.
    if (report.error == LocalScanError.mediaPermission) {
      return l10n.localHintPermissionOff;
    }
    // Device-wide mode has no folder to reselect: an empty or failed MediaStore
    // scan must never point at the folder chooser.
    if (isDeviceLibrary) {
      return report.hadError
          ? l10n.localHintMediaStoreFailed
          : l10n.localHintMediaStoreEmpty;
    }
    final bool blocked = report.hadError ||
        report.readFailures > 0 ||
        (report.isContentUri && report.filesVisited == 0);
    if (blocked) {
      return l10n.localHintUnreadable(
        report.isContentUri ? l10n.localHintSdCards : '',
        _chooserName(l10n, host),
      );
    }
    return l10n.localHintNoAudio(_chooserName(l10n, host));
  }

  static String _chooserName(AppLocalizations l10n, HostPlatform host) =>
      host.isAndroid ? l10n.localChooserAndroid : l10n.localChooserSystem;
}

class _ScanHintLine extends StatelessWidget {
  const _ScanHintLine({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final Color muted = theme.colorScheme.onSurface.withValues(alpha: 0.6);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(Icons.info_outline, size: 18, color: theme.colorScheme.primary),
        const SizedBox(width: AppSpacing.sm),
        Expanded(
          child: Text(
            message,
            style: theme.textTheme.bodySmall?.copyWith(color: muted),
          ),
        ),
      ],
    );
  }
}

class _FolderActions extends StatelessWidget {
  const _FolderActions({
    required this.onRescan,
    required this.onChange,
    required this.onForget,
    required this.host,
    this.onAdd,
    this.onUseAllDeviceMusic,
  });

  final VoidCallback onRescan;
  final VoidCallback onChange;
  final VoidCallback onForget;

  /// Adds another folder to the library. Null beside Android's device-wide
  /// library, which already holds every folder.
  final VoidCallback? onAdd;
  final VoidCallback? onUseAllDeviceMusic;
  final HostPlatform host;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (onUseAllDeviceMusic != null) ...[
          FilledButton.icon(
            onPressed: onUseAllDeviceMusic,
            icon: const Icon(Icons.library_music_outlined),
            label: Text(context.l10n.providerLocalAll),
          ),
          const SizedBox(height: AppSpacing.sm),
        ],
        Row(
          children: [
            Expanded(
              child: FilledButton.tonalIcon(
                onPressed: onRescan,
                icon: const Icon(Icons.refresh),
                label: Text(context.l10n.providerRescan),
              ),
            ),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: onAdd ?? onChange,
                icon: Icon(
                  onAdd != null
                      ? Icons.create_new_folder_outlined
                      : Icons.folder_open_outlined,
                ),
                label: Text(
                  onAdd != null
                      ? context.l10n.localAddFolder
                      : host.isAndroid
                          ? context.l10n.localUseFolder
                          : context.l10n.settingsChange,
                ),
              ),
            ),
          ],
        ),
        // Android's folders also get Change (#998): one folder standing in
        // for all of them, as Android's single folder always could. Desktop
        // changes a folder from its own row (Select again).
        if (host.isAndroid && onAdd != null) ...[
          const SizedBox(height: AppSpacing.sm),
          OutlinedButton.icon(
            onPressed: onChange,
            icon: const Icon(Icons.folder_open_outlined),
            label: Text(context.l10n.localChangeFolder),
          ),
        ],
        const SizedBox(height: AppSpacing.sm),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: onForget,
            icon: const Icon(Icons.delete_outline, size: 18),
            label: Text(context.l10n.localForget),
          ),
        ),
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
        isError ? theme.colorScheme.error : theme.colorScheme.primary;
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
