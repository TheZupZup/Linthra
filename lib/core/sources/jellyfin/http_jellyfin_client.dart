import 'dart:async';
import 'dart:convert';
import 'dart:io' show HttpDate;
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../../models/jellyfin_session.dart';
import '../../models/lyrics.dart';
import '../../native/api/jellyfin.dart' as rust;
import '../../native/linthra_bridge.dart';
import '../../services/sync_traffic.dart';
import '../library_reading.dart';
import '../stream_reading.dart';
import 'jellyfin_api.dart';
import 'jellyfin_auth_header.dart';
import 'jellyfin_client.dart';
import 'jellyfin_endpoints.dart';
import 'jellyfin_exception.dart';
import 'jellyfin_reply.dart';
import 'jellyfin_sync_diagnostics.dart';

/// The real [JellyfinClient], backed by `package:http`.
///
/// This is the only file in the app that constructs Jellyfin URLs, sets the
/// auth header, and parses JSON. Standard HTTPS requests already work through a
/// Cloudflare proxy/tunnel, so there's nothing Cloudflare-specific here beyond
/// turning its error pages (HTML / 5xx) into a friendly
/// [JellyfinErrorKind.notJellyfin] / [JellyfinErrorKind.serverError].
///
/// Every failure becomes a [JellyfinException]; the password and token are
/// never written to an exception, so a leaked error string can't expose them.
class HttpJellyfinClient implements JellyfinClient {
  HttpJellyfinClient({
    http.Client? httpClient,
    int? maxItemFetchAttempts,
    Duration retryBackoff = const Duration(seconds: 1),
    int itemPageSize = 1000,
    Duration pageGap = const Duration(milliseconds: 30),
    int maxItemPages = 10000,
  })  : assert(maxItemFetchAttempts == null || maxItemFetchAttempts >= 1),
        assert(itemPageSize >= 1),
        assert(maxItemPages >= 1),
        _client = httpClient ?? http.Client(),
        _maxItemFetchAttempts = maxItemFetchAttempts,
        _retryBackoff = retryBackoff,
        _itemPageSize = itemPageSize,
        _pageGap = pageGap,
        _maxItemPages = maxItemPages;

  final http.Client _client;

  static const Duration _timeout = Duration(seconds: 20);

  /// How many times a single library page is attempted before its transient
  /// failure surfaces. Null for [_attempts], then [_answeredAttempts] once the
  /// server has answered: one that is off is reported within seconds, and a
  /// connection that drops for a minute is waited for.
  final int? _maxItemFetchAttempts;
  static const int _attempts = 3;
  static const int _answeredAttempts = 8;

  /// Base backoff between page retries; the wait doubles per attempt, up to 15
  /// seconds. Injectable (and `Duration.zero` in tests) so the retry path is
  /// covered without slowing the suite.
  final Duration _retryBackoff;

  /// The most items a single library page requests. How many one does ask for
  /// follows how long the last ones took
  /// (native/linthra_core/src/sync_pace.rs).
  final int _itemPageSize;

  /// A brief yield between library pages, to keep playback/UI responsive and
  /// avoid hammering the server with back-to-back requests. Injectable (zero in
  /// tests) so pagination is covered without real delays.
  final Duration _pageGap;

  /// An absolute backstop on how many pages one listing will fetch. A real
  /// server always advances `StartIndex` (or reports a `TotalRecordCount`), so
  /// this only ever bites a broken server that ignores paging and would
  /// otherwise loop forever; at the default page size it still allows millions
  /// of items - far beyond any real music library. Injectable so a test can
  /// drive the backstop without 10,000 pages.
  final int _maxItemPages;

  @override
  Future<JellyfinServerInfo> fetchServerInfo(String baseUrl) async {
    final Uri uri = JellyfinEndpoints.serverInfo(baseUrl);
    final http.Response response = await _send(
      () => _client.get(uri, headers: const <String, String>{
        'Accept': 'application/json',
      }),
    );
    _checkStatus(response);
    final rust.JellyfinServerInfo? info =
        (await readJellyfinAnswer(response.bodyBytes, JellyfinRead.serverInfo))
            .serverInfo;
    if (info == null) {
      throw JellyfinException.notJellyfin();
    }
    return serverInfoOf(info);
  }

