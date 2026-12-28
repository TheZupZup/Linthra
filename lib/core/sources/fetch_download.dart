import 'package:http/http.dart' as http;

import '../native/api/download_resume.dart' as rust;
import '../services/remote_track_downloader.dart';
import 'audio_file_extension.dart';
import 'media_content_type.dart';

/// Downloads the file [request] asks for, handed back while it is still
/// arriving so the offline cache can write it to disk a chunk at a time
/// instead of holding the whole file in memory. Shared by the remote
/// downloaders (Jellyfin, Subsonic, Plex).
///
/// [request] is made again when the rest of a file that was cut off is asked
/// for, so a session renewed meanwhile is the one used. Whether that rest may
/// be joined to what is there is decided in the Rust core
/// (native/linthra_core/src/download_resume.rs).
///
/// The answer and each chunk get [timeout] to arrive. A request can carry a
/// token in its URL, and a `ClientException`, `SocketException` or
/// `TimeoutException` can embed that URL in its message, so every error raised
/// here or by the body is a [StateError] saying [failure] and no more.
Future<RemoteTrackData> fetchDownload({
  required http.Client client,
  required Future<http.Request> Function() request,
  required String failure,
  required Duration timeout,
}) async {
  final http.Request first = await request();
  final http.StreamedResponse response = await _send(
    client,
    first,
    failure: failure,
    timeout: timeout,
  );
  await _refuseUnlessAudio(response, failure);
  return _bodyOf(client, request, response, failure, timeout);
}

Future<http.StreamedResponse> _send(
  http.Client client,
  http.Request request, {
  required String failure,
  required Duration timeout,
}) async {
  try {
    return await client.send(request).timeout(timeout);
  } on Exception {
    throw StateError('$failure.');
  }
}

/// A refusal cancels the body rather than reading it to the end: a server that
/// stalls, or keeps a chunked body open, would otherwise hold this download
/// and its slot for good.
Future<void> _refuseUnlessAudio(
  http.StreamedResponse response,
  String failure,
) async {
  if (response.statusCode < 200 || response.statusCode >= 300) {
    await response.stream.listen(null).cancel();
    throw DownloadRefused('$failure (HTTP ${response.statusCode}).');
  }
  // A reverse-proxy/SSO login page answers 200 with HTML, and Subsonic refuses
  // a download (no permission, a song deleted since the last sync) with a 200
  // and an error document. Cached as the track, either would be served ahead
  // of the stream and fail every play, so it is refused on the header, before
  // any of the body.
  if (MediaContentType.isDocument(response.headers['content-type'])) {
    await response.stream.listen(null).cancel();
    throw DownloadRefused('$failure (the server did not send audio).');
  }
}

RemoteTrackData _bodyOf(
  http.Client client,
  Future<http.Request> Function() request,
  http.StreamedResponse response,
  String failure,
  Duration timeout,
) {
  final int? announced = response.contentLength;
  final int? length = announced != null && announced > 0 ? announced : null;
  final String? version = rust.downloadVersion(head: _headOf(response));
  return _data(
    response,
    failure: failure,
    timeout: timeout,
    length: length,
    rest: version == null
        ? null
        : (int from) =>
            _rest(client, request, failure, timeout, from, length, version),
  );
}

RemoteTrackData _data(
  http.StreamedResponse response, {
  required String failure,
  required Duration timeout,
  required int? length,
  required Future<RemoteTrackData> Function(int from)? rest,
  int start = 0,
}) =>
    RemoteTrackData.streamed(
      body: response.stream
          .timeout(timeout)
          .handleError((Object _) => throw StateError('$failure.')),
      length: length,
      fileExtension:
          AudioFileExtension.forContentType(response.headers['content-type']),
      start: start,
      rest: rest,
    );

/// The file from byte [from], or whole when only that can be had.
Future<RemoteTrackData> _rest(
  http.Client client,
  Future<http.Request> Function() request,
  String failure,
  Duration timeout,
  int from,
  int? length,
  String version,
) async {
  if (from == 0) {
    return fetchDownload(
      client: client,
      request: request,
      failure: failure,
      timeout: timeout,
    );
  }
  final http.Request again = await request();
  again.headers['range'] = 'bytes=$from-';
  again.headers['if-range'] = version;
  final http.StreamedResponse response = await _send(
    client,
    again,
    failure: failure,
    timeout: timeout,
  );
  final rust.DownloadRest answer = rust.downloadRest(
    head: _headOf(response),
    from: from,
    total: length,
    version: version,
  );
  switch (answer) {
    case rust.DownloadRest.rest:
      await _refuseUnlessAudio(response, failure);
      return _data(
        response,
        failure: failure,
        timeout: timeout,
        length: length,
        start: from,
        rest: (int from) =>
            _rest(client, request, failure, timeout, from, length, version),
      );
    case rust.DownloadRest.whole:
      await _refuseUnlessAudio(response, failure);
      return _bodyOf(client, request, response, failure, timeout);
    case rust.DownloadRest.askWhole:
      await response.stream.listen(null).cancel();
      return fetchDownload(
        client: client,
        request: request,
        failure: failure,
        timeout: timeout,
      );
    case rust.DownloadRest.later:
      await response.stream.listen(null).cancel();
      throw StateError('$failure (HTTP ${response.statusCode}).');
    case rust.DownloadRest.refused:
      await response.stream.listen(null).cancel();
      throw DownloadRefused('$failure (HTTP ${response.statusCode}).');
  }
}

rust.DownloadHead _headOf(http.StreamedResponse response) => rust.DownloadHead(
      status: response.statusCode,
      etag: response.headers['etag'],
      lastModified: response.headers['last-modified'],
      contentRange: response.headers['content-range'],
      contentEncoding: response.headers['content-encoding'],
    );
