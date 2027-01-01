import '../../core/models/playback_state.dart';
import '../../core/models/streaming_quality.dart';
import '../../core/repositories/playback_preferences.dart';

/// A non-persistent [PlaybackPreferences] for development and tests.
class InMemoryPlaybackPreferences implements PlaybackPreferences {
  InMemoryPlaybackPreferences({
    bool normalizeVolume = false,
    double volume = 1.0,
    String? audioOutputDeviceId,
    String? audioBackend,
    String? audioDecoders,
    String? equalizer,
    int crossfadeSeconds = 0,
    bool showAudioQuality = false,
    StreamingQuality? streamingQuality,
  })  : _normalizeVolume = normalizeVolume,
        _volume = PlaybackState.sanitizeVolume(volume),
        _audioOutputDeviceId = audioOutputDeviceId,
        _audioBackend = audioBackend,
        _audioDecoders = audioDecoders,
        _equalizer = equalizer,
        _crossfadeSeconds = crossfadeSeconds,
        _showAudioQuality = showAudioQuality,
        _streamingQuality = streamingQuality;

  bool _normalizeVolume;
  double _volume;
  String? _audioOutputDeviceId;
  String? _audioBackend;
  String? _audioDecoders;
  String? _equalizer;
  int _crossfadeSeconds;
  bool _showAudioQuality;
  StreamingQuality? _streamingQuality;

  @override
  Future<bool> normalizeVolume() async => _normalizeVolume;

  @override
  Future<void> setNormalizeVolume(bool value) async {
    _normalizeVolume = value;
  }

  @override
  Future<double> volume() async => _volume;

  @override
  Future<void> setVolume(double value) async {
    _volume = PlaybackState.sanitizeVolume(value);
  }

  @override
  Future<String?> audioOutputDeviceId() async => _audioOutputDeviceId;

  @override
  Future<void> setAudioOutputDeviceId(String? id) async {
    _audioOutputDeviceId = (id == null || id.isEmpty) ? null : id;
  }

  @override
  Future<String?> audioBackend() async => _audioBackend;

  @override
  Future<void> setAudioBackend(String name) async => _audioBackend = name;

  @override
  Future<String?> audioDecoders() async => _audioDecoders;

  @override
  Future<void> setAudioDecoders(String name) async => _audioDecoders = name;

  /// What [setEqualizer] last stored, for tests.
  String? get storedEqualizer => _equalizer;

  @override
  Future<String?> equalizer() async => _equalizer;

  @override
  Future<void> setEqualizer(String value) async {
    _equalizer = value;
  }

  @override
  Future<int> crossfadeSeconds() async => _crossfadeSeconds;

  @override
  Future<void> setCrossfadeSeconds(int seconds) async {
    _crossfadeSeconds = seconds;
  }

  @override
  Future<bool> showAudioQuality() async => _showAudioQuality;

  @override
  Future<void> setShowAudioQuality(bool value) async {
    _showAudioQuality = value;
  }

  @override
  Future<StreamingQuality?> streamingQuality() async => _streamingQuality;

  @override
  Future<void> setStreamingQuality(StreamingQuality value) async {
    _streamingQuality = value;
  }
}
