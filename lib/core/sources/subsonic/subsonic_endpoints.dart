import '../../native/api/subsonic.dart' as rust;
import 'subsonic_auth.dart';

/// Every Subsonic REST path and URL Linthra builds, in one place.
///
/// Centralizing the endpoints means the HTTP client, the source, and the mapper
/// never embed raw path strings, and - crucially - the token-bearing URLs are
/// built by the same pure helpers, so the "weave the salt+token into the query,
/// on demand, never store it" rule lives in a single, auditable spot.
///
/// All builders are pure: they take a clean base URL (no trailing slash, as
/// produced by [SubsonicServerUrl.normalize]) plus the username, credentials,
/// and ids they need, and return a [Uri]. Nothing here performs I/O, logs, or
/// holds state.
///
/// Auth: Subsonic carries credentials in the query string of *every* request
/// (`u`, `t`, `s`, `v`, `c`, `f`), including the binary stream/download URLs the
/// audio engine and the offline downloader fetch - which is exactly why those
/// URLs must be minted on demand here and never persisted on a [Track].
abstract final class SubsonicEndpoints {
  // The credential and format keys (`u`, `t`, `s`, `p`, `v`, `c`, `f`) are
  // written by the Rust core; the rest are named once here.
  static const String passwordParam = 'p';
  static const String idParam = 'id';
  static const String playlistIdParam = 'playlistId';
  static const String nameParam = 'name';
  static const String songIdParam = 'songId';
  static const String songIdToAddParam = 'songIdToAdd';
  static const String songIndexToRemoveParam = 'songIndexToRemove';

  /// `GET /rest/ping.view` - confirms the address is a reachable
  /// Subsonic-compatible server and that the credentials are accepted.
  static Uri ping(
    String baseUrl, {
    required String username,
    required SubsonicCredentials credentials,
  }) =>
      _build(baseUrl, 'ping', username, credentials);

  /// `GET /rest/getOpenSubsonicExtensions.view`: the OpenSubsonic extensions
  /// the server supports (`openSubsonicExtensions[].name`). A server without
  /// OpenSubsonic answers with an error or a 404.
  static Uri getOpenSubsonicExtensions(
    String baseUrl, {
    required String username,
    required SubsonicCredentials credentials,
  }) =>
      _build(baseUrl, 'getOpenSubsonicExtensions', username, credentials);

  /// The OpenSubsonic `formPost` form of [request]: the same endpoint with
  /// every parameter, credentials included, moved from the query into an
  /// `application/x-www-form-urlencoded` body. Only for servers that list
  /// `formPost`, which merge the body into the query.
  ///
  /// The body is [request]'s own encoded query, so repeated keys keep their
  /// order and spaces and `+` are encoded the way a form expects. The
  /// credentials end up in the body instead of the URL. Default access logs
  /// (nginx, Apache) record URLs and not bodies, so that keeps them out of the
  /// most common logs; it is no guarantee against a server or proxy set up to
  /// log request bodies.
  static ({Uri target, String body}) asFormPost(Uri request) => (
        target: Uri(
          scheme: request.scheme,
          userInfo: request.userInfo,
          host: request.host,
          port: request.hasPort ? request.port : null,
          path: request.path,
        ),
        body: request.query,
      );

  /// `GET /rest/getArtists.view` - the ID3 artist index.
  static Uri getArtists(
    String baseUrl, {
    required String username,
    required SubsonicCredentials credentials,
  }) =>
      _build(baseUrl, 'getArtists', username, credentials);

  /// `GET /rest/getAlbumList2.view` - one page of the ID3 album list, sorted
  /// alphabetically. Paginated by [size]/[offset] so the source can walk the
  /// whole library.
  static Uri getAlbumList2(
    String baseUrl, {
    required String username,
    required SubsonicCredentials credentials,
    required int size,
    required int offset,
  }) =>
      _build(baseUrl, 'getAlbumList2', username, credentials, <_Param>[
        ('type', 'alphabeticalByName'),
        ('size', '$size'),
        ('offset', '$offset'),
      ]);

