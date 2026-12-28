import '../../core/models/bulk_download_summary.dart';
import '../../core/repositories/download_repository.dart';
import '../../l10n/app_localizations.dart';

/// The line for a download the network policy held back, or `null` when it
/// started (so callers stay quiet on success). Never carries a URL, token or
/// path, so it is safe to show verbatim.
String? downloadBlockedMessage(
  AppLocalizations l10n,
  DownloadRequestOutcome outcome,
) {
  switch (outcome) {
    case DownloadRequestOutcome.started:
      return null;
    case DownloadRequestOutcome.waitingForWifi:
      return l10n.downloadsWifiOnly;
    case DownloadRequestOutcome.waitingForConnection:
      return l10n.downloadsOfflineQueued;
  }
}

/// Why a download was refused, in the app's language.
String cacheStorageMessage(
  AppLocalizations l10n,
  CacheStorageException error,
) {
  switch (error.fault) {
    case CacheStorageFault.cacheFull:
      return l10n.downloadsCacheFull;
    case CacheStorageFault.deviceFull:
      return l10n.downloadsDeviceFull;
    case CacheStorageFault.recordNotSaved:
      return l10n.downloadsRecordNotSaved;
  }
}

/// The one friendly, secret-free line that says how a batch ended.
///
/// Lives outside the model so the wording is written once, in the app's
/// language, and can only ever carry counts and the collection name.
String bulkDownloadMessage(AppLocalizations l10n, BulkDownloadSummary s) {
  if (s.total == 0) return l10n.downloadsNothingToDownload;
  if (s.requested == 0) return l10n.downloadsAllAlreadyOffline(s.label);
  // Held back before anything downloaded: lead with the reason, which is the
  // only thing the user can act on.
  if (s.downloaded == 0 && s.failed == 0 && s.waitingForNetwork > 0) {
    final String queued = l10n.downloadsQueued(s.waitingForNetwork, s.label);
    final String advice = _waitingAdvice(l10n, s);
    return advice.isEmpty ? queued : '$queued $advice';
  }
  final String progress =
      l10n.downloadsProgressSentence(s.offlineNow, s.total, s.label);
  final String evicted =
      s.evictedExisting > 0 ? l10n.downloadsEvicted(s.evictedExisting) : '';
  if (s.deviceFull) return '$progress ${l10n.downloadsDeviceFull}$evicted';
  if (s.outOfSpace) return l10n.downloadsNotEnoughSpace(progress, evicted);
  if (s.canceled) return l10n.downloadsStopped(progress, evicted);
  if (s.offlineNow == s.total) {
    return '${l10n.downloadsAllAvailable(s.total, s.label)}$evicted';
  }
  final StringBuffer buffer = StringBuffer(progress);
  if (s.waitingForNetwork > 0) {
    buffer.write(l10n.downloadsQueuedForLater(s.waitingForNetwork));
  }
  if (s.failed > 0) buffer.write(l10n.downloadsFailedRetry(s.failed));
  if (s.cacheRefused > 0) buffer.write(l10n.downloadsTooLarge(s.cacheRefused));
  buffer.write(evicted);
  return buffer.toString();
}

/// What the user can do about a batch the network policy held back.
String _waitingAdvice(AppLocalizations l10n, BulkDownloadSummary s) {
  switch (s.waitingReason) {
    case null:
    case DownloadRequestOutcome.started:
      return '';
    case DownloadRequestOutcome.waitingForWifi:
      return l10n.downloadsWifiOnly;
    case DownloadRequestOutcome.waitingForConnection:
      return l10n.downloadsOfflineQueuedMany(s.waitingForNetwork);
  }
}
