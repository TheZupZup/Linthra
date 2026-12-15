// Runs one scripted case of test/fixtures/playlist_sync_cases.txt: a
// SyncedPlaylistRepository over a Jellyfin and a Subsonic server whose
// answers are held until the script lets them land or fail, a store that
// can refuse a write, and a person creating, renaming, deleting and editing
// playlists, refreshing, signing in and out and moving files in between.
// Used by playlist_sync_cases_test.dart.
import 'dart:async';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:linthra/core/models/playlist.dart';
import 'package:linthra/core/models/track.dart';
import 'package:linthra/core/repositories/local_store_write_exception.dart';
import 'package:linthra/core/repositories/playlist_store.dart';
import 'package:linthra/core/repositories/remote_sync_gateway.dart';
import 'package:linthra/core/repositories/remote_sync_result.dart';
import 'package:linthra/core/services/song_origins.dart';
import 'package:linthra/data/repositories/synced_playlist_repository.dart';

class _Held {
  _Held(this.what);

  final String what;
  final Completer<bool> gate = Completer<bool>();
}

class _ServerList {
  _ServerList(this.id, this.name, this.tracks);

  final String id;
  String name;
  List<String> tracks;
}

class _Server implements RemotePlaylistGateway {
  _Server(this.source, this.scheme, this.trace, this.held,
      {required this.ordered});

  @override
  final PlaylistSource source;
  final String scheme;
  final bool ordered;
  final List<String> trace;
  final List<_Held> held;
  bool connected = true;
  String? account = 'a';
  int ids = 0;
  final List<_ServerList> lists = <_ServerList>[];
  final Set<String> unread = <String>{};

  @override
  bool get isConnected => connected;

  @override
  String? get accountKey => account;

  @override
  bool get pushesRename => ordered;

  @override
  bool get pushesReorder => ordered;

  Future<void> _wait(String what) async {
    trace.add(what);
    final _Held h = _Held(what);
    held.add(h);
    if (!await h.gate.future) throw RemoteSyncException('$what failed');
  }

  @override
  Future<RemotePlaylistListing> fetchPlaylists() async {
    final RemotePlaylistListing answer = RemotePlaylistListing(
      <RemotePlaylistData>[
        for (final _ServerList l in lists)
          RemotePlaylistData(
            remoteId: l.id,
            name: l.name,
            trackUris: List<String>.of(l.tracks),
          ),
      ],
      unread: <String>{...unread},
    );
    await _wait('fetch ${source.name}');
    return answer;
  }

  @override
  Future<String> createRemotePlaylist(
      String name, List<String> trackUris) async {
    await _wait('create ${source.name} $name $trackUris');
    final String id = '${source.name[0]}${++ids}';
    lists.add(_ServerList(id, name, List<String>.of(trackUris)));
    return id;
  }

  @override
  Future<void> syncMembership(
    String remoteId, {
    required List<String> orderedTrackUris,
    required List<String> added,
    required List<String> removed,
  }) async {
    await _wait(
        'sync ${source.name} $remoteId $orderedTrackUris +$added -$removed');
    for (final _ServerList l
        in lists.where((_ServerList l) => l.id == remoteId)) {
      l.tracks = ordered
          ? List<String>.of(orderedTrackUris)
          : <String>[
              for (final String t in l.tracks)
                if (!removed.contains(t)) t,
              ...added,
            ];
    }
  }

  @override
  Future<void> renameRemote(String remoteId, String name) async {
    await _wait('rename ${source.name} $remoteId $name');
    for (final _ServerList l
        in lists.where((_ServerList l) => l.id == remoteId)) {
      l.name = name;
    }
  }

  @override
  Future<void> deleteRemote(String remoteId) async {
    await _wait('delete ${source.name} $remoteId');
    lists.removeWhere((_ServerList l) => l.id == remoteId);
  }
}

