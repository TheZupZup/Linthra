import 'package:flutter_test/flutter_test.dart';
import 'package:linthra/core/native/api/cast.dart';

/// The Rust agent through its bridge, as far as that goes without a Cast
/// device. A whole session is played against a made-up one in
/// native/linthra_core/src/cast/agent_test.rs.
///
/// The app's own way to it, AgentCastTransport, refuses while casting is
/// contained: see cast_containment_test.dart.
void main() {
  test('an address that is not on this network is refused', () async {
    for (final String host in <String>['127.0.0.1', '8.8.8.8', 'name.local']) {
      final List<CastReport> reports =
          await CastAgent().open(host: host, port: 8009).toList();

      expect(reports, hasLength(1), reason: host);
      expect(reports.single.kind, CastReportKind.ended, reason: host);
      expect(reports.single.end, CastEnd.unreachable, reason: host);
    }
  });

  test('nothing said to a session that is over does anything', () async {
    final CastAgent agent = CastAgent();
    await agent.open(host: '127.0.0.1', port: 8009).drain<void>();

    agent
      ..load(
        track: const CastTrack(
          id: 1,
          url: 'http://s/x',
          contentType: 'audio/x',
          title: 'T',
          positionMs: 0,
          paused: false,
        ),
      )
      ..play()
      ..pause()
      ..seek(positionMs: 1000)
      ..setVolume(level: 0.5)
      ..setMuted(muted: true)
      ..refresh()
      ..clear()
      ..leave()
      ..leave();
  });
}
