/// Spacing scale. Use these instead of magic numbers so layout stays
/// consistent and easy to retune globally.
abstract final class AppSpacing {
  static const double xs = 4;
  static const double sm = 8;
  static const double md = 16;
  static const double lg = 24;
  static const double xl = 32;
}

/// Corner radii, by the size of what they round.
abstract final class AppRadii {
  /// Rows, fields, thumbnails, SnackBars.
  static const double sm = 8;

  /// Cards, menus, covers.
  static const double md = 12;

  /// Sheets, dialogs, the now-playing artwork.
  static const double lg = 16;

  /// Buttons and chips.
  static const double pill = 999;
}

/// Stroke widths. Keyboard focus has its own, `focusRingWidth`.
abstract final class AppBorders {
  /// Card and menu edges, dividers.
  static const double hairline = 0.5;
}

/// Shadow depth. Hierarchy comes from surface colour first; only things that
/// really float above the page cast a shadow.
abstract final class AppElevation {
  static const double flat = 0;

  /// Menus, dialogs, SnackBars, the floating action button.
  static const double floating = 3;

  /// Rows being dragged.
  static const double dragged = 6;
}
