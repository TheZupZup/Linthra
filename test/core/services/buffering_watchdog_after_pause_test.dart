// A stall the listener resumes into is still bounded by the watchdog.
//
// The mid-stream buffering watchdog was armed only when buffering followed
// `playing` (JustAudioPlaybackController.handleEngineState). A stream that
// stalled after the listener resumed it from a pause, or after a paused seek,
// was never watched, so an engine that never raises an error left the player
// on "Buffering…" for good, with the media session still reporting playing.
// A track's first wait after its source opened, and the open and the move to
// its start before it, are bounded the same way.
//
// A stream that is only slow is told from a dead one by the audio still
// arriving, and is left to fill.
//
// Driven on the real 30 s bound, in fake time.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:linthra/core/models/playback_source.dart';
import 'package:linthra/core/models/playback_state.dart';
import 'package:linthra/core/models/track.dart';
import 'package:linthra/core/services/just_audio_playback_controller.dart';
import 'package:linthra/core/services/playable_uri_resolver.dart';

/// An engine that reports nothing on its own: the test drives every state
/// through [JustAudioPlaybackController.handleEngineState], as a stalled
/// connection that never errors would leave it.
class _SilentPlayer extends Fake implements AudioPlayer {
  final List<String> setUrlCalls = <String>[];
  int playCalls = 0;

  /// How far the source is buffered, as the engine reports it.
  final StreamController<PlaybackEvent> events =
      StreamController<PlaybackEvent>.broadcast(sync: true);

  void buffered(Duration position) =>
      events.add(PlaybackEvent(bufferedPosition: position));

  /// Whether an open, or a seek, is never answered.
  bool opensHang = false;
  bool seeksHang = false;

  @override
  Stream<PlayerState> get playerStateStream =>
      const Stream<PlayerState>.empty();
  @override
  Stream<Duration> get positionStream => const Stream<Duration>.empty();
  @override
  Stream<Duration?> get durationStream => const Stream<Duration?>.empty();
  @override
  Stream<PlaybackEvent> get playbackEventStream => events.stream;

  @override
  Future<Duration?> setUrl(
    String url, {
    Map<String, String>? headers,
    Duration? initialPosition,
    bool preload = true,
    dynamic tag,
  }) async {
    setUrlCalls.add(url);
    if (opensHang) return Completer<Duration?>().future;
    return const Duration(minutes: 3);
  }

  @override
  Future<void> setVolume(double volume) async {}
  @override
  Future<void> play() async => playCalls++;
  @override
  Future<void> pause() async {}
  @override
  Future<void> stop() async {}
  @override
  Future<void> seek(Duration? position, {int? index}) =>
      seeksHang ? Completer<void>().future : Future<void>.value();
  @override
  Future<void> dispose() async {}
}

class _Resolver implements PlayableUriResolver {
  final List<String> calls = <String>[];

  @override
  bool handles(Track track) => true;

  @override
  Future<ResolvedPlayable> resolve(Track track) async {
    calls.add(track.uri);
    return ResolvedPlayable(
      Uri.parse('https://server.example/stream/${track.id}?n=${calls.length}'),
      PlaybackSource.streamingDirect,
    );
  }
}

/// Disposes [controller] inside the test body, so no timer of its outlives the
/// test. Awaiting dispose itself would wait on the fake clock for good.
Future<void> _dispose(
  WidgetTester tester,
  JustAudioPlaybackController controller,
) async {
  unawaited(controller.dispose());
  await tester.pump();
}

const Track _song = Track(
  id: 'j',
  title: 'Song',
  uri: 'jellyfin:j',
  duration: Duration(minutes: 3),
);

