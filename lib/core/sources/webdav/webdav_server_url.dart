import '../server_url_normalizer.dart';
import 'webdav_exception.dart';

/// Reads the server address typed into the WebDAV settings.
///
/// The path is kept whole: on a WebDAV server it says which files are meant
/// (`/remote.php/dav/files/alice`), so nothing is guessed away from it.
abstract final class WebDavServerUrl {
  /// The address without a trailing slash, `https` when no scheme was typed.
  /// Throws a [WebDavException] when it can't be used, one with a name or
  /// password in it included.
  static String normalize(String input) {
    final String trimmed = input.trim();
    final int scheme = trimmed.indexOf('://');
    final String authority =
        trimmed.substring(scheme < 0 ? 0 : scheme + 3).split('/').first;
    if (authority.contains('@')) {
      throw const WebDavException.passwordInAddress();
    }
    try {
      return ServerUrlNormalizer.parse(trimmed).toBase();
    } on ServerUrlParseFailure catch (failure) {
      throw WebDavException.invalidUrl(failure.kind);
    }
  }
}
