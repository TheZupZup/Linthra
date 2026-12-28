import 'package:shared_preferences/shared_preferences.dart';

/// Preference keys that earlier builds wrote and nothing reads any more.
///
/// - `playback_source_strategy_v1`: the "Playback source strategy" choice.
///   Candidates are always ordered automatically now (downloaded or on-device
///   copy first, then the default-source order).
/// - `plex_sync_cache_v1`: a digest of the last Plex sync. Rows that didn't
///   change aren't written again by the catalog itself.
const List<String> retiredPreferenceKeys = <String>[
  'playback_source_strategy_v1',
  'plex_sync_cache_v1',
];

/// Drops [retiredPreferenceKeys] so an old choice can't linger in the
/// preferences file. Best-effort: a storage error leaves the key behind, which
/// is harmless because no code reads it.
Future<void> forgetRetiredPreferences() async {
  try {
    final SharedPreferences preferences = await SharedPreferences.getInstance();
    for (final String key in retiredPreferenceKeys) {
      if (preferences.containsKey(key)) await preferences.remove(key);
    }
  } catch (_) {
    // Nothing depends on the cleanup; startup must not fail over it.
  }
}
