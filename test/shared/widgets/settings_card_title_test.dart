import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linthra/app/brand_theme.dart';
import 'package:linthra/app/theme.dart';
import 'package:linthra/shared/widgets/settings_card_title.dart';

void main() {
  final ThemeData theme = AppTheme.dark(BrandPalettes.all.first);
  const String title = 'A settings title long enough to need a second line';

  Future<void> pump(WidgetTester tester, {double textScale = 1}) =>
      tester.pumpWidget(
        MaterialApp(
          theme: theme,
          home: MediaQuery(
            data: MediaQueryData(textScaler: TextScaler.linear(textScale)),
            child: const Scaffold(
              body: SizedBox(
                width: 240,
                child: SettingsCardTitle(icon: Icons.lyrics, title: title),
              ),
            ),
          ),
        ),
      );

  testWidgets('is a heading beside a muted icon', (WidgetTester tester) async {
    final SemanticsHandle handle = tester.ensureSemantics();
    await pump(tester);

    final SemanticsData data =
        tester.getSemantics(find.text(title)).getSemanticsData();
    expect(data.flagsCollection.isHeader, isTrue);
    expect(
      tester.widget<Icon>(find.byType(Icon)).color,
      theme.colorScheme.onSurfaceVariant,
    );
    handle.dispose();
  });

  testWidgets('wraps instead of overflowing at a large text size',
      (WidgetTester tester) async {
    await pump(tester, textScale: 2);

    expect(tester.takeException(), isNull);
    expect(tester.getSize(find.byType(SettingsCardTitle)).width, 240);
  });
}