void main() {
  // The production watchdog bound (30 s), driven on virtual time.
  const Duration watchdog = Duration(seconds: 30);

  testWidgets(
      'path A: a stall resumed after a long pause is still bounded by the '
      'watchdog', (WidgetTester tester) async {
    final _SilentPlayer player = _SilentPlayer();
    final _Resolver resolver = _Resolver();
    final JustAudioPlaybackController controller = JustAudioPlaybackController(
      player: player,
      resolver: resolver,
    )..streamRetryBackoff = Duration.zero;
    await controller.playTracks(<Track>[_song]);
    controller.handleEngineState(PlayerState(true, ProcessingState.ready));
    expect(controller.state.status, PlaybackStatus.playing);

    // The connection stalls mid-song.
    controller.handleEngineState(PlayerState(true, ProcessingState.buffering));
    expect(controller.state.status, PlaybackStatus.buffering);

    // The listener pauses during the stall and stays paused past the bound.
    await controller.pause();
    controller.handleEngineState(PlayerState(false, ProcessingState.buffering));
    expect(controller.state.status, PlaybackStatus.loading);
    await tester.pump(watchdog * 2);

    // They press Play; the engine goes on buffering and never errors.
    await controller.play();
    controller.handleEngineState(PlayerState(true, ProcessingState.buffering));
    expect(controller.state.status, PlaybackStatus.buffering);
    await tester.pump(watchdog * 4);

    final PlaybackState stuck = controller.state;
    await _dispose(tester, controller);
    expect(resolver.calls, hasLength(greaterThan(1)),
        reason: 'the dead stream is never reconnected');
    expect(stuck.status, isNot(PlaybackStatus.buffering),
        reason: '"Buffering…" (reported as playing) for good');
  });

  testWidgets(
      'path B: a stall after a paused seek and Play is still bounded by the '
      'watchdog', (WidgetTester tester) async {
    final _SilentPlayer player = _SilentPlayer();
    final _Resolver resolver = _Resolver();
    final JustAudioPlaybackController controller = JustAudioPlaybackController(
      player: player,
      resolver: resolver,
    )..streamRetryBackoff = Duration.zero;
    await controller.playTracks(<Track>[_song]);
    controller.handleEngineState(PlayerState(true, ProcessingState.ready));

    // Paused, then a seek into a part of the stream that is not buffered.
    await controller.pause();
    controller.handleEngineState(PlayerState(false, ProcessingState.ready));
    expect(controller.state.status, PlaybackStatus.paused);
    await controller.seek(const Duration(minutes: 2));
    controller.handleEngineState(PlayerState(false, ProcessingState.buffering));
    expect(controller.state.status, PlaybackStatus.loading);

    // Play: the engine buffers and the server never answers or errors.
    await controller.play();
    controller.handleEngineState(PlayerState(true, ProcessingState.buffering));
    expect(controller.state.status, PlaybackStatus.buffering);
    await tester.pump(watchdog * 4);

    final PlaybackState stuck = controller.state;
    await _dispose(tester, controller);
    expect(resolver.calls, hasLength(greaterThan(1)),
        reason: 'the dead stream is never reconnected');
    expect(stuck.status, isNot(PlaybackStatus.buffering),
        reason: '"Buffering…" (reported as playing) for good');
  });

  testWidgets('a source that opens but never fills is bounded too',
      (WidgetTester tester) async {
    final _SilentPlayer player = _SilentPlayer();
    final _Resolver resolver = _Resolver();
    final JustAudioPlaybackController controller = JustAudioPlaybackController(
      player: player,
      resolver: resolver,
    )..streamRetryBackoff = Duration.zero;
    await controller.playTracks(<Track>[_song]);
    controller.handleEngineState(PlayerState(true, ProcessingState.buffering));
    await tester.pump(watchdog + const Duration(seconds: 1));

    final int resolves = resolver.calls.length;
    await _dispose(tester, controller);
    expect(resolves, 2);
  });

  testWidgets('a slow stream is left to fill, for a while',
      (WidgetTester tester) async {
    final _SilentPlayer player = _SilentPlayer();
    final _Resolver resolver = _Resolver();
    final JustAudioPlaybackController controller = JustAudioPlaybackController(
      player: player,
      resolver: resolver,
    )..streamRetryBackoff = Duration.zero;
    await controller.playTracks(<Track>[_song]);
    controller.handleEngineState(PlayerState(true, ProcessingState.ready));
    player.buffered(const Duration(seconds: 60));
    controller.handleEngineState(PlayerState(true, ProcessingState.buffering));

    // A second of audio every half minute: slow, but not dead.
    for (int second = 61; second <= 63; second++) {
      player.buffered(Duration(seconds: second));
      await tester.pump(watchdog);
      expect(resolver.calls, hasLength(1), reason: 'cut off at $second s');
    }
    expect(controller.state.status, PlaybackStatus.buffering);
    // It never gets anywhere, so in the end it is reconnected.
    player.buffered(const Duration(seconds: 64));
    await tester.pump(watchdog);
    await tester.pump();

    final int resolves = resolver.calls.length;
    await _dispose(tester, controller);
    expect(resolves, 2);
  });

  testWidgets('an open the engine never answers is bounded',
      (WidgetTester tester) async {
    final _SilentPlayer player = _SilentPlayer()..opensHang = true;
    final JustAudioPlaybackController controller = JustAudioPlaybackController(
      player: player,
      resolver: _Resolver(),
    );
    unawaited(controller.playTracks(<Track>[_song]));
    await tester.pump();
    expect(player.setUrlCalls, hasLength(1));
    expect(controller.state.status, PlaybackStatus.loading);

    // Audio still arriving buys it another look, silence doesn't.
    player.buffered(Duration.zero);
    player.buffered(const Duration(seconds: 1));
    await tester.pump(watchdog);
    expect(controller.state.status, PlaybackStatus.loading);
    await tester.pump(watchdog);
    await tester.pump();

    final PlaybackStatus status = controller.state.status;
    await _dispose(tester, controller);
    expect(status, PlaybackStatus.error);
  });

  testWidgets('so is a move to where the track should start',
      (WidgetTester tester) async {
    final _SilentPlayer player = _SilentPlayer();
    final JustAudioPlaybackController controller = JustAudioPlaybackController(
      player: player,
      resolver: _Resolver(),
    );
    player.seeksHang = true;
    unawaited(controller.playTracks(<Track>[_song]));
    unawaited(controller.seek(const Duration(minutes: 2)));
    await tester.pump();
    expect(player.playCalls, 0);
    await tester.pump(watchdog);
    await tester.pump();

    final PlaybackStatus status = controller.state.status;
    await _dispose(tester, controller);
    expect(status, PlaybackStatus.error);
  });

  testWidgets('control: the same stall straight from playing IS bounded',
      (WidgetTester tester) async {
    final _SilentPlayer player = _SilentPlayer();
    final _Resolver resolver = _Resolver();
    final JustAudioPlaybackController controller = JustAudioPlaybackController(
      player: player,
      resolver: resolver,
    )..streamRetryBackoff = Duration.zero;
    await controller.playTracks(<Track>[_song]);
    controller.handleEngineState(PlayerState(true, ProcessingState.ready));
    controller.handleEngineState(PlayerState(true, ProcessingState.buffering));
    await tester.pump(watchdog + const Duration(seconds: 1));

    final int resolves = resolver.calls.length;
    await _dispose(tester, controller);
    expect(resolves, 2, reason: 'the watchdog reconnects a playing stall');
  });
}
