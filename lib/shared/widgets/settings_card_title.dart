import 'package:flutter/material.dart';

import '../../app/dimens.dart';

/// The icon and title at the top of a settings card.
class SettingsCardTitle extends StatelessWidget {
  const SettingsCardTitle({required this.icon, required this.title, super.key});

  final IconData icon;
  final String title;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Row(
      children: <Widget>[
        Icon(icon, color: theme.colorScheme.onSurfaceVariant),
        const SizedBox(width: AppSpacing.sm),
        Expanded(
          child: Semantics(
            header: true,
            child: Text(title, style: theme.textTheme.titleMedium),
          ),
        ),
      ],
    );
  }
}
