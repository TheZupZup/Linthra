// The real app with one server connected, for scripts/linux_network_smoke.sh
// to watch (#504).
//
// It starts the way main() does, signs in to a small Subsonic server this file
// runs on 127.0.0.1, lets the library sync, and plays a song from it. It
// checks that much really happened. Where the traffic went is for the script
// to say: it watches from outside, so this file can't vouch for itself.
//
// Two things differ from the shipped app: the session is kept in memory, since
// a CI runner has no keyring, and libmpv plays to its `null` output, since it
// has no sound card.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:just_audio_media_kit/just_audio_media_kit.dart';
import 'package:linthra/app/application_lifecycle.dart';
import 'package:linthra/app/linthra_app.dart';
import 'package:linthra/core/models/app_language.dart';
import 'package:linthra/core/models/playback_state.dart';
import 'package:linthra/core/models/theme_mode_preference.dart';
import 'package:linthra/core/models/track.dart';
import 'package:linthra/core/native/linthra_bridge.dart';
import 'package:linthra/core/native/linthra_core.dart';
import 'package:linthra/data/repositories/in_memory_subsonic_session_store.dart';
import 'package:linthra/data/repositories/linux_shared_preferences_store.dart';
import 'package:linthra/data/repositories/music_library_repository_provider.dart';
import 'package:linthra/data/repositories/subsonic_session_store_provider.dart';
import 'package:linthra/features/player/player_providers.dart';
import 'package:linthra/features/settings/subsonic/subsonic_settings_controller.dart';

const Duration _songLength = Duration(seconds: 20);

Future<void> main() async {
  JustAudioMediaKit.mpvProperties = <String, String>{'ao': 'null'};
  WidgetsFlutterBinding.ensureInitialized();
  int result = 0;
  try {
    await _run().timeout(const Duration(minutes: 2));
  } catch (error, stackTrace) {
    stderr.writeln('FAIL: $error\n$stackTrace');
    result = 1;
  }
  exit(result);
}

Future<void> _run() async {
  final _Server server = await _Server.start();
  LinthraCore.ensureAvailable();
  await LinthraBridgeLoader.ensureReady();
  useLinuxSharedPreferencesStore();

  final ProviderContainer container = ProviderContainer(
    overrides: <Override>[
      ...productionApplicationOverrides(
        storedThemeMode: ThemeModePreference.system,
        storedAppLanguage: AppLanguage.english,
      ),
      subsonicSessionStoreProvider
          .overrideWithValue(InMemorySubsonicSessionStore()),
    ],
  );
  final ApplicationHandle lifecycle = await bootstrapApplication(container);
  runApp(
    UncontrolledProviderScope(
      container: container,
      child: LinthraApp(lifecycle: lifecycle),
    ),
  );

  final bool signedIn =
      await container.read(subsonicSettingsControllerProvider.notifier).signIn(
            url: server.address,
            username: 'listener',
            password: 'not-a-real-password',
          );
  if (!signedIn) {
    throw StateError('Could not sign in: '
        '${container.read(subsonicSettingsControllerProvider).statusMessage}');
  }

  // Signing in starts the first sync by itself.
  List<Track> tracks = const <Track>[];
  await _until('the library to sync', () async {
    tracks =
        await container.read(musicLibraryRepositoryProvider).getAllTracks();
    return tracks.isNotEmpty;
  });
  await container.read(playbackControllerProvider).playTrack(tracks.first);
  await _until('the song to play', () async {
    final PlaybackState state =
        container.read(playbackControllerProvider).state;
    return state.isPlaying && state.position > const Duration(seconds: 3);
  });
  // What the app sends on the side (now playing, cover, lyrics) comes after.
  await Future<void>.delayed(const Duration(seconds: 10));

  for (final String wanted in <String>['getAlbumList2', 'stream']) {
    if (!server.asked.contains(wanted)) {
      throw StateError('The app never asked for $wanted: ${server.asked}');
    }
  }
  stdout.writeln('ASKED: ${server.asked.join(' ')}');
  // The script reads this line to know which address was the configured one.
  stdout.writeln('SERVER: ${server.port}');
}

Future<void> _until(String what, Future<bool> Function() done) async {
  final Stopwatch clock = Stopwatch()..start();
  while (!await done()) {
    if (clock.elapsed > const Duration(seconds: 45)) {
      throw StateError('Timed out waiting for $what.');
    }
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
}

/// One album with one song, for whoever asks.
class _Server {
  _Server._(this._http) {
    _http.listen((HttpRequest request) => unawaited(_answer(request)));
  }

  static Future<_Server> start() async =>
      _Server._(await HttpServer.bind(InternetAddress.loopbackIPv4, 0));

  final HttpServer _http;
  final Set<String> asked = <String>{};

  int get port => _http.port;
  String get address => 'http://127.0.0.1:$port';

  static const Map<String, Object?> _song = <String, Object?>{
    'id': 'song-1',
    'title': 'Only Song',
    'album': 'Only Album',
    'albumId': 'album-1',
    'artist': 'Only Artist',
    'artistId': 'artist-1',
    'track': 1,
    'duration': 20,
    'suffix': 'wav',
    'contentType': 'audio/wav',
    'coverArt': 'album-1',
  };
  static const Map<String, Object?> _album = <String, Object?>{
    'id': 'album-1',
    'name': 'Only Album',
    'artist': 'Only Artist',
    'artistId': 'artist-1',
    'songCount': 1,
    'duration': 20,
    'coverArt': 'album-1',
  };

  Future<void> _answer(HttpRequest request) async {
    final String method =
        request.uri.pathSegments.last.replaceFirst('.view', '');
    asked.add(method);
    await request.drain<void>();
    final HttpResponse response = request.response;
    if (method == 'stream' || method == 'download') {
      response.headers.contentType = ContentType('audio', 'wav');
      response.add(_silence());
    } else if (method == 'getCoverArt') {
      response.statusCode = HttpStatus.notFound;
    } else {
      final String offset = request.uri.queryParameters['offset'] ?? '0';
      response.headers.contentType = ContentType.json;
      response.write(
        jsonEncode(<String, Object?>{
          'subsonic-response': <String, Object?>{
            'status': 'ok',
            'version': '1.16.1',
            'type': 'navidrome',
            'serverVersion': '0.58.0',
            if (method == 'getAlbumList2')
              'albumList2': <String, Object?>{
                'album': <Object?>[if (offset == '0') _album],
              },
            if (method == 'getAlbum')
              'album': <String, Object?>{
                ..._album,
                'song': <Object?>[_song],
              },
            if (method == 'getSong') 'song': _song,
          },
        }),
      );
    }
    await response.close();
  }

  static Uint8List _silence() {
    const int rate = 8000;
    final int size = rate * 2 * _songLength.inSeconds;
    final ByteData wav = ByteData(44 + size);
    void text(int at, String text) {
      for (int i = 0; i < text.length; i++) {
        wav.setUint8(at + i, text.codeUnitAt(i));
      }
    }

    text(0, 'RIFF');
    wav.setUint32(4, 36 + size, Endian.little);
    text(8, 'WAVEfmt ');
    wav.setUint32(16, 16, Endian.little);
    wav.setUint16(20, 1, Endian.little);
    wav.setUint16(22, 1, Endian.little);
    wav.setUint32(24, rate, Endian.little);
    wav.setUint32(28, rate * 2, Endian.little);
    wav.setUint16(32, 2, Endian.little);
    wav.setUint16(34, 16, Endian.little);
    text(36, 'data');
    wav.setUint32(40, size, Endian.little);
    return wav.buffer.asUint8List();
  }
}
