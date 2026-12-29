import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../../models/lyrics.dart';
import '../../native/api/plex.dart' as rust;
import '../../native/linthra_bridge.dart';
import '../../services/sync_traffic.dart';
import '../stream_reading.dart';
import 'plex_api.dart';
import 'plex_client.dart';
import 'plex_endpoints.dart';
import 'plex_exception.dart';
import 'plex_reply.dart';

/// The real [PlexClient], backed by `package:http`.
///
/// The only file in the app that talks to a Plex Media Server over HTTP: it sets
/// the `Accept: application/json` header (Plex defaults to XML - see
/// docs/servers/plex.md → Risks), the `X-Plex-Token` header, the [PlexClientIdentity]
/// headers, and hands each body to the Rust core to read (`plex_reply.dart`).
/// The token-bearing stream/art URLs are built elsewhere ([PlexEndpoints]);
/// the API calls here keep the token in a header, so the URLs they build are
/// token-free and safe to log.
///
/// Large `MediaContainer` listings are read **off the UI isolate**: reading a
/// big library page is the heaviest synchronous step in the whole flow, and
/// doing it inline froze the UI (and triggered "app not responding") on
/// 1000+-track libraries. Bodies at or above [_backgroundParseThreshold] are
/// read on one of the Rust core's threads; small bodies (identity, a single
/// item, a short page) stay inline.
///
/// Every failure becomes a [PlexException]; the token is never written into an
/// exception, a log, or any other output, so a leaked error string can't expose
/// it. Transport errors are classified from the low-level failure but only the
/// static, secret-free factory messages are ever thrown.
class HttpPlexClient implements PlexClient {
  HttpPlexClient({
    required PlexClientIdentity identity,
    http.Client? httpClient,
    int pageSize = _defaultPageSize,
    int? maxPageAttempts,
    Duration retryBackoff = const Duration(seconds: 1),
    int backgroundParseThreshold = _defaultBackgroundParseThreshold,
    @visibleForTesting
    Future<PlexMediaContainer?> Function(Uint8List bytes)? backgroundParser,
  })  : assert(pageSize > 0, 'pageSize must be positive'),
        assert(backgroundParseThreshold >= 0,
            'backgroundParseThreshold must not be negative'),
        _identity = identity,
        _pageSize = pageSize,
        _maxPageAttempts = maxPageAttempts,
        _retryBackoff = retryBackoff,
        _backgroundParseThreshold = backgroundParseThreshold,
        _backgroundParser = backgroundParser ?? readPlexContainerInBackground,
        _client = httpClient ?? http.Client();

  final PlexClientIdentity _identity;
  final http.Client _client;

  static const Duration _timeout = Duration(seconds: 20);

  /// A page is requested this large at most; large libraries are walked page by
  /// page, each as long as the connection carries in good time
  /// (native/linthra_core/src/sync_pace.rs). Overridable via the constructor
  /// (mainly so tests can exercise the paged walk without 200-item fixtures).
  static const int _defaultPageSize = 500;
  final int _pageSize;

  /// How many times a page is asked for when it fails in passing. Null for
  /// [_attempts], then [_answeredAttempts] once the server has answered, as
  /// for Jellyfin.
  final int? _maxPageAttempts;
  static const int _attempts = 3;
  static const int _answeredAttempts = 8;

  /// The wait before the first retry; each one after it waits twice as long,
  /// up to 15 seconds.
  final Duration _retryBackoff;

  /// A `MediaContainer` body at least this many bytes is read on a background
  /// thread; smaller ones are read inline. 64 KiB comfortably clears tiny
  /// replies (identity, a single item) while catching full library pages, whose
  /// synchronous decode is what stalled the UI. Overridable for tests.
  static const int _defaultBackgroundParseThreshold = 64 * 1024;
  final int _backgroundParseThreshold;

  /// Reads a large `MediaContainer` body into a [PlexMediaContainer]
  /// (`null` on a non-Plex/non-JSON body). Defaults to a read on one of the
  /// Rust core's threads, off the UI isolate; injectable so a test can prove
  /// the large-body path is taken.
  final Future<PlexMediaContainer?> Function(Uint8List bytes) _backgroundParser;

  /// A generous page-count cap stops a runaway loop if a server ever ignores the
  /// `X-Plex-Container-Start` offset.
  static const int _maxPages = 1000;

