import 'package:http/http.dart' as http;

import '../../models/track.dart';
import '../../native/api/webdav.dart';
import '../../services/remote_track_downloader.dart';
import '../fetch_download.dart';
import 'webdav_client.dart';
import 'webdav_exception.dart';
import 'webdav_track_mapper.dart';

/// The [RemoteTrackDownloader] for WebDAV songs.
///
/// The song comes from an address on this device, as for the player (see
/// `WebDavPlayableUriResolver`), so nothing here holds the password. The Rust
/// core goes on with a transfer that breaks for a moment. For one that broke
/// longer the song is opened again, and the rest asked for.
class WebDavTrackDownloader implements RemoteTrackDownloader {
  WebDavTrackDownloader(this._client, {http.Client? httpClient})
      : _http = httpClient ?? http.Client();

  /// The connected server, or null while there is none.
  final WebDavClient? Function() _client;

  final http.Client _http;

  static const String _failure = 'Download failed';

  static const Duration _timeout = Duration(minutes: 5);

  @override
  bool isRemote(Track track) =>
      track.uri.startsWith(WebDavTrackMapper.uriScheme);

  @override
  Future<RemoteTrackData> fetch(
    Track track, {
    void Function(int received, int? total)? onProgress,
  }) async {
    final String path = track.uri.substring(WebDavTrackMapper.uriScheme.length);
    final RemoteTrackData song = await fetchDownload(
      client: _http,
      failure: _failure,
      timeout: _timeout,
      request: () async => http.Request('GET', await _open(path)),
    );
    final String? extension = _extensionOf(path);
    return extension == null ? song : _called(song, extension);
  }

  /// [song] with the [extension] of its own name: that says more than the
  /// server, which often only says that it is a file.
  static RemoteTrackData _called(RemoteTrackData song, String extension) {
    final Future<RemoteTrackData> Function(int from)? rest = song.rest;
    return RemoteTrackData.streamed(
      body: song.body,
      length: song.length,
      fileExtension: extension,
      start: song.start,
      rest: rest == null
          ? null
          : (int from) async => _called(await rest(from), extension),
    );
  }

  Future<Uri> _open(String path) async {
    final WebDavClient? client = _client();
    if (client == null) {
      throw StateError('Not signed in to your WebDAV server.');
    }
    try {
      return await client.openSong(path, toKeep: true);
    } on WebDavException catch (error) {
      if (_mayPass(error.problem)) throw StateError('$_failure.');
      throw DownloadRefused('$_failure (the server refused it).');
    } on Exception {
      throw StateError('$_failure.');
    }
  }

  /// Whether asking again later may help.
  static bool _mayPass(WebdavProblem problem) => switch (problem) {
        WebdavProblem.unreachable ||
        WebdavProblem.timedOut ||
        WebdavProblem.serverError ||
        WebdavProblem.badAnswer ||
        WebdavProblem.internal =>
          true,
        WebdavProblem.badAddress ||
        WebdavProblem.insecure ||
        WebdavProblem.certificateChanged ||
        WebdavProblem.cleartext ||
        WebdavProblem.loginNeeded ||
        WebdavProblem.loginRefused ||
        WebdavProblem.loginUnsupported ||
        WebdavProblem.forbidden ||
        WebdavProblem.missing ||
        WebdavProblem.notWebdav ||
        WebdavProblem.redirected =>
          false,
      };

  /// Null when the name has no ending that could be one.
  static String? _extensionOf(String path) => RegExp(r'\.([A-Za-z0-9]{1,5})$')
      .firstMatch(path)
      ?.group(1)
      ?.toLowerCase();
}
