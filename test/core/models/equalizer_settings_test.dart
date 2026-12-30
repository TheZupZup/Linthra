import 'package:flutter_test/flutter_test.dart';
import 'package:linthra/core/models/equalizer_settings.dart';

// The rules themselves are tested in native/linthra_core/src/equalizer.rs.
void main() {
  test('nothing stored is off, flat and asks nothing of the player', () {
    final EqualizerSettings settings = EqualizerSettings.fromStored(null);
    expect(settings.enabled, isFalse);
    expect(settings.preset, EqualizerPreset.flat);
    expect(settings.gains, <double>[0, 0, 0, 0, 0]);
    expect(settings.tuning, isNull);
    expect(EqualizerSettings.fromStored('nonsense'), settings);
  });

  test('moving a band starts the custom curve from the one playing', () {
    final EqualizerSettings bass = EqualizerSettings.fromStored(null)
        .copyWith(enabled: true, preset: EqualizerPreset.bassBoost);
    final EqualizerSettings moved = bass.withBand(2, -3);
    expect(moved.preset, EqualizerPreset.custom);
    expect(moved.gains, <double>[bass.gains[0], bass.gains[1], -3, 0, 0]);
    // Another preset doesn't lose it, and neither does saving.
    final EqualizerSettings back = EqualizerSettings.fromStored(
      moved.copyWith(preset: EqualizerPreset.vocal).toStored(),
    ).copyWith(preset: EqualizerPreset.custom);
    expect(back, moved);
  });
}
