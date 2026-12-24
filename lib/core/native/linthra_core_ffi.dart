/// Raw bindings to the Rust core's C ABI (native/linthra_core/src/ffi.rs).
///
/// Written by hand rather than generated: the surface is small, and keeping it
/// beside the Rust file it mirrors makes the boundary easy to review. Change
/// both together, and bump `ABI_VERSION` there and [linthraCoreAbiVersion]'s
/// expected value in linthra_core.dart.
///
/// Nothing outside lib/core/native/ should import this file: the functions take
/// raw pointers. Use [NativeSearchIndex] (linthra_core.dart) instead.
@DefaultAsset('package:linthra/linthra_core')
library;

import 'dart:ffi';

import 'package:ffi/ffi.dart';

/// `IndexBuilder` on the Rust side.
final class LinthraIndexBuilder extends Opaque {}

/// `LibraryIndex` on the Rust side.
final class LinthraIndex extends Opaque {}

/// `SearchResults` on the Rust side.
final class LinthraSearchResults extends Opaque {}

/// Status codes returned by [linthraIndexBuilderAdd].
abstract final class LinthraStatus {
  static const int ok = 0;
  static const int nullArgument = 1;
  static const int invalidUtf8 = 2;

  /// The call panicked and was stopped at the boundary (see `guard` in
  /// native/linthra_core/src/ffi.rs). A rule's entry point answers its own
  /// panic with a safe answer (`fail_safe`), so this or its "no answer"
  /// (null, or a code its caller reads as none) means that panicked too.
  static const int panic = 3;
}

/// What an `i64` entry point that counts (the CD table of contents) answers
/// when it panicked: `i64::MIN`, below every count and every "refused".
const int linthraPanicCount = -0x8000000000000000;

@Native<Uint32 Function()>(symbol: 'linthra_core_abi_version', isLeaf: true)
external int linthraCoreAbiVersion();

@Native<Pointer<LinthraIndexBuilder> Function()>(
  symbol: 'linthra_index_builder_new',
)
external Pointer<LinthraIndexBuilder> linthraIndexBuilderNew();

@Native<
    Int32 Function(
      Pointer<LinthraIndexBuilder>,
      Pointer<Utf8>,
      Pointer<Utf8>,
      Pointer<Utf8>,
      Pointer<Utf8>,
      Pointer<Utf8>,
      Pointer<Utf8>,
    )>(symbol: 'linthra_index_builder_add')
external int linthraIndexBuilderAdd(
  Pointer<LinthraIndexBuilder> builder,
  Pointer<Utf8> id,
  Pointer<Utf8> title,
  Pointer<Utf8> artist,
  Pointer<Utf8> album,
  Pointer<Utf8> albumArtist,
  Pointer<Utf8> provider,
);

@Native<Pointer<LinthraIndex> Function(Pointer<LinthraIndexBuilder>)>(
  symbol: 'linthra_index_builder_finish',
)
external Pointer<LinthraIndex> linthraIndexBuilderFinish(
  Pointer<LinthraIndexBuilder> builder,
);

@Native<Void Function(Pointer<LinthraIndexBuilder>)>(
  symbol: 'linthra_index_builder_free',
)
external void linthraIndexBuilderFree(Pointer<LinthraIndexBuilder> builder);

@Native<Size Function(Pointer<LinthraIndex>)>(
  symbol: 'linthra_index_len',
  isLeaf: true,
)
external int linthraIndexLen(Pointer<LinthraIndex> index);

@Native<Void Function(Pointer<LinthraIndex>)>(symbol: 'linthra_index_free')
external void linthraIndexFree(Pointer<LinthraIndex> index);

@Native<
    Pointer<LinthraSearchResults> Function(
      Pointer<LinthraIndex>,
      Pointer<Utf8>,
      Size,
    )>(symbol: 'linthra_index_search')
external Pointer<LinthraSearchResults> linthraIndexSearch(
  Pointer<LinthraIndex> index,
  Pointer<Utf8> query,
  int limit,
);

@Native<Size Function(Pointer<LinthraSearchResults>)>(
  symbol: 'linthra_search_results_len',
  isLeaf: true,
)
external int linthraSearchResultsLen(Pointer<LinthraSearchResults> results);

@Native<Pointer<Utf8> Function(Pointer<LinthraSearchResults>, Size)>(
  symbol: 'linthra_search_results_id',
  isLeaf: true,
)
external Pointer<Utf8> linthraSearchResultsId(
  Pointer<LinthraSearchResults> results,
  int position,
);

@Native<Void Function(Pointer<LinthraSearchResults>)>(
  symbol: 'linthra_search_results_free',
)
external void linthraSearchResultsFree(Pointer<LinthraSearchResults> results);

/// `MatchResults` on the Rust side.
final class LinthraMatchResults extends Opaque {}

@Native<
    Pointer<LinthraMatchResults> Function(
        Pointer<LinthraIndex>, Pointer<Utf8>)>(symbol: 'linthra_index_match')
