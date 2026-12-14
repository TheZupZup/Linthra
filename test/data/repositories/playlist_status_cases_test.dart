import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:linthra/core/models/playlist.dart';
import 'package:linthra/core/native/api/playlists.dart' as rust;
import 'package:linthra/data/repositories/playlist_status.dart';

/// Replays test/fixtures/playlist_status_cases.txt through the helpers the
/// repository uses: every source, sync state, error, server id and owner a
/// playlist can have, with each thing that can happen to it, as the Dart
/// repository decided it before the rules moved to the Rust core
/// (native/linthra_core/src/playlist_status.rs, which replays it too).
///
/// A status is `source state error remoteId owner`, `-` for none; `same`
/// means the very same playlist came back. What a change fills in is the
/// recorder's: `m` for the message of what failed, `u` for a create the app
/// closed on, `n` for the server id an answer came with, `a` for the
/// account signed in.
void main() {
  test('every recorded status change goes the same', () {
    final List<String> lines =
        File('test/fixtures/playlist_status_cases.txt').readAsLinesSync();
    int replayed = 0;
    for (final String line in lines) {
      if (line.isEmpty || line.startsWith('#')) continue;
      final List<String> f = line.split('\t');
      // What a merge reads off a status is only asked inside the merge
      // plan: the Rust replay checks those, and the recorded sync runs
      // (playlist_sync_cases_test.dart) cover them through the repository.
      if (f[0] == 'merge') continue;
      expect(f, hasLength(4), reason: line);
      expect(_replay(f[0], f[1], f[2]), f[3], reason: line);
      replayed++;
    }
    expect(replayed, 6 + 216 * (7 + 36));
  });
}

String _replay(String step, String args, String before) {
  if (step == 'new') {
    final List<String> a = args.split(' ');
    final String? account = _opt(a[1]);
    final Playlist created = playlistWithStatus(
      const Playlist(id: 'x', name: 'x'),
      rust.playlistNewStatus(
        target: playlistSourceOf(PlaylistSource.values.byName(a[0])),
        signedIn: account != null,
      ),
      account: account,
    );
    return _written(created);
  }
  final Playlist p = _read(before);
  if (step == 'awaitsCreate') {
    return '${rust.playlistAwaitsCreate(status: playlistStatusOf(p))}';
  }
  final Playlist next = switch (step) {
    'loaded' => playlistStepped(p, rust.PlStep.loaded, error: 'u'),
    'pushLanded' => playlistStepped(p, rust.PlStep.pushLanded),
    'pushFailed' => playlistStepped(p, rust.PlStep.pushFailed, error: 'm'),
    'retryCreate' => playlistStepped(p, rust.PlStep.retryCreate),
    'adopted' =>
      playlistStepped(p, rust.PlStep.adopted, account: 'a', remoteId: 'n'),
    'asDevice' => playlistStepped(p, rust.PlStep.asDevice),
    'createLanded' || 'createFailed' => _answered(p, step, args),
    _ => throw StateError('unknown step $step'),
  };
  return identical(next, p) ? 'same' : 'new ${_written(next)}';
}

Playlist _answered(Playlist p, String step, String args) {
  final List<String> a = args.split(' ');
  final bool landed = step == 'createLanded';
  return playlistWithStatus(
    p,
    rust.playlistCreateAnswered(
      status: playlistStatusOf(p),
      sentSource: playlistSourceOf(PlaylistSource.values.byName(a[0])),
      sentOwner:
          _opt(a[1]) == null ? null : Uint16List.fromList(a[1].codeUnits),
      signedOutSince: a[2] == 'true',
      landed: landed,
    ),
    error: landed ? null : 'm',
    remoteId: landed ? 'n' : null,
  );
}

Playlist _read(String status) {
  final List<String> f = status.split(' ');
  return Playlist(
    id: 'x',
    name: 'x',
    source: PlaylistSource.values.byName(f[0]),
    syncState: PlaylistSyncState.values.byName(f[1]),
    lastSyncError: _opt(f[2]),
    remoteId: _opt(f[3]),
    owner: _opt(f[4]),
  );
}

String _written(Playlist p) => '${p.source.name} ${p.syncState.name} '
    '${p.lastSyncError ?? '-'} ${p.remoteId ?? '-'} ${p.owner ?? '-'}';

String? _opt(String field) => field == '-' ? null : field;
