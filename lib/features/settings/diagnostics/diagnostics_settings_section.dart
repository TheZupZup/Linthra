import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/dimens.dart';
import '../../../app/text_file_saver_provider.dart';
import '../../../core/diagnostics/app_diagnostics.dart';
import '../../../core/services/text_file_saver.dart';
import '../../../l10n/app_localizations.dart';
import '../../../l10n/l10n_context.dart';
import '../../../shared/widgets/neutral_button_style.dart';
import '../../../shared/widgets/settings_card_title.dart';
import 'diagnostics_collector.dart';

/// The Diagnostics card on the Settings screen.
///
/// Lets a user copy (or save) a secret-free snapshot of the app's state to paste
/// into a bug report. The text is assembled by [DiagnosticsCollector] and, by
/// construction, carries no password, token, `Authorization` header, or full
/// authenticated URL - only host-only addresses, counts, and feature flags.
class DiagnosticsSettingsSection extends ConsumerStatefulWidget {
  const DiagnosticsSettingsSection({super.key});

  @override
  ConsumerState<DiagnosticsSettingsSection> createState() =>
      _DiagnosticsSettingsSectionState();
}

class _DiagnosticsSettingsSectionState
    extends ConsumerState<DiagnosticsSettingsSection> {
  bool _busy = false;

  Future<void> _copy() async {
    final AppLocalizations l10n = context.l10n;
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final String report = await ref.read(diagnosticsReportBuilderProvider)();
      await Clipboard.setData(ClipboardData(text: report));
      _showSnack(l10n.diagCopied);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _save() async {
    final AppLocalizations l10n = context.l10n;
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final String report = await ref.read(diagnosticsReportBuilderProvider)();
      final TextFileSaveResult result =
          await ref.read(textFileSaverProvider).save(
                suggestedName: 'linthra-diagnostics.txt',
                contents: report,
                dialogTitle: l10n.diagSaveDialog,
              );
      switch (result) {
        case TextFileSaved(:final String path):
          // Show only the redacted basename, never the directories to it.
          _showSnack(l10n.diagSavedTo(AppDiagnostics.redactPath(path) ?? ''));
        case TextFileSaveCancelled():
          // The save dialog was closed: nothing happened, nothing to say.
          break;
        case TextFileSaveFailed():
          _showSnack(l10n.diagSaveFailed);
      }
    } catch (_) {
      _showSnack(l10n.diagSaveFailed);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _showSnack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final Color muted = theme.colorScheme.onSurfaceVariant;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SettingsCardTitle(
                icon: Icons.bug_report_outlined, title: context.l10n.diagTitle),
            const SizedBox(height: AppSpacing.xs),
            Text(
              context.l10n.diagIntro,
              style: theme.textTheme.bodySmall?.copyWith(color: muted),
            ),
            const SizedBox(height: AppSpacing.md),
            Row(
              children: [
                Expanded(
                  child: FilledButton.tonalIcon(
                    style: neutralButtonStyle(context),
                    onPressed: _busy ? null : _copy,
                    icon: const Icon(Icons.copy_outlined),
                    label: Text(context.l10n.diagCopy),
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _busy ? null : _save,
                    icon: const Icon(Icons.save_alt_outlined),
                    label: Text(context.l10n.diagSaveDialog),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
