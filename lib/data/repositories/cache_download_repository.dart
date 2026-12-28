import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show visibleForTesting;

import '../../core/models/download_progress.dart';
import '../../core/models/track.dart';
import '../../core/native/api/download_ledger.dart' as rust;
import '../../core/native/api/download_resume.dart' as rust;
import '../../core/repositories/download_preferences.dart';
import '../../core/repositories/download_repository.dart';
import '../../core/repositories/download_store.dart';
import '../../core/repositories/offline_file_store.dart';
import '../../core/services/connectivity_service.dart';
import '../../core/services/download_scheduler.dart';
import '../../core/services/offline_cache_manager.dart';
import '../../core/services/offline_copy_origins.dart';
import '../../core/services/remote_track_downloader.dart';
import '../../core/services/track_prefetcher.dart';

/// The app's [DownloadRepository] *and* [OfflineCacheManager]. What is
/// cached, what every row says, which requests are running or held, and what
/// may be evicted are decided in the Rust core
/// (native/linthra_core/src/download_ledger.rs). This class does the waiting
/// around it: durable metadata goes to a [DownloadStore], cached bytes to an
/// [OfflineFileStore], the byte-fetch to a [RemoteTrackDownloader]. It asks
/// the ledger again after each wait, since a removal, a clear, a sign-out or
/// another server can land in any of them.
///
/// Promises enforced here so a caller can't skip them:
///  - **Downloads are user-initiated.** A track's download *status* changes only
///    in response to [requestDownload] / [removeDownload] (or an explicit clear /
///    pin). Auto-*preloaded* tracks ([prefetch]) are cached ahead of play too,
///    but they never take on a user-download status: they stay invisible to the
///    downloads UI, count toward the limit, and are the first to be evicted.
///  - **Automatic caching never removes a user download.** A pre-cache makes
///    room only by evicting other pre-cached entries, and never the ones that
///    are playing or about to play. If that isn't enough it simply doesn't
///    cache; the track streams when it's reached.
///  - **Bounded parallelism, after playback.** Several downloads fetch their
///    bytes at once so caching feels fast, but never more than the
///    [DownloadScheduler]'s small limit, pre-caches included, and they stop
///    while a stream waits for sound. The byte fetch runs in parallel; the
///    cache *commit* (eviction + write + metadata) is serialized, so the limit
///    is honored even when several downloads finish at once. A repeated request for a track already
///    downloading (or queued) is ignored, so a track is never fetched twice.
///  - **Source-aware.** A remote (Jellyfin) track has its bytes fetched and
///    written to the offline directory; an on-device track is already local, so
///    it's recorded as available offline with no fetch and no managed file.
///  - **The mobile-data policy is respected.** A *remote* request runs on Wi-Fi
///    always, on mobile data only when the user turned on "Allow mobile data",
///    and never while offline. When the connection isn't allowed the request is
///    queued (not run) and [requestDownload] reports why, so the UI can prompt
///    the user instead of failing silently. A held request is asked again
///    whenever `networkChanges` reports a new connection, and when the
///    listener changes the policy ([retryHeldDownloads]), so it starts by
///    itself once it may, instead of sitting at "queued" for good.
///  - **Fetched with the account that asked.** A request remembers the
///    account its provider was signed in with (`accountScopeOf`). If that
///    account signs out or another takes its place while the request waits
///    (held by the network policy, or queued for a slot), it is dropped rather
///    than fetched with the new session, which would download another
///    account's item, or nothing, under this track. One already fetching then
///    is not saved either: its bytes are the old account's item.
///  - **Stays under the cache limit.** Before writing a remote download, the
///    policy evicts least-recently-used, unpinned, not-currently-playing tracks
///    to make room; if it still won't fit, the download is refused with a
///    friendly [CacheStorageException] and nothing is cached.
///  - **Leaves the device some space.** While a file arrives, the free space is
///    looked at every few megabytes. When it runs low, leftovers of earlier
///    writes and pre-cached tracks go first, never a download, and what still
///    doesn't fit stops there.
///
/// Safety: only app-managed cache files (in the offline directory) are ever
/// deleted - by file name derived from the non-secret track id. The user's
/// local source files (an on-device track's own path) are never passed to the
/// file store, so they can't be deleted here. A managed file the OS reclaimed
/// is detected on load and its stale metadata pruned, so playback falls back to
/// streaming instead of opening a missing file.
///
/// The authenticated URL a remote fetch needs is resolved inside the
/// [RemoteTrackDownloader] at fetch time; this repository never sees, stores, or
/// logs it. Persisted metadata carries only the non-secret track id, a
/// id-derived file name, the source's URI scheme, a byte size, timestamps, and
/// the pinned flag - never a token or URL.
class CacheDownloadRepository
    implements DownloadRepository, OfflineCacheManager, TrackPrefetcher {
  CacheDownloadRepository({
    required DownloadStore store,
    required OfflineFileStore files,
    required RemoteTrackDownloader downloader,
    required ConnectivityService connectivity,
    required DownloadPreferences preferences,
    DownloadScheduler? scheduler,
    Track? Function()? currentlyPlayingTrack,
    DateTime Function()? now,
    Future<List<Track>> Function()? catalogForMigration,
    Stream<NetworkStatus>? networkChanges,
    String? Function(Track track)? accountScopeOf,
    OfflineCopyOrigins? origins,
  })  : _store = store,
        _files = files,
        _disk = files is OfflineDisk ? files as OfflineDisk : null,
        _downloader = downloader,
        _connectivity = connectivity,
        _preferences = preferences,
        _scheduler = scheduler ?? DownloadScheduler(),
        _currentlyPlayingTrack = currentlyPlayingTrack,
        _now = now ?? DateTime.now,
        _catalogForMigration = catalogForMigration,
        _accountScopeOf = accountScopeOf,
        _origins = origins {
    // Followed from the start rather than from the first hold: a change that
    // lands while the first request is still asking the policy counts too.
    _networkSubscription = networkChanges?.listen(
      _onNetworkChange,
      // A connectivity stream that fails only means no automatic start; a
      // fresh request or a policy change still asks again.
      onError: (Object _, StackTrace __) {},
    );
    _originSubscription = origins?.changes.listen(
      (_) => _onOriginsChanged(),
      onError: (Object _, StackTrace __) {},
    );
  }

  final DownloadStore _store;
  final OfflineFileStore _files;

  /// The disk under [_files], when it can say how full it is.
  final OfflineDisk? _disk;
  final RemoteTrackDownloader _downloader;
  final ConnectivityService _connectivity;
  final DownloadPreferences _preferences;

  /// Bounds how many remote downloads fetch their bytes at the same time.
  final DownloadScheduler _scheduler;

  /// Supplies the track currently playing (or `null`), so it is never evicted
  /// out from under the user. A whole [Track], so exactly that provider's
  /// copy is protected. Read lazily, so the repository doesn't depend on the
  /// playback layer at construction.
  final Track? Function()? _currentlyPlayingTrack;

  final DateTime Function() _now;

  /// The current catalog, read once on load when a record from before sources
  /// were recorded needs one. Null in tests/dev that don't exercise it.
  final Future<List<Track>> Function()? _catalogForMigration;

  /// The non-secret identity of the account [track]'s provider is signed in
  /// with right now (`jellyfin:<fingerprint>`, …), or null when signed out or
  /// not wired (tests and dev, where every request counts as one account).
  final String? Function(Track track)? _accountScopeOf;

  /// The server each provider whose ids only mean something on one server is
  /// connected to now. Null in tests and dev, where every copy is unbound.
  final OfflineCopyOrigins? _origins;

  StreamSubscription<void>? _originSubscription;

  /// Reports each change of connection, so held downloads can be asked again.
  /// Null where the platform has no live network status: they then wait for
  /// [retryHeldDownloads] or a fresh request.
  StreamSubscription<NetworkStatus>? _networkSubscription;

  bool _disposed = false;

  late final rust.DownloadLedger _ledger = rust.DownloadLedger();

  // What the ledger holds, as the streams show it and the store saves it.
  // Written only by [_sync], from the changes it hands over.
  final Map<String, DownloadStatus> _rows = <String, DownloadStatus>{};
  final Map<String, CachedTrack> _inUse = <String, CachedTrack>{};
  final Map<String, CachedTrack> _aside = <String, CachedTrack>{};

  /// The tracks of the requests the network policy holds. In memory only:
  /// after a restart they read as not downloaded again.
  final Map<String, Track> _held = <String, Track>{};

  /// What each running request was told about the network policy, by ticket:
  /// started once it may run, or why it is held. Always completed by the time
  /// the request returns, so a second request for the track answers the same.
  final Map<int, Completer<DownloadRequestOutcome>> _admitted =
      <int, Completer<DownloadRequestOutcome>>{};

  /// The downloads and pre-caches that were cut off and wait to go on, by
  /// ticket.
  final Map<int, Completer<void>> _interrupted = <int, Completer<void>>{};

  @visibleForTesting
  bool get isWaitingToGoOn => _interrupted.isNotEmpty;

  /// The queue as pre-caching last asked for it to be kept, for a cleanup
  /// that has no queue of its own.
  Set<String> _ahead = const <String>{};

  /// Live byte progress for in-flight downloads, surfaced via [progressStream].
  final Map<String, DownloadProgress> _progress = <String, DownloadProgress>{};

  /// Serializes the cache *commit* (eviction + write + metadata) across the
  /// otherwise-parallel downloads, so the limit can't be overshot when several
  /// finish at once. Bytes are fetched in parallel; only this step is ordered.
  Future<void> _commitChain = Future<void>.value();

  final StreamController<Map<String, DownloadStatus>> _changes =
      StreamController<Map<String, DownloadStatus>>.broadcast();

  final StreamController<CacheSnapshot> _cacheChanges =
      StreamController<CacheSnapshot>.broadcast();

  final StreamController<Map<String, DownloadProgress>> _progressChanges =
      StreamController<Map<String, DownloadProgress>>.broadcast();

  bool _loaded = false;
  Future<void>? _loading;

  /// Seeds the ledger from the durable cache, once.
  ///
  /// Every caller that arrives while that load is running waits for it rather
  /// than starting its own: a second load would put back the records as they
  /// were on disk over anything changed since the first finished.
  Future<void> _ensureLoaded() {
    if (_loaded) return Future<void>.value();
    return _loading ??= _load().whenComplete(() => _loading = null);
  }

  Future<void> _load() async {
    final List<CachedTrack> records = await _store.loadDownloads();
    final List<rust.CatalogTrack> catalog = await _catalogFor(records);
    final List<rust.SavedCopy> saved = <rust.SavedCopy>[
      for (final CachedTrack record in records)
        rust.SavedCopy(
          copy: _copyOf(record),
          sizeOnDisk:
              record.isManaged ? await _files.sizeFor(record.fileName!) : null,
        ),
    ];
    // Sorted for the server connected now in one step, after every await
    // above, so a connect landing mid-load can't leave some copies sorted for
    // the server before it.
    final bool changed = _ledger.load(
      saved: saved,
      catalog: catalog,
      servers: _serversOf(<String?>{
        for (final CachedTrack record in records) record.sourceType,
        for (final rust.CatalogTrack track in catalog)
          _textOf(track.sourceType),
      }),
    );
    _sync();
    if (changed) await _save();
    // A download cut off mid-commit (the app killed during "Download all", or
    // a record save that failed after the file was moved into place) leaves
    // its `.part` temp or a finished file no record names. Nothing counts,
    // evicts or clears those, so they go now, before anything here writes
    // (#747). A record list that read as empty may be a document that
    // couldn't be read rather than no downloads, and one that couldn't be
    // read in full (or was set aside for that) may name any file here, so
    // then only the temps go. A store that can tell an empty document from
    // none says which it was.
    await _files.removeAbandoned(
      <String>{
        for (final CachedTrack cached in _allCopies)
          if (cached.isManaged) cached.fileName!,
      },
      temporaryOnly: _store is UnreadableDownloadRecords
          ? await (_store as UnreadableDownloadRecords).recordsSource() !=
              DownloadRecordsSource.readable
          : records.isEmpty,
    );
    _loaded = true;
  }

  /// The catalog's ids and sources, when one of [records] predates sources
  /// being recorded and needs its own worked out. Empty otherwise, or when
  /// the catalog can't be read.
  Future<List<rust.CatalogTrack>> _catalogFor(List<CachedTrack> records) async {
    final Future<List<Track>> Function()? catalog = _catalogForMigration;
    if (catalog == null ||
        !records.any((CachedTrack c) => c.sourceType?.isEmpty ?? true)) {
      return const <rust.CatalogTrack>[];
    }
    try {
      return <rust.CatalogTrack>[
        for (final Track track in await catalog())
          rust.CatalogTrack(
            id: _units(track.id),
            sourceType: _optUnits(_sourceTypeOf(track)),
          ),
      ];
    } catch (_) {
      return const <rust.CatalogTrack>[];
    }
  }

  /// The listener connected to another server, or signed out or in: copies
  /// from the server now connected go back into use, everyone else's are set
  /// aside. Runs in the commit chain, so it never lands in the middle of a
  /// commit that is evicting or recording a copy.
  void _onOriginsChanged() {
    if (_disposed) return;
    unawaited(_commit(() async {
      // A load still running sorts with the server connected when it ends,
      // which may be the one before this change. One not started yet sorts
      // with whatever is connected then.
      final Future<void>? loading = _loading;
      if (loading != null) await loading;
      if (!_loaded || _disposed) return;
      final bool moved = _ledger.serversChanged(
        servers: _serversOf(<String?>{
          for (final CachedTrack copy in _allCopies) copy.sourceType,
        }),
      );
      _sync();
      if (!moved) return;
      await _save();
      _emitStatus();
      _emitCache();
    }).catchError((Object _) {}));
  }

  /// Every copy on disk, in use or set aside for another server.
  List<CachedTrack> get _allCopies =>
      <CachedTrack>[..._inUse.values, ..._aside.values];

  @override
  Stream<Map<String, DownloadStatus>> get statusStream async* {
    await _ensureLoaded();
    yield _snapshot();
    yield* _changes.stream;
  }

  @override
  Future<DownloadStatus> statusFor(String trackId) async {
    await _ensureLoaded();
    // A plain catalog-id convenience: the catalog's primary key makes ids
    // unique there. Under a cross-provider same-id collision it returns the
    // first matching copy; the app's rows join on the cache key instead.
    for (final MapEntry<String, DownloadStatus> e in _rows.entries) {
      if (_trackIdOfKey(e.key) == trackId) return e.value;
    }
    return DownloadStatus.notDownloaded;
  }

  @override
  Stream<Map<String, DownloadProgress>> get progressStream async* {
    yield _progressSnapshot();
    yield* _progressChanges.stream;
  }

  @override
  Future<DownloadRequestOutcome> requestDownload(
    Track track, {
    Set<String> protectKeys = const <String>{},
  }) async {
    if (!_downloader.isRemote(track)) {
      // On-device track: no bytes to fetch and no network gate, so record it as
      // available offline directly.
      await _requestOnDeviceDownload(track);
      return DownloadRequestOutcome.started;
    }

    final String key = _keyForTrack(track);
    _held.remove(key);
    // Reserved synchronously, before any `await`, so a second request for the
    // same track (a double tap, or a second caller) joins this one instead of
    // starting a duplicate fetch.
    final rust.DownloadBegun begun = _ledger.beginDownload(
      key: _units(key),
      now: _sessionOf(track),
    );
    _tell();
    final int ticket = begun.ticket;
    if (begun.joined) {
      _goOn(ticket);
      // Answered as the request running was: held for Wi-Fi or a connection,
      // or started. Asked in the same turn, that is still being decided.
      return _admitted[ticket]!.future;
    }
    final Completer<DownloadRequestOutcome> admitted =
        _admitted[ticket] = Completer<DownloadRequestOutcome>();
    DownloadRequestOutcome outcome = DownloadRequestOutcome.started;
    try {
      outcome = await _runRemoteRequest(
        track,
        ticket,
        protectKeys: protectKeys,
      );
      return outcome;
    } on CacheStorageException {
      // The cache is full with nothing safe to evict; surface the friendly,
      // secret-free error so the UI can prompt to free space or raise the
      // limit. The row was already reset before the throw.
      rethrow;
    } catch (_) {
      // Other errors may carry source-specific detail; the UI only needs the
      // failed state (which offers a retry).
      _ledger.failed(ticket: ticket);
      _tell();
      return DownloadRequestOutcome.started;
    } finally {
      if (!admitted.isCompleted) admitted.complete(outcome);
      _admitted.remove(ticket);
      final bool hold = outcome != DownloadRequestOutcome.started && !_disposed;
      final rust.DownloadFinished done = _ledger.finish(
        ticket: ticket,
        heldWith: hold ? _unitsOfAll(protectKeys) : null,
      );
      _tell();
      if (done.current) _clearProgress(key);
      // Held back by the network policy: it starts by itself once the
      // connection (or the policy) lets it, or now if the connection changed
      // while it was being decided.
      if (done.held) {
        _held[key] = track;
        if (done.askAgain) unawaited(retryHeldDownloads());
      }
    }
  }

  @override
  Future<void> retryHeldDownloads() async {
    _goOnAll();
    if (_disposed || _held.isEmpty) return;
    final Map<String, Track> held = Map<String, Track>.of(_held);
    _held.clear();
    final List<rust.HeldDownload> again = _ledger.retryHeld(
      held: <rust.HeldAccount>[
        for (final MapEntry<String, Track> entry in held.entries)
          rust.HeldAccount(
            key: _units(entry.key),
            account: _optUnits(_scopeOf(entry.value)),
          ),
      ],
    );
    _tell();
    await Future.wait(<Future<void>>[
      for (final rust.HeldDownload download in again)
        _retryHeld(
          held[String.fromCharCodes(download.key)]!,
          download.protect.map(String.fromCharCodes).toSet(),
        ),
    ]);
  }

  Future<void> _retryHeld(Track track, Set<String> protectKeys) async {
    try {
      await requestDownload(track, protectKeys: protectKeys);
    } on CacheStorageException {
      // Nothing safe left to evict. Nobody is looking at a snackbar for a
      // download that started on its own, so the row says it failed, and its
      // Retry explains the cache limit.
      _ledger.retryFailed(key: _units(_keyForTrack(track)));
      _tell();
    }
  }

  void _onNetworkChange(NetworkStatus status) {
    _ledger.networkChanged();
    // Offline can't run anything; whatever is held stays held.
    if (status == NetworkStatus.offline) return;
    unawaited(retryHeldDownloads());
  }

  /// Records an on-device track as available offline: its bytes are already
  /// local, so there is no fetch, no managed file, and no network gate.
  Future<void> _requestOnDeviceDownload(Track track) async {
    await _ensureLoaded();
    final String key = _keyForTrack(track);
    if (_rows[key] == DownloadStatus.downloaded) return;
    // Through the same commit lock the remote path writes under. [_save] hands
    // the store a snapshot taken now and finishes asynchronously, so two
    // unserialized saves can land out of order and the older snapshot can
    // overwrite the newer one, losing a record.
    await _commit(() async {
      _ledger.keepOnDevice(
        copy: _copyOf(CachedTrack(
          trackId: track.id,
          sourceType: _sourceTypeOf(track),
          cachedAt: _now(),
        )),
      );
      _sync();
      try {
        await _saveOrThrow();
      } catch (_) {
        // Its record is all there is of it, so the request says why it
        // wasn't kept, as a download's does (#786).
        _ledger.keptOnDevice(key: _units(key), saved: false);
        _sync();
        throw _recordNotSaved;
      }
      if (!_ledger.keptOnDevice(key: _units(key), saved: true)) return;
      _tell();
      _emitCache();
    });
  }

  /// Drives one remote download: skip if already cached, promote a preloaded
  /// copy in place, apply the mobile-data policy, then wait for a concurrency
  /// slot before fetching the bytes and committing them under the cache limit.
  Future<DownloadRequestOutcome> _runRemoteRequest(
    Track track,
    int ticket, {
    required Set<String> protectKeys,
  }) async {
    await _ensureLoaded();
    switch (_ledger.need(ticket: ticket)) {
      case rust.DownloadNeed.nothing:
        return DownloadRequestOutcome.started;
      case rust.DownloadNeed.promotion:
        if (await _commit(() => _promote(ticket))) {
          return DownloadRequestOutcome.started;
        }
      case rust.DownloadNeed.fetch:
        break;
    }

    // The network gate only matters here, where there are bytes to pull over
    // the network. When it blocks, the track waits as "queued", and the
    // outcome tells the UI why so it can prompt instead of failing.
    final rust.DownloadGate decision = await _networkDecision();
    if (decision != rust.DownloadGate.allowed) {
      _ledger.queued(ticket: ticket);
      _tell();
      return _heldOutcome(decision);
    }

    // Accepted: show "queued" until a concurrency slot frees up, then fetch.
    _admitted[ticket]!.complete(DownloadRequestOutcome.started);
    _ledger.queued(ticket: ticket);
    _tell();
    // What the network policy says once the slot is free. A download can wait
    // a long time for one (a whole album is accepted at once and three fetch
    // at a time), and the listener can leave Wi-Fi or turn mobile data off
    // meanwhile. One that may no longer run is held like a request made now,
    // still "queued", and starts again when the connection allows it.
    rust.DownloadGate atSlot = rust.DownloadGate.allowed;
    await _scheduler.schedule((TransferSlot slot) async {
      // Removed, cleared or orphaned while it waited for this slot: it spends
      // no data and the slot goes straight to the next one.
      if (!_stillWanted(ticket, track)) return;
      atSlot = await _networkDecision();
      if (atSlot != rust.DownloadGate.allowed) return;
      if (!_stillWanted(ticket, track)) return;
      _ledger.downloading(ticket: ticket);
      _tell();
      // A file bigger than the whole cache can't fit whatever is evicted, so
      // it is stopped as soon as that shows rather than downloaded in full
      // first (#745). The exact fit is still decided at commit, against the
      // limit as it stands then.
      final int limit = await _preferences.maxCacheBytes();
      final _Downloaded downloaded;
      try {
        downloaded = await _download(
          track,
          ticket,
          slot,
          refuseOver: limit,
          protectKeys: protectKeys,
          stillWanted: () => _stillWanted(ticket, track),
          onProgress: (int received, int? total) {
            if (_ledger.isCurrent(ticket: ticket)) {
              _reportProgress(track, received, total);
            }
          },
        );
      } on _TooBig {
        _ledger.refused(ticket: ticket);
        _tell();
        throw const CacheStorageException();
      } on DiskFullException {
        _ledger.refused(ticket: ticket);
        _tell();
        throw const CacheStorageException.deviceFull();
      }
      try {
        // Commit serially so concurrent downloads can't jointly overshoot the
        // limit; the (slow) byte fetch above already ran in parallel.
        await _commit(
          () => _cacheRemote(
            track,
            ticket,
            downloaded,
            preloaded: false,
            protectKeys: protectKeys,
          ),
        );
      } finally {
        // Published by the commit, or not wanted after all.
        await downloaded.draft.discard();
      }
    });
    return atSlot == rust.DownloadGate.allowed
        ? DownloadRequestOutcome.started
        : _heldOutcome(atSlot);
  }

  static DownloadRequestOutcome _heldOutcome(rust.DownloadGate gate) =>
      gate == rust.DownloadGate.offline
          ? DownloadRequestOutcome.waitingForConnection
          : DownloadRequestOutcome.waitingForWifi;

  /// Makes a pre-cached copy a user download, without re-fetching its bytes.
  /// False when it still has to be fetched: its copy went while this waited
  /// for the commit lock, or while its record was being saved.
  Future<bool> _promote(int ticket) async {
    if (!_ledger.promote(ticket: ticket, nowUs: _nowUs())) return false;
    _sync();
    try {
      await _saveOrThrow();
    } catch (_) {
      _ledger.undoPromotion(ticket: ticket);
      _tell();
      throw _recordNotSaved;
    }
    switch (_ledger.promoted(ticket: ticket)) {
      case rust.DownloadPromoted.done:
        _tell();
        _emitCache();
        return true;
      case rust.DownloadPromoted.canceled:
        return true;
      case rust.DownloadPromoted.fetch:
        return false;
    }
  }

  /// Fetches [track] into a new draft file, a chunk at a time: a download is
  /// never held in memory whole, where a big hi-res file, three at once plus a
  /// pre-cache, could take several gigabytes and get the app killed (#745).
  ///
  /// Stops as soon as the size the server announced, or the bytes received so
  /// far, pass [refuseOver], throwing [_TooBig]: such a file can't fit, so the
  /// rest isn't worth the time or the data. Stops too, throwing
  /// [_Abandoned], once [stillWanted] says its bytes would be thrown away
  /// anyway (a removed download, a session that is gone), rather than
  /// pulling the rest of the file first.
  ///
  /// Stands aside when [slot] says so, which pauses the body and with it the
  /// server. [_Abandoned] then too, once [worthWaiting] says no.
  ///
  /// Looks at the device's free space before the body and every so often
  /// during it (see [_makeDiskRoom]).
  ///
  /// One that is cut off goes on where it was (see [_reconnect]), when its
  /// source can ask for the rest.
  ///
  /// The draft is gone when this throws; otherwise the caller publishes or
  /// discards it.
  Future<_Downloaded> _download(
    Track track,
    int ticket,
    TransferSlot slot, {
    required int refuseOver,
    required Set<String> protectKeys,
    required bool Function() stillWanted,
    bool Function()? worthWaiting,
    bool Function()? mayMakeRoom,
    void Function(int received, int? total)? onProgress,
  }) async {
    bool tooBig = false;
    int shown = -1;
    void progress(int received, int? total) {
      // Both: a server can announce a size that fits and send more than it.
      if ((total ?? 0) > refuseOver || received > refuseOver) {
        tooBig = true;
        throw const _TooBig();
      }
      // A source that already counted further while it fetched isn't sent
      // back to an earlier count.
      if (received < shown) return;
      shown = received;
      onProgress?.call(received, total);
    }

    void checkWanted() {
      if (!stillWanted()) throw const _Abandoned();
    }

    RemoteTrackData data;
    try {
      data = await _downloader.fetch(track, onProgress: progress);
    } on Object {
      // A source that reports progress while it fetches hands the refusal
      // back inside its own error.
      if (tooBig) throw const _TooBig();
      rethrow;
    }
    final _Tries tries = _Tries();
    bool reading = false;
    OfflineFileDraft? draft;
    try {
      while (true) {
        final int? total = data.length;
        int received = data.start;
        // Refused on the announced size before any of the body is read.
        progress(received, total);
        checkWanted();
        // The whole file again: what there was of it is no use.
        if (received != draft?.length) {
          await draft?.discard();
          draft = null;
        }
        Future<int> diskRoom() => _makeDiskRoom(
              track,
              ticket,
              received: received,
              total: total,
              protectKeys: protectKeys,
              mayMakeRoom: mayMakeRoom,
            );
        int checkDiskAt = await diskRoom();
        checkWanted();
        draft ??= await _files.createDraft(_fileBaseName(track, ticket));
        reading = true;
        try {
          await for (final List<int> chunk in data.body.handleError(
            (Object error) => throw _CutOff(error),
          )) {
            received += chunk.length;
            progress(received, total);
            checkWanted();
            await draft.add(chunk);
            if (received >= checkDiskAt) {
              checkDiskAt = await diskRoom();
              checkWanted();
            }
            final Future<void>? turn = slot.next();
            if (turn != null) {
              await turn;
              checkWanted();
              if (!_passes(worthWaiting)) throw const _Abandoned();
            }
          }
          // A body that ends cleanly short of the size the server announced
          // was cut off on the way, and is not the whole file.
          if (total != null && received < total) {
            throw _CutOff(
              StateError('The download ended before all of it arrived.'),
            );
          }
          return _Downloaded(draft, data.fileExtension);
        } on _CutOff catch (cut) {
          final Future<RemoteTrackData> Function(int from)? rest = data.rest;
          if (rest == null) throw cut.error;
          data = await _reconnect(
            ticket,
            slot,
            tries..gained(received - data.start),
            cut.error,
            () => rest(received),
            checkWorth: () {
              checkWanted();
              if (_disposed || !_passes(worthWaiting)) {
                throw const _Abandoned();
              }
            },
          );
          reading = false;
          // One that starts over counts from there.
          if (data.start == 0) shown = -1;
        }
      }
    } on Object {
      // A body never listened to is cancelled, so its connection is closed
      // rather than left open; leaving the loop above cancels one being read.
      if (!reading) await data.body.listen(null).cancel();
      await draft?.discard();
      rethrow;
    }
  }

  /// Makes sure the device has room for what is still to come of [ticket]'s
  /// file, and returns how many bytes may be there before it is asked again.
  /// Leftovers and pre-cached tracks make room when it is short; throws
  /// [DiskFullException] when that isn't enough, and [_Abandoned] for one that
  /// isn't worth it.
  Future<int> _makeDiskRoom(
    Track track,
    int ticket, {
    required int received,
    required int? total,
    required Set<String> protectKeys,
    bool Function()? mayMakeRoom,
  }) async {
    const int never = 1 << 62;
    if (_disk == null) return never;
    // In the commit chain, like every other deletion for room.
    return _commit(() async {
      int? free = await _disk.freeBytes();
      if (free == null) return never;
      bool evicted = false;
      try {
        while (true) {
          final rust.DownloadDiskStep step = _ledger.diskStep(
            ticket: ticket,
            now: _sessionOf(track),
            freeBytes: free!,
            received: received,
            total: total,
            protect: _protected(protectKeys),
            mayEvict: _passes(mayMakeRoom),
          );
          _sync();
          switch (step.kind) {
            case rust.DiskStepKind.goOn:
              return step.checkAt;
            case rust.DiskStepKind.sweep:
              await _disk.removeLeftovers();
              free = await _disk.freeBytes() ?? free;
            case rust.DiskStepKind.delete:
              await _files.delete(String.fromCharCodes(step.file!));
              evicted = true;
            case rust.DiskStepKind.stop:
              throw const _Abandoned();
            case rust.DiskStepKind.full:
              throw const DiskFullException();
          }
        }
      } finally {
        if (evicted) {
          await _save();
          _emitRowsIfChanged();
          _emitCache();
        }
      }
    });
  }

  /// Asks for the rest of a file that was cut off with [error], a few times
  /// over a minute or two. What is on disk stays meanwhile, and so does the
  /// slot: the downloads behind it would meet the same connection.
  ///
  /// Without a connection it may use, it shows "queued" and waits for one
  /// instead, where the platform reports them.
  Future<RemoteTrackData> _reconnect(
    int ticket,
    TransferSlot slot,
    _Tries tries,
    Object error,
    Future<RemoteTrackData> Function() rest, {
    required void Function() checkWorth,
  }) async {
    while (true) {
      final rust.DownloadTry? next = tries.next();
      if (next == null) throw error;
      await _interruption(ticket, Duration(milliseconds: next.waitMs));
      checkWorth();
      // Playback goes first here too.
      for (Future<void>? turn = slot.next(); turn != null; turn = slot.next()) {
        await turn;
        checkWorth();
      }
      if (await _networkDecision() != rust.DownloadGate.allowed) {
        if (_networkSubscription == null) continue;
        checkWorth();
        _ledger.queued(ticket: ticket);
        _tell();
        await _interruption(ticket, null);
        checkWorth();
        tries.startOver();
        continue;
      }
      checkWorth();
      try {
        final RemoteTrackData data = await rest();
        _ledger.downloading(ticket: ticket);
        _tell();
        return data;
      } on DownloadRefused {
        rethrow;
      } on Object {
        // Not back yet.
      }
    }
  }

  /// Waits for [wait], or for good, unless something happens that may let
  /// [ticket] go on: another connection or policy, or a request for it. Ends
  /// too when it was removed.
  Future<void> _interruption(int ticket, Duration? wait) async {
    if (_disposed) return;
    final Completer<void> over = _interrupted[ticket] = Completer<void>();
    final Timer? timer = wait == null ? null : Timer(wait, () => _goOn(ticket));
    await over.future;
    timer?.cancel();
  }

  void _goOn(int ticket) => _interrupted.remove(ticket)?.complete();

  void _goOnAll() => _interrupted.keys.toList().forEach(_goOn);

  /// Writes a freshly fetched remote track's bytes, evicting first to stay under
  /// the limit. A user download ([preloaded] `false`) takes on the `downloaded`
  /// status; a [preloaded] one is cached but has no row.
  ///
  /// Throws [CacheStorageException] (after resetting the row) when a user
  /// download can't fit even after evicting everything safe to remove; a preload
  /// that can't fit returns quietly (it's best-effort).
  Future<void> _cacheRemote(
    Track track,
    int ticket,
    _Downloaded downloaded, {
    required bool preloaded,
    required Set<String> protectKeys,
    bool Function()? isStillWanted,
    bool Function()? mayMakeRoom,
  }) async {
    // The session a pre-cache was asked under has a check of its own: bytes
    // fetched with it must not land under a key the next one would read.
    if (!_ledger.mayCommit(ticket: ticket, now: _sessionOf(track)) ||
        !_passes(isStillWanted)) {
      return;
    }
    final int incoming = downloaded.draft.length;
    final int maxBytes = await _preferences.maxCacheBytes();
    bool evicted = false;
    // The files already deleted stay deleted however this ends, so their
    // records are saved without them.
    Future<void> keepEvictions() async {
      if (!evicted) return;
      await _save();
      _emitRowsIfChanged();
      _emitCache();
    }

    final String fileName;
    try {
      bool roomMade = false;
      while (!roomMade) {
        final rust.DownloadRoomStep step = _ledger.makeRoom(
          ticket: ticket,
          now: _sessionOf(track),
          incomingBytes: incoming,
          maxBytes: maxBytes,
          protect: _protected(protectKeys),
          mayEvict: _passes(mayMakeRoom),
        );
        _sync();
        // After the call above, which forgets the copy just deleted.
        if (!_passes(isStillWanted)) return await keepEvictions();
        switch (step.kind) {
          case rust.RoomStepKind.delete:
            await _files.delete(String.fromCharCodes(step.file!));
            evicted = true;
          case rust.RoomStepKind.write:
            roomMade = true;
          case rust.RoomStepKind.stop:
            return await keepEvictions();
          case rust.RoomStepKind.full:
            if (preloaded) return await keepEvictions();
            throw const CacheStorageException();
        }
      }
      fileName = await downloaded.draft.publish(
        extension: downloaded.fileExtension,
      );
    } catch (error) {
      await keepEvictions();
      if (error is DiskFullException) {
        // Some disks only say so once the file is closed.
        _ledger.refused(ticket: ticket);
        _tell();
        throw const CacheStorageException.deviceFull();
      }
      if (error is CacheStorageException) {
        _ledger.refused(ticket: ticket);
        _tell();
      }
      rethrow;
    }

    final DateTime now = _now();
    if (!_passes(isStillWanted) ||
        !_ledger.record(
          ticket: ticket,
          now: _sessionOf(track),
          copy: _copyOf(CachedTrack(
            trackId: track.id,
            fileName: fileName,
            sourceType: _sourceTypeOf(track),
            sizeBytes: incoming,
            cachedAt: now,
            lastAccessedAt: now,
          )),
        )) {
      // Removed or cleared, or the session changed, while the bytes were being
      // written: take the file back out instead of recording it, unless it
      // went over the file of a copy that is still here.
      if (!_ledger.uses(file: _units(fileName))) await _files.delete(fileName);
      return keepEvictions();
    }
    _sync();
    try {
      await _saveOrThrow();
    } catch (_) {
      // The record couldn't be written (the disk is full): the copy goes, and
      // the download fails the way one with no room does (#786).
      final bool removeFile =
          _ledger.undoRecord(ticket: ticket, file: _units(fileName));
      _sync();
      if (removeFile) await _files.delete(fileName);
      _emitRowsIfChanged();
      _emitCache();
      if (preloaded) return;
      throw _recordNotSaved;
    }
    _ledger.recorded(ticket: ticket, file: _units(fileName));
    _tell();
    _emitCache();
  }

  @override
  Future<void> prefetch(
    Track track, {
    Iterable<Track> keep = const <Track>[],
    bool Function()? isStillWanted,
    bool Function()? isStillAhead,
    bool Function()? mayMakeRoom,
  }) async {
    try {
      await _ensureLoaded();
    } catch (_) {
      // The cache records couldn't be read, so nothing can be warmed now,
      // and a pre-cache never throws. The next request reads them again.
      return;
    }
    // Only remote tracks have bytes to fetch; local ones are already on disk.
    if (!_downloader.isRemote(track)) return;
    // Reserved synchronously, before any await, so a second concurrent
    // prefetch of the same track doesn't fetch the same bytes twice.
    final int? ticket = _ledger.beginPreCache(
      key: _units(_keyForTrack(track)),
      now: _sessionOf(track),
    );
    if (ticket == null) return;
    bool wanted() => _stillWanted(ticket, track) && _passes(isStillWanted);
    try {
      final Set<String> protectKeys = _ahead = <String>{
        for (final Track kept in keep) _keyForTrack(kept),
      };
      await _scheduler.schedule(preCache: true, (TransferSlot slot) async {
        // It may have waited long for its turn, and the queue moved on.
        if (!wanted() || !_passes(isStillAhead)) return;
        // Preload is best-effort and network-heavy, so it honours the
        // mobile-data policy and simply skips (rather than queueing) when it
        // can't run now.
        if (await _networkDecision() != rust.DownloadGate.allowed) return;
        // Respect the cache limit *before* spending data: if the only way to
        // fit would be evicting a user download, a pinned track, or what is
        // playing or about to play, a best-effort preload can never fit, so
        // skip the fetch rather than pull bytes we'd immediately discard.
        final int room = _ledger.preCacheRoom(
          maxBytes: await _preferences.maxCacheBytes(),
          protect: _protected(protectKeys),
          freeBytes: await _disk?.freeBytes(),
        );
        if (room <= 0 || !wanted()) return;
        // Its size isn't known until the server says so, so once it's clear
        // this track can't fit, the download stops there instead of pulling the
        // rest just to throw it away. The exact fit is still decided at commit,
        // where the room may have changed. A queue that has only moved on still
        // keeps the copy if it fits in free space.
        final _Downloaded downloaded = await _download(
          track,
          ticket,
          slot,
          refuseOver: room,
          protectKeys: protectKeys,
          stillWanted: wanted,
          worthWaiting: isStillAhead,
          mayMakeRoom: mayMakeRoom,
        );
        try {
          // Share the one commit lock so a preload write can't race a user
          // download's and overshoot the limit.
          await _commit(() => _cacheRemote(
                track,
                ticket,
                downloaded,
                preloaded: true,
                protectKeys: protectKeys,
                isStillWanted: isStillWanted,
                mayMakeRoom: mayMakeRoom,
              ));
        } finally {
          await downloaded.draft.discard();
        }
      });
    } catch (_) {
      // Best-effort: a failed preload caches nothing and changes no status; the
      // track still streams normally when it's reached.
    } finally {
      _ledger.finish(ticket: ticket);
    }
  }

  @override
  Future<void> removeDownload(Track track) async {
    await _ensureLoaded();
    final String key = _keyForTrack(track);
    _held.remove(key);
    final rust.OfflineCopy? copy = _ledger.remove(key: _units(key));
    _sync();
    final bool managed = copy?.fileName?.isNotEmpty ?? false;
    try {
      if (managed) await _files.delete(String.fromCharCodes(copy!.fileName!));
    } catch (_) {
      // The file couldn't be deleted (permission denied, a read-only disk), so
      // the copy is still there: it stays listed and counted, and the removal
      // says it failed rather than forgetting a file left on disk.
      _ledger.putBack(copy: copy!);
      _sync();
      rethrow;
    }
    try {
      await _saveOrThrow();
    } catch (_) {
      // A copy with a file is gone with it, and the next launch drops its
      // record. An on-device song's record is all there is: unsaved, the next
      // launch would find it kept, so it stays kept now too.
      if (copy != null && !managed) {
        _ledger.putBack(copy: copy);
        _sync();
        return;
      }
    }
    // Also clears a queued/failed/downloading marker, so this doubles as cancel.
    _ledger.removed(key: _units(key));
    _tell();
    _emitCache();
  }

  @override
  Future<List<String>> downloadedTrackKeys() async {
    await _ensureLoaded();
    return <String>[
      for (final MapEntry<String, DownloadStatus> e in _rows.entries)
        if (e.value == DownloadStatus.downloaded) e.key,
    ];
  }

  @override
  Stream<CacheSnapshot> get cacheStream async* {
    await _ensureLoaded();
    yield _cacheSnapshot();
    yield* _cacheChanges.stream;
  }

  @override
  Future<CacheSnapshot> cacheSnapshot() async {
    await _ensureLoaded();
    return _cacheSnapshot();
  }

  @override
  Future<void> setPinned(Track track, bool pinned) async {
    await _ensureLoaded();
    final Uint16List key = _units(_keyForTrack(track));
    if (!_ledger.setPinned(key: key, pinned: pinned)) return;
    _sync();
    try {
      await _saveOrThrow();
    } catch (_) {
      // Unsaved, the next launch would find it as it was, so it stays that
      // way now too rather than looking kept until then.
      _ledger.setPinned(key: key, pinned: !pinned);
      _sync();
    }
    _emitCache();
  }

  @override
  Future<void> notePlayed(Track track) async {
    await _ensureLoaded();
    final Uint16List key = _units(_keyForTrack(track));
    if (!_ledger.played(key: key, nowUs: _nowUs())) return;
    _sync();
    await _save();
    _emitCache();
  }

  @override
  Future<void> trimToLimit() async {
    try {
      await _ensureLoaded();
      await _commit(() async {
        final List<rust.OfflineCopy> victims = _ledger.overLimit(
          maxBytes: await _preferences.maxCacheBytes(),
          protect: _protected(_ahead),
        );
        if (victims.isEmpty) return;
        await _deleteCopies(victims);
        await _save();
        _emitRowsIfChanged();
        _emitCache();
      });
    } catch (_) {
      // The next download or pre-cache makes the same room.
    }
  }

  @override
  Future<void> clearAll() => _clear(keepPinned: false);

  @override
  Future<void> clearUnpinned() => _clear(keepPinned: true);

  /// Removes offline entries (optionally keeping pinned ones), deleting their
  /// app-managed cache files. On-device markers carry no managed file, so the
  /// user's local source files are never touched.
  Future<void> _clear({required bool keepPinned}) async {
    // Cancel any in-flight fetch first (synchronously, before any await), so a
    // download finishing mid-clear can't write a file and re-add an entry the
    // user just cleared.
    _ledger.cancelAll();
    await _ensureLoaded();
    _held.clear();
    final List<rust.OfflineCopy> victims =
        _ledger.clear(keepPinned: keepPinned);
    _sync();
    if (victims.isEmpty) {
      _emitRowsIfChanged();
      if (!keepPinned) await _releaseUnreadableRecords();
      return;
    }
    await _deleteCopies(victims);
    if (!keepPinned) await _disk?.removeLeftovers();
    try {
      await _saveOrThrow();
    } catch (_) {
      _ledger.clearNotSaved(cleared: victims);
      _sync();
    }
    if (!keepPinned) await _releaseUnreadableRecords();
    _emitStatus();
    _emitCache();
  }

  /// Deletes the files of [victims], and forgets each with its file.
  Future<void> _deleteCopies(List<rust.OfflineCopy> victims) async {
    for (final rust.OfflineCopy victim in victims) {
      // Removed, or fetched again, while the ones before it were deleted.
      if (!_ledger.clears(copy: victim)) {
        _sync();
        continue;
      }
      final Uint16List? file = victim.fileName;
      try {
        if (file != null && file.isNotEmpty) {
          await _files.delete(String.fromCharCodes(file));
        }
      } catch (_) {
        // A file that can't be deleted (permission denied, a read-only disk)
        // is still there, so its copy stays; the rest are cleared all the
        // same rather than left behind it.
        continue;
      }
      _ledger.deleted(copy: victim);
      _sync();
    }
  }

  /// After a Clear all: a records document that couldn't be read named only
  /// downloads the listener has just cleared, so it goes, and the next
  /// launch's sweep takes the files it was keeping. The live document is saved
  /// over first when it is the unreadable one, which sets it aside too.
  Future<void> _releaseUnreadableRecords() async {
    final DownloadStore store = _store;
    if (store is! UnreadableDownloadRecords) return;
    final UnreadableDownloadRecords records =
        store as UnreadableDownloadRecords;
    try {
      if (await records.recordsSource() != DownloadRecordsSource.unreadable) {
        return;
      }
      await _saveOrThrow();
      await records.releaseUnreadableRecords();
    } catch (_) {
      // Kept aside a while longer: its files wait for a later Clear all.
    }
  }

  /// Releases the change streams. Call when the owning provider is disposed.
  Future<void> dispose() async {
    _disposed = true;
    _held.clear();
    _goOnAll();
    // Cancelling a platform event stream waits on the native side to
    // acknowledge, which must never hold up shutdown, so it isn't awaited.
    unawaited(_networkSubscription?.cancel().catchError((Object _) {}));
    _networkSubscription = null;
    unawaited(_originSubscription?.cancel().catchError((Object _) {}));
    _originSubscription = null;
    await _changes.close();
    await _cacheChanges.close();
    await _progressChanges.close();
  }

  /// Asks one of a pre-cache's checks. A missing check passes; one that throws
  /// doesn't, since a failing check can't vouch for the session the bytes
  /// were fetched with or the queue they were fetched for.
  static bool _passes(bool Function()? check) {
    if (check == null) return true;
    try {
      return check();
    } catch (_) {
      return false;
    }
  }

  /// Whether [ticket] is still worth going on with, for whoever [track]'s
  /// provider is signed in as now.
  bool _stillWanted(int ticket, Track track) =>
      _ledger.stillWanted(ticket: ticket, now: _sessionOf(track));

  /// The account and server [track]'s provider is signed in with right now.
  rust.DownloadSession _sessionOf(Track track) {
    final rust.CopyServer? server = _serverOf(_sourceTypeOf(track));
    return rust.DownloadSession(
      account: _optUnits(_scopeOf(track)),
      binds: server?.binds ?? false,
      server: server?.current,
    );
  }

  /// A check that throws reads as signed out, so it can never vouch for a
  /// session.
  String? _scopeOf(Track track) {
    try {
      return _accountScopeOf?.call(track);
    } catch (_) {
      return null;
    }
  }

  /// The server [scheme]'s copies are bound to right now, none while its
  /// provider is signed out or can't say. Null for one nothing binds.
  rust.CopyServer? _serverOf(String? scheme) {
    final OfflineCopyOrigins? origins = _origins;
    if (origins == null || scheme == null) return null;
    String? current;
    try {
      if (!origins.binds(scheme)) return null;
      current = origins.current(scheme);
    } catch (_) {
      current = null;
    }
    return rust.CopyServer(
      sourceType: _units(scheme),
      binds: true,
      current: _optUnits(current),
    );
  }

  List<rust.CopyServer> _serversOf(Set<String?> schemes) => <rust.CopyServer>[
        for (final String? scheme in schemes)
          if (_serverOf(scheme) case final rust.CopyServer server) server,
      ];

  /// [keys] and the playing track's: the copies never to evict.
  List<Uint16List> _protected(Set<String> keys) {
    final Track? playing = _currentlyPlayingTrack?.call();
    return _unitsOfAll(<String>{
      ...keys,
      if (playing != null) _keyForTrack(playing),
    });
  }

  /// Whether a download may run right now, and why not when it can't.
  Future<rust.DownloadGate> _networkDecision() async {
    final NetworkStatus status = await _connectivity.currentStatus();
    // The setting is read only where it decides anything.
    final bool allowMobileData =
        (status == NetworkStatus.mobile || status == NetworkStatus.unknown) &&
            await _preferences.allowMobileData();
    return rust.downloadGate(
      network: rust.DownloadNetwork.values.byName(status.name),
      allowMobileData: allowMobileData,
    );
  }

  /// Writes the records, best-effort: a write that fails (a full disk) leaves
  /// the last saved set, and the next launch squares that with what is on
  /// disk (a record whose file is gone is dropped, a file no record names is
  /// removed). A copy the user just asked to keep can't be left to that, see
  /// [_saveOrThrow].
  Future<void> _save() async {
    try {
      await _saveOrThrow();
    } catch (_) {
      // Squared with what is on disk at the next launch, as above.
    }
  }

  /// Writes the records, throwing when they couldn't be (#786).
  Future<void> _saveOrThrow() => _store.saveDownloads(_allCopies);

  /// What a user download whose record couldn't be saved tells the user.
  static const CacheStorageException _recordNotSaved = CacheStorageException(
    "Couldn't save the download. Your device may be out of storage space. "
    'Free up some space, then try again.',
    CacheStorageFault.recordNotSaved,
  );

  bool _rowsChanged = false;

  /// Takes in what the ledger changed since the last call.
  void _sync() {
    final rust.LedgerChanges changes = _ledger.takeChanges();
    for (final rust.RowChange change in changes.rows) {
      final String key = String.fromCharCodes(change.key);
      switch (change.row) {
        case null:
          _rows.remove(key);
        case rust.DownloadRow.queued:
          _rows[key] = DownloadStatus.queued;
        case rust.DownloadRow.downloading:
          _rows[key] = DownloadStatus.downloading;
        case rust.DownloadRow.downloaded:
          _rows[key] = DownloadStatus.downloaded;
        case rust.DownloadRow.failed:
          _rows[key] = DownloadStatus.failed;
      }
      _rowsChanged = true;
    }
    _take(changes.inUse, _inUse);
    _take(changes.aside, _aside);
    // One removed or cleared while it waited to go on has to notice.
    for (final int ticket in _interrupted.keys.toList()) {
      if (_ledger.isCanceled(ticket: ticket)) _goOn(ticket);
    }
  }

  static void _take(
    List<rust.CopyChange> changes,
    Map<String, CachedTrack> copies,
  ) {
    for (final rust.CopyChange change in changes) {
      final String key = String.fromCharCodes(change.key);
      final rust.OfflineCopy? copy = change.copy;
      if (copy == null) {
        copies.remove(key);
      } else {
        copies[key] = _trackOf(copy);
      }
    }
  }

  /// [_sync], and shows the rows that changed.
  void _tell() {
    _sync();
    _emitRowsIfChanged();
  }

  void _emitRowsIfChanged() {
    if (_rowsChanged) _emitStatus();
  }

  // A fetch already out when the repository is disposed still finishes and
  // reports, after the streams it would report on are closed: nothing is
  // listening any more, so it says nothing.
  void _emitStatus() {
    _rowsChanged = false;
    if (!_disposed) _changes.add(_snapshot());
  }

  void _emitCache() {
    if (!_disposed) _cacheChanges.add(_cacheSnapshot());
  }

  void _emitProgress() {
    if (!_disposed) _progressChanges.add(_progressSnapshot());
  }

  /// Runs [action] (a cache commit) only after any in-flight commit finishes,
  /// so the eviction + write step is never interleaved across the otherwise
  /// parallel downloads - which is what keeps the cache limit exact under load.
  /// The chain itself never rejects (errors are routed to [action]'s future),
  /// so one failed commit doesn't stall the ones behind it.
  Future<T> _commit<T>(Future<T> Function() action) {
    final Completer<T> result = Completer<T>();
    _commitChain = _commitChain.then((_) async {
      try {
        result.complete(await action());
      } catch (error, stackTrace) {
        result.completeError(error, stackTrace);
      }
    });
    return result.future;
  }

  void _reportProgress(Track track, int received, int? total) {
    _progress[_keyForTrack(track)] = DownloadProgress(
      trackId: track.id,
      receivedBytes: received,
      totalBytes: total,
    );
    _emitProgress();
  }

  void _clearProgress(String key) {
    if (_progress.remove(key) != null) _emitProgress();
  }

  /// A copy of the provider-aware status map, keyed by each track's
  /// [CachedTrack.cacheKey] (`scheme\0id`) - the very key a live [Track] produces
  /// via [CachedTrack.cacheKeyForTrack]. Keeping the provider-aware key in the
  /// public projection is what stops two providers' same-id copies (`jellyfin:101`
  /// vs `subsonic:101`) from sharing a status: the per-row status/progress
  /// providers and the downloaded/offline sets all join on this key, so a
  /// download of one copy never lights up the other.
  Map<String, DownloadStatus> _snapshot() =>
      Map<String, DownloadStatus>.of(_rows);

  Map<String, DownloadProgress> _progressSnapshot() =>
      Map<String, DownloadProgress>.of(_progress);

  // Copies set aside for another server take room on this device, so they
  // count toward what is used; only those in use are listed.
  CacheSnapshot _cacheSnapshot() => CacheSnapshot(
        usedBytes: _ledger.usedBytes(),
        entries: List<CachedTrack>.unmodifiable(_inUse.values),
      );

  static String? _sourceTypeOf(Track track) => CachedTrack.schemeOf(track.uri);

  /// The provider-aware identity of [track], [CachedTrack.cacheKey] of its
  /// copy: two providers with the same id never share a slot, file or status.
  static String _keyForTrack(Track track) =>
      CachedTrack.cacheKeyForTrack(track);

  static String _trackIdOfKey(String key) =>
      key.substring(key.indexOf(String.fromCharCode(0)) + 1);

  /// What [ticket]'s file is named after; the [OfflineFileStore] makes it a
  /// safe file name. The name it ends up with is what's persisted, so files
  /// named another way before keep resolving.
  String _fileBaseName(Track track, int ticket) =>
      String.fromCharCodes(_ledger.fileBaseName(
        ticket: ticket,
        sourceType: _optUnits(_sourceTypeOf(track)),
        id: _units(track.id),
      ));

  int _nowUs() => _now().microsecondsSinceEpoch;
}

