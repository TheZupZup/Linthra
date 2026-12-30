import 'dart:typed_data';

import '../../core/models/local_file_stamp.dart';
import '../../core/models/replay_gain.dart';
import '../../core/models/track.dart';
import '../../core/native/api/catalog.dart';

/// Explicit, one-way conversions between the [Track] domain model and the
/// rows the catalog stores (native/linthra_core/src/catalog/). Kept tiny and
/// dumb on purpose: no IO, no defaults beyond what the schema guarantees, so
/// the domain and storage shapes can change apart without leaking either into
/// the other.
///
/// Text crosses as UTF-16 code units, so it comes back exactly as stored.

Uint16List _units(String text) => Uint16List.fromList(text.codeUnits);

Uint16List? _maybeUnits(String? text) => text == null ? null : _units(text);

String _text(Uint16List units) => String.fromCharCodes(units);

String? _maybeText(Uint16List? units) =>
    units == null ? null : String.fromCharCodes(units);

/// Rebuilds a domain [Track] from a stored row.
Track trackFromRow(CatalogRow row) {
  final String? artworkUri = _maybeText(row.artworkUri);
  return Track(
    id: _text(row.id),
    title: _text(row.title),
    uri: _text(row.uri),
    artistName: _maybeText(row.artistName),
    albumName: _maybeText(row.albumName),
    albumId: _maybeText(row.albumId),
    albumArtistName: _maybeText(row.albumArtistName),
    duration: Duration(milliseconds: row.durationMs),
    trackNumber: row.trackNumber,
    discNumber: row.discNumber,
    replayGain: ReplayGain.fromNative(row.gain),
    cueStart:
        row.cueStartMs == null ? null : Duration(milliseconds: row.cueStartMs!),
    cueEnd: row.cueEndMs == null ? null : Duration(milliseconds: row.cueEndMs!),
    cueSheetSizeBytes: row.cueSheetSizeBytes,
    cueSheetModifiedAtMs: row.cueSheetModifiedAtMs,
    // Stored as whole seconds and read back in local time, as drift did.
    serverAddedAt: row.serverAddedAtMs == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(row.serverAddedAtMs!),
    artworkUri: artworkUri == null ? null : Uri.tryParse(artworkUri),
  );
}

/// Rebuilds the on-disk stamp a row was parsed with, or null when it carries
/// none: anything that is not a plain local file, and any row written before
/// schema v5. A null stamp reads as "parse this file again".
///
/// Both halves have to be present to mean anything, so a row with only one is
/// treated as having none rather than as a stamp with a zero in it.
LocalFileStamp? fileStampFromRow(CatalogRow row) {
  final int? size = row.fileSizeBytes;
  final int? modified = row.fileModifiedAtMs;
  if (size == null || modified == null) return null;
  return LocalFileStamp(sizeBytes: size, modifiedAtMs: modified);
}

/// Rebuilds a stored row as the track plus the stamp it was parsed with.
StampedTrack stampedTrackFromRow(CatalogRow row) => StampedTrack(
      track: trackFromRow(row),
      stamp: fileStampFromRow(row),
    );

/// The row to store for [track]. `duration`, `serverAddedAt` and `artworkUri`
/// are flattened to primitives here; the catalog keeps whole seconds of the
/// date.
///
/// [stamp] records what the source file looked like when its tags were parsed,
/// for the sources that have one (local files); omitting it stores nulls, which
/// simply means the next scan re-parses that file.
CatalogNewRow trackToRow(Track track, {LocalFileStamp? stamp}) {
  return CatalogNewRow(
    id: _units(track.id),
    title: _units(track.title),
    uri: _units(track.uri),
    artistName: _maybeUnits(track.artistName),
    albumName: _maybeUnits(track.albumName),
    albumId: _maybeUnits(track.albumId),
    albumArtistName: _maybeUnits(track.albumArtistName),
    durationMs: track.duration.inMilliseconds,
    trackNumber: track.trackNumber,
    discNumber: track.discNumber,
    gain: track.replayGain.toNative(),
    cueStartMs: track.cueStart?.inMilliseconds,
    cueEndMs: track.cueEnd?.inMilliseconds,
    cueSheetSizeBytes: track.cueSheetSizeBytes,
    cueSheetModifiedAtMs: track.cueSheetModifiedAtMs,
    artworkUri: _maybeUnits(track.artworkUri?.toString()),
    fileSizeBytes: stamp?.sizeBytes,
    fileModifiedAtMs: stamp?.modifiedAtMs,
    serverAddedAtMs: track.serverAddedAt?.millisecondsSinceEpoch,
  );
}
