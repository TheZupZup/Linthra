import 'dart:async';

import 'package:http/http.dart' as http;

import '../../models/lyrics.dart';
import '../../models/subsonic_session.dart';
import '../../services/lyrics_text_parser.dart';
import 'subsonic_api.dart';
import 'subsonic_auth.dart';
import 'subsonic_client.dart';
import 'subsonic_endpoints.dart';
import 'subsonic_exception.dart';
import 'subsonic_reply.dart';

/// The real [SubsonicClient], backed by `package:http`.
///
/// The only file in the app that constructs Subsonic URLs and sends Subsonic
/// requests. What a server answers is read in the Rust core
/// (`subsonic_reply.dart`). Standard HTTPS already works through a reverse
/// proxy/Cloudflare, so there's nothing proxy-specific here beyond turning an
/// HTML/5xx error page into a friendly [SubsonicErrorKind.notSubsonic] /
/// [SubsonicErrorKind.serverError].
///
/// Every failure becomes a [SubsonicException]; the username/salt/token are
/// never written to an exception, so a leaked error string can't expose them.
class HttpSubsonicClient implements SubsonicClient {
  HttpSubsonicClient({http.Client? httpClient})
      : _client = httpClient ?? http.Client();

  final http.Client _client;

  static const Duration _timeout = Duration(seconds: 20);

  /// Subsonic caps `getAlbumList2` page size at 500; a generous page-count cap
  /// stops a runaway loop if a server ever ignores the offset.
  static const int _albumPageSize = 500;
  static const int _maxAlbumPages = 200;

  /// The longest playlist-write URL sent as a plain GET without first asking
  /// whether the server takes form posts. Well under what any common proxy
  /// accepts (nginx and Apache stop at about 8 KB), so a small edit costs no
  /// extra request.
  static const int _shortUrlLength = 2000;

  /// Whether each server lists the OpenSubsonic `formPost` extension, by base
  /// URL and user. Only an answer is kept: a lookup that failed, or got no
  /// answer either way, is asked again by the next long write.
  final Map<(String, String), bool> _formPostAnswers =
      <(String, String), bool>{};

  /// The lookups still out, by the credentials they carry. Writes with the
  /// same credentials wait on one; any others (another user, or the same one
  /// signed in again) ask for themselves, so a refusal of one session's
  /// credentials can't fail another's write. Dropped as each one ends, so no
  /// credentials are kept once it has.
  final Map<(String, String, String), Future<bool?>> _formPostLookups =
      <(String, String, String), Future<bool?>>{};

  @override
  Future<SubsonicServerInfo> ping(
    String baseUrl, {
    required String username,
    required SubsonicCredentials credentials,
  }) async {
    final Uri uri = SubsonicEndpoints.ping(
      baseUrl,
      username: username,
      credentials: credentials,
    );
    return serverInfoOf(await _get(uri, SubsonicRead.envelope));
  }

  @override
  Future<void> verifySession(SubsonicSession session) async {
    final Uri uri = SubsonicEndpoints.ping(
      session.baseUrl,
      username: session.username,
      credentials: _credentials(session),
    );
    await _getOk(uri);
  }

  @override
  Future<List<SubsonicArtistDto>> getArtists(SubsonicSession session) async {
    final Uri uri = SubsonicEndpoints.getArtists(
      session.baseUrl,
      username: session.username,
      credentials: _credentials(session),
    );
    // Shape: artists.index[].artist[]
    final SubsonicReply reply = await _get(uri, SubsonicRead.artists);
    return <SubsonicArtistDto>[for (final a in reply.artists) artistDto(a)];
  }

  @override
  Future<List<SubsonicAlbumDto>> getAlbums(SubsonicSession session) async {
    final List<SubsonicAlbumDto> albums = <SubsonicAlbumDto>[];
    // Walk pages until one comes back short of a full page (the last page).
    for (int page = 0; page < _maxAlbumPages; page++) {
      final SubsonicAlbumPage list = await getAlbumListPage(
        session,
        size: _albumPageSize,
        offset: page * _albumPageSize,
      );
      albums.addAll(list.albums);
      if (list.entryCount < _albumPageSize) break;
    }
    return albums;
  }

