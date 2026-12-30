// Replays test/fixtures/catalog_operation_cases.txt: sequences of catalog
// reads and writes recorded from the drift repository the catalog had before
// it moved to the Rust core, each run on a fresh catalog. Every answer and
// the final contents of every source must come out the same, but for the order
// of the songs: drift moved a rewritten one to the end, and the catalog leaves
// it where it is (native/linthra_core/src/catalog/tests.rs).
//
// The recorded tracks carry odd text on purpose (a leading byte order mark,
// NUL, half a surrogate pair, SQL-looking titles), dates either side of the
// epoch in UTC and local time, durations with sub-millisecond parts, numbers
// at the 64-bit limits, and two sequences delete more than one chunk.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:linthra/core/models/album.dart';
import 'package:linthra/core/models/artist.dart';
import 'package:linthra/core/models/local_file_stamp.dart';
import 'package:linthra/core/models/replay_gain.dart';
import 'package:linthra/core/models/track.dart';
import 'package:linthra/data/database/catalog_database.dart';
import 'package:linthra/data/repositories/catalog_music_library_repository.dart';

const List<String> _sources = <String>[
  'local',
  'jellyfin',
  'plex',
  'subsonic',
  '',
  'É',
];

Track _track(Map<String, Object?> t) {
  final List<Object?>? added = t['serverAddedAt'] as List<Object?>?;
  final int? cueStart = t['cueStartUs'] as int?;
  final int? cueEnd = t['cueEndUs'] as int?;
  final String? artwork = t['artworkUri'] as String?;
  final double? gain = (t['replayGain'] as num?)?.toDouble();
  return Track(
    id: t['id']! as String,
    title: t['title']! as String,
    uri: t['uri']! as String,
    artistName: t['artistName'] as String?,
    albumName: t['albumName'] as String?,
    albumId: t['albumId'] as String?,
    albumArtistName: t['albumArtistName'] as String?,
    duration: Duration(microseconds: t['durationUs']! as int),
    trackNumber: t['trackNumber'] as int?,
    cueStart: cueStart == null ? null : Duration(microseconds: cueStart),
    cueEnd: cueEnd == null ? null : Duration(microseconds: cueEnd),
    cueSheetSizeBytes: t['cueSheetSizeBytes'] as int?,
    cueSheetModifiedAtMs: t['cueSheetModifiedAtMs'] as int?,
    discNumber: t['discNumber'] as int?,
    serverAddedAt: added == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(
            added[0]! as int,
            isUtc: added[1]! as bool,
          ),
    artworkUri: artwork == null ? null : Uri.parse(artwork),
    replayGain: gain == null ? ReplayGain.none : ReplayGain(trackGainDb: gain),
  );
}

LocalFileStamp? _stamp(Object? s) {
  if (s == null) return null;
  final List<Object?> pair = s as List<Object?>;
  return LocalFileStamp(
    sizeBytes: pair[0]! as int,
    modifiedAtMs: pair[1]! as int,
  );
}

Map<String, Object?> _encTrack(Track t) => <String, Object?>{
      'id': t.id,
      'title': t.title,
      'uri': t.uri,
      'artistName': t.artistName,
      'albumName': t.albumName,
      'albumId': t.albumId,
      'albumArtistName': t.albumArtistName,
      'durationUs': t.duration.inMicroseconds,
      'trackNumber': t.trackNumber,
      'cueStartUs': t.cueStart?.inMicroseconds,
      'cueEndUs': t.cueEnd?.inMicroseconds,
      'cueSheetSizeBytes': t.cueSheetSizeBytes,
      'cueSheetModifiedAtMs': t.cueSheetModifiedAtMs,
      // The disc and the ReplayGain are not compared: drift had no column for
      // them and read them back as none. The catalog keeps them now (covered
      // in catalog_music_library_repository_test.dart).
      'serverAddedAt': t.serverAddedAt == null
          ? null
          : <Object>[
              t.serverAddedAt!.millisecondsSinceEpoch,
              t.serverAddedAt!.isUtc,
            ],
      'artworkUri': t.artworkUri?.toString(),
    };

List<Object?> _encStamped(StampedTrack s) => <Object?>[
      _encTrack(s.track),
      s.stamp == null ? null : <int>[s.stamp!.sizeBytes, s.stamp!.modifiedAtMs],
    ];

List<Track> _tracks(Object? list) => <Track>[
      for (final Object? t in list! as List<Object?>)
        _track(t! as Map<String, Object?>),
    ];

