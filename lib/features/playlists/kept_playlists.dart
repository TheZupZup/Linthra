import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models/bulk_download_summary.dart';
import '../../core/models/playlist.dart';
import '../../core/models/track.dart';
import '../../core/native/api/kept_playlists.dart' as rust;
import '../../core/native/linthra_bridge.dart';
import '../../core/repositories/download_repository.dart';
import '../../core/repositories/download_store.dart';
import '../../core/services/connectivity_service.dart';
import '../../core/services/offline_cache_manager.dart';
import '../../data/repositories/download_repository_provider.dart';
import '../../data/repositories/host_platform_provider.dart';
import '../../data/repositories/kept_playlists_store_provider.dart';
import '../../data/repositories/music_library_repository_provider.dart';
import '../../data/repositories/playlist_repository_provider.dart';
import '../../data/repositories/song_origins_provider.dart';
import '../downloads/bulk_download_controller.dart';
import '../downloads/download_providers.dart';
import '../library/library_controller.dart';
import '../library/library_state.dart';
import 'playlist_providers.dart';

/// Which playlists are kept offline.
@immutable
class KeptPlaylists {
  const KeptPlaylists({this.ids = const <String>{}, this.outOfSpace = false});

  final Set<String> ids;

  /// Whether the last songs asked for were refused for lack of room.
  final bool outOfSpace;
}

/// Keeps the playlists the listener ticked downloaded: their songs now, and
/// the ones added to them later, while the app is open.
///
/// What to download and what to protect is decided in Rust
/// (native/linthra_core/src/kept_playlists.rs). The downloads themselves go
/// through the same repository as any other, so the Wi-Fi setting and the
/// cache limit hold here too, and nothing the listener downloaded is evicted
/// to make room for them.
class KeptPlaylistsController extends Notifier<KeptPlaylists> {
  KeptPlaylistsController({this.settle = const Duration(milliseconds: 600)});

  /// How long changes are gathered before looking at them: a sync or a run of
  /// downloads makes many.
  final Duration settle;

  /// How often coming back to the app asks again for what failed.
  static const Duration retryEvery = Duration(minutes: 15);

  rust.KeptPlaylistsBook? _book;
  Future<void>? _loading;
  final List<ProviderSubscription<Object?>> _subscriptions =
      <ProviderSubscription<Object?>>[];
  StreamSubscription<Map<String, DownloadStatus>>? _statuses;
  StreamSubscription<NetworkStatus>? _network;
  NetworkStatus? _lastNetwork;
  Timer? _timer;
  bool _disposed = false;

  /// Everything that reads and changes the book across an await goes one at a
  /// time.
  Future<void> _turn = Future<void>.value();

  List<Playlist>? _playlists;

  /// The library's songs the kept playlists name, and the uris that were
  /// looked up for it. Null once the library changed.
  Map<String, Track>? _tracks;
  Set<String> _lookedUp = const <String>{};
  int _libraryVersion = 0;

  /// Stops the downloads being asked for, while there are some.
  void Function()? _stopFetching;
  DateTime? _roundAt;
  bool _unsaved = false;

  /// Removals by hand under way, and how many have ended.
  int _removals = 0;
  int _removed = 0;

  @override
  KeptPlaylists build() {
    ref.onDispose(() {
      _disposed = true;
      _timer?.cancel();
      _stopFetching?.call();
      _unfollow();
    });
    _loading = _load();
    return const KeptPlaylists();
  }

  Future<void> _load() async {
    try {
      final String? saved = await ref.read(keptPlaylistsStoreProvider).load();
      if (!LinthraBridgeLoader.isUp) await LinthraBridgeLoader.ensureReady();
      if (_disposed) return;
      final rust.KeptPlaylistsBook book = rust.KeptPlaylistsBook();
      if (saved != null) book.load(text: saved);
      _book = book;
    } catch (_) {
      // Unreadable: nothing is kept in this run, and nothing is written over
      // what is there.
      return;
    }
    _newRound();
    _marksChanged();
  }

  /// Keeps [playlist] offline from now on. Throws a
  /// `LocalStoreWriteException` when that could not be saved.
  Future<void> keep(Playlist playlist) =>
      _change((book) => book.keep(playlist: _shown(playlist)));

