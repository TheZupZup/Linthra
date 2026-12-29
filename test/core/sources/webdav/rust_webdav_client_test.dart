import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:linthra/core/models/webdav_session.dart';
import 'package:linthra/core/native/api/webdav.dart';
import 'package:linthra/core/native/linthra_bridge.dart';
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
  <d:response><d:href>/dav/Best.m3u8</d:href><d:propstat>
    <d:prop><d:resourcetype/></d:prop>
    <d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>
  <d:response><d:href>/dav/song.flac</d:href><d:propstat>
    <d:prop><d:resourcetype/></d:prop>
    <d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>
</d:multistatus>
''';

final List<int> _song = List<int>.generate(100000, (int i) => i * i % 251);

const List<int> _cover = <int>[0xFF, 0xD8, 0xFF, 0xE0, 1, 2, 3];

Future<List<int>> _load(Uri url) async {
  final HttpClient client = HttpClient();
  try {
    final HttpClientResponse answer = await (await client.getUrl(url)).close();
    if (answer.statusCode != 200) throw HttpException('${answer.statusCode}');
    return <int>[for (final List<int> part in await answer.toList()) ...part];
  } finally {
    client.close(force: true);
  }
}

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
          response
            ..contentLength = _song.length
            ..add(_song);
        } else if (request.uri.path.endsWith('cover%20%231.jpg')) {
          response.add(_cover);
        } else if (request.uri.path.endsWith('Best.m3u8')) {
          response.add(utf8.encode('#PLAYLIST:Été\nCafé Jazz/1.mp3\nno.mp3'));
        } else if (request.uri.path.endsWith('song.lrc')) {
          response.write('[00:01.00]Only love');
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
    expect(answer.songs, hasLength(1));
    for (final HttpRequest request in requests) {
      expect(request.method, 'PROPFIND');
      expect('${request.uri}', isNot(contains('hunter2')));
    }
  });

  test('a playlist file gives the songs the library has', () async {
    final RustWebDavClient client = RustWebDavClient(session());
    final WebdavPlaylistFile file =
        (await client.openFolder('')).playlists.single;
    expect((file.name, file.path), ('Best.m3u8', 'Best.m3u8'));

    const List<String> library = <String>[
      'webdav:song.flac',
      'webdav:Caf%C3%A9%20Jazz/1.mp3',
    ];
    final WebdavPlaylist playlist = await client.readPlaylist(
      file.path,
      musicFolder: '',
      library: library,
    );
    expect(playlist.name, 'Été');
    expect(playlist.songs, <String>[library.last]);
    expect(playlist.missing, 1);

    await expectLater(
      client.readPlaylist('gone.m3u', musicFolder: '', library: library),
      failsWith(WebdavProblem.missing),
    );
  });

  test('a song plays from an address that says nothing of the server',
      () async {
    final RustWebDavClient client = RustWebDavClient(session());
    final Uri url = await client.openSong('Caf%C3%A9%20Jazz/song.flac');

    expect(url.host, '127.0.0.1');
    expect(url.port, isNot(server.port));
    expect('$url', isNot(anyOf(contains('hunter2'), contains('Jazz'))));

    expect(await _load(url), _song);
    expect(requests.last.uri.path, '/dav/Caf%C3%A9%20Jazz/song.flac');

    client.close();
    await expectLater(_load(url), throwsA(isA<SocketException>()));
    await expectLater(
      client.openSong('song.flac'),
      failsWith(WebdavProblem.internal),
    );
  });

  test('a song that plays is kept, without a trace in the folder', () async {
    final Directory folder =
        Directory('${Directory.systemTemp.createTempSync().path}/webdav');
    addTearDown(() => folder.parent.delete(recursive: true));
    final RustWebDavClient client = RustWebDavClient(
      session(),
      playingFolder: () async => folder.path,
    )..playback(waitsForSound: true);
    addTearDown(client.close);
    const Duration duration = Duration(seconds: 1);
    final Uri url = await client.openSong('song.flac', duration: duration);
    client.playback(waitsForSound: true);

    expect(await _load(url), _song);
    client.playback(waitsForSound: false);
    requests.clear();
    expect(await client.openSong('song.flac', duration: duration), url);
    expect(await _load(url), _song);
    expect(requests, isEmpty);
    expect(folder.listSync(), isEmpty);
  });

  test('the first song of a slow server starts once that is worth it',
      () async {
    // The start of a song of 100 seconds, and no more.
    final HttpServer slow =
        await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => slow.close(force: true));
    slow.listen((HttpRequest request) async {
      request.response
        ..contentLength = 1000000
        ..add(Uint8List(50000));
      await request.response.flush();
    });
    final Directory folder = Directory.systemTemp.createTempSync();
    addTearDown(() => folder.delete(recursive: true));
    final RustWebDavClient client = RustWebDavClient(
      WebDavSession(
        address: 'http://127.0.0.1:${slow.port}',
        username: 'alice',
        password: 'hunter2',
        allowCleartext: true,
      ),
      playingFolder: () async => folder.path,
    );
    addTearDown(client.close);

    Future<int> comes() async {
      final Uri url = await client.openSong(
        'song.flac',
        duration: const Duration(seconds: 100),
      );
      final HttpClient player = HttpClient()..findProxy = (_) => 'DIRECT';
      int came = 0;
      final HttpClientResponse song = await (await player.getUrl(url)).close();
      final StreamSubscription<List<int>> reading =
          song.listen((List<int> part) => came += part.length, onError: (_) {});
      await Future<void>.delayed(const Duration(milliseconds: 500));
      await reading.cancel();
      player.close(force: true);
      return came;
    }

    // The player says so before the server was ever asked for anything.
    client.playback(waitsForSound: true);
    expect(await comes(), 0);
    client.playback(waitsForSound: false);
    expect(await comes(), 50000);
  });

  test('a song plays without a folder to keep it in', () async {
    final RustWebDavClient client = RustWebDavClient(
      session(),
      playingFolder: () async => throw const FileSystemException('no'),
    );
    addTearDown(client.close);
    expect(await _load(await client.openSong('song.flac')), _song);
  });

  test('a cover is loaded from this device, until the server is left',
      () async {
    final RustWebDavClient client = RustWebDavClient(session());
    await LinthraBridgeLoader.ensureReady();
    final Uri url = client.coverUrl('A/cover%20%231.jpg')!;

    expect(url.host, '127.0.0.1');
    expect(url.port, isNot(server.port));
    expect('$url', isNot(contains('hunter2')));
    expect(client.coverUrl('A/cover%20%231.jpg'), url);
    // Nothing was asked yet: this runs while the screen is built.
    expect(requests, isEmpty);

    expect(await _load(url), _cover);
    expect(requests.last.uri.path, '/dav/A/cover%20%231.jpg');
    await expectLater(
      _load(client.coverUrl('A/gone.jpg')!),
      throwsA(isA<HttpException>()),
    );

    client.close();
    expect(client.coverUrl('A/cover%20%231.jpg'), isNull);
    await expectLater(_load(url), throwsA(isA<SocketException>()));
  });

  test('lyrics are read from the file next to the song', () async {
    final RustWebDavClient client = RustWebDavClient(session());
    addTearDown(client.close);

    expect(
      await client.readLyrics('A%20B/song.flac', extension: 'lrc'),
      '[00:01.00]Only love',
    );
    expect(requests.last.uri.path, '/dav/A%20B/song.lrc');
    expect(await client.readLyrics('A/song.flac', extension: 'txt'), isNull);

    final RustWebDavClient refused =
        RustWebDavClient(session(password: 'wrong'));
    addTearDown(refused.close);
    await expectLater(
      refused.readLyrics('A/song.flac', extension: 'lrc'),
      failsWith(WebdavProblem.loginRefused),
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
