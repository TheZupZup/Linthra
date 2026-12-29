import '../../native/api/jellyfin.dart' as rust;
import 'jellyfin_api.dart';

/// Every Jellyfin REST path and URL Linthra builds, in one place.
///
/// Centralizing the endpoints means:
///  - the HTTP client, the music source, and the track mapper never embed raw
///    path strings, so a path can't quietly drift between two call sites;
///  - the exact set of endpoints Linthra depends on is auditable from this one
///    file (kept in sync with docs/servers/jellyfin-compatibility.md);
///  - the token-bearing stream and download URLs are built by the same pure,
///    tested helpers, so the "weave the token into the query, on demand, never
///    store it" rule lives in a single spot.
///
/// All builders are pure: they take a clean base URL (no trailing slash, as
/// produced by [JellyfinServerUrl.normalize]) plus the ids/params they need and
/// return a [Uri]. Nothing here performs I/O, logs, or holds state.
///
/// Compatibility: these paths are stable across the Jellyfin 10.x line. If a
/// future server version relocates one, change it here - and only here - and
/// note it in the compatibility doc.
abstract final class JellyfinEndpoints {
  // --- Path templates: the only place these strings are written. ---
  static const List<String> _serverInfoPath = <String>[
    'System',
    'Info',
    'Public'
  ];
  static const List<String> _authenticateByNamePath = <String>[
    'Users',
    'AuthenticateByName'
  ];
  static const List<String> _currentUserPath = <String>['Users', 'Me'];
  static const List<String> _itemsPath = <String>['Items'];
  static const List<String> _artistsPath = <String>['Artists'];
  static const List<String> _playlistsPath = <String>['Playlists'];
  static const List<String> _playingPath = <String>['Sessions', 'Playing'];
  static const List<String> _playingProgressPath = <String>[
    'Sessions',
    'Playing',
    'Progress'
  ];
  static const List<String> _playingStoppedPath = <String>[
    'Sessions',
    'Playing',
    'Stopped'
  ];
  static const List<String> _capabilitiesFullPath = <String>[
    'Sessions',
    'Capabilities',
    'Full'
  ];
  static const List<String> _socketPath = <String>['socket'];

  // --- Query-parameter keys, named once so a typo can't split a request. ---

  /// The query-parameter name that carries the access token in a media URL -
  /// the stream, download, and control-socket URLs - instead of an
  /// `Authorization` header, because that is what the Android audio engine
  /// (`just_audio`/ExoPlayer) fetches with, and query auth survives the
  /// redirects a stripped header would not.
  ///
  /// This is the PascalCase `ApiKey`: Jellyfin's canonical, non-legacy query
  /// key, read unconditionally across the 10.x line *and* Jellyfin 12. The
  /// lowercase `api_key` (and the `X-Emby-*` headers) is a legacy form Jellyfin
  /// 12 only honours when the server opts back in with `EnableLegacyAuthorization`
  /// - off by default - so an `api_key` media URL would arrive unauthenticated
  /// (401) on a stock Jellyfin 12 server while `ApiKey` keeps working. `ApiKey`
  /// has been accepted since well before 10.8, so this is also fully backward
  /// compatible. See docs/servers/jellyfin-compatibility.md.
  static const String apiKeyParam = 'ApiKey';

  /// `static=true` asks Jellyfin to serve the original file bytes as-is.
  static const String staticParam = 'static';
  static const String userIdParam = 'UserId';
  static const String deviceIdParam = 'DeviceId';

  /// `GET /System/Info/Public` - public server info. No credentials required;
  /// backs "Test connection" and the version/capability read.
  static Uri serverInfo(String baseUrl) => _url(baseUrl, _serverInfoPath);

  /// `POST /Users/AuthenticateByName` - exchange a username + password for an
  /// access token.
  static Uri authenticateByName(String baseUrl) =>
      _url(baseUrl, _authenticateByNamePath);

  /// `GET /Users/Me` - the tiny authenticated call used to verify a session is
  /// still accepted (a 401 means the token expired).
  static Uri currentUser(String baseUrl) => _url(baseUrl, _currentUserPath);

