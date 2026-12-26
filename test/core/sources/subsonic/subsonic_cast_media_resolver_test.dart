import 'package:flutter_test/flutter_test.dart';
import 'package:linthra/core/models/subsonic_session.dart';
import 'package:linthra/core/models/track.dart';
import 'package:linthra/core/services/cast/cast_media_resolver.dart';
import 'package:linthra/core/sources/subsonic/subsonic_artwork.dart';
import 'package:linthra/core/sources/subsonic/subsonic_cast_media_resolver.dart';
import 'package:linthra/core/sources/subsonic/subsonic_exception.dart';
import 'package:linthra/core/sources/subsonic/subsonic_stream_source.dart';

class _FakeStreamSource implements SubsonicStreamSource {
  _FakeStreamSource({this.uri, this.verifyError});

  Uri? uri;
  SubsonicException? verifyError;

  @override
  Future<void> verifyReachable() async {
    if (verifyError != null) throw verifyError!;
  }

  @override
  Future<Uri?> resolvePlayableUri(Track track) async => uri;

  @override
  Future<Uri?> resolveDownloadUri(Track track) async => uri;
}

const _track = Track(
  id: 's1',
  title: 'One',
  uri: 'subsonic:s1',
  artistName: 'Kavinsky',
  albumName: 'Drive',
  duration: Duration(minutes: 4, seconds: 5),
);

void main() {
  test('canCast is true for subsonic tracks only', () {
    final resolver = SubsonicCastMediaResolver(() => _FakeStreamSource());
    expect(resolver.canCast(_track), isTrue);
    expect(
      resolver.canCast(const Track(id: 'l', title: 'x', uri: '/a.mp3')),
      isFalse,
    );
  });

  test('resolves castable media from the minted stream URL', () async {
    final source = _FakeStreamSource(
      uri: Uri.parse(
          'https://music.example.com/rest/stream.view?id=s1&t=tok&s=salt'),
    );
    final resolver = SubsonicCastMediaResolver(() => source);

    final media = await resolver.resolve(_track);

    expect(media.url.queryParameters['id'], 's1');
    expect(media.title, 'One');
    expect(media.artist, 'Kavinsky');
    expect(media.album, 'Drive');
    expect(media.duration, const Duration(minutes: 4, seconds: 5));
    expect(media.contentType, 'audio/mpeg');
  });

  test('the cover comes with the session of the moment, or not at all',
      () async {
    final source = _FakeStreamSource(
      uri: Uri.parse('https://music.example.com/rest/stream.view?id=s1'),
    );
    final Track track = _track.copyWith(
      artworkUri: SubsonicArtwork.reference('al-1'),
    );
    SubsonicSession? session = const SubsonicSession(
      baseUrl: 'https://music.example.com',
      username: 'alice',
      salt: 'salt',
      token: 'tok',
    );
    final resolver =
        SubsonicCastMediaResolver(() => source, session: () => session);

    final Uri cover = (await resolver.resolve(track)).artworkUrl!;
    expect(cover.path, '/rest/getCoverArt.view');
    expect(cover.queryParameters['id'], 'al-1');

    session = null;
    expect((await resolver.resolve(track)).artworkUrl, isNull);
    // A reference nobody can load is left out rather than passed on.
    expect(
      (await SubsonicCastMediaResolver(() => source).resolve(track)).artworkUrl,
      isNull,
    );
  });

  test('throws notSignedIn when no source is connected', () async {
    final resolver = SubsonicCastMediaResolver(() => null);
    await expectLater(
      resolver.resolve(_track),
      throwsA(isA<CastMediaException>()
          .having((e) => e.kind, 'kind', CastMediaErrorKind.notSignedIn)),
    );
  });

  test('maps an expired session to a sign-in-again cast error', () async {
    final resolver = SubsonicCastMediaResolver(
      () => _FakeStreamSource(verifyError: SubsonicException.unauthorized()),
    );
    await expectLater(
      resolver.resolve(_track),
      throwsA(isA<CastMediaException>()
          .having((e) => e.kind, 'kind', CastMediaErrorKind.notSignedIn)),
    );
  });
}
