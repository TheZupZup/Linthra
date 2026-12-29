/// Keeps what a library sync leaves for the next one: whether it was cut off,
/// how far it had come, and what the library was like when it was last read
/// whole.
///
/// The text is written and read in the Rust core
/// (native/linthra_core/src/sync_record.rs). It holds an account fingerprint,
/// counts, times and positions: never a token, an address or a title.
abstract interface class SyncRecordStore {
  Future<String?> read();

  Future<void> write(String record);

  Future<void> clear();
}

/// For tests and dev runs: forgotten with the app.
class InMemorySyncRecordStore implements SyncRecordStore {
  InMemorySyncRecordStore([this._record]);

  String? _record;

  @override
  Future<String?> read() async => _record;

  @override
  Future<void> write(String record) async => _record = record;

  @override
  Future<void> clear() async => _record = null;
}
