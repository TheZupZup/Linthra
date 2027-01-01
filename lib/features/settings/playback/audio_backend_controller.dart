import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/models/audio_output_device.dart';
import '../../../core/native/api/audio_backend.dart';
import '../../../core/services/audio_backend_service.dart';
import '../../../data/repositories/audio_backend_service_provider.dart';
import '../../../data/repositories/playback_preferences_provider.dart';
import 'audio_output_controller.dart';

/// Owns which sound system the player goes through on Linux. Building it puts
/// the saved choice back.
class AudioBackendController extends AsyncNotifier<AudioBackend> {
  /// The last choice waits for the one before it.
  Future<void> _last = Future<void>.value();

  @override
  Future<AudioBackend> build() async {
    final AudioBackendService? service = ref.read(audioBackendServiceProvider);
    if (service == null) return AudioBackend.auto;
    final AudioBackend saved = audioBackendFromName(
      name: await ref.read(playbackPreferencesProvider).audioBackend() ?? '',
    );
    // A choice made outside the Flatpak may not exist in it.
    if (saved == AudioBackend.auto || !service.offered.contains(saved)) {
      return AudioBackend.auto;
    }
    return await service.use(saved) ? saved : AudioBackend.auto;
  }

  Future<void> choose(AudioBackend backend) {
    final Future<void> chosen = _last.then((_) => _choose(backend));
    _last = chosen.catchError((Object _) {});
    return chosen;
  }

  Future<void> _choose(AudioBackend backend) async {
    final AudioBackendService? service = ref.read(audioBackendServiceProvider);
    if (service == null) return;
    final AudioBackend before = await future;
    final AudioOutputSettingsState? output =
        ref.read(audioOutputControllerProvider).valueOrNull;
    // A device of another sound system would be out of its reach.
    if (output != null &&
        !audioBackendReaches(backend: backend, device: output.selected.id)) {
      await ref
          .read(audioOutputControllerProvider.notifier)
          .select(AudioOutputDevice.systemDefault);
    }
    // Shown at once: libmpv can wait half a minute on one that hangs before it
    // moves on to the next.
    state = AsyncData<AudioBackend>(backend);
    if (!await service.use(backend)) {
      state = AsyncData<AudioBackend>(before);
      return;
    }
    await ref
        .read(playbackPreferencesProvider)
        .setAudioBackend(audioBackendName(backend: backend));
  }
}

final audioBackendControllerProvider =
    AsyncNotifierProvider<AudioBackendController, AudioBackend>(
  AudioBackendController.new,
);
