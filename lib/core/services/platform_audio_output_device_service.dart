import '../models/audio_output_device.dart';
import '../platform/host_platform.dart';
import 'android_audio_output_device_service.dart';
import 'audio_output_device_service.dart';
import 'linux_audio_output_device_service.dart';
import 'noop_audio_output_device_service.dart';

/// The default [AudioOutputDeviceService]: real routing on Linux and Android,
/// a safe no-op everywhere else.
///
/// This is the one place that knows about the platform split, mirroring
/// [PlatformShareService]. Linux gets [LinuxAudioOutputDeviceService], which
/// drives libmpv's `audio-device`, Android [AndroidAudioOutputDeviceService],
/// which tells ExoPlayer which output to prefer. Any other platform gets
/// [NoopAudioOutputDeviceService] and doesn't show the picker.
class PlatformAudioOutputDeviceService implements AudioOutputDeviceService {
  PlatformAudioOutputDeviceService({
    HostPlatform? host,
    AudioOutputDeviceService? linuxService,
    AudioOutputDeviceService? androidService,
    AudioOutputDeviceService fallbackService =
        const NoopAudioOutputDeviceService(),
  })  : _host = host,
        _linuxService = linuxService,
        _androidService = androidService,
        _fallbackService = fallbackService;

  /// The platform to route for; null reads the real host. Injectable so the
  /// split can be exercised for both platforms on one machine.
  final HostPlatform? _host;

  /// Built lazily: constructing it is cheap, but it is the only object in this
  /// graph that imports media_kit, so a non-Linux host never touches it.
  AudioOutputDeviceService? _linuxService;
  AudioOutputDeviceService? _androidService;
  final AudioOutputDeviceService _fallbackService;

  AudioOutputDeviceService get _delegate {
    return switch (_host ?? HostPlatform.current) {
      HostPlatform.linux => _linuxService ??= LinuxAudioOutputDeviceService(),
      HostPlatform.android => _androidService ??=
          AndroidAudioOutputDeviceService(),
      _ => _fallbackService,
    };
  }

  @override
  bool get isSupported => _delegate.isSupported;

  @override
  Future<List<AudioOutputDevice>> devices() => _delegate.devices();

  @override
  Future<bool> select(AudioOutputDevice device) => _delegate.select(device);

  @override
  Stream<List<AudioOutputDevice>> get deviceChanges => _delegate.deviceChanges;
}