  /// Stops keeping the playlist [id] offline. Its songs stay downloaded.
  Future<void> release(String id) => _change((book) => book.release(id: id));

  Future<void> _change(void Function(rust.KeptPlaylistsBook book) edit) async {
    await _loading;
    await _inTurn(() async {
      final rust.KeptPlaylistsBook? book = _book;
      if (book == null) return;
      final String before = _document(book);
      edit(book);
      try {
        await _store(book);
        await _unpin();
      } catch (_) {
        _book = rust.KeptPlaylistsBook()..load(text: before);
        rethrow;
      } finally {
        _askAgain();
        _marksChanged();
      }
    });
  }

  /// Removes [track]'s download, or cancels it, because the listener asked:
  /// it isn't downloaded again for a playlist.
  Future<void> removeByHand(Track track) async {
    // Until it is done the copy still reads as there, which would look like
    // one the listener wants.
    _removals++;
    try {
      if (!_nothingKept) {
        _book!.decline(uri: track.uri);
        _askAgain();
      }
      await ref.read(downloadRepositoryProvider).removeDownload(track);
    } finally {
      _removals--;
      _removed++;
      if (!_nothingKept) _lookSoon();
    }
  }

  /// The listener is clearing every download: keeping playlists offline ends
  /// with it, or they would all come back.
  Future<void> releaseAll() async {
    await _loading;
    if (_nothingKept) return;
    _stopFetching?.call();
    _book!.releaseAll();
    _marksChanged();
    await _inTurn(_saveQuietly);
  }

  /// The app is back in front.
  void onResumed() {
    if (_nothingKept) return;
    final DateTime? last = _roundAt;
    if (last != null && DateTime.now().difference(last) < retryEvery) return;
    _newRound();
    _lookSoon();
  }

  bool get _nothingKept => _book?.isEmpty() ?? true;

  void _newRound() {
    _roundAt = DateTime.now();
    _book?.newRound();
  }

  /// Stops what is being asked for and asks for what is still wanted of it.
  void _askAgain() {
    if (_stopFetching == null) return;
    _stopFetching!();
    _book?.askAgain();
  }

  /// Shows the marks as they are now, and follows what matters to them only
  /// while there are some.
  void _marksChanged() {
    if (_disposed) return;
    _publish(state.outOfSpace);
    if (_nothingKept) {
      _unfollow();
    } else {
      _follow();
      _lookSoon();
    }
  }

  void _publish(bool outOfSpace) {
    if (_disposed) return;
    final Set<String> ids = <String>{
      for (final rust.KeptMark mark
          in _book?.marks() ?? const <rust.KeptMark>[])
        mark.id,
    };
    final bool full = outOfSpace && ids.isNotEmpty;
    if (full == state.outOfSpace && setEquals(ids, state.ids)) return;
    state = KeptPlaylists(ids: ids, outOfSpace: full);
  }

  void _follow() {
    if (_subscriptions.isNotEmpty) return;
    _subscriptions
      ..add(
        ref.container.listen<AsyncValue<List<Playlist>>>(
          playlistsProvider,
          (_, AsyncValue<List<Playlist>> next) {
            final List<Playlist>? playlists = next.valueOrNull;
            if (playlists == null) return;
            _playlists = playlists;
            _lookSoon();
          },
          fireImmediately: true,
        ),
      )
      ..add(
        ref.container.listen<List<Track>>(
          libraryControllerProvider.select((LibraryState s) => s.tracks),
          (_, __) => _libraryChanged(),
        ),
      )
      ..add(
        ref.container.listen<AsyncValue<int>>(
          songOriginChangesProvider,
          (_, __) => _libraryChanged(),
        ),
      )
      ..add(
        ref.container.listen<AsyncValue<int>>(
          maxCacheBytesControllerProvider,
          (AsyncValue<int>? before, AsyncValue<int> now) {
            if (before?.valueOrNull == null || before == now) return;
            _newRound();
            _lookSoon();
          },
        ),
      );
    _statuses = ref
        .read(downloadRepositoryProvider)
        .statusStream
        .listen((_) => _lookSoon(), onError: (Object _) {});
    if (hostReportsNetworkChanges(ref.read(hostPlatformProvider))) {
      _network = ref.read(connectivityServiceProvider).statusStream.listen(
        (NetworkStatus status) {
          final NetworkStatus? before = _lastNetwork;
          _lastNetwork = status;
          if (status == before || status == NetworkStatus.offline) return;
          _newRound();
          _lookSoon();
        },
        onError: (Object _) {},
      );
    }
  }