  /// The library-listing URL for one [kind] and [userId].
  ///
  /// Audio and albums share `/Items` filtered by type; artists have their own
  /// `/Artists` endpoint. The sort/field choices match what Linthra maps.
  ///
  /// [startIndex] and [limit] page the listing (`StartIndex`/`Limit`, the
  /// standard Jellyfin paging params) so a large library is pulled in bounded
  /// chunks rather than one unbounded request that can time out on a big/slow
  /// server. They are stable across the 10.x line and ignored by servers that
  /// don't paginate, so adding them is always safe.
  static Uri items(
    String baseUrl, {
    required String userId,
    required JellyfinItemKind kind,
    int? startIndex,
    int? limit,
    String? changedSince,
  }) {
    final List<_Param> paging = <_Param>[
      if (startIndex != null) ('StartIndex', '$startIndex'),
      if (limit != null) ('Limit', '$limit'),
    ];
    switch (kind) {
      case JellyfinItemKind.audio:
        return _url(baseUrl, _itemsPath, <_Param>[
          (userIdParam, userId),
          ('Recursive', 'true'),
          ('IncludeItemTypes', 'Audio'),
          ('SortBy', 'AlbumArtist,Album,IndexNumber,SortName'),
          ('SortOrder', 'Ascending'),
          ('Fields', 'RunTimeTicks,DateCreated'),
          if (changedSince != null) ('MinDateLastSaved', changedSince),
          ...paging,
        ]);
      case JellyfinItemKind.album:
        return _url(baseUrl, _itemsPath, <_Param>[
          (userIdParam, userId),
          ('Recursive', 'true'),
          ('IncludeItemTypes', 'MusicAlbum'),
          ('SortBy', 'AlbumArtist,SortName'),
          ('SortOrder', 'Ascending'),
          ('Fields', 'ProductionYear,ChildCount,DateCreated'),
          ...paging,
        ]);
      case JellyfinItemKind.artist:
        return _url(baseUrl, _artistsPath, <_Param>[
          (userIdParam, userId),
          ('SortBy', 'SortName'),
          ('SortOrder', 'Ascending'),
          ...paging,
        ]);
    }
  }

  /// `GET /Items?…&Filters=IsFavorite` - the favourite audio item ids for
  /// [userId]. Images are disabled to keep the payload small.
  static Uri favoriteAudioItems(String baseUrl, {required String userId}) =>
      _url(baseUrl, _itemsPath, <_Param>[
        (userIdParam, userId),
        ('Recursive', 'true'),
        ('IncludeItemTypes', 'Audio'),
        ('Filters', 'IsFavorite'),
        ('EnableImages', 'false'),
      ]);

  /// `/Users/<userId>/FavoriteItems/<itemId>` - `POST` to mark, `DELETE` to
  /// clear a favourite.
  static Uri favoriteItem(
    String baseUrl, {
    required String userId,
    required String itemId,
  }) =>
      _url(baseUrl, <String>['Users', userId, 'FavoriteItems', itemId]);

  /// `GET /Items?…&IncludeItemTypes=Playlist` - the user's playlists. Images are
  /// disabled to keep the payload small; only id + name are mapped.
  static Uri playlists(String baseUrl, {required String userId}) =>
      _url(baseUrl, _itemsPath, <_Param>[
        (userIdParam, userId),
        ('Recursive', 'true'),
        ('IncludeItemTypes', 'Playlist'),
        ('SortBy', 'SortName'),
        ('SortOrder', 'Ascending'),
        ('EnableImages', 'false'),
      ]);

  /// `GET /Playlists/<playlistId>/Items` - the ordered entries of one playlist.
  /// Each entry carries both the media `Id` and the playlist-scoped
  /// `PlaylistItemId` (the entry id needed to remove it).
  static Uri playlistItems(
    String baseUrl, {
    required String playlistId,
    required String userId,
  }) =>
      _url(baseUrl, <String>[
        ..._playlistsPath,
        playlistId,
        'Items'
      ], <_Param>[
        (userIdParam, userId),
        ('Fields', 'ItemCounts'),
      ]);

  /// `POST /Playlists?Name=…&Ids=…&UserId=…` - create a playlist (optionally
  /// seeded with audio item [itemIds]). Returns `{ "Id": "<playlistId>" }`.
  static Uri createPlaylist(
    String baseUrl, {
    required String name,
    required String userId,
    List<String> itemIds = const <String>[],
  }) {
    return _url(baseUrl, _playlistsPath, <_Param>[
      ('Name', name),
      (userIdParam, userId),
      ('MediaType', 'Audio'),
      if (itemIds.isNotEmpty) ('Ids', itemIds.join(',')),
    ]);
  }

  /// `POST /Playlists/<playlistId>/Items?Ids=…&UserId=…` - append audio
  /// [itemIds] to an existing playlist.
  static Uri addPlaylistItems(
    String baseUrl, {
    required String playlistId,
    required String userId,
    required List<String> itemIds,
  }) =>
      _url(baseUrl, <String>[
        ..._playlistsPath,
        playlistId,
        'Items'
      ], <_Param>[
        ('Ids', itemIds.join(',')),
        (userIdParam, userId),
      ]);

