import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:linthra/core/models/playback_source.dart';
import 'package:linthra/core/models/track.dart';
import 'package:linthra/core/platform/host_platform.dart';
import 'package:linthra/core/services/just_audio_playback_controller.dart';
import 'package:linthra/core/services/playable_uri_resolver.dart';
import 'package:linthra/core/services/routing_playable_uri_resolver.dart';
import 'package:linthra/core/services/stream_quality_service.dart';
import 'package:linthra/data/repositories/host_platform_provider.dart';
import 'package:linthra/features/player/player_providers.dart';

import '../../support/fake_audio_player.dart';

class _Player extends FakeAudioPlayer {
  final StreamController<PlaybackEvent> events =
      StreamController<PlaybackEvent>.broadcast(sync: true);

  final StreamController<Duration?> durations =
      StreamController<Duration?>.broadcast(sync: true);

  /// The next open, held until the test lets it finish.
  Completer<void>? opening;

  @override
  Stream<PlaybackEvent> get playbackEventStream => events.stream;
  @override
  Stream<Duration?> get durationStream => durations.stream;
  @override
  Duration position = const Duration(seconds: 3);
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
  test('in the app, a song that is all there gets the next one ready',
      () async {
    const Duration length = Duration(minutes: 3);
    final _Player player = _Player();
    final List<Uri> opened = <Uri>[];
    final ProviderContainer container = ProviderContainer(
      overrides: <Override>[
        hostPlatformProvider.overrideWithValue(HostPlatform.linux),
        linuxAudioPlayerProvider.overrideWithValue(player),
        playableUriResolverProvider.overrideWithValue(_Resolver()),
        remoteSourceRouterProvider.overrideWithValue(
          RoutingPlayableUriResolver(<PlayableUriResolver>[_Resolver()]),
        ),
        openAheadProvider.overrideWithValue((Uri uri) async => opened.add(uri)),
      ],
    );
    addTearDown(container.dispose);

    container.read(remotePrebufferServiceProvider);
    await container.read(playbackControllerProvider).playTracks(const <Track>[
      Track(id: '7', title: 'a', uri: 'subsonic:7'),
      Track(id: '8', title: 'b', uri: 'subsonic:8'),
    ]);
    player.durations.add(length);
    player.position = length - const Duration(seconds: 5);
    player.events.add(PlaybackEvent(
      processingState: ProcessingState.ready,
      bufferedPosition: length,
    ));
    await pumpEventQueue();
    expect(opened, <Uri>[Uri.parse('https://server.example/8')]);
  });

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
