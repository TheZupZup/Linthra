import 'package:flutter_test/flutter_test.dart';
import 'package:linthra/core/catalog/logical_track.dart';
import 'package:linthra/core/catalog/now_playing_match.dart';
import 'package:linthra/core/catalog/source_priority.dart';
import 'package:linthra/core/catalog/track_identity.dart';
import 'package:linthra/core/catalog/track_unifier.dart';
import 'package:linthra/core/models/track.dart';

Track _on(
  String source,
  String id, {
  String title = 'Hello',
  String artist = 'Adele',
  String album = '25',
  int seconds = 180,
  int? number,
}) =>
    Track(
      id: id,
      title: title,
      uri: '$source:$id',
      artistName: artist,
      albumName: album,
      duration: Duration(seconds: seconds),
      trackNumber: number,
    );

/// An untagged local file, as the scanner reads one.
Track _local(String name) =>
    Track(id: '/m/$name', title: name, uri: '/m/$name');

/// Which copies are one song is Rust's to decide, and tested there
/// (track_unifier.rs). Here: that every tag reaches it, and that the rows it
/// answers become the library's songs.
void main() {
  const SourcePriority subsonicFirst =
      SourcePriority(<String>['subsonic', 'jellyfin']);
  const SourcePriority jellyfinFirst =
      SourcePriority(<String>['jellyfin', 'subsonic']);

  test('a song on two servers is one row, the preferred copy first', () {
    final List<Track> tracks = <Track>[
      _on('jellyfin', '1'),
      _local('b.mp3'),
      _on('subsonic', '1'),
    ];
    for (final SourcePriority priority in <SourcePriority>[
      subsonicFirst,
      jellyfinFirst,
    ]) {
      final List<LogicalTrack> rows = unifyTracks(tracks, priority);
      expect(rows, hasLength(2));
      expect(rows.first.hasMultipleSources, isTrue);
      expect(
        rows.first.sourceIds,
        priority == subsonicFirst
            ? <String>['subsonic', 'jellyfin']
            : <String>['jellyfin', 'subsonic'],
      );
      expect(rows.first.displayTrack.uri, rows.first.primaryTrack.uri);
      expect(rows.last.primaryTrack.uri, '/m/b.mp3');
    }
    expect(
      oneCopyPerSong(tracks, jellyfinFirst).map((Track t) => t.uri),
      <String>['jellyfin:1', '/m/b.mp3'],
    );
  });

  test('every tag is asked about', () {
    final Track song = _on('jellyfin', '1', number: 3);
    bool same(Track other) {
      final bool merged =
          unifyTracks(<Track>[song, other], subsonicFirst).length == 1;
      expect(isCurrentPlaybackTrack(song, other), merged);
      expect(isCurrentPlaybackTrack(other, song), merged);
      return merged;
    }

    expect(same(_on('subsonic', '9', number: 3)), isTrue);
    expect(same(_on('subsonic', '1', title: 'Other', number: 3)), isFalse);
    expect(same(_on('subsonic', '1', artist: 'Lionel', number: 3)), isFalse);
    expect(same(_on('subsonic', '1', album: '21', number: 3)), isFalse);
    expect(same(_on('subsonic', '1', seconds: 300, number: 3)), isFalse);
    expect(same(_on('subsonic', '1', number: 4)), isFalse);
    // One server's own rows are never one song.
    expect(same(_on('jellyfin', '2', number: 3)), isFalse);
  });

  test('the row playing is the current one, tagged or not', () {
    final Track file = _local('a.mp3');
    expect(isCurrentPlaybackTrack(file, file), isTrue);
    expect(isCurrentPlaybackTrack(file, _local('b.mp3')), isFalse);
  });

  test('trackSourceId reads the provider from the uri scheme', () {
    expect(trackSourceId(_on('jellyfin', '1')), 'jellyfin');
    expect(trackSourceId(_on('subsonic', '1')), 'subsonic');
    expect(trackSourceId(_local('x.mp3')), 'local');
    expect(
      trackSourceId(const Track(id: 'p', title: 'x', uri: 'content://m/x')),
      'local',
    );
  });
}