external Pointer<LinthraMatchResults> linthraIndexMatch(
  Pointer<LinthraIndex> index,
  Pointer<Utf8> query,
);

@Native<Size Function(Pointer<LinthraMatchResults>)>(
  symbol: 'linthra_match_results_len',
  isLeaf: true,
)
external int linthraMatchResultsLen(Pointer<LinthraMatchResults> results);

@Native<Pointer<Uint32> Function(Pointer<LinthraMatchResults>)>(
  symbol: 'linthra_match_results_positions',
  isLeaf: true,
)
external Pointer<Uint32> linthraMatchResultsPositions(
  Pointer<LinthraMatchResults> results,
);

@Native<Void Function(Pointer<LinthraMatchResults>)>(
  symbol: 'linthra_match_results_free',
)
external void linthraMatchResultsFree(Pointer<LinthraMatchResults> results);

/// `GroupingResult` on the Rust side
/// (native/linthra_core/src/ffi/library_grouping.rs).
final class LinthraGroupingResult extends Opaque {}

/// `LibraryGroupsView` on the Rust side: borrowed arrays, valid until the
/// [LinthraGroupingResult] they came from is freed.
final class LinthraLibraryGroupsView extends Struct {
  @Size()
  external int albumCount;

  @Size()
  external int artistCount;

  external Pointer<Uint8> ids;

  /// `albumCount + 1` offsets into [ids].
  external Pointer<Uint32> albumIds;

  /// `artistCount + 1` offsets into [ids].
  external Pointer<Uint32> artistIds;

  /// [LinthraGrouping.albumFields] values per album.
  external Pointer<Uint32> albumFields;

  /// [LinthraGrouping.artistFields] values per artist.
  external Pointer<Uint32> artistFields;

  external Pointer<Uint32> trackAlbum;

  external Pointer<Uint32> trackArtist;
}

/// Constants of the grouping ABI, as in
/// native/linthra_core/src/ffi/library_grouping.rs.
abstract final class LinthraGrouping {
  /// A track index that names no track.
  static const int noTrack = 0xFFFFFFFF;

  /// Title track, album artist track, artist track, track count.
  static const int albumFields = 4;

  /// Name track, album count, track count.
  static const int artistFields = 3;
}

// Not a leaf call: a large catalog takes long enough that it should not hold
// up the garbage collector.
@Native<
    Pointer<LinthraGroupingResult> Function(
      Pointer<Uint8>,
      Size,
      Pointer<Uint32>,
      Size,
    )>(symbol: 'linthra_library_group')
external Pointer<LinthraGroupingResult> linthraLibraryGroup(
  Pointer<Uint8> text,
  int textLength,
  Pointer<Uint32> spans,
  int count,
);

@Native<LinthraLibraryGroupsView Function(Pointer<LinthraGroupingResult>)>(
  symbol: 'linthra_grouping_result_view',
  isLeaf: true,
)
external LinthraLibraryGroupsView linthraGroupingResultView(
  Pointer<LinthraGroupingResult> result,
);

@Native<Void Function(Pointer<LinthraGroupingResult>)>(
  symbol: 'linthra_grouping_result_free',
  isLeaf: true,
)
external void linthraGroupingResultFree(Pointer<LinthraGroupingResult> result);

/// `QueueEditResult` on the Rust side (native/linthra_core/src/ffi/queue.rs).
final class LinthraQueueEditResult extends Opaque {}

/// [linthraQueueMove]'s answers besides a position.
abstract final class LinthraQueueMove {
  static const int none = -1;
  static const int invalid = -2;
}

@Native<Int64 Function(Int64, Int64, Uint8, Int64)>(
  symbol: 'linthra_queue_move',
  isLeaf: true,
)
external int linthraQueueMove(int length, int current, int move, int index);

@Native<
    Pointer<LinthraQueueEditResult> Function(
      Uint8,
      Int64,
      Int64,
      Uint64,
      Pointer<Int64>,
      Size,
      Int64,
      Bool,
      Pointer<Int64>,
      Size,
      Pointer<Uint8>,
      Pointer<Uint8>,
    )>(symbol: 'linthra_queue_edit', isLeaf: true)
external Pointer<LinthraQueueEditResult> linthraQueueEdit(
  int op,
  int a,
  int b,
  int seed,
  Pointer<Int64> ids,
  int length,
  int current,
  bool hasOriginal,
  Pointer<Int64> original,
  int originalLength,
  Pointer<Uint8> removed,
  Pointer<Uint8> removedOriginal,
);

@Native<Bool Function(Pointer<LinthraQueueEditResult>)>(
  symbol: 'linthra_queue_edit_changed',
  isLeaf: true,
)
external bool linthraQueueEditChanged(Pointer<LinthraQueueEditResult> result);

@Native<Size Function(Pointer<LinthraQueueEditResult>)>(
  symbol: 'linthra_queue_edit_len',
  isLeaf: true,
)
external int linthraQueueEditLen(Pointer<LinthraQueueEditResult> result);

