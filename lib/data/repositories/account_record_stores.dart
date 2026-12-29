import 'package:shared_preferences/shared_preferences.dart';

import '../../core/repositories/account_record_store.dart';

/// An [AccountRecordStore] that forgets with the app, for tests and as the
/// default of the providers.
class InMemoryAccountRecordStore implements AccountRecordStore {
  String? _fingerprint;

  @override
  Future<String?> read() async => _fingerprint;

  @override
  Future<void> write(String fingerprint) async => _fingerprint = fingerprint;

  @override
  Future<void> clear() async => _fingerprint = null;
}

/// An [AccountRecordStore] kept under [key] in `shared_preferences`. What it
/// keeps is a one-way fingerprint, so plain storage is enough.
class SharedPreferencesAccountRecordStore implements AccountRecordStore {
  const SharedPreferencesAccountRecordStore(this.key);

  final String key;

  @override
  Future<String?> read() async {
    final String? value =
        (await SharedPreferences.getInstance()).getString(key);
    return value == null || value.isEmpty ? null : value;
  }

  @override
  Future<void> write(String fingerprint) async =>
      (await SharedPreferences.getInstance()).setString(key, fingerprint);

  @override
  Future<void> clear() async =>
      (await SharedPreferences.getInstance()).remove(key);
}
