import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:linthra/core/models/webdav_session.dart';
import 'package:linthra/core/native/api/webdav.dart';
import 'package:linthra/core/sources/webdav/webdav_client.dart';
import 'package:linthra/core/sources/webdav/webdav_exception.dart';

// The way from a session to the Rust core and back, against a server on this
// machine. How servers answer is tested in native/linthra_core/src/webdav/.

const String _listing = '''
<?xml version="1.0"?>
<d:multistatus xmlns:d="DAV:">
  <d:response><d:href>/dav/</d:href><d:propstat>
    <d:prop><d:resourcetype><d:collection/></d:resourcetype></d:prop>
    <d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>
  <d:response><d:href>/dav/Caf%C3%A9%20Jazz/</d:href><d:propstat>
    <d:prop><d:resourcetype><d:collection/></d:resourcetype></d:prop>
    <d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>
  <d:response><d:href>/dav/song.flac</d:href><d:propstat>
    <d:prop><d:resourcetype/></d:prop>
    <d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>
</d:multistatus>
''';

final List<int> _song = List<int>.generate(100000, (int i) => i * i % 251);

void main() {
  late HttpServer server;
  late List<HttpRequest> requests;

  setUp(() async {
    requests = <HttpRequest>[];
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((HttpRequest request) async {
      requests.add(request);
      await request.drain<void>();
      final HttpResponse response = request.response;
      if (request.headers.value('authorization') !=
          'Basic ${base64.encode(utf8.encode('alice:hunter2'))}') {
        response
          ..statusCode = 401
          ..headers.set('www-authenticate', 'Basic realm="nas"');
      } else if (request.method == 'GET') {
        if (request.uri.path.endsWith('song.flac')) {
          response.add(_song);
        } else {
          response.statusCode = 404;
        }
      } else {
        response
          ..statusCode = 207
          ..headers.set('content-type', 'application/xml')
          ..write(_listing);
      }
      await response.close();
    });
  });

  WebDavSession session({bool allowCleartext = true, String? password}) =>
      WebDavSession(
        address: 'http://127.0.0.1:${server.port}/dav',
        username: 'alice',
        password: password ?? 'hunter2',
        allowCleartext: allowCleartext,
      );

  Matcher failsWith(WebdavProblem problem) => throwsA(
        isA<WebDavException>()
            .having((WebDavException e) => e.problem, 'problem', problem),
      );

  test('a folder is listed with the account of the session', () async {
    final WebdavAnswer answer =
        await RustWebDavClient(session()).openFolder('');

    expect(answer.folders.single.name, 'Café Jazz');
    expect(answer.folders.single.path, 'Caf%C3%A9%20Jazz');
    expect(answer.audioFiles, 1);
    for (final HttpRequest request in requests) {
      expect(request.method, 'PROPFIND');
      expect('${request.uri}', isNot(contains('hunter2')));
    }
  });

  test('a song plays from an address that says nothing of the server',
      () async {
    final RustWebDavClient client = RustWebDavClient(session());
    final Uri url = await client.openSong('Caf%C3%A9%20Jazz/song.flac');

    expect(url.host, '127.0.0.1');
    expect(url.port, isNot(server.port));
    expect('$url', isNot(anyOf(contains('hunter2'), contains('Jazz'))));

    Future<List<int>> play() async {
      final HttpClient player = HttpClient();
      addTearDown(() => player.close(force: true));
      final HttpClientResponse answer =
          await (await player.getUrl(url)).close();
      return <int>[for (final List<int> part in await answer.toList()) ...part];
    }

    expect(await play(), _song);
    expect(requests.last.uri.path, '/dav/Caf%C3%A9%20Jazz/song.flac');

    client.close();
    await expectLater(play(), throwsA(isA<SocketException>()));
    await expectLater(
      client.openSong('song.flac'),
      failsWith(WebdavProblem.internal),
    );
  });

  test('a song that is gone is told apart', () async {
    final RustWebDavClient client = RustWebDavClient(session());
    addTearDown(client.close);
    await expectLater(
      client.openSong('gone.flac'),
      failsWith(WebdavProblem.missing),
    );
  });

  test('without a yes, the password never leaves over http', () async {
    await expectLater(
      RustWebDavClient(session(allowCleartext: false)).openFolder(''),
      failsWith(WebdavProblem.cleartext),
    );
    for (final HttpRequest request in requests) {
      expect(request.headers.value('authorization'), isNull);
    }
  });

  test('a refused password is told apart, and never quoted', () async {
    const String wrong = 'not-the-password';
    Object? thrown;
    try {
      await RustWebDavClient(session(password: wrong)).checkFolder('');
    } catch (error) {
      thrown = error;
    }
    expect(
      thrown,
      isA<WebDavException>()
          .having((WebDavException e) => e.problem, 'problem',
              WebdavProblem.loginRefused)
          .having((WebDavException e) => e.needsSignIn, 'needsSignIn', isTrue),
    );
    expect('$thrown', isNot(contains(wrong)));
    expect('$thrown', isNot(contains('127.0.0.1')));
  });

  test('what stops it beforehand stops the request', () async {
    final RustWebDavClient client = RustWebDavClient(
      session(),
      beforeAsking: () async => throw StateError('no local network'),
    );
    await expectLater(client.openFolder(''), throwsStateError);
    expect(requests, isEmpty);
  });
}
