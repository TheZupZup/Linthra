// Pre-caches share the downloads' few places, after them. One that had to
// wait is dropped once the queue no longer leads to it, before it costs data.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:linthra/core/models/playback_source.dart';
import 'package:linthra/core/models/playback_state.dart';
import 'package:linthra/core/models/track.dart';
import 'package:linthra/core/services/connectivity_service.dart';
import 'package:linthra/core/services/download_scheduler.dart';
import 'package:linthra/core/services/remote_track_downloader.dart';
import 'package:linthra/data/repositories/cache_download_repository.dart';
import 'package:linthra/data/repositories/in_memory_download_preferences.dart';
import 'package:linthra/data/repositories/in_memory_download_store.dart';
import 'package:linthra/data/repositories/in_memory_offline_file_store.dart';

class _Wifi implements ConnectivityService {
  @override
  Stream<NetworkStatus> get statusStream => const Stream<NetworkStatus>.empty();

  @override
  Future<NetworkStatus> currentStatus() async => NetworkStatus.wifi;
}

/// Bodies the test sends by hand.
class _Server implements RemoteTrackDownloader {
  final Map<String, StreamController<List<int>>> bodies =
      <String, StreamController<List<int>>>{};

  @override
  bool isRemote(Track track) => true;

  @override
  Future<RemoteTrackData> fetch(
    Track track, {
    void Function(int received, int? total)? onProgress,
  }) async {
    final StreamController<List<int>> body =
        bodies[track.id] = StreamController<List<int>>();
    return RemoteTrackData.streamed(body: body.stream, fileExtension: 'mp3');
  }
}

Track _song(String id) => Track(id: id, title: id, uri: 'jellyfin:$id');

Future<void> _settle() async {
  for (int i = 0; i < 30; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  late _Server server;
  late InMemoryDownloadStore store;
  late StreamController<PlaybackState> player;
  late CacheDownloadRepository repository;

  setUp(() {
    server = _Server();
    store = InMemoryDownloadStore();
    player = StreamController<PlaybackState>();
    final DownloadScheduler scheduler = DownloadScheduler(maxConcurrent: 1)
      ..follow(player.stream);
    repository = CacheDownloadRepository(
      store: store,
      files: InMemoryOfflineFileStore(),
      downloader: server,
      connectivity: _Wifi(),
      preferences: InMemoryDownloadPreferences(),
      scheduler: scheduler,
    );
    addTearDown(repository.dispose);
  });

  Future<List<String>> saved() async => <String>[
        for (final cached in await store.loadDownloads()) cached.trackId,
      ];

  test('a pre-cache waits for the download, then is fetched', () async {
    final Future<void> download = repository.requestDownload(_song('asked'));
    await _settle();
    final Future<void> warm = repository.prefetch(_song('next'));
    await _settle();
    expect(server.bodies.keys, <String>['asked']);

    server.bodies['asked']!.add(<int>[1, 2, 3]);
    unawaited(server.bodies['asked']!.close());
    await download;
    await _settle();
    server.bodies['next']!.add(<int>[4, 5]);
    unawaited(server.bodies['next']!.close());
    await warm;
    expect(await saved(), <String>['asked', 'next']);
  });

  test('one the queue moved away from while it waited is never fetched',
      () async {
    final Future<void> download = repository.requestDownload(_song('asked'));
    await _settle();
    bool ahead = true;
    final Future<void> warm =
        repository.prefetch(_song('next'), isStillAhead: () => ahead);
    await _settle();
    ahead = false;

    unawaited(server.bodies['asked']!.close());
    await download;
    await warm;
    expect(server.bodies.keys, <String>['asked']);
  });

  group('one stopped halfway for playback', () {
    const PlaybackState buffering = PlaybackState(
      status: PlaybackStatus.buffering,
      currentTrack: Track(id: 'now', title: 'now', uri: 'jellyfin:now'),
      source: PlaybackSource.streamingDirect,
    );
    final PlaybackState playing =
        buffering.copyWith(status: PlaybackStatus.playing);
    late bool ahead;
    late Future<void> warm;
    late StreamController<List<int>> body;

    setUp(() async {
      ahead = true;
      warm = repository.prefetch(_song('next'), isStillAhead: () => ahead);
      await _settle();
      body = server.bodies['next']!;
      player.add(buffering);
      await _settle();
      body.add(<int>[1]);
      await _settle();
      expect(body.isPaused, isTrue);
    });

    test('goes on where it was', () async {
      player.add(playing);
      await _settle();
      expect(body.isPaused, isFalse);
      body.add(<int>[2]);
      unawaited(body.close());
      await warm;
      expect((await store.loadDownloads()).single.sizeBytes, 2);
    });

    test('lets go of the server when it is not next any more', () async {
      ahead = false;
      player.add(playing);
      await warm;
      expect(body.hasListener, isFalse);
      expect(await saved(), isEmpty);
    });
  });
}
