import 'dart:async';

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
import '../../services/sync_traffic.dart';
import '../library_reading.dart';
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
  /// or a server error): a minute in all, for a connection that drops.
  static const List<Duration> defaultRetryDelays = <Duration>[
    Duration(seconds: 2),
    Duration(seconds: 5),
    Duration(seconds: 10),
    Duration(seconds: 15),
    Duration(seconds: 15),
    Duration(seconds: 15),
  ];

  /// How many of them a server gets that hasn't answered this walk once: it is
  /// most likely off, and the user is told soon.
  static const int unansweredRetries = 2;

  /// What the library is like now, as far as the server says.
  Future<LibraryMark?> libraryMark(SyncTraffic traffic) async {
    final (String? mark, _) =
        await traffic.send(() => _client.getLibraryMark(session));
    return mark == null ? null : LibraryMark(mark);
  }

  /// Walks the whole library for a sync, handing tracks to [onBatch] in runs of
  /// about [batchSize] (whole albums, so a batch can run over by one album), or
  /// fewer when they come in slowly.
  ///
  /// The walk itself is decided in the Rust core
  /// (native/linthra_core/src/subsonic/walk.rs, which says how each failure
  /// is handled): which album-list page or album to read next and how many at
  /// once, when to retry after each of [retryDelays], when an album that keeps
  /// failing is put to the server with a ping, when the list is read a second
  /// time, when a batch is due, and whether the walk saw everything. This
  /// makes each request it asks for, through [traffic], and hands back what
  /// came of it.
  ///
  /// A [SubsonicException] that ends the walk propagates unchanged, with
  /// everything read before it already delivered; any other error does at
  /// once.
  ///
  /// Each batch comes with how many albums are read, all in a row, and a walk
  /// given that as [from] leaves them out.
  ///
  /// The walk stops early (the account changed) when [onBatch] returns false or
  /// [traffic] isn't wanted any more; the result then reports
  /// [SubsonicCatalogWalk.stopped]. [albumPageSize] and [maxAlbumPages] are
  /// overridable only so tests can reach the cap cheaply.
  Future<SubsonicCatalogWalk> walkTracks({
    required Future<bool> Function(LibraryBatch batch) onBatch,
    required int batchSize,
    SyncTraffic? traffic,
    String? from,
    List<Duration> retryDelays = SubsonicMusicSource.defaultRetryDelays,
    int albumPageSize = SubsonicMusicSource.albumPageSize,
    int maxAlbumPages = SubsonicMusicSource.maxAlbumPages,
  }) async {
    await LinthraBridgeLoader.ensureReady();
    final SyncTraffic way = traffic ?? SyncTraffic();
    final rust.SubsonicWalk walk = rust.SubsonicWalk(
      pageSize: albumPageSize,
      maxPages: maxAlbumPages,
      batchSize: batchSize,
      retryMs: <int>[for (final Duration d in retryDelays) d.inMilliseconds],
      unansweredRetries: unansweredRetries,
      afterAlbums: int.tryParse(from ?? '') ?? 0,
    );
    final Stopwatch clock = Stopwatch()..start();
    // What came of the requests that are out, told to the walk one after the
    // other between two of its steps.
    final List<void Function()> answers = <void Function()>[];
    Completer<void> answered = Completer<void>();
    try {
      List<Track> batch = <Track>[];
      // The last failure of each album, and of the pages and pings ('').
      final Map<String, (SubsonicException, StackTrace)> failures =
          <String, (SubsonicException, StackTrace)>{};
      while (true) {
        if (!way.wanted) walk.stop();
        final rust.SubsonicWalkStep step = walk.next(
          alone: way.alone,
          nowMs: BigInt.from(clock.elapsedMilliseconds),
        );
        switch (step.action) {
          case rust.SubsonicWalkAction.fail:
            _rethrow(failures[step.albumId]);
          case rust.SubsonicWalkAction.done:
            return _summaryOf(step.summary!);
          case rust.SubsonicWalkAction.deliverBatch:
            final List<Track> ready = batch;
            batch = <Track>[];
            final int? albums = step.reachedAlbums;
            final LibraryBatch read = LibraryBatch(
              ready,
              position: albums == null ? null : '$albums',
              upTo: step.reachedSongs,
            );
            walk.batchDelivered(keepGoing: await onBatch(read));
          case rust.SubsonicWalkAction.wait:
            if (answers.isEmpty) {
              answered = Completer<void>();
              await answered.future;
            }
            final List<void Function()> came =
                List<void Function()>.of(answers);
            answers.clear();
            for (final void Function() tell in came) {
              tell();
            }
          case rust.SubsonicWalkAction.listPage:
          case rust.SubsonicWalkAction.readAlbum:
          case rust.SubsonicWalkAction.ping:
            unawaited(
              _request(step, way, walk, (List<Track> tracks) {
                batch.addAll(tracks);
              }).onError<SubsonicException>((error, stackTrace) {
                return () {
                  failures[step.albumId] = (error, stackTrace);
                  walk.failed(
                    albumId: step.albumId,
                    kind: _failureKind(error.kind),
                  );
                };
              }).onError<SyncCalledOff>((_, __) {
                return walk.stop;
              }).onError<Object>((error, stackTrace) {
                return () => Error.throwWithStackTrace(error, stackTrace);
              }).then((void Function() tell) {
                answers.add(tell);
                if (!answered.isCompleted) answered.complete();
              }),
            );
        }
      }
    } finally {
      walk.dispose();
    }
  }

  /// Makes the request [step] asks for. The answer tells [walk] what came of
  /// it, with an album's tracks going to [keep] first.
  Future<void Function()> _request(
    rust.SubsonicWalkStep step,
    SyncTraffic traffic,
    rust.SubsonicWalk walk,
    void Function(List<Track>) keep,
  ) async {
    switch (step.action) {
      case rust.SubsonicWalkAction.listPage:
        final (SubsonicAlbumPage page, int tookMs) = await traffic.send(
          () => _client.getAlbumListPage(
            session,
            size: step.size,
            offset: step.offset,
          ),
          waitMs: step.waitMs,
        );
        return () => walk.pageRead(
              albumIds: <String>[
                for (final SubsonicAlbumDto album in page.albums) album.id,
              ],
              entryCount: page.entryCount,
              tookMs: tookMs,
            );
      case rust.SubsonicWalkAction.readAlbum:
        final (List<SubsonicSongDto> songs, int tookMs) = await traffic.send(
          () => _client.getAlbumSongs(session, step.albumId),
          waitMs: step.waitMs,
        );
        return () {
          keep(<Track>[
            for (final SubsonicSongDto song in songs)
              SubsonicTrackMapper.toTrack(song),
          ]);
          walk.albumRead(
            albumId: step.albumId,
            songCount: songs.length,
            tookMs: tookMs,
          );
        };
      case rust.SubsonicWalkAction.ping:
        await traffic.send(
          () => _client.verifySession(session),
          waitMs: step.waitMs,
        );
        return walk.pinged;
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
    final Uri original = _streamUrl(track);
    return quality.open<SubsonicStreamProbe>(
      server: subsonicAccountFingerprint(session),
      duration: track.duration,
      original: original,
      probe: () => _client.probeStream(original),
      measure: (void Function(int, int) onProgress) =>
          _client.measureStream(original, onProgress),
      check: (SubsonicStreamProbe probe) {
        _checkStream(track, probe);
        return probe.totalBytes;
      },
      convert: (StreamPick pick, int maxKbps) async {
        final Uri converted = _streamUrl(track, maxKbps: maxKbps);
        final bool done = await quality.waitForConversion(
          pick,
          track.duration,
          () => _convertedBytes(converted),
        );
        return done ? converted : null;
      },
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