  @override
  Future<JellyfinAuthResult> authenticateByName({
    required String baseUrl,
    required String username,
    required String password,
    required String deviceId,
  }) async {
    final Uri uri = JellyfinEndpoints.authenticateByName(baseUrl);
    final http.Response response = await _send(
      () => _client.post(
        uri,
        headers: <String, String>{
          'Content-Type': 'application/json',
          'Accept': 'application/json',
          'Authorization': JellyfinAuthHeader.forClient(deviceId),
        },
        // Jellyfin's auth body. The password lives only in this request and is
        // never logged or echoed into an error.
        body: jsonEncode(<String, String>{
          'Username': username,
          'Pw': password,
        }),
      ),
    );
    _checkStatus(response);
    final rust.JellyfinAuth? result =
        (await readJellyfinAnswer(response.bodyBytes, JellyfinRead.auth)).auth;
    if (result == null) {
      throw JellyfinException.notJellyfin();
    }
    return authResultOf(result);
  }

  @override
  Future<JellyfinItemListing> fetchItems(
    JellyfinSession session, {
    required JellyfinItemKind kind,
    SyncTraffic? traffic,
    int from = 0,
    String? changedSince,
    JellyfinItemBatch? onBatch,
  }) async {
    // Paged by the Rust core (native/linthra_core/src/jellyfin/listing.rs):
    // which page to ask for next, a page that failed in passing asked for
    // again after a backoff, the step back over items a shrinking library
    // moved across a page boundary, the page cap, and a listing that stopped
    // short of the server's own total failing rather than replacing the
    // catalog with part of it. A single unusable item is skipped and counted,
    // never thrown.
    await LinthraBridgeLoader.ensureReady();
    final SyncTraffic way = traffic ?? SyncTraffic();
    final int attempts = _maxItemFetchAttempts ?? _attempts;
    final rust.JellyfinListing listing = rust.JellyfinListing(
      pageSize: _itemPageSize,
      maxPages: _maxItemPages,
      attempts: attempts,
      answeredAttempts: _maxItemFetchAttempts ?? _answeredAttempts,
      backoffMs: _retryBackoff.inMilliseconds,
      from: from,
    );
    try {
      List<JellyfinItemDto> items = <JellyfinItemDto>[];
      int kept = 0;
      int position = from;
      Future<void> handOver() async {
        final List<JellyfinItemDto> batch = items;
        if (onBatch == null || batch.isEmpty) return;
        items = <JellyfinItemDto>[];
        if (!await onBatch(batch, position)) throw const SyncCalledOff();
      }

      int skipped = 0;
      int pages = 0;
      rust.JellyfinListingStep step = listing.start();
      while (true) {
        switch (step.action) {
          case rust.JellyfinListingAction.fetch:
            if (step.attempt > 1) {
              JellyfinSyncDiagnostics.retry(
                kind: kind,
                attempt: step.attempt,
                maxAttempts: _maxItemFetchAttempts ?? _answeredAttempts,
              );
            } else if (pages++ > 0) {
              // A brief yield between pages, not before a page's retry.
              await _pageDelay();
            }
            final Uri uri = JellyfinEndpoints.items(
              session.baseUrl,
              userId: session.userId,
              kind: kind,
              startIndex: step.start,
              limit: step.limit,
              changedSince: changedSince,
            );
            final http.Response response;
            final int tookMs;
            try {
              (response, tookMs) = await way.send(
                () => _client.get(uri, headers: <String, String>{
                  'Accept': 'application/json',
                  'Authorization': JellyfinAuthHeader.forToken(
                      session.deviceId, session.accessToken),
                }).timeout(_timeout),
                waitMs: step.waitMs,
              );
            } on SyncCalledOff {
              rethrow;
            } on Exception {
              // A timeout, a dropped connection: never the low-level text.
              step = listing.transportFailed();
              continue;
            }
            step = listing.answered(status: response.statusCode);
            if (step.action != rust.JellyfinListingAction.read) continue;
            final JellyfinReply reply = await readJellyfinAnswer(
                response.bodyBytes, JellyfinRead.itemPage);
            skipped += reply.skipped;
            step = listing.pageRead(
              listed: reply.listed,
              received: reply.received,
              total: reply.total,
              ids: <String>[
                for (final rust.JellyfinItem item in reply.items) item.id,
              ],
              tookMs: tookMs,
            );
            for (int i = 0; i < reply.items.length; i++) {
              if (!step.keep[i]) continue;
              items.add(itemDto(reply.items[i]));
              kept++;
            }
            position = step.position;
            if (step.batchDue) await handOver();
          case rust.JellyfinListingAction.read:
            throw StateError('the listing asked to read without an answer');
          case rust.JellyfinListingAction.fail:
            await handOver();
            throw jellyfinExceptionFor(step.problem!, step.problemStatus);
          case rust.JellyfinListingAction.done:
            await handOver();
            if (step.capped) {
              JellyfinSyncDiagnostics.capped(kind: kind, pages: step.pages);
            }
            JellyfinSyncDiagnostics.skipped(
              kind: kind,
              skipped: skipped,
              kept: kept,
            );
            return JellyfinItemListing(
              items: items,
              skippedCount: skipped,
              capped: step.capped,
              moved: step.moved,
            );
        }
      }
    } finally {
      listing.dispose();
    }
  }

