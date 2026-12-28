// A download that is cut off goes on where it was: over the real Jellyfin
// downloader and a server that sends parts, drops connections, changes the
// file and goes away. What is saved is always one version of the file, whole.
//
// The rules are in native/linthra_core/src/download_resume.rs.
import 'dart:async';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:linthra/core/models/track.dart';
import 'package:linthra/core/repositories/download_repository.dart';
import 'package:linthra/core/repositories/download_store.dart';
import 'package:linthra/core/services/connectivity_service.dart';
import 'package:linthra/core/services/download_scheduler.dart';
import 'package:linthra/core/sources/jellyfin/jellyfin_download_source.dart';
import 'package:linthra/core/sources/jellyfin/jellyfin_track_downloader.dart';
import 'package:linthra/data/repositories/cache_download_repository.dart';
import 'package:linthra/data/repositories/in_memory_download_preferences.dart';
import 'package:linthra/data/repositories/in_memory_download_store.dart';
import 'package:linthra/data/repositories/in_memory_offline_file_store.dart';

const Track _song = Track(id: 's', title: 's', uri: 'jellyfin:s');

class _Network implements ConnectivityService {
  NetworkStatus status = NetworkStatus.wifi;
  final StreamController<NetworkStatus> changes =
      StreamController<NetworkStatus>.broadcast();

  void becomes(NetworkStatus next) {
    status = next;
    changes.add(next);
  }

  @override
  Stream<NetworkStatus> get statusStream => changes.stream;

  @override
  Future<NetworkStatus> currentStatus() async => status;
}

/// Signed in, with a new token each time.
class _SignedIn implements JellyfinDownloadSource {
  int tokens = 0;

  @override
  Future<void> verifyReachable() async {}

  @override
  Future<Uri?> resolveDownloadUri(Track track) async =>
      Uri.parse('https://music.example.com/Items/${track.id}/Download'
          '?api_key=TOKEN-${++tokens}');
}

/// Serves [file] in pieces of 1000 bytes, one every 100 ms.
class _Server {
  _Server(this.file);

  List<int> file;
  String? etag = '"1"';

  /// Whether it sends parts, or always the whole file.
  bool ranges = true;
  int? answersWith;

  /// How many bytes each answer in turn gets out before it is cut off, all of
  /// it once there are none left.
  final List<int> cuts = <int>[];

  final List<http.BaseRequest> requests = <http.BaseRequest>[];
  int sent = 0;

  List<String?> get ranged => <String?>[
        for (final http.BaseRequest request in requests)
          request.headers['range'],
      ];

  Future<http.StreamedResponse> answer(
    http.BaseRequest request,
    http.ByteStream _,
  ) async {
    requests.add(request);
    if (answersWith case final int status) {
      return http.StreamedResponse(const Stream<List<int>>.empty(), status);
    }
    final String? range = request.headers['range'];
    final bool part =
        ranges && range != null && request.headers['if-range'] == etag;
    final int from = part
        ? int.parse(range.substring('bytes='.length, range.length - 1))
        : 0;
    final int until =
        cuts.isEmpty ? file.length : min(file.length, from + cuts.removeAt(0));
    final List<int> now = file;
    Stream<List<int>> body() async* {
      for (int at = from; at < until; at += 1000) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
        final List<int> piece = now.sublist(at, min(at + 1000, until));
        sent += piece.length;
        yield piece;
      }
      if (until < now.length) {
        throw http.ClientException('reset', request.url);
      }
    }

    return http.StreamedResponse(
      body(),
      part ? 206 : 200,
      contentLength: now.length - from,
      headers: <String, String>{
        'content-type': 'audio/mpeg',
        if (etag case final String etag) 'etag': etag,
        if (part)
          'content-range': 'bytes $from-${now.length - 1}/${now.length}',
      },
    );
  }
}

List<int> _file(int seed, int length) {
  final Random random = Random(seed);
  return List<int>.generate(length, (_) => random.nextInt(256));
}

/// Timers on a clock the test moves, while everything else runs as it does in
/// the app: a body read by `await for` ends in the root zone, which
/// `fake_async` never runs.
class _Time {
  Duration elapsed = Duration.zero;
  final List<_Timer> pendingTimers = <_Timer>[];

  void run(Future<void> Function() body, void Function(Future<void>) started) =>
      runZoned(
        () => started(body()),
        zoneSpecification: ZoneSpecification(
          createTimer: (_, __, Zone zone, Duration wait, void Function() then) {
            final _Timer timer = _Timer(this, elapsed + wait, then);
            pendingTimers.add(timer);
            return timer;
          },
        ),
      );

  Future<void> elapse(Duration time) async {
    final Duration until = elapsed + time;
    await flush();
    while (true) {
      _Timer? next;
      for (final _Timer timer in pendingTimers) {
        if (timer.at <= until && (next == null || timer.at < next.at)) {
          next = timer;
        }
      }
      if (next == null) break;
      pendingTimers.remove(next);
      elapsed = next.at;
      next.then();
      await flush();
    }
    elapsed = until;
  }

