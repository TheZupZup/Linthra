import 'package:flutter_test/flutter_test.dart';
import 'package:linthra/core/models/cast_media.dart';
import 'package:linthra/core/models/cast_state.dart';
import 'package:linthra/core/services/cast/agent_cast_transport.dart';
import 'package:linthra/core/services/cast/cast_discovery.dart';
import 'package:linthra/core/services/cast/cast_transport.dart';

/// Through the real Rust agent, as far as that goes without a Cast device. A
/// whole session is played against a made-up one in
/// native/linthra_core/src/cast/agent_test.rs.
void main() {
  CastSession open(String host) => const AgentCastTransport().open(
        CastReceiver(
          device: const CastDevice(id: 'd', name: 'D'),
          host: host,
          port: 8009,
        ),
      );

  test('an address that is not on this network is refused', () async {
    for (final String host in <String>['127.0.0.1', '8.8.8.8', 'name.local']) {
      final List<CastEvent> events = await open(host).events.toList();

      expect(events, hasLength(1), reason: host);
      expect((events.single as CastEnded).end, CastEnd.unreachable);
    }
  });

  test('nothing said to a session that is over does anything', () async {
    final CastSession session = open('127.0.0.1');
    await session.events.drain<void>();

    session
      ..load(1, CastMedia(url: Uri.parse('http://s/x'), contentType: 'audio/x'))
      ..play()
      ..pause()
      ..seek(const Duration(seconds: 1))
      ..setVolume(0.5)
      ..setMuted(true)
      ..refresh()
      ..clear()
      ..leave()
      ..leave();
  });
}
