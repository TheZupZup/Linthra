import 'package:flutter_test/flutter_test.dart';
import 'package:linthra/core/models/cast_media.dart';
import 'package:linthra/core/models/track.dart';
import 'package:linthra/core/models/webdav_session.dart';
import 'package:linthra/core/native/api/webdav.dart';
import 'package:linthra/core/native/linthra_bridge.dart';
import 'package:linthra/core/services/cast/cast_media_resolver.dart';
import 'package:linthra/core/services/local_network/local_network_access.dart';
import 'package:linthra/core/services/local_network/local_network_permission.dart';
import 'package:linthra/core/sources/webdav/webdav_cast_media_resolver.dart';
import 'package:linthra/core/sources/webdav/webdav_client.dart';
import 'package:linthra/core/sources/webdav/webdav_exception.dart';

import 'fake_webdav_client.dart';

// What a cast device gets of a song is tested in
// native/linthra_core/src/webdav/stream_test.rs and cast/relay_test.rs.

final Track _track = Track(
  id: 'a',
  title: 'A',
  uri: 'webdav:Jazz/A%20B/01.FLAC',
  artistName: 'Someone',
  albumName: 'Something',
  duration: const Duration(minutes: 3),
  artworkUri: Uri.parse('webdav-cover:Jazz/A%20B/cover.jpg#v1'),
);

void main() {
  late FakeWebDavServer server;
  late WebDavClient client;

  setUpAll(LinthraBridgeLoader.ensureReady);

  setUp(() {
    server = FakeWebDavServer();
    client = server.connect(
      const WebDavSession(
        address: 'https://nas.example.com/dav',
        username: 'alice',
        password: 'hunter2',
      ),
    );
  });

  WebDavCastMediaResolver resolver() => WebDavCastMediaResolver(() => client);

  test('only songs of the server that a device plays', () {
    expect(resolver().canCast(_track), isTrue);
    for (final String other in <String>[
      'webdav:Jazz/01.wma',
      'webdav:Jazz/01.dsf',
      '/storage/01.flac',
      'subsonic:s1',
    ]) {
      expect(
        resolver().canCast(Track(id: 'x', title: 'x', uri: other)),
        isFalse,
        reason: other,
      );
    }
  });

  test('the agent gets addresses on this device, without the password',
      () async {
    final CastMedia media = await resolver().resolve(_track);
    expect(media.contentType, 'audio/flac');
    expect(media.title, 'A');
    expect(media.artist, 'Someone');
    expect(media.duration, const Duration(minutes: 3));
    for (final Uri url in <Uri>[media.url, media.artworkUrl!]) {
      expect(url.host, '127.0.0.1');
      expect(url.hasFragment, isFalse);
      expect('$url', isNot(contains('hunter2')));
      expect('$url', isNot(contains('nas.example.com')));
    }
  });

  for (final (Object thrown, CastMediaErrorKind kind)
      in <(Object, CastMediaErrorKind)>[
    (
      const WebDavException(WebdavProblem.loginRefused),
      CastMediaErrorKind.notSignedIn,
    ),
    (
      const WebDavException(WebdavProblem.missing),
      CastMediaErrorKind.unavailable,
    ),
    (
      LocalNetworkBlockedException(LocalNetworkPermissionStatus.denied),
      CastMediaErrorKind.unavailable,
    ),
  ]) {
    test('$thrown becomes ${kind.name}', () async {
      server.refuse = (_) => thrown;
      await expectLater(
        resolver().resolve(_track),
        throwsA(
          isA<CastMediaException>()
              .having((CastMediaException e) => e.kind, 'kind', kind),
        ),
      );
    });
  }

  test('without a server it says to sign in', () async {
    await expectLater(
      WebDavCastMediaResolver(() => null).resolve(_track),
      throwsA(
        isA<CastMediaException>().having(
          (CastMediaException e) => e.kind,
          'kind',
          CastMediaErrorKind.notSignedIn,
        ),
      ),
    );
  });
}
