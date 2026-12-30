import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:audio_service/audio_service.dart' as audio;
import 'package:flutter_test/flutter_test.dart';
import 'package:linthra/core/models/album.dart';
import 'package:linthra/core/models/artist.dart';
import 'package:linthra/core/models/playback_failure.dart';
import 'package:linthra/core/models/playback_state.dart';
import 'package:linthra/core/models/playlist.dart';
import 'package:linthra/core/models/track.dart';
import 'package:linthra/core/repositories/music_library_repository.dart';
import 'package:linthra/core/services/car_session.dart';
import 'package:linthra/core/services/linthra_audio_handler.dart';
import 'package:linthra/core/services/media_browser_tree.dart';

import '../../features/library/fake_music_library_repository.dart';
import '../../features/player/fake_playback_controller.dart';
import 'fake_browse_repositories.dart';

const int _signInCode = 3;

class _FakeCar implements CarSession {
  bool signedOut = false;
  int opened = 0;
  final StreamController<void> _changes = StreamController<void>.broadcast();

  void change() => _changes.add(null);

  @override
  final CarLabels labels = CarLabels(
    library: 'Library',
    signIn: 'Sign in first',
    nothingFound: (String query) => 'No $query',
    playbackFailure: (PlaybackFailure failure) => 'Failed: ${failure.message}',
  );

  @override
  Stream<void> get changes => _changes.stream;

  @override
  Future<bool> needsSignIn() async => signedOut;

  @override
  void onOpened() => opened++;

  @override
  CarSearchResults search(List<Track> tracks, String query) => (
        artists: const <Artist>[Artist(id: 'ar', name: 'Radiohead')],
        albums: const <Album>[Album(id: 'al', title: 'Pablo Honey')],
        songs: <Track>[
          for (final Track track in tracks)
            if (track.title.contains(query)) track,
        ],
      );
}

/// A library a sync can add to.
class _GrowingLibrary extends FakeMusicLibraryRepository {
  _GrowingLibrary() : super(tracks: <Track>[]);
}

Track _song(String title, String artist, {String album = 'Album'}) => Track(
      id: '$artist-$title',
      title: title,
      uri: 'subsonic:$artist-$title',
      artistName: artist,
      albumName: album,
    );

final Track _creep = _song('Creep', 'Radiohead', album: 'Pablo Honey');
final Track _anyone = _song('Anyone', 'Radiohead', album: 'Pablo Honey');
final Track _halo = _song('Halo', 'Beyoncé');

Future<void> _settle() => Future<void>.delayed(const Duration(milliseconds: 1));

