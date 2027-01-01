import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:linthra/core/models/playback_state.dart';
import 'package:linthra/core/models/track.dart';
import 'package:linthra/core/native/linthra_bridge.dart';
import 'package:linthra/core/services/android_playback_controller.dart';
import 'package:linthra/core/services/just_audio_playback_controller.dart';
import 'package:linthra/core/services/local_playable_uri_resolver.dart';

import 'support/fixture_library.dart';

/// Songs following each other in the real ExoPlayer.
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  const int songs = 4;
  const Duration length = Duration(seconds: 4);

  /// How much longer [songs] songs take to play than they last.
  Future<Duration> silence(
    JustAudioPlaybackController controller,
    List<Track> tracks,
  ) async {
    final Stopwatch clock = Stopwatch();
    await controller.playTracks(tracks);
    while (controller.state.position == Duration.zero) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    clock.start();
    final Duration start = controller.state.position;
    final DateTime limit = DateTime.now().add(const Duration(minutes: 1));
    while (controller.state.status != PlaybackStatus.completed) {
      expect(controller.state.status, isNot(PlaybackStatus.error));
      expect(DateTime.now().isBefore(limit), isTrue, reason: 'it hangs');
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(controller.state.currentTrack!.id, tracks.last.id);
    return clock.elapsed + start - length * songs;
  }

  testWidgets(
    'an album plays through without opening its songs one by one',
    (WidgetTester tester) async {
      await tester.runAsync(() async {
        await LinthraBridgeLoader.ensureReady();
        final Directory folder =
            await Directory.systemTemp.createTemp('linthra_gapless');
        addTearDown(() => folder.delete(recursive: true));
        final List<Track> tracks = <Track>[];
        for (int i = 0; i < songs; i++) {
          final File song = File('${folder.path}/$i.flac');
          await song.writeAsBytes(
            FixtureLibrary.flac(comments: <String>[], length: length),
          );
          tracks.add(Track(
            id: '$i',
            title: '$i',
            uri: song.uri.toString(),
            duration: length,
          ));
        }

        final JustAudioPlaybackController oneByOne =
            JustAudioPlaybackController();
        final Duration before = await silence(oneByOne, tracks);
        await oneByOne.dispose();

        final List<String> finished = <String>[];
        final AudioPlayer player = AudioPlayer(handleInterruptions: false);
        int opened = 0;
        player.processingStateStream.listen((ProcessingState state) {
          if (state == ProcessingState.loading) opened++;
        });
        final AndroidPlaybackController gapless = AndroidPlaybackController(
          player: player,
          resolver: const LocalPlayableUriResolver(),
          onTrackCompleted: (Track track) => finished.add(track.id),
        );
        final Duration after = await silence(gapless, tracks);
        await gapless.dispose();

        // ignore: avoid_print
        print('gapless: $songs songs took ${before.inMilliseconds} ms longer '
            'than they last one by one, ${after.inMilliseconds} ms without '
            'a gap');
        expect(finished, <String>['0', '1', '2', '3']);
        expect(opened, 1, reason: 'the others follow in the same player');
        expect(after, lessThan(before));
      });
    },
    skip: !Platform.isAndroid,
  );
}
