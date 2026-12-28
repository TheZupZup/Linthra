import '../../models/cast_media.dart';
import '../../models/cast_playback_status.dart';
import '../../models/cast_volume.dart';
import '../../models/playback_state.dart';
import '../../native/api/cast.dart';
import '../../native/linthra_bridge.dart';
import 'cast_containment.dart';
import 'cast_discovery.dart';
import 'cast_transport.dart';

/// [CastTransport] over the Linthra agent in the Rust core
/// (native/linthra_core/src/cast/).
///
/// The agent holds the connection to the device and fetches the music for it.
/// It takes a track with its real address and login, and gives the device an
/// address on this phone instead; no code on this side can send the device
/// anything else.
///
/// While [CastContainment] is active it opens nothing, whoever asks.
class AgentCastTransport implements CastTransport {
  const AgentCastTransport();

  @override
  CastSession open(CastReceiver receiver, {String? known}) {
    if (CastContainment.isActive) {
      throw CastContainmentError('connecting to a receiver');
    }
    LinthraBridgeLoader.requireUp();
    return _AgentSession(receiver, known);
  }
}

class _AgentSession implements CastSession {
  _AgentSession(CastReceiver receiver, String? known) {
    events = _agent
        .open(host: receiver.host, port: receiver.port, known: known)
        .map(_eventOf);
  }

  final CastAgent _agent = CastAgent();

  @override
  late final Stream<CastEvent> events;

  static CastEvent _eventOf(CastReport report) => switch (report.kind) {
        CastReportKind.ready => CastReady(report.fingerprint!),
        CastReportKind.volume => CastVolumeChanged(
            CastVolume(
              level: report.level,
              muted: report.muted,
              controllable: report.controllable,
            ),
          ),
        CastReportKind.playback => CastPlaybackChanged(
            CastPlaybackStatus(
              status: switch (report.playback) {
                CastPlayback.loading => PlaybackStatus.loading,
                CastPlayback.playing => PlaybackStatus.playing,
                CastPlayback.paused => PlaybackStatus.paused,
                CastPlayback.finished => PlaybackStatus.completed,
              },
              position: Duration(milliseconds: report.positionMs),
              duration: Duration(milliseconds: report.durationMs ?? 0),
            ),
          ),
        CastReportKind.accepted => CastAccepted(report.id),
        CastReportKind.rejected => CastRejected(report.id),
        CastReportKind.ended => CastEnded(report.end),
      };

  @override
  void load(
    int id,
    CastMedia media, {
    Duration position = Duration.zero,
    bool paused = false,
  }) {
    if (CastContainment.isActive) {
      throw CastContainmentError('a media handoff');
    }
    _agent.load(
      track: CastTrack(
        id: id,
        url: media.url.toString(),
        contentType: media.contentType,
        title: media.title,
        artist: media.artist,
        album: media.album,
        durationMs: media.duration?.inMilliseconds,
        artwork: media.artworkUrl?.toString(),
        positionMs: position.inMilliseconds,
        paused: paused,
      ),
    );
  }

  @override
  void clear() => _agent.clear();

  @override
  void play() => _agent.play();

  @override
  void pause() => _agent.pause();

  @override
  void seek(Duration position) =>
      _agent.seek(positionMs: position.inMilliseconds);

  @override
  void setVolume(double level) => _agent.setVolume(level: level);

  @override
  void setMuted(bool muted) => _agent.setMuted(muted: muted);

  @override
  void refresh() => _agent.refresh();

  @override
  void leave() => _agent.leave();
}
