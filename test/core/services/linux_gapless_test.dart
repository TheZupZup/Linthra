import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:linthra/core/models/playback_source.dart';
import 'package:linthra/core/models/playback_state.dart';
import 'package:linthra/core/models/repeat_mode.dart';
import 'package:linthra/core/models/track.dart';
import 'package:linthra/core/services/just_audio_playback_controller.dart';
import 'package:linthra/core/services/playable_uri_resolver.dart';

/// Plays what it was given, and goes on to the song behind it when the test
/// says the first one has run out, the way libmpv does.
class _Engine extends Fake implements AudioPlayer {
  final StreamController<PlayerState> _states =
      StreamController<PlayerState>.broadcast(sync: true);
  final StreamController<Duration> _positions =
      StreamController<Duration>.broadcast(sync: true);
  final StreamController<Duration?> _durations =
      StreamController<Duration?>.broadcast(sync: true);
  final StreamController<PlaybackEvent> _events =
      StreamController<PlaybackEvent>.broadcast(sync: true);

  final List<String> opened = <String>[];

  /// The song behind the one playing.
  String? behind;

  /// The song that is heard.
  String? heard;

  @override
  int? currentIndex;
  @override
  bool playing = false;
  @override
  ProcessingState processingState = ProcessingState.idle;
  @override
  PlayerState get playerState => PlayerState(playing, processingState);
  @override
  Duration? duration;
  @override
  Duration position = Duration.zero;

  void say(ProcessingState state) {
    processingState = state;
    if (_states.isClosed) return;
    _states.add(playerState);
    _events.add(PlaybackEvent(
      processingState: state,
      currentIndex: currentIndex,
      duration: duration,
    ));
  }

  void playTo(Duration to) {
    position = to;
    _positions.add(to);
  }

  /// Plays past the end of the song.
  void runOut({bool opens = true}) {
    // libmpv is out of audio for a moment, then has the next one.
    say(ProcessingState.buffering);
    if (behind == null) return say(ProcessingState.completed);
    heard = opens ? behind : null;
    behind = null;
    currentIndex = 1;
    duration = opens ? const Duration(seconds: 50) : null;
    say(opens ? ProcessingState.ready : ProcessingState.idle);
    if (opens) _durations.add(duration);
  }

  @override
  Stream<PlayerState> get playerStateStream => _states.stream;
  @override
  Stream<Duration> get positionStream => _positions.stream;
  @override
  Stream<Duration?> get durationStream => _durations.stream;
  @override
  Stream<PlaybackEvent> get playbackEventStream async* {
    yield PlaybackEvent(processingState: processingState);
    yield* _events.stream;
  }

  @override
  Future<Duration?> setUrl(String url,
      {Map<String, String>? headers,
      Duration? initialPosition,
      bool preload = true,
      dynamic tag}) async {
    heard = Uri.parse(url).pathSegments.last;
    opened.add(heard!);
    behind = null;
    currentIndex = 0;
    position = Duration.zero;
    duration = const Duration(seconds: 100);
    say(ProcessingState.loading);
    _durations.add(duration);
    say(ProcessingState.ready);
    return duration;
  }

  @override
  Future<void> setVolume(double value) async {}

  @override
  Future<void> play() async {
    playing = true;
    say(processingState);
  }

  @override
  Future<void> pause() async {
    playing = false;
    say(processingState);
  }

  @override
  Future<void> stop() async {
    playing = false;
    heard = null;
    say(ProcessingState.idle);
  }

  @override
  Future<void> seek(Duration? to, {int? index}) async {
    position = to!;
    await null;
    say(ProcessingState.ready);
  }

  @override
  Future<void> dispose() async {
    await _states.close();
    await _positions.close();
    await _durations.close();
    await _events.close();
  }
}

class _Resolver implements PlayableUriResolver {
  final Map<String, Completer<void>> gates = <String, Completer<void>>{};
  final List<String> asked = <String>[];

  @override
  bool handles(Track track) => true;

  @override
  Future<ResolvedPlayable> resolve(Track track) async {
    asked.add(track.id);
    await gates[track.id]?.future;
    return ResolvedPlayable(
      Uri.parse('https://server.example/${track.id}'),
      PlaybackSource.streamingDirect,
    );
  }
}

class _Controller extends JustAudioPlaybackController {
  _Controller(this.engine,
      {required super.resolver, required super.onTrackCompleted})
      : super(player: engine, fadePlayer: _Engine.new);

  final _Engine engine;
  final List<String> given = <String>[];
  bool takes = true;

  @override
  bool get engineGoesOn => true;

  @override
  Future<bool> outputMixes() async => true;

  @override
  Future<bool> engineTakesNext(Uri current, Uri next) async {
    if (!takes || current.pathSegments.last != engine.heard) return false;
    given.add(engine.behind = next.pathSegments.last);
    return true;
  }

  @override
  Future<bool> engineLetsGoOfNext() async {
    final bool wentOn = (engine.currentIndex ?? 0) > 0;
    engine.behind = null;
    engine.currentIndex = 0;
    return wentOn;
  }
}

Track _song(String id, {Duration? cueStart}) => Track(
      id: id,
      title: id,
      uri: 'subsonic:$id',
      duration: const Duration(seconds: 100),
      cueStart: cueStart,
    );

