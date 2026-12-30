import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linthra/core/platform/host_platform.dart';
import 'package:linthra/data/repositories/host_platform_provider.dart';
import 'package:linthra/data/repositories/in_memory_playback_preferences.dart';
import 'package:linthra/data/repositories/playback_preferences_provider.dart';
import 'package:linthra/features/settings/playback/audio_settings_section.dart';
import 'package:linthra/l10n/app_localizations.dart';

void main() {
  late InMemoryPlaybackPreferences preferences;

  Future<void> pump(
    WidgetTester tester, {
    int stored = 0,
    HostPlatform host = HostPlatform.linux,
  }) async {
    preferences = InMemoryPlaybackPreferences(crossfadeSeconds: stored);
    await tester.pumpWidget(
      ProviderScope(
        overrides: <Override>[
          playbackPreferencesProvider.overrideWithValue(preferences),
          hostPlatformProvider.overrideWithValue(host),
        ],
        child: const MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: SingleChildScrollView(child: AudioSettingsSection()),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('is off until it is moved, and then kept', (tester) async {
    await pump(tester);
    expect(find.text('Off'), findsOneWidget);

    await tester.tap(find.byType(Slider));
    await tester.pumpAndSettle();
    expect(find.text('6 s'), findsOneWidget);
    expect(await preferences.crossfadeSeconds(), 6);
  });

  testWidgets('a saved length no slider could give is brought in range',
      (tester) async {
    await pump(tester, stored: 9000);
    expect(find.text('12 s'), findsOneWidget);
  });

  testWidgets('is not offered on Android', (tester) async {
    await pump(tester, host: HostPlatform.android);
    expect(find.byType(CrossfadeTile), findsNothing);
  });
}
