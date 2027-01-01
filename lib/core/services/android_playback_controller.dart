import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart';

import 'just_audio_playback_controller.dart';
import 'playable_uri_resolver.dart';
import 'playback_candidate_source.dart';
import 'playback_recovery_policy.dart';
import 'stream_quality_service.dart';

/// Playback on Android, through ExoPlayer.
///
/// Everything is [JustAudioPlaybackController]'s, except that each song goes
/// in as a playlist of its own. ExoPlayer plays from one entry to the next
/// without a gap (it trims an MP3's or AAC's padding as well), so the song
/// that comes next is added behind the one playing shortly before it ends.
class AndroidPlaybackController extends JustAudioPlaybackController {
  factory AndroidPlaybackController({
    AudioPlayer? player,
    required PlayableUriResolver resolver,
    PlaybackCandidateSource candidates = const NoFallbackCandidateSource(),
    PlayableUriResolver? streamingFallbackResolver,
    TrackCompletionCallback? onTrackCompleted,
    PlaybackRecoveryPolicy? automaticRecovery,
    void Function(StreamEngineReport report)? onStreamReport,
  }) =>
      AndroidPlaybackController._(
        player: player,
        resolver: resolver,
        candidates: candidates,
        streamingFallbackResolver: streamingFallbackResolver,
        onTrackCompleted: onTrackCompleted,
        automaticRecovery: automaticRecovery,
        onStreamReport: onStreamReport,
      );

  AndroidPlaybackController._({
    super.player,
    super.resolver,
    super.candidates,
    super.streamingFallbackResolver,
    super.onTrackCompleted,
    super.automaticRecovery,
    super.onStreamReport,
  });

  final ExoPlayerFollower _next = ExoPlayerFollower();

  @override
  bool get engineGoesOn => true;

  @override
  Future<Duration?> openInPlayer(AudioPlayer player, Uri uri) =>
      _next.open(player, uri);

  @override
  Future<bool> engineTakesNext(Uri current, Uri next) =>
      _next.give(current, next);

  @override
  Future<bool> engineLetsGoOfNext() => _next.letGo();

  @override
  Future<void> dispose() async {
    await _next.close();
    await super.dispose();
  }
}

/// The song ExoPlayer has behind the one it plays, to go on to without a gap.
@visibleForTesting
class ExoPlayerFollower {
  AudioPlayer? _player;
  ConcatenatingAudioSource? _playlist;
  List<Uri> _songs = const <Uri>[];
  StreamSubscription<PlaybackEvent>? _errors;

  /// One that broke playback before its turn: ExoPlayer starts on a song's
  /// decoder while the one before still sounds. It is left for the ordinary
  /// open, whose failure is its own.
  Uri? _broken;

  /// One change after the other, so an index still means the same song when it
  /// is used.
  Future<void> _last = Future<void>.value();

  Future<Duration?> open(AudioPlayer player, Uri uri) {
    if (_player != player) {
      unawaited(_errors?.cancel());
      _player = player;
      _errors = player.playbackEventStream.listen(
        (_) {},
        onError: (Object _) {
          if (_songs.length > 1 && player.currentIndex == 0) {
            _broken = _songs.last;
          }
        },
      );
    }
    final ConcatenatingAudioSource playlist = ConcatenatingAudioSource(
      children: <AudioSource>[AudioSource.uri(uri)],
    );
    _playlist = playlist;
    _songs = <Uri>[uri];
    return player.setAudioSource(playlist);
  }

  /// Gives ExoPlayer [next] to go on to from [current]. False when it isn't
  /// playing [current] alone.
  Future<bool> give(Uri current, Uri next) => _inTurn(() async {
        final ConcatenatingAudioSource? playlist = _playlist;
        if (playlist == null ||
            _songs.length != 1 ||
            _songs.single != current ||
            next == _broken) {
          return false;
        }
        _songs = <Uri>[current, next];
        await playlist.add(AudioSource.uri(next));
        return _playlist == playlist;
      });

  /// Leaves ExoPlayer only what it plays. True when that is the song it was
  /// given.
  Future<bool> letGo() => _inTurn(() async {
        final ConcatenatingAudioSource? playlist = _playlist;
        if (playlist == null || _songs.length != 2) return false;
        final bool wentOn = (_player?.currentIndex ?? 0) > 0;
        _songs = <Uri>[if (wentOn) _songs.last else _songs.first];
        await playlist.removeAt(wentOn ? 0 : 1);
        return wentOn;
      });

  Future<T> _inTurn<T>(Future<T> Function() change) {
    final Future<T> done = _last.then((_) => change());
    _last = done.then((_) {}, onError: (Object _) {});
    return done;
  }

  Future<void> close() async => _errors?.cancel();
}
