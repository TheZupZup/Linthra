import 'dart:async';

import 'package:http/http.dart' as http;

import '../../models/track.dart';
import '../../services/remote_track_downloader.dart';
import '../fetch_download.dart';
import 'subsonic_endpoints.dart';
import 'subsonic_stream_source.dart';
import 'subsonic_track_mapper.dart';

/// The [RemoteTrackDownloader] for Subsonic/Navidrome tracks.
///
/// Resolves the authenticated original-file download URL only at fetch time -
/// through the live signed-in [SubsonicStreamSource], read via a getter so
/// signing in or out is picked up without a rebuild - then fetches the bytes
/// over HTTP. The URL, and the salt+token woven into it, never leave [fetch]:
/// not stored, not returned, and not placed in any thrown error (a transport
/// failure is re-raised as a generic message so a `ClientException` carrying the
/// credentialed URL can't escape).
///
/// The body is handed back while it is still arriving (see
/// [fetchDownload]), so the offline cache can write it to disk a
/// chunk at a time, and an error while it is read is just as generic.
class SubsonicTrackDownloader implements RemoteTrackDownloader {
  SubsonicTrackDownloader(this._source, {http.Client? httpClient})
      : _client = httpClient ?? http.Client();

  /// Supplies the current signed-in source, or `null` when not connected.
  final SubsonicStreamSource? Function() _source;

  final http.Client _client;

  static const Duration _timeout = Duration(minutes: 5);

  @override
  bool isRemote(Track track) =>
      track.uri.startsWith(SubsonicTrackMapper.uriScheme);

  @override
  Future<RemoteTrackData> fetch(
    Track track, {
    void Function(int received, int? total)? onProgress,
  }) =>
      fetchDownload(
        client: _client,
        failure: 'Download failed',
        timeout: _timeout,
        request: () async {
          final SubsonicStreamSource? source = _source();
          if (source == null) {
            throw StateError('Not signed in to your Subsonic server.');
          }

          // Confirm the session still works before fetching; the SubsonicException
          // this may throw is friendly and credential-free by design.
          await source.verifyReachable();

          final Uri? uri = await source.resolveDownloadUri(track);
          if (uri == null) {
            throw StateError('No download URL for this track.');
          }

          // The legacy password goes only to the address the user entered, so a
          // URL carrying it is not sent on through a redirect; the 3xx fails.
          return http.Request('GET', uri)
            ..followRedirects = !SubsonicEndpoints.carriesPassword(uri);
        },
      );
}
