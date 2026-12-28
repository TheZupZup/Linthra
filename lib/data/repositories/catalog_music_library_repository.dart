import 'dart:typed_data';

import '../../core/models/album.dart';
import '../../core/models/artist.dart';
import '../../core/models/local_file_stamp.dart';
import '../../core/models/track.dart';
import '../../core/native/api/catalog.dart';
import '../../core/repositories/catalog_track_counter.dart';
import '../../core/repositories/music_library_repository.dart';
import '../../core/repositories/reconciling_catalog_writer.dart';
import '../../core/repositories/source_catalog_reader.dart';
import '../../core/repositories/stamped_catalog_writer.dart';
import '../database/catalog_database.dart';
import '../mappers/track_mapper.dart';

/// The persistent [MusicLibraryRepository]: the SQLite catalog the UI reads
/// from, kept by the Rust core (see [CatalogDatabase]).
///
/// Albums and artists are not persisted; [getAllAlbums] and [getAllArtists]
/// return empty lists. Only tracks are stored.
///
/// Also implements [ReconcilingCatalogWriter] so a long sync (Subsonic, Plex)
/// can persist each batch as it arrives and only prune stale rows once it knows
/// it saw everything.
///
/// Every write is one transaction: a reader never sees a source with its old
/// rows gone and the new ones not yet in, and a write SQLite refuses part way
/// leaves the catalog as it was. Writes insert or replace by `uri`, the
/// provider-namespaced identity, so a source handing over the same track twice
/// in one sync (a Subsonic album that shifts across pages, overlapping Plex
/// batches) keeps one row, the last, while the same bare `id` from two
/// providers keeps two.
class CatalogMusicLibraryRepository
    implements
        MusicLibraryRepository,
        ReconcilingCatalogWriter,
        SourceCatalogReader,
        StampedCatalogWriter,
        CatalogTrackCounter {
  CatalogMusicLibraryRepository(this._db);

  final CatalogDatabase _db;

  @override
  Future<List<Track>> getAllTracks() async {
    final List<CatalogRow> rows = await _db.run((s) => s.allTracks());
    return rows.map(trackFromRow).toList();
  }

  /// The stored slice for one source, straight off the `source_id` index.
  @override
  Future<List<Track>> getTracksForSource(String sourceId) async {
    return (await _rowsForSource(sourceId)).map(trackFromRow).toList();
  }

  /// The same slice, carrying each row's on-disk stamp so a local scan can
  /// tell which files still look exactly as they did when they were parsed.
  @override
  Future<List<StampedTrack>> getStampedTracksForSource(String sourceId) async {
    return (await _rowsForSource(sourceId)).map(stampedTrackFromRow).toList();
  }

  Future<List<CatalogRow>> _rowsForSource(String sourceId) =>
      _db.run((s) => s.tracksForSource(sourceId: _units(sourceId)));

  @override
  Future<Track?> getTrackByUri(String uri) async {
    final CatalogRow? row =
        await _db.run((s) => s.trackByUri(uri: _units(uri)));
    return row == null ? null : trackFromRow(row);
  }

  @override
  Future<List<Album>> getAllAlbums() async => const <Album>[];

  @override
  Future<List<Artist>> getAllArtists() async => const <Artist>[];

  /// Replaces every track previously stored for [sourceId] with [tracks].
  /// Albums and artists are accepted for interface parity but not persisted.
  @override
  Future<void> upsertCatalog({
    required String sourceId,
    required List<Track> tracks,
    required List<Album> albums,
    required List<Artist> artists,
  }) =>
      _replace(sourceId, tracks.map(trackToRow));

  /// Replaces [sourceId]'s slice with [tracks] and their stamps. Same shape and
  /// same guarantees as [upsertCatalog]; each row also records what its source
  /// file looked like when it was parsed.
  @override
  Future<void> upsertStampedCatalog({
    required String sourceId,
    required List<StampedTrack> tracks,
  }) =>
      _replace(
        sourceId,
        tracks.map((StampedTrack t) => trackToRow(t.track, stamp: t.stamp)),
      );

  /// Inserts or replaces [tracks] by uri, deleting nothing. An empty batch is
  /// a no-op.
  @override
  Future<void> upsertTracks({
    required String sourceId,
    required List<Track> tracks,
  }) async {
    if (tracks.isEmpty) return;
    final List<CatalogNewRow> rows = tracks.map(trackToRow).toList();
    await _db.run((s) => s.put(sourceId: _units(sourceId), rows: rows));
  }

  /// Works out which of [sourceId]'s rows were not kept and deletes them, in
  /// one transaction so a reader never sees half a prune. Returns the uris it
  /// deleted.
  @override
  Future<List<String>> removeTracksNotIn({
    required String sourceId,
    required Set<String> keepUris,
  }) async {
    final List<Uint16List> stale = await _db.run(
      (s) => s.removeNotIn(
        sourceId: _units(sourceId),
        keep: <Uint16List>[for (final String uri in keepUris) _units(uri)],
      ),
    );
    return <String>[
      for (final Uint16List uri in stale) String.fromCharCodes(uri)
    ];
  }

  /// A `COUNT(*)`, so reporting the library size never loads the rows.
  @override
  Future<int> countTracks({String? sourceId}) => _db.run(
        (s) => s.count(sourceId: sourceId == null ? null : _units(sourceId)),
      );

  Future<void> _replace(String sourceId, Iterable<CatalogNewRow> rows) {
    final List<CatalogNewRow> list = rows.toList();
    return _db
        .run((s) => s.replaceSource(sourceId: _units(sourceId), rows: list));
  }

  /// Deletes the catalog rows for [trackUris] only. This touches nothing on
  /// disk and nothing on a server: it is purely an index removal (see
  /// [MusicLibraryRepository.removeTracks]).
  @override
  Future<void> removeTracks(List<String> trackUris) async {
    if (trackUris.isEmpty) return;
    final List<Uint16List> uris = <Uint16List>[
      for (final String uri in trackUris) _units(uri),
    ];
    await _db.run((s) => s.remove(uris: uris));
  }
}

Uint16List _units(String text) => Uint16List.fromList(text.codeUnits);