  @override
  Future<LibraryMark?> libraryMark(
    JellyfinSession session, {
    String? since,
    SyncTraffic? traffic,
  }) async {
    final SyncTraffic way = traffic ?? SyncTraffic();
    Future<(int?, String?)> count(String? changedSince) async {
      final Uri uri = JellyfinEndpoints.items(
        session.baseUrl,
        userId: session.userId,
        kind: JellyfinItemKind.audio,
        limit: 0,
        changedSince: changedSince,
      );
      final (http.Response response, _) = await way.send(
        () => _send(
          () => _client.get(uri, headers: <String, String>{
            'Accept': 'application/json',
            'Authorization': JellyfinAuthHeader.forToken(
                session.deviceId, session.accessToken),
          }),
        ),
      );
      _checkStatus(response);
      final JellyfinReply reply =
          await readJellyfinAnswer(response.bodyBytes, JellyfinRead.itemPage);
      return (reply.total, response.headers['date']);
    }

    // The time first: what changes from now on is after it.
    final (int? total, String? date) = await count(null);
    final String? now = _aMinuteBefore(date);
    if (total == null || now == null) return null;
    final int? changed = since == null ? null : (await count(since)).$1;
    return LibraryMark(now, total: total, changed: changed);
  }

  /// The time in a `Date` header, less a minute: an item can be saved with the
  /// time its scan reached it, a little before others can see it.
  static String? _aMinuteBefore(String? date) {
    if (date == null) return null;
    try {
      return HttpDate.parse(date)
          .subtract(const Duration(minutes: 1))
          .toUtc()
          .toIso8601String();
    } on Exception {
      return null;
    }
  }

  @override
  Future<void> verifySession(JellyfinSession session) async {
    // `/Users/Me` is a tiny authenticated call: a 401 means the token is no
    // longer valid, a transport failure means the server is unreachable. The
    // body is irrelevant, so it is not parsed.
    final Uri uri = JellyfinEndpoints.currentUser(session.baseUrl);
    final http.Response response = await _send(
      () => _client.get(uri, headers: <String, String>{
        'Accept': 'application/json',
        'Authorization':
            JellyfinAuthHeader.forToken(session.deviceId, session.accessToken),
      }),
    );
    _checkStatus(response);
  }

