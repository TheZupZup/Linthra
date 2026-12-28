// Runs one recorded case of test/fixtures/plex_cases.txt: a Plex server or
// plex.tv answering one kind of request with a status and a body, or a whole
// section listing on a scripted server, and what the client made of it.
// Used by plex_cases_test.dart.
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:linthra/core/models/lyrics.dart';
import 'package:linthra/core/sources/plex/http_plex_client.dart';
import 'package:linthra/core/sources/plex/http_plex_tv_client.dart';
import 'package:linthra/core/sources/plex/plex_api.dart';
import 'package:linthra/core/sources/plex/plex_client.dart';
import 'package:linthra/core/sources/plex/plex_exception.dart';
import 'package:linthra/core/sources/plex/plex_tv_api.dart';

const PlexClientIdentity _identity = PlexClientIdentity(
  clientIdentifier: 'client-1',
  product: 'Linthra',
  version: '1.0',
  platform: 'Linux',
  device: 'Test',
);

Object? _error(Object e) => e is PlexException
    ? <String, Object?>{'error': e.kind.name, 'status': e.statusCode}
    : <String, Object?>{'threw': e.runtimeType.toString()};

Object? _metadata(PlexMetadata m) => <Object?>[
      m.ratingKey,
      m.type,
      m.title,
      m.parentRatingKey,
      m.grandparentRatingKey,
      m.parentTitle,
      m.grandparentTitle,
      m.originalTitle,
      m.thumb,
      m.parentThumb,
      m.duration,
      m.index,
      m.year,
      m.leafCount,
      <Object?>[
        for (final PlexMedia media in m.media)
          <Object?>[
            media.container,
            <Object?>[
              for (final PlexPart p in media.parts)
                <Object?>[p.key, p.container, p.duration],
            ],
          ],
      ],
    ];

/// What [call] made of [body] answered with [status]. For `lyrics`, [body]
/// answers the track's metadata and [second] the lyric stream.
Future<Object?> runPlexCase(
  String call,
  int status,
  Uint8List body, {
  Uint8List? second,
  int secondStatus = 200,
}) async {
  int requests = 0;
  final MockClient mock = MockClient((http.Request r) async {
    if (call == 'lyrics' && requests++ > 0) {
      return http.Response.bytes(second ?? Uint8List(0), secondStatus);
    }
    return http.Response.bytes(body, status);
  });
  final HttpPlexClient server = HttpPlexClient(
    identity: _identity,
    httpClient: mock,
    // Inline: the background isolate parses the same way.
    backgroundParseThreshold: 1 << 30,
  );
  final HttpPlexTvClient tv =
      HttpPlexTvClient(identity: _identity, httpClient: mock);
  const String base = 'https://plex.example.com:32400';
  try {
    switch (call) {
      case 'identity':
        final PlexServerIdentity i =
            await server.fetchIdentity(baseUrl: base, token: 't');
        return <Object?>[i.machineIdentifier, i.version];
      case 'sections':
        return (await server.fetchSections(baseUrl: base, token: 't'))
            .map((PlexDirectory d) => <Object?>[d.key, d.title, d.type, d.uuid])
            .toList();
      case 'metadata':
        return _metadata(await server.fetchMetadata(
            baseUrl: base, token: 't', ratingKey: '1'));
      case 'lyrics':
        final Lyrics? lyrics =
            await server.fetchLyrics(baseUrl: base, token: 't', ratingKey: '1');
        return lyrics?.lines
            .map((LyricLine l) => <Object?>[l.text, l.start?.inMilliseconds])
            .toList();
      case 'createPin':
        final PlexPin p = await tv.createPin();
        return <Object?>[p.id, p.code, p.expiresInSeconds];
      case 'checkPin':
        return await tv.checkPin(7);
      case 'resources':
        return (await tv.fetchResources(token: 't'))
            .map((PlexResource r) => <Object?>[
                  r.name,
                  r.clientIdentifier,
                  r.provides,
                  r.accessToken,
                  r.owned,
                  r.productVersion,
                  r.connections
                      .map((PlexResourceConnection c) =>
                          <Object?>[c.uri, c.local, c.relay, c.protocol])
                      .toList(),
                ])
            .toList();
      case 'homeUsers':
        return (await tv.fetchHomeUsers(token: 't'))
            .map((PlexHomeUser u) => <Object?>[
                  u.uuid,
                  u.id,
                  u.title,
                  u.admin,
                  u.restricted,
                  u.protected,
                ])
            .toList();
      case 'switchUser':
        return await tv.switchHomeUser(uuid: 'u', token: 't');
    }
    throw ArgumentError(call);
  } catch (e) {
    return _error(e);
  }
}