  @override
  Future<SubsonicAlbumPage> getAlbumListPage(
    SubsonicSession session, {
    required int size,
    required int offset,
  }) async {
    final Uri uri = SubsonicEndpoints.getAlbumList2(
      session.baseUrl,
      username: session.username,
      credentials: _credentials(session),
      size: size,
      offset: offset,
    );
    final SubsonicReply reply = await _get(uri, SubsonicRead.albumPage);
    return SubsonicAlbumPage(
      albums: <SubsonicAlbumDto>[for (final a in reply.albums) albumDto(a)],
      entryCount: reply.entryCount,
    );
  }

  @override
  Future<List<SubsonicSongDto>> getAlbumSongs(
    SubsonicSession session,
    String albumId,
  ) async {
    final Uri uri = SubsonicEndpoints.getAlbum(
      session.baseUrl,
      username: session.username,
      credentials: _credentials(session),
      albumId: albumId,
    );
    final SubsonicReply reply = await _get(uri, SubsonicRead.albumSongs);
    return <SubsonicSongDto>[for (final song in reply.songs) songDto(song)];
  }

  @override
  Future<Lyrics?> fetchLyrics(
    SubsonicSession session,
    String songId, {
    String? artist,
    String? title,
  }) async {
    final SubsonicCredentials credentials = _credentials(session);
    // Primary: the OpenSubsonic `getLyricsBySongId` extension, keyed by the song
    // id we already hold. This is what Navidrome (and other OpenSubsonic
    // servers) answer with embedded/sidecar lyrics, synced or plain.
    final Lyrics? structured = await _tryLyrics(
      SubsonicEndpoints.getLyricsBySongId(
        session.baseUrl,
        username: session.username,
        credentials: credentials,
        songId: songId,
      ),
      SubsonicRead.structuredLyrics,
      _structuredLyrics,
    );
    if (structured != null) return structured;
    // Fallback: the legacy `getLyrics` (matched by artist + title) for servers
    // without the extension. Skipped when we lack both fields.
    if (artist != null &&
        artist.isNotEmpty &&
        title != null &&
        title.isNotEmpty) {
      return _tryLyrics(
        SubsonicEndpoints.getLyrics(
          session.baseUrl,
          username: session.username,
          credentials: credentials,
          artist: artist,
          title: title,
        ),
        SubsonicRead.legacyLyrics,
        _legacyLyrics,
      );
    }
    return null;
  }

  @override
  Future<SubsonicStreamProbe> probeStream(Uri url) async {
    // A one-byte ranged GET: enough to see the real status and content type the
    // engine will get, without downloading the track. The credential rides in
    // the URL's query - exactly how the engine will fetch - so no extra header
    // is added. The status is returned, not checked, so the caller can tell
    // auth / web-page / non-audio apart; only a transport failure throws.
    //
    // Only the status line and the headers are read. A server that ignores the
    // range (a Subsonic transcode streams the whole track; so can a proxy that
    // drops Range) would otherwise send the entire file here, before the engine
    // fetches it again, and on a slow link that wait runs into the timeout and
    // reads as a server that can't be reached. The body is let go of instead.
    //
    // The engine opens the same URL right after and follows redirects on its
    // own, so a legacy password URL this probe sees redirected is refused here,
    // before the engine ever gets it.
    final http.StreamedResponse response =
        await _openStream('GET', url, range: 'bytes=0-1');
    await _release(response);
    return _probeOf(url, response);
  }

  @override
  Future<SubsonicStreamProbe> peekStream(Uri url) async {
    final http.StreamedResponse response = await _openStream('HEAD', url);
    await _release(response);
    return _probeOf(url, response);
  }

  /// How much [measureStream] reads, and for how long once it has begun.
  static const int _measureBytes = 256 * 1024;
  static const Duration _measureTime = Duration(seconds: 2);

  @override
  Future<SubsonicStreamProbe> measureStream(
    Uri url,
    void Function(int atMs, int bytes) onProgress,
  ) async {
    final Stopwatch watch = Stopwatch()..start();
    final http.StreamedResponse response = await _openStream(
      'GET',
      url,
      range: 'bytes=0-${_measureBytes - 1}',
    );
    int bytes = 0;
    final Completer<void> done = Completer<void>();
    void finish() {
      if (!done.isCompleted) done.complete();
    }

    final StreamSubscription<List<int>> body = response.stream.listen(
      (List<int> chunk) {
        if (done.isCompleted) return;
        bytes += chunk.length;
        onProgress(watch.elapsedMilliseconds, bytes);
        if (bytes >= _measureBytes) finish();
      },
      // What came in before a drop was timed all the same.
      onError: (Object _) => finish(),
      onDone: finish,
    );
    final Timer enough = Timer(_measureTime, finish);
    await done.future;
    enough.cancel();
    try {
      await body.cancel();
    } on Exception {
      // Already closed or failed.
    }
    return _probeOf(url, response);
  }