void main() {
  late FakePlaybackController controller;
  late _FakeCar car;
  final List<LinthraAudioHandler> handlers = <LinthraAudioHandler>[];

  setUp(() {
    controller = FakePlaybackController();
    car = _FakeCar();
  });

  tearDown(() async {
    for (final LinthraAudioHandler handler in handlers) {
      await handler.dispose();
    }
    handlers.clear();
    await controller.dispose();
  });

  LinthraAudioHandler start({
    MusicLibraryRepository? library,
    Set<String> favorites = const <String>{},
  }) {
    final LinthraAudioHandler handler = LinthraAudioHandler(
      controller,
      MediaBrowserTree(
        library ??
            FakeMusicLibraryRepository(tracks: <Track>[_anyone, _creep, _halo]),
        playlists: FakePlaylistRepository(<Playlist>[
          Playlist(id: 'p1', name: 'Road trip', trackIds: <String>[_halo.uri]),
        ]),
        favorites: FakeFavoritesRepository(favorites),
        car: car,
        random: Random(1),
      ),
      car: car,
      noticeFor: const Duration(milliseconds: 50),
    );
    handlers.add(handler);
    return handler;
  }

  Future<List<String>> titles(LinthraAudioHandler handler, String id) async =>
      <String>[
        for (final audio.MediaItem item in await handler.getChildren(id))
          item.title,
      ];

  group('tabs', () {
    test('are four, browsable and with an icon each', () async {
      final List<audio.MediaItem> tabs = await start().getChildren('root');

      expect(tabs.map((audio.MediaItem tab) => tab.title),
          <String>['Favorites', 'Playlists', 'Library', 'Offline']);
      expect(
          tabs.every((audio.MediaItem tab) => tab.playable == false), isTrue);
      // The release shrinker only keeps the icons it is told about.
      final String kept =
          File('android/app/src/automotive/res/raw/keep_automotive.xml')
              .readAsStringSync();
      for (final audio.MediaItem tab in tabs) {
        final String icon = tab.artUri!.pathSegments.last;
        expect(tab.artUri!.scheme, 'android.resource');
        expect(kept, contains('@drawable/$icon'));
        expect(
          <String>['main', 'automotive'].any((String set) =>
              File('android/app/src/$set/res/drawable/$icon.xml').existsSync()),
          isTrue,
          reason: '$icon is missing',
        );
      }
    });

    test('Library holds songs, albums and artists', () async {
      final LinthraAudioHandler handler = start();
      expect(await titles(handler, MediaId.carLibrary),
          <String>['Songs', 'Albums', 'Artists']);
      expect(await titles(handler, MediaId.library), contains('Creep'));
    });

    test('opening them says so, for the lists to be refreshed', () async {
      final LinthraAudioHandler handler = start();
      await handler.getChildren('root');
      await handler.getChildren(MediaId.carLibrary);
      expect(car.opened, 1);
    });

    test('Android Auto keeps its own root', () async {
      final LinthraAudioHandler handler = LinthraAudioHandler(
        controller,
        MediaBrowserTree(FakeMusicLibraryRepository(tracks: <Track>[_creep])),
      );
      handlers.add(handler);
      expect(await titles(handler, 'root'),
          <String>['Songs', 'Albums', 'Artists', 'Queue']);
    });
  });

  group('signed out', () {
    test('asks to sign in and lists nothing', () async {
      car.signedOut = true;
      final LinthraAudioHandler handler = start();
      await _settle();

      final audio.PlaybackState state = handler.playbackState.value;
      expect(state.processingState, audio.AudioProcessingState.error);
      expect(state.errorCode, _signInCode);
      expect(state.errorMessage, 'Sign in first');
      expect(state.playing, isFalse);
      expect(await handler.getChildren('root'), isEmpty);
    });

    test('signing in clears the message and has the car list again', () async {
      car.signedOut = true;
      final LinthraAudioHandler handler = start();
      final List<Object> asked = <Object>[];
      final StreamSubscription<Object> sub =
          handler.subscribeToChildren('root').listen(asked.add);
      await _settle();
      asked.clear();

      car.signedOut = false;
      car.change();
      await _settle();

      expect(handler.playbackState.value.errorCode, isNull);
      expect(handler.playbackState.value.processingState,
          audio.AudioProcessingState.idle);
      expect(asked, hasLength(1));
      expect(await handler.getChildren('root'), hasLength(4));
      await sub.cancel();
    });

    test('a song that is there anyway plays without the message', () async {
      car.signedOut = true;
      final LinthraAudioHandler handler = start();
      await _settle();
      controller.emit(
          PlaybackState(status: PlaybackStatus.playing, currentTrack: _creep));
      await _settle();
      expect(handler.playbackState.value.errorCode, isNull);
      expect(handler.playbackState.value.playing, isTrue);
    });
  });

  test('a sync shows up without waiting for the snapshot to age', () async {
    final _GrowingLibrary library = _GrowingLibrary();
    final LinthraAudioHandler handler = start(library: library);
    expect(await titles(handler, MediaId.library),
        <String>['Sync your library first']);

    library.tracks.add(_creep);
    car.change();
    await _settle();
    expect(await titles(handler, MediaId.library), <String>['Creep']);
  });

  test('offers shuffle and favorite next to the song, not Stop', () async {
    final LinthraAudioHandler handler = start();
    await controller.playTracks(<Track>[_creep, _anyone]);
    await _settle();

    final List<audio.MediaControl> controls =
        handler.playbackState.value.controls;
    expect(controls, isNot(contains(audio.MediaControl.stop)));
    expect(
      controls.map((audio.MediaControl control) => control.customAction?.name),
      containsAllInOrder(<String>['shuffle', 'favorite']),
    );
  });

  group('playback failures', () {
    const PlaybackFailure offline = PlaybackFailure(
      kind: PlaybackFailureKind.temporarySource,
      message: 'no network',
    );
    const PlaybackFailure rejected = PlaybackFailure(
      kind: PlaybackFailureKind.sourceSignInRequired,
      message: 'session rejected',
    );

    test('are said, and one that needs a sign-in offers it', () async {
      final LinthraAudioHandler handler = start();
      controller.emit(PlaybackState(
          status: PlaybackStatus.error,
          currentTrack: _creep,
          failure: offline));
      await _settle();
      expect(handler.playbackState.value.errorMessage, 'Failed: no network');
      expect(handler.playbackState.value.errorCode, isNot(_signInCode));

      controller.emit(PlaybackState(
          status: PlaybackStatus.error,
          currentTrack: _creep,
          failure: rejected));
      await _settle();
      expect(handler.playbackState.value.errorCode, _signInCode);
    });

    test('are left to the phone on Android Auto', () async {
      final LinthraAudioHandler handler = LinthraAudioHandler(
        controller,
        MediaBrowserTree(FakeMusicLibraryRepository(tracks: <Track>[_creep])),
      );
      handlers.add(handler);
      controller.emit(PlaybackState(
          status: PlaybackStatus.error,
          currentTrack: _creep,
          failure: rejected));
      await _settle();
      expect(handler.playbackState.value.errorCode, isNull);
      expect(handler.playbackState.value.errorMessage, isNull);
    });
  });

  group('spoken requests', () {
    test('play what they name', () async {
      final LinthraAudioHandler handler = start();

      await handler.playFromSearch('creep by radiohead');
      expect(controller.state.currentTrack, _creep);
      expect(controller.state.upNext, <Track>[_anyone],
          reason: 'the music goes on with the same artist');

      await handler.playFromSearch('road trip');
      expect(controller.state.currentTrack, _halo);

      await handler.playFromSearch(
        'beyonce',
        <String, dynamic>{'android.intent.extra.artist': 'Beyoncé'},
      );
      expect(controller.state.currentTrack, _halo);
    });

    test('"play music" goes on with the queue', () async {
      final LinthraAudioHandler handler = start();
      controller.emit(
          PlaybackState(status: PlaybackStatus.paused, currentTrack: _creep));
      await handler.playFromSearch('');
      expect(controller.playCount, 1);
    });

    test('"play music" with nothing queued picks from the favorites', () async {
      final LinthraAudioHandler handler = start(favorites: <String>{_halo.uri});
      await handler.playFromSearch('');
      expect(controller.state.currentTrack, _halo);
    });

    test('without a match leave the music alone', () async {
      final LinthraAudioHandler handler = start();
      controller.emit(
          PlaybackState(status: PlaybackStatus.playing, currentTrack: _creep));
      await handler.playFromSearch('zzyzx');
      expect(controller.state.currentTrack, _creep);
      expect(handler.playbackState.value.errorMessage, 'No zzyzx');
      expect(handler.playbackState.value.playing, isTrue,
          reason: 'not an error state: the song goes on under the message');

      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(handler.playbackState.value.errorMessage, isNull);
    });

    test('a pause while one is looked up wins', () async {
      final LinthraAudioHandler handler = start();
      final Future<void> spoken = handler.playFromSearch('creep');
      await handler.pause();
      await spoken;
      expect(controller.state.currentTrack, isNull);
    });

    test('the newest of two wins', () async {
      final LinthraAudioHandler handler = start();
      final Future<void> first = handler.playFromSearch('creep');
      final Future<void> second = handler.playFromSearch('halo');
      await Future.wait(<Future<void>>[first, second]);
      expect(controller.state.currentTrack, _halo);
    });

    test('are still not acted on for Android Auto', () async {
      final LinthraAudioHandler handler = LinthraAudioHandler(
        controller,
        MediaBrowserTree(FakeMusicLibraryRepository(tracks: <Track>[_creep])),
      );
      handlers.add(handler);
      await handler.playFromSearch('creep');
      expect(controller.state.currentTrack, isNull);
      expect(await handler.search('Creep'), isEmpty);
    });
  });

  test('a search result plays when picked', () async {
    final LinthraAudioHandler handler = start();
    final List<audio.MediaItem> found = await handler.search('Creep');
    expect(found.map((audio.MediaItem item) => item.title),
        <String>['Radiohead', 'Pablo Honey', 'Creep']);
    await handler.playFromMediaId(found.last.id);
    expect(controller.state.currentTrack, _creep);
  });
}
