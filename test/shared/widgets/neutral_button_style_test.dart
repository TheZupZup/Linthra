import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linthra/app/brand_theme.dart';
import 'package:linthra/app/theme.dart';
import 'package:linthra/shared/widgets/neutral_button_style.dart';

void main() {
  Color fillOf(WidgetTester tester, String label) => tester
      .widget<Material>(
        find
            .descendant(
              of: find.widgetWithText(FilledButton, label),
              matching: find.byType(Material),
            )
            .first,
      )
      .color!;

  final Map<String, ThemeData> themes = <String, ThemeData>{
    for (final BrandPalette palette in BrandPalettes.all)
      '${palette.id} dark': AppTheme.dark(palette),
    for (final BrandPalette palette in BrandPalettes.allLight)
      '${palette.id} light': AppTheme.light(palette),
  };

  for (final MapEntry<String, ThemeData> entry in themes.entries) {
    testWidgets('stands back from the main button in ${entry.key}',
        (WidgetTester tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: entry.value,
          home: Builder(
            builder: (BuildContext context) => Column(
              children: <Widget>[
                FilledButton(onPressed: () {}, child: const Text('Play')),
                FilledButton.tonal(
                  style: neutralButtonStyle(context),
                  onPressed: () {},
                  child: const Text('Shuffle'),
                ),
              ],
            ),
          ),
        ),
      );

      final ColorScheme colors = entry.value.colorScheme;
      expect(fillOf(tester, 'Play'), colors.secondary);
      expect(fillOf(tester, 'Shuffle'), colors.surfaceContainerHighest);

      final double text = colors.onSurface.computeLuminance();
      final double fill = colors.surfaceContainerHighest.computeLuminance();
      final double ratio = text > fill
          ? (text + 0.05) / (fill + 0.05)
          : (fill + 0.05) / (text + 0.05);
      expect(ratio, greaterThanOrEqualTo(4.5));
    });
  }
}
