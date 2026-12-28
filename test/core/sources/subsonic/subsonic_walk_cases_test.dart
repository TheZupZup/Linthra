import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'subsonic_walk_scenarios.dart';

/// Replays test/fixtures/subsonic_walk_cases.txt: 1200 scripted libraries
/// (shifting listings, duplicates across pages, entries too broken to map,
/// page caps) on servers failing requests with every error kind, and syncs
/// stopping mid-walk, each with what the Dart walk did before the walk moved
/// to the Rust core: every request in order, every batch, how it ended.
///
/// 142 of those with failures were recorded again since: an album that failed
/// is asked for once more after the ping, and a walk that ends with an error
/// hands over what it had read first.
///
/// A change here is a sync that asks a server for something else, retries
/// differently, or prunes (or keeps) rows it didn't before.
void main() {
  test('every recorded walk goes the same way', () async {
    final List<String> lines =
        File('test/fixtures/subsonic_walk_cases.txt').readAsLinesSync();
    expect(lines, hasLength(1200));
    for (final String line in lines) {
      final Map<String, Object?> c = jsonDecode(line) as Map<String, Object?>;
      expect(
        jsonDecode(jsonEncode(await runWalkScenario(c['seed']! as int))),
        c,
        reason: 'seed ${c['seed']}',
      );
    }
  });
}
