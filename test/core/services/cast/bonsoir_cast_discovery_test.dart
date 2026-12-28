import 'package:bonsoir/bonsoir.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linthra/core/services/cast/bonsoir_cast_discovery.dart';
import 'package:linthra/core/services/cast/cast_discovery.dart';

void main() {
  CastReceiver? receiver({
    String? host = '192.168.1.40',
    Map<String, String> attributes = const <String, String>{
      'id': 'abc123',
      'fn': 'Salon',
      'md': 'Chromecast Audio',
    },
  }) =>
      BonsoirCastDiscovery.receiverOf(
        ResolvedBonsoirService.ignoreNorms(
          name: 'Chromecast-Audio-abc123',
          type: '_googlecast._tcp',
          port: 8009,
          host: host,
          attributes: attributes,
        ),
      );

  test('a device goes by the name and the id it announces', () {
    final CastReceiver found = receiver()!;

    expect(found.device.id, 'abc123');
    expect(found.device.name, 'Salon');
    expect(found.host, '192.168.1.40');
    expect(found.port, 8009);
  });

  test('one that announces little is still listed', () {
    final CastReceiver found =
        receiver(attributes: const <String, String>{'fn': ' '})!;

    expect(found.device.id, 'Chromecast-Audio-abc123');
    expect(found.device.name, 'Chromecast-Audio-abc123');
  });

  test('one without an IPv4 address is not', () {
    for (final String? host in <String?>[null, '', 'fe80::1', 'tv.local']) {
      expect(receiver(host: host), isNull, reason: '$host');
    }
  });
}
