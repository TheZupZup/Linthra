import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:linthra/core/models/track.dart';
import 'package:linthra/core/models/webdav_session.dart';
import 'package:linthra/core/native/api/webdav.dart';
import 'package:linthra/core/sources/webdav/webdav_client.dart';
import 'package:linthra/core/sources/webdav/webdav_exception.dart';
import 'package:linthra/core/sources/webdav/webdav_music_source.dart';
import 'package:linthra/core/sources/webdav/webdav_track_mapper.dart';

// The way of a scan through the Rust core and back, against a server on this
// machine.

String _entry(String href, {bool folder = false}) =>
    '<d:response><d:href>$href</d:href><d:propstat><d:prop><d:resourcetype>'
    '${folder ? '<d:collection/>' : ''}</d:resourcetype>'
    '<d:getlastmodified>Sun, 06 Nov 1994 08:49:37 GMT</d:getlastmodified>'
    '</d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>';

const String _album = '/dav/Music/Bon%20Iver/For%20Emma/';

void main() {
  late HttpServer server;
  late Directory scratch;
  bool refuse = false;

  setUp(() async {
    refuse = false;
    scratch = await Directory.systemTemp.createTemp('linthra_dav_scan');
    addTearDown(() => scratch.delete(recursive: true));
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((HttpRequest request) async {
      await request.drain<void>();
      final String path = request.uri.path;
      if (request.method == 'GET') {
        final List<int> song =
            File('test/fixtures/tags/flac_tagged.flac').readAsBytesSync();
        request.response
          ..contentLength = song.length
          ..add(song);
        await request.response.close();
        return;
      }
      final List<String> below = switch (path) {
        '/dav/Music/' => <String>[
            _entry('/dav/Music/Bon%20Iver/', folder: true),
          ],
        '/dav/Music/Bon%20Iver/' => <String>[_entry(_album, folder: true)],
        _album => <String>[
            _entry('${_album}01%20Flume.flac'),
            _entry('${_album}cover.jpg'),
          ],
        _ => <String>[],
      };
      request.response
        ..statusCode = refuse ? 401 : 207
        ..headers.set('content-type', 'application/xml')
        ..write('<d:multistatus xmlns:d="DAV:">${_entry(path, folder: true)}'
            '${request.headers.value('depth') == '0' ? '' : below.join()}'
            '</d:multistatus>');
      await request.response.close();
    });
  });

  WebDavMusicSource source({String username = 'alice', String folder = ''}) {
    final WebDavSession session = WebDavSession(
      address: 'http://127.0.0.1:${server.port}/dav',
      username: username,
      password: 'hunter2-not-for-showing',
      musicFolder: folder,
      allowCleartext: true,
    );
    return WebDavMusicSource(
      session: session,
      client: RustWebDavClient(session),
    );
  }

  test('a song on the server becomes a track with no secret in it', () async {
    final String indexFile = '${scratch.path}/index.sqlite';
    final WebDavScan scan =
        await source(folder: 'Music').scan(indexFile: indexFile);
    WebdavBatch batch = await scan.next();
    expect(batch.finished, isFalse);
    expect(batch.songsUntagged, 1);
    expect(batch.foldersUnread, 0);
    final Track track = WebDavTrackMapper.fromSong(batch.songs.single);
    // Below the server's address, not below the music folder: another folder
    // chosen later finds the same song.
    expect(track.uri, 'webdav:Music/Bon%20Iver/For%20Emma/01%20Flume.flac');
    expect(track.id, matches(RegExp(r'^[0-9a-f]{32}$')));
    expect(track.title, 'Flume');
    expect(track.artistName, 'Bon Iver');
    expect(track.albumName, 'For Emma');
    expect(track.trackNumber, 1);
    expect(track.serverAddedAt!.toUtc(), DateTime.utc(1994, 11, 6, 8, 49, 37));
    expect(track.duration, Duration.zero);
    // The image next to it, and nothing of where the server is.
    expect(
      '${track.artworkUri}',
      matches(RegExp(
        r'^webdav-cover:Music/Bon%20Iver/For%20Emma/cover\.jpg#[0-9a-f]{8}$',
      )),
    );

    batch = await scan.next();
    expect(batch.finished, isTrue);
    final Track tagged = WebDavTrackMapper.fromSong(batch.songs.single);
    expect((tagged.id, tagged.uri), (track.id, track.uri));
    expect(tagged.title, 'Hello');
    expect(tagged.artworkUri, track.artworkUri);
    expect(tagged.albumArtistName, 'Various Artists');
    expect(tagged.albumName, 'Album');
    expect(tagged.trackNumber, 3);
    expect(tagged.duration, const Duration(seconds: 3));

    final String kept =
        latin1.decode(await File(indexFile).readAsBytes(), allowInvalid: true);
    expect(kept, contains('Flume'));
    for (final String secret in <String>['hunter2', 'alice', '127.0.0.1']) {
      expect(kept, isNot(contains(secret)));
    }
  });

  test('a scan told to stop gives no more songs', () async {
    final WebDavScan scan =
        await source().scan(indexFile: '${scratch.path}/index.sqlite');
    scan.stop();
    final WebdavBatch batch = await scan.next();
    expect(batch.stopped, isTrue);
    expect(batch.finished, isFalse);
    expect(batch.songs, isEmpty);
  });

  test('a server that refuses and a place that cannot be written differ',
      () async {
    refuse = true;
    final WebDavScan refused =
        await source().scan(indexFile: '${scratch.path}/index.sqlite');
    await expectLater(refused.next(), throwsA(isA<WebDavException>()));

    final WebDavScan nowhere =
        await source().scan(indexFile: '${scratch.path}/missing/index.sqlite');
    await expectLater(nowhere.next(), throwsA(isA<WebDavIndexException>()));
  });

  test('the account stays the same whatever the folder', () {
    final String alice = webDavAccountFingerprint(source().session);
    expect(
      webDavAccountFingerprint(source(folder: 'Music').session),
      alice,
    );
    expect(
      webDavAccountFingerprint(source(username: 'bob').session),
      isNot(alice),
    );
    expect(alice, isNot(contains('alice')));
  });
}
