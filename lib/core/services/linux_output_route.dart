import 'package:just_audio_media_kit/just_audio_media_kit.dart';
import 'package:media_kit/media_kit.dart';

import '../models/audio_output_device.dart';
import '../native/api/audio_backend.dart';

/// Where libmpv sends the sound: the sound systems to try in turn (its `ao`)
/// and the device (its `audio-device`), for the players there are and the ones
/// made later.
abstract final class LinuxOutputRoute {
  static AudioBackend _backend = AudioBackend.auto;

  /// The `ao` written here last, or null while it is libmpv's own.
  static String? _drivers;

  static Future<void> toDevice(String deviceId) =>
      _set(_backend, deviceId, movesDevice: true);

  static Future<void> through(AudioBackend backend) => _set(
        backend,
        JustAudioMediaKit.mpvProperties['audio-device'] ??
            AudioOutputDevice.systemDefaultId,
        movesDevice: false,
      );

  static Future<void> _set(
    AudioBackend backend,
    String deviceId, {
    required bool movesDevice,
  }) async {
    final Map<String, String> configured = JustAudioMediaKit.mpvProperties;
    // One that isn't from here was set for the whole run, by a smoke test.
    final bool free =
        configured['ao'] == null || configured['ao'] == (_drivers ?? '');
    final String drivers =
        audioBackendDrivers(backend: backend, device: deviceId);
    final bool movesDrivers = free && drivers != (_drivers ?? '');

    // Live players first, the properties last, and the order is the point: a
    // player that refuses the change throws out of here before they are
    // written, so the *next* player the engine builds does not inherit what
    // the backend has just rejected and start up unable to open audio.
    for (final Player player in JustAudioMediaKit.livePlayers.values.toList()) {
      final PlatformPlayer? platform = player.platform;
      if (movesDrivers && platform is NativePlayer) {
        await platform.setProperty('ao', drivers);
      }
      if (movesDevice) await player.setAudioDevice(AudioDevice(deviceId, ''));
    }
    // Merged, not assigned: `cache-on-disk=no` and the like live in the same
    // map and must survive.
    JustAudioMediaKit.mpvProperties = <String, String>{
      ...configured,
      if (movesDrivers) 'ao': drivers,
      if (movesDevice) 'audio-device': deviceId,
    };
    _backend = backend;
    if (movesDrivers) _drivers = drivers;
  }
}
