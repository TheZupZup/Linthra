import '../../models/cast_media.dart';
import '../../models/cast_playback_status.dart';
import '../../models/cast_volume.dart';
import '../../native/api/cast.dart' show CastEnd;
import 'cast_discovery.dart';

export '../../native/api/cast.dart' show CastEnd;

/// Opens sessions with Cast devices for [DefaultCastService]. Production uses
/// the agent in the Rust core ([AgentCastTransport]); tests a fake.
abstract interface class CastTransport {
  /// Starts a session with [receiver]. [known] is the fingerprint the device
  /// had when it was used before, or null: another device under the same name
  /// ends the session before anything is said to it.
  CastSession open(CastReceiver receiver, {String? known});
}

/// One session with one device. Commands never wait and never fail: what came
/// of them shows in [events].
abstract interface class CastSession {
  /// What happens, in order. The last event is always [CastEnded]. Can be
  /// listened to once.
  Stream<CastEvent> get events;

  /// Hands [media] to the device under the name [id], which has to be new.
  /// Whatever played before is over once the device accepts it.
  void load(
    int id,
    CastMedia media, {
    Duration position = Duration.zero,
    bool paused = false,
  });

  /// Stops what plays; the session stays.
  void clear();

  void play();
  void pause();
  void seek(Duration position);

  /// The device's own volume, `0.0` to `1.0`.
  void setVolume(double level);
  void setMuted(bool muted);

  /// Asks the device where it is, after a time in the background.
  void refresh();

  /// Ends the session, and with it every address the device was given.
  void leave();
}

sealed class CastEvent {
  const CastEvent();
}

/// The device proved it is a genuine Cast device and can be given a track.
class CastReady extends CastEvent {
  const CastReady(this.fingerprint);

  /// What it can be recognised by next time.
  final String fingerprint;
}

class CastVolumeChanged extends CastEvent {
  const CastVolumeChanged(this.volume);

  final CastVolume volume;
}

class CastPlaybackChanged extends CastEvent {
  const CastPlaybackChanged(this.status);

  final CastPlaybackStatus status;
}

/// The device took the track loaded as [id].
class CastAccepted extends CastEvent {
  const CastAccepted(this.id);

  final int id;
}

/// The track loaded as [id] isn't going to play, or stopped with an error.
class CastRejected extends CastEvent {
  const CastRejected(this.id);

  final int id;
}

class CastEnded extends CastEvent {
  const CastEnded(this.end);

  final CastEnd end;
}