  void _unfollow() {
    for (final ProviderSubscription<Object?> subscription in _subscriptions) {
      subscription.close();
    }
    _subscriptions.clear();
    unawaited(_statuses?.cancel());
    unawaited(_network?.cancel().catchError((Object _) {}));
    _statuses = null;
    _network = null;
    _playlists = null;
    _tracks = null;
  }

  void _libraryChanged() {
    _libraryVersion++;
    _tracks = null;
    _lookSoon();
  }

  /// A look is due. One already waiting isn't pushed back, so a steady run of
  /// changes can't put it off for good.
  void _lookSoon() {
    if (_disposed || (_timer?.isActive ?? false)) return;
    _timer = Timer(settle, () => unawaited(_inTurn(_look)));
  }

  Future<void> _inTurn(Future<void> Function() work) {
    final Future<void> done = _turn.then((_) => work());
    _turn = done.catchError((Object _) {});
    return done;
  }

  Future<void> _look() async {
    try {
      await _lookNow();
    } catch (_) {
      // The library or the cache couldn't be read. The next change looks
      // again.
    }
  }

  Future<void> _lookNow() async {
    final List<Playlist>? playlists = _playlists;
    if (_disposed || playlists == null) return;
    // Every step after an await reads the marks again: a removal doesn't wait
    // for its turn.
    final List<Playlist> kept = <Playlist>[
      for (final int at in _book!.follow(
        playlists: <rust.KeptShown>[
          for (final Playlist playlist in playlists) _shown(playlist),
        ],
      ))
        playlists[at],
    ];
    final int removed = _removed;
    final List<Track> tracks = await _songsOf(kept);
    final Map<String, DownloadStatus> statuses =
        await ref.read(downloadRepositoryProvider).statusStream.first;
    final OfflineCacheManager cache = ref.read(offlineCacheManagerProvider);
    final CacheSnapshot snapshot = await cache.cacheSnapshot();
    // What was read may be from before a removal, whose end looks again.
    if (_disposed || _removals > 0 || removed != _removed) return;
    final Set<String> pinned = <String>{
      for (final CachedTrack entry in snapshot.entries)
        if (entry.pinned) entry.cacheKey,
    };
    final rust.KeptSteps steps = _book!.plan(
      songs: <rust.KeptSong>[
        for (final Track track in tracks)
          rust.KeptSong(uri: track.uri, copy: _copyOf(track, statuses, pinned)),
      ],
      mayFetch: _stopFetching == null,
    );
    final List<Track> fetch = <Track>[
      for (final int at in steps.fetch) tracks[at],
    ];
    if (fetch.isNotEmpty) unawaited(_fetch(fetch, snapshot));
    await _unpin();
    for (final int at in steps.pin) {
      await cache.setPinned(tracks[at], true);
    }
    _marksAfterLook();
    await _saveQuietly();
  }

  void _marksAfterLook() {
    _publish(state.outOfSpace);
    if (_nothingKept) _unfollow();
  }

  static rust.KeptCopy _copyOf(
    Track track,
    Map<String, DownloadStatus> statuses,
    Set<String> pinned,
  ) {
    final String key = CachedTrack.cacheKeyForTrack(track);
    return switch (statuses[key]) {
      DownloadStatus.downloaded =>
        pinned.contains(key) ? rust.KeptCopy.pinned : rust.KeptCopy.offline,
      DownloadStatus.queued ||
      DownloadStatus.downloading =>
        rust.KeptCopy.underway,
      _ => rust.KeptCopy.missing,
    };
  }

