import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linthra/core/catalog/library_grouping.dart';
import 'package:linthra/core/catalog/logical_track.dart';
import 'package:linthra/core/catalog/source_priority.dart';
import 'package:linthra/core/catalog/track_unifier.dart';
import 'package:linthra/core/models/album.dart';
import 'package:linthra/core/models/artist.dart';
import 'package:linthra/core/models/track.dart';
import 'package:linthra/core/native/api/smart_mixes.dart';
import 'package:linthra/core/native/rust_rail.dart';
import 'package:linthra/data/repositories/in_memory_music_library_repository.dart';
import 'package:linthra/data/repositories/music_library_repository_provider.dart';
import 'package:linthra/features/favorites/favorites_controller.dart';
import 'package:linthra/features/library/library_browse_providers.dart';
import 'package:linthra/features/library/library_controller.dart';
import 'package:linthra/features/library/source_availability_providers.dart';
import 'package:linthra/features/library/source_preference_controller.dart';
import 'package:linthra/features/library/unified_library_providers.dart';
import 'package:linthra/features/player/favorites_providers.dart';
import 'package:linthra/features/smart_mixes/smart_mix_providers.dart';

/// A main Jellyfin server and a Navidrome backup holding the same album, as
/// the Library shows them while servers sync, drop out and change accounts.
class _FixedPreference extends SourcePreferenceController {
  @override
  SourcePriority build() =>
      const SourcePriority(<String>['jellyfin', 'subsonic']);
}

const List<String> _titles = <String>[
  'Give Life Back to Music',
  'The Game of Love',
  'Giorgio by Moroder',
  'Within',
];

Track _main(int n) => Track(
      id: 'j$n',
      title: _titles[n - 1],
      uri: 'jellyfin:j$n',
      artistName: 'Daft Punk',
      albumArtistName: 'Daft Punk',
      albumName: 'Random Access Memories',
      albumId: 'jellyfin:ram',
      trackNumber: n,
      duration: const Duration(seconds: 240),
    );

Track _backup(int n, {String artist = 'Daft Punk', String? title}) => Track(
      id: 's$n',
      title: title ?? _titles[n - 1],
      uri: 'subsonic:s$n',
      artistName: artist,
      albumName: 'Random Access Memories',
      albumId: 'subsonic:200',
      trackNumber: n,
      duration: const Duration(seconds: 241),
    );

class _Harness {
  _Harness(this.repo, this.container);

  final InMemoryMusicLibraryRepository repo;
  final ProviderContainer container;

  Future<void> write(String sourceId, List<Track> tracks) async {
    await repo.upsertCatalog(
      sourceId: sourceId,
      tracks: tracks,
      albums: const <Album>[],
      artists: const <Artist>[],
    );
    await container.read(libraryControllerProvider.notifier).refresh();
  }

  List<Album> get albums => container.read(libraryAlbumsProvider);

  List<Track> get songs => container.read(libraryUnifiedTracksProvider);

  List<String> albumTitles(String albumId) => <String>[
        for (final Track t in tracksForAlbum(songs, albumId)) t.title,
      ];
}

Future<_Harness> _start({
  Set<String> unavailable = const <String>{},
  Set<String> favorites = const <String>{},
}) async {
  final InMemoryMusicLibraryRepository repo = InMemoryMusicLibraryRepository();
  final ProviderContainer container = ProviderContainer(
    overrides: <Override>[
      musicLibraryRepositoryProvider.overrideWithValue(repo),
      librarySourcePriorityProvider.overrideWith(_FixedPreference.new),
      unavailableSourceIdsProvider.overrideWithValue(unavailable),
      favoriteIdsProvider.overrideWith((ref) => Stream.value(favorites)),
    ],
  );
  addTearDown(container.dispose);
  return _Harness(repo, container);
}