  /// `DELETE /Playlists/<playlistId>/Items?EntryIds=…` - remove entries by their
  /// playlist-scoped entry ids (the `PlaylistItemId`s, not the media ids).
  static Uri removePlaylistEntries(
    String baseUrl, {
    required String playlistId,
    required List<String> entryIds,
  }) =>
      _url(baseUrl, <String>[
        ..._playlistsPath,
        playlistId,
        'Items'
      ], <_Param>[
        ('EntryIds', entryIds.join(',')),
      ]);

  /// `DELETE /Items/<itemId>` - delete a library item. Used to delete a playlist
  /// (a playlist is an item); requires the user to have delete permission, so a
  /// 401/403 is mapped to a friendly "couldn't delete" rather than retried.
  static Uri deleteItem(String baseUrl, {required String itemId}) =>
      _url(baseUrl, <String>[..._itemsPath, itemId]);

  /// `POST /Sessions/Playing` - report that playback of an item started. The
  /// item and position ride in the JSON body; the session this player shows up
  /// as on the server's dashboard is keyed off the `Authorization` header's
  /// client/device identity, so the URL itself carries nothing.
  static Uri playbackStarted(String baseUrl) => _url(baseUrl, _playingPath);

  /// `POST /Sessions/Playing/Progress` - report position (and the
  /// paused/playing flag) for the item already reported via [playbackStarted].
  static Uri playbackProgress(String baseUrl) =>
      _url(baseUrl, _playingProgressPath);

  /// `POST /Sessions/Playing/Stopped` - report that playback of an item ended,
  /// settling the server's session and play state for it.
  static Uri playbackStopped(String baseUrl) =>
      _url(baseUrl, _playingStoppedPath);

  /// `POST /Sessions/Capabilities/Full` - declares this client's session
  /// capabilities, so other Jellyfin apps list it as a controllable player.
  /// Linthra posts `SupportsMediaControl: true` here to receive the transport
  /// (Playstate) commands over the control socket; the token rides in the
  /// `Authorization` header, so this URL is token-free.
  static Uri capabilitiesFull(String baseUrl) =>
      _url(baseUrl, _capabilitiesFullPath);

  /// The session control WebSocket: `{ws|wss}://<host>/socket?ApiKey=…&deviceId=…`.
  ///
  /// Built from [baseUrl] by switching the scheme to `ws`/`wss`. The server
  /// pushes remote-control (Playstate/GeneralCommand) messages down this socket
  /// once the session is registered. Auth rides in the [accessToken] `ApiKey`
  /// query - exactly like the audio stream URL ([audioStream]) - so the receiver
  /// must treat this Uri as a secret and never log it.
  static Uri controlSocket(
    String baseUrl, {
    required String accessToken,
    required String deviceId,
  }) {
    return _build(
      baseUrl,
      _socketPath,
      <_Param>[(apiKeyParam, accessToken), ('deviceId', deviceId)],
      websocket: true,
    );
  }

  /// `GET /Audio/<itemId>/Lyrics` - time-synced or plain lyrics (a 404 just
  /// means the server has none).
  static Uri lyrics(String baseUrl, {required String itemId}) =>
      _url(baseUrl, <String>['Audio', itemId, 'Lyrics']);

  /// `GET /Items/<itemId>/Images/Primary` - the token-free cover-art URL. Needs
  /// no auth, so it is safe to persist on a track and cache.
  ///
  /// [tag] is the image's current tag: a cover replaced on the server gets a
  /// new one, and so a new URL, which the artwork cache fetches afresh.
  /// The image is asked for no larger than [coverMaxExtent] on either side,
  /// the most any Linthra surface draws a cover at, rather than the original
  /// scan (often several megabytes, and one per track).
  static Uri primaryImage(
    String baseUrl, {
    required String itemId,
    String? tag,
  }) =>
      _url(baseUrl, <String>[
        'Items',
        itemId,
        'Images',
        'Primary'
      ], <_Param>[
        if (tag != null && tag.isNotEmpty) ('tag', tag),
        ('maxWidth', '$coverMaxExtent'),
        ('maxHeight', '$coverMaxExtent'),
      ]);

  /// The largest cover asked for, per side. Matches `maxArtworkDecodeExtent`,
  /// the bound every cover is decoded at.
  static const int coverMaxExtent = 1024;