@Native<Pointer<Int64> Function(Pointer<LinthraQueueEditResult>)>(
  symbol: 'linthra_queue_edit_ids',
  isLeaf: true,
)
external Pointer<Int64> linthraQueueEditIds(
  Pointer<LinthraQueueEditResult> result,
);

@Native<Pointer<Int64> Function(Pointer<LinthraQueueEditResult>)>(
  symbol: 'linthra_queue_edit_sources',
  isLeaf: true,
)
external Pointer<Int64> linthraQueueEditSources(
  Pointer<LinthraQueueEditResult> result,
);

@Native<Int64 Function(Pointer<LinthraQueueEditResult>)>(
  symbol: 'linthra_queue_edit_current',
  isLeaf: true,
)
external int linthraQueueEditCurrent(Pointer<LinthraQueueEditResult> result);

@Native<Bool Function(Pointer<LinthraQueueEditResult>)>(
  symbol: 'linthra_queue_edit_has_original',
  isLeaf: true,
)
external bool linthraQueueEditHasOriginal(
  Pointer<LinthraQueueEditResult> result,
);

@Native<Size Function(Pointer<LinthraQueueEditResult>)>(
  symbol: 'linthra_queue_edit_original_len',
  isLeaf: true,
)
external int linthraQueueEditOriginalLen(
  Pointer<LinthraQueueEditResult> result,
);

@Native<Pointer<Int64> Function(Pointer<LinthraQueueEditResult>)>(
  symbol: 'linthra_queue_edit_original_ids',
  isLeaf: true,
)
external Pointer<Int64> linthraQueueEditOriginalIds(
  Pointer<LinthraQueueEditResult> result,
);

@Native<Pointer<Int64> Function(Pointer<LinthraQueueEditResult>)>(
  symbol: 'linthra_queue_edit_original_sources',
  isLeaf: true,
)
external Pointer<Int64> linthraQueueEditOriginalSources(
  Pointer<LinthraQueueEditResult> result,
);

@Native<Void Function(Pointer<LinthraQueueEditResult>)>(
  symbol: 'linthra_queue_edit_free',
  isLeaf: true,
)
external void linthraQueueEditFree(Pointer<LinthraQueueEditResult> result);

/// The record layouts and answer bits of the incremental scan's two calls
/// (native/linthra_core/src/ffi/scan_plan.rs).
abstract final class LinthraScanPlan {
  /// `[stamp known, size, mtime]`.
  static const int fileFields = 3;

  /// `[present, stamp known, size, mtime, cue size known, cue size, cue
  /// mtime known, cue mtime, artwork missing]`.
  static const int indexedFields = 9;

  /// `[sheet stamp known, size, mtime]` then an indexed row.
  static const int cueFields = 3 + indexedFields;

  static const int keep = 1;
  static const int stamp = 2;
  static const int vanished = 4;
  static const int reused = 8;
}

@Native<
    Int32 Function(Pointer<Int64>, Pointer<Int64>, Pointer<Int64>, Size, Bool)>(
  symbol: 'linthra_scan_plan',
  isLeaf: true,
)
external int linthraScanPlan(
  Pointer<Int64> file,
  Pointer<Int64> indexed,
  Pointer<Int64> cue,
  int cueCount,
  bool readUnchanged,
);

@Native<
    Int32 Function(
      Pointer<Int64>,
      Pointer<Int64>,
      Pointer<Int64>,
      Size,
      Bool,
      Bool,
      Bool,
    )>(symbol: 'linthra_scan_settle', isLeaf: true)
external int linthraScanSettle(
  Pointer<Int64> file,
  Pointer<Int64> indexed,
  Pointer<Int64> cue,
  int cueCount,
  bool readUnchanged,
  bool hasTags,
  bool failed,
);

@Native<Uint8 Function(Uint8, Bool)>(
  symbol: 'linthra_track_end_action',
  isLeaf: true,
)
external int linthraTrackEndAction(int repeat, bool hasNext);

@Native<
    Int32 Function(
      Pointer<Uint8>,
      Size,
      Pointer<Uint8>,
      Size,
      Pointer<Uint8>,
      Pointer<Uint32>,
      Size,
      Pointer<Uint32>,
    )>(symbol: 'linthra_search_rank', isLeaf: true)
external int linthraSearchRank(
  Pointer<Uint8> query,
  int queryLength,
  Pointer<Uint8> text,
  int textLength,
  Pointer<Uint8> kinds,
  Pointer<Uint32> spans,
  int count,
  Pointer<Uint32> out,
);

/// `TagsResult` on the Rust side (native/linthra_core/src/ffi/tags.rs).
final class LinthraTagsResult extends Opaque {}

/// [linthraTagsStatus] values and [linthraTagsText] field indices, as in
/// native/linthra_core/src/ffi/tags.rs.
abstract final class LinthraTags {
  static const int read = 0;
  static const int notHandled = 1;
  static const int ioError = 2;

