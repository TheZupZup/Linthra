// The real app, end to end, on a real device or desktop runner.
//
// One first launch, the way a new user meets Linthra: onboarding, a local
// music folder, the scan, the library, playback and the queue, all through
// the production startup graph `main()` builds (the SQLite catalog, the
// Rust core, the real playback engine: libmpv on Linux, ExoPlayer on
// Android). Only three things are swapped, each for a reason:
//
//  * the folder picker, which is a system dialog a test can't press;
//  * where the app keeps its data, pointed at a throwaway folder so a run
//    never touches a real profile (see ThrowawayAppStorage);
//  * on Linux, libmpv's audio output, set to `null` because a CI runner has
//    no sound card. It still paces samples against the clock, so position,
//    pause and track changes behave as they do with speakers.
//
// What this can't tell you: whether the sound that comes out is right
// (bit depth, sample rate, the DAC path), and anything that only happens
// with a SAF folder grant on a real phone, or most of what comes from
// Android's MediaStore, such as its artwork. Those stay manual checks.
//
// Run it:
//   Linux:   xvfb-run -a -s "-screen 0 1600x1000x24" \
//              flutter test integration_test -d linux
//   Android: bash scripts/android_integration_tests.sh <emulator id>

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:just_audio_media_kit/just_audio_media_kit.dart';
import 'package:linthra/app/application_lifecycle.dart';
import 'package:linthra/app/linthra_app.dart';
import 'package:linthra/core/diagnostics/safe_event_log.dart';
import 'package:linthra/core/models/app_language.dart';
import 'package:linthra/core/models/playback_state.dart';
import 'package:linthra/core/models/replay_gain.dart';
import 'package:linthra/core/models/track.dart';
import 'package:linthra/core/native/linthra_bridge.dart';
import 'package:linthra/core/native/linthra_core.dart';
import 'package:linthra/core/native/native_tags.dart';
import 'package:linthra/core/services/folder_picker_service.dart';
import 'package:linthra/core/sources/local/android_media_library.dart';
import 'package:linthra/core/sources/local/filesystem_local_metadata_reader.dart';
import 'package:linthra/core/sources/local/method_channel_android_media_library.dart';
import 'package:linthra/core/sources/local/saf_document_lister.dart';
import 'package:linthra/data/repositories/linux_shared_preferences_store.dart';
import 'package:linthra/data/repositories/theme_mode_store_provider.dart';
import 'package:linthra/features/library/album_detail_screen.dart';
import 'package:linthra/features/library/library_providers.dart';
import 'package:linthra/features/library/widgets/album_grid.dart';
import 'package:linthra/features/library/widgets/track_tile.dart';
import 'package:linthra/features/onboarding/onboarding_screen.dart';
import 'package:linthra/features/player/player_providers.dart';
import 'package:linthra/features/settings/source/local_music_controller.dart';

import 'support/android_output.dart';
import 'support/fixture_library.dart';
import 'support/test_storage.dart';

/// A folder whose files the Rust tag reader "can't answer for", standing in
/// for the core breaking mid-session. Matched on the path, because the read
/// runs on a parser isolate that shares nothing else with the test.
const String _brokenCoreMarker = 'linthra_broken_core_';

NativeTagRead? _tagsWithBrokenCore(String path, bool withCover) =>
    path.contains(_brokenCoreMarker) ? null : readNativeTags(path, withCover);

/// Hands the app the folders the test chose, one per picker call.
class _ScriptedFolderPicker implements FolderPickerService {
  final List<String> _next = <String>[];

  void willPick(String folder) => _next.add(folder);

  @override
  Future<String?> pickFolder() async =>
      _next.isEmpty ? null : _next.removeAt(0);
}

