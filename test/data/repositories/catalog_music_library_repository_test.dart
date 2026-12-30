import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:linthra/core/catalog/library_grouping.dart';
import 'package:linthra/core/models/album.dart';
import 'package:linthra/core/models/artist.dart';
import 'package:linthra/core/models/replay_gain.dart';
import 'package:linthra/core/models/track.dart';
import 'package:linthra/data/database/catalog_database.dart';
import 'package:linthra/data/repositories/catalog_music_library_repository.dart';

Track _track(String id, {int durationMs = 0, String? artworkUri}) => Track(
      id: id,
      title: 'Track $id',
      uri: 'file:///$id.flac',
      artistName: 'Artist $id',
      albumName: 'Album $id',
      duration: Duration(milliseconds: durationMs),
      trackNumber: 1,
      artworkUri: artworkUri == null ? null : Uri.parse(artworkUri),
    );

/// A track with an explicit provider-namespaced [uri] but a caller-chosen bare
/// [id], so a test can give two providers the *same* server-side id.
Track _providerTrack(
  String uri, {
  required String id,
  int durationMs = 0,
  String? artworkUri,
}) =>
    Track(
      id: id,
      title: 'Track $uri',
      uri: uri,
      artistName: 'Artist $id',
      albumName: 'Album $id',
      duration: Duration(milliseconds: durationMs),
      trackNumber: 1,
      artworkUri: artworkUri == null ? null : Uri.parse(artworkUri),
    );