  static bool _inPassing(PlexException error) =>
      error.kind == PlexErrorKind.notReachable ||
      error.kind == PlexErrorKind.serverError;

  @override
  Future<PlexServerIdentity> fetchIdentity({
    required String baseUrl,
    required String token,
  }) async {
    final PlexServerIdentity? identity = identityOf(
      await _getJson(PlexEndpoints.identity(baseUrl), token, PlexRead.identity),
    );
    if (identity == null) {
      // A 200 body with no `machineIdentifier`: something answered, but it isn't
      // a recognisable Plex server.
      throw PlexException.notPlex();
    }
    return identity;
  }

  @override
  Future<List<PlexDirectory>> fetchSections({
    required String baseUrl,
    required String token,
  }) async {
    final PlexMediaContainer container =
        await _getContainer(PlexEndpoints.librarySections(baseUrl), token);
    return container.directories;
  }

  @override
  Future<List<PlexMetadata>> fetchSectionItems({
    required String baseUrl,
    required String token,
    required String sectionKey,
    required PlexMetadataType itemType,
    SyncTraffic? traffic,
    int from = 0,
    PlexItemBatch? onBatch,
    PlexListingEnd? onEnd,
  }) async {
    final SyncTraffic way = traffic ?? SyncTraffic();
    List<PlexMetadata> items = <PlexMetadata>[];
    int position = from;
    Future<void> handOver() async {
      final List<PlexMetadata> batch = items;
      if (onBatch == null || batch.isEmpty) return;
      items = <PlexMetadata>[];
      if (!await onBatch(batch, position)) throw const SyncCalledOff();
    }

    // Walk pages until the server reports the whole set is fetched, or, when
    // it reports no total, hands back a short (final) page. The Rust core
    // decides each next page (`MediaContainer.totalSize` is the authoritative
    // total; a step back when the section shrank between pages; an item read
    // again listed once; one that failed in passing asked for again), up to
    // [_maxPages] full pages.
    await LinthraBridgeLoader.ensureReady();
    final rust.PlexListing listing = rust.PlexListing(
      pageSize: _pageSize,
      maxPages: _maxPages,
      attempts: _maxPageAttempts ?? _attempts,
      answeredAttempts: _maxPageAttempts ?? _answeredAttempts,
      backoffMs: _retryBackoff.inMilliseconds,
      from: from,
    );
    rust.PlexListingStep step = listing.start();
    while (step.action == rust.PlexListingAction.fetch) {
      final Uri uri = PlexEndpoints.sectionItems(
        baseUrl,
        sectionKey: sectionKey,
        itemType: itemType,
        start: step.start,
        size: step.size,
      );
      final PlexMediaContainer container;
      final int tookMs;
      try {
        (container, tookMs) = await way.send(
          () => _getContainer(uri, token),
          waitMs: step.waitMs,
        );
      } on PlexException catch (error) {
        if (_inPassing(error)) {
          step = listing.lost();
          if (step.action != rust.PlexListingAction.fail) continue;
        }
        await handOver();
        rethrow;
      }
      final List<PlexMetadata> page = container.metadata;
      step = listing.pageRead(
        received: container.size ?? page.length,
        total: container.totalSize,
        ids: <String>[for (final PlexMetadata item in page) item.ratingKey],
        tookMs: tookMs,
      );
      for (int i = 0; i < page.length && i < step.keep.length; i++) {
        if (step.keep[i]) items.add(page[i]);
      }
      position = step.position;
      if (step.batchDue) await handOver();
    }
    await handOver();
    onEnd?.call(capped: step.capped, moved: step.moved);
    if (step.action == rust.PlexListingAction.short) {
      // Nothing more, while the server's own total says there is: returned,
      // the part read so far would replace the whole catalog. Thrown, the
      // caller keeps the one it has, as for a page that failed.
      throw PlexException.unsupportedResponse();
    }
    return items;
  }

  @override
  Future<PlexMetadata> fetchMetadata({
    required String baseUrl,
    required String token,
    required String ratingKey,
  }) async {
    final PlexMediaContainer container = await _getContainer(
      PlexEndpoints.metadata(baseUrl, ratingKey: ratingKey),
      token,
    );
    if (container.metadata.isEmpty) {
      // A 200 Plex envelope that carried no item - a shape we can't use.
      throw PlexException.unsupportedResponse();
    }
    return container.metadata.first;
  }

