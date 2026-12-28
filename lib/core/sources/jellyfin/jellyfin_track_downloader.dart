import 'dart:async';

import 'package:http/http.dart' as http;

import '../../models/track.dart';
import '../../services/remote_track_downloader.dart';
import '../fetch_download.dart';
import 'jellyfin_download_source.dart';
import 'jellyfin_track_mapper.dart';

/// The [RemoteTrackDownloader] for Jellyfin tracks.
///
/// Resolves the authenticated download URL only at fetch time - through the live
/// signed-in [JellyfinDownloadSource], read via a getter so signing in or out is
/// picked up without a rebuild - then fetches the bytes over HTTP. The URL, and
/// the token woven into it, never leaves [fetch]: it is not stored, not
/// returned, and not placed in any thrown error (a transport failure is
/// re-raised as a generic message so a `ClientException` carrying the tokenized
/// URL can't escape).
///
/// The body is handed back while it is still arriving (see
/// [fetchDownload]), so the offline cache can write it to disk a
/// chunk at a time, and an error while it is read is just as generic.
class JellyfinTrackDownloader implements RemoteTrackDownloader {
  JellyfinTrackDownloader(this._source, {http.Client? httpClient})
      : _client = httpClient ?? http.Client();

  /// Supplies the current signed-in source, or `null` when not connected.
  final JellyfinDownloadSource? Function() _source;

  final http.Client _client;

  static const Duration _timeout = Duration(minutes: 5);

  @override
  bool isRemote(Track track) =>
      track.uri.startsWith(JellyfinTrackMapper.uriScheme);

  @override
  Future<RemoteTrackData> fetch(
    Track track, {
    void Function(int received, int? total)? onProgress,
  }) =>
      fetchDownload(
        client: _client,
        failure: 'Jellyfin download failed',
        timeout: _timeout,
        request: () async {
          final JellyfinDownloadSource? source = _source();
          if (source == null) {
            throw StateError('Not signed in to Jellyfin.');
          }

          // Confirm the session still works before fetching; the JellyfinException
          // this may throw is friendly and token-free by design.
          await source.verifyReachable();

          final Uri? uri = await source.resolveDownloadUri(track);
          if (uri == null) {
            throw StateError('No Jellyfin download URL for this track.');
          }

          return http.Request('GET', uri);
        },
      );
}
