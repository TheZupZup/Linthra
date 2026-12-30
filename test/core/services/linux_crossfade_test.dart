import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:linthra/core/models/playback_source.dart';
import 'package:linthra/core/models/playback_state.dart';
import 'package:linthra/core/models/repeat_mode.dart';
import 'package:linthra/core/models/replay_gain.dart';
import 'package:linthra/core/models/track.dart';
import 'package:linthra/core/services/linux_playback_controller.dart';
import 'package:linthra/core/services/playable_uri_resolver.dart';

/// One of the two engines: it plays what it was given when told to, and says
/// where it is when the test moves it.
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
  @override
  double volume = 1;

  /// The loudest it was while it played.
  double loudest = 0;
  bool _playing = false;
  bool disposed = false;
  int stops = 0;
  Completer<void>? stopGate;

  @override
  bool get playing => _playing;
  @override
  Duration? duration;
  @override
  Duration position = Duration.zero;

  String? get song => opened.isEmpty ? null : opened.last;
  bool get listened => _states.hasListener;

  void _say(ProcessingState state) {
    if (!_states.isClosed) _states.add(PlayerState(_playing, state));
  }

  /// Plays its way to [to].
  void playTo(Duration to) {
    position = to;
    _positions.add(to);
  }

  void end() => _say(ProcessingState.completed);

  @override
  Stream<PlayerState> get playerStateStream => _states.stream;
  @override
  Stream<Duration> get positionStream => _positions.stream;
  @override
  Stream<Duration?> get durationStream => _durations.stream;
  @override
  Stream<PlaybackEvent> get playbackEventStream => _events.stream;

  @override
  Future<Duration?> setUrl(String url,
      {Map<String, String>? headers,
      Duration? initialPosition,
      bool preload = true,
      dynamic tag}) async {
    opened.add(Uri.parse(url).pathSegments.last);
    position = Duration.zero;
    duration = const Duration(seconds: 100);
    _say(ProcessingState.loading);
    _durations.add(duration);
    _say(ProcessingState.ready);
    return duration;
  }

  @override
  Future<void> setVolume(double value) async {
    volume = value;
    if (_playing && value > loudest) loudest = value;
  }

  @override
  Future<void> play() async {
    _playing = true;
    if (volume > loudest) loudest = volume;
    _say(ProcessingState.ready);
  }

  @override
  Future<void> pause() async {
    _playing = false;
    _say(ProcessingState.ready);
  }

  @override
  Future<void> stop() async {
    stops++;
    _playing = false;
    await stopGate?.future;
    _say(ProcessingState.idle);
  }

  @override
  Future<void> seek(Duration? to, {int? index}) async => position = to!;

  @override
  Future<void> dispose() async {
    disposed = true;
    await _states.close();
    await _positions.close();
    await _durations.close();
    await _events.close();
  }
}

/// Answers for a song at once, or when the test says so.
class _Resolver implements PlayableUriResolver {
  final Map<String, Completer<void>> gates = <String, Completer<void>>{};
  final Set<String> broken = <String>{};

  @override
  bool handles(Track track) => true;

  @override
  Future<ResolvedPlayable> resolve(Track track) async {
    await gates[track.id]?.future;
    if (broken.contains(track.id)) {
      throw const PlaybackResolutionException(
        'gone',
        kind: PlaybackResolutionErrorKind.serverUnreachable,
      );
    }
    return ResolvedPlayable(
      Uri.parse('https://server.example/${track.id}'),
      PlaybackSource.streamingDirect,
    );
  }
}

Track _song(String id, {String? album, int? number, ReplayGain? gain}) => Track(
      id: id,
      title: id,
      uri: 'subsonic:$id',
      albumName: album,
      trackNumber: number,
      duration: const Duration(seconds: 100),
      replayGain: gain ?? ReplayGain.none,
    );

