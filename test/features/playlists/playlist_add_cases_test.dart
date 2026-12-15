import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:linthra/core/models/playlist.dart';
import 'package:linthra/core/models/track.dart';
import 'package:linthra/features/playlists/playlist_add.dart';
import 'package:linthra/features/playlists/playlist_drag.dart';

/// Replays test/fixtures/playlist_add_cases.txt through [PlaylistAddPlan] and
/// the drag payload: every recorded source, playlist and offered selection,
/// as the Dart plan decided them before the rules moved to the Rust core
/// (native/linthra_core/src/playlists.rs, which replays it too).
///
/// One answer differs on purpose: an empty uri offered to a device playlist
/// is addable, but never counted as added, because the repository never
/// adds one.
void main() {
  test('every recorded add plans the same', () {
    final List<String> lines =
        File('test/fixtures/playlist_add_cases.txt').readAsLinesSync();
    int replayed = 0;
    for (final String line in lines) {
      if (line.isEmpty || line.startsWith('#')) continue;
      final List<String> f = line.split('\t');
      expect(f, hasLength(5), reason: line);
      final PlaylistSource source = PlaylistSource.values.byName(f[0]);
      final List<String> offered = _songs(f[2]);
      final List<Track> tracks = <Track>[
        for (int i = 0; i < offered.length; i++)
          Track(id: 't$i', title: 't$i', uri: offered[i]),
      ];
      final PlaylistAddPlan plan = PlaylistAddPlan.of(
        playlist: Playlist(
          id: 'p',
          name: 'p',
          source: source,
          trackIds: _songs(f[1]),
        ),
        tracks: tracks,
      );
      final List<int> added = <int>[
        for (final int i in _positions(f[4]))
          if (offered[i].isNotEmpty) i,
      ];
      expect(plan.requested, offered.length, reason: line);
      expect(
        plan.uris,
        <String>[for (final int i in _positions(f[3])) offered[i]],
        reason: line,
      );
      expect(plan.added, added.length, reason: line);
      expect(
        PlaylistDragPayload(() => tracks).acceptedBy(source),
        plan.accepts,
        reason: line,
      );
      replayed++;
    }
    expect(replayed, greaterThan(5000));
  });

  test('a drag asks once per playlist source, however often it hovers', () {
    int resolved = 0;
    final PlaylistDragPayload payload = PlaylistDragPayload(() {
      resolved++;
      return const <Track>[Track(id: '1', title: '1', uri: 'jellyfin:1')];
    });
    for (int i = 0; i < 3; i++) {
      expect(payload.acceptedBy(PlaylistSource.jellyfin), isTrue);
      expect(payload.acceptedBy(PlaylistSource.subsonic), isFalse);
      expect(payload.acceptedBy(PlaylistSource.local), isTrue);
    }
    expect(resolved, 1);
  });
}

List<String> _songs(String field) => field == '-'
    ? <String>[]
    : <String>[
        for (final String s in field.split('|')) s == '~' ? '' : s,
      ];

List<int> _positions(String field) => field == '-'
    ? <int>[]
    : <int>[for (final String p in field.split(' ')) int.parse(p)];
