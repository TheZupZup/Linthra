/// Durable storage for which playlists the listener keeps offline, as one
/// document the Rust core reads (native/linthra_core/src/kept_playlists.rs).
///
/// Privacy: playlist ids, non-secret account keys and namespaced track uris,
/// never a token or an address. It never leaves the device.
abstract interface class KeptPlaylistsStore {
  Future<String?> load();

  /// Throws `LocalStoreWriteException` when the platform did not save it.
  Future<void> save(String document);
}
