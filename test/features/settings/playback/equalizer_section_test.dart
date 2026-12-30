import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linthra/core/models/cast_state.dart';
import 'package:linthra/core/models/equalizer_settings.dart';
import 'package:linthra/core/services/equalizer/equalizer_output.dart';
import 'package:linthra/data/repositories/in_memory_playback_preferences.dart';
import 'package:linthra/data/repositories/playback_preferences_provider.dart';
import 'package:linthra/features/player/cast/cast_providers.dart';
import 'package:linthra/features/player/equalizer_providers.dart';
import 'package:linthra/features/settings/playback/equalizer_section.dart';
import 'package:linthra/l10n/app_localizations.dart';

import '../../player/cast/fake_cast_service.dart';

class _Output implements EqualizerOutput {
  _Output({this.supported = true, this.plays = true});

  final bool supported;
  final bool plays;

  @override
  Future<bool> isSupported() async => supported;
  @override
  Stream<void> get restarted => const Stream<void>.empty();
  @override
  Future<bool> apply(EqualizerTuning? tuning) async => plays;
}

void main() {
  late InMemoryPlaybackPreferences preferences;
  late ProviderContainer container;

  Future<void> pump(
    WidgetTester tester, {
    String? stored,
    _Output? output,
    CastState cast = CastState.unavailable,
    double textScale = 1,
    Locale locale = const Locale('en'),
  }) async {
    preferences = InMemoryPlaybackPreferences(equalizer: stored);
    final FakeCastService castService = FakeCastService(initial: cast);
    container = ProviderContainer(
      overrides: <Override>[
        playbackPreferencesProvider.overrideWithValue(preferences),
        equalizerOutputProvider.overrideWithValue(output ?? _Output()),
        castServiceProvider.overrideWithValue(castService),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          locale: locale,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (BuildContext context, Widget? child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(textScale)),
            child: child!,
          ),
          home: const Scaffold(
            body: SingleChildScrollView(child: EqualizerSettingsSection()),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  EqualizerSettings saved() =>
      EqualizerSettings.fromStored(preferences.storedEqualizer);

  testWidgets('is off, and only a switch, until asked for', (tester) async {
    await pump(tester);
    expect(tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
        isFalse);
    expect(find.byType(Slider), findsNothing);

    await tester.tap(find.byType(SwitchListTile));
    await tester.pumpAndSettle();
    expect(saved().enabled, isTrue);
    expect(find.byType(Slider), findsNWidgets(5));
    expect(find.byType(ChoiceChip), findsNWidgets(5));
    for (final String band in <String>[
      '60 Hz',
      '230 Hz',
      '910 Hz',
      '3.6 kHz',
      '14 kHz',
    ]) {
      expect(find.text(band), findsOneWidget);
    }
  });

  testWidgets('a preset is chosen and saved', (tester) async {
    await pump(tester, stored: '1;on;flat;0,0,0,0,0');
    await tester.tap(find.text('Bass boost'));
    await tester.pumpAndSettle();
    expect(saved().preset, EqualizerPreset.bassBoost);
    expect(tester.widget<Slider>(find.byType(Slider).first).value, 6);
    expect(find.text('+6 dB'), findsOneWidget);
  });

  testWidgets('dragging a band makes the curve custom', (tester) async {
    await pump(tester, stored: '1;on;bass_boost;0,0,0,0,0');
    await tester.drag(find.byType(Slider).last, const Offset(500, 0));
    await tester.pumpAndSettle();
    expect(saved().preset, EqualizerPreset.custom);
    expect(saved().custom, <double>[6, 4, 0, 0, 12]);
  });

  testWidgets('a screen reader hears each band and its level', (tester) async {
    final SemanticsHandle semantics = tester.ensureSemantics();
    await pump(tester, stored: '1;on;bass_boost;0,0,0,0,0');
    expect(
      tester.getSemantics(find.byType(Slider).first),
      isSemantics(
        label: '60 Hz',
        value: '+6 dB',
        increasedValue: '+7 dB',
        decreasedValue: '+5 dB',
        isSlider: true,
        hasIncreaseAction: true,
        hasDecreaseAction: true,
      ),
    );
    semantics.dispose();
  });

  testWidgets('a device without one says so, with nothing to turn on',
      (tester) async {
    await pump(
      tester,
      stored: '1;on;vocal;0,0,0,0,0',
      output: _Output(supported: false),
    );
    final SwitchListTile tile = tester.widget(find.byType(SwitchListTile));
    expect(tile.onChanged, isNull);
    expect(tile.value, isFalse);
    expect(find.textContaining('has no equalizer'), findsOneWidget);
    expect(find.byType(Slider), findsNothing);
  });

  testWidgets('a refusal is said, and it can still be turned off',
      (tester) async {
    await pump(
      tester,
      stored: '1;on;vocal;0,0,0,0,0',
      output: _Output(plays: false),
    );
    container.read(equalizerServiceProvider).setTuning(saved().tuning);
    await tester.pumpAndSettle();
    expect(find.textContaining('refused the equalizer'), findsOneWidget);
    await tester.tap(find.byType(SwitchListTile));
    await tester.pumpAndSettle();
    expect(saved().enabled, isFalse);
  });

  testWidgets('says that a Chromecast plays without it', (tester) async {
    await pump(
      tester,
      stored: '1;on;vocal;0,0,0,0,0',
      cast: const CastState(
        availability: CastAvailability.connected,
        connectedDevice: CastDevice(id: 'x', name: 'Living room'),
      ),
    );
    expect(find.textContaining('Chromecast'), findsOneWidget);
  });

  testWidgets('fits a narrow phone with large text', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await pump(
      tester,
      stored: '1;on;custom;-12,0,0,0,12',
      textScale: 2,
      locale: const Locale('fr'),
    );
    expect(tester.takeException(), isNull);
    expect(find.text('3,6 kHz'), findsOneWidget);
    expect(
      tester.getSize(find.byType(Slider).first).width,
      greaterThan(80),
    );
  });
}
