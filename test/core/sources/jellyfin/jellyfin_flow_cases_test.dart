import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'jellyfin_flow_cases.dart';

/// Replays test/fixtures/jellyfin_flow_cases.txt: every status from 100 to
/// 599 answering each kind of Jellyfin call, stream probes of every status
/// and content type, and 1000 item listings on scripted servers (totals
/// missing or wrong, libraries shrinking and growing between pages,
/// unusable entries, dropped connections, server errors, rate limits,
/// non-Jellyfin pages, a page cap, retries running out), with what the Dart
/// client did before those decisions moved to the Rust core: what it
/// returned or threw, and for a listing every request it sent. Five listings
/// that run into the page cap were recorded again when it began to count items
/// instead of pages.
void main() {
  test('every recorded answer and listing goes the same way', () async {
    final List<String> lines =
        File('test/fixtures/jellyfin_flow_cases.txt').readAsLinesSync();
    expect(lines, hasLength(1510));
    for (final String line in lines) {
      final Map<String, Object?> c = jsonDecode(line) as Map<String, Object?>;
      final Object result = c.containsKey('seed')
          ? await runListingCase(c['seed']! as int)
          : c.containsKey('probe')
              ? <String, Object?>{
                  'status': c['status'],
                  'type': c['type'],
                  'probe': await runProbeCase(
                      c['status']! as int, c['type'] as String?),
                }
              : <String, Object?>{
                  'status': c['status'],
                  'call': c['call'],
                  'result': await runStatusCase(
                      c['call']! as String, c['status']! as int),
                };
      expect(jsonDecode(jsonEncode(result)), c, reason: line);
    }
  });
}
