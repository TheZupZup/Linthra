import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/native/api/crossfade.dart';
import '../../../data/repositories/playback_preferences_provider.dart';

/// Owns the crossfade's length in seconds, 0 for off. `bootstrapApplication`
/// hands every change to the player.
class CrossfadeController extends AsyncNotifier<int> {
  @override
  Future<int> build() async => crossfadeSeconds(
        wanted: await ref.read(playbackPreferencesProvider).crossfadeSeconds(),
      );

  /// Moves the slider while it is held. [save] keeps where it was let go.
  void choose(int seconds) =>
      state = AsyncData<int>(crossfadeSeconds(wanted: seconds));

  Future<void> save() async {
    final int? seconds = state.valueOrNull;
    if (seconds == null) return;
    await ref.read(playbackPreferencesProvider).setCrossfadeSeconds(seconds);
  }
}

final crossfadeControllerProvider =
    AsyncNotifierProvider<CrossfadeController, int>(CrossfadeController.new);