class _Store implements PlaylistStore {
  _Store(this.playlists, this.trace);

  List<Playlist> playlists;
  final List<String> trace;
  int refuse = 0;

  @override
  Future<List<Playlist>> load() async => playlists;

  @override
  Future<void> save(List<Playlist> next) async {
    if (refuse > 0) {
      refuse--;
      trace.add('save refused');
      throw const LocalStoreWriteException(LocalStoreArea.playlists);
    }
    playlists = next;
    trace.add('save ${describeAll(next)}');
  }
}

/// Binds Subsonic songs to the account signed in to the Subsonic server.
class _Origins implements SongOrigins {
  _Origins(this.subsonic);

  final _Server subsonic;

  @override
  bool binds(SongScheme scheme) => scheme == SongScheme.subsonic;

  @override
  String? current(SongScheme scheme) =>
      binds(scheme) && subsonic.connected ? subsonic.account : null;

  @override
  String? legacy(SongScheme scheme) => binds(scheme) ? 'a' : null;

  @override
  Stream<void> get changes => const Stream<void>.empty();
}

String describe(Playlist p) => '{${p.id} ${p.name} ${p.description} '
    '${p.source.name} ${p.remoteId} ${p.trackIds} '
    '${p.createdAt?.millisecondsSinceEpoch} ${p.updatedAt?.millisecondsSinceEpoch} '
    '${p.syncState.name} ${p.lastSyncError} ${p.owner} '
    '${p.entryOrigins.entries.map((MapEntry<String, String> e) => '${e.key}=${e.value}').toList()}}';

String describeAll(List<Playlist> ps) => ps.map(describe).join(' ');

const List<String> _songs = <String>[
  'file:///a.mp3',
  'file:///b.mp3',
  'subsonic:1',
  'subsonic:2',
  'jellyfin:1',
  'jellyfin:2',
  'plex:1',
  '1',
  '2',
  '',
];

String _error(Object e) => e.runtimeType.toString();

