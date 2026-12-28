import 'dart:async';

import 'package:linthra/core/models/album.dart';
import 'package:linthra/core/models/artist.dart';
import 'package:linthra/core/models/track.dart';
import 'package:linthra/core/sources/music_provider.dart';
import 'package:linthra/data/repositories/in_memory_music_library_repository.dart';

/// An in-memory catalog that records what a sync writes, and can be made to
/// fail or hold a write.
class RecordingCatalog extends InMemoryMusicLibraryRepository {
  RecordingCatalog({
    this.failure,
    this.failBatchAt,
    this.gate,
    this.gatedFrom = 1,
    List<Track> existing = const <Track>[],
  }) {
    for (final Track track in existing) {
      super.upsertTracks(
        sourceId: MusicProviders.forTrackUri(track.uri).sourceId,
        tracks: <Track>[track],
      );
    }
    tracks = existing;
  }

  /// Thrown by every write.
  Object? failure;

  /// Makes this batch (1-based) throw, as a full disk halfway would.
  final int? failBatchAt;

  /// A write of songs waits for this before it lands, from the [gatedFrom]th
  /// batch on. [parked] once one does.
  Completer<void>? gate;
  final int gatedFrom;
  bool parked = false;

  /// The songs written over what was there, batch by batch.
  final List<List<Track>> batches = <List<Track>>[];

  /// How often a provider's songs were replaced whole, and pruned.
  int replaced = 0;
  int prunes = 0;

  /// How often a provider's songs were brought to exactly what a sync read.
  int get wholeWrites => replaced + prunes;
  int get writes => wholeWrites + batches.length;

  String? lastSourceId;

  /// Every song in the catalog, as of the last write.
  List<Track> tracks = const <Track>[];

  Future<void> _write(String sourceId, {required bool songs}) async {
    if (failure case final Object error) throw error;
    if (gate case final Completer<void> held when songs) {
      parked = true;
      await held.future;
    }
    lastSourceId = sourceId;
  }

  @override
  Future<void> upsertCatalog({
    required String sourceId,
    required List<Track> tracks,
    required List<Album> albums,
    required List<Artist> artists,
  }) async {
    replaced++;
    await _write(sourceId, songs: tracks.isNotEmpty);
    await super.upsertCatalog(
      sourceId: sourceId,
      tracks: tracks,
      albums: albums,
      artists: artists,
    );
    this.tracks = await getAllTracks();
  }

  @override
  Future<void> upsertTracks({
    required String sourceId,
    required List<Track> tracks,
  }) async {
    batches.add(List<Track>.of(tracks));
    final bool fails = batches.length == failBatchAt;
    await _write(sourceId, songs: batches.length >= gatedFrom);
    if (fails) throw StateError('disk full');
    await super.upsertTracks(sourceId: sourceId, tracks: tracks);
    this.tracks = await getAllTracks();
  }

  @override
  Future<List<String>> removeTracksNotIn({
    required String sourceId,
    required Set<String> keepUris,
  }) async {
    prunes++;
    await _write(sourceId, songs: false);
    final List<String> gone =
        await super.removeTracksNotIn(sourceId: sourceId, keepUris: keepUris);
    tracks = await getAllTracks();
    return gone;
  }

  @override
  Future<void> removeTracks(List<String> trackUris) async {
    await super.removeTracks(trackUris);
    tracks = await getAllTracks();
  }
}
