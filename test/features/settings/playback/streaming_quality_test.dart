import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linthra/core/models/streaming_quality.dart';
import 'package:linthra/data/repositories/in_memory_playback_preferences.dart';
import 'package:linthra/data/repositories/playback_preferences_provider.dart';
import 'package:linthra/data/repositories/shared_preferences_playback_preferences.dart';
import 'package:linthra/features/onboarding/onboarding_controller.dart';
import 'package:linthra/features/settings/jellyfin/jellyfin_settings_controller.dart';
import 'package:linthra/features/settings/jellyfin/jellyfin_settings_state.dart';
import 'package:linthra/features/settings/playback/streaming_quality_controller.dart';
import 'package:linthra/features/settings/playback/streaming_quality_section.dart';
import 'package:linthra/features/settings/subsonic/subsonic_settings_controller.dart';
import 'package:linthra/features/settings/subsonic/subsonic_settings_state.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _StubSubsonic extends SubsonicSettingsController {
  _StubSubsonic(this.connected);

  final bool connected;

  @override
  SubsonicSettingsState build() => SubsonicSettingsState(
        phase: connected
            ? SubsonicConnectionPhase.connected
            : SubsonicConnectionPhase.disconnected,
      );
}

class _StubJellyfin extends JellyfinSettingsController {
  _StubJellyfin(this.connected);

  final bool connected;

  @override
  JellyfinSettingsState build() => JellyfinSettingsState(
        phase: connected
            ? JellyfinConnectionPhase.connected
            : JellyfinConnectionPhase.disconnected,
      );
}

ProviderContainer _container(
  InMemoryPlaybackPreferences preferences, {
  bool existing = false,
  bool connected = true,
  bool jellyfin = false,
}) {
  final ProviderContainer container = ProviderContainer(
    overrides: <Override>[
      playbackPreferencesProvider.overrideWithValue(preferences),
      onboardingBootstrapProvider.overrideWith((ref) async => existing),
      subsonicSettingsControllerProvider
          .overrideWith(() => _StubSubsonic(connected)),
      jellyfinSettingsControllerProvider
          .overrideWith(() => _StubJellyfin(jellyfin)),
    ],
  );
  addTearDown(container.dispose);
  return container;
}

void main() {
  group('the first choice', () {
    test('is Automatic on a new install, and stays it', () async {
      final InMemoryPlaybackPreferences preferences =
          InMemoryPlaybackPreferences();
      expect(
        await _container(preferences)
            .read(streamingQualityControllerProvider.future),
        StreamingQuality.automatic,
      );
      // Onboarding is over at the next start.
      expect(
        await _container(preferences, existing: true)
            .read(streamingQualityControllerProvider.future),
        StreamingQuality.automatic,
      );
    });

    test('is Original on an install that was there before', () async {
      expect(
        await _container(InMemoryPlaybackPreferences(), existing: true)
            .read(streamingQualityControllerProvider.future),
        StreamingQuality.original,
      );
    });

    test('never replaces a choice that was made', () async {
      for (final StreamingQuality quality in StreamingQuality.values) {
        expect(
          await _container(
            InMemoryPlaybackPreferences(streamingQuality: quality),
          ).read(streamingQualityControllerProvider.future),
          quality,
        );
      }
    });
  });

  test('a stored value that means nothing reads as no choice', () async {
    SharedPreferences.setMockInitialValues(
        <String, Object>{'playback_streaming_quality': 'ultra'});
    expect(
        await const SharedPreferencesPlaybackPreferences().streamingQuality(),
        isNull);
  });

  Future<void> pump(WidgetTester tester, ProviderContainer container) async {
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: StreamingQualitySettingsSection(),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('offers the five qualities and saves the one picked',
      (WidgetTester tester) async {
    final InMemoryPlaybackPreferences preferences =
        InMemoryPlaybackPreferences();
    final ProviderContainer container = _container(preferences);
    await pump(tester, container);

    for (final String title in <String>[
      'Automatic',
      'Data Saver',
      'Standard',
      'High',
      'Original',
    ]) {
      expect(find.text(title), findsOneWidget);
    }
    await tester.tap(find.text('Data Saver'));
    await tester.pumpAndSettle();
    expect(await preferences.streamingQuality(), StreamingQuality.dataSaver);
    expect(
      container.read(streamingQualityControllerProvider).valueOrNull,
      StreamingQuality.dataSaver,
    );
  });

  testWidgets('takes no space without a server it applies to',
      (WidgetTester tester) async {
    await pump(
        tester, _container(InMemoryPlaybackPreferences(), connected: false));
    expect(find.byType(Card), findsNothing);
  });

  testWidgets('is there with Jellyfin alone', (WidgetTester tester) async {
    await pump(
        tester,
        _container(
          InMemoryPlaybackPreferences(),
          connected: false,
          jellyfin: true,
        ));
    expect(find.byType(Card), findsOneWidget);
  });
}