void main() {
  test('a backup syncing in pieces never opens a second album', () async {
    final _Harness h = await _start();
    await h.write('jellyfin', <Track>[_main(1), _main(2), _main(3)]);
    expect(h.albums, hasLength(1));

    // The backup's first page, then the rest: a sync cut short leaves the
    // first page in the library.
    await h.write('subsonic', <Track>[_backup(1)]);
    expect(h.albums, hasLength(1));
    expect(h.songs, hasLength(3));

    await h.write('subsonic', <Track>[_backup(1), _backup(2), _backup(4)]);
    expect(h.albums, hasLength(1));
    expect(h.albums.single.id, albumIdForTrack(_main(1)));
    expect(h.albumTitles(h.albums.single.id), _titles);
    // The backup's copy, queued or in a playlist, opens that same album.
    final Map<String, String> pages =
        h.container.read(libraryAlbumIdByUriProvider);
    expect(pages['subsonic:s1'], h.albums.single.id);
    expect(pages['subsonic:s4'], h.albums.single.id);
    // Every row plays from the main server when it has the song.
    expect(<String>[
      for (final Track t in h.songs) t.uri
    ], <String>[
      'jellyfin:j1',
      'jellyfin:j2',
      'jellyfin:j3',
      'subsonic:s4',
    ]);
  });

  test('with the main server down the backup carries the album alone',
      () async {
    final _Harness h = await _start(unavailable: <String>{'jellyfin'});
    await h.write('jellyfin', <Track>[_main(1), _main(2)]);
    await h.write('subsonic', <Track>[_backup(1), _backup(2), _backup(4)]);

    expect(h.albums, hasLength(1));
    expect(h.albums.single.id, albumIdForTrack(_backup(1)));
    expect(<String>[for (final Track t in h.songs) t.uri],
        <String>['subsonic:s1', 'subsonic:s2', 'subsonic:s4']);
  });

  test('switching the backup to another account drops the old merge', () async {
    final _Harness h = await _start();
    await h.write('jellyfin', <Track>[_main(1), _main(2)]);
    await h.write('subsonic', <Track>[_backup(1), _backup(2)]);
    expect(h.albums, hasLength(1));
    expect(h.songs, hasLength(2));

    // Another account on the backup slot has an album of the same name by
    // someone else: it is that account's album, never the main server's.
    await h.write('subsonic', <Track>[
      _backup(1, artist: 'Someone Else', title: 'Another Song'),
    ]);
    expect(h.albums, hasLength(2));
    final Album main =
        h.albums.firstWhere((Album a) => a.id == albumIdForTrack(_main(1)));
    expect(h.albumTitles(main.id), <String>[_titles[0], _titles[1]]);
    expect(
      h.songs.map((Track t) => t.uri),
      <String>['jellyfin:j1', 'jellyfin:j2', 'subsonic:s1'],
    );

    // And the backup signing out entirely leaves the main album as it was.
    await h.write('subsonic', const <Track>[]);
    expect(h.albums, hasLength(1));
    expect(h.albumTitles(h.albums.single.id), <String>[
      _titles[0],
      _titles[1],
    ]);
  });

  test('a broken Rust core shows every copy apart but never mixes them',
      () async {
    final RustRail rail = libraryMergeRail;
    addTearDown(rail.reset);
    rail.trip(RustCoreUnavailable('test'));
    final List<LogicalTrack> songs = unifyTracks(
      <Track>[_main(1), _backup(1), _backup(4)],
      const SourcePriority(<String>['jellyfin', 'subsonic']),
    );
    expect(songs, hasLength(3));
    for (final LogicalTrack song in songs) {
      expect(song.candidates, hasLength(1));
      expect(song.displayTrack, song.primaryTrack);
    }
  });

  test('a song hearted on both servers is one favourite and one mix entry',
      () async {
    final _Harness h = await _start(
      favorites: <String>{'jellyfin:j1', 'subsonic:s1', 'subsonic:s4'},
    );
    await h.write('jellyfin', <Track>[_main(1), _main(2)]);
    await h.write('subsonic', <Track>[_backup(1), _backup(2), _backup(4)]);

    final List<Track> favourites =
        await h.container.read(favoriteTracksProvider.future);
    expect(<String>[for (final Track t in favourites) t.uri],
        <String>['jellyfin:j1', 'subsonic:s4']);

    final List<Track> mix = await h.container
        .read(smartMixTracksProvider(MixKind.favorites).future);
    expect(mix, hasLength(2));
    final List<Track> random =
        await h.container.read(smartMixTracksProvider(MixKind.random).future);
    expect(random, hasLength(3));
  });
}