  /// Reading the file panicked: a malformed file the reader doesn't hold up
  /// against. It counts as one that could not be read.
  static const int panicked = 3;

  static const int title = 0;
  static const int artist = 1;
  static const int albumArtist = 2;
  static const int album = 3;
}

// Not a leaf call: it reads the file, which can take a while on a slow drive.
@Native<Pointer<LinthraTagsResult> Function(Pointer<Uint8>, Size, Bool)>(
  symbol: 'linthra_tags_read',
)
external Pointer<LinthraTagsResult> linthraTagsRead(
  Pointer<Uint8> path,
  int pathLength,
  bool withCover,
);

@Native<Uint8 Function(Pointer<LinthraTagsResult>)>(
  symbol: 'linthra_tags_status',
  isLeaf: true,
)
external int linthraTagsStatus(Pointer<LinthraTagsResult> result);

@Native<
    Pointer<Uint8> Function(Pointer<LinthraTagsResult>, Uint8,
        Pointer<Size>)>(symbol: 'linthra_tags_text', isLeaf: true)
external Pointer<Uint8> linthraTagsText(
  Pointer<LinthraTagsResult> result,
  int field,
  Pointer<Size> length,
);

@Native<Int64 Function(Pointer<LinthraTagsResult>)>(
  symbol: 'linthra_tags_track_number',
  isLeaf: true,
)
external int linthraTagsTrackNumber(Pointer<LinthraTagsResult> result);

@Native<Int64 Function(Pointer<LinthraTagsResult>)>(
  symbol: 'linthra_tags_disc_number',
  isLeaf: true,
)
external int linthraTagsDiscNumber(Pointer<LinthraTagsResult> result);

@Native<Int64 Function(Pointer<LinthraTagsResult>)>(
  symbol: 'linthra_tags_duration_micros',
  isLeaf: true,
)
external int linthraTagsDurationMicros(Pointer<LinthraTagsResult> result);

@Native<Pointer<Uint8> Function(Pointer<LinthraTagsResult>, Pointer<Size>)>(
  symbol: 'linthra_tags_cover',
  isLeaf: true,
)
external Pointer<Uint8> linthraTagsCover(
  Pointer<LinthraTagsResult> result,
  Pointer<Size> length,
);

@Native<Void Function(Pointer<LinthraTagsResult>)>(
  symbol: 'linthra_tags_free',
  isLeaf: true,
)
external void linthraTagsFree(Pointer<LinthraTagsResult> result);

// The player's rules (native/linthra_core/src/ffi/playback_rules.rs). Codes
// are numbered like the Dart enums; 255 (or 0xFFFF) is a code Rust didn't know.

@Native<Uint8 Function(Pointer<Uint8>, Size)>(
  symbol: 'linthra_playback_classify_error',
  isLeaf: true,
)
external int linthraPlaybackClassifyError(Pointer<Uint8> text, int length);

@Native<Uint16 Function(Uint8)>(
  symbol: 'linthra_playback_failure_for_resolution',
  isLeaf: true,
)
external int linthraPlaybackFailureForResolution(int kind);

@Native<Uint16 Function(Uint8)>(
  symbol: 'linthra_playback_failure_for_interruption',
  isLeaf: true,
)
external int linthraPlaybackFailureForInterruption(int kind);

@Native<
    Uint8 Function(
      Uint8,
      Uint32,
      Bool,
      Uint8,
      Uint64,
      Uint64,
      Uint64,
      Uint32,
      Pointer<Uint64>,
    )>(symbol: 'linthra_playback_recovery_decide', isLeaf: true)
external int linthraPlaybackRecoveryDecide(
  int kind,
  int failuresBefore,
  bool retrySpent,
  int next,
  int retryDelayMs,
  int advanceDelayMs,
  int maxAdvanceDelayMs,
  int maxConsecutiveFailures,
  Pointer<Uint64> delayMs,
);

@Native<Uint8 Function(Bool, Uint8)>(
  symbol: 'linthra_playback_focus_action',
  isLeaf: true,
)
external int linthraPlaybackFocusAction(bool begin, int interruption);

@Native<
    Uint16 Function(Uint8, Uint8, Uint8, Pointer<Uint8>, Size,
        Pointer<Size>)>(symbol: 'linthra_audio_focus_step', isLeaf: true)
external int linthraAudioFocusStep(
  int state,
  int event,
  int context,
  Pointer<Uint8> steps,
  int capacity,
  Pointer<Size> count,
);

// Stream recovery (native/linthra_core/src/ffi/stream_recovery.rs). Times are
// microseconds; a missing last position is the smallest Int64.

@Native<Bool Function(Uint32, Uint32, Bool)>(
  symbol: 'linthra_reconnect_claim',
  isLeaf: true,
)
external bool linthraReconnectClaim(int spent, int max, bool retryable);

@Native<
    Uint8 Function(Uint32, Pointer<Int64>, Pointer<Int64>, Int64, Bool,
        Int64)>(symbol: 'linthra_reconnect_progress', isLeaf: true)
