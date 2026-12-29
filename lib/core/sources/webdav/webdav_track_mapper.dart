import '../../models/track.dart';
import '../../native/api/webdav.dart';

/// Turns a song the scan of a WebDAV server found into a [Track].
abstract final class WebDavTrackMapper {
  /// What a WebDAV song's uri starts with. Its path below the server's
  /// address follows, percent-encoded, and nothing else: no address, name or
  /// password (see native/linthra_core/src/webdav/song.rs).
  static const String uriScheme = 'webdav:';

  /// The scheme of a WebDAV cover: `webdav-cover:<path>#<version>`, an image
  /// or a song with one in it. No address, name or password either
  /// (native/linthra_core/src/webdav/cover.rs).
  static const String coverScheme = 'webdav-cover';

  static Track fromSong(WebdavSong song) => Track(
        id: song.id,
        uri: song.uri,
        title: song.title,
        artistName: song.artist,
        albumName: song.album,
        albumArtistName: song.albumArtist,
        duration: Duration(microseconds: song.durationMicros),
        trackNumber: song.trackNumber,
        discNumber: song.discNumber,
        artworkUri: song.cover == null ? null : Uri.tryParse(song.cover!),
        // The nearest a file has to a date it was added.
        serverAddedAt: song.modified == null
            ? null
            : DateTime.fromMillisecondsSinceEpoch(song.modified! * 1000),
      );
}