  /// Lets all that is under way go as far as it can without a timer.
  Future<void> flush() async {
    for (int i = 0; i < 4; i++) {
      await Zone.root.run(() => Future<void>.delayed(Duration.zero));
    }
  }
}

class _Timer implements Timer {
  _Timer(this._time, this.at, this.then);

  final _Time _time;
  final Duration at;
  final void Function() then;

  @override
  void cancel() => _time.pendingTimers.remove(this);

  @override
  bool get isActive => _time.pendingTimers.contains(this);

  @override
  int get tick => 0;
}

class _World {
  _World(this.async, {List<int>? file, bool reportsNetwork = true})
      : server = _Server(file ?? _file(1, 10000)) {
    repository = CacheDownloadRepository(
      store: store,
      files: files,
      downloader: JellyfinTrackDownloader(
        () => signedIn,
        httpClient: MockClient.streaming(server.answer),
      ),
      connectivity: network,
      preferences: preferences,
      networkChanges: reportsNetwork ? network.statusStream : null,
      scheduler:
          DownloadScheduler(maxConcurrent: 1, elapsed: () => async.elapsed),
    );
  }

  final _Time async;
  final _Server server;
  final _SignedIn signedIn = _SignedIn();
  final _Network network = _Network();
  final InMemoryDownloadStore store = InMemoryDownloadStore();
  final InMemoryOfflineFileStore files = InMemoryOfflineFileStore();
  final InMemoryDownloadPreferences preferences = InMemoryDownloadPreferences();
  late final CacheDownloadRepository repository;

  void ask([Track track = _song]) =>
      unawaited(repository.requestDownload(track));

  Future<DownloadStatus> get row => repository.statusFor(_song.id);

  Future<List<int>?> get saved async {
    final List<CachedTrack> records = await store.loadDownloads();
    return records.isEmpty ? null : files.bytesFor(records.single.fileName!);
  }
}

Future<void> _timed(Future<void> Function(_Time async) body) {
  final _Time time = _Time();
  late Future<void> done;
  time.run(() => body(time), (Future<void> started) => done = started);
  return done;
}

void _test(String name, Future<void> Function(_Time async) body) =>
    test(name, () => _timed(body));

const Duration _second = Duration(seconds: 1);

