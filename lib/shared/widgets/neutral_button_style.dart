import 'package:flutter/material.dart';

/// The style for a [FilledButton.tonal] that sits next to a main action, such
/// as Shuffle beside Play.
///
/// Passed at the button because the theme can't do it: Material has a single
/// filled button theme for both variants, so its accent fill also covers a
/// tonal button and the two end up looking equally important.
ButtonStyle neutralButtonStyle(BuildContext context) {
  final ColorScheme colors = Theme.of(context).colorScheme;
  return FilledButton.styleFrom(
    backgroundColor: colors.surfaceContainerHighest,
    foregroundColor: colors.onSurface,
  );
}
