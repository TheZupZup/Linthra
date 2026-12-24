import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../shared/focus/focus_ring.dart';
import 'brand_theme.dart';
import 'colors.dart';
import 'dimens.dart';

/// Builds the light and dark [ThemeData] for Linthra: neutral surfaces, one
/// accent for everything interactive, and shadows only under what floats.
///
/// Token rule of thumb for call sites:
///  - `colorScheme.surfaceContainerLowest` → the page;
///  - `colorScheme.surface` and the other `surfaceContainer*` slots → anything
///    resting on it (cards, sheets, dialogs, navigation);
///  - `colorScheme.surfaceContainerHighest` → control fills on a surface;
///  - `colorScheme.primary` / `secondary` → the accent. The built-in palettes
///    give both the same colour; a custom theme may not, so use `primary` for
///    selection and identity, `secondary` for actions, progress and focus;
///  - `colorScheme.outline` → control borders, `outlineVariant` → separators.
/// Reach for these instead of hard-coding colours, so retuning the brand stays
/// a one-file change.
abstract final class AppTheme {
  static ThemeData dark(BrandPalette palette) => _build(
        palette: palette,
        brightness: Brightness.dark,
        background: AppColors.darkBackground,
        surface: AppColors.darkSurface,
        control: AppColors.darkControl,
        onSurface: AppColors.darkOnSurface,
        onSurfaceMuted: AppColors.darkOnSurfaceMuted,
        outline: AppColors.darkOutline,
        outlineVariant: AppColors.darkOutlineVariant,
        error: AppColors.darkError,
      );

  static ThemeData light(BrandPalette palette) => _build(
        palette: palette,
        brightness: Brightness.light,
        background: AppColors.lightBackground,
        surface: AppColors.lightSurface,
        control: AppColors.lightControl,
        onSurface: AppColors.lightOnSurface,
        onSurfaceMuted: AppColors.lightOnSurfaceMuted,
        outline: AppColors.lightOutline,
        outlineVariant: AppColors.lightOutlineVariant,
        error: AppColors.lightError,
      );

