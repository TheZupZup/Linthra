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
  });

  final WebDavSyncStatus status;

  /// Null while [status] is idle.
  final String? message;

  /// The songs found, so far while it is syncing.
  final int trackCount;

  bool get isSyncing => status == WebDavSyncStatus.syncing;
  bool get isError => status == WebDavSyncStatus.error;
}