  /// `GET /rest/getAlbum.view?id=` - one album with its child songs.
  static Uri getAlbum(
    String baseUrl, {
    required String username,
    required SubsonicCredentials credentials,
    required String albumId,
  }) =>
      _build(baseUrl, 'getAlbum', username, credentials,
          <_Param>[(idParam, albumId)]);

  /// `GET /rest/getLyricsBySongId.view?id=` - the OpenSubsonic `songLyrics`
  /// extension: a song's synced or plain lyrics, keyed by its id (which Linthra
  /// already holds in the track URI). Navidrome and other OpenSubsonic servers
  /// expose tagged/sidecar lyrics here, so this is the primary lyrics lookup. A
  /// server without the extension answers with a Subsonic error, which the
  /// client treats as "no lyrics" rather than surfacing it.
  static Uri getLyricsBySongId(
    String baseUrl, {
    required String username,
    required SubsonicCredentials credentials,
    required String songId,
  }) =>
      _build(baseUrl, 'getLyricsBySongId', username, credentials,
          <_Param>[(idParam, songId)]);

  /// `GET /rest/getLyrics.view?artist=&title=` - the legacy Subsonic lyrics
  /// lookup (plain text only, matched by artist + title). Used as a fallback for
  /// servers that don't implement the OpenSubsonic `getLyricsBySongId`
  /// extension.
  static Uri getLyrics(
    String baseUrl, {
    required String username,
    required SubsonicCredentials credentials,
    required String artist,
    required String title,
  }) =>
      _build(baseUrl, 'getLyrics', username, credentials,
          <_Param>[('artist', artist), ('title', title)]);

  /// `GET /rest/scrobble.view?id=…&submission=…` - registers playback of a
  /// song. With `submission=false` the server marks it as "now playing"
  /// (Navidrome's activity panel and `getNowPlaying`); with `submission=true`
  /// it records a completed play (play count, last played, and any scrobble
  /// forwarding the server is configured for). In the Subsonic API since
  /// 1.5.0, so Navidrome and generic servers alike answer it; one that
  /// doesn't returns a Subsonic error envelope the client maps to a typed
  /// exception (which the playback reporter swallows).
  static Uri scrobble(
    String baseUrl, {
    required String username,
    required SubsonicCredentials credentials,
    required String songId,
    required bool submission,
  }) =>
      _build(baseUrl, 'scrobble', username, credentials, <_Param>[
        (idParam, songId),
        ('submission', '$submission'),
      ]);

  /// `GET /rest/getStarred2.view` - the ID3 list of the signed-in user's
  /// starred (favourited) songs, albums, and artists. Linthra reads the `song`
  /// list to mirror server hearts onto tracks. In the Subsonic API since 1.8.0,
  /// so Navidrome and generic servers answer it; the credential rides in the
  /// query like every other call.
  static Uri getStarred2(
    String baseUrl, {
    required String username,
    required SubsonicCredentials credentials,
  }) =>
      _build(baseUrl, 'getStarred2', username, credentials);

  /// `GET /rest/star.view?id=…` - stars (favourites) the song [id] for the
  /// signed-in user. The same endpoint stars albums/artists by id; Linthra only
  /// stars songs, so [id] is always a song id.
  static Uri star(
    String baseUrl, {
    required String username,
    required SubsonicCredentials credentials,
    required String id,
  }) =>
      _build(baseUrl, 'star', username, credentials, <_Param>[(idParam, id)]);

  /// `GET /rest/unstar.view?id=…` - removes the star (favourite) from the song
  /// [id] for the signed-in user.
  static Uri unstar(
    String baseUrl, {
    required String username,
    required SubsonicCredentials credentials,
    required String id,
  }) =>
      _build(baseUrl, 'unstar', username, credentials, <_Param>[(idParam, id)]);

  /// `GET /rest/getPlaylists.view` - the signed-in user's playlists (id + name,
  /// no entries). Contents are fetched per-playlist with [getPlaylist].
  static Uri getPlaylists(
    String baseUrl, {
    required String username,
    required SubsonicCredentials credentials,
  }) =>
      _build(baseUrl, 'getPlaylists', username, credentials);