external int linthraReconnectProgress(
  int spent,
  Pointer<Int64> playedUs,
  Pointer<Int64> lastUs,
  int positionUs,
  bool counting,
  int refillAfterUs,
);

@Native<Uint8 Function(Uint8, Bool, Bool, Uint8, Int64, Int64)>(
  symbol: 'linthra_source_end',
  isLeaf: true,
)
external int linthraSourceEnd(
  int gone,
  bool engineReportsFailureAsIdle,
  bool stream,
  int status,
  int positionUs,
  int durationUs,
);

@Native<Uint8 Function(Uint8, Uint8, Bool)>(
  symbol: 'linthra_watchdog_arms',
  isLeaf: true,
)
external int linthraWatchdogArms(int reported, int current, bool hasPlayed);

@Native<Uint8 Function(Uint8, Bool, Bool)>(
  symbol: 'linthra_watchdog_fails',
  isLeaf: true,
)
external int linthraWatchdogFails(
  int current,
  bool recoveryUnderway,
  bool hasTrack,
);

/// `UnifyResult` on the Rust side (native/linthra_core/src/ffi/track_unifier.rs).
final class LinthraUnifyResult extends Opaque {}

@Native<
    Pointer<LinthraUnifyResult> Function(
      Pointer<Uint8>,
      Size,
      Pointer<Uint32>,
      Pointer<Uint32>,
      Pointer<Uint32>,
      Pointer<Int64>,
      Pointer<Int64>,
      Pointer<Int64>,
      Size,
    )>(symbol: 'linthra_unify_tracks')
external Pointer<LinthraUnifyResult> linthraUnifyTracks(
  Pointer<Uint8> text,
  int textLength,
  Pointer<Uint32> spans,
  Pointer<Uint32> sources,
  Pointer<Uint32> ranks,
  Pointer<Int64> durations,
  Pointer<Int64> trackNumbers,
  Pointer<Int64> discNumbers,
  int count,
);

@Native<Size Function(Pointer<LinthraUnifyResult>)>(
  symbol: 'linthra_unify_rows',
  isLeaf: true,
)
external int linthraUnifyRows(Pointer<LinthraUnifyResult> result);

@Native<Pointer<Uint32> Function(Pointer<LinthraUnifyResult>)>(
  symbol: 'linthra_unify_starts',
  isLeaf: true,
)
external Pointer<Uint32> linthraUnifyStarts(Pointer<LinthraUnifyResult> result);

@Native<Pointer<Uint32> Function(Pointer<LinthraUnifyResult>)>(
  symbol: 'linthra_unify_indices',
  isLeaf: true,
)
external Pointer<Uint32> linthraUnifyIndices(
  Pointer<LinthraUnifyResult> result,
);

@Native<Pointer<Uint32> Function(Pointer<LinthraUnifyResult>)>(
  symbol: 'linthra_unify_album_from',
  isLeaf: true,
)
external Pointer<Uint32> linthraUnifyAlbumFrom(
  Pointer<LinthraUnifyResult> result,
);

/// `NO_ALBUM` on the Rust side: a track that keeps its own album.
const int linthraUnifyNoAlbum = 0xFFFFFFFF;

@Native<Void Function(Pointer<LinthraUnifyResult>)>(
  symbol: 'linthra_unify_free',
  isLeaf: true,
)
external void linthraUnifyFree(Pointer<LinthraUnifyResult> result);

/// `Sorted` on the Rust side (native/linthra_core/src/ffi/song_sort.rs).
final class LinthraSongSort extends Opaque {}

@Native<
    Pointer<LinthraSongSort> Function(
      Pointer<Uint8>,
      Size,
      Pointer<Uint32>,
      Pointer<Int64>,
      Pointer<Int64>,
      Pointer<Int64>,
      Size,
      Size,
      Uint8,
      Bool,
    )>(symbol: 'linthra_song_sort')
external Pointer<LinthraSongSort> linthraSongSort(
  Pointer<Uint8> text,
  int textLength,
  Pointer<Uint32> spans,
  Pointer<Int64> discs,
  Pointer<Int64> tracks,
  Pointer<Int64> added,
  int count,
  int catalogCount,
  int field,
  bool descending,
);

@Native<Pointer<Uint32> Function(Pointer<LinthraSongSort>)>(
  symbol: 'linthra_song_sort_order',
  isLeaf: true,
)
external Pointer<Uint32> linthraSongSortOrder(Pointer<LinthraSongSort> result);

@Native<Pointer<Uint8> Function(Pointer<LinthraSongSort>)>(
  symbol: 'linthra_song_sort_sections',
  isLeaf: true,
)
external Pointer<Uint8> linthraSongSortSections(
  Pointer<LinthraSongSort> result,
);

@Native<Void Function(Pointer<LinthraSongSort>)>(
  symbol: 'linthra_song_sort_free',
  isLeaf: true,
)
external void linthraSongSortFree(Pointer<LinthraSongSort> result);