void main() {
  const Duration start = Duration(milliseconds: 98900);
  const Duration fade = Duration(milliseconds: 99050);

  late _Engine first;
  late _Engine second;
  late _Resolver resolver;
  late List<String> finished;
  late LinuxPlaybackController controller;
  String? output;

  setUp(() {
    first = _Engine();
    second = _Engine();
    resolver = _Resolver();
    finished = <String>[];
    output = 'pipewire';
    controller = LinuxPlaybackController(
      player: first,
      resolver: resolver,
      fadePlayer: () => second,
      audioOutput: () async => output,
      onTrackCompleted: (Track track) => finished.add(track.id),
    )..setCrossfade(1);
  });
  tearDown(() => controller.dispose());

  final List<Track> two = <Track>[_song('a'), _song('b')];

  /// Plays [tracks] up to just before the first one's last second.
  Future<void> playToTheEnd(List<Track> tracks, {int startIndex = 0}) async {
    await controller.playTracks(tracks, startIndex: startIndex);
    await pumpEventQueue();
    first.playTo(start);
    await pumpEventQueue();
  }

  /// And into it.
  Future<void> fadeOut(List<Track> tracks) async {
    await playToTheEnd(tracks);
    first.playTo(fade);
    await pumpEventQueue();
  }

  Future<void> wait(int milliseconds) =>
      Future<void>.delayed(Duration(milliseconds: milliseconds));

  test('is off until asked for', () async {
    controller.setCrossfade(0);
    await fadeOut(two);
    expect(second.opened, isEmpty);
    expect(controller.state.currentTrack?.id, 'a');
    expect(controller.fadesIntoNext, isFalse);
  });

  test('the next song comes up while the one before goes down', () async {
    await fadeOut(two);
    expect(controller.state.currentTrack?.id, 'b');
    expect(controller.state.status, PlaybackStatus.playing);
    expect(finished, <String>['a']);
    expect(first.playing && second.playing, isTrue);
    expect(second.volume, lessThan(0.5), reason: 'it starts from nothing');

    await wait(500);
    // libmpv's level is the cube root of how loud it is.
    double loud(_Engine engine) =>
        engine.volume * engine.volume * engine.volume;
    expect(loud(first), inInclusiveRange(0.2, 0.8));
    expect(loud(first) + loud(second), lessThanOrEqualTo(1.06));

    await wait(700);
    expect(first.playing, isFalse);
    expect(first.stops, 1);
    expect(second.volume, 1);
    expect(second.playing, isTrue);
    expect(finished, <String>['a'], reason: 'once');
  });

  test('the two engines take turns', () async {
    await fadeOut(<Track>[...two, _song('c')]);
    await wait(1200);
    second.playTo(start);
    await pumpEventQueue();
    second.playTo(fade);
    await pumpEventQueue();
    expect(controller.state.currentTrack?.id, 'c');
    expect(first.song, 'c');
    expect(second.listened, isTrue, reason: 'the fade watches it end');
  });

  test('a next song that is slow to open leaves no hole', () async {
    resolver.gates['b'] = Completer<void>();
    await fadeOut(two);
    await wait(300);
    expect(first.playing, isTrue);
    expect(first.volume, 1, reason: 'nothing to fade into yet');

    // It takes so long that the song before ends as it always did.
    first.end();
    resolver.gates['b']!.complete();
    await pumpEventQueue();
    expect(second.playing, isTrue);
    expect(second.volume, 1);
    expect(finished, <String>['a']);
  });

  test('a next song that fails leaves the one before its end', () async {
    resolver.broken.add('b');
    await fadeOut(two);
    expect(controller.state.status, PlaybackStatus.error);
    expect(controller.state.currentTrack?.id, 'b');
    expect(first.playing, isTrue);
    first.end();
    await pumpEventQueue();
    expect(first.playing, isFalse);
  });

  test('a pause stops both, and Play goes on with the new song', () async {
    await fadeOut(two);
    await wait(100);
    second.loudest = 0;
    await controller.pause();
    await pumpEventQueue();
    expect(first.playing || second.playing, isFalse);
    expect(second.loudest, lessThan(1), reason: 'no burst on the way');
    await controller.play();
    await pumpEventQueue();
    expect(first.playing, isFalse);
    expect(second.playing, isTrue);
    expect(second.volume, 1);
  });

  test('a skip, a stop, a seek or a cast ends the song before', () async {
    for (final Future<void> Function() act in <Future<void> Function()>[
      () => controller.skipToNext(),
      () => controller.stop(),
      () => controller.seek(const Duration(seconds: 30)),
      () => controller.suspend(),
    ]) {
      final _Engine old = first = _Engine();
      second = _Engine();
      await controller.dispose();
      controller = LinuxPlaybackController(
        player: first,
        resolver: resolver,
        fadePlayer: () => second,
        audioOutput: () async => output,
      )..setCrossfade(1);
      await fadeOut(<Track>[...two, _song('c')]);
      expect(old.playing, isTrue);
      await act();
      await pumpEventQueue();
      expect(old.playing, isFalse);
      expect(old.stops, 1);
    }
  });

  test('an album in order plays as without it', () async {
    await fadeOut(<Track>[
      _song('a', album: 'Live', number: 1),
      _song('b', album: 'Live', number: 2),
    ]);
    expect(controller.fadesIntoNext, isFalse);
    expect(controller.state.currentTrack?.id, 'a');
    first.end();
    await pumpEventQueue();
    expect(first.opened, <String>['a', 'b']);
    expect(second.opened, isEmpty);
  });

  test('two songs from a CD never fade, one from elsewhere does', () async {
    final List<Track> disc = <Track>[
      for (final int number in <int>[1, 7])
        _song('$number', album: 'CD', number: number)
            .copyWith(uri: 'cdda:disc/$number'),
    ];
    await fadeOut(disc);
    expect(controller.state.currentTrack?.id, '1');
    expect(second.opened, isEmpty);

    await fadeOut(<Track>[disc.first, _song('b')]);
    expect(controller.state.currentTrack?.id, 'b');
  });

  test('a seek into the last seconds plays them', () async {
    await controller.playTracks(two);
    await pumpEventQueue();
    first.playTo(const Duration(seconds: 20));
    await controller.seek(fade);
    first.playTo(fade);
    await pumpEventQueue();
    first.playTo(fade + const Duration(milliseconds: 200));
    await pumpEventQueue();
    expect(controller.state.currentTrack?.id, 'a');
    expect(second.opened, isEmpty);
  });

  test('an output that may take one song at a time gets one', () async {
    for (final String? name in <String?>['alsa', null]) {
      output = name;
      await fadeOut(two);
      expect(controller.state.currentTrack?.id, 'a');
      expect(controller.fadesIntoNext, isFalse);
    }
    expect(second.opened, isEmpty);
  });

  test('repeat', () async {
    controller.setRepeatMode(RepeatMode.one);
    await fadeOut(two);
    expect(controller.state.currentTrack?.id, 'a');

    controller.setRepeatMode(RepeatMode.all);
    await playToTheEnd(two, startIndex: 1);
    first.playTo(fade);
    await pumpEventQueue();
    expect(controller.state.currentTrack?.id, 'a');
    expect(second.song, 'a');
  });

  test('a queue of one under repeat all never fades into itself', () async {
    controller.setRepeatMode(RepeatMode.all);
    await fadeOut(<Track>[_song('a')]);
    expect(second.opened, isEmpty);
  });

  test('each song keeps its own gain, and mute silences both', () async {
    controller.setVolumeNormalizationEnabled(true);
    await playToTheEnd(<Track>[
      _song('a', gain: const ReplayGain(trackGainDb: -18.06)),
      _song('b'),
    ]);
    expect(first.volume, closeTo(0.5, 0.01));
    first.playTo(fade);
    await pumpEventQueue();
    expect(first.volume, lessThan(0.501));

    controller.setMuted(true);
    await pumpEventQueue();
    expect(<double>[first.volume, second.volume], <double>[0, 0]);
    await wait(1200);
    controller.setMuted(false);
    await pumpEventQueue();
    expect(second.volume, 1);
  });

  test('an engine still stopping is not used again', () async {
    first.stopGate = Completer<void>();
    await fadeOut(<Track>[...two, _song('c')]);
    await wait(1200);
    second.playTo(start);
    await pumpEventQueue();
    second.playTo(fade);
    await pumpEventQueue();
    expect(controller.state.currentTrack?.id, 'b', reason: 'a normal end');
    first.stopGate!.complete();
  });

  test('closing during a fade lets go of both', () async {
    await fadeOut(two);
    await controller.dispose();
    expect(first.disposed && second.disposed, isTrue);
  });
}
