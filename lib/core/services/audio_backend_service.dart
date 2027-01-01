import '../native/api/audio_backend.dart';
import 'linux_audio_output_name.dart';
import 'linux_output_route.dart';
import 'linux_playback_controller.dart';

/// Chooses the sound system the player goes through, where there is a choice.
abstract interface class AudioBackendService {
  List<AudioBackend> get offered;

  /// Goes through [backend] from now on, the song playing included. False when
  /// the player refused.
  Future<bool> use(AudioBackend backend);

  /// What the player calls the one it really goes through, or null while
  /// nothing plays.
  Future<String?> inUse();
}

/// libmpv's, on Linux.
class LinuxAudioBackendService implements AudioBackendService {
  const LinuxAudioBackendService();

  @override
  List<AudioBackend> get offered =>
      audioBackendsOffered(flatpak: runsInFlatpak());

  @override
  Future<bool> use(AudioBackend backend) async {
    try {
      await LinuxOutputRoute.through(backend);
      return true;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<String?> inUse() async {
    try {
      final String? name = await currentLibmpvOutput();
      return name == null || name.isEmpty ? null : name;
    } catch (_) {
      return null;
    }
  }
}
