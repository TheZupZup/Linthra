import 'dart:async';

import 'package:http/http.dart' as http;

import '../../models/track.dart';
import '../../services/remote_track_downloader.dart';
import '../fetch_download.dart';
import 'plex_download_source.dart';
import 'plex_track_mapper.dart';

/// The [RemoteTrackDownloader] for Plex tracks.
///
/// Resolves the authenticated download URL only at fetch time - through the live
/// signed-in [PlexDownloadSource], read via a getter so signing in or out is
/// picked up without a rebuild - then fetches the bytes over HTTP. The URL, and
/// the `X-Plex-Token` woven into its query, never leave [fetch]: not stored, not
/// returned, and not placed in any thrown error (a transport failure is
/// re-raised as a generic message so a `ClientException` carrying the tokenized
/// URL can't escape).
///
/// The body is handed back while it is still arriving (see
/// [fetchDownload]), so the offline cache can write it to disk a
/// chunk at a time, and an error while it is read is just as generic.
///
/// The session check and URL resolution run *before* the transport try-block, so
/// a typed, token-free `PlexException` from them (expired token, unreachable
/// server, a vanished item) surfaces as-is - exactly as the play path surfaces
/// it - rather than being flattened to the generic transport message.
class PlexTrackDownloader implements RemoteTrackDownloader {
  PlexTrackDownloader(this._source, {http.Client? httpClient})
      : _client = httpClient ?? http.Client();

  /// Supplies the current signed-in source, or `null` when not connected.
  final PlexDownloadSource? Function() _source;

  final http.Client _client;

  static const Duration _timeout = Duration(minutes: 5);

  @override
  bool isRemote(Track track) => track.uri.startsWith(PlexTrackMapper.uriScheme);

  @override
  Future<RemoteTrackData> fetch(
    Track track, {
    void Function(int received, int? total)? onProgress,
  }) =>
      fetchDownload(
        client: _client,
        failure: 'Plex download failed',
        timeout: _timeout,
        request: () async {
          final PlexDownloadSource? source = _source();
          if (source == null) {
            throw StateError('Not signed in to your Plex server.');
          }

          // Confirm the session still works before fetching; the PlexException this
          // may throw is friendly and token-free by design.
          await source.verifyReachable();

          final Uri? uri = await source.resolveDownloadUri(track);
          if (uri == null) {
            throw StateError('No Plex download URL for this track.');
          }

          return http.Request('GET', uri);
        },
      );
}
