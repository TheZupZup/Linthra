import '../models/lyrics.dart';
import '../models/track.dart';
import '../sources/music_provider.dart';
import '../sources/webdav/webdav_client.dart';
import '../sources/webdav/webdav_track_mapper.dart';
import 'lyrics_provider.dart';
import 'lyrics_text_parser.dart';

/// The lyrics of songs on a WebDAV server: the file next to the song, as for
/// one on this device. `Song.lrc` has times and goes before `Song.txt`.
///
/// A server that fails throws a `WebDavException`, which names neither the
/// server nor the song, so the screen can say that they couldn't be loaded.
class WebDavLyricsProvider implements LyricsProvider {
  const WebDavLyricsProvider(this._client);

  /// The connected server, or null while there is none.
  final WebDavClient? Function() _client;

  @override
  String get sourceId => MusicProviders.webdav.sourceId;

  @override
  Future<Lyrics?> lyricsFor(Track track) async {
    if (!track.uri.startsWith(WebDavTrackMapper.uriScheme)) return null;
    final WebDavClient? client = _client();
    if (client == null) return null;
    final String path = track.uri.substring(WebDavTrackMapper.uriScheme.length);
    return await _read(client, path, 'lrc', LyricsTextParser.parseLrc) ??
        await _read(client, path, 'txt', LyricsTextParser.parsePlain);
  }

  static Future<Lyrics?> _read(
    WebDavClient client,
    String path,
    String extension,
    Lyrics? Function(String text) parse,
  ) async {
    final String? text = await client.readLyrics(path, extension: extension);
    final Lyrics? lyrics = text == null ? null : parse(text);
    return lyrics != null && lyrics.isNotEmpty ? lyrics : null;
  }
}
