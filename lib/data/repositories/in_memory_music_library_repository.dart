import '../../core/models/album.dart';
import '../../core/models/artist.dart';
import '../../core/models/track.dart';
import '../../core/repositories/catalog_track_counter.dart';
import '../../core/repositories/music_library_repository.dart';
import '../../core/repositories/reconciling_catalog_writer.dart';
import '../../core/repositories/source_catalog_reader.dart';

/// An in-memory [MusicLibraryRepository] for development and tests.
///
/// The app itself keeps its catalog in SQLite
/// (`CatalogMusicLibraryRepository`). Here the whole catalog lives in plain
/// maps on the heap, so nothing is persisted: data is lost when the instance
/// is dropped. That is fine for unit tests.
///
/// Items are grouped by `sourceId`. Each [upsertCatalog] call fully replaces
/// the catalog for that one source, leaving every other source untouched.
/// The `getAll*` methods flatten across sources, preserving the order that
/// sources were first seen and the item order within each source.
class InMemoryMusicLibraryRepository
    implements
        MusicLibraryRepository,
        ReconcilingCatalogWriter,
        SourceCatalogReader,
        CatalogTrackCounter {
  // Per-source catalogs. Keyed by sourceId so a re-scan of one source can
  // replace just its slice without disturbing the others. `upsertCatalog` is
  // the only writer, which keeps the three maps in sync.
  final Map<String, List<Track>> _tracksBySource = <String, List<Track>>{};
  final Map<String, List<Album>> _albumsBySource = <String, List<Album>>{};
  final Map<String, List<Artist>> _artistsBySource = <String, List<Artist>>{};

  @override
  Future<List<Track>> getAllTracks() async {
    final List<Track> all = <Track>[];
    for (final List<Track> tracks in _tracksBySource.values) {
      all.addAll(tracks);
    }
    return all;
  }

  @override
  Future<List<Album>> getAllAlbums() async {
    final List<Album> all = <Album>[];
    for (final List<Album> albums in _albumsBySource.values) {
      all.addAll(albums);
    }
    return all;
  }

  @override
  Future<List<Artist>> getAllArtists() async {
    final List<Artist> all = <Artist>[];
    for (final List<Artist> artists in _artistsBySource.values) {
      all.addAll(artists);
    }
    return all;
  }

  @override
  Future<List<Track>> getTracksForSource(String sourceId) async {
    return List<Track>.of(_tracksBySource[sourceId] ?? const <Track>[]);
  }

  @override
  Future<Track?> getTrackByUri(String uri) async {
    for (final List<Track> tracks in _tracksBySource.values) {
      for (final Track track in tracks) {
        if (track.uri == uri) {
          return track;
        }
      }
    }
    return null;
  }

  @override
  Future<void> upsertCatalog({
    required String sourceId,
    required List<Track> tracks,
    required List<Album> albums,
    required List<Artist> artists,
  }) async {
    // Store defensive copies so later mutation of the caller's lists can't
    // silently change what we've cached.
    _tracksBySource[sourceId] = List<Track>.of(tracks);
    _albumsBySource[sourceId] = List<Album>.of(albums);
    _artistsBySource[sourceId] = List<Artist>.of(artists);
  }

  @override
  Future<void> upsertTracks({
    required String sourceId,
    required List<Track> tracks,
  }) async {
    if (tracks.isEmpty) return;
    _tracksBySource[sourceId] = <String, Track>{
      for (final Track track in _tracksBySource[sourceId] ?? const <Track>[])
        track.uri: track,
      for (final Track track in tracks) track.uri: track,
    }.values.toList();
  }

  @override
  Future<List<String>> removeTracksNotIn({
    required String sourceId,
    required Set<String> keepUris,
  }) async {
    final List<String> gone = <String>[
      for (final Track track in _tracksBySource[sourceId] ?? const <Track>[])
        if (!keepUris.contains(track.uri)) track.uri,
    ];
    await removeTracks(gone);
    return gone;
  }

  @override
  Future<int> countTracks({String? sourceId}) async => sourceId == null
      ? (await getAllTracks()).length
      : (_tracksBySource[sourceId] ?? const <Track>[]).length;

  @override
  Future<void> removeTracks(List<String> trackUris) async {
    if (trackUris.isEmpty) return;
    final Set<String> uris = trackUris.toSet();
    for (final String sourceId in _tracksBySource.keys.toList()) {
      _tracksBySource[sourceId] = <Track>[
        for (final Track track in _tracksBySource[sourceId]!)
          if (!uris.contains(track.uri)) track,
      ];
    }
  }
}