  static ThemeData _build({
    required BrandPalette palette,
    required Brightness brightness,
    required Color background,
    required Color surface,
    required Color control,
    required Color onSurface,
    required Color onSurfaceMuted,
    required Color outline,
    required Color outlineVariant,
    required Color error,
  }) {
    final colorScheme = ColorScheme.fromSeed(
      seedColor: palette.primary,
      brightness: brightness,
    ).copyWith(
      primary: palette.primary,
      onPrimary: palette.onPrimary,
      secondary: palette.accent,
      onSecondary: palette.onAccent,
      secondaryContainer: palette.accentContainer,
      onSecondaryContainer: palette.accentBright,
      surface: surface,
      onSurface: onSurface,
      onSurfaceVariant: onSurfaceMuted,
      surfaceContainerLowest: background,
      surfaceContainerLow: surface,
      surfaceContainer: surface,
      surfaceContainerHigh: surface,
      surfaceContainerHighest: control,
      outline: outline,
      outlineVariant: outlineVariant,
      error: error,
    );

    final pillShape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(AppRadii.pill),
    );
    final smallShape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(AppRadii.sm),
    );
    // White on near-white needs an edge, and in dark mode the same hairline
    // keeps a menu apart from the card it opens over.
    final cardShape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(AppRadii.md),
      side: BorderSide(color: outlineVariant, width: AppBorders.hairline),
    );
    final navigationIndicator = palette.primary.withValues(alpha: 0.18);

    final textTheme = _textTheme(brightness, colorScheme);
    final buttonLabel = textTheme.labelLarge?.copyWith(
      fontSize: 14,
      fontWeight: FontWeight.w600,
    );
    final navigationLabel = textTheme.labelMedium?.copyWith(
      fontSize: 12,
      letterSpacing: 0.2,
      fontWeight: FontWeight.w600,
      color: onSurfaceMuted,
    );
    final selectedNavigationLabel = navigationLabel?.copyWith(
      fontWeight: FontWeight.w700,
      color: palette.primaryBright,
    );

    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: colorScheme,
      textTheme: textTheme,
      // Desktop content density. Material's own adaptive value: compact
      // on Linux/macOS/Windows, standard everywhere touch-first, so a Linux
      // window fits materially more of a library per screen while a phone's
      // rows and tap targets do not move a pixel.
      //
      // It reads `defaultTargetPlatform`, the same signal the shell's
      // navigation rail keys off, rather than shrinking on width: density is
      // about what is pointing at the row, and an Android tablet in landscape
      // is as wide as a desktop window and still driven by a thumb.
      visualDensity: VisualDensity.adaptivePlatformDensity,
      // Hover feedback. Material's default is a 4% white/black veil,
      // which on a dark theme is close to invisible - so a mouse user
      // could not tell a row apart from the page it sits on.
      //
      // Deliberately neutral rather than accent-tinted: the accent tint is what
      // *selected* means (see listTileTheme below), and hover has to stay
      // distinct from selection, from focus and from pressed. One value here
      // reaches every ink surface at once: list rows, buttons, grid cards, the
      // navigation rail's destinations and popup-menu items.
      hoverColor: onSurface.withValues(alpha: 0.07),
      // Keyboard focus. Material's default is another neutral veil, a
      // few percent apart from the hover one above and from the selected tint
      // below: three states saying almost the same thing, which on a keyboard
      // leaves "where am I" unanswerable without moving and looking again.
      //
      // Focus takes the accent instead, and takes it harder than the selected
      // tint does. Like `hoverColor`, one value here reaches every ink surface
      // (buttons, list rows, popup-menu items, the navigation rail's
      // destinations), so no widget carries its own idea of what focus looks
      // like. Buttons add an outline to it, see `_focusSide`.
      //
      // Surfaces that ink cannot reach (an album card, whose cover is painted
      // over the overlay) draw `FocusRing` on top of this instead; see
      // `lib/shared/focus/focus_ring.dart`.
      //
      // Not gated on the platform: Flutter only paints a focus highlight while
      // the user is driving with a keyboard or mouse, so a phone never shows
      // one and mobile is unchanged.
      focusColor: palette.accent.withValues(alpha: 0.18),
      extensions: <ThemeExtension<dynamic>>[
        LinthraAccents(
          accentBright: palette.accentBright,
          accentDeep: palette.accentDeep,
        ),
      ],
      scaffoldBackgroundColor: background,
      splashFactory: InkSparkle.splashFactory,
      cardTheme: CardThemeData(
        color: surface,
        elevation: AppElevation.flat,
        clipBehavior: Clip.antiAlias,
        shape: cardShape,
        margin: EdgeInsets.zero,
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: background,
        foregroundColor: onSurface,
        surfaceTintColor: Colors.transparent,
        scrolledUnderElevation: AppElevation.flat,
        elevation: AppElevation.flat,
        centerTitle: false,
        titleTextStyle: textTheme.titleLarge?.copyWith(
          color: onSurface,
          fontSize: 24,
          fontWeight: FontWeight.w700,
          letterSpacing: -0.4,
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: surface,
        surfaceTintColor: Colors.transparent,
        elevation: AppElevation.flat,
        indicatorColor: navigationIndicator,
        indicatorShape: pillShape,
        iconTheme: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return IconThemeData(
            size: 24,
            color: selected ? palette.primaryBright : onSurfaceMuted,
          );
        }),
        labelTextStyle: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? selectedNavigationLabel
              : navigationLabel,
        ),
      ),
      // The desktop rail, dressed exactly like the phone's bottom bar.
      navigationRailTheme: NavigationRailThemeData(
        backgroundColor: surface,
        elevation: AppElevation.flat,
        indicatorColor: navigationIndicator,
        indicatorShape: pillShape,
        selectedIconTheme:
            IconThemeData(size: 24, color: palette.primaryBright),
        unselectedIconTheme: IconThemeData(size: 24, color: onSurfaceMuted),
        selectedLabelTextStyle: selectedNavigationLabel,
        unselectedLabelTextStyle: navigationLabel,
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: palette.accent,
          foregroundColor: palette.onAccent,
          textStyle: buttonLabel,
          shape: pillShape,
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.lg,
            vertical: AppSpacing.md,
          ),
        ).copyWith(side: _focusSide(onSurface)),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: onSurface,
          textStyle: buttonLabel,
          shape: pillShape,
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.lg,
            vertical: AppSpacing.md,
          ),
        ).copyWith(
          side:
              _focusSide(palette.accent, unfocused: BorderSide(color: outline)),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: palette.primaryBright,
          textStyle: buttonLabel,
        ).copyWith(side: _focusSide(palette.accent)),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: ButtonStyle(side: _focusSide(palette.accent)),
      ),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: palette.accent,
        foregroundColor: palette.onAccent,
        elevation: AppElevation.floating,
        extendedTextStyle: buttonLabel,
      ),
      sliderTheme: SliderThemeData(
        trackHeight: 4,
        activeTrackColor: palette.accent,
        inactiveTrackColor: onSurface.withValues(alpha: 0.16),
        thumbColor: palette.accent,
        overlayColor: palette.accent.withValues(alpha: 0.16),
        trackShape: const RoundedRectSliderTrackShape(),
        thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
        overlayShape: const RoundSliderOverlayShape(overlayRadius: 16),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? palette.onAccent
              : onSurfaceMuted,
        ),
        trackColor: WidgetStateProperty.resolveWith(
          (states) =>
              states.contains(WidgetState.selected) ? palette.accent : control,
        ),
        trackOutlineColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? Colors.transparent
              : outline,
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: surface,
        prefixIconColor: onSurfaceMuted,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadii.sm),
          borderSide: BorderSide(color: outline),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadii.sm),
          borderSide: BorderSide(color: outline),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadii.sm),
          borderSide: BorderSide(
            color: palette.primaryBright,
            width: focusRingWidth,
          ),
        ),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: control,
        selectedColor: colorScheme.secondaryContainer,
        side: BorderSide(color: outline),
        labelStyle: buttonLabel?.copyWith(color: onSurface),
        secondaryLabelStyle: buttonLabel?.copyWith(
          color: colorScheme.onSecondaryContainer,
        ),
        shape: pillShape,
      ),
      listTileTheme: ListTileThemeData(
        iconColor: onSurfaceMuted,
        selectedColor: palette.primaryBright,
        selectedTileColor: palette.primary.withValues(alpha: 0.10),
        shape: smallShape,
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: surface,
        surfaceTintColor: Colors.transparent,
        elevation: AppElevation.floating,
        shape: cardShape,
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: surface,
        surfaceTintColor: Colors.transparent,
        elevation: AppElevation.floating,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.lg),
        ),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: surface,
        modalBackgroundColor: surface,
        elevation: AppElevation.flat,
        modalElevation: AppElevation.flat,
        surfaceTintColor: Colors.transparent,
        showDragHandle: true,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(
            top: Radius.circular(AppRadii.lg),
          ),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: control,
        elevation: AppElevation.floating,
        contentTextStyle: textTheme.bodyMedium?.copyWith(
          color: onSurface,
          fontSize: 14,
        ),
        actionTextColor: palette.accent,
        shape: smallShape,
      ),
      dividerTheme: DividerThemeData(
        color: outlineVariant,
        thickness: AppBorders.hairline,
        space: AppBorders.hairline,
      ),
    );
  }

  /// Material's own type scale with one weight for every heading, so hierarchy
  /// does not depend on each screen picking its own.
  ///
  /// Component styles below derive from this rather than from a bare
  /// [TextStyle]: that would carry no font family, and on Linux the title bar
  /// and buttons would then fall back to a different font than the page.
  static TextTheme _textTheme(Brightness brightness, ColorScheme colorScheme) {
    final typography = Typography.material2021(
      platform: defaultTargetPlatform,
      colorScheme: colorScheme,
    );
    final base =
        brightness == Brightness.dark ? typography.white : typography.black;
    TextStyle? heading(TextStyle? style) =>
        style?.copyWith(fontWeight: FontWeight.w600);
    return base.copyWith(
      headlineLarge: heading(base.headlineLarge),
      headlineMedium: heading(base.headlineMedium),
      headlineSmall: heading(base.headlineSmall),
      titleLarge: heading(base.titleLarge),
      titleMedium: heading(base.titleMedium),
      titleSmall: heading(base.titleSmall),
    );
  }

  /// An outline while a button holds the keyboard. Material's own cue is a
  /// 10% veil, which is all but invisible on an accent fill.
  ///
  /// Only in keyboard/mouse mode, like [FocusRing]: a button focused from code
  /// on a phone must not grow a ring.
  static WidgetStateProperty<BorderSide?> _focusSide(
    Color color, {
    BorderSide? unfocused,
  }) {
    return WidgetStateProperty.resolveWith((states) {
      final bool focused = states.contains(WidgetState.focused) &&
          showsFocusRing(FocusManager.instance.highlightMode);
      return focused
          ? BorderSide(color: color, width: focusRingWidth)
          : unfocused;
    });
  }
}