/// The script for seed [seed]: what was saved, emitted, sent and answered.
Future<List<String>> runPlaylistCase(int seed) async {
  final Random r = Random(seed);
  T pick<T>(List<T> l) => l[r.nextInt(l.length)];
  final List<String> trace = <String>[];
  final List<_Held> held = <_Held>[];
  final _Server jf = _Server(PlaylistSource.jellyfin, 'jellyfin:', trace, held,
      ordered: false);
  final _Server sub =
      _Server(PlaylistSource.subsonic, 'subsonic:', trace, held, ordered: true);
  final List<_Server> servers = <_Server>[jf, sub];
  List<String> someSongs() => <String>[
        for (int i = 0; i < r.nextInt(4); i++) pick(_songs),
      ];
  for (final _Server s in servers) {
    for (int i = 0; i < r.nextInt(3); i++) {
      s.lists.add(_ServerList('${s.source.name[0]}${++s.ids}', 'S$i', <String>[
        for (final String t in someSongs())
          if (t.startsWith(s.scheme)) t
      ]));
    }
  }
  int clock = 0;
  int ids = 0;
  final List<Playlist> stored = <Playlist>[];
  if (r.nextInt(3) > 0) {
    for (int i = 0; i < r.nextInt(5); i++) {
      final PlaylistSource source = pick(PlaylistSource.values);
      final _Server? s = source == PlaylistSource.local
          ? null
          : servers.firstWhere((_Server s) => s.source == source);
      final String? remoteId = s == null || r.nextInt(4) == 0 || s.lists.isEmpty
          ? null
          : pick(s.lists).id;
      stored.add(Playlist(
        id: 'p$i',
        name: 'P$i',
        description: r.nextBool() ? 'd$i' : null,
        source: source,
        remoteId: remoteId,
        trackIds: someSongs(),
        createdAt: DateTime.fromMillisecondsSinceEpoch(i * 1000),
        updatedAt: DateTime.fromMillisecondsSinceEpoch(i * 1000),
        syncState: source == PlaylistSource.local
            ? PlaylistSyncState.localOnly
            : pick(<PlaylistSyncState>[
                PlaylistSyncState.synced,
                PlaylistSyncState.syncFailed,
                PlaylistSyncState.pendingCreate,
              ]),
        lastSyncError: r.nextInt(4) == 0 ? 'old' : null,
        owner: source == PlaylistSource.local
            ? null
            : pick(<String?>['a', 'b', null]),
        entryOrigins: r.nextBool()
            ? <String, String>{
                'subsonic:1': pick(<String>['a', 'b', ''])
              }
            : const <String, String>{},
      ));
    }
  }
  final _Store store = _Store(stored, trace);
  final bool catalog = r.nextBool();
  final SyncedPlaylistRepository repo = SyncedPlaylistRepository(
    store: store,
    gateways: r.nextInt(5) == 0 ? <RemotePlaylistGateway>[sub] : servers,
    idGenerator: () => 'n${++ids}',
    now: () => DateTime.fromMillisecondsSinceEpoch(1000000 + ++clock),
    origins: _Origins(sub),
    catalogForMigration: !catalog
        ? null
        : () async => <Track>[
              if (r.nextInt(4) > 0) ...<Track>[
                const Track(
                    id: 'file:///a.mp3', title: 'a', uri: 'file:///a.mp3'),
                const Track(id: '1', title: '1', uri: 'subsonic:1'),
                const Track(id: '2', title: '2', uri: 'subsonic:2'),
                const Track(id: '2', title: '2', uri: 'jellyfin:2'),
              ],
            ],
  );
  final StreamSubscription<List<Playlist>> sub$ = repo.playlistsStream.listen(
    (List<Playlist> ps) => trace.add(
        'emit ${ps.map((Playlist p) => '${p.id}:${p.syncState.name}').toList()}'),
    onError: (Object e) => trace.add('stream error ${_error(e)}'),
  );

  void fire(String name, Future<Object?> Function() run) {
    trace.add('> $name');
    run().then(
      (Object? v) => trace.add('< $name ${v ?? ''}'),
      onError: (Object e) => trace.add('< $name threw ${_error(e)}'),
    );
  }

  Future<List<Playlist>> listed() async {
    try {
      return await repo.getAllPlaylists();
    } catch (e) {
      trace.add('list threw ${_error(e)}');
      return const <Playlist>[];
    }
  }

  Future<String?> anyId() async {
    final List<Playlist> all = await listed();
    if (all.isEmpty || r.nextInt(8) == 0) return 'missing';
    return pick(all).id;
  }

  final int steps = 8 + r.nextInt(30);
  for (int step = 0; step < steps; step++) {
    switch (r.nextInt(16)) {
      case 0:
        final PlaylistSource source = pick(PlaylistSource.values);
        final String name = 'N$step';
        fire('create $name ${source.name}', () async {
          final Playlist p = await repo.createPlaylist(name,
              description: r.nextBool() ? 'x' : null, source: source);
          return describe(p);
        });
      case 1:
        final String? id = await anyId();
        final String name = 'R$step';
        final String? description = pick(<String?>[null, '', 'dd']);
        fire('rename $id $name $description', () async {
          await repo.renamePlaylist(id!, name, description: description);
          return null;
        });
      case 2:
        final String? id = await anyId();
        fire('delete $id', () async {
          await repo.deletePlaylist(id!);
          return null;
        });
      case 3:
      case 4:
        final String? id = await anyId();
        final List<String> songs = someSongs();
        fire('add $id $songs', () async {
          await repo.addTracks(id!, songs);
          return null;
        });
      case 5:
        final String? id = await anyId();
        final String song = pick(_songs);
        fire('remove $id $song', () async => await repo.removeTrack(id!, song));
      case 6:
        final String? id = await anyId();
        final String song = pick(_songs);
        final List<int> at = <int>[
          for (int i = 0; i < r.nextInt(3); i++) r.nextInt(5) - 1
        ];
        fire('restore $id $song $at', () async {
          await repo.restoreTrack(id!, song, at);
          return null;
        });
      case 7:
        final String? id = await anyId();
        final int from = r.nextInt(5) - 1;
        final int to = r.nextInt(6) - 1;
        final List<String>? shown = r.nextBool() ? null : someSongs();
        fire('reorder $id $from $to $shown', () async {
          await repo.reorderTracks(id!, from, to, shown: shown);
          return null;
        });
      case 8:
        final String? id = await anyId();
        final PlaylistSyncState state = pick(PlaylistSyncState.values);
        fire('mark $id ${state.name}', () async {
          await repo.markSyncState(id!, state,
              error: r.nextBool() ? 'e' : null);
          return null;
        });
      case 9:
        final PlaylistSource? source =
            pick(<PlaylistSource?>[null, null, ...PlaylistSource.values]);
        fire('refresh ${source?.name}', () async {
          final PlaylistSyncResult result =
              await repo.refreshFromRemote(source: source);
          return '${result.outcome.name} ${result.playlistCount}';
        });
      case 10:
        final PlaylistSource? source = pick(<PlaylistSource?>[
          null,
          PlaylistSource.jellyfin,
          PlaylistSource.subsonic
        ]);
        fire('clear ${source?.name}', () async {
          await repo.clearRemote(source: source);
          return null;
        });
      case 11:
        final String from = pick(_songs);
        final String to = pick(<String>[..._songs, 'file:///c.mp3']);
        fire('move $from $to',
            () async => await repo.reassignTrack(fromUri: from, toUri: to));
      case 12:
      case 13:
        if (held.isNotEmpty) {
          final _Held h = held.removeAt(r.nextInt(held.length));
          final bool land = r.nextInt(4) > 0;
          trace.add('${land ? 'land' : 'fail'} ${h.what}');
          h.gate.complete(land);
        }
      case 14:
        final _Server s = pick(servers);
        switch (r.nextInt(5)) {
          case 0:
            s.connected = !s.connected;
          case 1:
            s.account = pick(<String?>['a', 'b', null]);
          case 2:
            s.lists.add(_ServerList(
                '${s.source.name[0]}${++s.ids}', 'S$step', <String>[]));
          case 3:
            if (s.lists.isNotEmpty) s.lists.removeAt(r.nextInt(s.lists.length));
          default:
            if (s.lists.isNotEmpty) {
              final _ServerList l = pick(s.lists);
              if (r.nextBool()) {
                s.unread.contains(l.id)
                    ? s.unread.remove(l.id)
                    : s.unread.add(l.id);
              } else {
                l.tracks = <String>[...l.tracks, '${s.scheme}${r.nextInt(3)}'];
              }
            }
        }
        trace.add('server ${s.source.name} ${s.connected} ${s.account} '
            '${s.lists.map((_ServerList l) => '${l.id}:${l.name}:${l.tracks}').toList()} ${s.unread}');
      default:
        store.refuse = 1 + r.nextInt(2);
        trace.add('store refuses ${store.refuse}');
    }
    await pumpEventQueue(times: r.nextInt(30));
  }
  store.refuse = 0;
  for (int round = 0; round < 80 && held.isNotEmpty; round++) {
    final _Held h = held.removeAt(0);
    trace.add('land ${h.what}');
    h.gate.complete(true);
    await pumpEventQueue();
  }
  await pumpEventQueue();
  trace.add('end ${describeAll(store.playlists)}');
  final List<Playlist> all = await listed();
  trace.add('repo ${describeAll(all)}');
  trace.add('here ${all.map((Playlist p) => repo.entriesHere(p)).toList()}');
  await sub$.cancel();
  await repo.dispose();
  return trace;
}
