import 'package:shared_preferences/shared_preferences.dart';

import '../../core/repositories/kept_playlists_store.dart';
import '../../core/repositories/local_store_write_exception.dart';
import 'shared_preferences_write.dart';

/// A [KeptPlaylistsStore] backed by `shared_preferences`.
class SharedPreferencesKeptPlaylistsStore implements KeptPlaylistsStore {
  const SharedPreferencesKeptPlaylistsStore();

  static const String _key = 'kept_offline_playlists_v1';

  @override
  Future<String?> load() async =>
      (await SharedPreferences.getInstance()).getString(_key);

  @override
  Future<void> save(String document) async {
    bool written;
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      written = await writeOrRestore(
        prefs,
        _key,
        () => prefs.setString(_key, document),
      );
    } catch (_) {
      written = false;
    }
    if (!written) {
      throw const LocalStoreWriteException(LocalStoreArea.playlists);
    }
  }
}
