import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:linthra/core/models/playback_failure.dart';
import 'package:linthra/core/models/playback_source.dart';
import 'package:linthra/core/models/playback_state.dart';
import 'package:linthra/core/models/track.dart';
import 'package:linthra/core/services/just_audio_playback_controller.dart';
import 'package:linthra/core/services/linux_output_loss.dart';
import 'package:linthra/core/services/playable_uri_resolver.dart';
import 'package:linthra/core/services/playback_recovery_policy.dart';

/// libmpv with a sound server that can go away.
class _Engine extends Fake implements AudioPlayer {
  final StreamController<PlayerState> _states =
      StreamController<PlayerState>.broadcast(sync: true);
  final StreamController<Duration> _positions =
      StreamController<Duration>.broadcast(sync: true);

  final List<String> opened = <String>[];
  Duration? startedAt;
  bool hasOutput = true;
  void Function()? onLost;

  @override
  bool playing = false;
  @override
  ProcessingState processingState = ProcessingState.idle;
  @override
  PlayerState get playerState => PlayerState(playing, processingState);
  @override
  Duration position = Duration.zero;
  @override
  Duration? get duration => const Duration(seconds: 100);
  @override
  int? get currentIndex => 0;

  void say(ProcessingState state) {
    processingState = state;
    if (!_states.isClosed) _states.add(playerState);
  }

  void playTo(Duration to) {
    position = to;
    _positions.add(to);
  }

  /// It drops the song, and says why right after.
  void losesOutput() {
    hasOutput = false;
    say(ProcessingState.idle);
    onLost!();
  }

  @override
  Stream<PlayerState> get playerStateStream => _states.stream;
  @override
  Stream<Duration> get positionStream => _positions.stream;
  @override
  Stream<Duration?> get durationStream => const Stream<Duration?>.empty();
  @override
  Stream<PlaybackEvent> get playbackEventStream =>
      const Stream<PlaybackEvent>.empty();

  @override
  Future<Duration?> setUrl(String url,
      {Map<String, String>? headers,
      Duration? initialPosition,
      bool preload = true,
      dynamic tag}) async {
    opened.add(Uri.parse(url).pathSegments.last);
    position = Duration.zero;
    say(ProcessingState.loading);
    say(ProcessingState.ready);
    return duration;
  }

  @override
  Future<void> setVolume(double value) async {}

  @override
  Future<void> play() async {
    playing = true;
    startedAt = position;
    hasOutput ? say(processingState) : losesOutput();
  }

  @override
  Future<void> pause() async {
    playing = false;
    say(processingState);
  }

  @override
  Future<void> stop() async {
    playing = false;
    say(ProcessingState.idle);
  }

  @override
  Future<void> seek(Duration? to, {int? index}) async => position = to!;

  @override
  Future<void> dispose() async {
    await _states.close();
    await _positions.close();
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
  const Duration heard = Duration(seconds: 42);
  const List<Track> two = <Track>[
    Track(id: 'a', title: 'a', uri: 'subsonic:a'),
    Track(id: 'b', title: 'b', uri: 'subsonic:b'),
  ];

  late _Engine engine;
  late JustAudioPlaybackController controller;

  setUp(() {
    engine = _Engine();
    controller = JustAudioPlaybackController(
      player: engine,
      resolver: const _Resolver(),
      automaticRecovery: const PlaybackRecoveryPolicy(),
    );
    engine.onLost = controller.engineLostOutput;
  });
  tearDown(() => controller.dispose());

  Future<void> playSome(WidgetTester tester) async {
    unawaited(controller.playTracks(two));
    await tester.pump();
    await tester.pump();
    engine.playTo(heard);
    await tester.pump();
  }

  testWidgets('a song goes on where it was once the output is back',
      (WidgetTester tester) async {
    await playSome(tester);
    engine.losesOutput();
    await tester.pump();
    expect(controller.state.currentTrack!.id, 'a');
    expect(controller.state.status, PlaybackStatus.reconnecting);
    expect(controller.state.position, heard);
    expect(engine.playing, isFalse);

    engine.hasOutput = true;
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(controller.state.status, PlaybackStatus.playing);
    expect(engine.opened, <String>['a', 'a']);
    expect(engine.startedAt, heard);
  });

  testWidgets('an output that stays away is said, and the queue stays put',
      (WidgetTester tester) async {
    await playSome(tester);
    engine.losesOutput();
    for (int i = 0; i < 60; i++) {
      await tester.pump(const Duration(seconds: 1));
    }
    final PlaybackFailure failure = controller.state.failure!;
    expect(failure.cause, PlaybackFailureCause.audioOutputUnavailable);
    expect(failure.reason, PlaybackFailureReason.noAudioOutput);
    expect(failure.canRetry, isTrue);
    expect(controller.state.status, PlaybackStatus.error);
    expect(controller.state.position, heard);
    expect(engine.opened, <String>['a', 'a', 'a', 'a'], reason: 'three tries');

    engine.hasOutput = true;
    unawaited(controller.retryCurrentTrack());
    await tester.pump();
    await tester.pump();
    expect(controller.state.status, PlaybackStatus.playing);
    expect(engine.startedAt, heard);
  });

  test('only a missing output counts as one', () {
    expect(
      LibmpvOutputLoss.saysNoOutput(
        'Could not open/initialize audio device -> no sound.',
      ),
      isTrue,
    );
    expect(LibmpvOutputLoss.saysNoOutput('Failed to open x.flac.'), isFalse);
  });
}
