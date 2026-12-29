import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/repositories/sync_record_store.dart';
import '../../core/sources/music_provider.dart';

/// Where each server's library sync keeps its record. In memory by default, so
/// tests need no plugins; the app overrides it with the binding below.
final syncRecordStoreProvider = Provider.family<SyncRecordStore, MusicProvider>(
  (ref, provider) => InMemorySyncRecordStore(),
);

/// Survives the app being closed or killed.
final sharedPreferencesSyncRecordStoreOverride =
    syncRecordStoreProvider.overrideWith(
  (ref, provider) => SharedPreferencesSyncRecordStore(provider),
);

class SharedPreferencesSyncRecordStore implements SyncRecordStore {
  SharedPreferencesSyncRecordStore(MusicProvider provider)
      : _key = provider == MusicProviders.subsonic
            // Where older versions kept the account of a sync that was cut
            // off, which still reads as one.
            ? 'subsonic_sync_pending_account_v1'
            : 'library_sync_${provider.sourceId}_v1';

  final String _key;

  Future<SharedPreferences> get _prefs => SharedPreferences.getInstance();

  @override
  Future<String?> read() async {
    final String? record = (await _prefs).getString(_key);
    return record == null || record.isEmpty ? null : record;
  }

  @override
  Future<void> write(String record) async =>
      (await _prefs).setString(_key, record);

  @override
  Future<void> clear() async => (await _prefs).remove(_key);
}