Future<Object?> _apply(
  CatalogMusicLibraryRepository repo,
  Map<String, Object?> step,
) async {
  final String? source = step['source'] as String?;
  switch (step['op']) {
    case 'upsertCatalog':
    case 'beginCatalogReplacement':
      await repo.upsertCatalog(
        sourceId: source!,
        tracks: _tracks(step['tracks']),
        albums: const <Album>[],
        artists: const <Artist>[],
      );
      return null;
    case 'upsertStampedCatalog':
      await repo.upsertStampedCatalog(
        sourceId: source!,
        tracks: <StampedTrack>[
          for (final Object? pair in step['tracks']! as List<Object?>)
            if (pair case [final Object? track, final Object? stamp])
              StampedTrack(
                track: _track(track! as Map<String, Object?>),
                stamp: _stamp(stamp),
              ),
        ],
      );
      return null;
    case 'upsertTracks':
    case 'appendToCatalog':
      await repo.upsertTracks(
          sourceId: source!, tracks: _tracks(step['tracks']));
      return null;
    case 'removeTracksNotIn':
      return repo.removeTracksNotIn(
        sourceId: source!,
        keepUris: <String>{
          for (final Object? u in step['keep']! as List<Object?>) u! as String,
        },
      );
    case 'removeTracks':
      await repo.removeTracks(<String>[
        for (final Object? u in step['uris']! as List<Object?>) u! as String,
      ]);
      return null;
    case 'countTracks':
      return repo.countTracks(sourceId: source);
    case 'getAllTracks':
      return (await repo.getAllTracks()).map(_encTrack).toList();
    case 'getTracksForSource':
      return (await repo.getTracksForSource(source!)).map(_encTrack).toList();
    case 'getStampedTracksForSource':
      return (await repo.getStampedTracksForSource(source!))
          .map(_encStamped)
          .toList();
    case 'getStampedTracksForSource*':
      return <Object?>[
        for (final String s in _sources)
          ...(await repo.getStampedTracksForSource(s)).map(_encStamped),
      ];
    case 'getTrackByUri':
      final Track? t = await repo.getTrackByUri(step['uri']! as String);
      return t == null ? null : _encTrack(t);
  }
  throw StateError('unknown op ${step['op']}');
}

const Set<String> _notInDrift = <String>{'discNumber', 'replayGain'};

/// [recorded] without the fields drift had no column for (always null, see
/// [_encTrack]).
Object? _asCompared(Object? recorded) => switch (recorded) {
      Map<String, Object?>() => <String, Object?>{
          for (final MapEntry<String, Object?> e in recorded.entries)
            if (!_notInDrift.contains(e.key)) e.key: _asCompared(e.value),
        },
      List<Object?>() => recorded.map(_asCompared).toList(),
      _ => recorded,
    };

/// The songs of [answer], or their uris, in the order of those.
Object? _byUri(Object? answer) {
  if (answer is! List<Object?>) return answer;
  String uriOf(Object? song) => switch (song) {
        [final Map<String, Object?> track, _] => track['uri']! as String,
        final Map<String, Object?> track => track['uri']! as String,
        final String uri => uri,
        _ => throw StateError('not a song: $song'),
      };
  return List<Object?>.of(answer)
    ..sort((Object? a, Object? b) => uriOf(a).compareTo(uriOf(b)));
}

void main() {
  final List<String> lines = File('test/fixtures/catalog_operation_cases.txt')
      .readAsLinesSync()
      .where((String l) => l.isNotEmpty)
      .toList();

  test('the fixture holds every recorded sequence', () {
    expect(lines, hasLength(60));
  });

  for (int i = 0; i < lines.length; i++) {
    test('sequence $i answers as drift did', () async {
      final CatalogDatabase db = CatalogDatabase.memory();
      final CatalogMusicLibraryRepository repo =
          CatalogMusicLibraryRepository(db);
      final List<Object?> steps = jsonDecode(lines[i]) as List<Object?>;
      for (int s = 0; s < steps.length; s++) {
        final Map<String, Object?> step = steps[s]! as Map<String, Object?>;
        final Map<String, Object?> expected =
            step['result']! as Map<String, Object?>;
        expect(expected.containsKey('error'), isFalse);
        expect(
          _byUri(await _apply(repo, step)),
          _byUri(_asCompared(expected['ok'])),
          reason: 'step $s: ${step['op']}',
        );
      }
      await db.close();
    });
  }
}
