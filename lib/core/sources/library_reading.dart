import '../models/track.dart';
import '../services/sync_traffic.dart';

/// What a server says its library is like at one moment. A later sync compares
/// (native/linthra_core/src/sync_record.rs) to tell whether anything has to be
/// read again.
class LibraryMark {
  const LibraryMark(this.text, {this.total, this.changed});

  final String text;

  /// How many songs it has, from a server that can also list what changed
  /// since [text].
  final int? total;

  /// How many of them changed since the mark it was asked about.
  final int? changed;
}

/// Which part of a library a sync reads, and where the songs go.
class LibraryReading {
  const LibraryReading({
    required this.onBatch,
    this.traffic,
    this.from,
    this.since,
  });

  /// Saves the songs of [LibraryBatch]. False ends the reading.
  final Future<bool> Function(LibraryBatch batch) onBatch;

  final SyncTraffic? traffic;

  /// The position a batch of an earlier reading came with, to go on from
  /// there.
  final String? from;

  /// The [LibraryMark.text] to read only the changes since.
  final String? since;
}

class LibraryBatch {
  const LibraryBatch(this.tracks, {this.position, this.upTo});

  final List<Track> tracks;

  /// Where a later reading can go on from, if it can.
  final String? position;

  /// How many of the songs read come before [position], when some came from
  /// past it.
  final int? upTo;
}

/// How a reading that went through ended.
class LibraryRead {
  const LibraryRead({
    this.skipped = 0,
    this.capped = false,
    this.moved = false,
  });

  /// Entries too broken to read.
  final int skipped;

  /// It stopped at the page cap: there may be more.
  final bool capped;

  /// Songs moved about in the server's list meanwhile, so some may never have
  /// come.
  final bool moved;
}