  /// `GET /rest/getPlaylist.view?id=…` - one playlist with its ordered
  /// `entry` songs, so Linthra can import membership in server order.
  static Uri getPlaylist(
    String baseUrl, {
    required String username,
    required SubsonicCredentials credentials,
    required String playlistId,
  }) =>
      _build(baseUrl, 'getPlaylist', username, credentials,
          <_Param>[(idParam, playlistId)]);

  /// `GET /rest/createPlaylist.view` - creates a new playlist (when [name] is
  /// given) or **replaces the song list** of an existing one (when [playlistId]
  /// is given), seeding it with [songIds] in order.
  ///
  /// The Subsonic API defines `createPlaylist` with a `playlistId` as a
  /// full-membership replace, which is exactly how Linthra pushes a Navidrome
  /// playlist's add/remove/reorder in one idempotent call. The response carries
  /// the (new or existing) playlist so the caller can read its id.
  static Uri createPlaylist(
    String baseUrl, {
    required String username,
    required SubsonicCredentials credentials,
    String? name,
    String? playlistId,
    List<String> songIds = const <String>[],
  }) =>
      _build(baseUrl, 'createPlaylist', username, credentials, <_Param>[
        if (name != null) (nameParam, name),
        if (playlistId != null) (playlistIdParam, playlistId),
        for (final String id in songIds) (songIdParam, id),
      ]);

  /// `GET /rest/updatePlaylist.view` - updates an existing playlist's [name]
  /// and/or applies incremental membership changes ([songIdsToAdd] appended,
  /// [songIndexesToRemove] removed by position). Linthra uses it for the rename
  /// push; membership changes go through [createPlaylist]'s replace form.
  static Uri updatePlaylist(
    String baseUrl, {
    required String username,
    required SubsonicCredentials credentials,
    required String playlistId,
    String? name,
    List<String> songIdsToAdd = const <String>[],
    List<String> songIndexesToRemove = const <String>[],
  }) =>
      _build(baseUrl, 'updatePlaylist', username, credentials, <_Param>[
        (playlistIdParam, playlistId),
        if (name != null) (nameParam, name),
        for (final String id in songIdsToAdd) (songIdToAddParam, id),
        for (final String index in songIndexesToRemove)
          (songIndexToRemoveParam, index),
      ]);

  /// `GET /rest/deletePlaylist.view?id=…` - deletes the playlist [playlistId]
  /// from the server. Only ever called behind an explicit user confirmation.
  static Uri deletePlaylist(
    String baseUrl, {
    required String username,
    required SubsonicCredentials credentials,
    required String playlistId,
  }) =>
      _build(baseUrl, 'deletePlaylist', username, credentials,
          <_Param>[(idParam, playlistId)]);

  /// The audio stream URL for a song: `/rest/stream.view?id=…` plus auth.
  ///
  /// The server serves a playable stream (transcoding to a broadly compatible
  /// format when its policy says so). With [maxKbps] it is asked for at most
  /// that much, in whatever format the server converts to; a song that is
  /// already smaller comes as it is. The salt+token ride in the query; they
  /// are woven in here, on demand, and never stored on the track or in the
  /// catalog.
  static Uri stream(
    String baseUrl, {
    required String username,
    required SubsonicCredentials credentials,
    required String songId,
    int? maxKbps,
  }) =>
      _build(baseUrl, 'stream', username, credentials, <_Param>[
        (idParam, songId),
        if (maxKbps != null) ('maxBitRate', '$maxKbps'),
      ]);

  /// The original-file download URL: `/rest/download.view?id=…` plus auth, so
  /// the offline copy is the real source file rather than a transcode. Like
  /// [stream], the credential is woven in on demand and never stored.
  static Uri download(
    String baseUrl, {
    required String username,
    required SubsonicCredentials credentials,
    required String songId,
  }) =>
      _build(baseUrl, 'download', username, credentials,
          <_Param>[(idParam, songId)]);

