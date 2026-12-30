// A row carrying only half of a file stamp must read as unstamped.
//
// An incremental local scan skips re-parsing a file whose size and modified
// time both match the stamp stored beside its row. A row with only one of the
// two (written by hand, or left by a write that set one column and not the
// other) read back as a stamp with a zero for the missing half could match a
// real file by accident, and that file's changed tags would never be read
// again. The mapper has to treat it as no stamp at all, so the file is
// re-parsed.
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:linthra/core/models/local_file_stamp.dart';
import 'package:linthra/core/native/api/catalog.dart';
import 'package:linthra/core/native/api/playback_policy.dart';
import 'package:linthra/data/database/catalog_database.dart';
import 'package:linthra/data/mappers/track_mapper.dart';
import 'package:linthra/data/repositories/catalog_music_library_repository.dart';

Uint16List _units(String text) => Uint16List.fromList(text.codeUnits);

CatalogRow _row({int? size, int? modified}) => CatalogRow(
      id: _units('/music/a.flac'),
      title: _units('A'),
      uri: _units('/music/a.flac'),
      durationMs: 0,
      fileSizeBytes: size,
      fileModifiedAtMs: modified,
      gain: const ReplayGainValues(),
    );

void main() {
  group('fileStampFromRow', () {
    test('a row with both halves reads back as that stamp', () {
      expect(
        fileStampFromRow(_row(size: 4096, modified: 1700000000000)),
        const LocalFileStamp(sizeBytes: 4096, modifiedAtMs: 1700000000000),
      );
    });

    test('a row with only a size reads as unstamped', () {
      expect(fileStampFromRow(_row(size: 4096)), isNull);
    });

    test('a row with only a modified time reads as unstamped', () {
      expect(fileStampFromRow(_row(modified: 1700000000000)), isNull);
    });

    test('a row with neither reads as unstamped', () {
      expect(fileStampFromRow(_row()), isNull);
    });

    test('zeros are a stamp, not a missing one', () {
      // An empty file at the epoch is an odd file, but a real stamp: it is
      // only a missing half that means "parse this again".
      expect(
        fileStampFromRow(_row(size: 0, modified: 0)),
        const LocalFileStamp(sizeBytes: 0, modifiedAtMs: 0),
      );
    });

    test('stampedTrackFromRow keeps the track and drops a half stamp', () {
      final StampedTrack stamped = stampedTrackFromRow(_row(size: 4096));

      expect(stamped.track.uri, '/music/a.flac');
      expect(stamped.stamp, isNull);
    });
  });

  test('a half-stamped row stored in the catalog reads back unstamped',
      () async {
    final CatalogDatabase db = CatalogDatabase.memory();
    addTearDown(db.close);
    await db.run(
      (s) => s.executeForTesting(
        sql: 'INSERT INTO tracks (id, source_id, title, uri, file_size_bytes) '
            "VALUES ('/music/size-only.flac', 'local', 'Size only', "
            "'/music/size-only.flac', 4096);"
            'INSERT INTO tracks (id, source_id, title, uri, file_modified_at_ms) '
            "VALUES ('/music/mtime-only.flac', 'local', 'Modified time only', "
            "'/music/mtime-only.flac', 1700000000000);",
      ),
    );

    final List<StampedTrack> read = await CatalogMusicLibraryRepository(db)
        .getStampedTracksForSource('local');

    expect(read, hasLength(2));
    expect(read.map((StampedTrack t) => t.stamp), everyElement(isNull));
  });
}