  @override
  Future<JellyfinStreamProbe> probeStream(Uri url) async {
    // A one-byte ranged GET: enough to see the real status and content type the
    // engine will get, without downloading the track. Jellyfin honours Range on
    // its media endpoints (it powers seeking), so this returns `206` with two
    // bytes rather than the whole file.
    //
    // Auth rides in the URL's `ApiKey` query - exactly how the engine will
    // fetch it - so no `Authorization` header is added here: the probe must
    // mirror what `just_audio`/ExoPlayer actually sends, and query auth also
    // survives the redirects (e.g. Cloudflare) a stripped header would not. The
    // status is returned, not checked, so the caller can tell auth / web-page /
    // non-audio apart; only a transport failure throws.
    //
    // Only the status line and the headers are read. A server that ignores the
    // range (a Subsonic transcode streams the whole track; so can a proxy that
    // drops Range) would otherwise send the entire file here, before the engine
    // fetches it again, and on a slow link that wait runs into the timeout and
    // reads as a server that can't be reached. The body is let go of instead.
    final http.StreamedResponse response = await _openStream(url, 'bytes=0-1');
    await _release(response);
    return _probeOf(response);
  }

  @override
  Future<JellyfinStreamProbe> measureStream(
    Uri url,
    void Function(int atMs, int bytes) onProgress,
  ) async {
    final Stopwatch watch = Stopwatch()..start();
    final http.StreamedResponse response =
        await _openStream(url, timedReadRange);
    await timeStreamRead(response, watch, onProgress);
    return _probeOf(response);
  }

  Future<http.StreamedResponse> _openStream(Uri url, String range) => _send(
        () => _client.send(
          http.Request('GET', url)
            ..headers.addAll(<String, String>{
              'Accept': '*/*',
              'Range': range,
            }),
        ),
      );

  static JellyfinStreamProbe _probeOf(http.StreamedResponse response) =>
      JellyfinStreamProbe(
        statusCode: response.statusCode,
        contentType: response.headers['content-type'],
        totalBytes: wholeStreamBytes(response),
      );

  @override
  Future<String?> openConversion(
    JellyfinSession session,
    String itemId, {
    required int maxKbps,
  }) async {
    final Uri uri = JellyfinEndpoints.playbackInfo(
      session.baseUrl,
      itemId: itemId,
      userId: session.userId,
    );
    final http.Response response = await _send(
      () => _client.post(
        uri,
        headers: <String, String>{
          ..._authHeaders(session),
          'Content-Type': 'application/json',
        },
        body: jsonEncode(<String, Object>{
          'MaxStreamingBitrate': maxKbps * 1000,
          'EnableDirectPlay': false,
          'EnableDirectStream': false,
          'EnableTranscoding': true,
          'DeviceProfile': <String, Object>{
            'MaxStreamingBitrate': maxKbps * 1000,
            'MusicStreamingTranscodingBitrate': maxKbps * 1000,
            'DirectPlayProfiles': const <Object>[],
            'TranscodingProfiles': const <Object>[
              <String, Object>{
                'Type': 'Audio',
                'Protocol': 'hls',
                'Container': JellyfinEndpoints.convertedContainer,
                'AudioCodec': JellyfinEndpoints.convertedCodec,
                'Context': 'Streaming',
                'MaxAudioChannels': '2',
              },
            ],
          },
        }),
      ),
    );
    _checkStatus(response);
    final Uint16List? units = (await readJellyfinAnswer(
      response.bodyBytes,
      JellyfinRead.conversion,
    ))
        .id;
    return units == null ? null : String.fromCharCodes(units);
  }

  /// Lets go of [response]'s body without reading it. A transport error while
  /// releasing it says nothing about the headers already in hand.
  static Future<void> _release(http.StreamedResponse response) async {
    try {
      await response.stream.listen(null, onError: (Object _) {}).cancel();
    } on Exception {
      // Already closed or failed: nothing left to let go of.
    }
  }

