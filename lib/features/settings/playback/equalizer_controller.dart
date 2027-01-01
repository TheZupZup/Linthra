import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/models/equalizer_settings.dart';
import '../../../data/repositories/playback_preferences_provider.dart';

/// Owns the equalizer's settings. `bootstrapApplication` hands every change
/// to the player.
class EqualizerController extends AsyncNotifier<EqualizerSettings> {
  @override
  Future<EqualizerSettings> build() async => EqualizerSettings.fromStored(
        await ref.read(playbackPreferencesProvider).equalizer(),
      );

  Future<void> setEnabled(bool enabled) =>
      _change((EqualizerSettings now) => now.copyWith(enabled: enabled));

  Future<void> put(EqualizerSettings settings) =>
      _change((EqualizerSettings _) => settings);

  Future<void> choose(EqualizerPreset preset) =>
      _change((EqualizerSettings now) => now.copyWith(preset: preset));

  /// Moves a band while its slider is held: heard at once, saved by [save].
  void moveBand(int band, double gain) {
    final EqualizerSettings? now = state.valueOrNull;
    if (now == null) return;
    state = AsyncData<EqualizerSettings>(now.withBand(band, gain));
  }

  Future<void> save() async {
    final EqualizerSettings? now = state.valueOrNull;
    if (now == null) return;
    await ref.read(playbackPreferencesProvider).setEqualizer(now.toStored());
  }

  Future<void> _change(
    EqualizerSettings Function(EqualizerSettings now) change,
  ) {
    final EqualizerSettings? now = state.valueOrNull;
    if (now == null) return Future<void>.value();
    state = AsyncData<EqualizerSettings>(change(now));
    return save();
  }
}

final equalizerControllerProvider =
    AsyncNotifierProvider<EqualizerController, EqualizerSettings>(
  EqualizerController.new,
);
