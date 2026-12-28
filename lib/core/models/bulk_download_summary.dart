import 'package:flutter/foundation.dart';

import '../repositories/download_repository.dart';

/// The state of one "Download all" batch: an album or a playlist the user
/// deliberately asked to take offline.
///
/// The same type is emitted while the batch runs (with [running] true, as live
/// progress) and once it finishes. [completed] is the honest live signal: how
/// many of the batch's tracks the download repository has finished working
/// through so far. [downloaded] and [failed] are meaningful only on the final
/// summary: they are counted once, at the end, from the repository's own record
/// of what is actually available offline, rather than inferred from the request
/// calls.
///
/// Security note: every field is a plain count, a flag, or the collection name
/// the user just tapped, never a URL, token, or file path, so a summary is safe
/// to show verbatim.
@immutable
class BulkDownloadSummary {
  const BulkDownloadSummary({
    required this.label,
    required this.total,
    this.alreadyOffline = 0,
    this.completed = 0,
    this.offlineNow = 0,
    this.downloaded = 0,
    this.waitingForNetwork = 0,
    this.waitingReason,
    this.failed = 0,
    this.cacheRefused = 0,
    this.evictedExisting = 0,
    this.running = false,
    this.canceled = false,
    this.outOfSpace = false,
    this.deviceFull = false,
  });

  /// What the user asked to download ("Abbey Road"), for the progress line.
  final String label;

  /// Unique tracks in the batch, after duplicates were collapsed.
  final int total;

  /// Tracks that already had an offline copy before the batch started. They are
  /// never re-requested, so asking for the album again neither re-fetches nor
  /// endangers what is already downloaded.
  final int alreadyOffline;

  /// How many of the [requested] tracks the repository has finished with, in any
  /// way. The live "12 of 30" number.
  final int completed;

  /// How many of the batch's tracks have an offline copy when it ends, read
  /// from the repository rather than added up from the requests: a track that
  /// was already offline but got evicted to make room for another is no longer
  /// counted here. Final summary only.
  final int offlineNow;

  /// Tracks this batch newly made available offline. Final summary only.
  final int downloaded;

  /// Tracks the network policy queued rather than downloaded (mobile data not
  /// allowed, or offline). They stay queued for a retry, exactly as a single
  /// queued track does.
  final int waitingForNetwork;

  /// Why the network policy held tracks back, taken from the first request it
  /// queued, so the batch can repeat the same friendly, secret-free explanation
  /// a single queued track gets. Null when nothing was held back.
  final DownloadRequestOutcome? waitingReason;

  /// Tracks that were requested but ended with neither an offline copy nor a
  /// network wait: the partial failures. Each keeps the repository's `failed`
  /// status, so the Downloads screen offers it a retry. Final summary only.
  final int failed;

  /// Downloads that existed before this batch and no longer do: the cache limit
  /// evicted them (least-recently-played and unpinned first) to make room. Never
  /// includes anything the user pinned with "Keep offline". Worth telling the
  /// user about, since they asked for one thing and lost another.
  final int evictedExisting;

  /// Tracks the cache could not fit even after evicting everything safe to
  /// remove, usually because the track is larger than the whole free-able
  /// cache. Counted apart from [failed]: nothing went wrong fetching them,
  /// there is simply no room to keep them. Final summary only.
  final int cacheRefused;

  /// True while the batch is still working through its tracks.
  final bool running;

  /// True when the batch was stopped before it reached the end.
  final bool canceled;

  /// True when the cache limit stopped the batch early: several tracks in a row
  /// would not fit, so the remaining ones were never requested rather than
  /// downloaded and thrown away.
  final bool outOfSpace;

  /// Whether it was the device that ran out ([outOfSpace] is set too), not the
  /// cache limit.
  final bool deviceFull;

  /// How many tracks the batch actually asks the repository for.
  int get requested => total - alreadyOffline;

  BulkDownloadSummary copyWith({
    int? alreadyOffline,
    int? completed,
    int? offlineNow,
    int? downloaded,
    int? waitingForNetwork,
    DownloadRequestOutcome? waitingReason,
    int? failed,
    int? cacheRefused,
    int? evictedExisting,
    bool? running,
    bool? canceled,
    bool? outOfSpace,
    bool? deviceFull,
  }) {
    return BulkDownloadSummary(
      label: label,
      total: total,
      alreadyOffline: alreadyOffline ?? this.alreadyOffline,
      completed: completed ?? this.completed,
      offlineNow: offlineNow ?? this.offlineNow,
      downloaded: downloaded ?? this.downloaded,
      waitingForNetwork: waitingForNetwork ?? this.waitingForNetwork,
      waitingReason: waitingReason ?? this.waitingReason,
      failed: failed ?? this.failed,
      cacheRefused: cacheRefused ?? this.cacheRefused,
      evictedExisting: evictedExisting ?? this.evictedExisting,
      running: running ?? this.running,
      canceled: canceled ?? this.canceled,
      outOfSpace: outOfSpace ?? this.outOfSpace,
      deviceFull: deviceFull ?? this.deviceFull,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is BulkDownloadSummary &&
          other.label == label &&
          other.total == total &&
          other.alreadyOffline == alreadyOffline &&
          other.completed == completed &&
          other.offlineNow == offlineNow &&
          other.downloaded == downloaded &&
          other.waitingForNetwork == waitingForNetwork &&
          other.waitingReason == waitingReason &&
          other.failed == failed &&
          other.cacheRefused == cacheRefused &&
          other.evictedExisting == evictedExisting &&
          other.running == running &&
          other.canceled == canceled &&
          other.outOfSpace == outOfSpace &&
          other.deviceFull == deviceFull);

  @override
  int get hashCode => Object.hash(
        label,
        total,
        alreadyOffline,
        completed,
        offlineNow,
        downloaded,
        waitingForNetwork,
        waitingReason,
        failed,
        cacheRefused,
        evictedExisting,
        running,
        canceled,
        outOfSpace,
        deviceFull,
      );
}
