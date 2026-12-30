import 'dart:async';

import 'package:flutter/services.dart';

import '../../native/api/equalizer.dart';
import 'equalizer_output.dart';

/// The equalizer on Android: the system's own audio effect, on the player's
/// audio session (see third_party/just_audio/PATCHES.md).
///
/// The effect has no volume of its own, so the player turns the song down
/// for it, through [setHeadroom], on top of ReplayGain and the listener's
/// volume. The effect only exists while the equalizer is on.
class AndroidEqualizerOutput implements EqualizerOutput {
  AndroidEqualizerOutput({
    required Stream<int?> sessionIds,
    required void Function(double volume) setHeadroom,
    MethodChannel channel = const MethodChannel(channelName),
  })  : _setHeadroom = setHeadroom,
        _channel = channel {
    restarted = sessionIds.distinct().map((int? id) => _sessionId = id);
  }

  static const String channelName =
      'com.ryanheise.just_audio.linthra_equalizer';

  final void Function(double volume) _setHeadroom;
  final MethodChannel _channel;

  @override
  late final Stream<void> restarted;

  int? _sessionId;
  double _headroom = 1;

  /// The session the effect is on, and the bands it has there.
  int? _openedOn;
  ({List<double> centersHz, int min, int max})? _bands;

  @override
  Future<bool> isSupported() async {
    try {
      return await _channel.invokeMethod<bool>('isSupported') ?? false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  @override
  Future<bool> apply(EqualizerTuning? tuning) async {
    final int? sessionId = _sessionId;
    if (tuning == null || sessionId == null) {
      await _release();
      _turnDownTo(1);
      return true;
    }
    // Down before the bands go up, and back up only after they came down, so
    // that nothing clips in between.
    if (tuning.headroom < _headroom) _turnDownTo(tuning.headroom);
    bool playing = false;
    try {
      // Once more from the start if the effect went away meanwhile.
      playing =
          await _play(tuning, sessionId) || await _play(tuning, sessionId);
    } on PlatformException {
      // The device refused it.
    } on MissingPluginException {
      // Not a build with the effect.
    } finally {
      if (!playing) await _release();
      _turnDownTo(playing ? tuning.headroom : 1);
    }
    return playing;
  }

  Future<bool> _play(EqualizerTuning tuning, int sessionId) async {
    if (_openedOn != sessionId || _bands == null) {
      _bands = null;
      final Map<String, Object?>? opened =
          await _channel.invokeMapMethod<String, Object?>(
        'open',
        <String, Object>{'sessionId': sessionId},
      );
      _openedOn = sessionId;
      if (opened
          case {
            'centersMilliHz': final List<Object?> centers,
            'minLevel': final int min,
            'maxLevel': final int max,
          } when centers.isNotEmpty) {
        _bands = (
          centersHz: <double>[
            for (final int center in centers.whereType<int>()) center / 1000,
          ],
          min: min,
          max: max,
        );
      }
    }
    final bands = _bands;
    if (bands == null) return false;
    final List<int> levels = equalizerDeviceLevels(
      gains: tuning.gains,
      centersHz: bands.centersHz,
      minLevel: bands.min,
      maxLevel: bands.max,
    );
    final bool on = levels.isNotEmpty &&
        (await _channel.invokeMethod<bool>(
              'setLevels',
              // A plain list: Android gets an Int32List as an array.
              <String, Object>{
                'levels': <int>[...levels]
              },
            ) ??
            false);
    if (!on) _bands = null;
    return on;
  }

  Future<void> _release() async {
    if (_openedOn == null) return;
    _openedOn = null;
    _bands = null;
    try {
      await _channel.invokeMethod<void>('release');
    } on PlatformException {
      // Gone already.
    } on MissingPluginException {
      // Never there.
    }
  }

  void _turnDownTo(double volume) {
    if (volume == _headroom) return;
    _headroom = volume;
    _setHeadroom(volume);
  }
}