/// `ReconcileResult` on the Rust side
/// (native/linthra_core/src/ffi/local_reconcile.rs).
final class LinthraReconcileResult extends Opaque {}

// Not a leaf call: a scan reconciles the whole local catalog.
@Native<
    Pointer<LinthraReconcileResult> Function(
      Pointer<Uint8>,
      Size,
      Pointer<Uint32>,
      Pointer<Int64>,
      Pointer<Int64>,
      Pointer<Uint8>,
      Size,
      Size,
    )>(symbol: 'linthra_local_reconcile')
external Pointer<LinthraReconcileResult> linthraLocalReconcile(
  Pointer<Uint8> text,
  int textLength,
  Pointer<Uint32> spans,
  Pointer<Int64> durations,
  Pointer<Int64> trackNumbers,
  Pointer<Uint8> refreshed,
  int previousCount,
  int count,
);

@Native<Size Function(Pointer<LinthraReconcileResult>)>(
  symbol: 'linthra_reconcile_move_count',
  isLeaf: true,
)
external int linthraReconcileMoveCount(Pointer<LinthraReconcileResult> result);

@Native<Pointer<Uint32> Function(Pointer<LinthraReconcileResult>)>(
  symbol: 'linthra_reconcile_moves',
  isLeaf: true,
)
external Pointer<Uint32> linthraReconcileMoves(
  Pointer<LinthraReconcileResult> result,
);

@Native<Size Function(Pointer<LinthraReconcileResult>)>(
  symbol: 'linthra_reconcile_removed_count',
  isLeaf: true,
)
external int linthraReconcileRemovedCount(
  Pointer<LinthraReconcileResult> result,
);

@Native<Pointer<Uint32> Function(Pointer<LinthraReconcileResult>)>(
  symbol: 'linthra_reconcile_removed',
  isLeaf: true,
)
external Pointer<Uint32> linthraReconcileRemoved(
  Pointer<LinthraReconcileResult> result,
);

@Native<Void Function(Pointer<LinthraReconcileResult>)>(
  symbol: 'linthra_reconcile_free',
  isLeaf: true,
)
external void linthraReconcileFree(Pointer<LinthraReconcileResult> result);

/// `CueText` on the Rust side (native/linthra_core/src/ffi/cue_sheet.rs).
final class LinthraCueText extends Opaque {}

/// `CueTracks` on the Rust side (native/linthra_core/src/ffi/cue_sheet.rs).
final class LinthraCueTracks extends Opaque {}

/// The field indices of [linthraCueField], as in
/// native/linthra_core/src/ffi/cue_sheet.rs.
abstract final class LinthraCueField {
  static const int file = 0;
  static const int title = 1;
  static const int performer = 2;
  static const int album = 3;
  static const int albumPerformer = 4;
}

@Native<Pointer<LinthraCueText> Function(Pointer<Uint8>, Size)>(
  symbol: 'linthra_cue_decode',
  isLeaf: true,
)
external Pointer<LinthraCueText> linthraCueDecode(
  Pointer<Uint8> bytes,
  int length,
);

@Native<Pointer<Uint16> Function(Pointer<LinthraCueText>, Pointer<Size>)>(
  symbol: 'linthra_cue_text',
  isLeaf: true,
)
external Pointer<Uint16> linthraCueText(
  Pointer<LinthraCueText> text,
  Pointer<Size> length,
);

@Native<Void Function(Pointer<LinthraCueText>)>(
  symbol: 'linthra_cue_text_free',
  isLeaf: true,
)
external void linthraCueTextFree(Pointer<LinthraCueText> text);

@Native<
    Pointer<LinthraCueTracks> Function(
      Pointer<Uint8>,
      Size,
      Pointer<Uint8>,
      Size,
    )>(symbol: 'linthra_cue_parse', isLeaf: true)
external Pointer<LinthraCueTracks> linthraCueParse(
  Pointer<Uint8> path,
  int pathLength,
  Pointer<Uint8> text,
  int length,
);

@Native<Size Function(Pointer<LinthraCueTracks>)>(
  symbol: 'linthra_cue_track_count',
  isLeaf: true,
)
external int linthraCueTrackCount(Pointer<LinthraCueTracks> tracks);

@Native<Int64 Function(Pointer<LinthraCueTracks>, Size)>(
  symbol: 'linthra_cue_number',
  isLeaf: true,
)
external int linthraCueNumber(Pointer<LinthraCueTracks> tracks, int index);

@Native<Int64 Function(Pointer<LinthraCueTracks>, Size)>(
  symbol: 'linthra_cue_start_ms',
  isLeaf: true,
)
external int linthraCueStartMs(Pointer<LinthraCueTracks> tracks, int index);

@Native<Int64 Function(Pointer<LinthraCueTracks>, Size, Pointer<Uint8>)>(
  symbol: 'linthra_cue_end_ms',
  isLeaf: true,
)
external int linthraCueEndMs(
  Pointer<LinthraCueTracks> tracks,
  int index,
  Pointer<Uint8> present,
);