void main() {
  const Duration early = Duration(seconds: 80);
  const Duration late = Duration(seconds: 95);

  late _Engine engine;
  late _Resolver resolver;
  late List<String> finished;
  late _Controller controller;

  setUp(() {
    engine = _Engine();
    resolver = _Resolver();
    finished = <String>[];
    controller = _Controller(
      engine,
      resolver: resolver,
      onTrackCompleted: (Track track) => finished.add(track.id),
    );
  });
  tearDown(() => controller.dispose());

  final List<Track> three = <Track>[_song('a'), _song('b'), _song('c')];

  String? current() => controller.state.currentTrack?.id;

  Future<void> playInto(List<Track> tracks, [Duration to = late]) async {
    await controller.playTracks(tracks);
    await pumpEventQueue();
    engine.playTo(to);
    await pumpEventQueue();
  }

  Future<void> runOut({bool opens = true}) async {
    engine.runOut(opens: opens);
    await pumpEventQueue();
  }

  test('the next song is given shortly before the end, once', () async {
    await playInto(three, early);
    expect(controller.given, isEmpty);
    expect(controller.opensNextItself, isFalse);

    engine.playTo(late);
    engine.playTo(late + const Duration(milliseconds: 200));
    await pumpEventQueue();
    expect(controller.given, <String>['b']);
    expect(controller.opensNextItself, isTrue);
    expect(current(), 'a');
  });

  test('the engine goes on by itself and nothing is opened again', () async {
    await playInto(three);
    await runOut();
    expect(current(), 'b');
    expect(controller.state.status, PlaybackStatus.playing);
    expect(controller.state.duration, const Duration(seconds: 50));
    expect(finished, <String>['a']);
    expect(engine.opened, <String>['a']);
    expect(resolver.asked, <String>['a', 'b'], reason: 'one address each');

    engine.playTo(const Duration(seconds: 45));
    await pumpEventQueue();
    await runOut();
    expect(current(), 'c');
    expect(finished, <String>['a', 'b']);
    expect(engine.opened, <String>['a']);

    engine.playTo(const Duration(seconds: 45));
    await pumpEventQueue();
    await runOut();
    expect(finished, <String>['a', 'b', 'c']);
    expect(controller.state.status, PlaybackStatus.completed);
  });

  test('a queue changed before the end plays what it says', () async {
    await playInto(three);
    controller.removeFromQueue(0);
    await pumpEventQueue();
    expect(engine.behind, isNull);

    engine.playTo(late + const Duration(seconds: 1));
    await pumpEventQueue();
    expect(engine.behind, 'c');
    await runOut();
    expect(current(), 'c');
    expect(engine.heard, 'c');
  });

  test('a queue changed while the address is looked up does too', () async {
    resolver.gates['b'] = Completer<void>();
    await playInto(three);
    controller.removeFromQueue(0);
    engine.playTo(late + const Duration(seconds: 1));
    await pumpEventQueue();
    resolver.gates['b']!.complete();
    await pumpEventQueue();
    await runOut();
    expect(current(), 'c');
    expect(engine.heard, 'c');
  });

  test('a song added after the last one follows it', () async {
    await playInto(<Track>[_song('a')]);
    expect(controller.given, isEmpty);
    controller.addToQueue(_song('b'));
    engine.playTo(late + const Duration(seconds: 1));
    await pumpEventQueue();
    await runOut();
    expect(current(), 'b');
    expect(engine.opened, <String>['a']);
  });

  test('pausing and seeking take it back, and it is given again', () async {
    await playInto(three);
    await controller.pause();
    await pumpEventQueue();
    expect(engine.behind, isNull);
    await controller.play();
    await pumpEventQueue();
    engine.playTo(late);
    await pumpEventQueue();
    expect(engine.behind, 'b');

    await controller.seek(const Duration(seconds: 10));
    await pumpEventQueue();
    expect(engine.behind, isNull);
    expect(current(), 'a');
  });

  test('repeating one song never goes on to the next', () async {
    await playInto(three);
    controller.setRepeatMode(RepeatMode.one);
    await pumpEventQueue();
    expect(engine.behind, isNull);
    engine.playTo(late + const Duration(seconds: 1));
    await pumpEventQueue();
    await runOut();
    expect(current(), 'a');
  });

  test('repeating all goes on from the last to the first', () async {
    controller.setRepeatMode(RepeatMode.all);
    await controller.playTracks(<Track>[_song('a'), _song('b')], startIndex: 1);
    await pumpEventQueue();
    engine.playTo(late);
    await pumpEventQueue();
    await runOut();
    expect(current(), 'a');
    expect(engine.opened, <String>['b']);
  });

  test('a song the engine cannot take is opened as usual', () async {
    controller.takes = false;
    await playInto(three);
    expect(controller.opensNextItself, isFalse);
    await runOut();
    expect(current(), 'b');
    expect(engine.opened, <String>['a', 'b']);
    expect(finished, <String>['a']);
  });

  test('a song that does not open when its turn comes is opened as usual',
      () async {
    await playInto(three);
    await runOut(opens: false);
    expect(current(), 'b');
    expect(engine.opened, <String>['a', 'b']);
    expect(finished, <String>['a']);
  });

  test('skipping just as the engine goes on skips one song', () async {
    await playInto(three);
    engine.runOut();
    await controller.skipToNext();
    await pumpEventQueue();
    expect(current(), 'c');
    expect(engine.heard, 'c');
  });

  test('a song that is part of a file is opened with its own start', () async {
    await playInto(<Track>[
      _song('a'),
      _song('b', cueStart: const Duration(seconds: 5)),
    ]);
    expect(controller.given, isEmpty);
  });

  test('songs that fade into each other are not given ahead', () async {
    controller.setCrossfade(3);
    await playInto(three, const Duration(seconds: 93));
    expect(controller.given, isEmpty);
    controller.setCrossfade(0);
    engine.playTo(const Duration(seconds: 94));
    await pumpEventQueue();
    expect(controller.given, <String>['b']);
    controller.setCrossfade(3);
    await pumpEventQueue();
    expect(engine.behind, isNull);
  });
}
