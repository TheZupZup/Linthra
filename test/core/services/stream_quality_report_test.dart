import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:linthra/core/models/playback_source.dart';
import 'package:linthra/core/models/track.dart';
import 'package:linthra/core/services/just_audio_playback_controller.dart';
import 'package:linthra/core/services/playable_uri_resolver.dart';
import 'package:linthra/core/services/stream_quality_service.dart';

import '../../support/fake_audio_player.dart';

class _Player extends FakeAudioPlayer {
  final StreamController<PlaybackEvent> events =
      StreamController<PlaybackEvent>.broadcast(sync: true);

  /// The next open, held until the test lets it finish.
  Completer<void>? opening;

  @override
  Stream<PlaybackEvent> get playbackEventStream => events.stream;
  @override
  Duration get position => const Duration(seconds: 3);
  @override
  bool get playing => true;

  @override
  Future<Duration?> setUrl(
    String url, {
    Map<String, String>? headers,
    Duration? initialPosition,
    bool preload = true,
    dynamic tag,
  }) async {
    await opening?.future;
    return const Duration(minutes: 3);
  }

  @override
  Future<void> play() async {}
  @override
  Future<void> pause() async {}
  @override
  Future<void> stop() async {}
  @override
  Future<void> seek(Duration? position, {int? index}) async {}
}

class _Resolver implements PlayableUriResolver {
  @override
  bool handles(Track track) => true;

  @override
  Future<ResolvedPlayable> resolve(Track track) async => ResolvedPlayable(
        Uri.parse('https://server.example/${track.id}'),
        PlaybackSource.streamingDirect,
        stream: int.parse(track.id),
      );
}

void main() {
  test('what the player buffers is reported under the stream it plays',
      () async {
    final _Player player = _Player();
    final List<StreamEngineReport> reports = <StreamEngineReport>[];
    final JustAudioPlaybackController controller = JustAudioPlaybackController(
      player: player,
      resolver: _Resolver(),
      onStreamReport: reports.add,
    );
    addTearDown(controller.dispose);
    void buffered(int seconds) => player.events.add(PlaybackEvent(
          processingState: ProcessingState.buffering,
          bufferedPosition: Duration(seconds: seconds),
        ));

    buffered(1);
    expect(reports, isEmpty, reason: 'nothing is open yet');

    await controller.playTracks(const <Track>[
      Track(id: '7', title: 'a', uri: 'subsonic:7'),
      Track(id: '8', title: 'b', uri: 'subsonic:8'),
    ]);
    buffered(9);
    expect(reports.single.stream, 7);
    expect(reports.single.buffered, const Duration(seconds: 9));
    expect(reports.single.position, const Duration(seconds: 3));
    expect(reports.single.waiting, isTrue);

    // While the next song opens, the engine may still speak of the last one.
    player.opening = Completer<void>();
    final Future<void> next = controller.skipToNext();
    await pumpEventQueue();
    buffered(10);
    expect(reports, hasLength(1));
    player.opening!.complete();
    await next;
    buffered(2);
    expect(reports.last.stream, 8);
  });

  test('a file on the device is reported as no stream', () async {
    final _Player player = _Player();
    final List<StreamEngineReport> reports = <StreamEngineReport>[];
    final JustAudioPlaybackController controller = JustAudioPlaybackController(
      player: player,
      resolver: _Resolver(),
      onStreamReport: reports.add,
    );
    addTearDown(controller.dispose);
    await controller.playTracks(
        const <Track>[Track(id: '0', title: 'a', uri: '/music/a.flac')]);
    player.events
        .add(PlaybackEvent(bufferedPosition: const Duration(seconds: 9)));
    expect(reports.single.stream, 0);
    expect(reports.single.buffered, const Duration(seconds: 9));
  });
}
