import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/repositories/kept_playlists_store.dart';
import 'in_memory_kept_playlists_store.dart';
import 'shared_preferences_kept_playlists_store.dart';

/// Which playlists are kept offline. In-memory by default; the app overrides
/// it with the `shared_preferences` binding below.
final keptPlaylistsStoreProvider =
    Provider<KeptPlaylistsStore>((ref) => InMemoryKeptPlaylistsStore());

/// Production binding for [keptPlaylistsStoreProvider].
final sharedPreferencesKeptPlaylistsStoreOverride =
    keptPlaylistsStoreProvider.overrideWithValue(
  const SharedPreferencesKeptPlaylistsStore(),
);