  /// The songs of [kept] that can be downloaded now, each once.
  Future<List<Track>> _songsOf(List<Playlist> kept) async {
    final Set<String> uris = <String>{
      for (final Playlist playlist in kept)
        ...ref.read(playlistRepositoryProvider).entriesHere(playlist),
    };
    if (uris.isEmpty) return const <Track>[];
    Map<String, Track>? tracks = _tracks;
    if (tracks == null || !_lookedUp.containsAll(uris)) {
      final int version = _libraryVersion;
      tracks = <String, Track>{
        for (final Track track
            in await ref.read(musicLibraryRepositoryProvider).getAllTracks())
          if (uris.contains(track.uri)) track.uri: track,
      };
      if (version == _libraryVersion) {
        _tracks = tracks;
        _lookedUp = uris;
      }
    }
    final bool Function(Track track) isRemote =
        ref.read(remoteTrackDownloaderProvider).isRemote;
    return <Track>[
      for (final String uri in uris)
        if (tracks[uri] case final Track track when isRemote(track)) track,
    ];
  }

  /// Undoes the pins that aren't needed any more. Best-effort: one left
  /// behind only keeps its song safe.
  Future<void> _unpin() async {
    final Set<String> uris = _book!.takeUnpin().toSet();
    if (uris.isEmpty) return;
    try {
      final List<Track> library =
          await ref.read(musicLibraryRepositoryProvider).getAllTracks();
      final OfflineCacheManager cache = ref.read(offlineCacheManagerProvider);
      for (final Track track in library) {
        if (uris.contains(track.uri)) await cache.setPinned(track, false);
      }
    } catch (_) {}
  }

  Future<void> _fetch(List<Track> tracks, CacheSnapshot snapshot) async {
    bool stopped = false;
    void stop() => stopped = true;
    _stopFetching = stop;
    final bool Function() accountChanged =
        accountChangeOf(tracks, ref.read(downloadAccountScopeProvider));
    BulkDownloadSummary? summary;
    try {
      summary = await ref.read(bulkDownloaderProvider).run(
            repository: ref.read(downloadRepositoryProvider),
            label: '',
            tracks: tracks,
            // Nobody asked for these songs one by one, so no download makes way
            // for them, only what was cached ahead of play.
            protectKeys: <String>{
              for (final CachedTrack entry in snapshot.entries)
                if (!entry.preloaded) entry.cacheKey,
            },
            isCanceled: () => _disposed || stopped || accountChanged(),
          );
    } catch (_) {
      // Asked for again in the next round.
    }
    if (_disposed) return;
    _stopFetching = null;
    if (summary != null && summary.canceled) {
      _book?.askAgain();
    } else {
      _publish((summary?.cacheRefused ?? 0) > 0);
    }
    if (!_nothingKept) _lookSoon();
  }

  Future<void> _saveQuietly() async {
    final rust.KeptPlaylistsBook book = _book!;
    if (book.takeChanged()) _unsaved = true;
    if (!_unsaved) return;
    try {
      await _store(book);
    } catch (_) {
      // Tried again after the next look.
    }
  }

  Future<void> _store(rust.KeptPlaylistsBook book) async {
    book.takeChanged();
    _unsaved = true;
    await ref.read(keptPlaylistsStoreProvider).save(_document(book));
    _unsaved = false;
  }

  static String _document(rust.KeptPlaylistsBook book) => jsonEncode(<Object?>[
        for (final rust.KeptMark mark in book.marks())
          <String, Object?>{
            'id': mark.id,
            if (mark.owner != null) 'owner': mark.owner,
            if (mark.remoteId != null) 'remoteId': mark.remoteId,
            if (mark.declined.isNotEmpty) 'declined': mark.declined,
            if (mark.pinned.isNotEmpty) 'pinned': mark.pinned,
            if (mark.missed > 0) 'missed': mark.missed,
          },
      ]);

  static rust.KeptShown _shown(Playlist playlist) => rust.KeptShown(
        id: playlist.id,
        owner: playlist.owner,
        remoteId: playlist.remoteId,
        songs: playlist.trackIds,
      );
}

/// Pinned for the session: the app reads it once after startup, which is what
/// starts it.
final keptPlaylistsProvider =
    NotifierProvider<KeptPlaylistsController, KeptPlaylists>(
  KeptPlaylistsController.new,
);

/// Removes [track]'s download, or cancels it, because the listener asked:
/// a playlist kept offline doesn't bring it back.
Future<void> removeDownloadByHand(WidgetRef ref, Track track) =>
    ref.read(keptPlaylistsProvider.notifier).removeByHand(track);