  @override
  Future<Lyrics?> fetchLyrics(JellyfinSession session, String itemId) async {
    final Uri uri = JellyfinEndpoints.lyrics(session.baseUrl, itemId: itemId);
    final http.Response response = await _send(
      () => _client.get(uri, headers: _authHeaders(session)),
    );
    // No lyrics on the server (a 404) is a normal outcome, not an error.
    if (!_checkStatus(response, rust.JellyfinCall.lyrics)) return null;
    final List<rust.JellyfinLyricLine>? lines =
        (await readJellyfinAnswer(response.bodyBytes, JellyfinRead.lyrics))
            .lyrics;
    if (lines == null) return null;
    return Lyrics(lines: <LyricLine>[
      for (final rust.JellyfinLyricLine line in lines)
        LyricLine(
          text: String.fromCharCodes(line.text),
          start: line.startUs == null
              ? null
              : Duration(microseconds: line.startUs!),
        ),
    ]);
  }

  @override
  Future<void> reportPlayback(
    JellyfinSession session, {
    required String itemId,
    required JellyfinPlaybackEvent event,
    required Duration position,
  }) async {
    final Uri uri = switch (event) {
      JellyfinPlaybackEvent.started =>
        JellyfinEndpoints.playbackStarted(session.baseUrl),
      JellyfinPlaybackEvent.progress ||
      JellyfinPlaybackEvent.paused ||
      JellyfinPlaybackEvent.resumed =>
        JellyfinEndpoints.playbackProgress(session.baseUrl),
      JellyfinPlaybackEvent.stopped =>
        JellyfinEndpoints.playbackStopped(session.baseUrl),
    };
    // PositionTicks is Jellyfin's 100-nanosecond unit (10 ticks per
    // microsecond) - the same unit the item listings report RunTimeTicks in.
    final Map<String, Object> body = <String, Object>{
      'ItemId': itemId,
      'PositionTicks': position.inMicroseconds * 10,
    };
    if (event != JellyfinPlaybackEvent.stopped) {
      // `static=true` streams (and offline copies) play the original file
      // bytes, so DirectPlay is the honest label for the dashboard.
      body['CanSeek'] = true;
      body['IsPaused'] = event == JellyfinPlaybackEvent.paused;
      body['PlayMethod'] = 'DirectPlay';
    }
    final http.Response response = await _send(
      () => _client.post(
        uri,
        headers: <String, String>{
          ..._authHeaders(session),
          'Content-Type': 'application/json',
        },
        body: jsonEncode(body),
      ),
    );
    // The body is deliberately not parsed: Jellyfin answers these with
    // `204 No Content` - a 2xx alone means the report landed.
    _checkStatus(response);
  }

  @override
  Future<void> registerRemoteControlCapabilities(
    JellyfinSession session,
  ) async {
    final Uri uri = JellyfinEndpoints.capabilitiesFull(session.baseUrl);
    final http.Response response = await _send(
      () => _client.post(
        uri,
        headers: <String, String>{
          ..._authHeaders(session),
          'Content-Type': 'application/json',
        },
        // Declare audio playback + media control so the server lists this
        // session as controllable and pushes Playstate commands to it. No
        // GeneralCommands are claimed (Linthra has no volume transport), and
        // no persistent identifier is offered.
        body: jsonEncode(<String, Object>{
          'PlayableMediaTypes': <String>['Audio'],
          'SupportedCommands': <String>[],
          'SupportsMediaControl': true,
          'SupportsPersistentIdentifier': false,
        }),
      ),
    );
    // Jellyfin answers `204 No Content`; a 2xx alone means it landed.
    _checkStatus(response);
  }

  @override
  Future<Set<String>> fetchFavoriteIds(JellyfinSession session) async {
    final Uri uri = JellyfinEndpoints.favoriteAudioItems(
      session.baseUrl,
      userId: session.userId,
    );
    final http.Response response = await _send(
      () => _client.get(uri, headers: _authHeaders(session)),
    );
    _checkStatus(response);
    return <String>{
      for (final Uint16List id
          in (await _readSet(response, JellyfinRead.favoriteIds)).ids)
        String.fromCharCodes(id),
    };
  }

