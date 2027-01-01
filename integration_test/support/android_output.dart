import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:linthra/core/models/audio_output_device.dart';
import 'package:linthra/core/native/linthra_bridge.dart';
import 'package:linthra/core/services/android_audio_output_device_service.dart';
import 'package:linthra/core/services/audio_decoder_service.dart';

import 'fixture_library.dart';

/// The chosen output and decoders, in the real ExoPlayer.
void androidOutputTests() {
  testWidgets(
    'a song plays on with any output and any decoders',
    (WidgetTester tester) async {
      await tester.runAsync(() async {
        await LinthraBridgeLoader.ensureReady();
        final Directory folder =
            await Directory.systemTemp.createTemp('linthra_output');
        addTearDown(() => folder.delete(recursive: true));
        final File song = File('${folder.path}/song.flac');
        await song.writeAsBytes(
          FixtureLibrary.flac(
            comments: <String>[],
            length: const Duration(seconds: 30),
          ),
        );

        final AndroidAudioOutputDeviceService outputs =
            AndroidAudioOutputDeviceService();
        const AndroidAudioDecoderService decoders =
            AndroidAudioDecoderService();
        final List<AudioOutputDevice> listed = await outputs.devices();
        // ignore: avoid_print
        print('outputs: ${listed.map((AudioOutputDevice d) => d.id)}');
        expect(listed.length, greaterThan(1));

        final AudioPlayer player = AudioPlayer();
        addTearDown(player.dispose);

        Future<void> keepsPlaying(String doing) async {
          final Duration from = player.position;
          final DateTime limit =
              DateTime.now().add(const Duration(seconds: 20));
          // Past what was already buffered for the output before it.
          while (player.position < from + const Duration(seconds: 1)) {
            expect(DateTime.now().isBefore(limit), isTrue, reason: doing);
            await Future<void>.delayed(const Duration(milliseconds: 50));
          }
        }

        for (final AudioDecoderOrder order in AudioDecoderOrder.values) {
          expect(await decoders.use(order), isTrue);
          await player.setFilePath(song.path);
          // Completes when the song stops.
          player.play().ignore();
          await keepsPlaying('$order');
        }
        for (final AudioOutputDevice output in <AudioOutputDevice>[
          ...listed.skip(1),
          listed.first,
        ]) {
          expect(await outputs.select(output), isTrue);
          await keepsPlaying(output.id);
        }
        expect(
          await outputs.select(
            const AudioOutputDevice(id: 'android/usb/none', label: 'none'),
          ),
          isFalse,
        );
        await decoders.use(AudioDecoderOrder.automatic);
      });
    },
    skip: !Platform.isAndroid,
  );
}
