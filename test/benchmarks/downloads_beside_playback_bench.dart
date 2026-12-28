// A measurement harness, not a regression test.
//
// A song that ran dry needs its next half megabyte while three downloads share its
// connection. It times how long the song waits, with the downloads told about
// it and without, and what the downloads took meanwhile. The client side is
// real: the Rust HTTP client, the download scheduler and its rules. The slow
// connection is the kernel's (see below), so what the sockets still hold when
// a download stops counts too.
//
// Deliberately named `_bench.dart`, not `_test.dart`, so `flutter test` does
// not pick it up: the numbers are machine- and load-dependent. The behaviour
// behind them is covered by `download_scheduler_playback_test.dart` and
// `rust_http_client_test.dart`.
//
// In a network namespace of its own, where what the server sends goes at 4
// Mbit/s, as root:
//
//     unshare -n sh -c '
//       ip link set lo mtu 1500 gso_max_segs 1 gso_max_size 1500 up
//       tc qdisc add dev lo root handle 1: htb
//       tc class add dev lo parent 1: classid 1:1 htb rate 4mbit
//       tc qdisc add dev lo parent 1:1 pfifo limit 70
//       tc filter add dev lo parent 1: protocol ip u32 \
//         match ip sport 8099 0xffff flowid 1:1
//       flutter test --no-pub test/benchmarks/downloads_beside_playback_bench.dart'
import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:linthra/core/models/playback_source.dart';
import 'package:linthra/core/models/playback_state.dart';
import 'package:linthra/core/models/track.dart';
import 'package:linthra/core/native/rust_http_client.dart';
import 'package:linthra/core/services/download_scheduler.dart';

const int _port = 8099;
const int _needed = 512 * 1024;

const PlaybackState _buffering = PlaybackState(
  status: PlaybackStatus.buffering,
  currentTrack: Track(id: 'a', title: 'a', uri: 'jellyfin:a'),
  source: PlaybackSource.streamingDirect,
);

/// Sends endless bodies, as fast as they are taken.
Future<HttpServer> _server() async {
  final HttpServer server =
      await HttpServer.bind(InternetAddress.loopbackIPv4, _port);
  final List<int> piece = List<int>.filled(64 * 1024, 7);
  server.listen((HttpRequest request) async {
    // A response whose client let go takes everything at once.
    bool gone = false;
    request.response.done
        .then((_) => gone = true, onError: (Object _) => gone = true)
        .ignore();
    while (!gone) {
      request.response.add(piece);
      await request.response.flush();
      await Future<void>.delayed(Duration.zero);
    }
  });
  return server;
}

Future<void> _measure({required bool playbackFirst}) async {
  final HttpServer server = await _server();
  final Uri url = Uri.parse('http://127.0.0.1:$_port/song');
  final StreamController<PlaybackState> player =
      StreamController<PlaybackState>();
  final DownloadScheduler scheduler = DownloadScheduler();
  if (playbackFirst) scheduler.follow(player.stream);

  bool over = false;
  int downloaded = 0;
  final List<Future<void>> downloads = <Future<void>>[
    for (int i = 0; i < 3; i++)
      scheduler.schedule<void>((TransferSlot slot) async {
        final http.StreamedResponse response =
            await RustHttpClient.downloads().send(http.Request('GET', url));
        await for (final List<int> part in response.stream) {
          downloaded += part.length;
          if (over) return;
          await slot.next();
        }
      }),
  ];
  await Future<void>.delayed(const Duration(seconds: 5));

  final int before = downloaded;
  final Stopwatch wait = Stopwatch()..start();
  player.add(_buffering);
  int received = 0;
  final http.StreamedResponse song =
      await http.Client().send(http.Request('GET', url));
  await for (final List<int> part in song.stream) {
    received += part.length;
    if (received >= _needed) break;
  }
  // ignore: avoid_print
  print('playback first: $playbackFirst | the song waited '
      '${wait.elapsedMilliseconds} ms for its next 512 KB, the downloads took '
      '${(downloaded - before) ~/ 1024} KB meanwhile');
  over = true;
  player.add(_buffering.copyWith(playWhenReady: false));
  await Future.wait(downloads);
  await server.close(force: true);
}

void main() {
  test('a song that ran dry beside three downloads', () async {
    for (int round = 0; round < 3; round++) {
      await _measure(playbackFirst: false);
      await _measure(playbackFirst: true);
    }
  }, timeout: const Timeout(Duration(minutes: 3)));
}