void main() {
  _test('a dropped connection costs only what was on its way', (async) async {
    final _World world = _World(async);
    world.server.cuts.addAll(<int>[4000, 3000]);
    world.ask();
    await async.elapse(_second * 20);

    expect(await world.saved, world.server.file);
    expect(await world.row, DownloadStatus.downloaded);
    expect(world.server.ranged, <String?>[null, 'bytes=4000-', 'bytes=7000-']);
    expect(world.server.sent, world.server.file.length);
    // Each with the session as it is then, not the first one's address.
    expect(
        world.server.requests.last.url.queryParameters['api_key'], 'TOKEN-3');
    expect(async.pendingTimers, isEmpty);
  });

  _test('a file that changed meanwhile is fetched whole', (async) async {
    final _World world = _World(async);
    world.server.cuts.add(4000);
    world.ask();
    await async.elapse(_second);
    world.server
      ..file = _file(2, 9000)
      ..etag = '"2"';
    await async.elapse(_second * 20);
    expect(await world.saved, world.server.file);
  });

  _test('a server that only sends whole files does so again', (async) async {
    final _World world = _World(async);
    world.server
      ..ranges = false
      ..cuts.add(4000);
    world.ask();
    await async.elapse(_second * 20);
    expect(await world.saved, world.server.file);
  });

  _test('one that names no version of the file is not asked for a part',
      (async) async {
    final _World world = _World(async);
    world.server
      ..etag = null
      ..cuts.add(4000);
    world.ask();
    await async.elapse(_second * 100);
    expect(await world.row, DownloadStatus.failed);
    expect(world.server.requests, hasLength(1));
  });

  _test('without a connection it waits for one, then goes on', (async) async {
    final _World world = _World(async);
    world.server.cuts.add(4000);
    world.ask();
    await async.elapse(_second ~/ 5);
    world.network.becomes(NetworkStatus.offline);
    await async.elapse(const Duration(hours: 1));
    expect(await world.row, DownloadStatus.queued);
    expect(world.server.requests, hasLength(1));
    expect(async.pendingTimers, isEmpty, reason: 'nothing polls meanwhile');

    world.network.becomes(NetworkStatus.wifi);
    await async.elapse(_second * 2);
    expect(await world.saved, world.server.file);
    expect(world.server.sent, world.server.file.length);
  });

  _test('on mobile data it waits until that is allowed', (async) async {
    final _World world = _World(async);
    world.server.cuts.add(4000);
    world.ask();
    await async.elapse(_second ~/ 5);
    world.network.becomes(NetworkStatus.mobile);
    await async.elapse(_second * 30);
    expect(await world.row, DownloadStatus.queued);
    expect(world.server.requests, hasLength(1));

    await world.preferences.setAllowMobileData(true);
    unawaited(world.repository.retryHeldDownloads());
    await async.elapse(_second * 2);
    expect(await world.saved, world.server.file);
  });

  _test('a server that stays away fails it, and lets the next one go',
      (async) async {
    final _World world = _World(async);
    world.server.cuts.add(4000);
    world.ask();
    await async.elapse(_second);
    world.server.answersWith = 503;
    await async.elapse(_second * 100);
    expect(await world.row, DownloadStatus.failed);
    expect(await world.saved, isNull);
    expect(world.server.requests, hasLength(5));

    world.server.answersWith = null;
    world.ask();
    await async.elapse(_second * 5);
    expect(await world.saved, world.server.file);
  });

  _test('a refusal fails it at once', (async) async {
    final _World world = _World(async);
    world.server.cuts.add(4000);
    world.ask();
    await async.elapse(_second);
    world.server.answersWith = 404;
    await async.elapse(_second);
    expect(await world.row, DownloadStatus.failed);
    expect(world.server.requests, hasLength(2));
  });

  _test('removed while it waits, it is gone and its slot is free',
      (async) async {
    final _World world = _World(async);
    world.server.cuts.add(4000);
    world.ask();
    await async.elapse(_second ~/ 5);
    world.network.becomes(NetworkStatus.offline);
    await async.elapse(_second * 10);
    unawaited(world.repository.removeDownload(_song));
    await async.flush();
    expect(await world.row, DownloadStatus.notDownloaded);
    expect(world.repository.isWaitingToGoOn, isFalse);

    world.network.becomes(NetworkStatus.wifi);
    world.ask();
    await async.elapse(_second * 5);
    expect(await world.saved, world.server.file);
    expect(world.server.ranged, <String?>[null, null]);
  });

  _test('cleared while it waits, it is gone too', (async) async {
    final _World world = _World(async);
    world.server.cuts.add(4000);
    world.ask();
    await async.elapse(_second ~/ 5);
    world.network.becomes(NetworkStatus.offline);
    await async.elapse(_second * 10);
    await world.repository.clearAll();
    await async.flush();
    expect(await world.row, DownloadStatus.notDownloaded);
    expect(world.repository.isWaitingToGoOn, isFalse);
  });

  _test('a pre-cache that is no longer next lets go', (async) async {
    final _World world = _World(async);
    world.server.cuts.add(4000);
    bool ahead = true;
    bool ended = false;
    unawaited(world.repository
        .prefetch(_song, isStillAhead: () => ahead)
        .then((_) => ended = true));
    await async.elapse(_second);
    ahead = false;
    await async.elapse(_second * 2);
    expect(ended, isTrue);
    expect(world.server.requests, hasLength(1));
    expect(await world.saved, isNull);
  });

  test('whatever happens on the way, one version is saved whole', () async {
    for (int seed = 0; seed < 300; seed++) {
      await _timed((_Time async) async {
        final Random random = Random(seed);
        final _World world =
            _World(async, file: _file(seed, 1 + random.nextInt(20000)));
        final List<List<int>> versions = <List<int>>[world.server.file];
        for (int i = random.nextInt(8); i > 0; i--) {
          world.server.cuts.add(random.nextInt(12000));
        }
        world.ask();
        for (int step = 0; step < 20; step++) {
          await async.elapse(Duration(milliseconds: random.nextInt(4000)));
          switch (random.nextInt(8)) {
            case 0:
              versions.add(_file(seed * 100 + step, 1 + random.nextInt(20000)));
              world.server
                ..file = versions.last
                ..etag = '"${versions.length}"';
            case 1:
              world.server.ranges = random.nextBool();
            case 2:
              world.network.becomes(NetworkStatus.offline);
            case 3:
              world.server.answersWith = random.nextBool() ? 503 : null;
            default:
              world.network.becomes(NetworkStatus.wifi);
          }
        }
        world.server
          ..answersWith = null
          ..cuts.clear();
        world.network.becomes(NetworkStatus.wifi);
        await async.elapse(_second * 100);
        final List<int>? saved = await world.saved;
        if (saved == null) {
          expect(await world.row, DownloadStatus.failed, reason: 'seed $seed');
          world.ask();
          await async.elapse(_second * 10);
        }
        final List<int> whole = (await world.saved)!;
        expect(
          versions.any((List<int> v) => _same(v, whole)),
          isTrue,
          reason: 'seed $seed',
        );
        expect(async.pendingTimers, isEmpty, reason: 'seed $seed');
      });
    }
  });
}

bool _same(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  for (int i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
