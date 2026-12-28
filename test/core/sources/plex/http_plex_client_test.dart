import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:linthra/core/models/lyrics.dart';
import 'package:linthra/core/sources/plex/http_plex_client.dart';
import 'package:linthra/core/sources/plex/plex_api.dart';
import 'package:linthra/core/sources/plex/plex_client.dart';
import 'package:linthra/core/sources/plex/plex_endpoints.dart';
import 'package:linthra/core/sources/plex/plex_exception.dart';
import 'package:linthra/core/sources/plex/plex_reply.dart';

const String _base = 'https://plex.example.com:32400';
const String _token = 'super-secret-plex-token';

const PlexClientIdentity _identity = PlexClientIdentity(
  clientIdentifier: 'install-uuid-1',
  product: 'Linthra',
  version: '0.1.5',
  platform: 'Android',
  device: 'Pixel',
);

HttpPlexClient _client(MockClient mock, {int pageSize = 200}) =>
    HttpPlexClient(identity: _identity, httpClient: mock, pageSize: pageSize);

/// A JSON 200 response with the usual content type.
http.Response _json(Map<String, dynamic> body) => http.Response(
      jsonEncode(body),
      200,
      headers: const <String, String>{'content-type': 'application/json'},
    );

void main() {
  group('fetchIdentity', () {
    test('parses identity and calls /identity', () async {
      http.Request? captured;
      final HttpPlexClient client = _client(MockClient((http.Request r) async {
        captured = r;
        return _json(<String, dynamic>{
          'MediaContainer': <String, dynamic>{
            'machineIdentifier': 'abc123def',
            'version': '1.40.2.8395',
          },
        });
      }));

      final PlexServerIdentity identity =
          await client.fetchIdentity(baseUrl: _base, token: _token);

      expect(identity.machineIdentifier, 'abc123def');
      expect(identity.version, '1.40.2.8395');
      expect(captured!.method, 'GET');
      expect(captured!.url.path, '/identity');
    });

    test('sends Accept JSON, the token header, and the identity headers',
        () async {
      http.Request? captured;
      final HttpPlexClient client = _client(MockClient((http.Request r) async {
        captured = r;
        return _json(<String, dynamic>{
          'MediaContainer': <String, dynamic>{'machineIdentifier': 'm'},
        });
      }));

      await client.fetchIdentity(baseUrl: _base, token: _token);

      final Map<String, String> headers = captured!.headers;
      // `package:http` lower-cases header names.
      expect(headers['accept'], 'application/json');
      expect(headers['x-plex-token'], _token);
      expect(headers['x-plex-client-identifier'], 'install-uuid-1');
      expect(headers['x-plex-product'], 'Linthra');
      expect(headers['x-plex-version'], '0.1.5');
      expect(headers['x-plex-platform'], 'Android');
      expect(headers['x-plex-device'], 'Pixel');
      // The friendly player name a PMS dashboard displays for this client.
      expect(headers['x-plex-device-name'], 'Pixel');
    });

    test('treats a body without machineIdentifier as "not a Plex server"',
        () async {
      final HttpPlexClient client = _client(MockClient((_) async => _json(
            <String, dynamic>{
              'MediaContainer': <String, dynamic>{'version': '1.40'},
            },
          )));

      await expectLater(
        client.fetchIdentity(baseUrl: _base, token: _token),
        throwsA(isA<PlexException>().having(
          (PlexException e) => e.kind,
          'kind',
          PlexErrorKind.notPlex,
        )),
      );
    });

    test('treats an XML/non-JSON body as "not a Plex server"', () async {
      // Plex defaults to XML; without a JSON Accept an old server may still
      // answer XML. The client asks for JSON, so any non-JSON body is a failure.
      final HttpPlexClient client = _client(MockClient(
        (_) async => http.Response(
          '<MediaContainer machineIdentifier="abc"/>',
          200,
          headers: const <String, String>{'content-type': 'application/xml'},
        ),
      ));

      await expectLater(
        client.fetchIdentity(baseUrl: _base, token: _token),
        throwsA(isA<PlexException>().having(
          (PlexException e) => e.kind,
          'kind',
          PlexErrorKind.notPlex,
        )),
      );
    });

    test('decodes a UTF-8 body without a charset header', () async {
      final HttpPlexClient client = _client(MockClient((_) async {
        return http.Response.bytes(
          utf8.encode(jsonEncode(<String, dynamic>{
            'MediaContainer': <String, dynamic>{
              'machineIdentifier': 'm',
              'version': 'Café 1.0',
            },
          })),
          200,
        );
      }));

      final PlexServerIdentity identity =
          await client.fetchIdentity(baseUrl: _base, token: _token);
      expect(identity.version, 'Café 1.0');
    });
  });

  group('fetchSections', () {
    test('returns every section (music + non-music) from /library/sections',
        () async {
      http.Request? captured;
      final HttpPlexClient client = _client(MockClient((http.Request r) async {
        captured = r;
        return _json(<String, dynamic>{
          'MediaContainer': <String, dynamic>{
            'Directory': <dynamic>[
              <String, dynamic>{'key': '3', 'title': 'Music', 'type': 'artist'},
              <String, dynamic>{'key': '1', 'title': 'Movies', 'type': 'movie'},
            ],
          },
        });
      }));

      final List<PlexDirectory> sections =
          await client.fetchSections(baseUrl: _base, token: _token);

      expect(captured!.url.path, '/library/sections');
      expect(sections, hasLength(2));
      expect(sections.first.isMusic, isTrue);
      expect(sections[1].isMusic, isFalse);
    });

    test('throws notPlex when the body has no MediaContainer', () async {
      final HttpPlexClient client =
          _client(MockClient((_) async => _json(<String, dynamic>{})));

      await expectLater(
        client.fetchSections(baseUrl: _base, token: _token),
        throwsA(isA<PlexException>().having(
          (PlexException e) => e.kind,
          'kind',
          PlexErrorKind.notPlex,
        )),
      );
    });
  });

  group('fetchSectionItems - music types 8 / 9 / 10', () {
    test('artists request type=8 on the section listing path', () async {
      http.Request? captured;
      final HttpPlexClient client = _client(MockClient((http.Request r) async {
        captured = r;
        return _json(<String, dynamic>{
          'MediaContainer': <String, dynamic>{
            'size': 1,
            'Metadata': <dynamic>[
              <String, dynamic>{
                'ratingKey': '50',
                'type': 'artist',
                'title': 'Boards of Canada',
              },
            ],
          },
        });
      }));

      final List<PlexMetadata> artists = await client.fetchSectionItems(
        baseUrl: _base,
        token: _token,
        sectionKey: '3',
        itemType: PlexMetadataType.artist,
      );

      expect(captured!.url.path, '/library/sections/3/all');
      expect(captured!.url.queryParameters[PlexEndpoints.typeParam], '8');
      expect(artists.single.ratingKey, '50');
      expect(artists.single.metadataType, PlexMetadataType.artist);
    });

    test('albums request type=9', () async {
      http.Request? captured;
      final HttpPlexClient client = _client(MockClient((http.Request r) async {
        captured = r;
        return _json(<String, dynamic>{
          'MediaContainer': <String, dynamic>{
            'size': 0,
            'Metadata': <dynamic>[]
          },
        });
      }));

      await client.fetchSectionItems(
        baseUrl: _base,
        token: _token,
        sectionKey: '3',
        itemType: PlexMetadataType.album,
      );

      expect(captured!.url.queryParameters[PlexEndpoints.typeParam], '9');
    });

    test('tracks request type=10', () async {
      http.Request? captured;
      final HttpPlexClient client = _client(MockClient((http.Request r) async {
        captured = r;
        return _json(<String, dynamic>{
          'MediaContainer': <String, dynamic>{
            'size': 0,
            'Metadata': <dynamic>[]
          },
        });
      }));

      await client.fetchSectionItems(
        baseUrl: _base,
        token: _token,
        sectionKey: '3',
        itemType: PlexMetadataType.track,
      );

      expect(captured!.url.queryParameters[PlexEndpoints.typeParam], '10');
    });
  });

  group('fetchSectionItems - pagination', () {
    test('walks every page via X-Plex-Container-Start until totalSize is met',
        () async {
      final List<String?> requestedStarts = <String?>[];
      final List<String?> requestedSizes = <String?>[];
      // pageSize 2: page 0 returns items 1+2, page 1 returns item 3 (last).
      final HttpPlexClient client =
          _client(pageSize: 2, MockClient((http.Request r) async {
        requestedStarts
            .add(r.url.queryParameters[PlexEndpoints.containerStartParam]);
        requestedSizes
            .add(r.url.queryParameters[PlexEndpoints.containerSizeParam]);
        final int start = int.parse(
            r.url.queryParameters[PlexEndpoints.containerStartParam]!);
        if (start == 0) {
          return _json(<String, dynamic>{
            'MediaContainer': <String, dynamic>{
              'size': 2,
              'totalSize': 3,
              'offset': 0,
              'Metadata': <dynamic>[
                <String, dynamic>{'ratingKey': '1', 'type': 'track'},
                <String, dynamic>{'ratingKey': '2', 'type': 'track'},
              ],
            },
          });
        }
        return _json(<String, dynamic>{
          'MediaContainer': <String, dynamic>{
            'size': 1,
            'totalSize': 3,
            'offset': 2,
            'Metadata': <dynamic>[
              <String, dynamic>{'ratingKey': '3', 'type': 'track'},
            ],
          },
        });
      }));

      final List<PlexMetadata> tracks = await client.fetchSectionItems(
        baseUrl: _base,
        token: _token,
        sectionKey: '3',
        itemType: PlexMetadataType.track,
      );

      expect(
          tracks.map((PlexMetadata t) => t.ratingKey), <String>['1', '2', '3']);
      // Two pages: started at 0 then 2, each asking for the page size.
      expect(requestedStarts, <String>['0', '2']);
      expect(requestedSizes, <String>['2', '2']);
    });

    test(
        'a server that pages in smaller chunks than asked is read to its '
        'totalSize', () async {
      final List<String?> requestedStarts = <String?>[];
      // Asked for 3 per page, it answers 2 at a time.
      final HttpPlexClient client =
          _client(pageSize: 3, MockClient((http.Request r) async {
        requestedStarts
            .add(r.url.queryParameters[PlexEndpoints.containerStartParam]);
        final int start = int.parse(
            r.url.queryParameters[PlexEndpoints.containerStartParam]!);
        final List<Map<String, dynamic>> page = <Map<String, dynamic>>[
          for (int i = start; i < start + 2 && i < 5; i++)
            <String, dynamic>{'ratingKey': '$i', 'type': 'track'},
        ];
        return _json(<String, dynamic>{
          'MediaContainer': <String, dynamic>{
            'size': page.length,
            'totalSize': 5,
            'offset': start,
            'Metadata': page,
          },
        });
      }));

      final List<PlexMetadata> tracks = await client.fetchSectionItems(
        baseUrl: _base,
        token: _token,
        sectionKey: '3',
        itemType: PlexMetadataType.track,
      );

      expect(tracks.map((PlexMetadata t) => t.ratingKey),
          <String>['0', '1', '2', '3', '4']);
      expect(requestedStarts, <String>['0', '2', '4']);
    });

    test(
        'an empty page before totalSize fails the walk rather than returning '
        'part of the section', () async {
      final HttpPlexClient client =
          _client(pageSize: 2, MockClient((http.Request r) async {
        final int start = int.parse(
            r.url.queryParameters[PlexEndpoints.containerStartParam]!);
        return _json(<String, dynamic>{
          'MediaContainer': <String, dynamic>{
            'size': start == 0 ? 2 : 0,
            'totalSize': 4,
            'offset': start,
            'Metadata': <dynamic>[
              if (start == 0) ...<Map<String, dynamic>>[
                <String, dynamic>{'ratingKey': '1', 'type': 'track'},
                <String, dynamic>{'ratingKey': '2', 'type': 'track'},
              ],
            ],
          },
        });
      }));

      await expectLater(
        client.fetchSectionItems(
          baseUrl: _base,
          token: _token,
          sectionKey: '3',
          itemType: PlexMetadataType.track,
        ),
        throwsA(isA<PlexException>()),
      );
    });

    test('stops after a single short page (no totalSize)', () async {
      int calls = 0;
      final HttpPlexClient client =
          _client(pageSize: 200, MockClient((http.Request r) async {
        calls++;
        return _json(<String, dynamic>{
          'MediaContainer': <String, dynamic>{
            'size': 2,
            'Metadata': <dynamic>[
              <String, dynamic>{'ratingKey': '1', 'type': 'album'},
              <String, dynamic>{'ratingKey': '2', 'type': 'album'},
            ],
          },
        });
      }));

      final List<PlexMetadata> albums = await client.fetchSectionItems(
        baseUrl: _base,
        token: _token,
        sectionKey: '3',
        itemType: PlexMetadataType.album,
      );

      expect(albums, hasLength(2));
      expect(calls, 1, reason: 'a short page is the last page');
    });

    test('stops on an empty first page', () async {
      int calls = 0;
      final HttpPlexClient client =
          _client(pageSize: 2, MockClient((http.Request r) async {
        calls++;
        return _json(<String, dynamic>{
          'MediaContainer': <String, dynamic>{
            'size': 0,
            'Metadata': <dynamic>[]
          },
        });
      }));

      final List<PlexMetadata> tracks = await client.fetchSectionItems(
        baseUrl: _base,
        token: _token,
        sectionKey: '3',
        itemType: PlexMetadataType.track,
      );

      expect(tracks, isEmpty);
      expect(calls, 1);
    });
  });

  group('fetchMetadata', () {
    test('parses a single item with its Part for the play-time lookup',
        () async {
      http.Request? captured;
      final HttpPlexClient client = _client(MockClient((http.Request r) async {
        captured = r;
        return _json(<String, dynamic>{
          'MediaContainer': <String, dynamic>{
            'Metadata': <dynamic>[
              <String, dynamic>{
                'ratingKey': '123',
                'type': 'track',
                'title': 'Roygbiv',
                'Media': <dynamic>[
                  <String, dynamic>{
                    'Part': <dynamic>[
                      <String, dynamic>{
                        'key': '/library/parts/12345/167/file.flac',
                      },
                    ],
                  },
                ],
              },
            ],
          },
        });
      }));

      final PlexMetadata item = await client.fetchMetadata(
        baseUrl: _base,
        token: _token,
        ratingKey: '123',
      );

      expect(captured!.url.path, '/library/metadata/123');
      expect(item.ratingKey, '123');
      expect(item.firstPart?.key, '/library/parts/12345/167/file.flac');
    });

    test('maps a 404 to notFound', () async {
      final HttpPlexClient client =
          _client(MockClient((_) async => http.Response('nope', 404)));

      await expectLater(
        client.fetchMetadata(baseUrl: _base, token: _token, ratingKey: '999'),
        throwsA(isA<PlexException>().having(
          (PlexException e) => e.kind,
          'kind',
          PlexErrorKind.notFound,
        )),
      );
    });

    test('throws unsupportedResponse when the container carries no item',
        () async {
      final HttpPlexClient client = _client(MockClient((_) async => _json(
            <String, dynamic>{
              'MediaContainer': <String, dynamic>{'Metadata': <dynamic>[]},
            },
          )));

      await expectLater(
        client.fetchMetadata(baseUrl: _base, token: _token, ratingKey: '1'),
        throwsA(isA<PlexException>().having(
          (PlexException e) => e.kind,
          'kind',
          PlexErrorKind.unsupportedResponse,
        )),
      );
    });
  });

  group('fetchLyrics', () {
    // A 200 text/plain response - Plex serves a local `.lrc`/`.txt` sidecar's
    // bytes raw (no JSON envelope).
    http.Response text(String body) => http.Response(
          body,
          200,
          headers: const <String, String>{'content-type': 'text/plain'},
        );

    // Track metadata whose single Part carries the given Stream list.
    Map<String, dynamic> metadataWith(List<Map<String, dynamic>> streams) =>
        <String, dynamic>{
          'MediaContainer': <String, dynamic>{
            'Metadata': <dynamic>[
              <String, dynamic>{
                'ratingKey': '123',
                'type': 'track',
                'Media': <dynamic>[
                  <String, dynamic>{
                    'Part': <dynamic>[
                      <String, dynamic>{
                        'key': '/library/parts/1/file.flac',
                        'Stream': streams,
                      },
                    ],
                  },
                ],
              },
            ],
          },
        };

    const Map<String, dynamic> lyricStream = <String, dynamic>{
      'streamType': 4,
      'key': '/library/streams/99',
      'format': 'lrc',
    };

    // A client serving [metadata] for the metadata path and [stream] for the
    // /library/streams/ path, recording every request it receives.
    ({HttpPlexClient client, List<http.Request> requests}) routed({
      required Map<String, dynamic> metadata,
      http.Response Function()? stream,
    }) {
      final List<http.Request> requests = <http.Request>[];
      final HttpPlexClient client = _client(MockClient((http.Request r) async {
        requests.add(r);
        if (r.url.path.startsWith('/library/streams/')) {
          return (stream ?? () => text('')).call();
        }
        return _json(metadata);
      }));
      return (client: client, requests: requests);
    }

    test('synced .lrc: locates the streamType=4 stream and parses timed lines',
        () async {
      final routed_ = routed(
        metadata: metadataWith(<Map<String, dynamic>>[
          // An audio stream (streamType 2) is skipped; the lyric one is found.
          <String, dynamic>{'streamType': 2, 'key': '/library/streams/1'},
          lyricStream,
        ]),
        stream: () => text('[00:01.00]hello\n[00:02.00]world\n'),
      );

      final Lyrics? lyrics = await routed_.client.fetchLyrics(
        baseUrl: _base,
        token: _token,
        ratingKey: '123',
      );

      expect(lyrics, isNotNull);
      expect(lyrics!.isSynced, isTrue);
      expect(
        lyrics.lines.map((LyricLine l) => l.text),
        <String>['hello', 'world'],
      );
      expect(lyrics.lines.first.start, const Duration(seconds: 1));
      // Two requests: the metadata lookup then the lyric stream key.
      expect(routed_.requests.map((http.Request r) => r.url.path), <String>[
        '/library/metadata/123',
        '/library/streams/99',
      ]);
    });

    test('structured JSON: parses Line/Span startOffset (ms) into timed lines',
        () async {
      final routed_ = routed(
        metadata: metadataWith(<Map<String, dynamic>>[lyricStream]),
        stream: () => _json(<String, dynamic>{
          'MediaContainer': <String, dynamic>{
            'Lyrics': <dynamic>[
              <String, dynamic>{
                'format': 'lrc',
                'Line': <dynamic>[
                  <String, dynamic>{
                    'Span': <dynamic>[
                      <String, dynamic>{'text': 'first', 'startOffset': 1000},
                    ],
                  },
                  <String, dynamic>{
                    'startOffset': 2500,
                    'Span': <dynamic>[
                      <String, dynamic>{'text': 'sec'},
                      <String, dynamic>{'text': 'ond'},
                    ],
                  },
                ],
              },
            ],
          },
        }),
      );

      final Lyrics? lyrics = await routed_.client.fetchLyrics(
        baseUrl: _base,
        token: _token,
        ratingKey: '123',
      );

      expect(lyrics, isNotNull);
      expect(lyrics!.isSynced, isTrue);
      // A line's text is its spans joined; its time the line- or first-span
      // startOffset.
      expect(
        lyrics.lines.map((LyricLine l) => l.text),
        <String>['first', 'second'],
      );
      expect(lyrics.lines[0].start, const Duration(milliseconds: 1000));
      expect(lyrics.lines[1].start, const Duration(milliseconds: 2500));
    });

    test('plain .txt lyrics render static (untimed)', () async {
      final routed_ = routed(
        metadata: metadataWith(<Map<String, dynamic>>[
          <String, dynamic>{
            'streamType': 4,
            'key': '/library/streams/99',
            'format': 'txt',
          },
        ]),
        stream: () => text('line a\nline b\n'),
      );

      final Lyrics? lyrics = await routed_.client.fetchLyrics(
        baseUrl: _base,
        token: _token,
        ratingKey: '123',
      );

      expect(lyrics, isNotNull);
      expect(lyrics!.isSynced, isFalse);
      expect(
        lyrics.lines.map((LyricLine l) => l.text),
        <String>['line a', 'line b'],
      );
    });

    test('a track with no lyric stream resolves to null, no second request',
        () async {
      final routed_ = routed(
        metadata: metadataWith(<Map<String, dynamic>>[
          <String, dynamic>{'streamType': 2, 'key': '/library/streams/1'},
        ]),
      );

      final Lyrics? lyrics = await routed_.client.fetchLyrics(
        baseUrl: _base,
        token: _token,
        ratingKey: '123',
      );

      expect(lyrics, isNull);
      expect(routed_.requests, hasLength(1)); // metadata only
      expect(routed_.requests.single.url.path, '/library/metadata/123');
    });

    test('a 404 on the lyric content is "no lyrics", not a failure', () async {
      final routed_ = routed(
        metadata: metadataWith(<Map<String, dynamic>>[lyricStream]),
        stream: () => http.Response('', 404),
      );

      final Lyrics? lyrics = await routed_.client.fetchLyrics(
        baseUrl: _base,
        token: _token,
        ratingKey: '123',
      );

      expect(lyrics, isNull);
    });

    test('the token rides in the header on both requests, never the URL',
        () async {
      final routed_ = routed(
        metadata: metadataWith(<Map<String, dynamic>>[lyricStream]),
        stream: () => text('[00:01.00]hi\n'),
      );

      await routed_.client.fetchLyrics(
        baseUrl: _base,
        token: _token,
        ratingKey: '123',
      );

      expect(routed_.requests, hasLength(2));
      for (final http.Request r in routed_.requests) {
        expect(r.headers['x-plex-token'], _token);
        // No token (indeed nothing) smuggled into the query string.
        expect(r.url.query, isEmpty);
      }
    });
  });

  group('reportTimeline', () {
    Future<http.Request> report(
      http.Response response, {
      Duration? duration = const Duration(minutes: 3),
    }) async {
      http.Request? captured;
      final HttpPlexClient client = _client(MockClient((http.Request r) async {
        captured = r;
        return response;
      }));
      await client.reportTimeline(
        baseUrl: _base,
        token: _token,
        ratingKey: '4242',
        state: PlexTimelineState.paused,
        time: const Duration(seconds: 65),
        duration: duration,
      );
      return captured!;
    }

    test('GETs /:/timeline with the report params, in milliseconds', () async {
      final http.Request request = await report(http.Response('', 200));

      expect(request.method, 'GET');
      expect(request.url.path, '/:/timeline');
      expect(request.url.queryParameters[PlexEndpoints.ratingKeyParam], '4242');
      expect(request.url.queryParameters[PlexEndpoints.keyParam],
          '/library/metadata/4242');
      expect(request.url.queryParameters[PlexEndpoints.stateParam], 'paused');
      expect(request.url.queryParameters[PlexEndpoints.timeParam], '65000');
      expect(
          request.url.queryParameters[PlexEndpoints.durationParam], '180000');
    });

    test('the token rides in the header; the timeline URL is token-free',
        () async {
      final http.Request request = await report(http.Response('', 200));

      expect(request.headers['x-plex-token'], _token);
      // The identity headers (incl. the device name PMS displays) come too.
      expect(request.headers['x-plex-client-identifier'], 'install-uuid-1');
      expect(request.headers['x-plex-device-name'], 'Pixel');
      final String url = request.url.toString();
      expect(url, isNot(contains(_token)));
      expect(url.toLowerCase(), isNot(contains('x-plex-token')));
    });

    test('omits duration when unknown', () async {
      final http.Request request =
          await report(http.Response('', 200), duration: null);

      expect(
        request.url.queryParameters.containsKey(PlexEndpoints.durationParam),
        isFalse,
      );
    });

    test('tolerates any 2xx body - empty, XML, or JSON - without parsing',
        () async {
      for (final http.Response response in <http.Response>[
        http.Response('', 200),
        http.Response('<MediaContainer size="0"/>', 200),
        _json(<String, dynamic>{'MediaContainer': <String, dynamic>{}}),
      ]) {
        await expectLater(report(response), completes);
      }
    });

    test('maps failures to the usual token-free PlexException', () async {
      final Map<int, PlexErrorKind> cases = <int, PlexErrorKind>{
        401: PlexErrorKind.unauthorized,
        404: PlexErrorKind.notFound,
        500: PlexErrorKind.serverError,
      };
      for (final MapEntry<int, PlexErrorKind> entry in cases.entries) {
        final HttpPlexClient client =
            _client(MockClient((_) async => http.Response('no', entry.key)));
        try {
          await client.reportTimeline(
            baseUrl: _base,
            token: _token,
            ratingKey: '1',
            state: PlexTimelineState.playing,
            time: Duration.zero,
          );
          fail('expected a PlexException for HTTP ${entry.key}');
        } on PlexException catch (e) {
          expect(e.kind, entry.value);
          expect(e.message, isNot(contains(_token)));
          expect(e.toString(), isNot(contains(_token)));
        }
      }
    });

    test('a transport failure becomes notReachable, token-free', () async {
      final HttpPlexClient client = _client(
          MockClient((_) async => throw http.ClientException('x $_token')));

      try {
        await client.reportTimeline(
          baseUrl: _base,
          token: _token,
          ratingKey: '1',
          state: PlexTimelineState.stopped,
          time: Duration.zero,
        );
        fail('expected a PlexException');
      } on PlexException catch (e) {
        expect(e.kind, PlexErrorKind.notReachable);
        expect(e.message, isNot(contains(_token)));
        expect(e.toString(), isNot(contains(_token)));
      }
    });
  });

  group('error mapping', () {
    test('401/403 → unauthorized', () async {
      for (final int code in <int>[401, 403]) {
        final HttpPlexClient client =
            _client(MockClient((_) async => http.Response('no', code)));
        await expectLater(
          client.fetchIdentity(baseUrl: _base, token: _token),
          throwsA(isA<PlexException>().having(
            (PlexException e) => e.kind,
            'kind',
            PlexErrorKind.unauthorized,
          )),
        );
      }
    });

    test('5xx → serverError carrying the status code', () async {
      final HttpPlexClient client =
          _client(MockClient((_) async => http.Response('boom', 503)));

      await expectLater(
        client.fetchSections(baseUrl: _base, token: _token),
        throwsA(isA<PlexException>()
            .having(
                (PlexException e) => e.kind, 'kind', PlexErrorKind.serverError)
            .having((PlexException e) => e.statusCode, 'statusCode', 503)),
      );
    });

    test('a non-Plex 4xx → notPlex', () async {
      final HttpPlexClient client =
          _client(MockClient((_) async => http.Response('nope', 400)));

      await expectLater(
        client.fetchSections(baseUrl: _base, token: _token),
        throwsA(isA<PlexException>().having(
          (PlexException e) => e.kind,
          'kind',
          PlexErrorKind.notPlex,
        )),
      );
    });

    test('an HTML/non-JSON 200 body → notPlex', () async {
      final HttpPlexClient client = _client(
        MockClient((_) async => http.Response('<html>proxy error</html>', 200)),
      );

      await expectLater(
        client.fetchSections(baseUrl: _base, token: _token),
        throwsA(isA<PlexException>().having(
          (PlexException e) => e.kind,
          'kind',
          PlexErrorKind.notPlex,
        )),
      );
    });

    test('a transport failure → notReachable', () async {
      final HttpPlexClient client = _client(
        MockClient((_) async => throw http.ClientException('connection lost')),
      );

      await expectLater(
        client.fetchIdentity(baseUrl: _base, token: _token),
        throwsA(isA<PlexException>().having(
          (PlexException e) => e.kind,
          'kind',
          PlexErrorKind.notReachable,
        )),
      );
    });
  });

  group('token redaction / no leakage', () {
    test('the token rides in the X-Plex-Token header, never in the API URL',
        () async {
      http.Request? captured;
      final HttpPlexClient client = _client(MockClient((http.Request r) async {
        captured = r;
        return _json(<String, dynamic>{
          'MediaContainer': <String, dynamic>{'machineIdentifier': 'm'},
        });
      }));

      await client.fetchIdentity(baseUrl: _base, token: _token);

      // The token is sent as a header...
      expect(captured!.headers['x-plex-token'], _token);
      // ...and the URL (the thing that ends up in logs) is token-free.
      final String url = captured!.url.toString();
      expect(url, isNot(contains(_token)));
      expect(url.toLowerCase(), isNot(contains('x-plex-token')));
      // And even a hand-built "GET <url>" log line stays clean once redacted.
      expect(PlexEndpoints.redactToken('GET $url'), isNot(contains(_token)));
    });

    test('the token never appears in a thrown exception', () async {
      // Drive every error path with the real token supplied and assert none of
      // the friendly messages leak it.
      final List<MockClient> mocks = <MockClient>[
        MockClient((_) async => http.Response('no', 401)), // unauthorized
        MockClient((_) async => http.Response('boom', 500)), // serverError
        MockClient((_) async => http.Response('<html>', 200)), // notPlex
        MockClient((_) async => http.Response('no', 404)), // notFound
        MockClient((_) async => throw http.ClientException('x $_token')),
      ];

      for (final MockClient mock in mocks) {
        final HttpPlexClient client = _client(mock);
        try {
          await client.fetchMetadata(
            baseUrl: _base,
            token: _token,
            ratingKey: '1',
          );
          fail('expected a PlexException');
        } on PlexException catch (e) {
          expect(e.message, isNot(contains(_token)));
          expect(e.message.toLowerCase(), isNot(contains('x-plex-token')));
          expect(e.toString(), isNot(contains(_token)));
        }
      }
    });
  });

  group('off-isolate parsing of large library pages', () {
    Future<PlexMediaContainer?> decodeInline(Uint8List bytes) =>
        readPlexContainerBody(bytes);

    test('routes a large page through the background parser seam', () async {
      int parserCalls = 0;
      final HttpPlexClient client = HttpPlexClient(
        identity: _identity,
        // Force the background path for any non-empty body.
        backgroundParseThreshold: 0,
        backgroundParser: (Uint8List bytes) async {
          parserCalls++;
          return decodeInline(bytes);
        },
        httpClient: MockClient((_) async => _json(<String, dynamic>{
              'MediaContainer': <String, dynamic>{
                'size': 1,
                'Metadata': <dynamic>[
                  <String, dynamic>{'ratingKey': '1', 'type': 'track'},
                ],
              },
            })),
      );

      final List<PlexMetadata> tracks = await client.fetchSectionItems(
        baseUrl: _base,
        token: _token,
        sectionKey: '3',
        itemType: PlexMetadataType.track,
      );

      expect(tracks.map((PlexMetadata t) => t.ratingKey), <String>['1']);
      expect(parserCalls, 1, reason: 'a large page is parsed off the seam');
    });

    test('small bodies stay inline (the background seam is not used)',
        () async {
      int parserCalls = 0;
      final HttpPlexClient client = HttpPlexClient(
        identity: _identity,
        // Default 64 KiB threshold - a tiny reply stays inline.
        backgroundParser: (Uint8List bytes) async {
          parserCalls++;
          return decodeInline(bytes);
        },
        httpClient: MockClient((_) async => _json(<String, dynamic>{
              'MediaContainer': <String, dynamic>{
                'size': 1,
                'Metadata': <dynamic>[
                  <String, dynamic>{'ratingKey': '1', 'type': 'track'},
                ],
              },
            })),
      );

      final List<PlexMetadata> tracks = await client.fetchSectionItems(
        baseUrl: _base,
        token: _token,
        sectionKey: '3',
        itemType: PlexMetadataType.track,
      );

      expect(tracks.map((PlexMetadata t) => t.ratingKey), <String>['1']);
      expect(parserCalls, 0, reason: 'small bodies are decoded inline');
    });

    test('decodes a large page correctly via the real compute isolate',
        () async {
      // No injected parser: exercises the production `compute` seam end to end.
      final HttpPlexClient client = HttpPlexClient(
        identity: _identity,
        backgroundParseThreshold: 0,
        httpClient: MockClient((_) async => _json(<String, dynamic>{
              'MediaContainer': <String, dynamic>{
                'size': 2,
                'totalSize': 2,
                'Metadata': <dynamic>[
                  <String, dynamic>{
                    'ratingKey': '1',
                    'type': 'track',
                    'title': 'Aurøra', // non-ASCII survives the UTF-8 decode
                  },
                  <String, dynamic>{'ratingKey': '2', 'type': 'track'},
                ],
              },
            })),
      );

      final List<PlexMetadata> tracks = await client.fetchSectionItems(
        baseUrl: _base,
        token: _token,
        sectionKey: '3',
        itemType: PlexMetadataType.track,
      );

      expect(tracks.map((PlexMetadata t) => t.ratingKey), <String>['1', '2']);
      expect(tracks.first.title, 'Aurøra');
    });

    test('a large non-JSON body still maps to notPlex off-isolate', () async {
      final HttpPlexClient client = HttpPlexClient(
        identity: _identity,
        backgroundParseThreshold: 0,
        httpClient: MockClient(
          (_) async => http.Response(
            '<MediaContainer machineIdentifier="abc"/>',
            200,
            headers: const <String, String>{'content-type': 'application/xml'},
          ),
        ),
      );

      await expectLater(
        client.fetchSectionItems(
          baseUrl: _base,
          token: _token,
          sectionKey: '3',
          itemType: PlexMetadataType.track,
        ),
        throwsA(isA<PlexException>().having(
          (PlexException e) => e.kind,
          'kind',
          PlexErrorKind.notPlex,
        )),
      );
    });
  });

  group('openConversion', () {
    late List<String> asked;
    late int agreed;
    late int started;

    setUp(() {
      asked = <String>[];
      agreed = 1001;
      started = 200;
    });

    HttpPlexClient server() => _client(MockClient((http.Request r) async {
          final String what = r.url.pathSegments.last;
          asked.add(what);
          return switch (what) {
            'decision' => _json(<String, dynamic>{
                'MediaContainer': <String, dynamic>{
                  'generalDecisionCode': agreed,
                },
              }),
            'index.m3u8' => http.Response('', started),
            _ => http.Response('#EXTM3U', 200),
          };
        }));

    Future<Uri?> open(HttpPlexClient client, String song) =>
        client.openConversion(
          baseUrl: _base,
          token: _token,
          ratingKey: song,
          maxKbps: 64,
        );

    test('answers the playlist, a new session each time', () async {
      final HttpPlexClient client = server();
      final Uri one = (await open(client, '3'))!;
      final Uri two = (await open(client, '3'))!;
      expect(one.path, '/music/:/transcode/universal/start.m3u8');
      expect(one.queryParameters['musicBitrate'], '64');
      expect(one.queryParameters['path'], '/library/metadata/3');
      expect(one.queryParameters['X-Plex-Token'], _token);
      expect(one.queryParameters['session'],
          isNot(two.queryParameters['session']));
    });

    test('starts only the first conversion itself', () async {
      // The server ends the account's last conversion when another starts, and
      // the next song is prepared while this one plays.
      final HttpPlexClient client = server();
      await Future.wait(<Future<Uri?>>[open(client, '3'), open(client, '4')]);
      await open(client, '5');
      expect(asked.where((String a) => a == 'index.m3u8'), hasLength(1));
      expect(asked.where((String a) => a == 'decision'), hasLength(3));
    });

    test('is null for a server that refuses', () async {
      agreed = 2000;
      expect(await open(server(), '3'), isNull);
      expect(asked, <String>['decision']);
    });

    test('is null while the server agrees but fails, and tries again',
        () async {
      started = 500;
      final HttpPlexClient client = server();
      expect(
        await Future.wait(<Future<Uri?>>[open(client, '3'), open(client, '4')]),
        <Uri?>[null, null],
      );
      started = 200;
      expect(await open(client, '5'), isNotNull);
    });
  });
}