  /// The cover-art image URL: `/rest/getCoverArt.view?id=…` plus auth.
  ///
  /// [coverArtId] is the opaque handle a song/album/artist reports as its
  /// `coverArt` (e.g. `al-123`). Like [stream] and [download], `getCoverArt`
  /// requires the salt+token on every request, so this URL carries the
  /// credential in its query - it is therefore woven in here, on demand at
  /// render time, and never persisted on a track or in the catalog (the catalog
  /// stores only a credential-free `subsonic-cover:` reference; see
  /// `SubsonicArtwork`).
  ///
  /// [size] asks the server to scale the cover to that many pixels (Subsonic's
  /// `getCoverArt` `size` parameter). It is omitted for the in-app full-size
  /// render (matching how Jellyfin's primary image loads full-size), and set for
  /// the platform media session, which wants a small, fast-to-decode cover.
  static Uri coverArt(
    String baseUrl, {
    required String username,
    required SubsonicCredentials credentials,
    required String coverArtId,
    int? size,
  }) =>
      _build(baseUrl, 'getCoverArt', username, credentials, <_Param>[
        (idParam, coverArtId),
        if (size != null) ('size', '$size'),
      ]);

  /// Whether [uri] carries the legacy password (`p`). Such a request is never
  /// sent on through a redirect: the password goes to the address the user
  /// entered and nowhere else. Reads the raw query, so a malformed escape in
  /// some other provider's URL can't throw here.
  static bool carriesPassword(Uri uri) => uri.query
      .split('&')
      .any((String pair) => pair.split('=').first == passwordParam);

  /// `GET /rest/getScanStatus.view`: when the server last scanned its library.
  static Uri getScanStatus(
    String baseUrl, {
    required String username,
    required SubsonicCredentials credentials,
  }) =>
      _build(baseUrl, 'getScanStatus', username, credentials);

  /// `GET /rest/getMusicFolders.view`: the server's top-level music folders,
  /// the roots of the folder browser.
  static Uri getMusicFolders(
    String baseUrl, {
    required String username,
    required SubsonicCredentials credentials,
  }) =>
      _build(baseUrl, 'getMusicFolders', username, credentials);

  /// `GET /rest/getIndexes.view?musicFolderId=`: the top-level directories of
  /// one music folder.
  static Uri getIndexes(
    String baseUrl, {
    required String username,
    required SubsonicCredentials credentials,
    required String musicFolderId,
  }) =>
      _build(baseUrl, 'getIndexes', username, credentials,
          <_Param>[('musicFolderId', musicFolderId)]);

  /// `GET /rest/getMusicDirectory.view?id=`: one directory's subdirectories
  /// and songs.
  static Uri getMusicDirectory(
    String baseUrl, {
    required String username,
    required SubsonicCredentials credentials,
    required String directoryId,
  }) =>
      _build(baseUrl, 'getMusicDirectory', username, credentials,
          <_Param>[(idParam, directoryId)]);

  /// `/rest/<method>.view` with the credentials and [params] in its query,
  /// built by the Rust core (native/linthra_core/src/subsonic/request.rs):
  /// the one place they are put into a URL.
  static Uri _build(
    String baseUrl,
    String method,
    String username,
    SubsonicCredentials credentials, [
    List<_Param> params = const <_Param>[],
  ]) =>
      Uri.parse(rust.subsonicUrl(
        baseUrl: baseUrl,
        method: method,
        login: credentials.isLegacy
            ? rust.SubsonicLogin(
                username: username,
                token: '',
                salt: '',
                password: credentials.password!,
              )
            : rust.SubsonicLogin(
                username: username,
                token: credentials.token!,
                salt: credentials.salt!,
              ),
        params: <rust.SubsonicParam>[
          for (final (String name, String value) in params)
            rust.SubsonicParam(name: name, value: value),
        ],
      ));
}

/// A query parameter: name and value. A name may repeat.
typedef _Param = (String, String);
