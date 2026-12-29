import 'package:flutter_test/flutter_test.dart';
import 'package:linthra/core/models/lyrics.dart';
import 'package:linthra/core/models/track.dart';
import 'package:linthra/core/models/webdav_session.dart';
import 'package:linthra/core/native/api/webdav.dart';
import 'package:linthra/core/services/webdav_lyrics_provider.dart';
import 'package:linthra/core/sources/webdav/webdav_exception.dart';

import '../sources/webdav/fake_webdav_client.dart';

const WebDavSession _session = WebDavSession(
  address: 'https://nas.example.com/dav',
  username: 'alice',
  password: 'hunter2',
);

const Track _track = Track(id: '1', title: 'Song', uri: 'webdav:A%20B/01.flac');

void main() {
  late FakeWebDavServer server;
  late WebDavLyricsProvider lyrics;

  setUp(() {
    server = FakeWebDavServer();
    final FakeWebDavClient client = FakeWebDavClient(server, _session);
    lyrics = WebDavLyricsProvider(() => client);
  });

  test('lyrics with times go before those without', () async {
    server.lyrics = <String, String>{
      'A%20B/01.lrc': '[00:01.00]Only love',
      'A%20B/01.txt': 'plain',
    };

    final Lyrics? found = await lyrics.lyricsFor(_track);

    expect(found!.isSynced, isTrue);
    expect(found.lines.single.text, 'Only love');
    expect(server.asked, <String>['A%20B/01.flac lrc']);
  });

  test('a file with nothing to sing in it is passed over', () async {
    server.lyrics = <String, String>{
      'A%20B/01.lrc': '  ',
      'A%20B/01.txt': 'Only love',
    };

    final Lyrics? found = await lyrics.lyricsFor(_track);

    expect(found!.isSynced, isFalse);
    expect(found.lines.single.text, 'Only love');
  });

  test('a song without lyrics has none, and that is no error', () async {
    expect(await lyrics.lyricsFor(_track), isNull);
    expect(server.asked, <String>['A%20B/01.flac lrc', 'A%20B/01.flac txt']);
  });

  test('a server that fails is told apart from no lyrics', () async {
    server.refuse = (_) => const WebDavException(WebdavProblem.unreachable);

    await expectLater(
      lyrics.lyricsFor(_track),
      throwsA(isA<WebDavException>()),
    );
  });

  test('nobody is asked about another song, or when signed out', () async {
    expect(
      await lyrics.lyricsFor(
        const Track(id: '1', title: 'Song', uri: 'subsonic:1'),
      ),
      isNull,
    );
    expect(await WebDavLyricsProvider(() => null).lyricsFor(_track), isNull);
    expect(server.asked, isEmpty);
  });
}
