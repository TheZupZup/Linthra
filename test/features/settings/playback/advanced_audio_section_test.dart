import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linthra/core/models/audio_output_device.dart';
import 'package:linthra/core/native/api/audio_backend.dart';
import 'package:linthra/core/services/audio_backend_service.dart';
import 'package:linthra/core/services/audio_decoder_service.dart';
import 'package:linthra/core/services/audio_output_device_service.dart';
import 'package:linthra/data/repositories/audio_backend_service_provider.dart';
import 'package:linthra/data/repositories/audio_decoder_service_provider.dart';
import 'package:linthra/data/repositories/audio_output_device_service_provider.dart';
import 'package:linthra/data/repositories/in_memory_playback_preferences.dart';
import 'package:linthra/data/repositories/playback_preferences_provider.dart';
import 'package:linthra/features/settings/playback/advanced_audio_section.dart';
import 'package:linthra/features/settings/playback/audio_backend_controller.dart';
import 'package:linthra/features/settings/playback/audio_decoder_controller.dart';
import 'package:linthra/features/settings/playback/audio_output_controller.dart';
import 'package:linthra/features/settings/playback/audio_settings_section.dart';
import 'package:linthra/features/settings/playback/equalizer_controller.dart';
import 'package:linthra/l10n/app_localizations.dart';

class _Backends implements AudioBackendService {
  _Backends({bool flatpak = false})
      : offered = audioBackendsOffered(flatpak: flatpak);

  @override
  final List<AudioBackend> offered;
  final List<AudioBackend> used = <AudioBackend>[];
  bool accepts = true;

  /// Holds [use] back until it completes.
  Completer<void>? hangs;
  String? playsThrough;

  @override
  Future<bool> use(AudioBackend backend) async {
    await hangs?.future;
    if (accepts) used.add(backend);
    return accepts;
  }

  @override
  Future<String?> inUse() async => playsThrough;
}

class _Decoders implements AudioDecoderService {
  final List<AudioDecoderOrder> used = <AudioDecoderOrder>[];
  bool accepts = true;

  @override
  Future<bool> use(AudioDecoderOrder order) async {
    if (accepts) used.add(order);
    return accepts;
  }
}

class _Devices implements AudioOutputDeviceService {
  final List<String> routed = <String>[];

  @override
  bool get isSupported => true;

  @override
  Future<List<AudioOutputDevice>> devices() async => const <AudioOutputDevice>[
        AudioOutputDevice.systemDefault,
        AudioOutputDevice(id: 'pulse/speakers', label: 'Speakers'),
        AudioOutputDevice(id: 'alsa/front', label: 'Front jack'),
      ];

  @override
  Future<bool> select(AudioOutputDevice device) async {
    routed.add(device.id);
    return true;
  }

  @override
  Stream<List<AudioOutputDevice>> get deviceChanges =>
      const Stream<List<AudioOutputDevice>>.empty();
}