@Native<
    Pointer<Uint8> Function(Pointer<LinthraCueTracks>, Size, Uint8,
        Pointer<Size>)>(symbol: 'linthra_cue_field', isLeaf: true)
external Pointer<Uint8> linthraCueField(
  Pointer<LinthraCueTracks> tracks,
  int index,
  int field,
  Pointer<Size> length,
);

@Native<Void Function(Pointer<LinthraCueTracks>)>(
  symbol: 'linthra_cue_tracks_free',
  isLeaf: true,
)
external void linthraCueTracksFree(Pointer<LinthraCueTracks> tracks);

/// `DocumentPlan` on the Rust side (native/linthra_core/src/ffi/documents.rs).
final class LinthraDocumentPlan extends Opaque {}

/// The texts per document and per sheet, and the fields of an entry, of
/// [linthraDocumentPlan], as in native/linthra_core/src/ffi/documents.rs.
abstract final class LinthraDocuments {
  static const int documentTexts = 4;
  static const int sheetTexts = 2;
  static const int entryFields = 6;
}

@Native<
    Pointer<LinthraDocumentPlan> Function(
      Pointer<Uint8>,
      Size,
      Pointer<Int64>,
      Size,
      Size,
      Bool,
    )>(symbol: 'linthra_document_plan', isLeaf: true)
external Pointer<LinthraDocumentPlan> linthraDocumentPlan(
  Pointer<Uint8> text,
  int textLength,
  Pointer<Int64> bounds,
  int documents,
  int sheets,
  bool splitBySheets,
);

@Native<Size Function(Pointer<LinthraDocumentPlan>)>(
  symbol: 'linthra_document_plan_count',
  isLeaf: true,
)
external int linthraDocumentPlanCount(Pointer<LinthraDocumentPlan> plan);

@Native<Bool Function(Pointer<LinthraDocumentPlan>, Size, Pointer<Int64>)>(
  symbol: 'linthra_document_entry',
  isLeaf: true,
)
external bool linthraDocumentEntry(
  Pointer<LinthraDocumentPlan> plan,
  int index,
  Pointer<Int64> out,
);

@Native<
    Pointer<Uint8> Function(Pointer<LinthraDocumentPlan>, Size, Uint8,
        Pointer<Size>)>(symbol: 'linthra_document_cue_field', isLeaf: true)
external Pointer<Uint8> linthraDocumentCueField(
  Pointer<LinthraDocumentPlan> plan,
  int index,
  int field,
  Pointer<Size> length,
);

@Native<Void Function(Pointer<LinthraDocumentPlan>)>(
  symbol: 'linthra_document_plan_free',
  isLeaf: true,
)
external void linthraDocumentPlanFree(Pointer<LinthraDocumentPlan> plan);

@Native<Uint8 Function(Bool, Bool, Bool, Uint8)>(
  symbol: 'linthra_track_availability',
  isLeaf: true,
)
external int linthraTrackAvailability(
  bool isRemote,
  bool hasOfflineCopy,
  bool isExplicitDownload,
  int availability,
);

// A leaf call: two tracks, no allocation on the Rust side.
@Native<
    Uint8 Function(
      Pointer<Uint8>,
      Size,
      Pointer<Uint32>,
      Pointer<Uint32>,
      Pointer<Int64>,
      Pointer<Int64>,
    )>(symbol: 'linthra_is_current_track', isLeaf: true)
external int linthraIsCurrentTrack(
  Pointer<Uint8> text,
  int textLength,
  Pointer<Uint32> spans,
  Pointer<Uint32> sources,
  Pointer<Int64> durations,
  Pointer<Int64> trackNumbers,
);

/// `CdText` on the Rust side (native/linthra_core/src/ffi/optical.rs).
final class LinthraCdText extends Opaque {}

/// The lists of [linthraCdTextCount], as in
/// native/linthra_core/src/ffi/optical.rs.
abstract final class LinthraCdTextList {
  static const int titles = 0;
  static const int performers = 1;
}

/// The length of every MusicBrainz disc id [linthraCdDiscId] writes.
const int linthraDiscIdLength = 28;

@Native<Pointer<LinthraCdText> Function(Pointer<Uint8>, Size)>(
  symbol: 'linthra_cd_text',
  isLeaf: true,
)
external Pointer<LinthraCdText> linthraCdText(Pointer<Uint8> bytes, int length);

@Native<Size Function(Pointer<LinthraCdText>, Uint8)>(
  symbol: 'linthra_cd_text_count',
  isLeaf: true,
)
external int linthraCdTextCount(Pointer<LinthraCdText> text, int list);

@Native<Uint32 Function(Pointer<LinthraCdText>, Uint8, Size)>(
  symbol: 'linthra_cd_text_item',
  isLeaf: true,
)
external int linthraCdTextItem(Pointer<LinthraCdText> text, int list, int i);

