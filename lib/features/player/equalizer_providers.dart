import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/lifecycle/async_disposal_registry.dart';
import '../../core/services/equalizer/android_equalizer_output.dart';
import '../../core/services/equalizer/equalizer_output.dart';
import '../../core/services/equalizer/equalizer_service.dart';
import '../../core/services/equalizer/linux_equalizer_output.dart';
import '../../core/services/local_playback_controller.dart';
import 'player_providers.dart';

/// The player's equalizer. None by default, so tests reach neither libmpv nor
/// a platform channel; `productionApplicationOverrides` applies the real ones.
final equalizerOutputProvider =
    Provider<EqualizerOutput>((ref) => const NoEqualizerOutput());

final linuxEqualizerOutputOverride =
    equalizerOutputProvider.overrideWithValue(const LinuxEqualizerOutput());

final androidEqualizerOutputOverride =
    equalizerOutputProvider.overrideWith((ref) {
  final LocalPlaybackController player =
      ref.read(localPlaybackControllerProvider);
  return AndroidEqualizerOutput(
    sessionIds: player.audioSessionIds,
    setHeadroom: player.setEqualizerHeadroom,
  );
});

final equalizerServiceProvider = Provider<EqualizerService>((ref) {
  final EqualizerService service =
      EqualizerService(ref.watch(equalizerOutputProvider));
  ref.onDisposeAsync(service.dispose);
  return service;
});

final equalizerStatusProvider = Provider<EqualizerStatus>((ref) {
  final status = ref.watch(equalizerServiceProvider).status;
  void changed() => ref.invalidateSelf();
  status.addListener(changed);
  ref.onDispose(() => status.removeListener(changed));
  return status.value;
});
