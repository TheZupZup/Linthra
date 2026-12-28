import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linthra/core/models/track.dart';
import 'package:linthra/core/repositories/download_repository.dart';
import 'package:linthra/core/repositories/download_store.dart';
import 'package:linthra/core/repositories/offline_file_store.dart';
import 'package:linthra/core/services/connectivity_service.dart';
import 'package:linthra/core/services/remote_track_downloader.dart';
import 'package:linthra/data/repositories/cache_download_repository.dart';
import 'package:linthra/data/repositories/download_repository_provider.dart';
import 'package:linthra/data/repositories/file_system_offline_file_store.dart';
import 'package:linthra/data/repositories/in_memory_download_preferences.dart';
import 'package:linthra/data/repositories/in_memory_download_store.dart';
import 'package:linthra/data/repositories/in_memory_offline_file_store.dart';
import 'package:linthra/features/downloads/download_providers.dart';

// What happens when the device runs out of space, or the cache limit is
// lowered. Which copy goes when is tested in the Rust core
// (native/linthra_core/src/download_ledger_test.rs); these are the files, the
// records, the streams and what the listener is told.

const int _mb = 1024 * 1024;

class _Wifi implements ConnectivityService {
  @override
  Stream<NetworkStatus> get statusStream => const Stream<NetworkStatus>.empty();

  @override
  Future<NetworkStatus> currentStatus() async => NetworkStatus.wifi;
}

/// A disk whose free space is what the test says, less what is written here.
class _SmallDisk extends InMemoryOfflineFileStore implements OfflineDisk {
  int? free;
  int asked = 0;
  int sweeps = 0;
  int drafts = 0;
  final List<String> deleted = <String>[];

  /// What the sweep finds to delete.
  int leftovers = 0;

  @override
  Future<int?> freeBytes() async {
    asked++;
    return free;
  }

  @override
  Future<void> removeLeftovers() async {
    sweeps++;
    free = free! + leftovers;
    leftovers = 0;
  }

  @override
  Future<OfflineFileDraft> createDraft(String trackId) {
    drafts++;
    return super.createDraft(trackId);
  }

  @override
  Future<void> delete(String fileName) {
    deleted.add(fileName);
    return super.delete(fileName);
  }
}

/// Sends [chunks] megabytes for every song, one at a time.
class _Server implements RemoteTrackDownloader {
  int chunks = 1;
  bool saysLength = true;
  int fetches = 0;
  int sent = 0;
  int stopped = 0;
  void Function(int sent)? onChunk;

  @override
  bool isRemote(Track track) => track.uri.startsWith('jellyfin:');

  @override
  Future<RemoteTrackData> fetch(
    Track track, {
    void Function(int received, int? total)? onProgress,
  }) async {
    fetches++;
    return RemoteTrackData.streamed(
      body: _body(),
      length: saysLength ? chunks * _mb : null,
      fileExtension: 'mp3',
    );
  }

  Stream<List<int>> _body() async* {
    bool whole = false;
    try {
      yield* _chunks();
      whole = true;
    } finally {
      if (!whole) stopped++;
    }
  }

  Stream<List<int>> _chunks() async* {
    for (int i = 0; i < chunks; i++) {
      sent++;
      onChunk?.call(sent);
      yield Uint8List(_mb);
    }
  }
}

Track _song(String id) => Track(id: id, title: id, uri: 'jellyfin:$id');

