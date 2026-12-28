import 'package:bonsoir/bonsoir.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linthra/core/native/api/cast.dart';
import 'package:linthra/core/services/cast/bonsoir_cast_discovery.dart';

void main() {
  CastAnswer? answer({String? host = '192.168.1.40'}) =>
      BonsoirCastDiscovery.answerOf(
        ResolvedBonsoirService.ignoreNorms(
          name: 'Chromecast-Audio-abc123',
          type: '_googlecast._tcp',
          port: 8009,
          host: host,
          attributes: const <String, String>{
            'id': 'abc123',
            'fn': 'Salon',
            'md': 'Chromecast Audio',
          },
        ),
      );

  test('what a device announces is passed on as it is', () {
    expect(
      answer(),
      const CastAnswer(
        service: 'Chromecast-Audio-abc123',
        host: '192.168.1.40',
        port: 8009,
        id: 'abc123',
        name: 'Salon',
        model: 'Chromecast Audio',
      ),
    );
  });

  test('one that does not say where it is is not', () {
    expect(answer(host: null), isNull);
  });
}