void main() {
  final IntegrationTestWidgetsFlutterBinding binding =
      IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  // Frames as the app would get them, not only when the test pumps: the
  // engine, the scan and the timers all run on their own schedule here.
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;
  // A tap that lands on something else is a failure, not a warning.
  WidgetController.hitTestWarningShouldBeFatal = true;

  androidOutputTests();

  // The gain comes from the Rust core over JNI, which only a device can run.
  testWidgets(
    'a device library scan reads how loud each song is',
    (WidgetTester tester) async {
      const MethodChannelAndroidMediaLibrary library =
          MethodChannelAndroidMediaLibrary();
      // Granted from outside, by scripts/android_integration_tests.sh.
      final Stopwatch clock = Stopwatch()..start();
      AndroidMusicPermissionStatus access = await library.permissionStatus();
      while (access != AndroidMusicPermissionStatus.allowed) {
        if (clock.elapsed > const Duration(seconds: 30)) {
          fail('Music access is still ${access.name} after 30s.');
        }
        await Future<void>.delayed(const Duration(milliseconds: 500));
        access = await library.permissionStatus();
      }

      Future<Map<String, ReplayGain?>> gains() async => <String, ReplayGain?>{
            for (final SafAudioDocument song
                in (await library.listDeviceAudio()).documents)
              if (song.name.startsWith('gain_'))
                song.name: song.metadata?.replayGain,
          };

      const ReplayGain tagged = ReplayGain(
        trackGainDb: -7.03,
        trackPeak: 0.988553,
        albumGainDb: -6.5,
        albumPeak: 1.021,
      );
      const Map<String, ReplayGain> expected = <String, ReplayGain>{
        'gain_flac.flac': tagged,
        'gain_id3v24.mp3': tagged,
        'gain_broken.flac': ReplayGain.none,
      };
      expect(await gains(), expected);
      expect(await gains(), expected,
          reason: 'the second scan, from the cache');
    },
    skip: !Platform.isAndroid,
  );

  testWidgets('first launch: pick a folder, browse it, play it', (
    WidgetTester tester,
  ) async {
    final ThrowawayAppStorage storage = await ThrowawayAppStorage.install();
    final FixtureLibrary library =
        await FixtureLibrary.create(Directory(storage.root.path));
    final _ScriptedFolderPicker picker = _ScriptedFolderPicker();
    addTearDown(() async {
      await library.delete();
      await storage.delete();
    });

    final ApplicationHandle app = await _launch(tester, picker);
    addTearDown(app.shutdown);
    final ProviderContainer container = app.container;

    // Onboarding: welcome, then the source list, then the local folder.
    await _tapText(tester, 'Get started');
    picker.willPick(library.root.path);
    await _tapText(tester, 'Local music');

    // The scan ends on the library with both albums in it.
    await _pumpUntil(
      tester,
      () => find.byType(OnboardingScreen).evaluate().isEmpty,
      'onboarding to hand over to the library',
      timeout: const Duration(seconds: 60),
    );
    await _tapText(tester, 'Albums');
    await _pumpUntil(
      tester,
      () =>
          _albumCard(FixtureLibrary.discAlbum).evaluate().isNotEmpty &&
          _albumCard(FixtureLibrary.cueAlbum).evaluate().isNotEmpty,
      'both fixture albums in the Albums tab',
    );

    // The two-disc album: four songs, in disc order. Ordered by track
    // number alone it would interleave.
    await _tapFinder(tester, _albumCard(FixtureLibrary.discAlbum));
    await _pumpUntil(
      tester,
      () => _albumTracks().length == FixtureLibrary.discTracks.length,
      'the two-disc album open with its four songs',
    );
    final List<Track> discTracks = _albumTracks();
    expect(
      discTracks.map((Track track) => track.title),
      FixtureLibrary.discTracks.map((FixtureTrack track) => track.title),
    );
    if (Platform.isLinux) {
      // Only the Linux reader takes tags from the file itself. Android reads
      // them from MediaStore or SAF, which a plain folder doesn't go
      // through, so there the titles above come from the file names.
      expect(
        discTracks.map((Track track) => track.discNumber),
        <int>[1, 1, 2, 2],
      );
      expect(
        discTracks.map((Track track) => track.trackNumber),
        <int>[1, 2, 1, 2],
      );
      for (final Track track in discTracks) {
        expect(track.artistName, FixtureLibrary.artist);
        expect(track.albumName, FixtureLibrary.discAlbum);
        expect(track.duration, FixtureLibrary.songLength);
      }
    }

    // Playback: tapping the first song plays the album from there.
    await tester.tap(find.text('Opening').last);
    PlaybackState state = await _waitForPlayback(
      tester,
      container,
      (PlaybackState s) => s.isPlaying && s.currentTrack?.title == 'Opening',
      'Opening playing',
    );
    expect(
      state.upNext.map((Track track) => track.title),
      <String>['Morning', 'Second Start', 'Closing'],
    );
    await _waitForPlayback(
      tester,
      container,
      (PlaybackState s) => s.position >= const Duration(seconds: 1),
      'the position moving past one second',
    );

    // Pause holds the position.
    await tester.tap(find.byTooltip('Pause').first);
    state = await _waitForPlayback(
      tester,
      container,
      (PlaybackState s) => s.status == PlaybackStatus.paused,
      'paused',
    );
    final Duration held = state.position;
    await tester.pump(const Duration(seconds: 1));
    expect(
      _playback(container).position - held,
      lessThan(const Duration(milliseconds: 400)),
      reason: 'a paused song must not keep moving',
    );

    // Play again, then Next.
    await tester.tap(find.byTooltip('Play').first);
    await _waitForPlayback(
      tester,
      container,
      (PlaybackState s) => s.isPlaying,
      'playing again',
    );
    await tester.tap(find.byTooltip('Next').first);
    state = await _waitForPlayback(
      tester,
      container,
      (PlaybackState s) => s.isPlaying && s.currentTrack?.title == 'Morning',
      'Next to Morning',
    );
    expect(state.previous.map((Track track) => track.title), <String>[
      'Opening',
    ]);

    // Queue edits while playing: Closing moved ahead of Second Start, then
    // removed. The song playing is never touched.
    container.read(playbackControllerProvider).reorderQueue(1, 0);
    state = await _waitForPlayback(
      tester,
      container,
      (PlaybackState s) =>
          s.upNext.map((Track t) => t.title).join(',') ==
          'Closing,Second Start',
      'Closing moved up',
    );
    expect(state.currentTrack?.title, 'Morning');
    container.read(playbackControllerProvider).removeFromQueue(0);
    state = await _waitForPlayback(
      tester,
      container,
      (PlaybackState s) =>
          s.upNext.map((Track t) => t.title).join(',') == 'Second Start',
      'Closing removed',
    );
    expect(state.isPlaying, isTrue);

    // The end of a song moves on by itself.
    await container
        .read(playbackControllerProvider)
        .seek(FixtureLibrary.songLength - const Duration(seconds: 1));
    await _waitForPlayback(
      tester,
      container,
      (PlaybackState s) =>
          s.isPlaying && s.currentTrack?.title == 'Second Start',
      'Morning ending into Second Start',
      timeout: const Duration(seconds: 20),
    );

    // The CUE album: one file, three songs, each its own length, each
    // starting at its own zero.
    await _backToAlbums(tester);
    await _tapFinder(tester, _albumCard(FixtureLibrary.cueAlbum));
    await _pumpUntil(
      tester,
      () => _albumTracks().length == FixtureLibrary.cueTitles.length,
      'the CUE album open with its three songs',
    );
    expect(_albumTracks().map((Track track) => track.title),
        FixtureLibrary.cueTitles);
    await tester.tap(find.text('Middle Song').last);
    state = await _waitForPlayback(
      tester,
      container,
      (PlaybackState s) =>
          s.isPlaying &&
          s.currentTrack?.title == 'Middle Song' &&
          s.position >= const Duration(milliseconds: 500),
      'Middle Song playing',
    );
    expect(state.duration, FixtureLibrary.songLength);
    expect(
      state.position,
      lessThan(FixtureLibrary.songLength),
      reason: 'a CUE song counts from its own start, not the file\'s',
    );
    expect(state.upNext.map((Track track) => track.title), <String>['Encore']);
    await container.read(playbackControllerProvider).pause();

    // The Rust core breaking mid-session (Linux, where the tag reader has a
    // second track). A folder added after the break is still read, through
    // the package reader, and what was already in the library stays.
    if (Platform.isLinux) {
      final FixtureLibrary broken = await FixtureLibrary.create(
        await Directory('${storage.root.path}/$_brokenCoreMarker')
            .create(recursive: true),
        album: 'After The Break',
      );
      picker.willPick(broken.root.path);
      await container.read(localMusicControllerProvider.notifier).addFolder();
      await _backToAlbums(tester);
      await _pumpUntil(
        tester,
        () => _albumCard('After The Break').evaluate().isNotEmpty,
        'the album read after the break',
      );
      expect(
        SafeEventLog.instance.lines,
        contains('rust-rail: tags:unavailable'),
      );
      await _tapFinder(tester, _albumCard('After The Break'));
      await _pumpUntil(
        tester,
        () => _albumTracks().length == FixtureLibrary.discTracks.length,
        'the album read after the break, open',
      );
      // The package reader got the titles from the tags, not the names.
      expect(
        _albumTracks().map((Track track) => track.title).toSet(),
        FixtureLibrary.discTracks.map((FixtureTrack t) => t.title).toSet(),
      );
      await _backToAlbums(tester);
      expect(_albumCard(FixtureLibrary.discAlbum), findsOneWidget);
      expect(_albumCard(FixtureLibrary.cueAlbum), findsOneWidget);
    }
  });
}

