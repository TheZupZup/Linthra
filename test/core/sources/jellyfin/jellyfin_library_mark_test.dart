import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:linthra/core/models/jellyfin_session.dart';
import 'package:linthra/core/services/sync_traffic.dart';
import 'package:linthra/core/sources/jellyfin/http_jellyfin_client.dart';
import 'package:linthra/core/sources/jellyfin/jellyfin_api.dart';
import 'package:linthra/core/sources/library_reading.dart';

const JellyfinSession _session = JellyfinSession(
  baseUrl: 'https://music.example.com',
  userId: 'user-1',
  accessToken: 'tok-abc',
  deviceId: 'device-1',
);

/// A server of five songs, one of them saved at noon or later.
HttpJellyfinClient _client(
  List<Map<String, String>> asked, {
  String? date = 'Mon, 28 Dec 2026 12:00:00 GMT',
}) =>
    HttpJellyfinClient(
      itemPageSize: 2,
      retryBackoff: Duration.zero,
      pageGap: Duration.zero,
      httpClient: MockClient((http.Request request) async {
        final Map<String, String> query = request.url.queryParameters;
        asked.add(query);
        final List<int> songs = <int>[
          for (int i = 0; i < 5; i++)
            if (!query.containsKey('MinDateLastSaved') || i == 4) i,
        ];
        final int start = int.parse(query['StartIndex'] ?? '0');
        final int limit = int.parse(query['Limit'] ?? '100');
        return http.Response(
          jsonEncode(<String, dynamic>{
            'Items': <Map<String, dynamic>>[
              for (final int i in songs.skip(start).take(limit))
                <String, dynamic>{'Id': 't$i', 'Name': 'Song $i'},
            ],
            'TotalRecordCount': songs.length,
          }),
          200,
          headers: <String, String>{
            'content-type': 'application/json',
            if (date != null) 'date': date,
          },
        );
      }),
    );

void main() {
  test("the mark is the server's own time, a minute back, and its song count",
      () async {
    final List<Map<String, String>> asked = <Map<String, String>>[];
    final HttpJellyfinClient client = _client(asked);

    final LibraryMark mark = (await client.libraryMark(_session))!;
    expect(mark.text, '2026-12-28T11:59:00.000Z');
    expect(mark.total, 5);
    expect(mark.changed, isNull);
    // It lists no song for that.
    expect(asked.single['Limit'], '0');

    final LibraryMark later =
        (await client.libraryMark(_session, since: mark.text))!;
    expect(later.changed, 1);
    expect(asked.last['MinDateLastSaved'], mark.text);
  });

  test('without the time of the server there is no mark', () async {
    for (final String? date in <String?>[null, 'yesterday']) {
      expect(await _client([], date: date).libraryMark(_session), isNull);
    }
  });

  test('a listing hands its songs over with where to go on from', () async {
    final List<(String, int)> got = <(String, int)>[];
    Future<void> list({int from = 0, String? since, int stopAfter = 99}) =>
        _client([]).fetchItems(
          _session,
          kind: JellyfinItemKind.audio,
          from: from,
          changedSince: since,
          onBatch: (List<JellyfinItemDto> items, int position) async {
            got.add((items.map((i) => i.id).join(' '), position));
            return got.length < stopAfter;
          },
        );

    await list();
    expect(got.map((b) => b.$1).join(' '), 't0 t1 t2 t3 t4');
    expect(got.last.$2, 5);

    got.clear();
    await list(from: 4);
    expect(got, <(String, int)>[('t4', 5)]);

    got.clear();
    await list(since: '2026-12-28T11:59:00.000Z');
    expect(got.single.$1, 't4');

    got.clear();
    await expectLater(list(stopAfter: 1), throwsA(isA<SyncCalledOff>()));
    expect(got, hasLength(1));
  });
}
