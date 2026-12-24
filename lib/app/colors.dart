import 'package:flutter/material.dart';

/// Centralized colour palette for Linthra.
///
/// Neutral surfaces and one **violet** accent. The greys carry no tint, so
/// album art and the accent are the only colour on a page, and everything
/// interactive (buttons, selection, focus, progress) shares that accent. The
/// violet-to-orange pair lives on in the logo mark only.
///
/// Light and dark each get their own tones: a violet bright enough for dark
/// surfaces is unreadable on light ones. `test/app/theme_contrast_test.dart`
/// enforces the ratios quoted below.
abstract final class AppColors {
  // Logo mark. Brand colours, not UI colours: widgets take the accent from
  // the theme instead.
  static const Color logoViolet = Color(0xFF9C84FF);
  static const Color logoOrange = Color(0xFFFF9F43);

  // Dark accent.
  /// 4.8:1 or better on every dark surface, so it can carry small text.
  static const Color accent = Color(0xFFA78BFA);

  /// Lighter step: the play button's gradient top and text on
  /// [accentContainer].
  static const Color accentBright = Color(0xFFB9A3FB);

  /// Deeper step: the play button's gradient bottom.
  static const Color accentDeep = Color(0xFF9779F5);

  /// Ink on an accent fill. White would only reach 2.7:1 there.
  static const Color onAccent = Color(0xFF18181B);

  /// Quiet fill behind selected content (chips, segmented buttons, badges).
  static const Color accentContainer = Color(0xFF352D52);

  // Light accent.
  /// 4.6:1 or better on every light surface, SnackBar included.
  static const Color accentLight = Color(0xFF7553C3);
  static const Color accentBrightLight = Color(0xFF6644B2);
  static const Color accentDeepLight = Color(0xFF5A3AA3);
  static const Color onAccentLight = Color(0xFFFFFFFF);
  static const Color accentContainerLight = Color(0xFFEDE7FA);

  // Dark surfaces.
  /// The page.
  static const Color darkBackground = Color(0xFF18181B);

  /// Anything resting on the page: cards, sheets, dialogs, menus, navigation.
  static const Color darkSurface = Color(0xFF242428);

  /// Fills of controls sitting on a surface: chips, switch and progress tracks.
  static const Color darkControl = Color(0xFF303036);
  static const Color darkOnSurface = Color(0xFFF4F4F5);
  static const Color darkOnSurfaceMuted = Color(0xFFA1A1AA);

  /// Border of an interactive control. Holds WCAG 1.4.11's 3:1 on every dark
  /// surface.
  static const Color darkOutline = Color(0xFF7A7A84);

  /// Decorative hairline: dividers and card edges. Deliberately softer than
  /// [darkOutline] so a settings list does not turn into a table.
  static const Color darkOutlineVariant = Color(0xFF3A3A41);

  // Light surfaces, same roles as the dark ones.
  static const Color lightBackground = Color(0xFFFAFAFA);
  static const Color lightSurface = Color(0xFFFFFFFF);
  static const Color lightControl = Color(0xFFEAEAEA);
  static const Color lightOnSurface = Color(0xFF242424);
  static const Color lightOnSurfaceMuted = Color(0xFF5F5F5F);
  static const Color lightOutline = Color(0xFF858585);
  static const Color lightOutlineVariant = Color(0xFFDCDCDC);

  // Error red, never themed by variant.
  static const Color darkError = Color(0xFFF2777A);
  static const Color lightError = Color(0xFFB3282E);
}