/// What `main()` does, minus `runApp`'s own binding and the version flag.
Future<ApplicationHandle> _launch(
  WidgetTester tester,
  _ScriptedFolderPicker picker,
) async {
  if (Platform.isLinux) {
    JustAudioMediaKit.mpvProperties = <String, String>{
      'ao': Platform.environment['LINTHRA_INTEGRATION_AO'] ?? 'null',
    };
  }
  LinthraCore.ensureAvailable();
  await LinthraBridgeLoader.ensureReady();
  if (Platform.isLinux) useLinuxSharedPreferencesStore();

  final ProviderContainer container = ProviderContainer(
    overrides: <Override>[
      ...productionApplicationOverrides(
        storedThemeMode: await readStoredThemeMode(),
        // English whatever the runner's locale, since the test finds
        // buttons by their labels.
        storedAppLanguage: AppLanguage.english,
      ),
      folderPickerServiceProvider.overrideWithValue(picker),
      if (Platform.isLinux)
        localMetadataReaderProvider.overrideWith((Ref ref) {
          final FilesystemLocalMetadataReader reader =
              FilesystemLocalMetadataReader(nativeRead: _tagsWithBrokenCore);
          ref.onDispose(() => unawaited(reader.close()));
          return reader;
        }),
    ],
  );
  final ApplicationHandle handle = await bootstrapApplication(container);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: LinthraApp(lifecycle: handle),
    ),
  );
  await tester.pump(const Duration(milliseconds: 500));
  return handle;
}

