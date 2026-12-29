import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linthra/core/models/track.dart';
import 'package:linthra/core/native/linthra_bridge.dart';
import 'package:linthra/core/repositories/download_repository.dart';
import 'package:linthra/core/repositories/download_store.dart';
import 'package:linthra/core/repositories/offline_file_store.dart';
import 'package:linthra/core/services/connectivity_service.dart';
import 'package:linthra/core/services/remote_track_downloader.dart';
import 'package:linthra/data/repositories/download_repository_provider.dart';
import 'package:linthra/data/repositories/in_memory_download_store.dart';
import 'package:linthra/data/repositories/in_memory_music_library_repository.dart';
import 'package:linthra/data/repositories/in_memory_offline_file_store.dart';
import 'package:linthra/data/repositories/in_memory_webdav_session_store.dart';
import 'package:linthra/data/repositories/music_library_repository_provider.dart';
import 'package:linthra/data/repositories/webdav_scan_records.dart';
import 'package:linthra/data/repositories/webdav_session_store_provider.dart';
import 'package:linthra/features/downloads/download_providers.dart';
import 'package:linthra/features/player/player_providers.dart';
import 'package:linthra/features/settings/webdav/webdav_settings_controller.dart';
import 'package:linthra/features/settings/webdav/webdav_settings_providers.dart';

import '../../core/sources/webdav/fake_webdav_client.dart';

// A WebDAV song is a path below the server's address, so another server, or
// another user of the same Nextcloud, has another file by the same name.

const Track _track = Track(id: 'a', title: 'A', uri: 'webdav:A/01.flac');

class _Wifi implements ConnectivityService {
  @override
  Stream<NetworkStatus> get statusStream => const Stream<NetworkStatus>.empty();

  @override
  Future<NetworkStatus> currentStatus() async => NetworkStatus.wifi;
}

class _Downloader implements RemoteTrackDownloader {
  @override
  bool isRemote(Track track) => true;

  @override
  Future<RemoteTrackData> fetch(
    Track track, {
    void Function(int received, int? total)? onProgress,
  }) async =>
      const RemoteTrackData(bytes: <int>[1, 2, 3], fileExtension: 'flac');
}

void main() {
  late ProviderContainer app;
  late FakeWebDavServer server;

  setUp(() async {
    await LinthraBridgeLoader.ensureReady();
    server = FakeWebDavServer();
    final OfflineFileStore files = InMemoryOfflineFileStore();
    app = ProviderContainer(overrides: <Override>[
      webDavClientFactoryProvider.overrideWithValue(server.connect),
      webDavSessionStoreProvider
          .overrideWithValue(InMemoryWebDavSessionStore()),
      webDavIndexFileProvider.overrideWithValue(
        () async => '/nowhere/webdav_index.sqlite',
      ),
      musicLibraryRepositoryProvider
          .overrideWithValue(InMemoryMusicLibraryRepository()),
      connectivityServiceProvider.overrideWithValue(_Wifi()),
      offlineFileStoreProvider.overrideWithValue(files),
      downloadStoreProvider.overrideWithValue(InMemoryDownloadStore()),
      remoteTrackDownloaderProvider.overrideWithValue(_Downloader()),
      // The app's own bindings.
      downloadAccountScopeOverride,
      offlineCopyOriginsOverride,
    ]);
    addTearDown(app.dispose);
  });

  WebDavSettingsController settings() =>
      app.read(webDavSettingsControllerProvider.notifier);

  Future<void> signIn({
    String url = 'https://nas.example.com/dav',
    String username = 'alice',
    String password = 'p',
  }) async {
    await settings().connect(url: url, username: username, password: password);
    await pumpEventQueue();
  }

  Future<void> signOut() async {
    await settings().clear();
    await pumpEventQueue();
  }

  Future<String?> copy() =>
      app.read(cachedTrackLocatorProvider).cachedFilePath(_track);

  Future<DownloadStatus?> row() async => (await app
      .read(downloadRepositoryProvider)
      .statusStream
      .first)[CachedTrack.cacheKeyForTrack(_track)];

  setUp(() async {
    await signIn();
    expect(
      await app.read(downloadRepositoryProvider).requestDownload(_track),
      DownloadRequestOutcome.started,
    );
    await pumpEventQueue();
    expect(await row(), DownloadStatus.downloaded);
    expect(await copy(), isNotNull);
  });

  test("another account's song is not the one that was saved", () async {
    for (final (String url, String username) in <(String, String)>[
      ('https://nas.example.com/dav', 'bob'),
      ('https://other.example.com/dav', 'alice'),
    ]) {
      await signOut();
      await signIn(url: url, username: username);
      expect(await copy(), isNull, reason: '$username at $url');
      expect(await row(), isNull, reason: '$username at $url');
    }
  });

  test('it is there again back at its own, with a new password too', () async {
    await signOut();
    await signIn(username: 'bob');
    await signOut();
    await signIn(password: 'another');
    expect(await copy(), isNotNull);
    expect(await row(), DownloadStatus.downloaded);
  });

  test('it plays on in another music folder of the same account', () async {
    await settings().chooseMusicFolder('Other', label: 'Other');
    await pumpEventQueue();
    expect(await copy(), isNotNull);
    expect(await row(), DownloadStatus.downloaded);
  });

  test('the app saves songs of a WebDAV server through its client', () async {
    final ProviderContainer real = ProviderContainer(
      parent: app,
      overrides: <Override>[remoteTrackDownloaderOverride],
    );
    addTearDown(real.dispose);
    final RemoteTrackDownloader downloader =
        real.read(remoteTrackDownloaderProvider);
    expect(downloader.isRemote(_track), isTrue);
    // Nobody is there to send it.
    await expectLater(downloader.fetch(_track), throwsStateError);
    expect(server.downloaded, <String>['A/01.flac']);
  });
}
