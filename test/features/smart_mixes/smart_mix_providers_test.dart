// What the smart mixes tell the Rust core of each song. The rules themselves
// are tested in native/linthra_core/src/smart_mixes.rs.
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linthra/core/models/play_history.dart';
import 'package:linthra/core/models/track.dart';
import 'package:linthra/core/native/api/smart_mixes.dart';
import 'package:linthra/core/repositories/download_store.dart';
import 'package:linthra/features/smart_mixes/smart_mix_providers.dart';

/// Two servers giving different songs the same id.
const Track _jellyfin = Track(id: '7', title: 'One', uri: 'jellyfin:7');
const Track _subsonic = Track(id: '7', title: 'Two', uri: 'subsonic:7');
final Track _dated = Track(
  id: '8',
  title: 'Three',
  uri: 'jellyfin:8',
  serverAddedAt: DateTime(2020),
);

void main() {
  test('each signal counts for the song it was recorded for, and no other',
      () async {
    final ProviderContainer container = ProviderContainer(
      overrides: <Override>[
        smartMixInputsProvider.overrideWith(
          (_) async => (
            allTracks: <Track>[_dated, _jellyfin, _subsonic],
            history: PlayHistory(
              stats: <String, TrackPlayStats>{
                'jellyfin:7': TrackPlayStats(
                  playCount: 2,
                  lastPlayedAt: DateTime(2024),
                ),
                'jellyfin:8': TrackPlayStats(
                  playCount: 1,
                  lastPlayedAt: DateTime(2024, 2),
                ),
              },
            ),
            // The server's own date wins over when the song was first seen.
            addedAt: <String, DateTime>{
              'jellyfin:7': DateTime(2023),
              'subsonic:7': DateTime(2024),
              'jellyfin:8': DateTime(2025),
            },
            favoriteIds: const <String>{'subsonic:7', 'jellyfin:gone'},
            downloadedKeys: <String>{CachedTrack.cacheKeyForTrack(_jellyfin)},
          ),
        ),
      ],
    );
    addTearDown(container.dispose);
    Future<List<String>> mix(MixKind kind) async => <String>[
          for (final Track t
              in await container.read(smartMixTracksProvider(kind).future))
            t.uri,
        ];

    expect(await mix(MixKind.recentlyAdded),
        <String>['subsonic:7', 'jellyfin:7', 'jellyfin:8']);
    expect(await mix(MixKind.recentlyPlayed),
        <String>['jellyfin:8', 'jellyfin:7']);
    expect(await mix(MixKind.mostPlayed), <String>['jellyfin:7', 'jellyfin:8']);
    expect(await mix(MixKind.favorites), <String>['subsonic:7']);
    expect(await mix(MixKind.downloaded), <String>['jellyfin:7']);
    expect(await mix(MixKind.neverPlayed), <String>['subsonic:7']);

    final List<SmartMixSummary> all =
        await container.read(smartMixesProvider.future);
    expect(
      <MixKind, int>{for (final SmartMixSummary s in all) s.kind: s.trackCount},
      <MixKind, int>{
        MixKind.recentlyAdded: 3,
        MixKind.recentlyPlayed: 2,
        MixKind.mostPlayed: 2,
        MixKind.favorites: 1,
        MixKind.downloaded: 1,
        MixKind.random: 3,
        MixKind.neverPlayed: 1,
      },
    );
  });
}
