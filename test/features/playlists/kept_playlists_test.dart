import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show setEquals;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linthra/core/models/playlist.dart';
import 'package:linthra/core/models/track.dart';
import 'package:linthra/core/platform/host_platform.dart';
import 'package:linthra/core/repositories/download_repository.dart';
import 'package:linthra/core/repositories/download_store.dart';
import 'package:linthra/core/repositories/local_store_write_exception.dart';
import 'package:linthra/core/repositories/playlist_repository.dart';
import 'package:linthra/core/services/connectivity_service.dart';
import 'package:linthra/core/services/remote_track_downloader.dart';
import 'package:linthra/data/repositories/download_repository_provider.dart';
import 'package:linthra/data/repositories/host_platform_provider.dart';
import 'package:linthra/data/repositories/in_memory_download_store.dart';
import 'package:linthra/data/repositories/in_memory_kept_playlists_store.dart';
import 'package:linthra/data/repositories/in_memory_offline_file_store.dart';
import 'package:linthra/data/repositories/kept_playlists_store_provider.dart';
import 'package:linthra/data/repositories/music_library_repository_provider.dart';
import 'package:linthra/data/repositories/playlist_repository_provider.dart';
import 'package:linthra/features/downloads/download_providers.dart';
import 'package:linthra/features/playlists/kept_playlists.dart';

import '../library/fake_music_library_repository.dart';

// The keeper over the real download repository (its ledger, its limit, its
// pins), with a server and a network the test drives.

Track _song(String id) =>
    Track(id: id, title: id, uri: 'jellyfin:$id', artistName: 'Someone');

const int _megabyte = 1024 * 1024;

class _Network implements ConnectivityService {
  NetworkStatus status = NetworkStatus.wifi;
  final StreamController<NetworkStatus> _changes =
      StreamController<NetworkStatus>.broadcast();

  void becomes(NetworkStatus next) {
    status = next;
    _changes.add(next);
  }

  @override
  Stream<NetworkStatus> get statusStream => _changes.stream;

  @override
  Future<NetworkStatus> currentStatus() async => status;
}

class _Server implements RemoteTrackDownloader {
  final List<String> asked = <String>[];
  final Set<String> broken = <String>{};
  Completer<void>? hold;
  int size = 10;

  @override
  bool isRemote(Track track) => track.uri.startsWith('jellyfin:');

  @override
  Future<RemoteTrackData> fetch(
    Track track, {
    void Function(int received, int? total)? onProgress,
  }) async {
    asked.add(track.id);
    await hold?.future;
    if (broken.contains(track.id)) throw StateError('unreadable');
    return RemoteTrackData(
      bytes: Uint8List(size)..fillRange(0, size > 100 ? 1 : size, 1),
      fileExtension: 'mp3',
    );
  }
}

/// The playlists on the device, as the test sets them.
class _Playlists implements PlaylistRepository {
  _Playlists(this.now);

  List<Playlist> now;
  final StreamController<List<Playlist>> _changes =
      StreamController<List<Playlist>>.broadcast();

  void become(List<Playlist> next) {
    now = next;
    _changes.add(next);
  }

  @override
  Stream<List<Playlist>> get playlistsStream async* {
    yield now;
    yield* _changes.stream;
  }

  @override
  List<String> entriesHere(Playlist playlist) => playlist.trackIds;

