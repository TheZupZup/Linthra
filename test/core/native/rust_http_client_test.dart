import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:linthra/core/models/jellyfin_session.dart';
import 'package:linthra/core/models/subsonic_session.dart';
import 'package:linthra/core/models/track.dart';
import 'package:linthra/core/native/rust_http_client.dart';
import 'package:linthra/core/platform/host_platform.dart';
import 'package:linthra/core/services/artwork_disk_cache.dart';
import 'package:linthra/core/services/artwork_fetch.dart';
import 'package:linthra/core/services/remote_track_downloader.dart';
import 'package:linthra/core/sources/audiobookshelf/audiobookshelf_api.dart';
import 'package:linthra/core/sources/audiobookshelf/audiobookshelf_exception.dart';
import 'package:linthra/core/sources/audiobookshelf/http_audiobookshelf_client.dart';
import 'package:linthra/core/sources/jellyfin/http_jellyfin_client.dart';
import 'package:linthra/core/sources/jellyfin/jellyfin_api.dart';
import 'package:linthra/core/sources/jellyfin/jellyfin_download_source.dart';
import 'package:linthra/core/sources/jellyfin/jellyfin_exception.dart';
import 'package:linthra/core/sources/jellyfin/jellyfin_track_downloader.dart';
import 'package:linthra/core/sources/plex/http_plex_client.dart';
import 'package:linthra/core/sources/plex/plex_api.dart';
import 'package:linthra/core/sources/plex/plex_client.dart';
import 'package:linthra/core/sources/plex/plex_exception.dart';
import 'package:linthra/core/sources/subsonic/http_subsonic_client.dart';
import 'package:linthra/core/sources/subsonic/subsonic_api.dart';
import 'package:linthra/core/sources/subsonic/subsonic_auth.dart';
import 'package:linthra/core/sources/subsonic/subsonic_exception.dart';
import 'package:linthra/data/repositories/host_platform_provider.dart';
import 'package:linthra/features/library/folder_browser_providers.dart';
import 'package:linthra/features/settings/audiobookshelf/audiobookshelf_settings_providers.dart';
import 'package:linthra/features/settings/jellyfin/jellyfin_settings_controller.dart';
import 'package:linthra/features/settings/jellyfin/jellyfin_settings_providers.dart';
import 'package:linthra/features/settings/jellyfin/jellyfin_settings_state.dart';
import 'package:linthra/features/settings/local_network/local_network_providers.dart';
import 'package:linthra/features/settings/plex/plex_settings_providers.dart';