void main() {
  group('CatalogMusicLibraryRepository', () {
    late CatalogDatabase db;
    late CatalogMusicLibraryRepository repository;

    setUp(() {
      db = CatalogDatabase.memory();
      repository = CatalogMusicLibraryRepository(db);
    });

    tearDown(() async {
      await db.close();
    });

    test('starts empty', () async {
      expect(await repository.getAllTracks(), isEmpty);
      expect(await repository.getAllAlbums(), isEmpty);
      expect(await repository.getAllArtists(), isEmpty);
    });

    test('upsertCatalog persists tracks that getAllTracks returns', () async {
      await repository.upsertCatalog(
        sourceId: 'local',
        tracks: <Track>[_track('a'), _track('b')],
        albums: const <Album>[],
        artists: const <Artist>[],
      );

      final List<Track> all = await repository.getAllTracks();
      expect(all, hasLength(2));
      expect(all.map((Track t) => t.id), containsAll(<String>['a', 'b']));
    });

    test('round-trips duration and artwork through the mappers', () async {
      await repository.upsertCatalog(
        sourceId: 'local',
        tracks: <Track>[
          _track('a', durationMs: 187000, artworkUri: 'file:///art/a.jpg'),
        ],
        albums: const <Album>[],
        artists: const <Artist>[],
      );

      final Track? track = await repository.getTrackByUri('file:///a.flac');
      expect(track, isNotNull);
      expect(track!.duration, const Duration(milliseconds: 187000));
      expect(track.artworkUri, Uri.parse('file:///art/a.jpg'));
      expect(track.artistName, 'Artist a');
      expect(track.albumName, 'Album a');
      expect(track.trackNumber, 1);
    });

    test('a song keeps its ReplayGain, and gets one it did not have', () async {
      const ReplayGain gain = ReplayGain(trackGainDb: -7.03, trackPeak: 0.98);
      Future<void> write(ReplayGain gain) => repository.upsertTracks(
            sourceId: 'subsonic',
            tracks: <Track>[
              Track(
                id: '1',
                title: 'Loud',
                uri: 'subsonic:1',
                replayGain: gain,
              ),
            ],
          );
      // As synced before gains were read, then by the next sync.
      await write(ReplayGain.none);
      expect((await repository.getTrackByUri('subsonic:1'))!.replayGain,
          ReplayGain.none);
      await write(gain);
      expect((await repository.getTrackByUri('subsonic:1'))!.replayGain, gain);
    });

    test('a multi-disc album keeps its discs through the catalog (#85)',
        () async {
      Track song(String uri, int disc, int number) => Track(
            id: uri,
            title: 'Disc $disc, track $number',
            uri: uri,
            albumName: 'Double',
            albumId: 'local:album:double',
            trackNumber: number,
            discNumber: disc,
          );
      await repository.upsertCatalog(
        sourceId: 'local',
        tracks: <Track>[
          song('content://d/2-1', 2, 1),
          song('content://d/1-2', 1, 2),
          song('content://d/2-2', 2, 2),
          song('content://d/1-1', 1, 1),
          const Track(id: 'single', title: 'No disc', uri: 'content://d/s'),
        ],
        albums: const <Album>[],
        artists: const <Artist>[],
      );

      final List<Track> all = await repository.getAllTracks();
      expect(
        (await repository.getTrackByUri('content://d/2-1'))!.discNumber,
        2,
      );
      expect((await repository.getTrackByUri('content://d/s'))!.discNumber,
          isNull);
      // Album order reads the disc first, so the discs no longer interleave.
      expect(
        tracksForAlbum(all,
                albumIdForTrack(all.firstWhere((Track t) => t.albumId != null)))
            .map((Track t) => t.title)
            .toList(),
        <String>[
          'Disc 1, track 1',
          'Disc 1, track 2',
          'Disc 2, track 1',
          'Disc 2, track 2',
        ],
      );
    });

    test('getTrackByUri returns null when absent', () async {
      await repository.upsertCatalog(
        sourceId: 'local',
        tracks: <Track>[_track('a')],
        albums: const <Album>[],
        artists: const <Artist>[],
      );

      expect(await repository.getTrackByUri('file:///missing.flac'), isNull);
    });

    test('second upsert for a source replaces its tracks', () async {
      await repository.upsertCatalog(
        sourceId: 'local',
        tracks: <Track>[_track('old')],
        albums: const <Album>[],
        artists: const <Artist>[],
      );
      await repository.upsertCatalog(
        sourceId: 'local',
        tracks: <Track>[_track('new')],
        albums: const <Album>[],
        artists: const <Artist>[],
      );

      final List<Track> all = await repository.getAllTracks();
      expect(all.map((Track t) => t.id), <String>['new']);
      expect(await repository.getTrackByUri('file:///old.flac'), isNull);
    });

    test('upserting another source leaves existing tracks intact', () async {
      await repository.upsertCatalog(
        sourceId: 'local',
        tracks: <Track>[_track('local-1')],
        albums: const <Album>[],
        artists: const <Artist>[],
      );
      await repository.upsertCatalog(
        sourceId: 'jellyfin',
        tracks: <Track>[_track('jellyfin-1')],
        albums: const <Album>[],
        artists: const <Artist>[],
      );

      final List<Track> all = await repository.getAllTracks();
      expect(all, hasLength(2));
      expect(
        all.map((Track t) => t.id),
        containsAll(<String>['local-1', 'jellyfin-1']),
      );
    });

    test(
        'upsertCatalog with a duplicate track id collapses to one row '
        '(idempotent, last wins) instead of failing the sync', () async {
      // A duplicate stable id within one sync (e.g. a Subsonic album fetched
      // twice across shifting pagination) must not raise a UNIQUE-constraint
      // error and roll back the whole catalog.
      await repository.upsertCatalog(
        sourceId: 'subsonic',
        tracks: <Track>[
          _track('dup', durationMs: 1000),
          _track('other'),
          _track('dup', durationMs: 2000),
        ],
        albums: const <Album>[],
        artists: const <Artist>[],
      );

      final List<Track> all = await repository.getAllTracks();
      expect(all, hasLength(2));
      expect(all.map((Track t) => t.id), containsAll(<String>['dup', 'other']));
      final Track? dup = await repository.getTrackByUri('file:///dup.flac');
      expect(dup, isNotNull);
      expect(dup!.duration, const Duration(milliseconds: 2000));
    });

    test('batches tolerate a duplicate id across them', () async {
      // A sync writes in batches; the same id can appear in two of them. The
      // second must not fail on a UNIQUE constraint.
      await repository.upsertTracks(
        sourceId: 'plex',
        tracks: <Track>[_track('a'), _track('shared', durationMs: 1000)],
      );
      await repository.upsertTracks(
        sourceId: 'plex',
        tracks: <Track>[_track('b'), _track('shared', durationMs: 2000)],
      );

      final List<Track> all = await repository.getAllTracks();
      expect(all, hasLength(3));
      expect(
        all.map((Track t) => t.id),
        containsAll(<String>['a', 'b', 'shared']),
      );
      final Track? shared =
          await repository.getTrackByUri('file:///shared.flac');
      expect(shared, isNotNull);
      expect(shared!.duration, const Duration(milliseconds: 2000));
    });

    test(
        'a Jellyfin and a Plex track that share a server-side id both survive '
        'a sync (no cross-provider overwrite)', () async {
      // The bug this fixes: the catalog was keyed by the bare server-side id, so
      // `insertOrReplace` let the second provider's row clobber the first.
      await repository.upsertCatalog(
        sourceId: 'jellyfin',
        tracks: <Track>[
          _providerTrack('jellyfin:101', id: '101', durationMs: 1000),
        ],
        albums: const <Album>[],
        artists: const <Artist>[],
      );
      await repository.upsertCatalog(
        sourceId: 'plex',
        tracks: <Track>[
          _providerTrack('plex:101', id: '101', durationMs: 2000),
        ],
        albums: const <Album>[],
        artists: const <Artist>[],
      );

      final List<Track> all = await repository.getAllTracks();
      expect(all, hasLength(2));
      expect(
        all.map((Track t) => t.uri),
        containsAll(<String>['jellyfin:101', 'plex:101']),
      );
      // Each copy keeps its own metadata - neither overwrote the other.
      expect((await repository.getTrackByUri('jellyfin:101'))!.duration,
          const Duration(milliseconds: 1000));
      expect((await repository.getTrackByUri('plex:101'))!.duration,
          const Duration(milliseconds: 2000));
    });

    test(
        'a Jellyfin and a Navidrome/Subsonic track that share a server-side id '
        'both survive a sync', () async {
      await repository.upsertCatalog(
        sourceId: 'jellyfin',
        tracks: <Track>[_providerTrack('jellyfin:101', id: '101')],
        albums: const <Album>[],
        artists: const <Artist>[],
      );
      await repository.upsertCatalog(
        sourceId: 'subsonic',
        tracks: <Track>[_providerTrack('subsonic:101', id: '101')],
        albums: const <Album>[],
        artists: const <Artist>[],
      );

      final List<Track> all = await repository.getAllTracks();
      expect(all, hasLength(2));
      expect(
        all.map((Track t) => t.uri),
        containsAll(<String>['jellyfin:101', 'subsonic:101']),
      );
    });

    test('removeTracks deletes by uri, sparing another provider\'s same id',
        () async {
      await repository.upsertCatalog(
        sourceId: 'jellyfin',
        tracks: <Track>[_providerTrack('jellyfin:101', id: '101')],
        albums: const <Album>[],
        artists: const <Artist>[],
      );
      await repository.upsertCatalog(
        sourceId: 'subsonic',
        tracks: <Track>[_providerTrack('subsonic:101', id: '101')],
        albums: const <Album>[],
        artists: const <Artist>[],
      );

      await repository.removeTracks(<String>['jellyfin:101']);

      final List<Track> all = await repository.getAllTracks();
      expect(all.map((Track t) => t.uri), <String>['subsonic:101']);
    });

    test('reads back the tracks stored for one source', () async {
      // What the local library needs to keep an offline folder's music when
      // the folders that *are* readable get refreshed.
      await repository.upsertCatalog(
        sourceId: 'local',
        tracks: <Track>[_track('1'), _track('2')],
        albums: const <Album>[],
        artists: const <Artist>[],
      );
      await repository.upsertCatalog(
        sourceId: 'jellyfin',
        tracks: <Track>[_providerTrack('jellyfin:9', id: '9')],
        albums: const <Album>[],
        artists: const <Artist>[],
      );

      final List<Track> local = await repository.getTracksForSource('local');

      expect(local.map((Track t) => t.uri), hasLength(2));
      expect(
        local.map((Track t) => t.uri),
        isNot(contains('jellyfin:9')),
      );
    });

    test('a source with nothing stored reads as empty', () async {
      expect(await repository.getTracksForSource('local'), isEmpty);
    });

    group('reconciling writes (#680)', () {
      Future<Set<String>> urisOf(String sourceId) async => <String>{
            for (final Track t in await repository.getTracksForSource(sourceId))
              t.uri,
          };

      test('upsertTracks inserts and updates by uri, and never deletes',
          () async {
        await repository.upsertTracks(
          sourceId: 'subsonic',
          tracks: <Track>[
            _providerTrack('subsonic:1', id: '1'),
            _providerTrack('subsonic:2', id: '2'),
          ],
        );
        await repository.upsertTracks(
          sourceId: 'subsonic',
          tracks: <Track>[
            _providerTrack('subsonic:2', id: '2', durationMs: 5000),
            _providerTrack('subsonic:3', id: '3'),
          ],
        );

        expect(await urisOf('subsonic'),
            <String>{'subsonic:1', 'subsonic:2', 'subsonic:3'});
        final Track? updated = await repository.getTrackByUri('subsonic:2');
        expect(updated!.duration, const Duration(milliseconds: 5000));
      });

      test('removeTracksNotIn prunes only unseen rows of that source',
          () async {
        await repository.upsertTracks(
          sourceId: 'subsonic',
          tracks: <Track>[
            _providerTrack('subsonic:1', id: '1'),
            _providerTrack('subsonic:2', id: '2'),
            _providerTrack('subsonic:3', id: '3'),
          ],
        );
        await repository.upsertTracks(
          sourceId: 'jellyfin',
          tracks: <Track>[_providerTrack('jellyfin:1', id: '1')],
        );

        final List<String> removed = await repository.removeTracksNotIn(
          sourceId: 'subsonic',
          keepUris: <String>{'subsonic:1', 'subsonic:3'},
        );

        expect(removed, <String>['subsonic:2']);
        expect(await urisOf('subsonic'), <String>{'subsonic:1', 'subsonic:3'});
        expect(await urisOf('jellyfin'), <String>{'jellyfin:1'});
      });

      test('removeTracksNotIn handles more stale rows than one delete chunk',
          () async {
        // Well past SQLite's bound-parameter limit for a single IN (...).
        final List<Track> tracks = <Track>[
          for (int i = 0; i < 2500; i++)
            _providerTrack('subsonic:$i', id: '$i'),
        ];
        await repository.upsertTracks(sourceId: 'subsonic', tracks: tracks);

        final List<String> removed = await repository.removeTracksNotIn(
          sourceId: 'subsonic',
          keepUris: <String>{'subsonic:7'},
        );

        expect(removed, hasLength(2499));
        expect(await urisOf('subsonic'), <String>{'subsonic:7'});
      });

      test('countTracks counts every row, or one source, without loading them',
          () async {
        expect(await repository.countTracks(), 0);
        await repository.upsertTracks(
          sourceId: 'subsonic',
          tracks: <Track>[
            _providerTrack('subsonic:1', id: '1'),
            _providerTrack('subsonic:2', id: '2'),
          ],
        );
        await repository.upsertTracks(
          sourceId: 'local',
          tracks: <Track>[_track('a')],
        );

        expect(await repository.countTracks(), 3);
        expect(await repository.countTracks(sourceId: 'subsonic'), 2);
        expect(await repository.countTracks(sourceId: 'plex'), 0);
      });
    });
  });

  group('CatalogDatabase v1 -> v2 migration (tracks re-keyed id -> uri)', () {
    late Directory tempDir;
    late File dbFile;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('linthra_migration_test');
      dbFile = File('${tempDir.path}/linthra.sqlite');
    });

    tearDown(() async {
      if (await tempDir.exists()) await tempDir.delete(recursive: true);
    });

    /// Builds the v1-shaped `tracks` table (primary key on the bare `id`) on
    /// [dbFile], seeds it with [rows], and stamps `user_version = 1` so the next
    /// open of [CatalogDatabase] runs the real upgrade.
    Future<void> seedV1(List<Map<String, Object?>> rows) async {
      String literal(Object? v) => switch (v) {
            null => 'NULL',
            final String text => "'${text.replaceAll("'", "''")}'",
            _ => '$v',
          };
      final CatalogDatabase setup = CatalogDatabase.file(dbFile.path);
      await setup.run(
        (s) => s.executeForTesting(
          sql: 'DROP TABLE tracks;'
              'CREATE TABLE tracks ('
              'id TEXT NOT NULL, source_id TEXT NOT NULL, title TEXT NOT NULL, '
              'uri TEXT NOT NULL, artist_name TEXT, album_name TEXT, '
              'duration_ms INTEGER NOT NULL DEFAULT 0, track_number INTEGER, '
              'artwork_uri TEXT, PRIMARY KEY (id));'
              '${rows.map((Map<String, Object?> r) => 'INSERT INTO tracks '
                  '(id, source_id, title, uri, artist_name, album_name, '
                  'duration_ms, track_number, artwork_uri) VALUES (${<Object?>[
                    r['id'],
                    r['source_id'],
                    r['title'],
                    r['uri'],
                    r['artist_name'],
                    r['album_name'],
                    r['duration_ms'],
                    r['track_number'],
                    r['artwork_uri'],
                  ].map(literal).join(', ')});').join()}'
              'PRAGMA user_version = 1;',
        ),
      );
      await setup.close();
    }

    test('preserves every existing row, re-keyed on uri', () async {
      await seedV1(<Map<String, Object?>>[
        <String, Object?>{
          'id': '101',
          'source_id': 'jellyfin',
          'title': 'J Song',
          'uri': 'jellyfin:101',
          'artist_name': 'Adele',
          'album_name': '25',
          'duration_ms': 187000,
          'track_number': 3,
          'artwork_uri': 'https://art/1.jpg',
        },
        <String, Object?>{
          'id': '7',
          'source_id': 'local',
          'title': 'L Song',
          'uri': 'file:///7.flac',
          'artist_name': null,
          'album_name': null,
          'duration_ms': 0,
          'track_number': null,
          'artwork_uri': null,
        },
      ]);

      // Opening a user_version-1 file runs the upgrade.
      final CatalogDatabase db = CatalogDatabase.file(dbFile.path);
      addTearDown(db.close);
      final repository = CatalogMusicLibraryRepository(db);

      final List<Track> all = await repository.getAllTracks();
      expect(all, hasLength(2));

      final Track? j = await repository.getTrackByUri('jellyfin:101');
      expect(j, isNotNull);
      expect(j!.id, '101');
      expect(j.title, 'J Song');
      expect(j.duration, const Duration(milliseconds: 187000));
      expect(j.trackNumber, 3);
      expect(j.artworkUri, Uri.parse('https://art/1.jpg'));

      final Track? local = await repository.getTrackByUri('file:///7.flac');
      expect(local, isNotNull);
      expect(local!.title, 'L Song');
      expect(local.artistName, isNull);
    });

    test('after upgrade a same-id row from another provider can coexist',
        () async {
      await seedV1(<Map<String, Object?>>[
        <String, Object?>{
          'id': '101',
          'source_id': 'jellyfin',
          'title': 'J Song',
          'uri': 'jellyfin:101',
          'artist_name': 'Adele',
          'album_name': '25',
          'duration_ms': 1000,
          'track_number': 1,
          'artwork_uri': null,
        },
      ]);

      final CatalogDatabase db = CatalogDatabase.file(dbFile.path);
      addTearDown(db.close);
      final repository = CatalogMusicLibraryRepository(db);

      // The migrated Jellyfin 101 and a freshly-synced Plex 101 coexist.
      await repository.upsertCatalog(
        sourceId: 'plex',
        tracks: <Track>[_providerTrack('plex:101', id: '101')],
        albums: const <Album>[],
        artists: const <Artist>[],
      );

      final List<Track> all = await repository.getAllTracks();
      expect(all, hasLength(2));
      expect(
        all.map((Track t) => t.uri),
        containsAll(<String>['jellyfin:101', 'plex:101']),
      );
    });
  });
}