// Text crosses to the ledger as UTF-16 code units, so an id comes back exactly.

Uint16List _units(String text) => Uint16List.fromList(text.codeUnits);

Uint16List? _optUnits(String? text) => text == null ? null : _units(text);

List<Uint16List> _unitsOfAll(Iterable<String> texts) =>
    <Uint16List>[for (final String text in texts) _units(text)];

String? _textOf(Uint16List? units) =>
    units == null ? null : String.fromCharCodes(units);

DateTime? _dateOf(int? us) =>
    us == null ? null : DateTime.fromMicrosecondsSinceEpoch(us);

rust.OfflineCopy _copyOf(CachedTrack track) => rust.OfflineCopy(
      trackId: _units(track.trackId),
      fileName: _optUnits(track.fileName),
      sourceType: _optUnits(track.sourceType),
      sizeBytes: track.sizeBytes,
      cachedAtUs: track.cachedAt?.microsecondsSinceEpoch,
      lastAccessedUs: track.lastAccessedAt?.microsecondsSinceEpoch,
      pinned: track.pinned,
      preloaded: track.preloaded,
      origin: _optUnits(track.origin),
    );

CachedTrack _trackOf(rust.OfflineCopy copy) => CachedTrack(
      trackId: String.fromCharCodes(copy.trackId),
      fileName: _textOf(copy.fileName),
      sourceType: _textOf(copy.sourceType),
      sizeBytes: copy.sizeBytes,
      cachedAt: _dateOf(copy.cachedAtUs),
      lastAccessedAt: _dateOf(copy.lastAccessedUs),
      pinned: copy.pinned,
      preloaded: copy.preloaded,
      origin: _textOf(copy.origin),
    );

