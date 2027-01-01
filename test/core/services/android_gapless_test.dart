import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:linthra/core/models/playback_source.dart';
import 'package:linthra/core/models/playback_state.dart';
import 'package:linthra/core/models/track.dart';
import 'package:linthra/core/services/android_playback_controller.dart';
import 'package:linthra/core/services/playable_uri_resolver.dart';

/// ExoPlayer with its playlist, as just_audio shows it.
class _ExoPlayer extends Fake implements AudioPlayer {
  final StreamController<PlayerState> _states =
      StreamController<PlayerState>.broadcast(sync: true);
  final StreamController<Duration> _positions =
      StreamController<Duration>.broadcast(sync: true);
  final StreamController<PlaybackEvent> _events =
      StreamController<PlaybackEvent>.broadcast(sync: true);

  final StreamController<Duration?> _durations =
      StreamController<Duration?>.broadcast(sync: true);

  ConcatenatingAudioSource? playlist;

  /// How often a source was opened.
  int opens = 0;

  @override
  int? currentIndex;
  @override
  bool playing = false;
  @override
  ProcessingState processingState = ProcessingState.idle;
  @override
  PlayerState get playerState => PlayerState(playing, processingState);
  @override
  Duration? get duration => const Duration(seconds: 100);
  @override
  Duration position = Duration.zero;

  List<String> get holds => <String>[
        for (final AudioSource song in playlist!.children)
          (song as UriAudioSource).uri.pathSegments.last,
      ];

  void say() {
    if (_states.isClosed) return;
    _states.add(playerState);
    _events.add(PlaybackEvent(
      processingState: processingState,
      currentIndex: currentIndex,
      duration: duration,
    ));
  }

  void playTo(Duration to) {
    position = to;
    _positions.add(to);
  }

  /// Plays past the end of the song it is on.
  void runOut() {
    if (currentIndex! + 1 < playlist!.children.length) {
      currentIndex = currentIndex! + 1;
      position = Duration.zero;
    } else {
      processingState = ProcessingState.completed;
    }
    say();
  }

  void breaks() => _events.addError(PlayerException(1, 'decoder'));

  @override
  Stream<PlayerState> get playerStateStream => _states.stream;
  @override
  Stream<Duration> get positionStream => _positions.stream;
  @override
  Stream<Duration?> get durationStream => _durations.stream;
  @override
  Stream<PlaybackEvent> get playbackEventStream async* {
    yield PlaybackEvent(
      processingState: processingState,
      currentIndex: currentIndex,
    );
    yield* _events.stream;
  }

  @override
  Future<Duration?> setAudioSource(AudioSource source,
      {bool preload = true,
      int? initialIndex,
      Duration? initialPosition}) async {
    playlist = source as ConcatenatingAudioSource;
    opens++;
    currentIndex = 0;
    position = Duration.zero;
    _durations.add(duration);
    processingState = ProcessingState.ready;
    say();
    return duration;
  }

  @override
  Future<void> setVolume(double value) async {}

  @override
  Future<void> play() async {
    playing = true;
    say();
  }

  @override
  Future<void> pause() async {
    playing = false;
    say();
  }

  @override
  Future<void> seek(Duration? to, {int? index}) async => position = to!;

  @override
  Future<void> dispose() async {
    await _states.close();
    await _positions.close();
    await _durations.close();
    await _events.close();
  }
}

class _Resolver implements PlayableUriResolver {
  const _Resolver();

  @override
  bool handles(Track track) => true;

  @override
  Future<ResolvedPlayable> resolve(Track track) async => ResolvedPlayable(
        Uri.parse('https://server.example/${track.id}'),
        PlaybackSource.streamingDirect,
      );
}

void main() {
  const Duration late = Duration(seconds: 95);

  late _ExoPlayer engine;
  late List<String> finished;
  late AndroidPlaybackController controller;

  setUp(() {
    engine = _ExoPlayer();
    finished = <String>[];
    controller = AndroidPlaybackController(
      player: engine,
      resolver: const _Resolver(),
      onTrackCompleted: (Track track) => finished.add(track.id),
    );
  });
  tearDown(() => controller.dispose());

  String? current() => controller.state.currentTrack?.id;

  Future<void> playInto() async {
    await controller.playTracks(<Track>[
      for (final String id in <String>['a', 'b', 'c'])
        Track(
          id: id,
          title: id,
          uri: 'subsonic:$id',
          duration: const Duration(seconds: 100),
        ),
    ]);
    await pumpEventQueue();
    engine.playTo(late);
    await pumpEventQueue();
  }

  test('the next song is behind this one shortly before the end, and plays',
      () async {
    await playInto();
    expect(engine.holds, <String>['a', 'b']);

    engine.runOut();
    // ExoPlayer moves the song back to the front once the one before is gone.
    await pumpEventQueue();
    engine.currentIndex = 0;
    engine.say();
    await pumpEventQueue();
    expect(current(), 'b');
    expect(controller.state.status, PlaybackStatus.playing);
    expect(engine.holds, <String>['b']);
    expect(finished, <String>['a']);

    engine.playTo(late);
    await pumpEventQueue();
    expect(engine.holds, <String>['b', 'c']);
    engine.runOut();
    await pumpEventQueue();
    expect(current(), 'c');
    expect(engine.opens, 1, reason: 'nothing was opened again');
  });

  test('a queue changed before the end plays what it says', () async {
    await playInto();
    controller.removeFromQueue(0);
    await pumpEventQueue();
    expect(engine.holds, <String>['a']);

    engine.playTo(late + const Duration(seconds: 1));
    await pumpEventQueue();
    expect(engine.holds, <String>['a', 'c']);
  });

  test('a seek or a pause takes it back', () async {
    await playInto();
    await controller.pause();
    await pumpEventQueue();
    expect(engine.holds, <String>['a']);
  });

  test('a next song that breaks playback early is not given again', () async {
    final ExoPlayerFollower next = ExoPlayerFollower();
    addTearDown(next.close);
    final Uri a = Uri.parse('https://server.example/a');
    final Uri b = Uri.parse('https://server.example/b');
    await next.open(engine, a);
    await pumpEventQueue();
    expect(await next.give(a, b), isTrue);
    engine.breaks();
    await pumpEventQueue();

    await next.open(engine, a);
    expect(await next.give(a, b), isFalse);
    expect(engine.holds, <String>['a']);
  });

  test('it is only given behind the song that plays', () async {
    final ExoPlayerFollower next = ExoPlayerFollower();
    addTearDown(next.close);
    final Uri a = Uri.parse('https://server.example/a');
    final Uri b = Uri.parse('https://server.example/b');
    expect(await next.give(a, b), isFalse);
    await next.open(engine, b);
    expect(await next.give(a, b), isFalse);
    expect(await next.letGo(), isFalse);
  });
}
