import 'dart:convert';
import 'dart:typed_data';

import '../models/track.dart';
import '../native/api/downloads.dart' as rust;

/// A reference to a single offline-cached track: which track it is, the file
/// that holds its downloaded bytes (when there is one), and the small bits of
/// metadata the cache manager needs to clean up intelligently.
///
/// Security invariant: this is *persisted* metadata, so it must never carry a
/// secret. [trackId] is the non-secret catalog id, and [fileName] is derived
/// from it - never from an access token or an authenticated URL. [sourceType]
/// is the track's non-secret URI scheme (e.g. `jellyfin`, `file`), never the
/// full URL. Do not add the streaming/download URL, a Jellyfin token, or any
/// credential to this record.
class CachedTrack {
  const CachedTrack({
    required this.trackId,
    this.fileName,
    this.sourceType,
    this.sizeBytes = 0,
    this.cachedAt,
    this.lastAccessedAt,
    this.pinned = false,
    this.preloaded = false,
    this.origin,
  });

  /// The catalog id of the cached track.
  final String trackId;

  /// The cache file holding the downloaded bytes, relative to the offline
  /// directory - or `null` for an on-device track that is already local and so
  /// has no managed copy of its own.
  final String? fileName;

  /// The non-secret URI scheme the track came from (`jellyfin`, `file`, …),
  /// kept so the cache can show/group by source. Never the full URL.
  final String? sourceType;

  /// The size of the managed cache file in bytes, captured at download time.
  /// `0` for an on-device track (no managed bytes), so only app-managed
  /// downloads count toward the cache budget.
  final int sizeBytes;

  /// When the bytes were first cached. `null` for legacy/on-device records.
  final DateTime? cachedAt;

  /// When the track was last played from cache - the signal least-recently-used
  /// eviction sorts on. `null` means never accessed (treated as oldest).
  final DateTime? lastAccessedAt;

  /// Whether the user pinned this track ("Keep offline"). Pinned tracks are
  /// never evicted automatically and survive "clear unpinned".
  final bool pinned;

  /// Whether this entry was *auto-preloaded* (prefetched ahead of play) rather
  /// than explicitly downloaded by the user. Preloaded entries count toward the
  /// cache budget but never appear as user downloads, and are evicted before any
  /// user download when space is needed (see
  /// native/linthra_core/src/cache_eviction.rs). Cleared when the user
  /// explicitly downloads the same track, promoting it.
  final bool preloaded;

  /// The server these bytes came from, for a provider whose ids only mean
  /// something on the server that issued them (a Plex ratingKey: `101` on
  /// another server is another song). The copy only ever stands in for its
  /// track while that server is the one connected (see
  /// `OfflineCopyOrigins`). The server's non-secret identity (a Plex
  /// `machineIdentifier`, a hash of a Subsonic server's address), never an
  /// address or a credential. `null` for every other provider, and for a
  /// copy saved before this was recorded.
  final String? origin;

  /// Whether this record points at app-managed downloaded bytes (vs. an
  /// on-device track that is merely marked available offline).
  bool get isManaged => fileName != null && fileName!.isNotEmpty;

  /// Whether a managed file of [size] bytes can hold this whole download:
  /// never an empty one, nor one shorter than [sizeBytes], the size it had
  /// when it was saved. Cut short or emptied since, it would stop part way
  /// through, or never start.
  bool isWholeAt(int size) => size > 0 && size >= sizeBytes;

  /// The provider-aware cache identity - the source scheme plus the catalog id -
  /// so two providers that expose the same catalog id (a Plex ratingKey `101`
  /// and a Subsonic id `101`) never share a cache slot, file, or eviction
  /// decision. The shared cache keys on this, never on the bare [trackId].
  String get cacheKey => cacheKeyFor(sourceType, trackId);

  /// Builds a [cacheKey] from a raw `(sourceType, trackId)` pair, so a live
  /// track (which has no [CachedTrack] yet) keys exactly the way a persisted
  /// entry keys itself. The NUL separator can't occur in a scheme or an id, so
  /// the pair is unambiguous.
  static String cacheKeyFor(String? sourceType, String trackId) =>
      '${sourceType ?? ''}${String.fromCharCode(_keySeparator)}$trackId';

  /// The [cacheKey] a live catalog [track] maps to - the same `(sourceType,
  /// trackId)` identity a persisted entry keys itself by, so a caller can join a
  /// [Track] to its cache state (status, progress, the downloaded/offline sets)
  /// without the bare-id collision two providers' same-id copies (`jellyfin:101`
  /// vs `subsonic:101`) would cause. Mirrors the repository's internal key, so a
  /// live track and a persisted entry for it land on exactly the same key.
  static String cacheKeyForTrack(Track track) =>
      cacheKeyFor(schemeOf(track.uri), track.id);

  /// The non-secret URI scheme of [uri] (`jellyfin`, `file`, …), lowercased, or
  /// `null` when it has none - the `sourceType` half of a [cacheKey].
  static String? schemeOf(String uri) {
    final int colon = uri.indexOf(':');
    if (colon <= 0) return null;
    final String scheme = uri.substring(0, colon).toLowerCase();
    return scheme.isEmpty ? null : scheme;
  }

  /// Separator between scheme and id in a [cacheKey]: NUL, which can't occur in
  /// a URI scheme or a catalog id, so the `(scheme, id)` pair is unambiguous.
  static const int _keySeparator = 0;