/// Stops a download that can't fit (see [CacheDownloadRepository._download]).
/// A user download surfaces it as a [CacheStorageException]; a pre-cache
/// swallows it like any failed fetch.
class _TooBig implements Exception {
  const _TooBig();
}

/// Stops a download whose bytes would be thrown away anyway (see
/// [CacheDownloadRepository._download]).
class _Abandoned implements Exception {
  const _Abandoned();
}

/// The body ended with [error] before all of the file was there.
class _CutOff implements Exception {
  const _CutOff(this.error);

  final Object error;
}

/// How often a download that was cut off has been tried again in a row, and
/// how much the last try brought.
class _Tries {
  int _tries = 0;
  int _gained = 0;

  void gained(int bytes) => _gained = bytes;

  void startOver() => _tries = 0;

  /// The next one, or null when there have been enough.
  rust.DownloadTry? next() {
    final rust.DownloadTry? next =
        rust.nextDownloadTry(tries: _tries, gained: _gained);
    _gained = 0;
    if (next != null) _tries = next.tries;
    return next;
  }
}

/// A fetched track waiting in its draft to be committed.
class _Downloaded {
  const _Downloaded(this.draft, this.fileExtension);

  final OfflineFileDraft draft;

  /// The extension the server's content type implies, for the file's name.
  final String? fileExtension;
}
