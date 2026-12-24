import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linthra/app/brand_theme.dart';
import 'package:linthra/app/colors.dart';
import 'package:linthra/app/theme.dart';
import 'package:linthra/core/models/custom_theme_settings.dart';
import 'package:linthra/features/appearance/custom_brand_palette.dart';
import 'package:linthra/shared/focus/focus_ring.dart';

void main() {
  group('AppTheme', () {
    test('Classic uses one violet accent for everything interactive', () {
      final ThemeData theme = AppTheme.dark(BrandPalettes.classic);
      const Set<WidgetState> selected = <WidgetState>{WidgetState.selected};
      expect(theme.colorScheme.primary, AppColors.accent);
      expect(theme.colorScheme.secondary, AppColors.accent);
      expect(theme.colorScheme.onSecondary, AppColors.onAccent);
      expect(
        theme.filledButtonTheme.style?.backgroundColor
            ?.resolve(<WidgetState>{}),
        AppColors.accent,
      );
      expect(
        theme.navigationBarTheme.iconTheme?.resolve(selected)?.color,
        AppColors.accent,
      );
      expect(theme.switchTheme.trackColor?.resolve(selected), AppColors.accent);
      expect(theme.sliderTheme.activeTrackColor, AppColors.accent);
      expect(theme.colorScheme.error, AppColors.darkError);
    });

    test('exposes the accent gradient ends via the LinthraAccents extension',
        () {
      final ThemeData theme = AppTheme.dark(BrandPalettes.classic);
      final LinthraAccents? accents = theme.extension<LinthraAccents>();
      expect(accents, isNotNull);
      expect(accents!.accentBright, AppColors.accentBright);
      expect(accents.accentDeep, AppColors.accentDeep);
    });

    test('Neon is a single neon-blue theme (no violet, error unchanged)', () {
      final ThemeData neon = AppTheme.dark(
        BrandPalettes.byId('neon', brightness: Brightness.dark),
      );
      // Primary and secondary are the same neon accent - no violet anywhere.
      expect(neon.colorScheme.primary, BrandPalettes.neon.accent);
      expect(neon.colorScheme.secondary, BrandPalettes.neon.accent);
      expect(neon.colorScheme.primary, isNot(AppColors.accent));
      expect(neon.colorScheme.secondary, isNot(AppColors.accent));
      // Destructive/error colour is never themed.
      expect(neon.colorScheme.error, AppColors.darkError);
    });

    test('Gold is a black-and-gold theme - gold brand + gold accent, no violet',
        () {
      final ThemeData gold = AppTheme.dark(
        BrandPalettes.byId('gold', brightness: Brightness.dark),
      );
      expect(gold.colorScheme.primary, BrandPalettes.gold.primary);
      expect(gold.colorScheme.primary, isNot(AppColors.accent));
      expect(gold.colorScheme.secondary, BrandPalettes.gold.accent);
      expect(gold.colorScheme.error, AppColors.darkError);
    });

    test('the neutral Black & White variant also themes the primary', () {
      final ThemeData bw = AppTheme.dark(
        BrandPalettes.byId('blackwhite', brightness: Brightness.dark),
      );
      expect(bw.colorScheme.primary, const Color(0xFFFFFFFF));
      expect(bw.colorScheme.secondary, const Color(0xFFFFFFFF));
      expect(bw.colorScheme.error, AppColors.darkError);
    });

    testWidgets('title bar and buttons use the same font as the page',
        (WidgetTester tester) async {
      // A bare TextStyle in a component theme has no family, and on Linux that
      // falls back to a different font than the text around it.
      final ThemeData theme = AppTheme.dark(BrandPalettes.classic);
      final String? family = theme.textTheme.bodyMedium?.fontFamily;
      expect(family, isNotNull);
      expect(theme.appBarTheme.titleTextStyle?.fontFamily, family);
      expect(theme.snackBarTheme.contentTextStyle?.fontFamily, family);
      expect(
        theme.filledButtonTheme.style?.textStyle
            ?.resolve(<WidgetState>{})?.fontFamily,
        family,
      );
    }, variant: TargetPlatformVariant.only(TargetPlatform.linux));

    test('the switch thumb is legible on the accent of a custom theme', () {
      // The track is the accent, so the thumb must follow the accent's ink. A
      // custom theme can pair a dark primary with a light accent.
      final BrandPalette palette = customBrandPalette(
        const CustomThemeSettings(
          enabled: true,
          primaryColorValue: 0xFF1A237E,
          accentColorValue: 0xFFFFEB3B,
        ),
        brightness: Brightness.dark,
      );
      expect(palette.onPrimary, isNot(palette.onAccent));
      expect(
        AppTheme.dark(palette)
            .switchTheme
            .thumbColor
            ?.resolve(<WidgetState>{WidgetState.selected}),
        palette.onAccent,
      );
    });

    group('button focus outline', () {
      Future<BorderSide> sideOfFocusedButton(WidgetTester tester) async {
        final FocusNode node = FocusNode();
        addTearDown(node.dispose);
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.dark(BrandPalettes.classic),
            home: Center(
              child: FilledButton(
                focusNode: node,
                onPressed: () {},
                child: const Text('Play'),
              ),
            ),
          ),
        );
        node.requestFocus();
        await tester.pumpAndSettle();
        final Material material = tester.widget<Material>(
          find.descendant(
            of: find.byType(FilledButton),
            matching: find.byType(Material),
          ),
        );
        return (material.shape! as OutlinedBorder).side;
      }

      tearDown(() {
        FocusManager.instance.highlightStrategy =
            FocusHighlightStrategy.automatic;
      });

      testWidgets('shows for a keyboard', (WidgetTester tester) async {
        FocusManager.instance.highlightStrategy =
            FocusHighlightStrategy.alwaysTraditional;
        final BorderSide side = await sideOfFocusedButton(tester);
        expect(side.width, focusRingWidth);
        expect(side.color, AppColors.darkOnSurface);
      });

      testWidgets('stays away on touch', (WidgetTester tester) async {
        FocusManager.instance.highlightStrategy =
            FocusHighlightStrategy.alwaysTouch;
        expect(await sideOfFocusedButton(tester), BorderSide.none);
      });
    });
  });
}
