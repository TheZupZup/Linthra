import 'dart:async';

import 'package:just_audio_media_kit/just_audio_media_kit.dart';
import 'package:media_kit/media_kit.dart';

/// Hears libmpv say that it found no audio output to play through: the sound
/// server went away, or the card did, and nothing else would take the song.
///
/// just_audio only sees an idle engine then, which reads like a file or a
/// stream that broke. The words are the one thing that tells them apart.
class LibmpvOutputLoss {
  LibmpvOutputLoss(this._onLost) {
    _registry =
        JustAudioMediaKit.livePlayersChanged.stream.listen((_) => _follow());
    _follow();
  }

  final void Function() _onLost;
  late final StreamSubscription<void> _registry;
  final Map<String, StreamSubscription<String>> _players =
      <String, StreamSubscription<String>>{};

  void _follow() {
    final Map<String, Player> live = JustAudioMediaKit.livePlayers;
    _players.removeWhere((String id, StreamSubscription<String> errors) {
      if (live.containsKey(id)) return false;
      unawaited(errors.cancel());
      return true;
    });
    for (final MapEntry<String, Player> player in live.entries) {
      _players[player.key] ??= player.value.stream.error.listen((String error) {
        if (saysNoOutput(error)) _onLost();
      });
    }
  }

  /// What libmpv logs when none of its audio outputs opened
  /// (`reinit_audio_filters_and_output` in its player/audio.c).
  static bool saysNoOutput(String error) =>
      error.startsWith('Could not open/initialize audio device');

  Future<void> close() async {
    await _registry.cancel();
    for (final StreamSubscription<String> errors in _players.values) {
      await errors.cancel();
    }
    _players.clear();
  }
}
