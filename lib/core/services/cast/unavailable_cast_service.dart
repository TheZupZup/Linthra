import 'dart:async';

import '../../models/cast_playback_status.dart';
import '../../models/cast_state.dart';
import 'cast_service.dart';

/// The [CastService] of a platform without casting: it honestly reports
/// [CastAvailability.unavailable] and no-ops every command.
///
/// It exists so the now-playing screen can show a real cast button backed by a
/// real (if inert) service, and so swapping in a live backend later is a
/// provider change with no UI edits. It never invents devices or pretends to
/// connect.
///
/// Used where there is no way to find Cast devices (Linux and every other
/// non-mobile target).
class UnavailableCastService implements CastService {
  final StreamController<CastState> _states =
      StreamController<CastState>.broadcast();

  @override
  CastState get state => CastState.unavailable;

  @override
  Stream<CastState> get stateStream =>
      Stream<CastState>.value(state).asBroadcastStream();

  @override
  CastPlaybackStatus get playbackStatus => CastPlaybackStatus.idle;

  @override
  Stream<CastPlaybackStatus> get playbackStream =>
      const Stream<CastPlaybackStatus>.empty();

  @override
  Future<void> startDiscovery() async {}

  @override
  Future<void> stopDiscovery() async {}

  @override
  Future<void> connect(CastDevice device) async {}

  @override
  Future<void> disconnect() async {}

  @override
  Future<void> play() async {}

  @override
  Future<void> pause() async {}

  @override
  Future<void> seek(Duration position) async {}

  @override
  Future<void> setVolume(double volume) async {}

  @override
  Future<void> volumeUp() async {}

  @override
  Future<void> volumeDown() async {}

  @override
  Future<void> setMuted(bool muted) async {}

  @override
  Future<void> refresh() async {}

  @override
  Future<void> dispose() async {
    await _states.close();
  }
}