/// Lists a section on scripted server [seed]: every request, and what came
/// of it.
Future<Map<String, Object?>> runPlexListing(int seed) async {
  final Random r = Random(seed);
  final int pageSize = 1 + r.nextInt(5);
  List<String> library = <String>[
    for (int i = 0; i < r.nextInt(16); i++) 'k$i',
  ];
  final int totalMode = r.nextInt(5);
  final List<String> trace = <String>[];
  int call = 0;
  final MockClient mock = MockClient((http.Request request) async {
    final Map<String, String> q = request.url.queryParameters;
    final int start = int.parse(q['X-Plex-Container-Start']!);
    trace.add('get $start+${q['X-Plex-Container-Size']}');
    final int n = call++;
    if (r.nextInt(30) == 0) {
      trace.add('  -> 500');
      return http.Response('oops', 500);
    }
    if (r.nextInt(6) == 0 && library.isNotEmpty) {
      library = List<String>.of(library)..removeAt(r.nextInt(library.length));
      trace.add('  (library shrank)');
    } else if (r.nextInt(10) == 0) {
      library = <String>[...library, 'new$n'];
      trace.add('  (library grew)');
    }
    final int from = start.clamp(0, library.length);
    final int to = (start + pageSize).clamp(from, library.length);
    final List<String> page = library.sublist(from, to);
    final String metadata = page
        .map((String k) => r.nextInt(12) == 0
            ? '{"title":"no key"}'
            : '{"ratingKey":"$k","type":"track"}')
        .join(',');
    final String size = r.nextInt(5) == 0 ? '' : ',"size":${page.length}';
    final String total = switch (totalMode) {
      0 => '',
      1 => ',"totalSize":${max(0, library.length - 2)}',
      2 => ',"totalSize":${library.length + 3}',
      _ => ',"totalSize":${library.length}',
    };
    return http.Response(
        '{"MediaContainer":{"Metadata":[$metadata]$size$total}}', 200);
  });
  final HttpPlexClient server = HttpPlexClient(
    identity: _identity,
    httpClient: mock,
    pageSize: pageSize,
    // Each failure ends the listing: retries have their own tests.
    maxPageAttempts: 1,
    backgroundParseThreshold: 1 << 30,
  );
  Object? outcome;
  try {
    outcome = (await server.fetchSectionItems(
      baseUrl: 'https://plex.example.com',
      token: 't',
      sectionKey: '1',
      itemType: PlexMetadataType.track,
    ))
        .map((PlexMetadata m) => m.ratingKey)
        .toList();
  } catch (e) {
    outcome = _error(e);
  }
  return <String, Object?>{
    'seed': seed,
    'config': <int>[pageSize, totalMode],
    'trace': trace,
    'outcome': outcome,
  };
}

String encodeBody(Uint8List bytes) {
  try {
    return utf8.decode(bytes);
  } on FormatException {
    return 'base64:${base64.encode(bytes)}';
  }
}

Uint8List decodeBody(String text) => text.startsWith('base64:')
    ? base64.decode(text.substring(7))
    : Uint8List.fromList(utf8.encode(text));