  @override
  Future<void> setFavorite(
    JellyfinSession session,
    String itemId, {
    required bool favorite,
  }) async {
    final Uri uri = JellyfinEndpoints.favoriteItem(
      session.baseUrl,
      userId: session.userId,
      itemId: itemId,
    );
    final Map<String, String> headers = _authHeaders(session);
    final http.Response response = await _send(
      () => favorite
          ? _client.post(uri, headers: headers)
          : _client.delete(uri, headers: headers),
    );
    _checkStatus(response);
  }

  @override
  Future<List<JellyfinPlaylistDto>> fetchPlaylists(
    JellyfinSession session,
  ) async {
    final Uri uri = JellyfinEndpoints.playlists(
      session.baseUrl,
      userId: session.userId,
    );
    final http.Response response = await _send(
      () => _client.get(uri, headers: _authHeaders(session)),
    );
    _checkStatus(response);
    return <JellyfinPlaylistDto>[
      for (final rust.JellyfinNamed p
          in (await _readSet(response, JellyfinRead.playlists)).named)
        JellyfinPlaylistDto(id: p.id, name: p.name),
    ];
  }

  @override
  Future<List<JellyfinPlaylistEntry>> fetchPlaylistEntries(
    JellyfinSession session,
    String playlistId,
  ) async {
    final Uri uri = JellyfinEndpoints.playlistItems(
      session.baseUrl,
      playlistId: playlistId,
      userId: session.userId,
    );
    final http.Response response = await _send(
      () => _client.get(uri, headers: _authHeaders(session)),
    );
    _checkStatus(response);
    return <JellyfinPlaylistEntry>[
      for (final rust.JellyfinPlaylistEntryRead e
          in (await _readSet(response, JellyfinRead.playlistEntries)).entries)
        JellyfinPlaylistEntry(
          itemId: e.itemId,
          playlistItemId: e.playlistItemId,
        ),
    ];
  }

  @override
  Future<String> createPlaylist(
    JellyfinSession session, {
    required String name,
    List<String> itemIds = const <String>[],
  }) async {
    final Uri uri = JellyfinEndpoints.createPlaylist(
      session.baseUrl,
      name: name,
      userId: session.userId,
      itemIds: itemIds,
    );
    final http.Response response = await _send(
      () => _client.post(uri, headers: _authHeaders(session)),
    );
    _checkStatus(response);
    final Uint16List? units = (await readJellyfinAnswer(
      response.bodyBytes,
      JellyfinRead.createdPlaylistId,
    ))
        .id;
    final String? id = units == null ? null : String.fromCharCodes(units);
    if (id == null) {
      throw JellyfinException.unsupportedResponse(response.statusCode);
    }
    return id;
  }

  /// How many item ids one playlist add carries. They all ride in the
  /// query string, and a few hundred run past the 8 KB request line that
  /// Kestrel and most proxies accept. A hundred is about 3.5 KB.
  static const int _playlistAddBatchSize = 100;

  @override
  Future<void> addItemsToPlaylist(
    JellyfinSession session,
    String playlistId,
    List<String> itemIds,
  ) async {
    // One batch at a time, each appended after the last, so the songs land in
    // the order given. A failed batch throws and stops the rest. The batches
    // before it stay on the server and are never resent, since that can put
    // their songs in the playlist twice.
    for (int start = 0;
        start < itemIds.length;
        start += _playlistAddBatchSize) {
      final int end = math.min(start + _playlistAddBatchSize, itemIds.length);
      final Uri uri = JellyfinEndpoints.addPlaylistItems(
        session.baseUrl,
        playlistId: playlistId,
        userId: session.userId,
        itemIds: itemIds.sublist(start, end),
      );
      final http.Response response = await _send(
        () => _client.post(uri, headers: _authHeaders(session)),
      );
      _checkStatus(response);
    }
  }

