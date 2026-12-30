import '../../models/equalizer_settings.dart';

/// A player that can play through an equalizer.
abstract interface class EqualizerOutput {
  /// Whether this device has one at all. Never throws.
  Future<bool> isSupported();

  /// Fires when the player starts over with nothing of what it was asked
  /// before, so has to be asked again.
  Stream<void> get restarted;

  /// Plays with [tuning], or untouched when null. Answers whether the player
  /// does as asked. When it doesn't, the music goes on without an equalizer.
  Future<bool> apply(EqualizerTuning? tuning);
}

/// For tests and platforms without an equalizer.
class NoEqualizerOutput implements EqualizerOutput {
  const NoEqualizerOutput();

  @override
  Future<bool> isSupported() async => false;

  @override
  Stream<void> get restarted => const Stream<void>.empty();

  @override
  Future<bool> apply(EqualizerTuning? tuning) async => tuning == null;
}
