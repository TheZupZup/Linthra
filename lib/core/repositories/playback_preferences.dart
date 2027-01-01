import '../models/streaming_quality.dart';

/// The user's playback preferences.
///
/// Kept behind an interface (like [DownloadPreferences]) so the playback layer
/// can consult the user's choices without binding to a storage plugin.
///
///  - "Normalize volume": when on, playback applies a track's ReplayGain so
///    songs play at a more even loudness. Off by default - the safe choice, so
///    audio is never altered unless the listener opts in.
///  - The playback volume the desktop controls set, so a window that is closed
///    and reopened comes back at the level it was left at.
///  - "Audio output": which output device desktop playback is routed to. Unset
///    by default, which means the system default.
///  - "Sound system": which one desktop playback goes through on Linux. Unset
///    by default, which leaves it to libmpv.
///  - "Automatically skip tracks that can't play": whether, once its recovery
///    for a track is spent, playback moves on to the next playable track after
///    a visible countdown instead of stopping. Unset until the listener
///    chooses, and unset behaves as off.
///  - "Streaming quality": how much data a streamed song may take. Unset until
///    it is decided for this install (see `StreamingQualityController`).
///  - "Equalizer": whether it is on, its preset and the listener's own curve.
///    Off by default.
///  - "Crossfade": how long songs fade into each other (Linux). Off by default.
///  - "Show audio quality": whether Now Playing shows what the engine reports
///    about the stream it is decoding (codec, sample rate, bitrate). Off by
///    default.
abstract interface class PlaybackPreferences {
  /// Whether volume normalization (ReplayGain) is applied during playback.
  /// Defaults to `false`, so audio plays untouched out of the box.
  Future<bool> normalizeVolume();

  Future<void> setNormalizeVolume(bool value);

  /// The listener's persisted playback volume, 0.0–1.0. Defaults to `1.0` (full
  /// volume) when nothing has been stored yet.
  ///
  /// Implementations sanitize what they read: a missing, out-of-range, or
  /// otherwise unusable stored value comes back as the default rather than
  /// reaching the audio engine.
  Future<double> volume();

  /// Stores [value] as the playback volume, sanitized to 0.0–1.0.
  Future<void> setVolume(double value);

  /// The backend id of the chosen audio output, or `null` for the system
  /// default.
  ///
  /// Only ids that survive a reboot are ever stored here (see
  /// `AudioOutputDevice.isPersistableId`); a device picked by an unstable
  /// handle stays a session-only choice, because remembering one would mean
  /// silently routing to whatever card took that index next boot.
  Future<String?> audioOutputDeviceId();

  /// Stores [id], or clears the preference when it is `null`.
  Future<void> setAudioOutputDeviceId(String? id);

  /// The sound system chosen on Linux, as `audioBackendName` wrote it, or null
  /// when nothing is stored.
  Future<String?> audioBackend();

  Future<void> setAudioBackend(String name);

  /// Which decoders are tried first on Android, as the name of an
  /// `AudioDecoderOrder`, or null while none was chosen.
  Future<String?> audioDecoders();

  Future<void> setAudioDecoders(String name);

  /// The equalizer as `EqualizerSettings.toStored` wrote it, or null when
  /// nothing is stored.
  Future<String?> equalizer();

  Future<void> setEqualizer(String value);

  /// How many seconds a song fades into the next one. 0, the default, is off.
  Future<int> crossfadeSeconds();

  Future<void> setCrossfadeSeconds(int seconds);

  /// Whether Now Playing shows the audio quality the engine reports. Defaults
  /// to `false`.
  Future<bool> showAudioQuality();

  Future<void> setShowAudioQuality(bool value);

  /// How much data a streamed song may take, or null when nothing usable is
  /// stored.
  Future<StreamingQuality?> streamingQuality();

  Future<void> setStreamingQuality(StreamingQuality value);
}
