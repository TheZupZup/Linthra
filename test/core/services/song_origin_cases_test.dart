import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:linthra/core/models/play_history.dart';
import 'package:linthra/core/models/playlist.dart';
import 'package:linthra/core/repositories/song_origin_legacy_store.dart';
import 'package:linthra/core/services/song_origins.dart';
import 'package:linthra/data/repositories/default_play_history_repository.dart';
import 'package:linthra/data/repositories/in_memory_play_history_store.dart';
import 'package:linthra/data/repositories/in_memory_playlist_store.dart';
import 'package:linthra/data/repositories/synced_playlist_repository.dart';

/// Replays test/fixtures/song_origin_cases.txt, recorded from the Dart song
/// origin rules before they moved to the Rust core
/// (native/linthra_core/src/song_origins.rs, which replays it too), through
/// what the app calls: the playlist repository, the play history
/// repository, [SessionSongOrigins] and the batch helpers.
void main() {
  final List<List<String>> cases = <List<String>>[
    for (final String line
        in File('test/fixtures/song_origin_cases.txt').readAsLinesSync())
      if (line.isNotEmpty && !line.startsWith('#')) line.split('\t'),
  ];

  List<List<String>> of(String kind) =>
      cases.where((List<String> f) => f.first == kind).toList();

  test('every recorded reference answers the same', () {
    final List<List<String>> refs = of('ref');
    expect(refs, hasLength(greaterThanOrEqualTo(6000)));
    for (final List<String> f in refs) {
      final String line = f.join('\t');
      final _View view = _View.parse(f[1]);
      final String uri = _text(f[2])!;
      final String? origin = _text(f[3]);
      expect(_schemeOf(uri), _text(f[4]), reason: 'scheme: $line');
      expect(
        songRefsBound(view, <String>[uri]).isNotEmpty,
        _flag(f[5]),
        reason: 'binds: $line',
      );
      expect(
        songRefsHereFrom(view, <String>[uri], origin).isNotEmpty,
        _flag(f[6]),
        reason: 'matches: $line',
      );
      expect(
        songOriginsToRecord(view, <String>[uri]),
        <String?>[_text(f[7])],
        reason: 'to record: $line',
      );
      expect(
        songHistoryKeyToRecord(view, uri),
        _text(f[8]),
        reason: 'counted: $line',
      );
      // A key recorded with any origin, and the uri itself read as a stored
      // key, split as before: checked through a view that binds nothing,
      // where every stored key counts for its uri.
      final ({String uri, String? origin}) split = _splitOf(f[10]);
      expect(
        songHistoryHere(const UnboundSongOrigins(), <String>[_text(f[9])!])
            .single
            .uri,
        uri.contains('\u0000') ? uri.substring(0, uri.indexOf('\u0000')) : uri,
        reason: 'key: $line',
      );
      expect(
        songHistoryHere(const UnboundSongOrigins(), <String>[uri]).single.uri,
        split.uri,
        reason: 'split: $line',
      );
    }
  });

  test('every recorded history shows the same', () async {
    final List<List<String>> histories = of('history');
    expect(histories, hasLength(greaterThanOrEqualTo(1500)));
    final DateTime t0 = DateTime(2026, 10, 1);
    for (final List<String> f in histories) {
      final List<String> keys = _texts(f[2]);
      final List<(int, int)> plays = _stats(f[3]);
      final DefaultPlayHistoryRepository repo = DefaultPlayHistoryRepository(
        store: InMemoryPlayHistoryStore(PlayHistory(
          stats: <String, TrackPlayStats>{
            for (int i = 0; i < keys.length; i++)
              keys[i]: TrackPlayStats(
                playCount: plays[i].$1,
                lastPlayedAt: t0.add(Duration(minutes: plays[i].$2)),
              ),
          },
        )),
        origins: _View.parse(f[1]),
      );
      final PlayHistory seen = await repo.historyStream.first;
      await repo.dispose();
      final String line = f.join('\t');
      expect(seen.stats.keys.toList(), _texts(f[4]), reason: line);
      expect(
        <(int, int)>[
          for (final TrackPlayStats s in seen.stats.values)
            (s.playCount, s.lastPlayedAt.difference(t0).inMinutes),
        ],
        _stats(f[5]),
        reason: line,
      );
    }
  });

  test('every recorded playlist shows and records the same', () async {
    final List<List<String>> playlists = of('playlist');
    expect(playlists, hasLength(greaterThanOrEqualTo(1500)));
    for (final List<String> f in playlists) {
      final String line = f.join('\t');
      final _View view = _View.parse(f[1]);
      final bool synced = _flag(f[2]);
      final List<String> songs = _texts(f[4]);
      final SyncedPlaylistRepository repo = SyncedPlaylistRepository(
        store: InMemoryPlaylistStore(),
        origins: view,
      );
      final List<String> here = repo.entriesHere(Playlist(
        id: 'p',
        name: 'p',
        source: synced ? PlaylistSource.subsonic : PlaylistSource.local,
        remoteId: synced ? 'r' : null,
        owner: synced ? _text(f[3]) : null,
        trackIds: songs,
        entryOrigins: synced ? const <String, String>{} : _map(f[5])!,
      ));
      await repo.dispose();
      expect(
        here,
        <String>[for (final int at in _positions(f[6])) songs[at]],
        reason: 'here: $line',
      );
      final List<String?> recorded = songOriginsToRecord(view, songs);
      expect(
        <String, String>{
          for (int i = 0; i < songs.length; i++)
            if (recorded[i] case final String origin) songs[i]: origin,
        }.entries.map((MapEntry<String, String> e) => (e.key, e.value)),
        _map(f[7])!
            .entries
            .map((MapEntry<String, String> e) => (e.key, e.value)),
        reason: 'recorded for an add: $line',
      );
      expect(
        songRefsBound(view, songs),
        _positions(f[8]),
        reason: 'bound: $line',
      );
    }
  });

  test('every recorded settlement settles, saves and asks the same', () async {
    final List<List<String>> settles = of('settle');
    expect(settles, hasLength(greaterThanOrEqualTo(900)));
    for (final List<String> f in settles) {
      final String line = f.join('\t');
      final List<String?> signedIn = f[2].split(',').map(_text).toList();
      final List<bool> failed = f[3].split(',').map(_flag).toList();
      final List<String> asked = <String>[];
      final _Store store = _Store(_map(f[1]));
      final SessionSongOrigins origins = SessionSongOrigins(
        signedIn: (SongScheme s) {
          asked.add('in:${_prefix(s)}');
          return signedIn[s.index];
        },
        restoreFailed: (SongScheme s) {
          asked.add('failed:${_prefix(s)}');
          return failed[s.index];
        },
        legacyStore: store,
      );
      await origins.settleLegacy();
      await origins.close();
      final Map<String, String>? saved = _map(f[4]);
      expect(
        store.written?.entries
            .map((MapEntry<String, String> e) => (e.key, e.value))
            .toList(),
        saved?.entries
            .map((MapEntry<String, String> e) => (e.key, e.value))
            .toList(),
        reason: 'saved: $line',
      );
      expect(
        <String?>[
          origins.legacy(SongScheme.subsonic),
          origins.legacy(SongScheme.plex),
        ],
        f[5].split(',').map(_text).toList(),
        reason: 'legacy: $line',
      );
      expect(asked.join(' '), f[6], reason: 'asked: $line');
    }
  });
}