  @override
  Future<Lyrics?> fetchLyrics({
    required String baseUrl,
    required String token,
    required String ratingKey,
  }) async {
    // Step 1: the track's full single-item metadata carries its
    // Media → Part → Stream list (streams ride in this response by default);
    // a lyric stream is Plex's streamType=4, whose `key` points at the content.
    final ({String key, String? format})? stream = lyricStreamOf(
      await _getJson(
        PlexEndpoints.metadata(baseUrl, ratingKey: ratingKey),
        token,
        PlexRead.lyricStream,
      ),
    );
    // No lyric stream on the track → no lyrics (a normal outcome, not an error).
    if (stream == null) return null;

    // Step 2: fetch the stream's content and parse it. A 404 means the content
    // has gone missing - treated as "no lyrics" too, never a hard failure.
    final Uint8List? body = await _getLyricBody(
      PlexEndpoints.lyricStream(baseUrl, streamKey: stream.key),
      token,
    );
    if (body == null) return null;
    return readPlexLyricBody(
      body,
      utf8.decode(body, allowMalformed: true),
      stream.format,
    );
  }

  @override
  Future<void> timeStream(
    Uri url,
    void Function(int atMs, int bytes) onProgress,
  ) async {
    final Stopwatch watch = Stopwatch()..start();
    final http.StreamedResponse response = await _send(
      () => _client.send(
        http.Request('GET', url)
          ..headers.addAll(const <String, String>{
            'Accept': '*/*',
            'Range': timedReadRange,
          }),
      ),
    );
    await timeStreamRead(response, watch, onProgress);
  }

  /// Whether a server really converts, by its address, once one was seen to.
  /// It can agree to and then fail, for lack of an encoder.
  final Map<String, Future<bool>> _converts = <String, Future<bool>>{};

  @override
  Future<Uri?> openConversion({
    required String baseUrl,
    required String token,
    required String ratingKey,
    required int maxKbps,
  }) async {
    await LinthraBridgeLoader.ensureReady();
    final rust.PlexConversion? conversion = rust.plexConversion(
      ratingKey: ratingKey,
      session: _newSession(),
      clientIdentifier: _identity.clientIdentifier,
      product: _identity.product,
      maxKbps: maxKbps,
    );
    if (conversion == null) return null;
    final PlexReply decision = await _getJson(
      PlexEndpoints.conversionDecision(baseUrl, conversion),
      token,
      PlexRead.conversion,
    );
    if (!decision.converts) return null;
    final Uri stream =
        PlexEndpoints.convertedStream(baseUrl, conversion, token: token);
    // Only the first song is tried, and one at a time: a conversion that
    // starts ends the one before it, which may be playing by then.
    while (true) {
      final Future<bool>? tried = _converts[baseUrl];
      if (tried == null) break;
      if (await tried) return stream;
      if (identical(_converts[baseUrl], tried)) {
        unawaited(_converts.remove(baseUrl));
      }
    }
    final Future<bool> trying = _converts[baseUrl] = _starts(
      stream,
      PlexEndpoints.convertedIndex(baseUrl, conversion),
      token,
    );
    return await trying ? stream : null;
  }

  /// Whether the conversion behind [stream] starts.
  Future<bool> _starts(Uri stream, Uri index, String token) async {
    try {
      for (final Uri uri in <Uri>[stream, index]) {
        _checkStatus(
            await _send(() => _client.get(uri, headers: _headers(token))));
      }
      return true;
    } on PlexException {
      return false;
    }
  }

  /// Names a conversion. The pieces are served to whoever knows it, so it
  /// can't be guessed.
  static String _newSession() {
    final Random random = Random.secure();
    return <String>[
      for (int i = 0; i < 16; i++)
        random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ].join();
  }

  @override
  Future<void> reportTimeline({
    required String baseUrl,
    required String token,
    required String ratingKey,
    required PlexTimelineState state,
    required Duration time,
    Duration? duration,
  }) async {
    final Uri uri = PlexEndpoints.timeline(
      baseUrl,
      ratingKey: ratingKey,
      state: state,
      timeMs: time.inMilliseconds,
      durationMs: duration?.inMilliseconds,
    );
    // Same transport + status mapping as every API call (token in the header,
    // never the URL), but the body is deliberately not parsed: PMS answers a
    // timeline report with a small (often empty, sometimes XML) body that
    // carries nothing Linthra needs - a 2xx alone means the report landed.
    final http.Response response = await _send(
      () => _client.get(uri, headers: _headers(token)),
    );
    _checkStatus(response);
  }

