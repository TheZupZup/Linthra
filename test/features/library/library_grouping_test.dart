import 'package:flutter_test/flutter_test.dart';
import 'package:linthra/core/catalog/library_grouping.dart';
import 'package:linthra/core/models/album.dart';
import 'package:linthra/core/models/artist.dart';
import 'package:linthra/core/models/track.dart';

Track _track(
  String id, {
  String? artist,
  String? album,
  String? albumId,
  String? albumArtist,
  int? number,
  int? disc,
  String? artwork,
}) =>
    Track(
      id: id,
      title: 'Song $id',
      uri: 'jellyfin:$id',
      artistName: artist,
      albumName: album,
      albumId: albumId,
      albumArtistName: albumArtist,
      trackNumber: number,
      discNumber: disc,
      artworkUri: artwork == null ? null : Uri.parse(artwork),
    );

/// Which songs make an album, and in what order, is Rust's to decide, and
/// tested there (library_grouping_test.rs). Here: that every name reaches it,
/// and that the albums and artists shown carry the right labels.
void main() {
  test('albums and artists are labelled the way the tags write them', () {
    final List<Track> tracks = <Track>[
      _track('1', artist: 'Sigur Rós', album: 'Takk', number: 1),
      _track('2', artist: 'sigur ros', album: 'takk', artwork: 'a:2'),
      _track('3', artist: 'Sigur Rós', album: 'Ágætis', artwork: 'a:3'),
      _track('4'),
    ];

    final ({List<Album> albums, List<Artist> artists}) groups =
        groupLibrary(tracks);

    expect(
      <Object?>[
        for (final Album a in groups.albums)
          (a.title, a.artistName, a.trackCount, a.artworkUri?.toString()),
      ],
      <Object?>[
        ('Ágætis', 'Sigur Rós', 1, 'a:3'),
        ('Takk', 'Sigur Rós', 2, 'a:2'),
        ('Unknown Album', null, 1, null),
      ],
    );
    expect(
      <Object?>[
        for (final Artist a in groups.artists)
          (a.name, a.albumCount, a.trackCount, a.artworkUri?.toString()),
      ],
      <Object?>[
        ('Sigur Rós', 2, 3, 'a:2'),
        ('Unknown Artist', 1, 1, null),
      ],
    );
  });

  test('the album id and the album artist both reach the rules (#281)', () {
    final List<Album> albums = groupAlbums(<Track>[
      _track('1', artist: 'Main feat. X', album: 'LP', albumId: 'jellyfin:1'),
      _track('2',
          artist: 'Main',
          album: 'LP',
          albumId: 'jellyfin:1',
          albumArtist: 'Main'),
      _track('3', artist: 'Y feat. A', album: 'EP', albumArtist: 'Y'),
      _track('4', artist: 'Y feat. B', album: 'EP', albumArtist: 'Y'),
    ]);
    expect(
      <Object?>[for (final Album a in albums) (a.artistName, a.trackCount)],
      <Object?>[('Y', 2), ('Main', 2)],
    );
  });

  test("an album page lists its album's songs, disc by disc", () {
    final List<Track> tracks = <Track>[
      _track('d2t1', artist: 'A', album: 'LP', disc: 2, number: 1),
      _track('d1t2', artist: 'A', album: 'LP', disc: 1, number: 2),
      _track('other', artist: 'A', album: 'EP'),
      _track('d1t1', artist: 'A', album: 'LP', disc: 1, number: 1),
    ];
    expect(
      tracksForAlbum(tracks, albumIdForTrack(tracks.first))
          .map((Track t) => t.id),
      <String>['d1t1', 'd1t2', 'd2t1'],
    );
  });

  test("an artist's page lists their own albums and songs (#682)", () {
    final List<Track> tracks = <Track>[
      _track('1', artist: 'Muse', album: 'Drones'),
      _track('2', artist: 'Other', album: 'Misc'),
      _track('3', artist: 'Muse'),
      _track('4', artist: 'Other'),
    ];
    final String muse = artistIdForTrack(tracks.first);
    expect(artistIdForName('MUSE'), muse);
    expect(artistIdForName(' '), isNull);
    final List<Album> albums = albumsForArtist(tracks, muse);
    expect(
      albums.map((Album a) => a.title),
      <String>['Drones', kUnknownAlbum],
    );
    expect(tracksForAlbum(tracks, albums.last.id).single.id, '3');
    expect(
      tracksForArtist(tracks, muse).map((Track t) => t.id).toSet(),
      <String>{'1', '3'},
    );
  });

  test('pages find the groups of names Dart and Rust fold differently', () {
    // Dart lower-cases İ to a plain i and has no final sigma; the last two
    // are unpaired surrogates, which cross as U+FFFD.
    final List<Track> tracks = <Track>[
      _track('1', album: 'İstanbul', artist: 'İ'),
      _track('2', album: 'ΟΔΟΣ', artist: 'ΣΣ'),
      _track('3', album: 'Straße', artist: 'STRASSE'),
      _track('4', album: '  Homogenic ', artist: 'Björk\t'),
      _track('5', album: 'Broken \uD83C', artist: 'A\uDC00'),
      _track('6', album: 'x', artist: '\uFEFF'),
    ];
    final ({List<Album> albums, List<Artist> artists}) groups =
        groupLibrary(tracks);
    for (final Track track in tracks) {
      expect(
        groups.albums.map((Album a) => a.id),
        contains(albumIdForTrack(track)),
        reason: 'album of ${track.id}',
      );
      expect(
        groups.artists.map((Artist a) => a.id),
        contains(artistIdForTrack(track)),
        reason: 'artist of ${track.id}',
      );
    }
    expect(groupAlbums(tracks.take(1).toList()).single.id,
        albumIdForTrack(_track('7', album: 'istanbul', artist: 'i')));
  });
}