void main() {
  late _Backends backends;
  late _Devices devices;
  late _Decoders decoders;
  late ProviderContainer container;

  Future<void> pump(
    WidgetTester tester,
    InMemoryPlaybackPreferences preferences, {
    bool linux = true,
  }) async {
    container = ProviderContainer(
      overrides: <Override>[
        audioBackendServiceProvider.overrideWithValue(linux ? backends : null),
        audioOutputDeviceServiceProvider.overrideWithValue(devices),
        audioDecoderServiceProvider.overrideWithValue(linux ? null : decoders),
        playbackPreferencesProvider.overrideWithValue(preferences),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: SingleChildScrollView(
              child: Column(
                children: <Widget>[
                  AudioSettingsSection(),
                  AdvancedAudioSection(),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> pick(WidgetTester tester, String label) async {
    await tester.ensureVisible(find.byType(DropdownButton<AudioBackend>));
    await tester.tap(find.byType(DropdownButton<AudioBackend>));
    await tester.pumpAndSettle();
    await tester.tap(find.text(label).last);
    await tester.pumpAndSettle();
  }

  setUp(() {
    backends = _Backends();
    devices = _Devices();
    decoders = _Decoders();
  });

  testWidgets('on Android the decoders are chosen, kept and reset',
      (WidgetTester tester) async {
    final InMemoryPlaybackPreferences preferences =
        InMemoryPlaybackPreferences(audioDecoders: 'softwareFirst');
    await pump(tester, preferences, linux: false);
    await container.read(equalizerControllerProvider.future);
    expect(decoders.used, <AudioDecoderOrder>[AudioDecoderOrder.softwareFirst]);

    Future<void> pickDecoders(String label) async {
      final Finder picker = find.byType(DropdownButton<AudioDecoderOrder>);
      await tester.ensureVisible(picker);
      await tester.tap(picker);
      await tester.pumpAndSettle();
      await tester.tap(find.text(label).last);
      await tester.pumpAndSettle();
    }

    await pickDecoders('Hardware first');
    expect(decoders.used.last, AudioDecoderOrder.hardwareFirst);
    expect(await preferences.audioDecoders(), 'hardwareFirst');

    decoders.accepts = false;
    await pickDecoders('Software first');
    expect(
      container.read(audioDecoderControllerProvider).value,
      AudioDecoderOrder.hardwareFirst,
    );
    expect(await preferences.audioDecoders(), 'hardwareFirst');

    decoders.accepts = true;
    await tester.ensureVisible(find.text('Reset audio settings'));
    await tester.tap(find.text('Reset audio settings'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Reset'));
    await tester.pumpAndSettle();
    expect(decoders.used.last, AudioDecoderOrder.automatic);
    expect(await preferences.audioDecoders(), 'automatic');
  });

  testWidgets('an unknown saved decoder choice is the automatic one',
      (WidgetTester tester) async {
    await pump(
      tester,
      InMemoryPlaybackPreferences(audioDecoders: 'quantum'),
      linux: false,
    );
    expect(decoders.used, isEmpty);
  });

  test("Android's outputs are named by what they are", () {
    final AppLocalizations l10n = lookupAppLocalizations(const Locale('en'));
    String label(String id, [String name = '']) =>
        audioOutputLabel(l10n, AudioOutputDevice(id: id, label: name));
    expect(label('android/speaker', 'speaker'), "This device's speaker");
    expect(label('android/usb/FiiO K3', 'FiiO K3'), 'FiiO K3 (USB)');
    expect(label('android/usb', 'usb'), 'USB');
    expect(label('android/bluetooth/A/B', 'A/B'), 'A/B (Bluetooth)');
    expect(label('pulse/speakers', 'Speakers'), 'Speakers');
  });

  testWidgets('a picked sound system is used at once and saved',
      (WidgetTester tester) async {
    final InMemoryPlaybackPreferences preferences =
        InMemoryPlaybackPreferences();
    await pump(tester, preferences);
    expect(backends.used, isEmpty, reason: 'nothing saved, nothing touched');

    await pick(tester, 'ALSA');
    expect(backends.used, <AudioBackend>[AudioBackend.alsa]);
    expect(await preferences.audioBackend(), 'alsa');
  });

  testWidgets('a saved one is put back, an unknown or missing one is not',
      (WidgetTester tester) async {
    await pump(tester, InMemoryPlaybackPreferences(audioBackend: 'pulse'));
    expect(backends.used, <AudioBackend>[AudioBackend.pulseAudio]);

    for (final (bool flatpak, String saved) in <(bool, String)>[
      (false, 'oss'),
      (true, 'pipewire'),
    ]) {
      backends = _Backends(flatpak: flatpak);
      await tester.pumpWidget(const SizedBox());
      await pump(tester, InMemoryPlaybackPreferences(audioBackend: saved));
      expect(backends.used, isEmpty);
      expect(
        container.read(audioBackendControllerProvider).value,
        AudioBackend.auto,
      );
    }
  });

  testWidgets('one the player refuses is neither shown nor saved',
      (WidgetTester tester) async {
    final InMemoryPlaybackPreferences preferences =
        InMemoryPlaybackPreferences();
    await pump(tester, preferences);
    backends.accepts = false;
    await pick(tester, 'ALSA');
    expect(
      container.read(audioBackendControllerProvider).value,
      AudioBackend.auto,
    );
    expect(await preferences.audioBackend(), isNull);
  });

  testWidgets('one that hangs is shown, and can be changed again',
      (WidgetTester tester) async {
    final InMemoryPlaybackPreferences preferences =
        InMemoryPlaybackPreferences();
    await pump(tester, preferences);
    backends.hangs = Completer<void>();
    await pick(tester, 'PulseAudio');
    expect(
      container.read(audioBackendControllerProvider).value,
      AudioBackend.pulseAudio,
    );

    await pick(tester, 'ALSA');
    backends.hangs!.complete();
    await tester.pumpAndSettle();
    expect(
      container.read(audioBackendControllerProvider).value,
      AudioBackend.alsa,
    );
    expect(backends.used.last, AudioBackend.alsa);
    expect(await preferences.audioBackend(), 'alsa');
  });

  testWidgets('a device of another sound system is let go of',
      (WidgetTester tester) async {
    final InMemoryPlaybackPreferences preferences =
        InMemoryPlaybackPreferences(audioOutputDeviceId: 'pulse/speakers');
    await pump(tester, preferences);
    expect(devices.routed, <String>['pulse/speakers']);

    await pick(tester, 'ALSA');
    expect(devices.routed.last, AudioOutputDevice.systemDefaultId);
    expect(await preferences.audioOutputDeviceId(), isNull);

    await tester.ensureVisible(find.byType(DropdownButton<String>));
    await tester.tap(find.byType(DropdownButton<String>));
    await tester.pumpAndSettle();
    expect(find.text('Front jack'), findsWidgets);
    expect(find.text('Speakers'), findsNothing);
  });

  testWidgets('it says when another one plays instead',
      (WidgetTester tester) async {
    backends.playsThrough = 'pipewire';
    await pump(tester, InMemoryPlaybackPreferences(audioBackend: 'pipewire'));
    expect(find.text('Playing through PipeWire.'), findsOneWidget);

    backends.playsThrough = 'pulse';
    await tester.pump(const Duration(seconds: 2));
    await tester.pump();
    expect(
      find.text(
        "PipeWire isn't working right now, so songs play through PulseAudio.",
      ),
      findsOneWidget,
    );
  });

  testWidgets('no sound system is offered without a sound system to choose',
      (WidgetTester tester) async {
    await pump(tester, InMemoryPlaybackPreferences(), linux: false);
    expect(find.byType(DropdownButton<AudioBackend>), findsNothing);
    expect(find.byType(DropdownButton<AudioDecoderOrder>), findsOneWidget);
    expect(find.text('Reset audio settings'), findsOneWidget);
  });

  testWidgets('the reset asks first, then puts all of it back',
      (WidgetTester tester) async {
    final InMemoryPlaybackPreferences preferences = InMemoryPlaybackPreferences(
      normalizeVolume: true,
      volume: 0.4,
      crossfadeSeconds: 6,
      audioBackend: 'alsa',
      audioOutputDeviceId: 'alsa/front',
    );
    await pump(tester, preferences);
    await container.read(equalizerControllerProvider.future);
    await container.read(equalizerControllerProvider.notifier).setEnabled(true);

    Future<void> ask() async {
      await tester.ensureVisible(find.text('Reset audio settings'));
      await tester.tap(find.text('Reset audio settings'));
      await tester.pumpAndSettle();
    }

    await ask();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(await preferences.normalizeVolume(), isTrue);

    await ask();
    await tester.tap(find.text('Reset'));
    await tester.pumpAndSettle();
    expect(await preferences.normalizeVolume(), isFalse);
    expect(await preferences.crossfadeSeconds(), 0);
    expect(
      container.read(equalizerControllerProvider).value!.enabled,
      isFalse,
    );
    expect(await preferences.audioOutputDeviceId(), isNull);
    expect(
      container.read(audioOutputControllerProvider).value!.selected,
      AudioOutputDevice.systemDefault,
    );
    expect(backends.used.last, AudioBackend.auto);
    expect(await preferences.audioBackend(), 'auto');
    expect(await preferences.volume(), 0.4);
  });
}
