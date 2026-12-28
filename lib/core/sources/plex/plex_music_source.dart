import 'dart:async';

import '../../models/album.dart';
import '../../models/artist.dart';
import '../../models/plex_session.dart';
import '../../models/track.dart';
import '../../native/api/stream_quality.dart' show StreamPick;
import '../../services/music_source.dart';
import '../../services/playback_diagnostics.dart';
import '../../services/stream_quality_service.dart';
import '../../services/sync_traffic.dart';
import '../library_reading.dart';
import 'plex_api.dart';
import 'plex_client.dart';
import 'plex_download_source.dart';
import 'plex_endpoints.dart';
import 'plex_exception.dart';
import 'plex_stream_source.dart';
import 'plex_track_mapper.dart';

/// A [MusicSource] backed by a signed-in Plex Media Server.
///
/// The Plex counterpart to `JellyfinMusicSource` / `SubsonicMusicSource`: it
/// implements the same contract, so the rest of the app treats a Plex library
/// identically to any other. Discovery (listing items) is delegated to a
/// [PlexClient] and mapping to [PlexTrackMapper], keeping this class a thin
/// orchestrator. Like the other sources, it persists nothing itself - the
/// `MusicLibraryRepository` syncs these results into the offline cache the UI
/// reads from.
///
/// Unlike Jellyfin/Subsonic (which sync the whole server), Plex scopes every
/// listing to the music sections the user **selected**
/// ([PlexSession.selectedSectionKeys]): each fetch lists one Plex metadata
/// type (artist 8 / album 9 / track 10) per selected section and concatenates
/// the results. No selection yet - the state every sign-in starts in until the
/// library picker in Settings fills it - simply yields empty lists, never an
/// error.
///
/// Playback is two-step by design (see docs/servers/plex.md → MusicSource mapping): a
/// track's opaque `plex:<ratingKey>` URI is resolved at play time via a
/// `GET /library/metadata/{ratingKey}` lookup, because the playable `Part` key
/// differs from the `ratingKey`. That live lookup doubles as the reachability/
/// auth check Jellyfin and Subsonic get from probing their stream URL: an
/// expired token, an offline server, or a vanished item surfaces as a typed,
/// token-free `PlexException` before the audio engine ever touches a URL. Only
/// then is the tokenized stream URL minted - the token never reaches a
/// [Track], the catalog, or an error message.
class PlexMusicSource
    implements
        MusicSource,
        PlexStreamSource,
        AdaptiveStreamSource,
        PlexDownloadSource {
  const PlexMusicSource({required this.session, required PlexClient client})
      : _client = client;

  /// The session this source reads on behalf of (server URL, token, selected
  /// library sections).
  final PlexSession session;

  final PlexClient _client;

  /// The stable source id under which Plex tracks are stored.
  static const String sourceId = 'plex';

  @override
  String get id => sourceId;

  @override
  String get displayName {
    final String? name = session.serverName;
    return (name != null && name.isNotEmpty) ? 'Plex · $name' : 'Plex';
  }

  @override
  Future<List<Track>> fetchTracks() async {
    final List<PlexMetadata> items =
        await _fetchSelectedSections(PlexMetadataType.track);
    return <Track>[
      for (final PlexMetadata item in items) PlexTrackMapper.toTrack(item),
    ];
  }

  /// Reads the songs of the sections picked for a sync, in batches as they
  /// arrive. A position is a section's place among those picked, and one in
  /// its listing.
  Future<LibraryRead> readLibrary(LibraryReading reading) async {
    final List<String> sections = session.selectedSectionKeys;
    final List<int> from = <int>[
      for (final String part in (reading.from ?? '').split(':'))
        int.tryParse(part) ?? 0,
    ];
    bool anyCapped = false;
    bool anyMoved = false;
    for (int i = from.first; i < sections.length; i++) {
      await _client.fetchSectionItems(
        baseUrl: session.baseUrl,
        token: session.token,
        sectionKey: sections[i],
        itemType: PlexMetadataType.track,
        traffic: reading.traffic,
        from: i == from.first ? from.last : 0,
        onBatch: (List<PlexMetadata> items, int position) => reading.onBatch(
          LibraryBatch(
            <Track>[
              for (final PlexMetadata item in items)
                PlexTrackMapper.toTrack(item),
            ],
            position: '$i:$position',
          ),
        ),
        onEnd: ({required bool capped, required bool moved}) {
          anyCapped |= capped;
          anyMoved |= moved;
        },
      );
    }
    return LibraryRead(capped: anyCapped, moved: anyMoved);
  }

  /// What the sections picked are like now, in the order they are read. Null
  /// when the server doesn't say.
  ///
  /// It tells of songs added and removed, not of one that was edited, so it
  /// only says whether a listing that was cut off can be gone on with.
  Future<LibraryMark?> libraryMark(SyncTraffic traffic) async {
    final List<String> picked = session.selectedSectionKeys;
    if (picked.isEmpty) return null;
    final (List<PlexDirectory> sections, _) = await traffic.send(
      () => _client.fetchSections(
        baseUrl: session.baseUrl,
        token: session.token,
      ),
    );
    final Map<String, int?> changedAt = <String, int?>{
      for (final PlexDirectory section in sections)
        section.key: section.changedAt,
    };
    if (picked.any((String key) => changedAt[key] == null)) return null;
    return LibraryMark(
      picked.map((String key) => '$key:${changedAt[key]}').join(','),
    );
  }

  @override
  Future<List<Album>> fetchAlbums() async {
    final List<PlexMetadata> items =
        await _fetchSelectedSections(PlexMetadataType.album);
    return <Album>[
      for (final PlexMetadata item in items) PlexTrackMapper.toAlbum(item),
    ];
  }

  @override
  Future<List<Artist>> fetchArtists() async {
    final List<PlexMetadata> items =
        await _fetchSelectedSections(PlexMetadataType.artist);
    return <Artist>[
      for (final PlexMetadata item in items) PlexTrackMapper.toArtist(item),
    ];
  }

  /// Every item of [itemType] across the user's selected music sections, in
  /// selection order. An empty selection returns an empty list without
  /// touching the server: "nothing chosen yet" is an empty library, not an
  /// error.
  Future<List<PlexMetadata>> _fetchSelectedSections(
    PlexMetadataType itemType,
  ) async {
    final List<PlexMetadata> items = <PlexMetadata>[];
    for (final String sectionKey in session.selectedSectionKeys) {
      items.addAll(await _client.fetchSectionItems(
        baseUrl: session.baseUrl,
        token: session.token,
        sectionKey: sectionKey,
        itemType: itemType,
      ));
    }
    return items;
  }

  /// Confirms the token is still accepted and the server reachable, via
  /// `GET /identity`, so the player can surface a precise error before
  /// attempting to stream. Throws a `PlexException` on failure; the token
  /// never appears in it.
  @override
  Future<void> verifyReachable() async {
    await _client.fetchIdentity(baseUrl: session.baseUrl, token: session.token);
  }

  /// Resolves a `plex:<ratingKey>` track to its direct-play stream URL on
  /// demand: look up its first `Part` key (see [_resolvePart]) and mint
  /// `{baseUrl}{partKey}?X-Plex-Token=…` - the only moment the token is woven
  /// into a stream URL, which is handed to the audio engine and never persisted.
  /// Returns `null` when the item carries no playable part.
  @override
  Future<Uri?> resolvePlayableUri(Track track) async {
    final PlexPart? part = await _resolvePart(track);
    return part == null ? null : _mintStreamUrl(part.key);
  }

  /// The stream to play [track] from at the quality [quality] picks. A server
  /// that can't convert it plays the original.
  @override
  Future<AdaptiveStream?> resolveStream(
    Track track,
    StreamQualityService quality,
  ) async {
    final PlexPart? part = await _resolvePart(track);
    if (part == null) return null;
    final Uri original = _mintStreamUrl(part.key);
    return quality.open<int?>(
      server: 'plex:${session.machineIdentifier}',
      duration: track.duration,
      original: original,
      // The lookup said it already.
      probe: () async => part.size,
      measure: (void Function(int, int) onProgress) async {
        await _client.timeStream(original, onProgress);
        return part.size;
      },
      check: (int? size) => size,
      convert: (StreamPick _, int maxKbps) => _convertedUri(track, maxKbps),
    );
  }

  Future<Uri?> _convertedUri(Track track, int maxKbps) async {
    try {
      return await _client
          .openConversion(
            baseUrl: session.baseUrl,
            token: session.token,
            ratingKey: _ratingKey(track),
            maxKbps: maxKbps,
          )
          .timeout(StreamQualityService.answerTime);
    } on PlexException {
      return null;
    } on TimeoutException {
      return null;
    }
  }

  /// Resolves a `plex:<ratingKey>` track to its original file's *download* URL
  /// on demand - the bytes the offline cache stores. The mirror of
  /// [resolvePlayableUri]: the same `Part` lookup ([_resolvePart]), but mints
  /// a `download=1` Part URL ([PlexEndpoints.downloadUrl]) so PMS serves the
  /// original media (not a transcode) and doesn't count the fetch as a play. The
  /// token is woven into the query only now, at fetch time, handed to the
  /// downloader and never persisted. Returns `null` when the item carries no
  /// part; throws the same typed, token-free [PlexException] family the play
  /// path does.
  @override
  Future<Uri?> resolveDownloadUri(Track track) async {
    final PlexPart? part = await _resolvePart(track);
    return part == null ? null : _mintDownloadUrl(part.key);
  }

  /// The first playable `Part` of [track]'s `plex:<ratingKey>` item, via a
  /// `GET /library/metadata/{ratingKey}` lookup, or `null` when the item carries
  /// no part. Shared by the stream- and download-URL resolvers so both read the
  /// same Part the same way and surface the same typed failures.
  ///
  /// Throws a token-free `PlexException` when the lookup fails (item gone, token
  /// rejected, server unreachable) - and *only* `PlexException`: a track whose
  /// uri carries no ratingKey at all (a corrupt catalog row) fails as
  /// [PlexErrorKind.notFound] without issuing a junk request.
  Future<PlexPart?> _resolvePart(Track track) async {
    final String ratingKey = _ratingKey(track);
    if (ratingKey.trim().isEmpty) {
      // No ratingKey can name no item; `GET /library/metadata/` (no id) is a
      // junk request, so fail as the same typed "not available" a vanished
      // item gets - friendly in the player, never a raw HTTP error.
      throw PlexException.notFound();
    }
    final PlexMetadata item = await _client.fetchMetadata(
      baseUrl: session.baseUrl,
      token: session.token,
      ratingKey: ratingKey,
    );
    // Log the (non-secret) resolution before minting any tokenized URL, so a
    // track that resolves to no playable part is still diagnosable.
    PlaybackDiagnostics.resolved(
      source: sourceId,
      resolver: 'PlexMusicSource',
      itemId: ratingKey,
    );
    // A ratingKey is a small number that only means something on the server
    // that issued it. A plex: track left in the queue (or a playlist, or the
    // saved session) after switching servers names whatever that number is
    // here, often a movie, an episode or an album. Its part would play under
    // the song's title, so anything that says it is not a track is "not
    // available" instead. An item that names no type is taken as before.
    final String? type = item.type;
    if (type != null && type != 'track') throw PlexException.notFound();
    return item.firstPart;
  }

  /// Mints the tokenized direct-play URL for [partKey] - the only call site of
  /// [PlexEndpoints.streamUrl].
  ///
  /// A real Part key is always a server-absolute path (`/library/parts/…`); a
  /// relative one would splice into the base URL's authority (corrupting the
  /// port, or pointing at a different host), so it is refused - and a key the
  /// URL parser rejects outright is refused the same way - as the typed
  /// "response Linthra could not use", keeping the "only `PlexException`
  /// escapes" contract instead of handing the player an untyped failure.
  Uri _mintStreamUrl(String partKey) {
    if (!partKey.startsWith('/')) {
      throw PlexException.unsupportedResponse();
    }
    try {
      return PlexEndpoints.streamUrl(
        session.baseUrl,
        partKey: partKey,
        token: session.token,
      );
    } on FormatException {
      throw PlexException.unsupportedResponse();
    }
  }

  /// Mints the tokenized download URL for [partKey] - the only call site of
  /// [PlexEndpoints.downloadUrl]. Applies the same server-absolute-path guard as
  /// [_mintStreamUrl], so an unusable Part key fails as the typed "response
  /// Linthra could not use" rather than a corrupt URL or an untyped
  /// [FormatException].
  Uri _mintDownloadUrl(String partKey) {
    if (!partKey.startsWith('/')) {
      throw PlexException.unsupportedResponse();
    }
    try {
      return PlexEndpoints.downloadUrl(
        session.baseUrl,
        partKey: partKey,
        token: session.token,
      );
    } on FormatException {
      throw PlexException.unsupportedResponse();
    }
  }

  /// The Plex `ratingKey` behind [track]: the part after the `plex:` scheme,
  /// falling back to the track id for an unprefixed value.
  String _ratingKey(Track track) =>
      track.uri.startsWith(PlexTrackMapper.uriScheme)
          ? track.uri.substring(PlexTrackMapper.uriScheme.length)
          : track.id;
}