  /// GETs [uri] with the auth + identity headers, checks the status, and reads
  /// a JSON `MediaContainer` envelope - throwing [PlexException.notPlex] when the
  /// body isn't a Plex `MediaContainer` (missing envelope, or non-JSON/XML).
  ///
  /// The read runs on a background thread for bodies at or above
  /// [_backgroundParseThreshold] (a full library page) and inline for small
  /// ones, so a big scan never blocks the UI. The status is checked here (a
  /// cheap int compare) so error handling never depends on the response body.
  Future<PlexMediaContainer> _getContainer(Uri uri, String token) async {
    final http.Response response = await _send(
      () => _client.get(uri, headers: _headers(token)),
    );
    _checkStatus(response);
    final Uint8List bytes = response.bodyBytes;
    final PlexMediaContainer? container =
        bytes.length >= _backgroundParseThreshold
            ? await _backgroundParser(bytes)
            : await readPlexContainerBody(bytes);
    if (container == null) {
      throw PlexException.notPlex();
    }
    return container;
  }

  /// GETs [uri] with the standard headers, maps the status to a [PlexException],
  /// and reads what [what] asks for out of a JSON object body, throwing
  /// [PlexException.notPlex] when the body isn't one (Plex's default XML, an
  /// HTML error page, …).
  ///
  /// The [token] rides in the `X-Plex-Token` **header**, so it never reaches
  /// [uri] (which stays token-free and loggable). The identity headers and
  /// `Accept: application/json` are added so the PMS answers with JSON.
  Future<PlexReply> _getJson(Uri uri, String token, PlexRead what) async {
    final http.Response response = await _send(
      () => _client.get(uri, headers: _headers(token)),
    );
    _checkStatus(response);
    final PlexReply reply = await readPlexAnswer(response.bodyBytes, what);
    if (!reply.isObject) throw PlexException.notPlex();
    return reply;
  }

  /// GETs a lyric stream's content, returning its body - or `null` on a 404
  /// (the content is gone: "no lyrics", not a failure). Other non-2xx statuses
  /// throw the usual [PlexException].
  Future<Uint8List?> _getLyricBody(Uri uri, String token) async {
    final http.Response response = await _send(
      () => _client.get(uri, headers: _headers(token)),
    );
    final PlexException? problem =
        plexStatusProblem(PlexCall.lyric, response.statusCode);
    if (problem != null) throw problem;
    // A 2xx, or a 404: the content is gone.
    return response.statusCode == 404 ? null : response.bodyBytes;
  }

  /// The headers every API call sends: `Accept: application/json` (Plex defaults
  /// to XML), the `X-Plex-Token` **header** (never a query param, so the URL is
  /// safe to log), and the stable [PlexClientIdentity] headers.
  Map<String, String> _headers(String token) => <String, String>{
        'Accept': 'application/json',
        PlexEndpoints.tokenParam: token,
        ..._identity.toHeaders(),
      };

  /// Runs a request with a timeout, turning any transport-level failure (DNS,
  /// refused connection, TLS handshake, timeout) into a single friendly
  /// [PlexException.notReachable].
  ///
  /// Security: the low-level error text could in principle contain a URL, so it
  /// is **never** echoed into the thrown message - only the static, token-free
  /// factory is used.
  Future<T> _send<T>(Future<T> Function() request) async {
    try {
      return await request().timeout(_timeout);
    } on TimeoutException {
      throw PlexException.notReachable();
    } on http.ClientException {
      throw PlexException.notReachable();
    } on Exception {
      // SocketException / HandshakeException and friends: all "can't reach it".
      throw PlexException.notReachable();
    }
  }

  /// Maps an HTTP status to a [PlexException], as the Rust core judges it.
  /// 2xx passes; everything else throws before the body is parsed, so error
  /// handling never depends on - or echoes - response content.
  void _checkStatus(http.Response response) {
    final PlexException? problem =
        plexStatusProblem(PlexCall.server, response.statusCode);
    if (problem != null) throw problem;
  }
}