  /// The direct-play audio stream URL: `/Audio/<id>/stream?static=true&…`.
  ///
  /// `static=true` requests the original file bytes (the reliable direct-stream
  /// path `just_audio`/ExoPlayer can open) rather than a negotiated
  /// transcode/HLS variant the engine may reject. The token rides in
  /// [apiKeyParam]; it is woven in here, on demand, and never stored on the
  /// track or in the catalog.
  static Uri audioStream(
    String baseUrl, {
    required String itemId,
    required String accessToken,
    required String userId,
    required String deviceId,
  }) =>
      _url(baseUrl, <String>[
        'Audio',
        itemId,
        'stream'
      ], <_Param>[
        (staticParam, 'true'),
        (apiKeyParam, accessToken),
        (userIdParam, userId),
        (deviceIdParam, deviceId),
      ]);

  /// `POST /Items/<id>/PlaybackInfo`: whether, and how, the user may play it.
  static Uri playbackInfo(
    String baseUrl, {
    required String itemId,
    required String userId,
  }) =>
      _url(baseUrl, <String>[
        'Items',
        itemId,
        'PlaybackInfo'
      ], <_Param>[
        (userIdParam, userId),
      ]);

  /// What a converted song is sent as. MPEG-TS and not fragmented MP4: libmpv
  /// never plays on after a seek in Jellyfin's fragmented MP4.
  static const String convertedContainer = 'ts';
  static const String convertedCodec = 'aac';

  /// A song converted down to [maxKbps], as an HLS playlist of three-second
  /// pieces: `/Audio/<id>/main.m3u8`. Its length is known before anything is
  /// converted, and any part of it can be asked for. Each conversion runs under
  /// a [playSessionId] of its own. The token is woven in as in [audioStream];
  /// the server repeats it in the playlist.
  static Uri convertedStream(
    String baseUrl, {
    required String itemId,
    required String accessToken,
    required String userId,
    required String deviceId,
    required String playSessionId,
    required int maxKbps,
  }) =>
      _url(
        baseUrl,
        <String>['Audio', itemId, 'main.m3u8'],
        _converted(accessToken, userId, deviceId, playSessionId, maxKbps),
      );

  /// The first piece of [convertedStream]: asking for it starts the conversion.
  static Uri convertedStart(
    String baseUrl, {
    required String itemId,
    required String accessToken,
    required String userId,
    required String deviceId,
    required String playSessionId,
    required int maxKbps,
  }) =>
      _url(baseUrl, <String>[
        'Audio',
        itemId,
        'hls1',
        'main',
        '0.$convertedContainer'
      ], <_Param>[
        ..._converted(accessToken, userId, deviceId, playSessionId, maxKbps),
        ('runtimeTicks', '0'),
        ('actualSegmentLengthTicks', '30000000'),
      ]);

  static List<_Param> _converted(
    String accessToken,
    String userId,
    String deviceId,
    String playSessionId,
    int maxKbps,
  ) =>
      <_Param>[
        ('AudioCodec', convertedCodec),
        ('AudioBitRate', '${maxKbps * 1000}'),
        ('MaxAudioChannels', '2'),
        ('SegmentContainer', convertedContainer),
        ('PlaySessionId', playSessionId),
        (apiKeyParam, accessToken),
        (userIdParam, userId),
        (deviceIdParam, deviceId),
      ];

  /// The original-file download URL: `/Items/<id>/Download?ApiKey=…`, used so
  /// the offline copy is the real source file rather than a transcode. Like
  /// [audioStream], the token is woven in on demand and never stored.
  static Uri download(
    String baseUrl, {
    required String itemId,
    required String accessToken,
  }) =>
      _url(baseUrl, <String>[
        'Items',
        itemId,
        'Download'
      ], <_Param>[
        (apiKeyParam, accessToken),
      ]);

  /// `[baseUrl]/[segments]?[params]`, built by the Rust core
  /// (native/linthra_core/src/jellyfin/request.rs): each segment one path
  /// segment, so an id with a `/` in it can't reach another endpoint.
  static Uri _url(
    String baseUrl,
    List<String> segments, [
    List<_Param> params = const <_Param>[],
  ]) =>
      _build(baseUrl, segments, params, websocket: false);

  static Uri _build(
    String baseUrl,
    List<String> segments,
    List<_Param> params, {
    required bool websocket,
  }) =>
      Uri.parse(rust.jellyfinUrl(
        baseUrl: baseUrl,
        segments: segments,
        params: <rust.JellyfinParam>[
          for (final (String name, String value) in params)
            rust.JellyfinParam(name: name, value: value),
        ],
        websocket: websocket,
      ));
}

/// A query parameter: name and value.
typedef _Param = (String, String);