  @override
  Object? noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _RefusingStore extends InMemoryKeptPlaylistsStore {
  bool refuses = false;

  @override
  Future<void> save(String document) async {
    if (refuses) throw const LocalStoreWriteException(LocalStoreArea.playlists);
    await super.save(document);
  }
}

Playlist _mix(List<String> songs) => Playlist(
      id: 'mix',
      name: 'Mix',
      trackIds: <String>[for (final String id in songs) 'jellyfin:$id'],
    );

Playlist _synced(String id, List<String> songs) => Playlist(
      id: id,
      name: 'Synced',
      source: PlaylistSource.jellyfin,
      owner: 'me@home',
      remoteId: '42',
      trackIds: <String>[for (final String id in songs) 'jellyfin:$id'],
    );

void main() {
  late _Network network;
  late _Server server;
  late _Playlists playlists;
  late _RefusingStore marks;
  late InMemoryDownloadStore records;
  late InMemoryOfflineFileStore files;
  late String account;
  late ProviderContainer app;

  ProviderContainer launch() {
    final ProviderContainer container = ProviderContainer(
      overrides: <Override>[
        hostPlatformProvider.overrideWithValue(HostPlatform.android),
        connectivityServiceProvider.overrideWithValue(network),
        remoteTrackDownloaderProvider.overrideWithValue(server),
        downloadStoreProvider.overrideWithValue(records),
        offlineFileStoreProvider.overrideWithValue(files),
        downloadAccountScopeProvider.overrideWithValue((_) => account),
        playlistRepositoryProvider.overrideWithValue(playlists),
        keptPlaylistsStoreProvider.overrideWithValue(marks),
        keptPlaylistsProvider.overrideWith(
          () => KeptPlaylistsController(
            settle: const Duration(milliseconds: 5),
          ),
        ),
        musicLibraryRepositoryProvider.overrideWithValue(
          FakeMusicLibraryRepository(
            tracks: <Track>[
              for (final String id in 'abcdefgh'.split('')) _song(id),
              const Track(id: 'l', title: 'l', uri: 'file:///l.mp3'),
            ],
          ),
        ),
      ],
    );
    container.read(keptPlaylistsProvider);
    addTearDown(container.dispose);
    return container;
  }

  setUp(() {
    network = _Network();
    server = _Server();
    playlists = _Playlists(<Playlist>[
      _mix(<String>['a', 'b']),
    ]);
    marks = _RefusingStore();
    records = InMemoryDownloadStore();
    files = InMemoryOfflineFileStore();
    account = 'me@home';
    app = launch();
  });

  KeptPlaylistsController keeper() => app.read(keptPlaylistsProvider.notifier);
  Set<String> kept() => app.read(keptPlaylistsProvider).ids;
  DownloadRepository downloads() => app.read(downloadRepositoryProvider);

  /// Long enough for a look, the downloads it starts and the look after them.
  Future<void> settled() =>
      Future<void>.delayed(const Duration(milliseconds: 100));

  Future<Map<String, CachedTrack>> copies() async => <String, CachedTrack>{
        for (final CachedTrack entry
            in (await app.read(offlineCacheManagerProvider).cacheSnapshot())
                .entries)
          entry.trackId: entry,
      };

  Future<Set<String>> offline() async => (await copies()).keys.toSet();
  Future<Set<String>> pinned() async => <String>{
        for (final CachedTrack copy in (await copies()).values)
          if (copy.pinned) copy.trackId,
      };

  /// Waits for [ids] to be on the device, however slow the machine, and checks
  /// that nothing else follows.
  Future<void> downloaded(Set<String> ids) async {
    final Stopwatch waited = Stopwatch()..start();
    while (!setEquals(await offline(), ids) &&
        waited.elapsed < const Duration(seconds: 10)) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    await settled();
    expect(await offline(), ids);
  }

  test('a ticked playlist is downloaded, and its new songs follow', () async {
    await keeper().keep(playlists.now.single);
    expect(kept(), <String>{'mix'});
    await downloaded(<String>{'a', 'b'});
    expect(await pinned(), <String>{'a', 'b'});

    playlists.become(<Playlist>[
      _mix(<String>['a', 'b', 'c', 'c']),
    ]);
    await downloaded(<String>{'a', 'b', 'c'});
    expect(server.asked, <String>['a', 'b', 'c']);
  });

  test('nothing is downloaded for a playlist nobody ticked', () async {
    playlists.become(<Playlist>[
      _mix(<String>['a', 'b', 'c']),
    ]);
    await settled();
    expect(server.asked, isEmpty);
  });

  test('songs on the device are left alone', () async {
    playlists.become(<Playlist>[
      const Playlist(
        id: 'mix',
        name: 'Mix',
        trackIds: <String>['file:///l.mp3', 'jellyfin:a', 'jellyfin:gone'],
      ),
    ]);
    await keeper().keep(playlists.now.single);
    await downloaded(<String>{'a'});
  });

  test('it is still kept after a restart', () async {
    await keeper().keep(playlists.now.single);
    await settled();
    app.dispose();
    playlists.now = <Playlist>[
      _mix(<String>['a', 'b', 'd']),
    ];
    app = launch();
    await settled();
    expect(kept(), <String>{'mix'});
    expect(await offline(), <String>{'a', 'b', 'd'});
  });

  test('unticking deletes nothing and gives back only its own pins', () async {
    await downloads().requestDownload(_song('b'));
    await app.read(offlineCacheManagerProvider).setPinned(_song('b'), true);
    await keeper().keep(playlists.now.single);
    await settled();
    await keeper().release('mix');
    expect(kept(), isEmpty);
    expect(await offline(), <String>{'a', 'b'});
    expect(await pinned(), <String>{'b'});
  });

  test('unticking while it downloads stops the rest', () async {
    server.hold = Completer<void>();
    playlists.become(<Playlist>[
      _mix('abcdefgh'.split('')),
    ]);
    await keeper().keep(playlists.now.single);
    await settled();
    final int started = server.asked.length;
    expect(started, lessThan(8));
    await keeper().release('mix');
    server.hold!.complete();
    await settled();
    expect(server.asked, hasLength(started));
  });

  test('a removed song is not downloaded again, unless by hand', () async {
    await keeper().keep(playlists.now.single);
    await settled();
    await keeper().removeByHand(_song('a'));
    await downloaded(<String>{'b'});

    // Not after a restart either.
    app.dispose();
    app = launch();
    await downloaded(<String>{'b'});

    await downloads().requestDownload(_song('a'));
    await settled();
    expect(await pinned(), <String>{'a', 'b'});
  });

  test('canceling one song leaves the others downloading', () async {
    server.hold = Completer<void>();
    playlists.become(<Playlist>[
      _mix('abcdefgh'.split('')),
    ]);
    await keeper().keep(playlists.now.single);
    await settled();
    await keeper().removeByHand(_song('a'));
    await keeper().removeByHand(_song('h'));
    server.hold!.complete();
    await settled();
    await settled();
    expect(await offline(), 'bcdefg'.split('').toSet());
  });

  test('clearing every download stops keeping playlists', () async {
    await keeper().keep(playlists.now.single);
    await settled();
    await keeper().releaseAll();
    await app.read(offlineCacheManagerProvider).clearAll();
    await settled();
    expect(kept(), isEmpty);
    expect(await offline(), isEmpty);
    app.dispose();
    app = launch();
    await settled();
    expect(await offline(), isEmpty);
  });

  test('on mobile data it waits for Wi-Fi', () async {
    network.status = NetworkStatus.mobile;
    await keeper().keep(playlists.now.single);
    await settled();
    expect(server.asked, isEmpty);
    network.becomes(NetworkStatus.wifi);
    await downloaded(<String>{'a', 'b'});
  });

  test('a song that fails is asked for again when the network is back',
      () async {
    server.broken.add('a');
    await keeper().keep(playlists.now.single);
    await settled();
    await settled();
    expect(server.asked, <String>['a', 'b']);
    server.broken.clear();
    network
      ..becomes(NetworkStatus.offline)
      ..becomes(NetworkStatus.wifi);
    await downloaded(<String>{'a', 'b'});
  });

  test('a full cache keeps what the listener downloaded and says so', () async {
    server.size = 100 * _megabyte;
    await app
        .read(maxCacheBytesControllerProvider.notifier)
        .setLimit(256 * _megabyte);
    await downloads().requestDownload(_song('h'));
    playlists.become(<Playlist>[
      _mix(<String>['a', 'b', 'c']),
    ]);
    await keeper().keep(playlists.now.single);
    await settled();
    await downloaded(<String>{'h', 'a'});
    expect(app.read(keptPlaylistsProvider).outOfSpace, isTrue);
    final int asked = server.asked.length;
    await settled();
    expect(server.asked, hasLength(asked), reason: 'not in a loop');
  });

  test('a server playlist is kept again after signing out and in', () async {
    playlists.become(<Playlist>[
      _synced('one', <String>['a', 'b']),
    ]);
    await keeper().keep(playlists.now.single);
    await settled();
    account = '';
    playlists.become(const <Playlist>[]);
    await downloaded(<String>{'a', 'b'});
    account = 'me@home';
    playlists.become(<Playlist>[
      _synced('two', <String>['a', 'b', 'c']),
    ]);
    await settled();
    expect(kept(), <String>{'two'});
    expect(await offline(), <String>{'a', 'b', 'c'});
  });

  test('an account change stops the downloads asked for before it', () async {
    server.hold = Completer<void>();
    playlists.become(<Playlist>[
      _synced('one', 'abcdefgh'.split('')),
    ]);
    await keeper().keep(playlists.now.single);
    await settled();
    final int started = server.asked.length;
    account = 'someone@else';
    playlists.become(const <Playlist>[]);
    server.hold!.complete();
    await settled();
    expect(server.asked, hasLength(started));
  });

  test('a tick that could not be saved is undone', () async {
    marks.refuses = true;
    await expectLater(
      keeper().keep(playlists.now.single),
      throwsA(isA<LocalStoreWriteException>()),
    );
    expect(kept(), isEmpty);
    await settled();
    expect(server.asked, isEmpty);

    marks.refuses = false;
    await keeper().keep(playlists.now.single);
    await settled();
    marks.refuses = true;
    await expectLater(
      keeper().release('mix'),
      throwsA(isA<LocalStoreWriteException>()),
    );
    expect(kept(), <String>{'mix'});
    expect(await pinned(), <String>{'a', 'b'});
  });

  test('damaged marks keep nothing and can be replaced', () async {
    app.dispose();
    marks.document = '{"broken';
    app = launch();
    await settled();
    expect(kept(), isEmpty);
    await keeper().keep(playlists.now.single);
    await downloaded(<String>{'a', 'b'});
  });

  test('closing mid-download leaves nothing running', () async {
    server.hold = Completer<void>();
    await keeper().keep(playlists.now.single);
    await settled();
    app.dispose();
    server.hold!.complete();
    await settled();
    app = launch();
  });
}
