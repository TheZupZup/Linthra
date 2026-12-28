import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart'
    show PanicException;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:linthra/core/diagnostics/safe_event_log.dart';
import 'package:linthra/core/native/api/http.dart' as rust;
import 'package:linthra/core/native/rust_http_client.dart';
import 'package:linthra/core/native/rust_rail.dart';

/// Fault injection for the switch from the Rust core to a second path: the
/// core breaks the ways it can (a panic, the bridge down, a stream that ends
/// without a part) and the caller must still get its answer.
void main() {
  setUp(() {
    RustHttpClient.rail.reset();
    SafeEventLog.instance.clear();
  });

  int railLogs() => SafeEventLog.instance.events
      .where((SafeEvent e) => e.category == 'rust-rail')
      .length;

  group('RustRail', () {
    test('stays on Rust while Rust answers', () async {
      final RustRail rail = RustRail('test');
      expect(await rail.run(() async => 'rust', () async => 'second'), 'rust');
      expect(rail.switched, isFalse);
    });

    test('a panic switches, and that same call gets its answer', () async {
      final RustRail rail = RustRail('test');
      final String answer = await rail.run(
        () async => throw PanicException('injected'),
        () async => 'second',
      );
      expect(answer, 'second');
      expect(rail.switched, isTrue);
    });

    test('once switched, Rust is never tried again', () async {
      final RustRail rail = RustRail('test');
      int rustCalls = 0;
      Future<String> rustPath() async {
        rustCalls++;
        throw RustCoreUnavailable('injected');
      }

      for (int i = 0; i < 5; i++) {
        expect(await rail.run(rustPath, () async => 'second'), 'second');
      }
      expect(rustCalls, 1);
    });

    test('an answer that is an error does not switch', () async {
      final RustRail rail = RustRail('test');
      await expectLater(
        rail.run(
          () async => throw http.ClientException('The server is down'),
          () async => 'second',
        ),
        throwsA(isA<http.ClientException>()),
      );
      // A plain StateError is an answer too; only the core's own type is a
      // fault.
      await expectLater(
        rail.run(() async => throw StateError('limit'), () async => ''),
        throwsStateError,
      );
      expect(rail.switched, isFalse);
    });

    test('runSync switches on a fault and answers that same call', () {
      final RustRail rail = RustRail('test');
      int rustCalls = 0;
      String rustPath() {
        rustCalls++;
        throw PanicException('injected');
      }

      expect(rail.runSync(() => 'rust', () => 'second'), 'rust');
      for (int i = 0; i < 3; i++) {
        expect(rail.runSync(rustPath, () => 'second'), 'second');
      }
      expect(rustCalls, 1);
      expect(rail.switched, isTrue);
    });

    test('runSync rethrows an answer without switching', () {
      final RustRail rail = RustRail('test');
      expect(
        () => rail.runSync<String>(() => throw StateError('no'), () => ''),
        throwsStateError,
      );
      expect(rail.switched, isFalse);
    });

    test('the switch is logged once, without the fault text', () async {
      final RustRail rail = RustRail('test');
      for (int i = 0; i < 3; i++) {
        await rail.run(
          () async => throw PanicException('/home/me/secret?token=1'),
          () async => '',
        );
      }
      final List<SafeEvent> logged = SafeEventLog.instance.events
          .where((SafeEvent e) => e.category == 'rust-rail')
          .toList();
      expect(logged, hasLength(1));
      expect(logged.single.detail, 'test:panic');
    });
  });

  group('RustHttpClient', () {
    final List<http.BaseRequest> secondPath = <http.BaseRequest>[];
    late int rustCalls;

    setUp(() {
      secondPath.clear();
      rustCalls = 0;
    });

    http.Client fallback() => MockClient((http.Request request) async {
          secondPath.add(request);
          return http.Response('from the second path: ${request.body}', 200);
        });

    RustFetch breaking(Stream<rust.HttpPart> Function() parts) => ({
          required String method,
          required String url,
          required List<rust.HttpHeader> headers,
          Uint8List? body,
          required bool followRedirects,
          required bool download,
          required rust.HttpPace pace,
        }) {
          rustCalls++;
          return parts();
        };

    rust.HttpPart failed(rust.HttpFailure failure) => rust.HttpPart(
          headers: const <rust.HttpHeader>[],
          chunk: Uint8List(0),
          failure: failure,
        );

    final Map<String, Stream<rust.HttpPart> Function()> breaks =
        <String, Stream<rust.HttpPart> Function()>{
      'a panic in the request': () =>
          Stream<rust.HttpPart>.value(failed(rust.HttpFailure.internal)),
      'the bridge failing': () =>
          Stream<rust.HttpPart>.error(PanicException('injected')),
      'a stream that ends with no part': () =>
          const Stream<rust.HttpPart>.empty(),
    };

    for (final MapEntry<String, Stream<rust.HttpPart> Function()> broken
        in breaks.entries) {
      test('${broken.key} is answered on the second path', () async {
        final RustHttpClient client = RustHttpClient(
          fallback: fallback,
          fetch: breaking(broken.value),
        );
        final http.Response response = await client.post(
          Uri.parse('http://127.0.0.1:9/rest/ping'),
          headers: <String, String>{'x-token': 'abc'},
          body: 'payload',
        );
        expect(response.statusCode, 200);
        expect(response.body, 'from the second path: payload');
        expect(secondPath.single.headers['x-token'], 'abc');
        expect(RustHttpClient.rail.switched, isTrue);
        expect(railLogs(), 1);

        // Every later request, from any client, skips Rust.
        final RustHttpClient another = RustHttpClient.downloads(
          fallback: fallback,
          fetch: breaking(broken.value),
        );
        await another.get(Uri.parse('http://127.0.0.1:9/track'));
        expect(rustCalls, 1);
        expect(secondPath, hasLength(2));
        expect(railLogs(), 1);
      });
    }

    test('a server that fails is an answer, not a switch', () async {
      final RustHttpClient client = RustHttpClient(
        fallback: fallback,
        fetch: breaking(
          () => Stream<rust.HttpPart>.value(
            failed(rust.HttpFailure.unreachable),
          ),
        ),
      );
      await expectLater(
        client.get(Uri.parse('http://127.0.0.1:9/')),
        throwsA(
          isA<http.ClientException>().having((http.ClientException e) => e,
              'type', isNot(isA<RustCoreFault>())),
        ),
      );
      expect(RustHttpClient.rail.switched, isFalse);
      expect(secondPath, isEmpty);
    });

    test('a break mid-body fails that body and moves the next request',
        () async {
      final RustHttpClient client = RustHttpClient(
        fallback: fallback,
        fetch: breaking(
          () => Stream<rust.HttpPart>.fromIterable(<rust.HttpPart>[
            rust.HttpPart(
              status: 200,
              headers: const <rust.HttpHeader>[],
              chunk: Uint8List(0),
            ),
            rust.HttpPart(
              headers: const <rust.HttpHeader>[],
              chunk: Uint8List.fromList(utf8.encode('half')),
            ),
            failed(rust.HttpFailure.internal),
          ]),
        ),
      );
      final http.StreamedResponse first =
          await client.send(http.Request('GET', Uri.parse('http://x/a')));
      await expectLater(
        first.stream.bytesToString(),
        throwsA(isA<RustHttpCoreFailure>()),
      );
      expect(RustHttpClient.rail.switched, isTrue);
      final http.Response next = await client.get(Uri.parse('http://x/b'));
      expect(next.statusCode, 200);
      expect(rustCalls, 1);
    });

    test('through the real core, a working request stays on Rust', () async {
      // The bridge is up in tests (flutter_test_config.dart); a request to a
      // closed port is the server failing, which must not switch.
      final RustHttpClient client = RustHttpClient(fallback: fallback);
      await expectLater(
        client.get(Uri.parse('http://127.0.0.1:9/')),
        throwsA(isA<http.ClientException>()),
      );
      expect(RustHttpClient.rail.switched, isFalse);
      expect(secondPath, isEmpty);
    });
  });
}
