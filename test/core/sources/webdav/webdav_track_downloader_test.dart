import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:linthra/core/models/track.dart';
import 'package:linthra/core/models/webdav_session.dart';
import 'package:linthra/core/native/api/webdav.dart';
import 'package:linthra/core/services/remote_track_downloader.dart';
import 'package:linthra/core/sources/webdav/webdav_client.dart';
import 'package:linthra/core/sources/webdav/webdav_exception.dart';
import 'package:linthra/core/sources/webdav/webdav_track_downloader.dart';

import 'fake_webdav_client.dart';

// Through the Rust core, against a server on this machine.

const Track _track = Track(id: '1', title: 'Song', uri: 'webdav:A/01.FLAC');

final List<int> _song = List<int>.generate(400000, (int i) => i * i % 251);

void main() {
  late HttpServer server;
  late List<String?> ranges;

  /// Hangs up after so many bytes, for as many answers as there are here.
  late List<int> cuts;
  late String version;

  setUp(() async {
    ranges = <String?>[];
    cuts = <int>[];
    version = '"1"';
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((HttpRequest request) async {
      final String? range = request.headers.value('range');
      ranges.add(range);
      final int from =
          int.parse(RegExp(r'bytes=(\d+)-').firstMatch(range!)!.group(1)!);
      final int length = _song.length - from;
      final Socket socket =
          await request.response.detachSocket(writeHeaders: false);
      socket.write('HTTP/1.1 206 Partial Content\r\n'
          'Content-Range: bytes $from-${_song.length - 1}/${_song.length}\r\n'
          'Content-Length: $length\r\n'
          'Content-Type: application/octet-stream\r\n'
          'ETag: $version\r\nConnection: close\r\n\r\n');
      final int sent = cuts.isEmpty ? length : min(cuts.removeAt(0), length);
      socket.add(_song.sublist(from, from + sent));
      await socket.flush();
      socket.destroy();
    });
  });

  WebDavTrackDownloader downloader() {
    final RustWebDavClient client = RustWebDavClient(
      WebDavSession(
        address: 'http://127.0.0.1:${server.port}/dav',
        username: '',
        password: '',
      ),
    );
    addTearDown(client.close);
    return WebDavTrackDownloader(() => client);
  }

  Future<List<int>> read(RemoteTrackData song, List<int> into) async {
    await for (final List<int> part in song.body) {
      into.addAll(part);
    }
    return into;
  }

  test('a song is saved whole, under the ending of its name', () async {
    final RemoteTrackData song = await downloader().fetch(_track);

    expect(song.length, _song.length);
    expect(song.fileExtension, 'flac');
    expect(await read(song, <int>[]), _song);
    expect(ranges, <String>['bytes=0-']);
  });

  test('one that breaks for a moment is gone on with by itself', () async {
    cuts = <int>[100000, 100000];
    final RemoteTrackData song = await downloader().fetch(_track);

    expect(await read(song, <int>[]), _song);
    expect(ranges,
        <String>['bytes=0-', 'bytes=100000-399999', 'bytes=200000-399999']);
  });

  test('one that broke for longer is asked for from where it was', () async {
    // More often than the core tries, then well again.
    cuts = <int>[100000, 0, 0, 0];
    final RemoteTrackData song = await downloader().fetch(_track);
    final List<int> saved = <int>[];
    await expectLater(read(song, saved), throwsStateError);
    expect(saved, _song.sublist(0, 100000));

    final RemoteTrackData rest = await song.rest!(saved.length);
    expect(rest.start, 100000);
    expect(rest.fileExtension, 'flac');
    expect(await read(rest, saved), _song);
  });

  test('half of another version is never joined to it', () async {
    cuts = <int>[100000, 0, 0, 0];
    final RemoteTrackData song = await downloader().fetch(_track);
    await expectLater(read(song, <int>[]), throwsStateError);
    version = '"2"';

    final RemoteTrackData again = await song.rest!(100000);

    expect(again.start, 0);
    expect(await read(again, <int>[]), _song);
  });

  group('what is wrong', () {
    late FakeWebDavServer fake;
    late WebDavTrackDownloader refused;

    setUp(() {
      fake = FakeWebDavServer();
      final FakeWebDavClient client = FakeWebDavClient(
        fake,
        const WebDavSession(
          address: 'https://nas.example.com/dav',
          username: 'alice',
          password: 'hunter2',
        ),
      );
      refused = WebDavTrackDownloader(() => client);
    });

    test('is told apart by whether asking again may help', () async {
      for (final WebdavProblem problem in WebdavProblem.values) {
        fake.refuse = (_) => WebDavException(problem);
        final bool passes = <WebdavProblem>{
          WebdavProblem.unreachable,
          WebdavProblem.timedOut,
          WebdavProblem.serverError,
          WebdavProblem.badAnswer,
          WebdavProblem.internal,
        }.contains(problem);
        await expectLater(
          refused.fetch(_track),
          throwsA(
              passes ? isNot(isA<DownloadRefused>()) : isA<DownloadRefused>()),
          reason: '$problem',
        );
      }
      // Not among the songs the player has open.
      expect(fake.opened, isEmpty);
      expect(fake.downloaded, everyElement('A/01.FLAC'));
    });

    test('without a server there is nothing to save', () async {
      final WebDavTrackDownloader nobody = WebDavTrackDownloader(() => null);
      await expectLater(nobody.fetch(_track), throwsStateError);
      expect(nobody.isRemote(_track), isTrue);
      expect(
        nobody.isRemote(const Track(id: '1', title: 'x', uri: '/a.mp3')),
        isFalse,
      );
    });
  });
}