  CachedTrack copyWith({
    String? fileName,
    String? sourceType,
    int? sizeBytes,
    DateTime? cachedAt,
    DateTime? lastAccessedAt,
    bool? pinned,
    bool? preloaded,
    String? origin,
  }) {
    return CachedTrack(
      trackId: trackId,
      fileName: fileName ?? this.fileName,
      sourceType: sourceType ?? this.sourceType,
      sizeBytes: sizeBytes ?? this.sizeBytes,
      cachedAt: cachedAt ?? this.cachedAt,
      lastAccessedAt: lastAccessedAt ?? this.lastAccessedAt,
      pinned: pinned ?? this.pinned,
      preloaded: preloaded ?? this.preloaded,
      origin: origin ?? this.origin,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'trackId': trackId,
        if (isManaged) 'fileName': fileName,
        if (sourceType != null && sourceType!.isNotEmpty)
          'sourceType': sourceType,
        if (sizeBytes > 0) 'sizeBytes': sizeBytes,
        if (cachedAt != null) 'cachedAt': cachedAt!.millisecondsSinceEpoch,
        if (lastAccessedAt != null)
          'lastAccessedAt': lastAccessedAt!.millisecondsSinceEpoch,
        if (pinned) 'pinned': true,
        if (preloaded) 'preloaded': true,
        if (origin != null && origin!.isNotEmpty) 'origin': origin,
      };

  /// Rebuilds a record from [toJson] output, or returns `null` when the track
  /// id is missing (a corrupt entry), so one bad record can't break loading.
  /// Records written by an earlier version (id + file name only) load cleanly:
  /// the new fields fall back to their defaults.
  ///
  /// Never throws. A track id, file name or source of another type than a
  /// string can't say which track or file the record is for, so the record is
  /// dropped like one with no id. A date that isn't one (out of [DateTime]'s
  /// range) only loses the date.
  ///
  /// Read in the Rust core (native/linthra_core/src/download_records.rs),
  /// the same reader the saved document goes through.
  static CachedTrack? fromJson(Map<String, dynamic> json) {
    final List<CachedTrack> read =
        readDownloadRecords(jsonEncode(<Object?>[json])).records;
    return read.isEmpty ? null : read.single;
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is CachedTrack &&
          other.trackId == trackId &&
          other.fileName == fileName &&
          other.sourceType == sourceType &&
          other.sizeBytes == sizeBytes &&
          other.cachedAt == cachedAt &&
          other.lastAccessedAt == lastAccessedAt &&
          other.pinned == pinned &&
          other.preloaded == preloaded &&
          other.origin == origin);

  @override
  int get hashCode => Object.hash(
        trackId,
        fileName,
        sourceType,
        sizeBytes,
        cachedAt,
        lastAccessedAt,
        pinned,
        preloaded,
        origin,
      );
}

/// Durable storage for the tracks that are available offline.
///
/// This is the *persistence seam* under [DownloadRepository]: it knows nothing
/// about download policy, connectivity, or the transient queued/downloading
/// states - only which tracks are cached and the metadata the cache manager
/// cleans up by (file, size, timestamps, pinned). Splitting it out keeps the
/// download lifecycle (policy) in one place while letting the backing store
/// swap freely (in-memory for tests, key/value in the app, a SQLite
/// table once downloads also track byte progress).
abstract interface class DownloadStore {
  /// The tracks currently cached for offline use.
  Future<List<CachedTrack>> loadDownloads();

  /// Replaces the persisted set with [downloads]. Throws when it couldn't be
  /// written (a [DownloadStoreWriteException] for a full disk), leaving the
  /// last saved set as it was.
  Future<void> saveDownloads(List<CachedTrack> downloads);
}

/// What a [DownloadStore]'s records were read from.
enum DownloadRecordsSource {
  /// No records document at all: nothing saved yet, or preferences that came
  /// back empty, which can't be told from preferences that couldn't be read.
  none,

  /// A document read in full, even an empty one.
  readable,

  /// A document that couldn't be read in full, as the live records or set
  /// aside. Any file in the offline folder may then be one it names, so none
  /// of them can be told apart from an abandoned one.
  unreadable,
}

/// A [DownloadStore] that keeps a records document it couldn't read in full
/// aside, rather than writing the next save over it.
abstract interface class UnreadableDownloadRecords {
  /// What the records come from now.
  Future<DownloadRecordsSource> recordsSource();

  /// Drops a document set aside. Only for once the listener has cleared every
  /// download: what it named is theirs to be rid of then. Throws a
  /// [DownloadStoreWriteException] when it couldn't be dropped.
  Future<void> releaseUnreadableRecords();
}

/// Thrown by [DownloadStore.saveDownloads] when the set couldn't be written.
class DownloadStoreWriteException implements Exception {
  const DownloadStoreWriteException();

  @override
  String toString() => 'The offline download records could not be saved.';
}

/// The records in a saved records document, and whether every entry in it
/// was one: read in the Rust core (native/linthra_core/src/download_records.rs).
/// One bad record can't break loading, it is left out; a document that isn't
/// a JSON list reads as no records, and not readable.
({List<CachedTrack> records, bool readable}) readDownloadRecords(String raw) {
  final rust.DownloadRecords read = rust.readDownloadRecords(raw: raw);
  return (
    records: <CachedTrack>[
      for (final rust.DownloadRecord r in read.records)
        CachedTrack(
          trackId: _text(r.trackId),
          fileName: _optText(r.fileName),
          sourceType: _optText(r.sourceType),
          sizeBytes: r.sizeBytes,
          cachedAt: _date(r.cachedAtMs),
          lastAccessedAt: _date(r.lastAccessedMs),
          pinned: r.pinned,
          preloaded: r.preloaded,
          origin: _optText(r.origin),
        ),
    ],
    readable: read.readable,
  );
}

String _text(Uint16List units) => String.fromCharCodes(units);

String? _optText(Uint16List? units) =>
    units == null ? null : String.fromCharCodes(units);

DateTime? _date(int? ms) =>
    ms == null ? null : DateTime.fromMillisecondsSinceEpoch(ms);
