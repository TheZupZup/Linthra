import '../../models/album.dart';
import '../../models/artist.dart';
import '../../models/subsonic_session.dart';
import '../../models/track.dart';
import '../../native/api/stream_quality.dart' show StreamPick;
import '../../native/api/subsonic.dart' as rust;
import '../../native/linthra_bridge.dart';
import '../../services/music_source.dart';
import '../../services/playback_diagnostics.dart';
import '../../services/stream_quality_service.dart';
import 'subsonic_account_fingerprint.dart';
import 'subsonic_api.dart';
import 'subsonic_auth.dart';
import 'subsonic_catalog_walk.dart';
import 'subsonic_client.dart';
import 'subsonic_endpoints.dart';
import 'subsonic_exception.dart';
import 'subsonic_reply.dart';
import 'subsonic_stream_source.dart';
import 'subsonic_track_mapper.dart';

/// A [MusicSource] backed by a signed-in Subsonic-compatible server (Navidrome,
/// etc.).
///
/// The Subsonic counterpart to `JellyfinMusicSource`: it implements the same
/// `MusicSource` contract, so the rest of the app treats a Subsonic library
/// identically to a Jellyfin or on-device one. Discovery (listing items) is
/// delegated to a [SubsonicClient] and mapping to [SubsonicTrackMapper], keeping
/// this class a thin orchestrator.
///
/// Like the other sources, it does not persist anything itself - the
/// `MusicLibraryRepository` syncs these results into the offline cache the UI
/// reads from. Streaming/casting/downloading are wired through the narrow
/// [SubsonicStreamSource] seam, which mints a credential-bearing URL only on
/// demand at play/download time so the salt+token never reach the catalog.
///
/// Subsonic has no single "all songs" endpoint, so [fetchTracks] walks every
/// album (`getAlbumList2` then `getAlbum`) and flattens the songs - the standard
/// ID3 enumeration. The library sync uses [walkTracks], the same walk handed
/// out in batches, so a large library never has to fit in memory at once.
class SubsonicMusicSource
    implements MusicSource, SubsonicStreamSource, AdaptiveStreamSource {
  const SubsonicMusicSource({
    required this.session,
    required SubsonicClient client,
  }) : _client = client;

  /// The session this source reads on behalf of (server URL, user, credential).
  final SubsonicSession session;

  final SubsonicClient _client;

  /// The stable source id under which Subsonic tracks are stored. A single id
  /// covers any Subsonic-compatible server (the [displayName] reflects the
  /// specific product, e.g. Navidrome).
  static const String sourceId = 'subsonic';

  @override
  String get id => sourceId;

  @override
  String get displayName {
    final String? type = session.serverType;
    if (type != null && type.isNotEmpty) {
      return type[0].toUpperCase() + type.substring(1);
    }
    return 'Subsonic';
  }

  @override
  Future<List<Track>> fetchTracks() async {
    final List<SubsonicAlbumDto> albums = await _client.getAlbums(session);
    final List<Track> tracks = <Track>[];
    for (final SubsonicAlbumDto album in albums) {
      final List<SubsonicSongDto> songs =
          await _client.getAlbumSongs(session, album.id);
      for (final SubsonicSongDto song in songs) {
        tracks.add(SubsonicTrackMapper.toTrack(song));
      }
    }
    return tracks;
  }

  /// How many albums one `getAlbumList2` page asks for (the Subsonic maximum).
  static const int albumPageSize = 500;

  /// Safety cap on album-list pages (100,000 albums), so a server that ignores
  /// `offset` can't keep a walk going forever. A walk that reaches it with a
  /// full last page reports [SubsonicCatalogWalk.truncated].
  static const int maxAlbumPages = 200;

  /// The waits between attempts when a request fails transiently (unreachable
  /// or a server error): two retries, then the failure stands.
  static const List<Duration> defaultRetryDelays = <Duration>[
    Duration(seconds: 2),
    Duration(seconds: 5),
  ];

  /// Walks the whole library for a sync, handing tracks to [onBatch] in runs of
  /// about [batchSize] (whole albums, so a batch can run over by one album).
  ///
  /// The walk itself is decided in the Rust core
  /// (native/linthra_core/src/subsonic/walk.rs, which says how each failure
  /// is handled): which album-list page or album to read next, when to retry
  /// after each of [retryDelays], when an album that keeps failing is put to
  /// the server with a ping, when the list is read a second time, when a
  /// batch is due, and whether the walk saw everything. This runs each
  /// request it asks for and hands back what came of it.
  ///
  /// A [SubsonicException] that ends the walk propagates unchanged, with every
  /// earlier batch already delivered; so does any other error, at once.
  ///
  /// [onBatch] returns false to stop the walk early (the account changed); the
  /// result then reports [SubsonicCatalogWalk.stopped]. [albumPageSize] and
  /// [maxAlbumPages] are overridable only so tests can reach the cap cheaply.
  Future<SubsonicCatalogWalk> walkTracks({
    required Future<bool> Function(List<Track> batch) onBatch,
    required int batchSize,
    List<Duration> retryDelays = SubsonicMusicSource.defaultRetryDelays,
    int albumPageSize = SubsonicMusicSource.albumPageSize,
    int maxAlbumPages = SubsonicMusicSource.maxAlbumPages,
  }) async {
    await LinthraBridgeLoader.ensureReady();
    final rust.SubsonicWalk walk = rust.SubsonicWalk(
      pageSize: albumPageSize,
      maxPages: maxAlbumPages,
      batchSize: batchSize,
      retryMs: <int>[for (final Duration d in retryDelays) d.inMilliseconds],
    );
    try {
      List<Track> batch = <Track>[];
      (SubsonicException, StackTrace)? last;
      (SubsonicException, StackTrace)? albumFailure;
      rust.SubsonicWalkStep step = walk.start();
      while (true) {
        switch (step.action) {
          case rust.SubsonicWalkAction.failWithLast:
            _rethrow(last);
          case rust.SubsonicWalkAction.failWithAlbum:
            _rethrow(albumFailure);
          case rust.SubsonicWalkAction.done:
            return _summaryOf(step.summary!);
          case rust.SubsonicWalkAction.deliverBatch:
            final bool keepGoing = await onBatch(batch);
            if (keepGoing) batch = <Track>[];
            step = walk.batchDelivered(keepGoing: keepGoing);
            continue;
          case rust.SubsonicWalkAction.listPage:
          case rust.SubsonicWalkAction.readAlbum:
          case rust.SubsonicWalkAction.ping:
            break;
        }
        final int? wait = step.waitMs;
        if (wait != null) {
          await Future<void>.delayed(Duration(milliseconds: wait));
        }
        try {
          step = await _request(step, batch, (failure) {
            albumFailure = failure;
          }, walk);
        } on SubsonicException catch (error, stackTrace) {
          last = (error, stackTrace);
          step = walk.failed(kind: _failureKind(error.kind));
        }
      }
    } finally {
      walk.dispose();
    }
  }

  /// Makes the request [step] asks for and tells [walk] what came of it,
  /// adding an album's tracks to [batch]. An album's failure also goes to
  /// [onAlbumFailure], for a walk that ends on it after a ping.
  Future<rust.SubsonicWalkStep> _request(
    rust.SubsonicWalkStep step,
    List<Track> batch,
    void Function((SubsonicException, StackTrace)) onAlbumFailure,
    rust.SubsonicWalk walk,
  ) async {
    switch (step.action) {
      case rust.SubsonicWalkAction.listPage:
        final SubsonicAlbumPage page = await _client.getAlbumListPage(
          session,
          size: step.size,
          offset: step.offset,
        );
        return walk.pageRead(
          albumIds: <String>[
            for (final SubsonicAlbumDto album in page.albums) album.id,
          ],
          entryCount: page.entryCount,
        );
      case rust.SubsonicWalkAction.readAlbum:
        final List<SubsonicSongDto> songs;
        try {
          songs = await _client.getAlbumSongs(session, step.albumId);
        } on SubsonicException catch (error, stackTrace) {
          onAlbumFailure((error, stackTrace));
          rethrow;
        }
        for (final SubsonicSongDto song in songs) {
          batch.add(SubsonicTrackMapper.toTrack(song));
        }
        return walk.albumRead(songCount: songs.length);
      case rust.SubsonicWalkAction.ping:
        await _client.verifySession(session);
        return walk.pinged();
      default:
        throw StateError('not a request: ${step.action}');
    }
  }

  /// Ends the walk with [failure], or with an unexpected error if the walk
  /// asked for one it was never given.
  static Never _rethrow((SubsonicException, StackTrace)? failure) {
    if (failure == null) {
      throw const SubsonicException('The library walk lost track of itself.');
    }
    Error.throwWithStackTrace(failure.$1, failure.$2);
  }

  static SubsonicCatalogWalk _summaryOf(rust.SubsonicWalkSummary s) =>
      SubsonicCatalogWalk(
        albumCount: s.albumCount,
        missingAlbumCount: s.missingAlbumCount,
        failedAlbumCount: s.failedAlbumCount,
        trackCount: s.trackCount,
        truncated: s.truncated,
        listingConfirmed: s.listingConfirmed,
        stopped: s.stopped,
        isComplete: s.isComplete,
        worthResuming: s.worthResuming,
      );

  static rust.SubsonicFailureKind _failureKind(SubsonicErrorKind kind) =>
      switch (kind) {
        SubsonicErrorKind.invalidUrl => rust.SubsonicFailureKind.invalidUrl,
        SubsonicErrorKind.notReachable => rust.SubsonicFailureKind.notReachable,
        SubsonicErrorKind.cleartextBlocked =>
          rust.SubsonicFailureKind.cleartextBlocked,
        SubsonicErrorKind.insecureConnection =>
          rust.SubsonicFailureKind.insecureConnection,
        SubsonicErrorKind.unauthorized => rust.SubsonicFailureKind.unauthorized,
        SubsonicErrorKind.notSubsonic => rust.SubsonicFailureKind.notSubsonic,
        SubsonicErrorKind.serverError => rust.SubsonicFailureKind.serverError,
        SubsonicErrorKind.streamUnavailable =>
          rust.SubsonicFailureKind.streamUnavailable,
        SubsonicErrorKind.unsupportedResponse =>
          rust.SubsonicFailureKind.unsupportedResponse,
        SubsonicErrorKind.unexpected => rust.SubsonicFailureKind.unexpected,
      };

  @override
  Future<List<Album>> fetchAlbums() async {
    final List<SubsonicAlbumDto> albums = await _client.getAlbums(session);
    return <Album>[
      for (final SubsonicAlbumDto album in albums)
        SubsonicTrackMapper.toAlbum(album),
    ];
  }

  @override
  Future<List<Artist>> fetchArtists() async {
    final List<SubsonicArtistDto> artists = await _client.getArtists(session);
    return <Artist>[
      for (final SubsonicArtistDto artist in artists)
        SubsonicTrackMapper.toArtist(artist),
    ];
  }

  @override
  Future<void> verifyReachable() => _client.verifySession(session);

  /// Mints the stream URL for [track] on demand, then probes it so a proxy page,
  /// a rejected credential, or a non-audio response becomes a precise error
  /// instead of an opaque engine failure. The credential is woven in here, at
  /// play time, never stored on the track.
  @override
  Future<Uri?> resolvePlayableUri(Track track) async {
    final Uri url = _streamUrl(track);
    _checkStream(track, await _client.probeStream(url));
    return url;
  }

  /// The stream to play [track] from at the quality [quality] picks.
  ///
  /// A song the server has to convert is only used once it is all converted:
  /// until then it has no length and can't be sought in, and a connection lost
  /// halfway would start it over. The next song is asked for while this one
  /// plays, so that wait is only ever heard on the first. A server that can't
  /// convert it, or takes too long, plays the original.
  @override
  Future<AdaptiveStream?> resolveStream(
    Track track,
    StreamQualityService quality,
  ) async {
    quality.useServer(subsonicAccountFingerprint(session));
    final Uri original = _streamUrl(track);
    SubsonicStreamProbe? probe;
    if (quality.weighsOriginal) {
      probe = await quality.measureIfNeeded(
            (void Function(int, int) onProgress) =>
                _client.measureStream(original, onProgress),
          ) ??
          await _client.probeStream(original);
      _checkStream(track, probe);
    }
    final StreamPick pick = quality.pick(
      originalBytes: probe?.totalBytes,
      duration: track.duration,
    );
    final int? maxKbps = pick.maxKbps;
    if (maxKbps != null) {
      final Uri converted = _streamUrl(track, maxKbps: maxKbps);
      if (await quality.waitForConversion(
        pick,
        track.duration,
        () => _convertedBytes(converted),
      )) {
        return AdaptiveStream(converted, stream: pick.stream);
      }
      quality.fellBack(
        pick,
        originalBytes: probe?.totalBytes,
        duration: track.duration,
      );
    }
    if (probe == null) {
      _checkStream(track, await _client.probeStream(original));
    }
    return AdaptiveStream(
      original,
      stream: pick.stream,
      provisional: maxKbps != null,
    );
  }

  /// How large the stream at [url] is once the server is done converting it,
  /// null until then, and 0 when it answers with anything but audio (the
  /// original then gets to say what is wrong, if anything is).
  Future<int?> _convertedBytes(Uri url) async {
    final SubsonicStreamProbe probe;
    try {
      probe = await _client.peekStream(url);
    } on SubsonicException {
      return 0;
    }
    final rust.SubsonicStreamVerdict verdict = rust.judgeSubsonicStream(
      status: probe.statusCode,
      contentType: probe.contentType,
    );
    return verdict.problem == null ? probe.totalBytes : 0;
  }

  Uri _streamUrl(Track track, {int? maxKbps}) => SubsonicEndpoints.stream(
        session.baseUrl,
        username: session.username,
        credentials: _credentials,
        songId: _songId(track),
        maxKbps: maxKbps,
      );

  void _checkStream(Track track, SubsonicStreamProbe probe) {
    PlaybackDiagnostics.resolved(
      source: 'subsonic',
      resolver: 'SubsonicPlayableUriResolver',
      itemId: _songId(track),
      statusCode: probe.statusCode,
      contentType: probe.contentType,
    );
    _ensurePlayableAudio(probe);
  }

  /// Mints the original-file download URL for [track] on demand. No probe: the
  /// downloader reads the response status itself, mirroring Jellyfin.
  @override
  Future<Uri?> resolveDownloadUri(Track track) async {
    return SubsonicEndpoints.download(
      session.baseUrl,
      username: session.username,
      credentials: _credentials,
      songId: _songId(track),
    );
  }

  /// Turns a stream [probe] into a typed [SubsonicException] when the response
  /// isn't playable audio, as the Rust core judges it
  /// (native/linthra_core/src/subsonic/verdict.rs): an HTML page (a proxy or
  /// login page is never audio), then auth, then a missing item, then server
  /// errors, then any other non-2xx, then a 2xx error document (a Subsonic
  /// server answers a stream it won't give with 200 and an error in JSON or
  /// XML: that's this track, the same answer as a 404).
  void _ensurePlayableAudio(SubsonicStreamProbe probe) {
    final rust.SubsonicStreamVerdict verdict = rust.judgeSubsonicStream(
      status: probe.statusCode,
      contentType: probe.contentType,
    );
    final rust.SubsonicProblem? problem = verdict.problem;
    if (problem != null) {
      throw subsonicExceptionFor(problem, verdict.problemStatus);
    }
  }

  SubsonicCredentials get _credentials => session.isLegacy
      ? SubsonicCredentials.legacy(session.password!)
      : SubsonicCredentials(salt: session.salt!, token: session.token!);

  /// The Subsonic song id behind [track]: the part after the `subsonic:` scheme,
  /// falling back to the track id for an unprefixed value.
  String _songId(Track track) =>
      track.uri.startsWith(SubsonicTrackMapper.uriScheme)
          ? track.uri.substring(SubsonicTrackMapper.uriScheme.length)
          : track.id;
}
