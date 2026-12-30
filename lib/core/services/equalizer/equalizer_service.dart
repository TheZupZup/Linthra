import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../models/equalizer_settings.dart';
import 'equalizer_output.dart';

enum EqualizerStatus {
  /// Not known yet.
  checking,

  /// This device has no equalizer.
  unsupported,

  /// Playing as asked, or ready to.
  ready,

  /// The device has one but wouldn't play through it.
  refused,
}

/// Keeps the player's equalizer the way the listener last set it.
///
/// One request at a time goes to the player, and only the newest waits: a
/// slider that moves faster than the player answers leaves nothing behind.
class EqualizerService {
  EqualizerService(this._output) {
    _restarts = _output.restarted.listen((_) {
      // Off is how a new player starts.
      if (_wanted != null) _request();
    });
    unawaited(_check());
  }

  final EqualizerOutput _output;
  late final StreamSubscription<void> _restarts;
  final ValueNotifier<EqualizerStatus> _status =
      ValueNotifier<EqualizerStatus>(EqualizerStatus.checking);

  EqualizerTuning? _wanted;
  bool _asked = false;
  bool _asking = false;
  bool _disposed = false;

  ValueListenable<EqualizerStatus> get status => _status;

  void setTuning(EqualizerTuning? tuning) {
    // Never asked for one: leave the player alone.
    if (tuning == null && _wanted == null) return;
    _wanted = tuning;
    _request();
  }

  Future<void> _check() async {
    final bool supported = await _output.isSupported();
    if (_disposed) return;
    if (!supported) {
      _status.value = EqualizerStatus.unsupported;
    } else if (_status.value == EqualizerStatus.checking) {
      _status.value = EqualizerStatus.ready;
    }
  }

  void _request() {
    _asked = true;
    if (!_asking) unawaited(_ask());
  }

  Future<void> _ask() async {
    _asking = true;
    while (_asked && !_disposed) {
      _asked = false;
      bool done;
      try {
        done = await _output.apply(_wanted);
      } catch (_) {
        // An equalizer that breaks must not break playback.
        done = false;
      }
      if (_disposed || _status.value == EqualizerStatus.unsupported) continue;
      _status.value = done ? EqualizerStatus.ready : EqualizerStatus.refused;
    }
    _asking = false;
  }

  Future<void> dispose() async {
    _disposed = true;
    await _restarts.cancel();
    _status.dispose();
  }
}