/// Requests through the Rust core, against a server on the loopback. TLS is
/// proven on the Rust side (native/linthra_core/tests/tls_*.rs); these check
/// what `package:http` callers rely on.
void main() {
  late HttpServer server;
  late String base;
  final List<HttpRequest> seen = <HttpRequest>[];
  final List<String> bodies = <String>[];
  late Future<void> Function(HttpRequest request) handle;

  setUp(() async {
    seen.clear();
    bodies.clear();
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    base = 'http://127.0.0.1:${server.port}';
    server.listen((HttpRequest request) async {
      seen.add(request);
      bodies.add(await utf8.decoder.bind(request).join());
      await handle(request);
    });
  });
  tearDown(() => server.close(force: true));

  final RustHttpClient client = RustHttpClient();

  test('a GET brings back the status, the headers and the body', () async {
    handle = (HttpRequest request) async {
      request.response
        ..statusCode = 200
        ..headers.contentType = ContentType.json
        ..headers.add('x-one', 'a')
        ..write('{"ok":true}');
      await request.response.close();
    };
    final http.Response response = await client.get(
      Uri.parse('$base/rest/ping.view?u=alice&t=tok'),
      headers: <String, String>{'Accept': 'application/json'},
    );
    expect(response.statusCode, 200);
    expect(response.body, '{"ok":true}');
    expect(response.headers['content-type'], startsWith('application/json'));
    expect(response.headers['x-one'], 'a');
    expect(seen.single.uri.queryParameters['t'], 'tok');
    expect(seen.single.headers.value('accept'), 'application/json');
  });

  test('a POST carries its body and content type', () async {
    handle = (HttpRequest request) async {
      await request.response.close();
    };
    await client.post(
      Uri.parse('$base/rest/createPlaylist.view'),
      headers: <String, String>{
        'Content-Type': 'application/x-www-form-urlencoded',
      },
      body: 'u=alice&songId=1&songId=2',
    );
    expect(seen.single.method, 'POST');
    expect(bodies.single, 'u=alice&songId=1&songId=2');
    expect(
      seen.single.headers.contentType?.mimeType,
      'application/x-www-form-urlencoded',
    );
  });

  test('an error status is an answer, not a failure', () async {
    handle = (HttpRequest request) async {
      request.response
        ..statusCode = 503
        ..write('down');
      await request.response.close();
    };
    final http.Response response = await client.get(Uri.parse('$base/x'));
    expect(response.statusCode, 503);
    expect(response.body, 'down');
  });

  test('a redirect is followed, unless the request says not to', () async {
    handle = (HttpRequest request) async {
      if (request.uri.path == '/old') {
        request.response
          ..statusCode = 302
          ..headers.set('location', '/new');
      } else {
        request.response.write('moved here');
      }
      await request.response.close();
    };
    final http.Response followed = await client.get(Uri.parse('$base/old'));
    expect(followed.statusCode, 200);
    expect(followed.body, 'moved here');

    seen.clear();
    final http.Request held = http.Request('GET', Uri.parse('$base/old'))
      ..followRedirects = false;
    final http.Response kept =
        await http.Response.fromStream(await client.send(held));
    expect(kept.statusCode, 302);
    expect(seen.map((HttpRequest r) => r.uri.path), <String>['/old']);
  });

  test('a server that is not there is a ClientException without the URL',
      () async {
    final int port = server.port;
    await server.close(force: true);
    await expectLater(
      client.get(Uri.parse('http://127.0.0.1:$port/rest?t=secret-token')),
      throwsA(
        isA<http.ClientException>().having(
          (http.ClientException e) => e.toString(),
          'text',
          isNot(contains('secret-token')),
        ),
      ),
    );
  });

  test(
      'a stream probe reads the headers only, from a server that ignores '
      'the range', () async {
    // A transcode streams the whole track whatever the range says; this one
    // never stops. The probe must come back with the headers and let go.
    final _EndlessTrack track = await _EndlessTrack.serve();
    addTearDown(track.close);
    final HttpSubsonicClient subsonic = HttpSubsonicClient(httpClient: client);
    final SubsonicStreamProbe probe = await subsonic.probeStream(
      Uri.parse('http://127.0.0.1:${track.port}/rest/stream.view?id=1'),
    );
    expect(probe.statusCode, 200);
    expect(probe.contentType, 'audio/mpeg');
    await track.expectProbedAndDropped();
  });

  test('the Subsonic client works end to end through it', () async {
    handle = (HttpRequest request) async {
      request.response
        ..headers.contentType = ContentType.json
        ..write(jsonEncode(<String, Object?>{
          'subsonic-response': <String, Object?>{
            'status': 'ok',
            'version': '1.16.1',
            'type': 'navidrome',
            'serverVersion': '0.53.0',
          },
        }));
      await request.response.close();
    };
    final HttpSubsonicClient subsonic = HttpSubsonicClient(httpClient: client);
    final SubsonicServerInfo info = await subsonic.ping(
      base,
      username: 'alice',
      credentials: const SubsonicCredentials(salt: 's', token: 't'),
    );
    expect(info.type, 'navidrome');
    expect(seen.single.uri.path, '/rest/ping.view');
  });

  test('an unreachable server reads as one to the Subsonic client', () async {
    final int port = server.port;
    await server.close(force: true);
    const SubsonicSession session = SubsonicSession(
      baseUrl: 'http://127.0.0.1:1',
      username: 'alice',
      salt: 's',
      token: 't',
    );
    expect(port, isNot(1));
    await expectLater(
      HttpSubsonicClient(httpClient: client).verifySession(session),
      throwsA(
        isA<SubsonicException>().having(
          (SubsonicException e) => e.kind,
          'kind',
          SubsonicErrorKind.notReachable,
        ),
      ),
    );
  });

  test(
      'a Jellyfin stream probe reads the headers only, from a server that '
      'ignores the range', () async {
    final _EndlessTrack track = await _EndlessTrack.serve();
    addTearDown(track.close);
    final JellyfinStreamProbe probe =
        await HttpJellyfinClient(httpClient: client).probeStream(
      Uri.parse('http://127.0.0.1:${track.port}/Audio/1/universal?ApiKey=k'),
    );
    expect(probe.statusCode, 200);
    expect(probe.contentType, 'audio/mpeg');
    await track.expectProbedAndDropped();
  });

  test('the Jellyfin client works end to end through it', () async {
    handle = (HttpRequest request) async {
      if (request.uri.path == '/System/Info/Public') {
        request.response
          ..headers.contentType = ContentType.json
          ..write(jsonEncode(<String, Object?>{
            'ServerName': 'Home',
            'Version': '10.10.0',
            'ProductName': 'Jellyfin Server',
          }));
      }
      await request.response.close();
    };
    final HttpJellyfinClient jellyfin = HttpJellyfinClient(httpClient: client);
    final JellyfinServerInfo info = await jellyfin.fetchServerInfo(base);
    expect(info.serverName, 'Home');
    expect(info.version, '10.10.0');

    // Clearing a favourite is a DELETE with the session's header.
    final JellyfinSession session = JellyfinSession(
      baseUrl: base,
      userId: 'user-1',
      accessToken: 'tok-abc',
      deviceId: 'device-1',
    );
    await jellyfin.setFavorite(session, 'item-7', favorite: false);
    expect(seen.last.method, 'DELETE');
    expect(seen.last.uri.path, '/Users/user-1/FavoriteItems/item-7');
    expect(seen.last.headers.value('authorization'), contains('tok-abc'));
  });

  test('an unreachable server reads as one to the Jellyfin client', () async {
    final int port = server.port;
    await server.close(force: true);
    await expectLater(
      HttpJellyfinClient(httpClient: client)
          .fetchServerInfo('http://127.0.0.1:$port'),
      throwsA(
        isA<JellyfinException>().having(
          (JellyfinException e) => e.kind,
          'kind',
          JellyfinErrorKind.notReachable,
        ),
      ),
    );
  });

  test('the Jellyfin client and folder browser travel by the server transport',
      () async {
    final List<Uri> sent = <Uri>[];
    final ProviderContainer container = ProviderContainer(
      overrides: <Override>[
        serverTransportProvider.overrideWithValue(
          () => MockClient((http.Request request) async {
            sent.add(request.url);
            return http.Response('{}', 200);
          }),
        ),
      ],
    );
    addTearDown(container.dispose);

    await expectLater(
      container.read(jellyfinClientProvider).fetchServerInfo(base),
      throwsA(isA<JellyfinException>()),
    );
    expect(sent.single.path, '/System/Info/Public');

    final JellyfinSession session = JellyfinSession(
      baseUrl: base,
      userId: 'user-1',
      accessToken: 'tok-abc',
      deviceId: 'device-1',
    );
    final ProviderContainer browsing = ProviderContainer(
      overrides: <Override>[
        serverTransportProvider.overrideWithValue(
          () => MockClient((http.Request request) async {
            sent.add(request.url);
            return http.Response('{"Items":[]}', 200);
          }),
        ),
        jellyfinSettingsControllerProvider
            .overrideWith(() => _ConnectedJellyfin(session)),
      ],
    );
    addTearDown(browsing.dispose);
    await browsing
        .read(jellyfinFolderBrowserSourceProvider)!
        .fetchRootFolders();
    expect(sent.last.path, '/Library/MediaFolders');
  });

  test('the Plex client works end to end through it', () async {
    handle = (HttpRequest request) async {
      request.response
        ..headers.contentType = ContentType.json
        ..write(jsonEncode(<String, Object?>{
          'MediaContainer': <String, Object?>{
            'machineIdentifier': 'abc123def',
            'version': '1.40.2.8395',
          },
        }));
      await request.response.close();
    };
    final PlexServerIdentity identity =
        await HttpPlexClient(identity: _plexIdentity, httpClient: client)
            .fetchIdentity(baseUrl: base, token: 'plex-token');
    expect(identity.machineIdentifier, 'abc123def');
    expect(seen.single.uri.path, '/identity');
    // The token rides in a header, never the URL.
    expect(seen.single.headers.value('x-plex-token'), 'plex-token');
    expect(seen.single.uri.query, isNot(contains('plex-token')));
    expect(
      seen.single.headers.value('x-plex-client-identifier'),
      'install-uuid-1',
    );
  });

  test('an unreachable server reads as one to the Plex client', () async {
    final int port = server.port;
    await server.close(force: true);
    await expectLater(
      HttpPlexClient(identity: _plexIdentity, httpClient: client)
          .fetchIdentity(baseUrl: 'http://127.0.0.1:$port', token: 't'),
      throwsA(
        isA<PlexException>().having(
          (PlexException e) => e.kind,
          'kind',
          PlexErrorKind.notReachable,
        ),
      ),
    );
  });

  test('the Plex and plex.tv clients travel by the server transport', () async {
    final List<http.BaseRequest> sent = <http.BaseRequest>[];
    final ProviderContainer container = ProviderContainer(
      overrides: <Override>[
        plexClientIdentityProvider.overrideWithValue(_plexIdentity),
        serverTransportProvider.overrideWithValue(
          () => MockClient((http.Request request) async {
            sent.add(request);
            return http.Response('{}', 200);
          }),
        ),
      ],
    );
    addTearDown(container.dispose);

    await expectLater(
      container
          .read(plexClientProvider)
          .fetchIdentity(baseUrl: base, token: 't'),
      throwsA(isA<PlexException>()),
    );
    expect(sent.single.url.path, '/identity');

    await expectLater(
      container.read(plexTvClientProvider).createPin(),
      throwsA(isA<PlexException>()),
    );
    expect(sent.last.method, 'POST');
    expect(sent.last.url.host, 'plex.tv');
  });

  test('the Audiobookshelf client works end to end through it', () async {
    handle = (HttpRequest request) async {
      request.response
        ..headers.contentType = ContentType.json
        ..write(jsonEncode(<String, Object?>{
          'app': 'audiobookshelf',
          'serverVersion': '2.19.0',
          'isInit': true,
        }));
      await request.response.close();
    };
    final AudiobookshelfServerStatus status =
        await HttpAudiobookshelfClient(httpClient: client)
            .fetchServerStatus(base);
    expect(status.serverVersion, '2.19.0');
    expect(seen.single.uri.path, '/status');
  });

  test('an unreachable server reads as one to the Audiobookshelf client',
      () async {
    final int port = server.port;
    await server.close(force: true);
    await expectLater(
      HttpAudiobookshelfClient(httpClient: client)
          .fetchServerStatus('http://127.0.0.1:$port'),
      throwsA(
        isA<AudiobookshelfException>().having(
          (AudiobookshelfException e) => e.kind,
          'kind',
          AudiobookshelfErrorKind.notReachable,
        ),
      ),
    );
  });

  test('the Audiobookshelf client travels by the server transport', () async {
    final List<Uri> sent = <Uri>[];
    final ProviderContainer container = ProviderContainer(
      overrides: <Override>[
        serverTransportProvider.overrideWithValue(
          () => MockClient((http.Request request) async {
            sent.add(request.url);
            return http.Response('{}', 200);
          }),
        ),
      ],
    );
    addTearDown(container.dispose);
    await expectLater(
      container.read(audiobookshelfClientProvider).fetchServerStatus(base),
      throwsA(isA<AudiobookshelfException>()),
    );
    expect(sent.single.path, '/status');
  });

  test(
      'a download through Rust reads a track past the limit an API answer '
      'gets', () async {
    // A hi-res FLAC track runs well past 64 MB.
    const int size = 64 * 1024 * 1024 + 512 * 1024;
    final List<int> chunk = List<int>.filled(256 * 1024, 7);
    handle = (HttpRequest request) async {
      request.response
        ..headers.contentType = ContentType('audio', 'flac')
        ..contentLength = size;
      int left = size;
      while (left > 0) {
        final int n = left < chunk.length ? left : chunk.length;
        request.response.add(n == chunk.length ? chunk : chunk.sublist(0, n));
        left -= n;
        await request.response.flush();
      }
      await request.response.close();
    };
    Future<int> download(http.Client transport) async {
      final RemoteTrackData data = await JellyfinTrackDownloader(
        () => _DownloadSource(Uri.parse('$base/Items/t1/Download?api_key=k')),
        httpClient: transport,
      ).fetch(const Track(id: 't1', title: 'One', uri: 'jellyfin:t1'));
      int received = 0;
      await for (final List<int> part in data.body) {
        received += part.length;
      }
      return received;
    }

    expect(await download(RustHttpClient.downloads()), size);
    // The API client stops at its limit, which is why downloads have
    // their own.
    await expectLater(download(client), throwsA(isA<StateError>()));
  });

  test('a download whose connection drops brings the rest, and only that',
      () async {
    final List<int> file = List<int>.generate(3 << 20, (int i) => i * 7 % 251);
    int sent = 0;
    handle = (HttpRequest request) async {
      final String? range = request.headers.value('range');
      final int from =
          range == null ? 0 : int.parse(RegExp(r'\d+').stringMatch(range)!);
      request.response
        ..statusCode = range == null ? 200 : 206
        ..headers.contentType = ContentType('audio', 'flac')
        ..headers.set('etag', '"one"')
        ..contentLength = file.length - from;
      if (range == null) {
        // Half of it, then the connection is gone.
        final Socket socket = await request.response.detachSocket();
        socket.add(file.sublist(0, file.length ~/ 2));
        await socket.flush();
        sent += file.length ~/ 2;
        await socket.close();
        return;
      }
      expect(request.headers.value('if-range'), '"one"');
      request.response.headers.set(
          'content-range', 'bytes $from-${file.length - 1}/${file.length}');
      sent += file.length - from;
      request.response.add(file.sublist(from));
      await request.response.close();
    };
    final RemoteTrackData first = await JellyfinTrackDownloader(
      () => _DownloadSource(Uri.parse('$base/Items/t1/Download?api_key=k')),
      httpClient: RustHttpClient.downloads(),
    ).fetch(const Track(id: 't1', title: 'One', uri: 'jellyfin:t1'));
    final List<int> received = <int>[];
    await expectLater(
      first.body.forEach(received.addAll),
      throwsA(isA<StateError>()),
    );
    expect(received, hasLength(file.length ~/ 2));

    final RemoteTrackData second = await first.rest!(received.length);
    expect(second.start, received.length);
    await second.body.forEach(received.addAll);
    expect(received, file);
    expect(sent, file.length);
  });

  test('a paused download holds the server back, then arrives whole', () async {
    const int size = 48 * 1024 * 1024;
    final List<int> chunk = List<int>.filled(256 * 1024, 7);
    int sent = 0;
    handle = (HttpRequest request) async {
      request.response.contentLength = size;
      while (sent < size) {
        request.response.add(chunk);
        await request.response.flush();
        sent += chunk.length;
      }
      await request.response.close();
    };
    final http.StreamedResponse response = await RustHttpClient.downloads()
        .send(http.Request('GET', Uri.parse('$base/track')));
    int received = 0;
    final Completer<void> done = Completer<void>();
    final StreamSubscription<List<int>> body = response.stream.listen(
      (List<int> part) => received += part.length,
      onDone: done.complete,
    )..pause();
    // Sending until every buffer on the way is full, then no more.
    int before = -1;
    while (sent > before) {
      before = sent;
      await Future<void>.delayed(const Duration(milliseconds: 300));
    }
    expect(sent, lessThan(size ~/ 2));

    body.resume();
    await done.future;
    expect(received, size);
  });

  test('a download cancelled while it is paused lets go of the server',
      () async {
    final _EndlessTrack track = await _EndlessTrack.serve();
    addTearDown(track.close);
    final http.StreamedResponse response = await RustHttpClient.downloads()
        .send(http.Request(
            'GET', Uri.parse('http://127.0.0.1:${track.port}/track')));
    final StreamSubscription<List<int>> body = response.stream.listen(null)
      ..pause();
    await Future<void>.delayed(const Duration(milliseconds: 100));
    await body.cancel();
    await track.dropped.timeout(const Duration(seconds: 10));
  });

  test('Linux and Android download tracks through Rust', () {
    http.Client transport(HostPlatform host) {
      final ProviderContainer container = ProviderContainer(
        overrides: <Override>[hostPlatformProvider.overrideWithValue(host)],
      );
      addTearDown(container.dispose);
      return container.read(serverDownloadTransportProvider)();
    }

    for (final HostPlatform host in <HostPlatform>[
      HostPlatform.linux,
      HostPlatform.android,
    ]) {
      expect(
        transport(host),
        isA<RustHttpClient>()
            .having((RustHttpClient c) => c.download, 'download', isTrue),
      );
    }
    expect(transport(HostPlatform.ios), isNot(isA<RustHttpClient>()));
  });

  test('a cover is fetched through it into the artwork cache', () async {
    // The smallest PNG there is: the cache checks the first bytes.
    final List<int> png = base64.decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=',
    );
    handle = (HttpRequest request) async {
      request.response
        ..headers.contentType = ContentType('image', 'png')
        ..add(png);
      await request.response.close();
    };
    final Directory dir =
        await Directory.systemTemp.createTemp('rust_cover_test');
    addTearDown(() => dir.delete(recursive: true));
    final ArtworkDiskCache cache =
        ArtworkDiskCache(directory: dir, httpClient: client);
    final Uri cover = Uri.parse('$base/Items/a1/Images/Primary');
    await cache.warm(cover);
    expect(seen.single.uri.path, '/Items/a1/Images/Primary');
    expect(await cache.cachedFile(cover)!.readAsBytes(), png);
  });

  test('a cover URL carrying the password is not sent on by a redirect',
      () async {
    handle = (HttpRequest request) async {
      request.response
        ..statusCode = 302
        ..headers.set('location', '/elsewhere');
      await request.response.close();
    };
    final http.Response answer = await getCover(
      client,
      Uri.parse('$base/rest/getCoverArt.view?u=alice&p=enc:736563726574&id=1'),
    );
    expect(answer.statusCode, 302);
    expect(seen.map((HttpRequest r) => r.uri.path), <String>[
      '/rest/getCoverArt.view',
    ]);
  });

  test('Linux and Android send server requests through Rust', () {
    http.Client transport(HostPlatform host) {
      final ProviderContainer container = ProviderContainer(
        overrides: <Override>[hostPlatformProvider.overrideWithValue(host)],
      );
      addTearDown(container.dispose);
      return container.read(serverTransportProvider)();
    }

    expect(transport(HostPlatform.linux), isA<RustHttpClient>());
    expect(transport(HostPlatform.android), isA<RustHttpClient>());
    expect(transport(HostPlatform.ios), isNot(isA<RustHttpClient>()));
  });

  test(
      "Android's network config allows cleartext app-wide, as the Rust "
      'transport does', () {
    // Android applies network_security_config.xml to its own HTTP stack, not
    // to sockets the Rust core opens, which send plain http:// anywhere. If
    // the config ever narrows cleartext, the Rust transport has to narrow
    // with it: this fails so that isn't missed.
    final String config = File(
      'android/app/src/main/res/xml/network_security_config.xml',
    ).readAsStringSync();
    expect(
      config,
      contains('<base-config cleartextTrafficPermitted="true">'),
    );
    expect(config, isNot(contains('<domain-config')));
  });
}