  @override
  Future<void> removeItemsFromPlaylist(
    JellyfinSession session,
    String playlistId,
    List<String> itemIds,
  ) async {
    if (itemIds.isEmpty) return;
    // Jellyfin removes by *entry* id (PlaylistItemId), not media id, so resolve
    // the entry ids for the requested media ids from the current playlist first.
    final List<JellyfinPlaylistEntry> entries =
        await fetchPlaylistEntries(session, playlistId);
    final Set<String> targets = itemIds.toSet();
    final List<String> entryIds = <String>[
      for (final JellyfinPlaylistEntry entry in entries)
        if (targets.contains(entry.itemId) && entry.playlistItemId != null)
          entry.playlistItemId!,
    ];
    if (entryIds.isEmpty) {
      // The server didn't expose entry ids (or the items are already gone):
      // surface an honest "couldn't use the response" rather than a silent ok.
      throw JellyfinException.unsupportedResponse();
    }
    final Uri uri = JellyfinEndpoints.removePlaylistEntries(
      session.baseUrl,
      playlistId: playlistId,
      entryIds: entryIds,
    );
    final http.Response response = await _send(
      () => _client.delete(uri, headers: _authHeaders(session)),
    );
    _checkStatus(response);
  }

  @override
  Future<void> deletePlaylist(
    JellyfinSession session,
    String playlistId,
  ) async {
    final Uri uri =
        JellyfinEndpoints.deleteItem(session.baseUrl, itemId: playlistId);
    final http.Response response = await _send(
      () => _client.delete(uri, headers: _authHeaders(session)),
    );
    _checkStatus(response);
  }

  /// The standard headers for an authenticated JSON call: the token rides in the
  /// `Authorization` header (built in one place, never logged).
  Map<String, String> _authHeaders(JellyfinSession session) {
    return <String, String>{
      'Accept': 'application/json',
      'Authorization':
          JellyfinAuthHeader.forToken(session.deviceId, session.accessToken),
    };
  }

  /// Runs a request with a timeout, turning any transport-level failure (DNS,
  /// refused connection, TLS handshake, timeout) into a single friendly
  /// "not reachable" error without leaking low-level details.
  Future<T> _send<T>(Future<T> Function() request) async {
    try {
      return await request().timeout(_timeout);
    } on TimeoutException {
      throw JellyfinException.notReachable();
    } on http.ClientException {
      throw JellyfinException.notReachable();
    } on Exception {
      // SocketException / HandshakeException and friends: all "can't reach it".
      throw JellyfinException.notReachable();
    }
  }

  /// A brief yield between library pages (see [_pageGap]). Zero-cost when the
  /// gap is `Duration.zero` (tests).
  Future<void> _pageDelay() {
    if (_pageGap == Duration.zero) return Future<void>.value();
    return Future<void>.delayed(_pageGap);
  }

  /// Maps an HTTP status to a [JellyfinException], as the Rust core judges
  /// it (native/linthra_core/src/jellyfin/verdict.rs). 2xx passes; everything
  /// else throws before the body is parsed, so error handling never depends
  /// on response content (and never echoes it). Returns false for [call]'s
  /// "nothing here" (a lyrics lookup's 404).
  bool _checkStatus(
    http.Response response, [
    rust.JellyfinCall call = rust.JellyfinCall.plain,
  ]) {
    final rust.JellyfinVerdict verdict =
        rust.judgeJellyfinStatus(call: call, status: response.statusCode);
    final rust.JellyfinProblem? problem = verdict.problem;
    if (problem != null) {
      throw jellyfinExceptionFor(problem, verdict.problemStatus);
    }
    return verdict.read;
  }

  /// An answer that lists a whole set (favourites, playlists, a playlist's
  /// entries), read for [what]. Jellyfin sends an empty list when there is
  /// nothing; an answer without one can't say what the set holds, and read
  /// as empty it would replace what the app has, so it fails instead. Only
  /// the server's own total of 0 still reads as empty.
  static Future<JellyfinReply> _readSet(
    http.Response response,
    JellyfinRead what,
  ) async {
    final JellyfinReply reply =
        await readJellyfinAnswer(response.bodyBytes, what);
    if (!reply.setKnown) throw JellyfinException.unsupportedResponse();
    return reply;
  }
}