String _prefix(SongScheme s) => switch (s) {
      SongScheme.subsonic => 'subsonic:',
      SongScheme.plex => 'plex:',
    };

/// The bound scheme [uri] belongs to, asked of views that bind one each.
String? _schemeOf(String uri) {
  for (final SongScheme s in SongScheme.values) {
    if (songRefsBound(_View.only(s), <String>[uri]).isNotEmpty) {
      return _prefix(s);
    }
  }
  return null;
}

/// `-` is null, otherwise `'` then the text, `\\` a backslash and `\0` a NUL.
String? _text(String field) {
  if (field == '-') return null;
  expect(field.startsWith("'"), isTrue, reason: field);
  final StringBuffer out = StringBuffer();
  for (int i = 1; i < field.length; i++) {
    final String c = field[i];
    if (c != r'\') {
      out.write(c);
      continue;
    }
    final String next = field[++i];
    out.write(next == '0' ? '\u0000' : next);
  }
  return out.toString();
}

List<String> _texts(String field) => field.isEmpty
    ? <String>[]
    : field.split('|').map((s) => _text(s)!).toList();

Map<String, String>? _map(String field) => switch (field) {
      '-' => null,
      '{}' => <String, String>{},
      _ => <String, String>{
          for (final String pair in field.split('|'))
            _text(pair.split('=')[0])!: _text(pair.split('=')[1])!,
        },
    };

({String uri, String? origin}) _splitOf(String field) {
  final List<String> parts = field.split('|');
  return (uri: _text(parts[0])!, origin: _text(parts[1]));
}

bool _flag(String field) => switch (field) {
      'y' => true,
      'n' => false,
      _ => throw FormatException('bad flag', field),
    };

List<int> _positions(String field) =>
    field.isEmpty ? <int>[] : field.split(' ').map(int.parse).toList();

List<(int, int)> _stats(String field) => field.isEmpty
    ? <(int, int)>[]
    : <(int, int)>[
        for (final String s in field.split(' '))
          (int.parse(s.split(':')[0]), int.parse(s.split(':')[1])),
      ];

/// A recorded view: each scheme's binds, current and legacy.
class _View implements SongOrigins {
  _View(this._binds, this._current, this._legacy);

  factory _View.parse(String field) {
    final List<String> f = field.split(',');
    return _View(
      <bool>[_flag(f[0]), _flag(f[3])],
      <String?>[_text(f[1]), _text(f[4])],
      <String?>[_text(f[2]), _text(f[5])],
    );
  }

  factory _View.only(SongScheme scheme) => _View(
        <bool>[for (final SongScheme s in SongScheme.values) s == scheme],
        <String?>[null, null],
        <String?>[null, null],
      );

  final List<bool> _binds;
  final List<String?> _current;
  final List<String?> _legacy;

  @override
  bool binds(SongScheme scheme) => _binds[scheme.index];

  @override
  String? current(SongScheme scheme) => _current[scheme.index];

  @override
  String? legacy(SongScheme scheme) => _legacy[scheme.index];

  @override
  Stream<void> get changes => const Stream<void>.empty();
}

/// A legacy record holding [stored] (null: unreadable), keeping what was
/// written.
class _Store implements SongOriginLegacyStore {
  _Store(this.stored);

  final Map<String, String>? stored;
  Map<String, String>? written;

  @override
  Future<Map<String, String>> read() async {
    final Map<String, String>? s = stored;
    if (s == null) throw StateError('unreadable');
    return <String, String>{...s};
  }

  @override
  Future<void> write(Map<String, String> settled) async {
    written = <String, String>{...settled};
  }
}
