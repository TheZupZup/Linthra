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
      if (platform.disposed) return;
      await platform.command(<String>['playlist-clear']);
      await platform.command(<String>['loadfile', uri.toString(), 'append']);
    });
  }
}
