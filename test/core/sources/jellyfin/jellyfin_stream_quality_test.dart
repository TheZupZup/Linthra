import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linthra/core/diagnostics/safe_event_log.dart';
import 'package:linthra/core/models/jellyfin_session.dart';
import 'package:linthra/core/models/streaming_quality.dart';
import 'package:linthra/core/models/track.dart';
import 'package:linthra/core/services/playable_uri_resolver.dart';
import 'package:linthra/core/services/stream_quality_service.dart';
import 'package:linthra/core/sources/jellyfin/jellyfin_api.dart';
import 'package:linthra/core/sources/jellyfin/jellyfin_exception.dart';
import 'package:linthra/core/sources/jellyfin/jellyfin_music_source.dart';
import 'package:linthra/core/sources/jellyfin/jellyfin_playable_uri_resolver.dart';

import 'fake_jellyfin_client.dart';

const JellyfinSession _session = JellyfinSession(
  baseUrl: 'https://music.example.com',
  userId: 'u1',
  accessToken: 'tok-abc',
  deviceId: 'dev-1',
);

const Track _song = Track(
  id: 't1',
  title: 'One',
  uri: 'jellyfin:t1',
  duration: Duration(seconds: 240),
);

/// 240 s at [kbps].
int _bytes(int kbps) => kbps * 1000 ~/ 8 * 240;

/// A server that fails, or never answers, a look at a converted song.
class _BrokenConversion extends FakeJellyfinClient {
  _BrokenConversion(this.answer);

  final Future<JellyfinStreamProbe> Function() answer;
  int asked = 0;

  @override
  Future<JellyfinStreamProbe> probeStream(Uri url) {
    if (!url.path.contains('/hls1/')) return super.probeStream(url);
    asked++;
    return answer();
  }
}

void main() {
  late FakeJellyfinClient client;

  JellyfinStreamProbe original(int kbps) => JellyfinStreamProbe(
        statusCode: 206,
        contentType: 'audio/flac',
        totalBytes: _bytes(kbps),
      );

  setUp(() => client = FakeJellyfinClient()..streamProbe = original(900));

  ResolvedPlayable resolve(
    StreamingQuality quality, {
    Duration within = const Duration(milliseconds: 1),
  }) =>
      fakeAsync((FakeAsync async) {
        ResolvedPlayable? answer;
        Object? failure;
        JellyfinPlayableUriResolver(
          () => JellyfinMusicSource(session: _session, client: client),
          quality: StreamQualityService(
            quality: quality,
            clockMs: () => async.elapsed.inMilliseconds,
          ),
        ).resolve(_song).then<void>(
              (ResolvedPlayable value) => answer = value,
              onError: (Object error) => failure = error,
            );
        async.elapse(within);
        if (failure != null) throw failure!;
        expect(answer, isNotNull, reason: 'no answer within $within');
        return answer!;
      });

  void expectOriginal(ResolvedPlayable playable) {
    expect(playable.uri.path, '/Audio/t1/stream');
    expect(playable.uri.queryParameters['static'], 'true');
  }

  test('Original asks for the file as before, and converts nothing', () {
    expectOriginal(resolve(StreamingQuality.original));
    expect(client.conversionsAsked, isEmpty);
  });

  for (final (StreamingQuality quality, int kbps) in <(StreamingQuality, int)>[
    (StreamingQuality.dataSaver, 64),
    (StreamingQuality.standard, 128),
    (StreamingQuality.high, 256),
  ]) {
    test('${quality.name} plays the song converted to $kbps kbps', () {
      final ResolvedPlayable playable = resolve(quality);
      expect(client.conversionsAsked, <int>[kbps]);
      expect(playable.provisional, isFalse);
      expect(playable.uri.path, '/Audio/t1/main.m3u8');
      final Map<String, String> query = playable.uri.queryParameters;
      expect(query['AudioBitRate'], '${kbps * 1000}');
      expect(query['PlaySessionId'], 'play-1');
      // libmpv hangs on a seek in Jellyfin's fragmented MP4.
      expect(query['SegmentContainer'], 'ts');
      expect(client.lastProbedUrl!.path, '/Audio/t1/hls1/main/0.ts');
    });
  }

  test('an account that may not convert plays the original', () {
    client.conversion = null;
    final ResolvedPlayable playable = resolve(StreamingQuality.dataSaver);
    expectOriginal(playable);
    expect(playable.provisional, isTrue);
  });

  test('a connection lost while asking plays the original', () {
    client.conversionError = JellyfinException.notReachable();
    expectOriginal(resolve(StreamingQuality.dataSaver));
  });

  test('a conversion that fails to start plays the original', () {
    final _BrokenConversion broken = _BrokenConversion(
      () async => const JellyfinStreamProbe(statusCode: 500),
    )..streamProbe = original(900);
    client = broken;
    expectOriginal(resolve(StreamingQuality.dataSaver));
    expect(broken.asked, 1);
  });

  test('one that never starts is not waited for at length', () {
    client = _BrokenConversion(
      () => Future<JellyfinStreamProbe>.delayed(
        const Duration(minutes: 5),
        () => const JellyfinStreamProbe(statusCode: 200),
      ),
    )..streamProbe = original(900);
    expectOriginal(resolve(
      StreamingQuality.dataSaver,
      within: const Duration(seconds: 7),
    ));
  });

  group('Automatic', () {
    test('takes what a slow connection carries', () {
      // 25 KB/s.
      client.measureBytes = const <int, int>{
        300: 7500,
        1300: 32500,
        2300: 57500,
      };
      resolve(StreamingQuality.automatic);
      expect(client.conversionsAsked, <int>[64]);
    });

    test('plays the original where it fits', () {
      client.measureBytes = const <int, int>{50: 65536, 150: 262144};
      expectOriginal(resolve(StreamingQuality.automatic));
      expect(client.conversionsAsked, isEmpty);
    });

    test('says what is wrong with a song it cannot play', () {
      client.probeError = JellyfinException.unauthorized();
      expect(
        () => resolve(StreamingQuality.automatic),
        throwsA(isA<PlaybackResolutionException>().having(
          (PlaybackResolutionException e) => e.kind,
          'kind',
          PlaybackResolutionErrorKind.sessionExpired,
        )),
      );
    });
  });

  test('no credential reaches the diagnostics', () {
    SafeEventLog.instance.clear();
    resolve(StreamingQuality.dataSaver);
    resolve(StreamingQuality.automatic);
    final String log = SafeEventLog.instance.lines.join('\n');
    expect(log, isNot(contains('tok-abc')));
    expect(log, isNot(contains('music.example.com')));
  });

  test('downloads and casting stay the original file', () async {
    final JellyfinMusicSource source =
        JellyfinMusicSource(session: _session, client: client);
    expect(
      (await source.resolveDownloadUri(_song))!.path,
      isNot(contains('m3u8')),
    );
    expect(
      (await source.resolvePlayableUri(_song))!.queryParameters['static'],
      'true',
    );
  });
}