Finder _albumCard(String title) => find.descendant(
      of: find.byType(AlbumGrid),
      matching: find.text(title),
    );

/// The songs the open album page lists, in its order.
List<Track> _albumTracks() {
  final Finder tiles = find.descendant(
    of: find.byType(AlbumDetailScreen),
    matching: find.byType(TrackTile),
  );
  return <Track>[
    for (final Element element in tiles.evaluate())
      () {
        final TrackTile tile = element.widget as TrackTile;
        return tile.tracks[tile.index];
      }(),
  ];
}

PlaybackState _playback(ProviderContainer container) =>
    container.read(playbackControllerProvider).state;

/// Back to the album grid with the system back action, as a phone user
/// would: on a phone, playing a song can open the full player over the album
/// page, so it may take more than one. On a wide window the album opens in a
/// pane next to the grid, and there is nothing to leave.
Future<void> _backToAlbums(WidgetTester tester) async {
  for (int presses = 0; presses < 3; presses++) {
    if (find.byType(AlbumGrid).hitTestable().evaluate().isNotEmpty) return;
    await tester.binding.handlePopRoute();
    await tester.pump(const Duration(milliseconds: 500));
  }
  await _pumpUntil(
    tester,
    () => find.byType(AlbumGrid).hitTestable().evaluate().isNotEmpty,
    'the album grid after pressing back',
    timeout: const Duration(seconds: 5),
  );
}

/// Scrolls [finder] into view first: a card past the fold isn't tappable.
Future<void> _tapFinder(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder.first);
  await tester.pump(const Duration(milliseconds: 300));
  await tester.tap(finder.first);
  await tester.pump(const Duration(milliseconds: 300));
}

Future<void> _tapText(WidgetTester tester, String text) async {
  await _pumpUntil(
    tester,
    () => find.text(text).evaluate().isNotEmpty,
    '"$text" on screen',
  );
  await tester.tap(find.text(text).last);
  await tester.pump(const Duration(milliseconds: 300));
}

Future<PlaybackState> _waitForPlayback(
  WidgetTester tester,
  ProviderContainer container,
  bool Function(PlaybackState state) done,
  String what, {
  Duration timeout = const Duration(seconds: 15),
}) async {
  await _pumpUntil(
    tester,
    () => done(_playback(container)),
    what,
    timeout: timeout,
    describe: () => _describe(_playback(container)),
  );
  return _playback(container);
}

/// Pumps real frames until [done], or fails naming [what] it waited for.
Future<void> _pumpUntil(
  WidgetTester tester,
  bool Function() done,
  String what, {
  Duration timeout = const Duration(seconds: 30),
  String Function()? describe,
}) async {
  final Stopwatch clock = Stopwatch()..start();
  while (!done()) {
    if (clock.elapsed > timeout) {
      fail('Timed out after ${timeout.inSeconds}s waiting for $what.'
          '${describe == null ? '' : ' Last state: ${describe()}'}');
    }
    await tester.pump(const Duration(milliseconds: 100));
  }
}

String _describe(PlaybackState state) =>
    '${state.status.name} "${state.currentTrack?.title}" '
    'at ${state.position.inMilliseconds}ms of '
    '${state.duration.inMilliseconds}ms, '
    'next ${state.upNext.map((Track t) => t.title).toList()}, '
    'failure ${state.failure?.message}';
