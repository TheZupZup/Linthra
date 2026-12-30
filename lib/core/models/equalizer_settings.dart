import 'package:flutter/foundation.dart';

import '../native/api/equalizer.dart';

export '../native/api/equalizer.dart' show EqualizerPreset, EqualizerTuning;

/// What the listener chose on the equalizer. The rules (presets, limits, the
/// saved form, how far to turn a song down) are in the Rust core
/// (native/linthra_core/src/equalizer.rs).
@immutable
class EqualizerSettings {
  EqualizerSettings({
    required this.enabled,
    required this.preset,
    required List<double> custom,
  }) : custom = List<double>.unmodifiable(custom);

  /// Reads what [toStored] wrote. Null or a broken record is off and flat.
  factory EqualizerSettings.fromStored(String? stored) {
    final EqualizerValues values = equalizerRead(stored: stored);
    return EqualizerSettings(
      enabled: values.enabled,
      preset: values.preset,
      custom: values.custom,
    );
  }

  final bool enabled;
  final EqualizerPreset preset;

  /// The listener's own gains in dB, one per band, kept while another preset
  /// is chosen.
  final List<double> custom;

  /// The middle of each band, in Hz.
  static List<double> get frequencies => equalizerFrequencies();

  /// The most a band goes up or down, in dB.
  static double get maxGain => equalizerMaxGain();

  /// The gain of each band as chosen, also while the equalizer is off.
  List<double> get gains => equalizerGains(values: _values);

  /// What the player is asked for, or null when the sound stays as it is.
  EqualizerTuning? get tuning => equalizerTuning(values: _values);

  String toStored() => equalizerWrite(values: _values);

  EqualizerValues get _values => EqualizerValues(
        enabled: enabled,
        preset: preset,
        custom: Float64List.fromList(custom),
      );

  EqualizerSettings copyWith({bool? enabled, EqualizerPreset? preset}) =>
      EqualizerSettings(
        enabled: enabled ?? this.enabled,
        preset: preset ?? this.preset,
        custom: custom,
      );

  /// Moves one band. That makes it the custom curve, which starts from the
  /// one that was playing.
  EqualizerSettings withBand(int band, double gain) => EqualizerSettings(
        enabled: enabled,
        preset: EqualizerPreset.custom,
        custom: <double>[...gains]..[band] = gain,
      );

  @override
  bool operator ==(Object other) =>
      other is EqualizerSettings &&
      other.enabled == enabled &&
      other.preset == preset &&
      listEquals(other.custom, custom);

  @override
  int get hashCode => Object.hash(enabled, preset, Object.hashAll(custom));
}
