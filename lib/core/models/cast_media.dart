/// A track resolved into what the Cast agent needs to play it on a receiver.
///
/// Security: [url] and [artworkUrl] are a server's own, and usually carry a
/// login in their query. They go to the agent (native/linthra_core/src/cast/),
/// which fetches them on this phone and gives the receiver addresses of its
/// own. They are resolved on demand at cast time and never persisted, and
/// [toString] leaves out the query and any userinfo so they can't leak into a
/// log or an error.
class CastMedia {
  const CastMedia({
    required this.url,
    required this.contentType,
    this.title,
    this.artist,
    this.album,
    this.duration,
    this.artworkUrl,
  });

  /// Where the server streams the track.
  final Uri url;

  /// The MIME type hint sent to the receiver (e.g. `audio/mpeg`). The receiver
  /// uses it to pick a decoder.
  final String contentType;

  final String? title;
  final String? artist;
  final String? album;

  /// The track's known duration, sent so the receiver can show the seek-bar
  /// length immediately instead of waiting to probe the stream. Null (or zero)
  /// when unknown, in which case the receiver derives it from the stream.
  final Duration? duration;

  /// Where the server has the cover, or null.
  final Uri? artworkUrl;

  Uri get _safeUrl => Uri(
        scheme: url.scheme,
        host: url.host,
        port: url.hasPort ? url.port : null,
        path: url.path,
      );

  @override
  String toString() =>
      'CastMedia(url: $_safeUrl, contentType: $contentType, title: $title)';
}