void main() {
  late _SmallDisk disk;
  late _Server server;
  late InMemoryDownloadStore records;
  late InMemoryDownloadPreferences preferences;
  Track? playing;

  setUp(() {
    disk = _SmallDisk()..free = 10000 * _mb;
    server = _Server();
    records = InMemoryDownloadStore();
    preferences = InMemoryDownloadPreferences();
    playing = null;
  });

  CacheDownloadRepository build({OfflineFileStore? files}) {
    final CacheDownloadRepository repository = CacheDownloadRepository(
      store: records,
      files: files ?? disk,
      downloader: server,
      connectivity: _Wifi(),
      preferences: preferences,
      currentlyPlayingTrack: () => playing,
    );
    addTearDown(repository.dispose);
    return repository;
  }

  Future<Set<String>> recorded() async => <String>{
        for (final CachedTrack t in await records.loadDownloads()) t.trackId,
      };

  final Matcher deviceFull = throwsA(
    isA<CacheStorageException>().having(
      (CacheStorageException e) => e.fault,
      'fault',
      CacheStorageFault.deviceFull,
    ),
  );

  group('a nearly full device', () {
    test('takes a download in once pre-cached songs made room', () async {
      final CacheDownloadRepository repository = build();
      await repository.requestDownload(_song('mine'));
      server.chunks = 10;
      await repository.prefetch(_song('old'));
      expect(await recorded(), <String>{'mine', 'old'});

      disk.free = 105 * _mb;
      await repository.requestDownload(_song('new'));

      expect(disk.deleted, <String>['jellyfin_old.mp3']);
      expect(await recorded(), <String>{'mine', 'new'});
      expect(await repository.statusFor('new'), DownloadStatus.downloaded);
    });

    test('looks for leftovers before it takes anything else', () async {
      final CacheDownloadRepository repository = build();
      await repository.prefetch(_song('old'));
      disk
        ..free = 100 * _mb
        ..leftovers = 50 * _mb;

      await repository.requestDownload(_song('new'));

      expect(disk.sweeps, 1);
      expect(disk.deleted, isEmpty);
      expect(await recorded(), <String>{'old', 'new'});
    });

    test('refuses before the song is sent, and keeps every download', () async {
      final CacheDownloadRepository repository = build();
      await repository.requestDownload(_song('mine'));
      final int drafts = disk.drafts;
      disk.free = 100 * _mb;

      await expectLater(repository.requestDownload(_song('new')), deviceFull);

      // Its body was closed, not left open.
      expect(server.stopped, 1);
      expect(disk.drafts, drafts);
      expect(disk.deleted, isEmpty);
      expect(await recorded(), <String>{'mine'});
      expect(await repository.statusFor('new'), DownloadStatus.notDownloaded);
      // Space came back: asking again is all it takes.
      disk.free = 1000 * _mb;
      await repository.requestDownload(_song('new'));
      expect(await repository.statusFor('new'), DownloadStatus.downloaded);
    });

    test('stops a song something else leaves no room for on the way', () async {
      final CacheDownloadRepository repository = build();
      server
        ..chunks = 60
        ..onChunk = (int sent) {
          if (sent == 20) disk.free = 50 * _mb;
        };

      await expectLater(repository.requestDownload(_song('new')), deviceFull);

      // Noticed at the next look, not at the end.
      expect(server.sent, lessThanOrEqualTo(33));
      expect(await recorded(), isEmpty);
    });

    test('looks only every few megabytes', () async {
      final CacheDownloadRepository repository = build();
      server.chunks = 60;
      await repository.requestDownload(_song('new'));
      expect(disk.asked, 4);
    });

    test('is not warmed for the queue at all', () async {
      final CacheDownloadRepository repository = build();
      disk.free = 400 * _mb;
      await repository.prefetch(_song('next'));
      expect(server.fetches, 0);
      expect(await recorded(), isEmpty);
    });

    test('that never says how much is free downloads as before', () async {
      final CacheDownloadRepository repository = build();
      disk.free = null;
      server.saysLength = false;
      await repository.requestDownload(_song('new'));
      await repository.prefetch(_song('next'));
      expect(await recorded(), <String>{'new', 'next'});
    });

    test('says so when a write is what finds out', () async {
      final Directory dir = await Directory.systemTemp.createTemp('linthra_');
      addTearDown(() => dir.delete(recursive: true));
      for (final OfflineFaults faults in const <OfflineFaults>[
        OfflineFaults(shortWrites: false, failAfterWrites: 0, failFlush: false),
        OfflineFaults(shortWrites: false, failFlush: true),
      ]) {
        final CacheDownloadRepository repository = build(
          files: FileSystemOfflineFileStore(
            directory: () async => dir,
            faults: faults,
          ),
        );
        await expectLater(
          repository.requestDownload(_song('new')),
          deviceFull,
        );
        expect(dir.listSync(), isEmpty);
        expect(await repository.statusFor('new'), DownloadStatus.notDownloaded);
      }
    });
  });

  test('the real store sweeps a temp file nothing writes', () async {
    final Directory dir = await Directory.systemTemp.createTemp('linthra_');
    addTearDown(() => dir.delete(recursive: true));
    final FileSystemOfflineFileStore store =
        FileSystemOfflineFileStore(directory: () async => dir);
    final File leftover = File('${dir.path}/song.1.part')
      ..writeAsBytesSync(<int>[1])
      ..setLastModifiedSync(DateTime.now().subtract(const Duration(hours: 1)));
    final OfflineFileDraft draft = await store.createDraft('t');

    await store.removeLeftovers();

    expect(leftover.existsSync(), isFalse);
    expect(dir.listSync(), hasLength(1));
    expect(await store.freeBytes(), greaterThan(0));
    await draft.discard();
  });

  group('a lower cache limit', () {
    // The smallest limit there is, so what is cached is bigger than it.
    const int lowest = 256;

    test('removes pre-cached songs right away, and no download', () async {
      final CacheDownloadRepository repository = build();
      final ProviderContainer container = ProviderContainer(
        overrides: <Override>[
          offlineCacheManagerProvider.overrideWithValue(repository),
          downloadPreferencesProvider.overrideWithValue(preferences),
        ],
      );
      addTearDown(container.dispose);
      server.chunks = 90;
      await repository.requestDownload(_song('mine'));
      for (final String id in <String>['a', 'b', 'playing', 'next']) {
        await repository.prefetch(
          _song(id),
          keep: <Track>[_song('next')],
        );
      }
      playing = _song('playing');

      await container
          .read(maxCacheBytesControllerProvider.notifier)
          .setLimit(lowest * _mb);

      expect(await preferences.maxCacheBytes(), lowest * _mb);
      expect(
        disk.deleted,
        <String>['jellyfin_a.mp3', 'jellyfin_b.mp3'],
      );
      expect(await recorded(), <String>{'mine', 'playing', 'next'});
      expect(
        (await repository.cacheSnapshot()).usedBytes,
        3 * 90 * _mb,
      );
    });

    test('leaves everything alone while it still fits', () async {
      final CacheDownloadRepository repository = build();
      await repository.prefetch(_song('a'));
      await preferences.setMaxCacheBytes(lowest * _mb);
      await repository.trimToLimit();
      expect(disk.deleted, isEmpty);
    });
  });
}
