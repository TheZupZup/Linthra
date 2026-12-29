import '../../models/webdav_session.dart';
import '../../native/native_hash.dart';
import 'webdav_client.dart';

/// The music on the connected WebDAV server.
class WebDavMusicSource {
  const WebDavMusicSource({required this.session, required this.client});

  final WebDavSession session;
  final WebDavClient client;

  /// Checks that the music folder is still there and may be seen.
  Future<void> verifyReachable() => client.checkFolder(session.musicFolder);

  /// A scan of the music folder, which keeps its place in [indexFile].
  Future<WebDavScan> scan({required String indexFile}) => client.scan(
        folder: session.musicFolder,
        accountKey: webDavAccountFingerprint(session),
        indexFile: indexFile,
      );
}

/// Stands for the server and account of [session] without giving either away,
/// as `subsonicAccountFingerprint` does for Navidrome. The music folder isn't
/// part of it: a song keeps its place in the library when another folder it is
/// in is chosen.
String webDavAccountFingerprint(WebDavSession session) {
  final String separator = String.fromCharCode(0);
  return sha256Hex('${session.address}$separator${session.username}');
}
