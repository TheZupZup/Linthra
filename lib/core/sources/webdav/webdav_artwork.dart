import 'webdav_client.dart';
import 'webdav_track_mapper.dart';

/// Turns the cover a WebDAV song keeps into an address it is loaded from.
///
/// That is on this device, where the Rust core passes the image on
/// (native/linthra_core/src/webdav/covers.rs), so the app never holds an
/// address with the server or the password in it.
abstract final class WebDavArtwork {
  /// Null when [reference] is no WebDAV cover, or the server was left. Never
  /// throws: it runs while the screen is built.
  static Uri? resolve(Uri reference, WebDavClient client) {
    if (!reference.isScheme(WebDavTrackMapper.coverScheme)) return null;
    // The version goes along, so a cover that was replaced isn't taken from
    // what Flutter keeps in memory.
    return client
        .coverUrl(reference.path)
        ?.replace(fragment: reference.fragment);
  }
}
