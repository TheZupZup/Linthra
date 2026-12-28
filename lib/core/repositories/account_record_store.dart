/// Remembers one account by its fingerprint (`subsonicAccountFingerprint`,
/// `jellyfinAccountFingerprint`), or none.
///
/// Privacy: only that non-secret, one-way fingerprint is stored, never a
/// token, salt, server URL, username, or authenticated URL, and it never
/// leaves the device.
abstract interface class AccountRecordStore {
  /// The account on record, or `null`.
  Future<String?> read();

  /// Records [fingerprint]'s account.
  Future<void> write(String fingerprint);

  /// Forgets it.
  Future<void> clear();
}
