import 'package:just_audio_media_kit/just_audio_media_kit.dart';
import 'package:media_kit/media_kit.dart';

/// Has libmpv start on [uri] while the current song plays, so that opening it
/// next finds the beginning of it, or all of it, in memory.
///
/// libmpv does this for the entry after the current one in its playlist
/// (`prefetch-playlist`), once nothing is left to read for the current one,
/// and keeps what it read until something is opened. The song is still opened
/// by the playback controller: libmpv never moves to it by itself
/// (`keep-open=always`), and one that isn't played after all is let go.
///
/// Holds at most libmpv's usual buffer for it (`demuxer-max-bytes`).
Future<void> openAheadInLibmpv(Uri uri) async {
  for (final Player player in JustAudioMediaKit.livePlayers.values) {
    final PlatformPlayer? platform = player.platform;
    if (platform is! NativePlayer) continue;
    // media_kit takes this lock to open something, in several commands: an
    // entry added in the middle of them would be played instead.
    await NativePlayer.lock.synchronized(() async {
      // One that has a song to go on to ([LibmpvFollower]) keeps it.
      if (platform.disposed || platform.current.length > 1) return;
      await platform.command(<String>['playlist-clear']);
      await platform.command(<String>['loadfile', uri.toString(), 'append']);
    });
  }
}

/// The song libmpv has behind the one it plays, to go on to without a gap.
///
/// Opening a song restarts the output, which is heard as a short silence. A
/// song libmpv goes on to by itself (`gapless-audio=weak`) plays through the
/// same output, right after the last sample of the one before, as long as both
/// have the same rate and channels.
class LibmpvFollower {
  NativePlayer? _player;

  /// Gives libmpv [next] to go on to from [current]. False when it isn't
  /// playing [current].
  Future<bool> give(Uri current, Uri next) async {
    final String playing = Media(current.toString()).uri;
    for (final Player player in JustAudioMediaKit.livePlayers.values) {
      final PlatformPlayer? platform = player.platform;
      if (platform is! NativePlayer) continue;
      // See [openAheadInLibmpv].
      final bool given = await NativePlayer.lock.synchronized(() async {
        if (platform.disposed ||
            platform.current.length != 1 ||
            platform.current.single.uri != playing) {
          return false;
        }
        // Whatever was read ahead: libmpv keeps what it read of it.
        await platform.command(<String>['playlist-clear']);
        await platform.setProperty('gapless-audio', 'weak');
        await platform.setProperty('keep-open', 'yes');
        await platform.add(Media(next.toString()), synchronized: false);
        return true;
      });
      if (given) {
        _player = platform;
        return true;
      }
    }
    return false;
  }

  /// Leaves libmpv only what it plays, to stop at the end of it. True when
  /// that is the song it was given.
  Future<bool> letGo() async {
    final NativePlayer? player = _player;
    _player = null;
    if (player == null) return false;
    return NativePlayer.lock.synchronized(() async {
      if (player.disposed) return false;
      bool wentOn = false;
      if (player.current.length > 1) {
        // Asked, because what it last said may be a moment old.
        wentOn = await player.getProperty('playlist-playing-pos') == '1';
        await player.remove(wentOn ? 0 : 1, synchronized: false);
      }
      await player.setProperty('keep-open', 'always');
      await player.setProperty('gapless-audio', 'no');
      return wentOn;
    });
  }
}
