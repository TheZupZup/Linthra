import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/catalog/source_priority.dart';
import '../../core/catalog/track_unifier.dart';
import '../../core/models/play_history.dart';
import '../../core/models/track.dart';
import '../../core/native/api/library.dart' show Positions;
import '../../core/native/api/smart_mixes.dart';
import '../../core/repositories/download_repository.dart';
import '../../core/repositories/download_store.dart';
import '../../core/repositories/library_added_store.dart';
import '../../data/repositories/download_repository_provider.dart';
import '../../data/repositories/library_added_store_provider.dart';
import '../../data/repositories/music_library_repository_provider.dart';
import '../../data/repositories/play_history_repository_provider.dart';
import '../library/library_controller.dart';
import '../library/library_state.dart';
import '../library/source_preference_controller.dart';
import '../player/favorites_providers.dart';

/// Streams the on-device play history for the UI; emits on every recorded play
/// so "Recently played" / "Most played" / "Never played" stay live.
final playHistoryProvider = StreamProvider<PlayHistory>((ref) {
  return ref.watch(playHistoryRepositoryProvider).historyStream;
});

/// The set of fully-downloaded (offline) cache keys, recomputed whenever the
/// download status map changes, so the "Downloaded" mix tracks the cache. The
/// status map's keys are the provider-aware cache keys, so a download of one
/// provider's copy never pulls a same-id copy from another provider into the mix.
final _downloadedTrackKeysProvider = StreamProvider<Set<String>>((ref) {
  final DownloadRepository repository = ref.watch(downloadRepositoryProvider);
  return repository.statusStream.map((Map<String, DownloadStatus> statuses) {
    return <String>{
      for (final MapEntry<String, DownloadStatus> entry in statuses.entries)
        if (entry.value == DownloadStatus.downloaded) entry.key,
    };
  });
});

/// The signals every (non-random) mix is derived from, gathered once. Re-runs
/// when favourites, play history, or the downloaded set change so the mixes and
/// their counts stay live; the catalog and added-timestamps are read on demand.
typedef SmartMixInputs = ({
  List<Track> allTracks,
  PlayHistory history,
  Map<String, DateTime> addedAt,
  Set<String> favoriteIds,
  Set<String> downloadedKeys,
});

final smartMixInputsProvider = FutureProvider<SmartMixInputs>((ref) async {
  // Establish every dependency synchronously, before any await, so the provider
  // reacts to all of them (Riverpod tracks watches made during the sync phase).
  final library = ref.watch(musicLibraryRepositoryProvider);
  final addedStore = ref.watch(libraryAddedStoreProvider);
  final PlayHistory history =
      ref.watch(playHistoryProvider).valueOrNull ?? PlayHistory.empty;
  final Set<String> favoriteIds =
      ref.watch(favoriteIdsProvider).valueOrNull ?? const <String>{};
  final Set<String> downloadedKeys =
      ref.watch(_downloadedTrackKeysProvider).valueOrNull ?? const <String>{};
  // The catalog itself changes too (a scan, a sync, a removed folder or song,
  // a disconnected server), and the library reloads after each of those.
  ref.watch(libraryControllerProvider.select((LibraryState s) => s.tracks));

  final List<Track> allTracks = await library.getAllTracks();
  final Map<String, DateTime> addedAt = await addedStore.load();

  return (
    allTracks: allTracks,
    history: history,
    addedAt: addedAt,
    favoriteIds: favoriteIds,
    downloadedKeys: downloadedKeys,
  );
});

/// A mix paired with how many tracks it currently holds, for the list screen.
typedef SmartMixSummary = ({MixKind kind, int trackCount});

/// Every smart mix with its live track count, in display order. Shows all mixes
/// (even empty ones) so the section is stable and discoverable; an empty mix
/// presents a friendly empty state when opened.
final smartMixesProvider = FutureProvider<List<SmartMixSummary>>((ref) async {
  final SourcePriority priority = ref.watch(librarySourcePriorityProvider);
  final SmartMixInputs inputs = await ref.watch(smartMixInputsProvider.future);
  final List<List<Track>> mixes = _pick(MixKind.values, inputs, priority);
  return <SmartMixSummary>[
    for (final MixKind kind in MixKind.values)
      (kind: kind, trackCount: mixes[kind.index].length),
  ];
});

/// The tracks of one mix. Auto-disposed so each visit recomputes - which gives
/// the random mix a fresh shuffle every time it's opened while keeping it
/// stable for the duration of that visit.
final smartMixTracksProvider = FutureProvider.autoDispose
    .family<List<Track>, MixKind>((ref, MixKind kind) async {
  final SourcePriority priority = ref.watch(librarySourcePriorityProvider);
  // The random mix needs only the catalog; not watching the other signals
  // keeps it from reshuffling when an unrelated favourite or play is recorded.
  final SmartMixInputs inputs = kind == MixKind.random
      ? (
          allTracks:
              await ref.watch(musicLibraryRepositoryProvider).getAllTracks(),
          history: PlayHistory.empty,
          addedAt: const <String, DateTime>{},
          favoriteIds: const <String>{},
          downloadedKeys: const <String>{},
        )
      : await ref.watch(smartMixInputsProvider.future);
  return _pick(<MixKind>[kind], inputs, priority).single;
});

/// The tracks of each of [kinds], which the Rust core picks
/// (native/linthra_core/src/smart_mixes.rs), a song held by a main server and
/// its backup once.
///
/// Each signal is looked up by the key it is stored under, which names the
/// provider, so a play or a heart never counts for another provider's track
/// that happens to have the same id.
List<List<Track>> _pick(
  List<MixKind> kinds,
  SmartMixInputs inputs,
  SourcePriority priority,
) {
  final List<Track> tracks = inputs.allTracks;
  final List<Positions> mixes = smartMixes(
    kinds: kinds,
    songs: <MixSong>[
      for (final Track track in tracks)
        MixSong(
          favorite: inputs.favoriteIds.contains(track.uri),
          downloaded: inputs.downloadedKeys
              .contains(CachedTrack.cacheKeyForTrack(track)),
          addedMicros:
              libraryAddedAt(track, inputs.addedAt)?.microsecondsSinceEpoch,
          plays: inputs.history.playCountFor(track.uri),
          playedMicros:
              inputs.history.lastPlayedFor(track.uri)?.microsecondsSinceEpoch,
        ),
    ],
    seed: Random().nextInt(1 << 32),
  );
  return <List<Track>>[
    for (final Positions mix in mixes)
      oneCopyPerSong(
        <Track>[for (final int i in mix.positions) tracks[i]],
        priority,
      ),
  ];
}
