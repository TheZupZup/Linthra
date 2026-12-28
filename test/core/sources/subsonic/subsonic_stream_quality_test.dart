import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linthra/core/diagnostics/safe_event_log.dart';
import 'package:linthra/core/models/streaming_quality.dart';
import 'package:linthra/core/models/subsonic_session.dart';
import 'package:linthra/core/models/track.dart';
import 'package:linthra/core/services/playable_uri_resolver.dart';
import 'package:linthra/core/services/stream_quality_service.dart';
import 'package:linthra/core/sources/subsonic/subsonic_api.dart';
import 'package:linthra/core/sources/subsonic/subsonic_exception.dart';
import 'package:linthra/core/sources/subsonic/subsonic_music_source.dart';
import 'package:linthra/core/sources/subsonic/subsonic_playable_uri_resolver.dart';

import 'fake_subsonic_client.dart';

const SubsonicSession _session = SubsonicSession(
  baseUrl: 'https://music.example.com',
  username: 'alice',
  salt: 'fixedsalt',
  token: 'tok-abc',
  serverType: 'navidrome',
);

const Track _song = Track(
  id: 's1',
  title: 'One',
  uri: 'subsonic:s1',
  duration: Duration(seconds: 240),
);

/// 240 s at [kbps].
int _bytes(int kbps) => kbps * 1000 ~/ 8 * 240;

SubsonicStreamProbe _audio([int? totalBytes]) => SubsonicStreamProbe(
      statusCode: 200,
      contentType: 'audio/flac',
      totalBytes: totalBytes,
    );

/// A server that never answers a look at a converted song.
class _SilentClient extends FakeSubsonicClient {
  @override
  Future<SubsonicStreamProbe> peekStream(Uri url) {
    peekedUrls.add(url);
    return Future<SubsonicStreamProbe>.delayed(
      const Duration(minutes: 5),
      () => _audio(1),
    );
  }
}

