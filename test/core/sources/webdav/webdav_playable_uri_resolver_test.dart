import 'package:flutter_test/flutter_test.dart';
import 'package:linthra/core/models/playback_failure.dart';
import 'package:linthra/core/models/playback_source.dart';
import 'package:linthra/core/models/track.dart';
import 'package:linthra/core/models/webdav_session.dart';
import 'package:linthra/core/native/api/webdav.dart';
import 'package:linthra/core/services/local_network/local_network_access.dart';
import 'package:linthra/core/services/local_network/local_network_permission.dart';
import 'package:linthra/core/services/playable_uri_resolver.dart';
import 'package:linthra/core/sources/webdav/webdav_client.dart';
import 'package:linthra/core/sources/webdav/webdav_exception.dart';
import 'package:linthra/core/sources/webdav/webdav_playable_uri_resolver.dart';

import 'fake_webdav_client.dart';

const Track _track = Track(
  id: 'a',
  title: 'A',
  uri: 'webdav:Jazz/A%20B/01%3Aintro.flac',
  duration: Duration(seconds: 200),
);

void main() {
  late FakeWebDavServer server;
  late WebDavClient client;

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

  Future<PlaybackResolutionException> failure(Object thrown) async {
    server.refuse = (_) => thrown;
    try {
      await WebDavPlayableUriResolver(() => client).resolve(_track);
    } on PlaybackResolutionException catch (error) {
      return error;
    }
    fail('it played');
  }

  test('a song is asked for by its path, and streams', () async {
    final WebDavPlayableUriResolver resolver =
        WebDavPlayableUriResolver(() => client);
    expect(resolver.handles(_track), isTrue);
    expect(
      resolver.handles(const Track(id: 'b', title: 'B', uri: '/webdav:/b')),
      isFalse,
    );

    final ResolvedPlayable song = await resolver.resolve(_track);

    expect(server.opened, <String>['Jazz/A%20B/01%3Aintro.flac']);
    // What tells whether the connection keeps up with it.
    expect(server.clients.single.duration, _track.duration);
    expect(song.source, PlaybackSource.streamingDirect);
    expect(song.uri.host, '127.0.0.1');
  });

  test('signed out, it says to connect', () async {
    await expectLater(
      WebDavPlayableUriResolver(() => null).resolve(_track),
      throwsA(isA<PlaybackResolutionException>().having(
        (PlaybackResolutionException e) => e.kind,
        'kind',
        PlaybackResolutionErrorKind.notSignedIn,
      )),
    );
  });

  test('each problem says what to do, and nothing of the server', () async {
    const Map<WebdavProblem, (PlaybackResolutionErrorKind, String)> expected =
        <WebdavProblem, (PlaybackResolutionErrorKind, String)>{
      WebdavProblem.unreachable: (
        PlaybackResolutionErrorKind.serverUnreachable,
        'reach',
      ),
      WebdavProblem.timedOut: (
        PlaybackResolutionErrorKind.serverUnreachable,
        'reach',
      ),
      WebdavProblem.serverError: (
        PlaybackResolutionErrorKind.serverUnreachable,
        'reach',
      ),
      WebdavProblem.insecure: (
        PlaybackResolutionErrorKind.serverUnreachable,
        'secure',
      ),
      WebdavProblem.certificateChanged: (
        PlaybackResolutionErrorKind.sessionExpired,
        'certificate',
      ),
      WebdavProblem.loginNeeded: (
        PlaybackResolutionErrorKind.sessionExpired,
        'sign-in',
      ),
      WebdavProblem.loginRefused: (
        PlaybackResolutionErrorKind.sessionExpired,
        'sign-in',
      ),
      WebdavProblem.loginUnsupported: (
        PlaybackResolutionErrorKind.sessionExpired,
        'sign-in',
      ),
      WebdavProblem.cleartext: (
        PlaybackResolutionErrorKind.sessionExpired,
        'sign-in',
      ),
      WebdavProblem.forbidden: (
        PlaybackResolutionErrorKind.streamUnavailable,
        'allowed',
      ),
      WebdavProblem.missing: (
        PlaybackResolutionErrorKind.streamUnavailable,
        'Sync',
      ),
      WebdavProblem.notWebdav: (
        PlaybackResolutionErrorKind.serverReturnedWebPage,
        'web page',
      ),
      WebdavProblem.badAddress: (
        PlaybackResolutionErrorKind.streamUnavailable,
        'stream',
      ),
      WebdavProblem.redirected: (
        PlaybackResolutionErrorKind.streamUnavailable,
        'stream',
      ),
      WebdavProblem.badAnswer: (
        PlaybackResolutionErrorKind.streamUnavailable,
        'stream',
      ),
      WebdavProblem.internal: (
        PlaybackResolutionErrorKind.streamUnavailable,
        'stream',
      ),
    };
    for (final WebdavProblem problem in WebdavProblem.values) {
      final PlaybackResolutionException error =
          await failure(WebDavException(problem, status: 503));
      final (PlaybackResolutionErrorKind kind, String word) =
          expected[problem]!;
      expect(error.kind, kind, reason: problem.name);
      expect(error.message, contains(word), reason: problem.name);
      expect(error.reason, isNotNull, reason: problem.name);
      expect(error.message, isNot(contains('nas.example.com')));
    }
  });

  test('a phone that keeps it off the network counts as unreachable', () async {
    final PlaybackResolutionException error = await failure(
      LocalNetworkBlockedException(LocalNetworkPermissionStatus.denied),
    );
    expect(error.reason, PlaybackFailureReason.couldntReachServer);
  });
}
