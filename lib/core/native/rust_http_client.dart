import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'api/http.dart' as rust;
import 'linthra_bridge.dart';
import 'rust_rail.dart';

/// A `package:http` client whose requests go out through the Rust core
/// (native/linthra_core/src/http/), with TLS checked by the platform's trust
/// store: the server clients keep their own code and swap only how a request
/// travels.
///
/// The body streams as Rust reads it. Pausing the response's stream pauses
/// the read (at most 512 KB waits in memory), and cancelling it stops the read
/// there: a probe that only wants the status and headers of a
/// track never downloads it, even from a server that ignores the range.
///
/// A failure is a [http.ClientException] that says what kind it was and
/// never carries the URL, which can hold credentials. A TLS failure reads as
/// one (`handshake`, `certificate`) to the clients' classifiers.
///
/// When the Rust core itself breaks (its bridge doesn't start, or a request
/// panics there) rather than the server or the network failing, [rail]
/// switches: that request goes again through `package:http` on the spot,
/// and so does every later one, from every client, for the rest of the
/// session. The user sees an answer, not the break. The platform's stack
/// is a step down on Android (it doesn't trust CAs the user installed), but
/// it is a working step down.
class RustHttpClient extends http.BaseClient {
  /// An API client: each request has 20 seconds and at most 64 MB of body.
  RustHttpClient({
    http.Client Function()? fallback,
    @visibleForTesting RustFetch fetch = rust.httpFetch,
  })  : download = false,
        _newFallback = fallback ?? http.Client.new,
        _fetch = fetch;

  /// A client for tracks saved offline: no overall time or size limit, an
  /// answer that starts within a few minutes. The caller stops a body that
  /// stalls (see `downloadResponseBody`).
  RustHttpClient.downloads({
    http.Client Function()? fallback,
    @visibleForTesting RustFetch fetch = rust.httpFetch,
  })  : download = true,
        _newFallback = fallback ?? http.Client.new,
        _fetch = fetch;

  /// Whether requests are downloads (see [RustHttpClient.downloads]).
  final bool download;

  /// The switch from Rust to `package:http`, shared by every client: one
  /// break in the core moves all requests over.
  static final RustRail rail = RustRail('http');

  final http.Client Function() _newFallback;
  http.Client? _fallback;
  final RustFetch _fetch;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final Uint8List body = await request.finalize().toBytes();
    return rail.run(
      () => _sendThroughRust(request, body),
      () => (_fallback ??= _newFallback()).send(_copy(request, body)),
    );
  }

  /// [request] again, with the body it was finalized with, for the second
  /// path: a finalized request can't be sent twice.
  static http.Request _copy(http.BaseRequest request, Uint8List body) =>
      http.Request(request.method, request.url)
        ..headers.addAll(request.headers)
        ..followRedirects = request.followRedirects
        ..maxRedirects = request.maxRedirects
        ..persistentConnection = request.persistentConnection
        ..bodyBytes = body;

  @override
  void close() {
    _fallback?.close();
    super.close();
  }

  Future<http.StreamedResponse> _sendThroughRust(
    http.BaseRequest request,
    Uint8List body,
  ) async {
    await LinthraBridgeLoader.ensureReady();
    final rust.HttpPace pace = rust.HttpPace();
    final Stream<rust.HttpPart> parts = _fetch(
      method: request.method,
      url: request.url.toString(),
      headers: <rust.HttpHeader>[
        for (final MapEntry<String, String> header in request.headers.entries)
          rust.HttpHeader(name: header.key, value: header.value),
      ],
      body: body.isEmpty && request.method == 'GET' ? null : body,
      followRedirects: request.followRedirects,
      download: download,
      pace: pace,
    );

    final Completer<http.StreamedResponse> head =
        Completer<http.StreamedResponse>();
    late final StreamSubscription<rust.HttpPart> subscription;
    final StreamController<List<int>> bodyStream = StreamController<List<int>>(
      onPause: () => subscription.pause(),
      onResume: () => subscription.resume(),
      // Cancelling the body cancels the Rust stream, which stops the read.
      onCancel: () {
        pace.cancel();
        return subscription.cancel();
      },
    );
    subscription = parts.listen(
      (rust.HttpPart part) {
        final rust.HttpFailure? failure = part.failure;
        if (!head.isCompleted) {
          if (failure != null) {
            head.completeError(_exception(failure));
            subscription.cancel();
            return;
          }
          head.complete(
            http.StreamedResponse(
              bodyStream.stream,
              part.status ?? 0,
              headers: _headers(part.headers),
              request: request,
            ),
          );
          return;
        }
        if (failure != null) {
          final http.ClientException broke = _exception(failure);
          // Too late to answer on the other path; the next request will.
          if (broke is RustCoreFault) rail.trip(broke);
          bodyStream.addError(broke);
          bodyStream.close();
          return;
        }
        pace.taken();
        bodyStream.add(part.chunk);
      },
      // The bridge itself failed, or Rust closed the stream without a
      // part: every path in the core sends one first, so this is the core
      // breaking, not the server.
      onError: (Object error, StackTrace stackTrace) {
        final RustHttpCoreFailure failed =
            RustHttpCoreFailure('The request failed in the Rust core');
        if (!head.isCompleted) {
          head.completeError(failed, stackTrace);
        } else {
          rail.trip(failed);
          bodyStream.addError(failed, stackTrace);
        }
      },
      onDone: () {
        if (!head.isCompleted) {
          head.completeError(
            RustHttpCoreFailure('The Rust core closed without an answer'),
          );
        }
        bodyStream.close();
      },
      cancelOnError: true,
    );
    return head.future;
  }

  /// [headers] as `package:http` keeps them: lower-cased names, repeated
  /// ones joined with a comma.
  static Map<String, String> _headers(List<rust.HttpHeader> headers) {
    final Map<String, String> joined = <String, String>{};
    for (final rust.HttpHeader header in headers) {
      final String name = header.name.toLowerCase();
      final String? before = joined[name];
      joined[name] = before == null ? header.value : '$before, ${header.value}';
    }
    return joined;
  }

  static http.ClientException _exception(rust.HttpFailure failure) =>
      switch (failure) {
        rust.HttpFailure.internal =>
          RustHttpCoreFailure('The request broke in the Rust core'),
        rust.HttpFailure.insecure => http.ClientException(
            'TLS handshake failed: the server certificate is not trusted',
          ),
        rust.HttpFailure.timedOut =>
          http.ClientException('The request timed out'),
        rust.HttpFailure.unreachable =>
          http.ClientException('The server could not be reached'),
        rust.HttpFailure.badResponse =>
          http.ClientException('The server sent an invalid answer'),
        rust.HttpFailure.badRequest =>
          http.ClientException('The request could not be made'),
      };
}

/// The bridge call a [RustHttpClient] sends through: `httpFetch`, or a fake
/// that breaks the way the core can, in tests.
typedef RustFetch = Stream<rust.HttpPart> Function({
  required String method,
  required String url,
  required List<rust.HttpHeader> headers,
  Uint8List? body,
  required bool followRedirects,
  required bool download,
  required rust.HttpPace pace,
});

/// The Rust core broke on a request (see [RustHttpClient.rail]). Still a
/// [http.ClientException], so a caller that sees one mid-body handles it as
/// a dropped connection.
class RustHttpCoreFailure extends http.ClientException
    implements RustCoreFault {
  RustHttpCoreFailure(super.message);
}