const PlexClientIdentity _plexIdentity = PlexClientIdentity(
  clientIdentifier: 'install-uuid-1',
  product: 'Linthra',
  version: '0.1.5',
  platform: 'Linux',
  device: 'Linthra',
);

/// A server that answers a track request with a 200 and then never stops
/// sending, like a transcode that ignores the range. A raw socket, so it sees
/// the connection close.
class _EndlessTrack {
  _EndlessTrack._(this._socket);

  final ServerSocket _socket;
  final Completer<void> _dropped = Completer<void>();
  final Completer<String> _requestHead = Completer<String>();
  int _sent = 0;

  int get port => _socket.port;

  Future<void> get dropped => _dropped.future;

  static Future<_EndlessTrack> serve() async {
    final _EndlessTrack track = _EndlessTrack._(
      await ServerSocket.bind(InternetAddress.loopbackIPv4, 0),
    );
    track._socket.listen(track._stream);
    return track;
  }

  void _drop() {
    if (!_dropped.isCompleted) _dropped.complete();
  }

  Future<void> _stream(Socket socket) async {
    unawaited(socket.done.then((_) => _drop(), onError: (_) => _drop()));
    socket.listen(
      (List<int> data) {
        if (!_requestHead.isCompleted) {
          _requestHead.complete(latin1.decode(data));
        }
      },
      onDone: _drop,
      onError: (Object _) => _drop(),
    );
    socket.add(
        latin1.encode('HTTP/1.1 200 OK\r\ncontent-type: audio/mpeg\r\n\r\n'));
    final List<int> chunk = List<int>.filled(64 * 1024, 7);
    while (!_dropped.isCompleted) {
      try {
        socket.add(chunk);
        _sent += chunk.length;
        await socket.flush().timeout(const Duration(milliseconds: 200));
      } catch (_) {
        _drop();
      }
      await Future<void>.delayed(const Duration(milliseconds: 1));
    }
  }

  /// The probe asked for a range, and let go of the connection long before
  /// the track ended: what was sent is bounded by socket buffers.
  Future<void> expectProbedAndDropped() async {
    expect((await _requestHead.future).toLowerCase(),
        contains('range: bytes=0-1'));
    await _dropped.future.timeout(const Duration(seconds: 10));
    expect(_sent, lessThan(16 * 1024 * 1024));
  }

  Future<void> close() => _socket.close();
}

/// A Jellyfin settings controller that is signed in to [_session].
class _ConnectedJellyfin extends JellyfinSettingsController {
  _ConnectedJellyfin(this._session);

  final JellyfinSession _session;

  @override
  JellyfinSettingsState build() =>
      const JellyfinSettingsState(phase: JellyfinConnectionPhase.connected);

  @override
  JellyfinSession? get session => _session;
}

/// A signed-in Jellyfin source whose download URL is [uri].
class _DownloadSource implements JellyfinDownloadSource {
  _DownloadSource(this.uri);

  final Uri uri;

  @override
  Future<void> verifyReachable() async {}

  @override
  Future<Uri?> resolveDownloadUri(Track track) async => uri;
}
