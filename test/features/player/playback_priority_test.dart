// The app's downloads follow its player: with a stream waiting for sound,
// none starts, and it does once the song plays.

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linthra/core/models/playback_source.dart';
import 'package:linthra/core/models/playback_state.dart';
import 'package:linthra/core/models/track.dart';
import 'package:linthra/core/services/download_scheduler.dart';
import 'package:linthra/data/repositories/download_repository_provider.dart';
import 'package:linthra/features/player/player_providers.dart';

import 'fake_playback_controller.dart';

void main() {
  test('downloads give way to the player the app plays through', () async {
    final FakePlaybackController player = FakePlaybackController();
    final ProviderContainer container = ProviderContainer(
      overrides: <Override>[
        playbackControllerProvider.overrideWithValue(player),
      ],
    );
    addTearDown(container.dispose);
    container.read(playbackPriorityProvider);
    final DownloadScheduler scheduler =
        container.read(downloadSchedulerProvider);
    const PlaybackState buffering = PlaybackState(
      status: PlaybackStatus.buffering,
      currentTrack: Track(id: 'a', title: 'a', uri: 'jellyfin:a'),
      source: PlaybackSource.streamingDirect,
    );

    player.emit(buffering);
    await pumpEventQueue();
    bool ran = false;
    final Future<void> download =
        scheduler.schedule<void>((_) async => ran = true);
    await pumpEventQueue();
    expect(ran, isFalse);

    player.emit(buffering.copyWith(status: PlaybackStatus.playing));
    await download;
    expect(ran, isTrue);
  });
}
