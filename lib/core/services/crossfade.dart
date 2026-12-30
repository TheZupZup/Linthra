import 'dart:async';

import 'package:just_audio/just_audio.dart';

import '../models/track.dart';
import '../native/api/crossfade.dart' as rust;
import '../sources/audio_cd/audio_cd_track_mapper.dart';

/// How long [playing] fades into [next] when the listener asked for [seconds],
/// or null when it doesn't.
Duration? crossfadeLength(int seconds, Track playing, Track next) {
  final int? us = rust.crossfadeLengthUs(
    seconds: seconds,
    playing: _song(playing),
    next: _song(next),
  );
  return us == null ? null : Duration(microseconds: us);
}

rust.CrossfadeSong _song(Track track) => rust.CrossfadeSong(
      durationUs: track.duration.inMicroseconds,
      albumId: track.albumId,
      album: track.albumName,
      disc: track.discNumber,
      number: track.trackNumber,
      onCd: AudioCdTrackMapper.isOnDisc(track.uri),
    );

/// One song fading into the next: the one that ends plays its last seconds in
/// the [player] it was in, while the next one opens in another.
///
/// It starts when the next song is heard ([nextPlays]), so a song that is slow
/// to open leaves no hole: the one before plays on meanwhile, at worst to its
/// end, as without a fade.
class Crossfade {
  Crossfade({
    required this.player,
    required this.track,
    required this.length,
    required void Function() onLevels,
    required void Function() onOver,
  })  : _onLevels = onLevels,
        _onOver = onOver {
    _subscriptions = <StreamSubscription<void>>[
      player.playerStateStream.listen(
        (PlayerState state) {
          if (state.processingState == ProcessingState.completed ||
              state.processingState == ProcessingState.idle) {
            _ended();
          }
        },
        onError: (Object _) => _ended(),
      ),
      player.playbackEventStream
          .listen((PlaybackEvent _) {}, onError: (Object _) => _ended()),
    ];
  }

  /// Plays the song that ends. Whoever made this lets go of it afterwards.
  final AudioPlayer player;

  /// The song that ends.
  final Track track;

  /// How long it was meant to last.
  final Duration length;

  final void Function() _onLevels;
  final void Function() _onOver;
  late final List<StreamSubscription<void>> _subscriptions;

  static const Duration _step = Duration(milliseconds: 25);

  final Stopwatch _clock = Stopwatch();
  Duration _lasts = Duration.zero;
  Timer? _timer;
  bool _closed = false;

  /// How loud each of the two songs is now, 0 to 1.
  double outgoing = 1;
  double incoming = 0;

  /// The next song is heard. Only the first time counts.
  void nextPlays() {
    if (_closed || _timer != null) return;
    final Duration? whole = player.duration;
    final Duration left = whole == null ? length : whole - player.position;
    _lasts = left < length ? left : length;
    _clock.start();
    _timer = Timer.periodic(_step, (_) => _move());
    _move();
  }

  void _move() {
    final rust.CrossfadeLevels levels = rust.crossfadeLevels(
      elapsedUs: _clock.elapsedMicroseconds,
      lengthUs: _lasts.inMicroseconds,
    );
    outgoing = levels.outgoing;
    incoming = levels.incoming;
    if (_clock.elapsed >= _lasts) {
      _over();
    } else {
      _onLevels();
    }
  }

  /// The song that ends is over. The next one still comes up as it was going
  /// to, unless it hasn't started.
  void _ended() {
    if (_timer == null) _over();
  }

  void _over() {
    if (_closed) return;
    close();
    _onOver();
  }

  void close() {
    _closed = true;
    _timer?.cancel();
    for (final StreamSubscription<void> subscription in _subscriptions) {
      unawaited(subscription.cancel());
    }
  }
}