void main() {
  late FakeSubsonicClient client;

  setUp(() {
    client = FakeSubsonicClient()..streamProbe = _audio(_bytes(900));
  });

  /// Plays what [body] asks for on a clock of its own, and returns it.
  T settle<T>(Future<T> Function(StreamQualityService quality) body,
      {StreamingQuality quality = StreamingQuality.automatic,
      Duration within = const Duration(seconds: 20)}) {
    return fakeAsync((FakeAsync async) {
      final StreamQualityService service = StreamQualityService(
        quality: quality,
        clockMs: () => async.elapsed.inMilliseconds,
      );
      T? answer;
      Object? failure;
      body(service).then<void>(
        (T value) => answer = value,
        onError: (Object error) => failure = error,
      );
      async.elapse(within);
      if (failure != null) throw failure!;
      expect(answer, isNotNull, reason: 'no answer within $within');
      return answer!;
    });
  }

  ResolvedPlayable resolve(
    StreamingQuality quality, {
    Track track = _song,
    Duration within = const Duration(seconds: 20),
  }) =>
      settle(
        (StreamQualityService service) => SubsonicPlayableUriResolver(
          () => SubsonicMusicSource(session: _session, client: client),
          quality: service,
        ).resolve(track),
        quality: quality,
        within: within,
      );

  String? maxBitRate(ResolvedPlayable playable) =>
      playable.uri.queryParameters['maxBitRate'];

  test('Original asks for the file as before, and converts nothing', () {
    final ResolvedPlayable playable = resolve(StreamingQuality.original);
    expect(maxBitRate(playable), isNull);
    expect(playable.provisional, isFalse);
    expect(client.peekedUrls, isEmpty);
    expect(client.lastProbedUrl, playable.uri);
  });

  for (final (StreamingQuality quality, String kbps)
      in <(StreamingQuality, String)>[
    (StreamingQuality.dataSaver, '64'),
    (StreamingQuality.standard, '128'),
    (StreamingQuality.high, '256'),
  ]) {
    test('${quality.name} plays the song converted to $kbps kbps', () {
      client.peeks = <SubsonicStreamProbe>[_audio(_bytes(60))];
      final ResolvedPlayable playable = resolve(quality);
      expect(maxBitRate(playable), kbps);
      expect(playable.provisional, isFalse);
      expect(client.lastProbedUrl, isNull, reason: 'the original is not read');
    });
  }

  test('a conversion under way is waited for', () {
    client.peeks = <SubsonicStreamProbe>[
      _audio(),
      _audio(),
      _audio(_bytes(60)),
    ];
    expect(maxBitRate(resolve(StreamingQuality.dataSaver)), '64');
    expect(client.peekedUrls, hasLength(3));
  });

  test('one that takes too long plays the original for now', () {
    final ResolvedPlayable playable = resolve(StreamingQuality.dataSaver);
    expect(maxBitRate(playable), isNull);
    expect(playable.provisional, isTrue);
  });

  test('a server that never answers about it plays the original', () {
    client = _SilentClient()..streamProbe = _audio(_bytes(900));
    final ResolvedPlayable playable = resolve(StreamingQuality.dataSaver);
    expect(maxBitRate(playable), isNull);
    expect(client.peekedUrls, hasLength(1));
  });

  test('a server that refuses to convert plays the original at once', () {
    client.peeks = <SubsonicStreamProbe>[
      const SubsonicStreamProbe(
          statusCode: 200, contentType: 'application/json'),
    ];
    final ResolvedPlayable playable = resolve(
      StreamingQuality.dataSaver,
      within: const Duration(milliseconds: 1),
    );
    expect(maxBitRate(playable), isNull);
    expect(client.peekedUrls, hasLength(1));
  });

  test('a connection lost while asking plays the original', () {
    client.peekError = SubsonicException.notReachable();
    final ResolvedPlayable playable = resolve(
      StreamingQuality.dataSaver,
      within: const Duration(milliseconds: 1),
    );
    expect(maxBitRate(playable), isNull);
    expect(playable.provisional, isTrue);
  });

  test('a server that never finishes stops being waited for at length', () {
    settle((StreamQualityService service) async {
      final SubsonicMusicSource source =
          SubsonicMusicSource(session: _session, client: client);
      await source.resolveStream(_song, service);
      await source.resolveStream(_song, service);
      client.peekedUrls.clear();
      await source.resolveStream(_song, service);
      return true;
    },
        quality: StreamingQuality.standard,
        within: const Duration(milliseconds: 25600));
    expect(client.peekedUrls.length, lessThan(6));
  });

  group('Automatic', () {
    test('takes what a slow connection carries', () {
      // 25 KB/s.
      client.measureBytes = const <int, int>{
        300: 7500,
        1300: 32500,
        2300: 57500,
      };
      client.peeks = <SubsonicStreamProbe>[_audio(_bytes(90))];
      expect(maxBitRate(resolve(StreamingQuality.automatic)), '64');
    });

    test('plays the original where it fits', () {
      client.measureBytes = const <int, int>{50: 65536, 150: 262144};
      expect(maxBitRate(resolve(StreamingQuality.automatic)), isNull);
      expect(client.peekedUrls, isEmpty);
    });

    test('leaves a song alone that is already small enough', () {
      client.streamProbe = _audio(_bytes(60));
      client.measureBytes = const <int, int>{300: 7500, 2300: 57500};
      final ResolvedPlayable playable = resolve(StreamingQuality.automatic);
      expect(maxBitRate(playable), isNull);
      expect(playable.provisional, isFalse);
      expect(client.peekedUrls, isEmpty);
    });

    test('says what is wrong with a song it cannot play', () {
      client.probeError = SubsonicException.unauthorized();
      expect(
        () => resolve(StreamingQuality.automatic),
        throwsA(isA<PlaybackResolutionException>().having(
          (PlaybackResolutionException e) => e.kind,
          'kind',
          PlaybackResolutionErrorKind.sessionExpired,
        )),
      );
    });

    test('times the connection once', () {
      client.measureBytes = const <int, int>{50: 65536, 150: 262144};
      int timed = 0;
      settle((StreamQualityService service) async {
        for (int i = 0; i < 3; i++) {
          await service.measureIfNeeded((void Function(int, int) on) async {
            timed++;
            on(50, 65536);
            on(150, 262144);
          });
        }
        return true;
      });
      expect(timed, 1);
    });
  });

  test('a song of unknown length still plays', () {
    client.peeks = <SubsonicStreamProbe>[_audio(1000)];
    final ResolvedPlayable playable = resolve(
      StreamingQuality.automatic,
      track: const Track(id: 's1', title: 'One', uri: 'subsonic:s1'),
    );
    expect(playable.uri.host, 'music.example.com');
  });

  test('no credential reaches the diagnostics', () {
    SafeEventLog.instance.clear();
    client.peeks = <SubsonicStreamProbe>[_audio(_bytes(60))];
    resolve(StreamingQuality.dataSaver);
    client.peeks = <SubsonicStreamProbe>[_audio()];
    resolve(StreamingQuality.automatic);
    final String log = SafeEventLog.instance.lines.join('\n');
    expect(log, isNot(contains('tok-abc')));
    expect(log, isNot(contains('fixedsalt')));
    expect(log, isNot(contains('music.example.com')));
  });

  test('downloads stay the original file', () async {
    final Uri? url = await SubsonicMusicSource(
      session: _session,
      client: client,
    ).resolveDownloadUri(_song);
    expect(url!.path, '/rest/download.view');
    expect(url.queryParameters.containsKey('maxBitRate'), isFalse);
  });
}
