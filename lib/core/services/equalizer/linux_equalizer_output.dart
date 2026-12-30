import 'package:just_audio_media_kit/just_audio_media_kit.dart';
import 'package:media_kit/media_kit.dart';

import '../../native/api/equalizer.dart';
import 'equalizer_output.dart';

/// The equalizer on Linux: ffmpeg's filters inside libmpv, through its `af`
/// property. Changing it doesn't interrupt the song.
///
/// A player that has the filters keeps them, flat, once the equalizer is off.
/// They play in floating point, so taking them out has libmpv open its output
/// again in another format, and putting them back while it does that ended in
/// loud noise for the rest of the song (libmpv 0.37). A player created while
/// the equalizer is off never has them.
///
/// It is set on the players there are and, as the audio output is, in
/// `JustAudioMediaKit.mpvProperties` for the ones created later. The song is
/// turned down inside the filters, so the volume ReplayGain and the listener
/// set stays as it is.
class LinuxEqualizerOutput implements EqualizerOutput {
  const LinuxEqualizerOutput();

  static const String _property = 'af';

  @override
  Future<bool> isSupported() async => true;

  /// A new player already has it from `mpvProperties`. Asking again is how a
  /// libmpv that refuses it is noticed.
  @override
  Stream<void> get restarted => JustAudioMediaKit.livePlayersChanged.stream;

  @override
  Future<bool> apply(EqualizerTuning? tuning) async {
    JustAudioMediaKit.mpvProperties = <String, String>{
      ...JustAudioMediaKit.mpvProperties,
      _property: tuning?.mpvFilters ?? '',
    };
    bool playing = true;
    for (final Player player in JustAudioMediaKit.livePlayers.values.toList()) {
      final PlatformPlayer? platform = player.platform;
      if (platform is! NativePlayer || platform.disposed) continue;
      // Before the lock: a player that is starting takes it itself.
      await platform.waitForPlayerInitialization;
      // media_kit lets go of a player under this lock.
      await NativePlayer.lock.synchronized(() async {
        if (platform.disposed) return;
        if (tuning == null) {
          final String before = await platform.getProperty(_property);
          if (before.isEmpty) return;
        }
        await platform.setProperty(
          _property,
          tuning?.mpvFilters ?? equalizerFlatMpvFilters(),
        );
        // libmpv keeps what it had when it refuses, and media_kit doesn't say.
        final String now = await platform.getProperty(_property);
        if (now.isEmpty) playing = false;
      });
    }
    return playing;
  }
}
