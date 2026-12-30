import 'package:flutter_test/flutter_test.dart';
import 'package:linthra/core/models/replay_gain.dart';
import 'package:linthra/core/models/track.dart';
import 'package:linthra/core/native/api/catalog.dart';
import 'package:linthra/data/mappers/track_mapper.dart';

/// [row] as the catalog stores and reads it back: the date in whole seconds.
CatalogRow _stored(CatalogNewRow row) => CatalogRow(
      id: row.id,
      title: row.title,
      uri: row.uri,
      artistName: row.artistName,
      albumName: row.albumName,
      albumId: row.albumId,
      albumArtistName: row.albumArtistName,
      durationMs: row.durationMs,
      trackNumber: row.trackNumber,
      discNumber: row.discNumber,
      gain: row.gain,
      cueStartMs: row.cueStartMs,
      cueEndMs: row.cueEndMs,
      cueSheetSizeBytes: row.cueSheetSizeBytes,
      cueSheetModifiedAtMs: row.cueSheetModifiedAtMs,
      artworkUri: row.artworkUri,
      fileSizeBytes: row.fileSizeBytes,
      fileModifiedAtMs: row.fileModifiedAtMs,
      serverAddedAtMs: row.serverAddedAtMs == null
          ? null
          : row.serverAddedAtMs! ~/ 1000 * 1000,
    );

/// The persisted `artworkUri` is what lets the UI reuse an extracted local cover
/// on the next launch *without* re-extracting it - and what keeps a Jellyfin
/// cover URL stable in the catalog. These round-trips lock that in.
void main() {
  group('track artworkUri persistence', () {
    test('a local embedded-cover file:// URI survives the round-trip', () {
      final Uri art = Uri.parse(
        'file:///data/user/0/app/cache/linthra_local_artwork/abc.img',
      );
      final Track track = Track(
        id: 'content://doc/1',
        title: 'Song',
        uri: 'content://doc/1',
        artworkUri: art,
      );

      // Flattened to a primitive string for storage...
      final CatalogNewRow row = trackToRow(track);
      expect(String.fromCharCodes(row.artworkUri!), art.toString());

      // ...and rebuilt as the same Uri on read, so launch reuses the cover.
      expect(trackFromRow(_stored(row)).artworkUri, art);
    });

    test('a Jellyfin http(s) cover URL round-trips unchanged', () {
      final Uri art =
          Uri.parse('https://music.example.com/Items/1/Images/Primary');
      final CatalogNewRow row = trackToRow(
        Track(id: 'jellyfin:1', title: 'X', uri: 'jellyfin:1', artworkUri: art),
      );
      expect(String.fromCharCodes(row.artworkUri!), art.toString());
      expect(trackFromRow(_stored(row)).artworkUri, art);
    });

    test('a track with no cover stores and reads back a null artworkUri', () {
      final CatalogNewRow row = trackToRow(
        const Track(id: 'subsonic:1', title: 'X', uri: 'subsonic:1'),
      );
      expect(row.artworkUri, isNull);
      expect(trackFromRow(_stored(row)).artworkUri, isNull);
    });
  });

  // Issue #281: album grouping keys off these, so they must survive the
  // catalog round-trip or a restart would re-split collaboration albums.
  group('track album grouping fields persistence', () {
    test('albumId and albumArtistName round-trip', () {
      const Track track = Track(
        id: 'track-1',
        title: 'Feature',
        uri: 'jellyfin:track-1',
        artistName: 'Main Artist feat. Guest',
        albumName: 'The Album',
        albumId: 'jellyfin:al-1',
        albumArtistName: 'Main Artist',
      );

      final Track restored = trackFromRow(_stored(trackToRow(track)));
      expect(restored.albumId, 'jellyfin:al-1');
      expect(restored.albumArtistName, 'Main Artist');
      // The per-track artist stays distinct from the album artist.
      expect(restored.artistName, 'Main Artist feat. Guest');
    });

    test('CUE segment positions survive the catalog mapper round-trip', () {
      const Track track = Track(
        id: '/music/album.flac#linthra-cue=%2Fmusic%2Falbum.cue:2',
        title: 'Second',
        uri: '/music/album.flac#linthra-cue=%2Fmusic%2Falbum.cue:2',
        duration: Duration(minutes: 4, seconds: 45),
        trackNumber: 2,
        cueStart: Duration(minutes: 3, seconds: 15),
        cueEnd: Duration(minutes: 8),
        cueSheetSizeBytes: 512,
        cueSheetModifiedAtMs: 1700000000000,
      );

      final Track restored = trackFromRow(_stored(trackToRow(track)));

      expect(restored.cueStart, track.cueStart);
      expect(restored.cueEnd, track.cueEnd);
      expect(restored.cueSheetSizeBytes, 512);
      expect(restored.cueSheetModifiedAtMs, 1700000000000);
    });

    test('a track with neither field stores and reads back nulls', () {
      final CatalogNewRow row = trackToRow(
        const Track(id: '/music/a.mp3', title: 'A', uri: '/music/a.mp3'),
      );
      expect(row.albumId, isNull);
      expect(row.albumArtistName, isNull);
      expect(trackFromRow(_stored(row)).albumId, isNull);
      expect(trackFromRow(_stored(row)).albumArtistName, isNull);
    });
  });

  test('server added date survives the mapper round-trip', () {
    final addedAt = DateTime.utc(
      2026,
      10,
      31,
      12,
      30,
    );

    final track = Track(
      id: 'song-1',
      title: 'Song',
      uri: 'subsonic:song-1',
      serverAddedAt: addedAt,
    );

    final CatalogNewRow row = trackToRow(track);

    expect(row.serverAddedAtMs, addedAt.millisecondsSinceEpoch);
    // Read back in local time, as drift read it: the same moment.
    final DateTime restored = trackFromRow(_stored(row)).serverAddedAt!;
    expect(restored.isAtSameMomentAs(addedAt), isTrue);
    expect(restored.isUtc, isFalse);
  });

  test('the disc number survives the mapper round-trip (#85)', () {
    const Track onDiscTwo =
        Track(id: 'a', title: 'A', uri: 'content://a', discNumber: 2);
    expect(trackToRow(onDiscTwo).discNumber, 2);
    expect(trackFromRow(_stored(trackToRow(onDiscTwo))).discNumber, 2);
    const Track noDisc = Track(id: 'b', title: 'B', uri: 'content://b');
    expect(trackFromRow(_stored(trackToRow(noDisc))).discNumber, isNull);
  });

  test('the ReplayGain survives the mapper round-trip', () {
    const ReplayGain gain = ReplayGain(
      trackGainDb: -7.03,
      trackPeak: 0.98,
      albumGainDb: -6,
      albumPeak: 1.02,
    );
    const Track loud = Track(id: 'a', title: 'A', uri: 'a', replayGain: gain);
    expect(trackFromRow(_stored(trackToRow(loud))).replayGain, gain);
    const Track untagged = Track(id: 'b', title: 'B', uri: 'b');
    expect(
      trackFromRow(_stored(trackToRow(untagged))).replayGain,
      ReplayGain.none,
    );
  });
}
