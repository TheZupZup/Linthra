import 'package:just_audio_media_kit/just_audio_media_kit.dart';
import 'package:media_kit/media_kit.dart';

/// Which of libmpv's audio outputs the song plays through (`pipewire`,
/// `pulse`, `alsa`...), or null when nothing plays.
Future<String?> currentLibmpvOutput() async {
  final Iterable<Player> live = JustAudioMediaKit.livePlayers.values;
  final PlatformPlayer? platform = live.isEmpty ? null : live.last.platform;
  if (platform is! NativePlayer) return null;
  // media_kit lets go of a player under this lock.
  return NativePlayer.lock.synchronized(() async {
    if (platform.disposed) return null;
    return platform.getProperty('current-ao');
  });
}
