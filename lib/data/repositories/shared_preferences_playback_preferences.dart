import 'package:shared_preferences/shared_preferences.dart';

import '../../core/models/playback_state.dart';
import '../../core/models/streaming_quality.dart';
import '../../core/repositories/playback_preferences.dart';

/// A [PlaybackPreferences] backed by `shared_preferences`. The choices are a
/// small bool, a level, and a short device id, so they live next to the other
/// small user choices in the key/value store rather than in the SQLite catalog.
class SharedPreferencesPlaybackPreferences implements PlaybackPreferences {
  const SharedPreferencesPlaybackPreferences();

  static const String _normalizeVolumeKey = 'playback_normalize_volume';
  static const String _volumeKey = 'playback_volume';
  static const String _audioOutputDeviceKey = 'playback_audio_output_device';
  static const String _audioBackendKey = 'playback_audio_backend';
  static const String _audioDecodersKey = 'playback_audio_decoders';
  static const String _equalizerKey = 'playback_equalizer';
  static const String _crossfadeKey = 'playback_crossfade_seconds';
  static const String _showAudioQualityKey = 'playback_show_audio_quality';
  static const String _streamingQualityKey = 'playback_streaming_quality';

  @override
  Future<bool> normalizeVolume() async {
    final prefs = await SharedPreferences.getInstance();
    // Default false: never alter audio unless the listener opts in.
    return prefs.getBool(_normalizeVolumeKey) ?? false;
  }

  @override
  Future<void> setNormalizeVolume(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_normalizeVolumeKey, value);
  }

  @override
  Future<double> volume() async {
    final prefs = await SharedPreferences.getInstance();
    // Sanitized on the way out, not trusted: the store is a plain file a user
    // (or a future bug) can leave a 7.5, a -1, or a NaN in, and an unbounded
    // value must never reach the audio engine. Nothing stored means full
    // volume, the level the app has always played at.
    final double? stored = prefs.getDouble(_volumeKey);
    return stored == null ? 1.0 : PlaybackState.sanitizeVolume(stored);
  }

  @override
  Future<void> setVolume(double value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble(_volumeKey, PlaybackState.sanitizeVolume(value));
  }

  @override
  Future<String?> audioOutputDeviceId() async {
    final prefs = await SharedPreferences.getInstance();
    final String? stored = prefs.getString(_audioOutputDeviceKey);
    // An empty string is not a device; treat it as "system default" so a
    // half-written value can never route playback nowhere.
    return (stored == null || stored.isEmpty) ? null : stored;
  }

  @override
  Future<void> setAudioOutputDeviceId(String? id) async {
    final prefs = await SharedPreferences.getInstance();
    if (id == null || id.isEmpty) {
      await prefs.remove(_audioOutputDeviceKey);
      return;
    }
    await prefs.setString(_audioOutputDeviceKey, id);
  }

  @override
  Future<String?> audioBackend() async {
    final prefs = await SharedPreferences.getInstance();
    // A value of the wrong type reads as nothing stored instead of throwing.
    final Object? stored = prefs.get(_audioBackendKey);
    return stored is String ? stored : null;
  }

  @override
  Future<void> setAudioBackend(String name) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_audioBackendKey, name);
  }

  @override
  Future<String?> audioDecoders() async {
    final prefs = await SharedPreferences.getInstance();
    // A value of the wrong type reads as nothing stored instead of throwing.
    final Object? stored = prefs.get(_audioDecodersKey);
    return stored is String ? stored : null;
  }

  @override
  Future<void> setAudioDecoders(String name) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_audioDecodersKey, name);
  }

  @override
  Future<String?> equalizer() async {
    final prefs = await SharedPreferences.getInstance();
    // A value of the wrong type reads as nothing stored instead of throwing.
    final Object? stored = prefs.get(_equalizerKey);
    return stored is String ? stored : null;
  }

  @override
  Future<void> setEqualizer(String value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_equalizerKey, value);
  }

  @override
  Future<int> crossfadeSeconds() async {
    final prefs = await SharedPreferences.getInstance();
    // A value of the wrong type reads as off instead of throwing.
    final Object? stored = prefs.get(_crossfadeKey);
    return stored is int ? stored : 0;
  }

  @override
  Future<void> setCrossfadeSeconds(int seconds) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_crossfadeKey, seconds);
  }

  @override
  Future<bool> showAudioQuality() async {
    final prefs = await SharedPreferences.getInstance();
    // A value of the wrong type reads as the default instead of throwing.
    final Object? stored = prefs.get(_showAudioQualityKey);
    return stored is bool ? stored : false;
  }

  @override
  Future<void> setShowAudioQuality(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_showAudioQualityKey, value);
  }

  @override
  Future<StreamingQuality?> streamingQuality() async {
    final prefs = await SharedPreferences.getInstance();
    return StreamingQuality.fromName(prefs.get(_streamingQualityKey));
  }

  @override
  Future<void> setStreamingQuality(StreamingQuality value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_streamingQualityKey, value.name);
  }
}