@Native<
    Pointer<Uint8> Function(Pointer<LinthraCdText>, Uint8, Size,
        Pointer<Size>)>(symbol: 'linthra_cd_text_value', isLeaf: true)
external Pointer<Uint8> linthraCdTextValue(
  Pointer<LinthraCdText> text,
  int list,
  int i,
  Pointer<Size> length,
);

@Native<Void Function(Pointer<LinthraCdText>)>(
  symbol: 'linthra_cd_text_free',
  isLeaf: true,
)
external void linthraCdTextFree(Pointer<LinthraCdText> text);

@Native<
    Int64 Function(
      Int64,
      Int64,
      Int64,
      Pointer<Int64>,
      Pointer<Int64>,
      Pointer<Uint8>,
      Size,
      Pointer<Uint32>,
    )>(symbol: 'linthra_cd_toc_order', isLeaf: true)
external int linthraCdTocOrder(
  int firstTrack,
  int lastTrack,
  int leadOutLba,
  Pointer<Int64> numbers,
  Pointer<Int64> starts,
  Pointer<Uint8> data,
  int count,
  Pointer<Uint32> order,
);

@Native<
    Int64 Function(
      Pointer<Int64>,
      Pointer<Int64>,
      Pointer<Uint8>,
      Size,
      Int64,
      Pointer<Int64>,
    )>(symbol: 'linthra_cd_playable_tracks', isLeaf: true)
external int linthraCdPlayableTracks(
  Pointer<Int64> numbers,
  Pointer<Int64> starts,
  Pointer<Uint8> data,
  int count,
  int leadOutLba,
  Pointer<Int64> out,
);

@Native<
    Int32 Function(
      Int64,
      Int64,
      Int64,
      Pointer<Int64>,
      Pointer<Int64>,
      Pointer<Uint8>,
      Size,
      Pointer<Uint8>,
    )>(symbol: 'linthra_cd_disc_id', isLeaf: true)
external int linthraCdDiscId(
  int firstTrack,
  int lastTrack,
  int leadOutLba,
  Pointer<Int64> numbers,
  Pointer<Int64> starts,
  Pointer<Uint8> data,
  int count,
  Pointer<Uint8> out,
);

/// `MappedTrack` on the Rust side (native/linthra_core/src/ffi/local_track.rs).
final class LinthraMappedTrack extends Opaque {}

/// The kinds, inputs and answer fields of [linthraLocalTrackMap], as in
/// native/linthra_core/src/ffi/local_track.rs.
abstract final class LinthraLocalTrack {
  static const int path = 0;
  static const int document = 1;
  static const int cue = 2;

  static const int texts = 11;
  static const int numbers = 5;

  static const int title = 0;
  static const int artist = 1;
  static const int album = 2;
  static const int albumId = 3;
  static const int albumArtist = 4;

  static const int trackNumber = 0;
  static const int durationUs = 1;
  static const int cueEndUs = 2;
}

@Native<
    Pointer<LinthraMappedTrack> Function(
      Uint8,
      Pointer<Uint8>,
      Size,
      Pointer<Int64>,
      Pointer<Int64>,
    )>(symbol: 'linthra_local_track_map', isLeaf: true)
external Pointer<LinthraMappedTrack> linthraLocalTrackMap(
  int kind,
  Pointer<Uint8> text,
  int textLength,
  Pointer<Int64> bounds,
  Pointer<Int64> numbers,
);

@Native<
    Pointer<Uint8> Function(Pointer<LinthraMappedTrack>, Uint8,
        Pointer<Size>)>(symbol: 'linthra_mapped_text', isLeaf: true)
external Pointer<Uint8> linthraMappedText(
  Pointer<LinthraMappedTrack> mapped,
  int field,
  Pointer<Size> length,
);

@Native<Int64 Function(Pointer<LinthraMappedTrack>, Uint8, Pointer<Uint8>)>(
  symbol: 'linthra_mapped_number',
  isLeaf: true,
)
external int linthraMappedNumber(
  Pointer<LinthraMappedTrack> mapped,
  int field,
  Pointer<Uint8> present,
);

@Native<Void Function(Pointer<LinthraMappedTrack>)>(
  symbol: 'linthra_mapped_free',
  isLeaf: true,
)
external void linthraMappedFree(Pointer<LinthraMappedTrack> mapped);

@Native<Bool Function(Pointer<Uint8>, Size, Pointer<Uint8>)>(
  symbol: 'linthra_sha256_hex',
  isLeaf: true,
)
external bool linthraSha256Hex(
  Pointer<Uint8> bytes,
  int length,
  Pointer<Uint8> out,
);

/// What `linthra_scan_kind` answers for a listed file.
abstract final class LinthraScanKind {
  static const int other = 0;
  static const int audio = 1;
  static const int sheet = 2;
}

@Native<Uint8 Function(Pointer<Uint8>, Size)>(
  symbol: 'linthra_scan_kind',
  isLeaf: true,
)
external int linthraScanKind(Pointer<Uint8> path, int length);
