import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linthra/core/models/plex_session.dart';
import 'package:linthra/core/models/streaming_quality.dart';
import 'package:linthra/core/models/track.dart';
import 'package:linthra/core/services/playable_uri_resolver.dart';
import 'package:linthra/core/services/stream_quality_service.dart';
import 'package:linthra/core/sources/plex/plex_api.dart';
import 'package:linthra/core/sources/plex/plex_exception.dart';
import 'package:linthra/core/sources/plex/plex_music_source.dart';
import 'package:linthra/core/sources/plex/plex_playable_uri_resolver.dart';

import 'fake_plex_client.dart';

const PlexSession _session = PlexSession(
  baseUrl: 'https://plex.example.com:32400',
  token: 'tok-abc',
  machineIdentifier: 'm1',
);

const Track _song = Track(
  id: '7',
  title: 'One',
  uri: 'plex:7',
  duration: Duration(seconds: 240),
);

final Uri _converted = Uri.parse('https://plex.example.com:32400/converted');

void main() {
  late FakePlexClient client;

  /// A song of [kbps].
  PlexMetadata item(int? kbps) => PlexMetadata(
        ratingKey: '7',
        type: 'track',
        media: <PlexMedia>[
          PlexMedia(parts: <PlexPart>[
            PlexPart(
              key: '/library/parts/7/1/file.flac',
              size: kbps == null ? null : kbps * 1000 ~/ 8 * 240,
            ),
          ]),
        ],
      );

  setUp(() => client = FakePlexClient(
        metadataByRatingKey: <String, PlexMetadata>{'7': item(900)},
      )..conversion = (_) async => _converted);

  ResolvedPlayable resolve(
    StreamingQuality quality, {
    Duration within = const Duration(milliseconds: 1),
  }) =>
      fakeAsync((FakeAsync async) {
        ResolvedPlayable? answer;
        Object? failure;
        PlexPlayableUriResolver(
          () => PlexMusicSource(session: _session, client: client),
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

  void expectOriginal(ResolvedPlayable playable) =>
      expect(playable.uri.path, '/library/parts/7/1/file.flac');

  test('Original asks for the file as before, and converts nothing', () {
    expectOriginal(resolve(StreamingQuality.original));
    expect(client.conversionsAsked, isEmpty);
    expect(client.lastTimedUrl, isNull);
  });

  test('a limit plays the song converted down to it', () {
    final ResolvedPlayable playable = resolve(StreamingQuality.standard);
    expect(playable.uri, _converted);
    expect(playable.provisional, isFalse);
    expect(client.conversionsAsked, <int>[128]);
  });

  test('a server that refuses plays the original', () {
    client.conversion = (_) async => null;
    final ResolvedPlayable playable = resolve(StreamingQuality.dataSaver);
    expectOriginal(playable);
    expect(playable.provisional, isTrue);
  });

  test('a failure while asking plays the original', () {
    client.conversion = (_) async => throw PlexException.notReachable();
    expectOriginal(resolve(StreamingQuality.dataSaver));
  });

  test('a server that never answers is not waited for at length', () {
    client.conversion = (_) => Completer<Uri?>().future;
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
      expect(resolve(StreamingQuality.automatic).uri, _converted);
      expect(client.conversionsAsked, <int>[64]);
      expect(client.lastTimedUrl!.path, '/library/parts/7/1/file.flac');
    });

    test('plays the original where it fits', () {
      client.measureBytes = const <int, int>{50: 65536, 150: 262144};
      expectOriginal(resolve(StreamingQuality.automatic));
    });

    test('leaves a song alone that is already small enough', () {
      client.metadataByRatingKey = <String, PlexMetadata>{'7': item(60)};
      client.measureBytes = const <int, int>{300: 7500, 2300: 57500};
      expectOriginal(resolve(StreamingQuality.automatic));
      expect(client.conversionsAsked, isEmpty);
    });
  });

  test('downloads stay the original file', () async {
    final Uri? url = await PlexMusicSource(session: _session, client: client)
        .resolveDownloadUri(_song);
    expect(url!.path, '/library/parts/7/1/file.flac');
    expect(url.queryParameters['download'], '1');
  });
}
