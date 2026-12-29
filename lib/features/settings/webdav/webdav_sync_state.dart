enum WebDavSyncStatus {
  idle,
  syncing,
  synced,

  /// Some folders couldn't be read, so no song was taken out.
  incomplete,
  error,
}

/// What the WebDAV card shows of the library sync.
class WebDavSyncState {
  const WebDavSyncState({
    this.status = WebDavSyncStatus.idle,
    this.message,
    this.trackCount = 0,
    this.unreadFolders = 0,
    this.errorKind,
  });

  final WebDavSyncStatus status;

  /// Null while [status] is idle.
  final String? message;

  /// The songs found, so far while it is syncing.
  final int trackCount;

  /// How many folders an [WebDavSyncStatus.incomplete] sync couldn't read.
  final int unreadFolders;

  /// Why it failed, for the diagnostics report (see `webDavErrorKind`).
  final String? errorKind;

  bool get isSyncing => status == WebDavSyncStatus.syncing;
  bool get isError => status == WebDavSyncStatus.error;

  /// The diagnostics report's "WebDAV sync" line, null when there is nothing
  /// to say. [pendingRetry] is whether a sync of this account was cut off, by
  /// an earlier run of the app too.
  String? diagnosticsLabel({required bool pendingRetry}) {
    final String retry = pendingRetry ? ', will retry' : '';
    return switch (status) {
      WebDavSyncStatus.idle => pendingRetry ? 'interrupted, will retry' : null,
      WebDavSyncStatus.syncing => 'syncing ($trackCount saved)',
      WebDavSyncStatus.synced => 'ok ($trackCount songs)',
      WebDavSyncStatus.incomplete => 'incomplete ($trackCount songs, '
          '$unreadFolders folders unread, nothing taken out$retry)',
      WebDavSyncStatus.error =>
        'failed: ${errorKind ?? 'notConnected'} ($trackCount saved$retry)',
    };
  }
}
