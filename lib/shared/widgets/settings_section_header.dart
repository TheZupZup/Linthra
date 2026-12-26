import 'package:flutter/material.dart';

import '../../app/dimens.dart';

/// A small, quiet group heading used to organise Settings into labelled
/// sections (e.g. "Music & library", "Storage & offline").
///
/// It carries no behaviour - it only gives a run of setting cards a clear,
/// scannable title. It stays neutral: the accent is for what can be tapped.
class SettingsSectionHeader extends StatelessWidget {
  const SettingsSectionHeader(this.title, {super.key});

  final String title;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.xs,
        AppSpacing.sm,
        AppSpacing.xs,
        AppSpacing.sm,
      ),
      child: Semantics(
        header: true,
        child: Text(
          title,
          style: theme.textTheme.titleSmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}
