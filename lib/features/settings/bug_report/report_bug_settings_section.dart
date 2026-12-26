import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../../app/dimens.dart';
import '../../../app/routes.dart';
import '../../../l10n/l10n_context.dart';
import '../../../shared/widgets/neutral_button_style.dart';
import '../../../shared/widgets/settings_card_title.dart';

/// The "Report a bug" card on the Settings screen - the entry point into the
/// [BugReportScreen] flow.
///
/// It only opens the report builder; nothing is generated or sent from here, so
/// tapping it is always safe.
class ReportBugSettingsSection extends StatelessWidget {
  const ReportBugSettingsSection({super.key});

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
                icon: Icons.bug_report_outlined,
                title: context.l10n.settingsReportBug),
            const SizedBox(height: AppSpacing.xs),
            Text(
              context.l10n.bugIntro,
              style: theme.textTheme.bodySmall?.copyWith(color: muted),
            ),
            const SizedBox(height: AppSpacing.md),
            FilledButton.tonalIcon(
              style: neutralButtonStyle(context),
              onPressed: () => context.push(AppRoutes.reportBug),
              icon: const Icon(Icons.bug_report_outlined),
              label: Text(context.l10n.settingsReportBug),
            ),
          ],
        ),
      ),
    );
  }
}
