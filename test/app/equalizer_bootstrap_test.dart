import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linthra/app/application_lifecycle.dart';
import 'package:linthra/core/models/equalizer_settings.dart';
import 'package:linthra/core/services/equalizer/equalizer_output.dart';
import 'package:linthra/data/repositories/in_memory_playback_preferences.dart';
import 'package:linthra/data/repositories/playback_preferences_provider.dart';
import 'package:linthra/features/player/equalizer_providers.dart';
import 'package:linthra/features/settings/playback/equalizer_controller.dart';

import '../support/counting_audio_player.dart';
import '../support/lifecycle_test_graph.dart';
import '../support/recording_media_session.dart';

/// A saved equalizer is on before anything can play, so a restored song or one
/// that Android Auto starts already has it.
void main() {
  final TestWidgetsFlutterBinding binding =
      TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    final Directory temp =
        Directory.systemTemp.createTempSync('linthra-equalizer-bootstrap');
    addTearDown(() => temp.deleteSync(recursive: true));
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (MethodCall call) async => temp.path,
    );
    addTearDown(
      () => binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        null,
      ),
    );
  });

  test('a saved equalizer is applied at startup, then each change', () async {
    final _Output output = _Output();
    final ProviderContainer container = ProviderContainer(
      overrides: <Override>[
        ...linuxLifecycleOverrides(audioPlayer: CountingAudioPlayer()),
        playbackPreferencesProvider.overrideWithValue(
          InMemoryPlaybackPreferences(equalizer: '1;on;custom;3,0,0,0,0'),
        ),
        equalizerOutputProvider.overrideWithValue(output),
      ],
    );
    addTearDown(container.dispose);
    final ApplicationHandle handle = await bootstrapApplication(
      container,
      mediaSessionBinding:
          RecordingMediaSessionBinding(session: RecordingMediaSession()),
    );
    addTearDown(handle.shutdown);
    await pumpEventQueue();
    expect(output.asked.single?.gains.first, 3);

    await container
        .read(equalizerControllerProvider.notifier)
        .setEnabled(false);
    await pumpEventQueue();
    expect(output.asked.last, isNull);
  });
}

class _Output implements EqualizerOutput {
  final List<EqualizerTuning?> asked = <EqualizerTuning?>[];

  @override
  Future<bool> isSupported() async => true;

  @override
  Stream<void> get restarted => const Stream<void>.empty();

  @override
  Future<bool> apply(EqualizerTuning? tuning) async {
    asked.add(tuning);
    return true;
  }
}