  /// Sends the request a stream [url] is looked at with, as far as its
  /// headers.
  Future<http.StreamedResponse> _openStream(
    String method,
    Uri url, {
    String? range,
  }) =>
      _send(
        () => _client.send(
          http.Request(method, url)
            ..followRedirects = _mayFollowRedirects(url)
            ..headers.addAll(<String, String>{
              'Accept': '*/*',
              if (range != null) 'Range': range,
            }),
        ),
      );

  /// What [response] says about the stream at [url].
  Future<SubsonicStreamProbe> _probeOf(
    Uri url,
    http.StreamedResponse response,
  ) async {
    usableOrThrow(await readSubsonicAnswer(
      const <int>[],
      SubsonicRead.envelope,
      status: response.statusCode,
      carriesPassword: SubsonicEndpoints.carriesPassword(url),
      call: SubsonicCall.probe,
    ));
    return SubsonicStreamProbe(
      statusCode: response.statusCode,
      contentType: response.headers['content-type'],
      totalBytes: _totalBytes(response),
    );
  }

  static int? _totalBytes(http.StreamedResponse response) {
    if (response.statusCode == 206) {
      // `bytes 0-1/26239747`
      final String? range = response.headers['content-range'];
      return range == null ? null : int.tryParse(range.split('/').last);
    }
    // `none` is what a server says of a stream it is still converting, some
    // with a guess for its length.
    final bool any = response.headers['accept-ranges']?.trim() == 'bytes';
    return any ? int.tryParse(response.headers['content-length'] ?? '') : null;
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
  Future<void> scrobble(
    SubsonicSession session,
    String songId, {
    required bool submission,
  }) async {
    final Uri uri = SubsonicEndpoints.scrobble(
      session.baseUrl,
      username: session.username,
      credentials: _credentials(session),
      songId: songId,
      submission: submission,
    );
    // Only the envelope's ok/failed status matters; a server that rejects or
    // doesn't support scrobbling throws the usual typed, secret-free error.
    await _getOk(uri);
  }

  @override
  Future<Set<String>> getStarredSongIds(SubsonicSession session) async {
    final Uri uri = SubsonicEndpoints.getStarred2(
      session.baseUrl,
      username: session.username,
      credentials: _credentials(session),
    );
    // Shape: starred2.song[].id
    final SubsonicReply reply = await _get(uri, SubsonicRead.starredSongIds);
    return reply.ids.toSet();
  }

  @override
  Future<void> star(SubsonicSession session, String songId) async {
    await _getOk(SubsonicEndpoints.star(
      session.baseUrl,
      username: session.username,
      credentials: _credentials(session),
      id: songId,
    ));
  }

  @override
  Future<void> unstar(SubsonicSession session, String songId) async {
    await _getOk(SubsonicEndpoints.unstar(
      session.baseUrl,
      username: session.username,
      credentials: _credentials(session),
      id: songId,
    ));
  }

  @override
  Future<List<SubsonicPlaylistDto>> getPlaylists(
    SubsonicSession session,
  ) async {
    final Uri uri = SubsonicEndpoints.getPlaylists(
      session.baseUrl,
      username: session.username,
      credentials: _credentials(session),
    );
    // Shape: playlists.playlist[]
    final SubsonicReply reply = await _get(uri, SubsonicRead.playlists);
    return <SubsonicPlaylistDto>[for (final p in reply.named) playlistDto(p)];
  }

  @override
  Future<List<String>> getPlaylistSongIds(
    SubsonicSession session,
    String playlistId,
  ) async {
    final Uri uri = SubsonicEndpoints.getPlaylist(
      session.baseUrl,
      username: session.username,
      credentials: _credentials(session),
      playlistId: playlistId,
    );
    // Shape: playlist.entry[].id, in server order.
    return (await _get(uri, SubsonicRead.playlistSongIds)).ids;
  }

  @override
  Future<String> createPlaylist(
    SubsonicSession session, {
    required String name,
    List<String> songIds = const <String>[],
  }) async {
    final Uri uri = SubsonicEndpoints.createPlaylist(
      session.baseUrl,
      username: session.username,
      credentials: _credentials(session),
      name: name,
      songIds: songIds,
    );
    // Most servers (Navidrome) return the created playlist with its id.
    final String? id =
        (await _sendSongList(session, uri, SubsonicRead.createdPlaylistId)).id;
    if (id != null) return id;
    // Fallback for a server that returns an empty ok: find it by name (newest
    // match wins, since a fresh create is appended). Never leaks a credential.
    final List<SubsonicPlaylistDto> playlists = await getPlaylists(session);
    for (final SubsonicPlaylistDto dto in playlists.reversed) {
      if (dto.name == name) return dto.id;
    }
    throw SubsonicException.unsupportedResponse();
  }

  @override
  Future<void> setPlaylistSongs(
    SubsonicSession session,
    String playlistId,
    List<String> songIds,
  ) async {
    // The `createPlaylist`-with-`playlistId` replace form: one idempotent call
    // that sets the exact membership and order, covering add/remove/reorder.
    // Never split into several calls: a later one failing would leave the
    // server playlist cut short, and the next refresh would bring that back.
    await _sendSongList(
      session,
      SubsonicEndpoints.createPlaylist(
        session.baseUrl,
        username: session.username,
        credentials: _credentials(session),
        playlistId: playlistId,
        songIds: songIds,
      ),
      SubsonicRead.envelope,
    );
  }

  /// Sends a playlist write whose query carries a whole song list, one
  /// `songId` per song, which grows past what a proxy accepts in a URL once a
  /// playlist has a few hundred songs.
  ///
  /// A short one goes as the usual GET. A long one goes as a form POST when
  /// the server lists `formPost`, and otherwise still as a GET (a server with
  /// no proxy in front takes it), with a URL that turns out too long reported
  /// as exactly that rather than as "not a Subsonic server".
  Future<SubsonicReply> _sendSongList(
    SubsonicSession session,
    Uri request,
    SubsonicRead what,
  ) async {
    if (request.toString().length > _shortUrlLength &&
        await _supportsFormPost(session)) {
      return _postForm(request, what);
    }
    return _get(request, what, call: SubsonicCall.songList);
  }

  /// Whether to send [session]'s long playlist writes as form posts. A server
  /// that didn't say either way gets a GET, as it did before form posts.
  Future<bool> _supportsFormPost(SubsonicSession session) async {
    final (String, String) server = (session.baseUrl, session.username);
    final bool? known = _formPostAnswers[server];
    if (known != null) return known;

    // Use token for standard sessions or password for legacy sessions
    final String credentialKey = session.token ?? session.password ?? '';
    final (String, String, String) asker =
        (session.baseUrl, session.username, credentialKey);
    final Future<bool?> lookup =
        _formPostLookups[asker] ??= _lookUpFormPost(session).whenComplete(() {
      // A block, not an arrow: the removed value is this very future, and
      // returning it would have whenComplete wait on itself.
      _formPostLookups.remove(asker);
    });
    final bool? answer = await lookup;
    if (answer != null) _formPostAnswers[server] = answer;
    return answer ?? false;
  }

  /// Asks [session]'s server whether it takes form posts: `true` or `false`
  /// when it answered, `null` when it said nothing either way.
  ///
  /// Throws, and the write is not sent, only when the server can't be reached
  /// or turns these credentials down. The write would fail the same way (same
  /// server, same connection, same credentials), and that is the error worth
  /// showing. Anything else says nothing about the write.
  Future<bool?> _lookUpFormPost(SubsonicSession session) async {
    final SubsonicReply reply = await _get(
      SubsonicEndpoints.getOpenSubsonicExtensions(
        session.baseUrl,
        username: session.username,
        credentials: _credentials(session),
      ),
      SubsonicRead.envelope,
      call: SubsonicCall.formPostLookup,
      // Asked at the configured address itself, where the form would go. A
      // POST isn't sent on through a redirect the way a GET is, so an
      // address that redirects gets no answer here, and its write goes as
      // a GET that follows the redirect, as it did before form posts.
      followRedirects: false,
    );
    return reply.formPosts;
  }

  /// [request] as an OpenSubsonic form POST: same endpoint, its parameters
  /// (credentials included) in the body instead of the URL.
  ///
  /// One carrying the legacy password is not sent on through a redirect
  /// either. The HTTP client follows only a 303 for a POST, and as a GET
  /// without the body, but that is the client's choice, not this one's.
  Future<SubsonicReply> _postForm(Uri request, SubsonicRead what) async {
    final ({Uri target, String body}) form =
        SubsonicEndpoints.asFormPost(request);
    const Map<String, String> headers = <String, String>{
      'Accept': 'application/json',
      'Content-Type': 'application/x-www-form-urlencoded',
    };
    final http.Response response = await _send(() async {
      if (_mayFollowRedirects(request)) {
        return _client.post(form.target, headers: headers, body: form.body);
      }
      final http.Request post = http.Request('POST', form.target)
        ..followRedirects = false
        ..headers.addAll(headers)
        ..body = form.body;
      return http.Response.fromStream(await _client.send(post));
    });
    // A 413 is a body over a proxy's size limit: too many songs for one
    // request, not a wrong address.
    return _readReply(response, request, what, SubsonicCall.formPost);
  }

  @override
  Future<void> renamePlaylist(
    SubsonicSession session,
    String playlistId,
    String name,
  ) async {
    await _getOk(SubsonicEndpoints.updatePlaylist(
      session.baseUrl,
      username: session.username,
      credentials: _credentials(session),
      playlistId: playlistId,
      name: name,
    ));
  }

  @override
  Future<void> deletePlaylist(
    SubsonicSession session,
    String playlistId,
  ) async {
    await _getOk(SubsonicEndpoints.deletePlaylist(
      session.baseUrl,
      username: session.username,
      credentials: _credentials(session),
      playlistId: playlistId,
    ));
  }

  SubsonicCredentials _credentials(SubsonicSession session) {
    if (session.isLegacy) {
      return SubsonicCredentials.legacy(session.password!);
    }
    return SubsonicCredentials(
      salt: session.salt,
      token: session.token,
    );
  }

  /// GETs a lyrics endpoint and runs [parse] on a successful envelope.
  ///
  /// Lyrics are best-effort: only a transport failure (from [_send]) propagates
  /// - surfacing the UI's "couldn't load lyrics" hint when offline. Every other
  /// outcome (an HTTP error status, a non-Subsonic body, or a Subsonic error
  /// inside a 200: no match, unsupported method, an old server) means "no lyrics
  /// here" and yields `null`, so the UI keeps its calm empty state rather than a
  /// scary error. The credential-bearing URL is never logged or thrown.
  Future<Lyrics?> _tryLyrics(
    Uri uri,
    SubsonicRead what,
    Lyrics? Function(SubsonicReply reply) parse,
  ) async {
    final http.Response response = await _getJson(uri);
    // Anything but a 2xx ok answer is "no lyrics here", not an error: the
    // Rust core then reads nothing out of it.
    final SubsonicReply reply = await readSubsonicAnswer(
      response.bodyBytes,
      what,
      status: response.statusCode,
      carriesPassword: SubsonicEndpoints.carriesPassword(uri),
      call: SubsonicCall.lyrics,
    );
    if (reply.problem != null) return null;
    return parse(reply);
  }

  /// Performs a JSON `GET` and reads its answer for [call] in the Rust core,
  /// throwing a friendly [SubsonicException] for a transport failure or an
  /// answer that can't be used: a status that isn't 2xx, a body that isn't
  /// a Subsonic answer, a Subsonic error code (see [_readReply]).
  ///
  /// [followRedirects] off answers a redirect with its own 3xx, which then
  /// fails like any other unexpected status. A redirect for a [uri] carrying
  /// the legacy password is never followed, and is refused as exactly that.
  Future<SubsonicReply> _get(
    Uri uri,
    SubsonicRead what, {
    SubsonicCall call = SubsonicCall.plain,
    bool followRedirects = true,
  }) async {
    final http.Response response =
        await _getJson(uri, followRedirects: followRedirects);
    return _readReply(response, uri, what, call);
  }

  /// [_get] for a request whose answer only has to be ok.
  Future<void> _getOk(Uri uri) => _get(uri, SubsonicRead.envelope);

  /// GETs [uri] for a JSON answer. With [followRedirects] off, or for a [uri]
  /// carrying the legacy password, a redirect comes back as its own 3xx.
  Future<http.Response> _getJson(Uri uri, {bool followRedirects = true}) =>
      _send(() async {
        if (followRedirects && _mayFollowRedirects(uri)) {
          return _client.get(uri, headers: const <String, String>{
            'Accept': 'application/json',
          });
        }
        final http.Request request = http.Request('GET', uri)
          ..followRedirects = false
          ..headers['Accept'] = 'application/json';
        return http.Response.fromStream(await _client.send(request));
      });

  /// Whether a GET of [uri] may follow a redirect: not when it carries the
  /// legacy password, which goes only to the address the user entered. A
  /// redirect keeps the query when a proxy rewrites the address, so following
  /// one could send the password on to another host, or to plain http.
  static bool _mayFollowRedirects(Uri uri) =>
      !SubsonicEndpoints.carriesPassword(uri);

  /// Reads [response], the answer to [request], for [call] in the Rust core
  /// (native/linthra_core/src/subsonic/verdict.rs decides what its status
  /// and envelope mean), and throws the friendly error for one that can't
  /// be used. Error handling never echoes response content.
  Future<SubsonicReply> _readReply(
    http.Response response,
    Uri request,
    SubsonicRead what,
    SubsonicCall call,
  ) async =>
      usableOrThrow(await readSubsonicAnswer(
        response.bodyBytes,
        what,
        status: response.statusCode,
        carriesPassword: SubsonicEndpoints.carriesPassword(request),
        call: call,
      ));

  /// Runs a request with a timeout, turning any transport-level failure into a
  /// friendly [SubsonicException] without leaking low-level details (which could
  /// include the credential-bearing URL). A blocked cleartext request and a
  /// failed TLS handshake get their own precise kinds; everything else (DNS,
  /// refused connection, timeout) is "not reachable".
  Future<T> _send<T>(Future<T> Function() request) async {
    try {
      return await request().timeout(_timeout);
    } on TimeoutException {
      throw SubsonicException.notReachable();
    } on Exception catch (error) {
      throw _classifyTransportError(error);
    }
  }

  /// Infers the *kind* of a transport failure from [error] and returns the
  /// matching friendly exception.
  ///
  /// Security: the error text can contain the request URL (and thus the
  /// salt+token), so it is only inspected here to classify - it is NEVER placed
  /// into the thrown message, which is always one of the static, secret-free
  /// factories. A platform cleartext block surfaces with "Cleartext HTTP
  /// traffic … not permitted"; a self-signed/untrusted certificate surfaces as
  /// a `HandshakeException`/TLS error.
  SubsonicException _classifyTransportError(Object error) {
    final String text = '${error.runtimeType} $error'.toLowerCase();
    if (text.contains('cleartext')) {
      return SubsonicException.cleartextBlocked();
    }
    if (text.contains('handshake') ||
        text.contains('certificate') ||
        text.contains('tlsexception')) {
      return SubsonicException.insecureConnection();
    }
    // SocketException (DNS / refused) and any other transport error: all "can't
    // reach it".
    return SubsonicException.notReachable();
  }

  /// [Lyrics] from an OpenSubsonic `getLyricsBySongId` answer
  /// (`lyricsList.structuredLyrics[]`), or `null` when it carries no usable
  /// lines.
  ///
  /// The Rust core reads the first set with lines (servers list several only
  /// for other languages), each line's `start` shifted by the set's `offset`.
  /// A line with no `start`, or in a set flagged `synced: false`, comes back
  /// untimed, so [Lyrics.isSynced] then reports plain: exactly what the UI
  /// needs to pick the static or the timed view.
  static Lyrics? _structuredLyrics(SubsonicReply reply) {
    final List<SubsonicLyricLine>? lines = reply.lyrics;
    if (lines == null || lines.isEmpty) return null;
    return Lyrics(lines: <LyricLine>[
      for (final SubsonicLyricLine line in lines)
        LyricLine(
          text: line.text,
          start: line.startMs == null
              ? null
              : Duration(milliseconds: line.startMs!),
        ),
    ]);
  }

  /// [Lyrics] from a legacy `getLyrics` answer's `lyrics.value` (plain text
  /// or LRC), or `null` when there is no usable text.
  static Lyrics? _legacyLyrics(SubsonicReply reply) {
    final String? value = reply.text;
    if (value == null) return null;
    final Lyrics? parsed = LyricsTextParser.parseLrc(value);
    if (parsed?.isSynced ?? false) return parsed;
    if (value.trim().isEmpty) return null;
    final List<LyricLine> lines = value
        .replaceAll("\r\n", "\n")
        .replaceAll("\r", "\n")
        .split("\n")
        .map((String line) => LyricLine(text: line))
        .toList();
    return lines.isEmpty ? null : Lyrics(lines: lines);
  }
}
