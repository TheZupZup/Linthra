// Scripted Subsonic libraries for test/fixtures/subsonic_walk_cases.txt: each
// seed is a library (albums on pages, duplicates across pages, a listing that
// shifts while the walk runs, entries too broken to map) and a server that
// fails requests with every error kind, plus a sync that may stop mid-walk.
// [runWalkScenario] walks one and returns everything the walk did: each
// request in order, each batch, and how it ended.
import 'dart:math';

import 'package:linthra/core/models/subsonic_session.dart';
import 'package:linthra/core/models/track.dart';
import 'package:linthra/core/services/sync_traffic.dart';
import 'package:linthra/core/sources/library_reading.dart';
import 'package:linthra/core/sources/subsonic/subsonic_api.dart';
import 'package:linthra/core/sources/subsonic/subsonic_catalog_walk.dart';
import 'package:linthra/core/sources/subsonic/subsonic_client.dart';
import 'package:linthra/core/sources/subsonic/subsonic_exception.dart';
import 'package:linthra/core/sources/subsonic/subsonic_music_source.dart';

const SubsonicSession _session = SubsonicSession(
  baseUrl: 'https://music.example.com',
  username: 'alice',
  salt: 's',
  token: 't',
);

/// One request at a time, as while a song streams: how many go out together
/// otherwise depends on how long each takes.
class _OneAtATime extends SyncTraffic {
  @override
  bool get alone => true;
}

class _ScriptedServer implements SubsonicClient {
  _ScriptedServer(int seed) : _rng = Random(seed) {
    final int albums = _rng.nextInt(24);
    _first = <String>[for (int i = 0; i < albums; i++) 'al-$i'];
    // An album listed twice, on two pages.
    if (albums > 2 && _rng.nextInt(3) == 0) {
      _first.insert(_rng.nextInt(_first.length), _first[_rng.nextInt(albums)]);
    }
    // The listing the server gives once the walk is under way: an album
    // removed (the rest shift up a place), or a new one added.
    _second = List<String>.of(_first);
    switch (_rng.nextInt(4)) {
      case 0 when _second.isNotEmpty:
        _second.removeAt(_rng.nextInt(_second.length));
      case 1:
        _second.insert(_rng.nextInt(_second.length + 1), 'al-new');
      default:
        break;
    }
    _shiftAfter = _rng.nextInt(albums + 2);
    _failRate = <double>[0, 0.05, 0.2, 0.5][_rng.nextInt(4)];
    _brokenEntries = _rng.nextInt(4) == 0;
  }

  final Random _rng;
  late final List<String> _first;
  late final List<String> _second;
  late final int _shiftAfter;
  late final double _failRate;
  late final bool _brokenEntries;
  int _albumReads = 0;
  int _call = 0;
  final List<String> trace = <String>[];

  static const List<SubsonicErrorKind> _kinds = <SubsonicErrorKind>[
    SubsonicErrorKind.notReachable,
    SubsonicErrorKind.notReachable,
    SubsonicErrorKind.serverError,
    SubsonicErrorKind.serverError,
    SubsonicErrorKind.streamUnavailable,
    SubsonicErrorKind.notSubsonic,
    SubsonicErrorKind.unsupportedResponse,
    SubsonicErrorKind.unexpected,
    SubsonicErrorKind.unauthorized,
    SubsonicErrorKind.insecureConnection,
    SubsonicErrorKind.cleartextBlocked,
    SubsonicErrorKind.invalidUrl,
  ];

  /// Fails this call, or not, by the script.
  void _maybeFail() {
    final int call = _call++;
    if (_rng.nextDouble() >= _failRate) return;
    if (_rng.nextInt(40) == 0) {
      trace.add('  -> StateError #$call');
      throw StateError('#$call');
    }
    final SubsonicErrorKind kind = _kinds[_rng.nextInt(_kinds.length)];
    trace.add('  -> ${kind.name} #$call');
    throw SubsonicException('#$call', kind: kind);
  }

  @override
  Future<SubsonicAlbumPage> getAlbumListPage(
    SubsonicSession session, {
    required int size,
    required int offset,
  }) async {
    trace.add('list $offset+$size');
    _maybeFail();
    final List<String> listing = _albumReads >= _shiftAfter ? _second : _first;
    final int start = offset.clamp(0, listing.length);
    final int end = (offset + size).clamp(start, listing.length);
    final List<String> ids = listing.sublist(start, end);
    // An entry too broken to map still counts towards the page.
    final bool broken = _brokenEntries && ids.isNotEmpty && _rng.nextBool();
    return SubsonicAlbumPage(
      albums: <SubsonicAlbumDto>[
        for (final String id in broken ? ids.skip(1) : ids)
          SubsonicAlbumDto(id: id, name: id),
      ],
      entryCount: ids.length,
    );
  }

  @override
  Future<List<SubsonicSongDto>> getAlbumSongs(
    SubsonicSession session,
    String albumId,
  ) async {
    trace.add('album $albumId');
    _maybeFail();
    _albumReads++;
    final int songs = albumId.hashCode % 4;
    return <SubsonicSongDto>[
      for (int i = 0; i < songs; i++)
        SubsonicSongDto(id: '$albumId-$i', title: '$albumId $i'),
    ];
  }

  @override
  Future<void> verifySession(SubsonicSession session) async {
    trace.add('ping');
    _maybeFail();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnsupportedError('not scripted');
}

/// Walks scenario [seed] and returns what happened, as JSON-ready values.
Future<Map<String, Object?>> runWalkScenario(int seed) async {
  final Random config = Random(seed * 7919 + 1);
  final _ScriptedServer server = _ScriptedServer(seed);
  final int batchSize = 1 + config.nextInt(8);
  final int pageSize = 2 + config.nextInt(5);
  // Mostly room for the whole library; sometimes a cap it runs into.
  final int maxPages = config.nextInt(4) == 0 ? config.nextInt(4) : 20;
  final List<Duration> delays = <Duration>[
    for (int i = config.nextInt(3); i > 0; i--) Duration.zero,
  ];
  final int stopAtBatch = config.nextInt(3) == 0 ? config.nextInt(4) : -1;
  int batches = 0;
  final SubsonicMusicSource source =
      SubsonicMusicSource(session: _session, client: server);
  Object? outcome;
  try {
    final SubsonicCatalogWalk walk = await source.walkTracks(
      traffic: _OneAtATime(),
      batchSize: batchSize,
      retryDelays: delays,
      albumPageSize: pageSize,
      maxAlbumPages: maxPages,
      onBatch: (LibraryBatch batch) async {
        final bool keepGoing = batches++ != stopAtBatch;
        server.trace.add(
          'batch ${batch.tracks.map((Track t) => t.id).join(',')}'
          '${keepGoing ? '' : ' (stop)'}',
        );
        return keepGoing;
      },
    );
    outcome = <String, Object?>{
      'albums': walk.albumCount,
      'missing': walk.missingAlbumCount,
      'failed': walk.failedAlbumCount,
      'tracks': walk.trackCount,
      'truncated': walk.truncated,
      'confirmed': walk.listingConfirmed,
      'stopped': walk.stopped,
      'complete': walk.isComplete,
      'resume': walk.worthResuming,
    };
  } on SubsonicException catch (e) {
    outcome = <String, Object?>{'threw': '${e.kind.name} ${e.message}'};
  } on StateError catch (e) {
    outcome = <String, Object?>{'threw': 'StateError ${e.message}'};
  }
  return <String, Object?>{
    'seed': seed,
    'config': <Object?>[batchSize, pageSize, maxPages, delays.length],
    'trace': server.trace,
    'outcome': outcome,
  };
}
