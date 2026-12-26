import 'dart:async';
import 'dart:typed_data';

import '../../core/models/playlist.dart';
import '../../core/models/track.dart';
import '../../core/native/api/playlist_book.dart' as rust;
import '../../core/native/api/playlists.dart' show PlSource;
import '../../core/native/api/song_origins.dart' show SongOriginEntry;
import '../../core/native/linthra_bridge.dart';
import '../../core/repositories/local_store_write_exception.dart';
import '../../core/repositories/playlist_repository.dart';
import '../../core/repositories/playlist_store.dart';
import '../../core/repositories/remote_sync_gateway.dart';
import '../../core/repositories/remote_sync_result.dart';
import '../../core/repositories/track_identity_reassignable.dart';
import '../../core/services/song_origins.dart';
import '../../core/services/stability_diagnostics.dart';
import '../../core/sources/music_provider.dart';
import 'playlist_source.dart';

/// The app's [PlaylistRepository]: a local, persisted set of playlists with
/// optional best-effort server sync layered on top, across any number of
/// providers.
///
/// Local playlists never touch a server. A playlist whose [Playlist.source] is
/// a remote provider ([PlaylistSource.jellyfin], [PlaylistSource.subsonic]) is
/// mirrored through that provider's [RemotePlaylistGateway]: create, membership
/// changes (add / remove / reorder), rename, and delete are pushed best-effort -
/// each provider using whatever its API supports - and [refreshFromRemote]
/// imports server playlists and adopts server membership for already-synced
/// ones. A server failure never throws out of an editing method: the local
/// change stands and the playlist's [Playlist.syncState] flips to
/// [PlaylistSyncState.syncFailed] with a friendly, secret-free
/// [Playlist.lastSyncError], so the UI shows an honest status.
///
/// Ownership: a synced playlist's [Playlist.remoteId] means something
/// only on its own account's server, so each one records the account it
/// belongs to ([Playlist.owner]) and is only ever pushed to that account. A
/// refresh by another account drops the previous account's playlists before
/// importing its own, so a sign-out whose save the disk refused, then a
/// restart, can't push one account's playlists under the next one's ids.
///
/// What each edit, server answer and sign-out does to the playlists, and
/// which pushes, creates, deletes and refreshes still count when they land,
/// is decided in the Rust core (native/linthra_core/src/playlist_book.rs).
/// This class does the waiting: the turn each change takes, the store, the
/// servers, and the streams. It keeps [Playlist] copies of what the core
/// holds, to save and to show.
///
/// Security: only non-secret metadata and track ids are stored or sent. Sessions
/// (with their tokens) live behind the gateways - never logged or persisted here.
class SyncedPlaylistRepository
    implements PlaylistRepository, TrackIdentityReassignable {
  SyncedPlaylistRepository({
    required PlaylistStore store,
    List<RemotePlaylistGateway> gateways = const <RemotePlaylistGateway>[],
    String Function()? idGenerator,
    DateTime Function()? now,
    Future<List<Track>> Function()? catalogForMigration,
    SongOrigins origins = const UnboundSongOrigins(),
  })  : _store = store,
        _origins = origins,
        _gateways = gateways,
        _newId = idGenerator ?? _defaultIdGenerator(),
        _now = now ?? DateTime.now,
        _catalogForMigration = catalogForMigration;

  final PlaylistStore _store;

  /// Where each remote song a device playlist lists was added.
  final SongOrigins _origins;

  /// The per-provider server seams. Empty for local-only (tests, the data-layer
  /// default); the composition root supplies one per remote provider.
  final List<RemotePlaylistGateway> _gateways;

  /// Supplies the current catalog for the one-time bare-id → uri membership
  /// migration of *local* playlists, or null when none is needed (tests, the
  /// data-layer default). A remote-synced playlist needs no oracle - its bare
  /// ids are unambiguously that provider's items.
  final Future<List<Track>> Function()? _catalogForMigration;

  final String Function() _newId;
  final DateTime Function() _now;

  final StreamController<List<Playlist>> _changes =
      StreamController<List<Playlist>>.broadcast();

  /// What the core holds. Every change is staged there, saved, then made
  /// current here and there (see [_write]).
  late final rust.PlaylistBook _book = rust.PlaylistBook();

  List<Playlist> _playlists = <Playlist>[];
  bool _loaded = false;

  /// The end of the queue every change to [_playlists] waits in. See
  /// [_inTurn].
  Future<void> _queue = Future<void>.value();

  /// Guards the one-time legacy bare-id → uri membership migration so it runs at
  /// most once, after the catalog is available (see [_migrateLegacyTrackIdsOnce]).
  bool _migratedLegacyTrackIds = false;

  /// The latest refresh, for a caller the core lets join it.
  Future<PlaylistSyncResult>? _refresh;

  /// The latest push queued for each synced playlist, until it has finished.
  /// See [_pushInOrder].
  final Map<String, Future<void>> _pushes = <String, Future<void>>{};

  static String Function() _defaultIdGenerator() {
    int counter = 0;
    return () {
      counter++;
      final int stamp = DateTime.now().microsecondsSinceEpoch;
      return 'pl_${stamp.toRadixString(36)}_${counter.toRadixString(36)}';
    };
  }

  Future<void> _ensureLoaded() async {
    // Awaited only when the bridge isn't up yet: an extra turn here would
    // reorder a change queued meanwhile.
    if (!LinthraBridgeLoader.isUp) await LinthraBridgeLoader.ensureReady();
    if (!_loaded) {
      final List<Playlist> stored = await _store.load();
      if (!_loaded) {
        _playlists = stored;
        final List<rust.PlNext>? next = _book.load(
          stored: <rust.PlStored>[for (final Playlist p in stored) _stored(p)],
        );
        if (next != null) _playlists = _listOf(next, stored);
        _loaded = true;
      }
    }
    await _migrateLegacyTrackIdsOnce();
  }

  /// The connected gateway that serves [source], or `null` when that provider is
  /// local-only, not registered, or not signed in.
  RemotePlaylistGateway? _gatewayForSource(PlaylistSource source) {
    for (final RemotePlaylistGateway gateway in _gateways) {
      if (gateway.source == source && gateway.isConnected) return gateway;
    }
    return null;
  }

  @override
  Stream<List<Playlist>> get playlistsStream async* {
    await _ensureLoaded();
    yield _snapshot();
    yield* _changes.stream;
  }

  @override
  Future<List<Playlist>> getAllPlaylists() async {
    await _ensureLoaded();
    return _snapshot();
  }

  @override
  Future<Playlist?> getPlaylistById(String id) async {
    await _ensureLoaded();
    for (final Playlist playlist in _playlists) {
      if (playlist.id == id) return playlist;
    }
    return null;
  }

  @override
  Future<Playlist> createPlaylist(
    String name, {
    String? description,
    PlaylistSource source = PlaylistSource.local,
  }) async {
    await _ensureLoaded();
    final DateTime now = _now();
    final RemotePlaylistGateway? gateway =
        source == PlaylistSource.local ? null : _gatewayForSource(source);
    final String? account = gateway?.accountKey;
    final String id = _newId();
    int? create;
    final Playlist? created = await _change(() {
      final rust.PlCreated created = _book.create(
        id: _key(id),
        name: _key(name),
        description: _optKey(description),
        target: playlistSourceOf(source),
        account: _optKey(account),
      );
      create = created.create;
      return created.next;
    }, (_) => _byId(id), newId: id, now: now);
    if (created == null) throw StateError('The playlist could not be created.');
    final int? ticket = create;
    if (gateway == null || ticket == null) return created;
    // On the push queue like every later push for it: the playlist is on
    // screen and editable at once, but an edit has no server id to go to
    // until this lands, so it waits for it instead of being skipped.
    _book.createQueued(ticket: ticket);
    try {
      return await _pushInOrder(
        id,
        () => _pushCreate(ticket, created, gateway),
      );
    } finally {
      _book.createEnded(ticket: ticket);
    }
  }

  @override
  Future<void> renamePlaylist(
    String id,
    String name, {
    String? description,
  }) async {
    await _ensureLoaded();
    await _change(
      () => _book.rename(
        id: _key(id),
        name: _key(name),
        description: _optKey(description),
      ),
      _changed,
    );
    // Pushed only when the provider supports it (Subsonic does; a Jellyfin
    // rename stays local-only, and a refresh re-adopts the server name). See
    // docs/features/playlists-and-delete.md.
    if (!_queues(id, rust.PlPush.rename)) return;
    await _pushInOrder(
      id,
      () => _send(
        id,
        rust.PlPush.rename,
        (RemotePlaylistGateway gateway, String remoteId, Playlist _) =>
            gateway.renameRemote(remoteId, name),
      ),
    );
  }

  /// Whether to queue a [push] of the edit just made to [id].
  bool _queues(String id, rust.PlPush push) {
    final Playlist? playlist = _byId(id);
    if (playlist == null) return false;
    final RemotePlaylistGateway? gateway = _gatewayForSource(playlist.source);
    return _book.queues(
      id: _key(id),
      push: push,
      account: _optKey(gateway?.accountKey),
      able: _takes(gateway, push),
    );
  }

  static bool _takes(RemotePlaylistGateway? gateway, rust.PlPush push) =>
      gateway != null &&
      switch (push) {
        rust.PlPush.rename => gateway.pushesRename,
        rust.PlPush.reorder => gateway.pushesReorder,
        rust.PlPush.songs => true,
      };

  /// Sends an edit of [id] through [send], its turn come, and records how it
  /// went. Reads the playlist, its server id and the account signed in as it
  /// goes out.
  Future<void> _send(
    String id,
    rust.PlPush push,
    Future<void> Function(RemotePlaylistGateway, String remoteId, Playlist)
        send,
  ) async {
    final Playlist? playlist = _byId(id);
    if (playlist == null) return;
    final RemotePlaylistGateway? gateway = _gatewayForSource(playlist.source);
    if (gateway == null) return;
    final Uint16List? remoteId = _book.sends(
      id: _key(id),
      account: _optKey(gateway.accountKey),
      able: _takes(gateway, push),
    );
    if (remoteId == null) return;
    String? error;
    try {
      await send(gateway, String.fromCharCodes(remoteId), playlist);
    } on RemoteSyncException catch (failure) {
      error = failure.message;
    }
    await _record(
      id,
      () => _book.pushAnswered(id: _key(id), error: _optKey(error)),
    );
  }

  @override
  Future<void> deletePlaylist(String id) async {
    await _ensureLoaded();
    Playlist? playlist;
    await _change(() {
      playlist = _byId(id);
      return _book.delete(id: _key(id));
    }, _changed);
    final Playlist? deleted = playlist;
    if (deleted == null) return;
    final RemotePlaylistGateway? gateway = _gatewayForSource(deleted.source);
    if (gateway == null) return;
    final int? ticket = _book.deleteSent(
      source: playlistSourceOf(deleted.source),
      owner: _optKey(deleted.owner),
      remoteId: _optKey(deleted.remoteId),
      account: _optKey(gateway.accountKey),
    );
    final String? remoteId = deleted.remoteId;
    if (ticket == null || remoteId == null) return;
    await _deleteRemote(ticket, gateway, remoteId);
  }

  /// Best-effort server delete of [remoteId], which the core numbered
  /// [ticket]. A failure can't restore the local copy, so it is swallowed: the
  /// playlist may reappear on a later refresh if the server still has it
  /// (documented limitation).
  Future<void> _deleteRemote(
    int ticket,
    RemotePlaylistGateway gateway,
    String remoteId,
  ) async {
    try {
      await gateway.deleteRemote(remoteId);
    } on RemoteSyncException catch (_) {
      // See above.
    } finally {
      _book.deleteSettled(ticket: ticket);
    }
  }

  @override
  List<String> entriesHere(Playlist playlist) {
    final List<String> uris = playlist.trackIds;
    final List<int> here = playlist.isRemote
        // A synced playlist's songs are its account's.
        ? songRefsHereFrom(_origins, uris, playlist.owner)
        : songRefsHere(_origins, uris, playlist.entryOrigins);
    return <String>[for (final int at in here) uris[at]];
  }

  @override
  Future<void> addTrack(String playlistId, String trackUri) =>
      addTracks(playlistId, <String>[trackUri]);

  @override
  Future<void> addTracks(String playlistId, List<String> trackUris) async {
    await _ensureLoaded();
    List<String> added = const <String>[];
    await _change(() {
      final rust.PlAdded result = _book.add(
        id: _key(playlistId),
        uris: _keys(trackUris),
        view: songOriginView(_origins),
      );
      added = _texts(result.added);
      return result.next;
    }, _changed);
    if (added.isEmpty) return;
    await _pushSongs(playlistId, added: added);
  }

  @override
  Future<List<int>> removeTrack(String playlistId, String trackUri) async {
    await _ensureLoaded();
    List<int> positions = const <int>[];
    await _change(() {
      final rust.PlRemoved result = _book.remove(
        id: _key(playlistId),
        uri: _key(trackUri),
      );
      positions = <int>[for (final rust.PlAt p in result.positions) p.at];
      return result.next;
    }, _changed);
    if (positions.isEmpty) return positions;
    await _pushSongs(
      playlistId,
      removed: <String>[trackUri],
    );
    return positions;
  }

  @override
  Future<void> restoreTrack(
    String playlistId,
    String trackUri,
    List<int> positions,
  ) async {
    await _ensureLoaded();
    if (trackUri.isEmpty || positions.isEmpty) return;
    final bool restored = await _change(
      () => _book.restore(
        id: _key(playlistId),
        uri: _key(trackUri),
        positions: <rust.PlAt>[
          for (final int at in positions) rust.PlAt(at: at)
        ],
        view: songOriginView(_origins),
      ),
      _changed,
    );
    if (!restored) return;
    // Subsonic replaces the whole ordered list, so the server gets the track
    // back in its place; Jellyfin appends it there, the same as a reorder,
    // which stays local until the next refresh adopts the server's order.
    await _pushSongs(
      playlistId,
      added: <String>[for (final int _ in positions) trackUri],
    );
  }

  @override
  Future<void> reorderTracks(
    String playlistId,
    int oldIndex,
    int newIndex, {
    List<String>? shown,
  }) async {
    await _ensureLoaded();
    // A downward move reports a newIndex one past the intended slot, as
    // ReorderableListView does; with [shown], the song moved is found by
    // identity, the order the caller saw being maybe no longer the stored one.
    final bool moved = await _change(
      () => _book.reorder(
        id: _key(playlistId),
        from: oldIndex,
        to: newIndex,
        shown: shown == null ? null : _keys(shown),
      ),
      _changed,
    );
    if (!moved) return;
    // Pushed only to a provider that mirrors order (Subsonic replaces the
    // full ordered list; Jellyfin reorder stays local-only, and a refresh
    // re-adopts the server order).
    if (!_queues(playlistId, rust.PlPush.reorder)) return;
    await _pushSongs(playlistId);
  }

  @override
  Future<void> markSyncState(
    String id,
    PlaylistSyncState state, {
    String? error,
  }) async {
    await _ensureLoaded();
    await _change(
      () => _book.mark(
        id: _key(id),
        state: _stateOf(state),
        error: _optKey(error),
      ),
      _changed,
    );
  }

  @override
  Future<PlaylistSyncResult> refreshFromRemote({PlaylistSource? source}) async {
    await _ensureLoaded();
    final List<RemotePlaylistGateway> connected = <RemotePlaylistGateway>[
      for (final RemotePlaylistGateway g in _gateways)
        if (g.isConnected && (source == null || g.source == source)) g,
    ];
    if (connected.isEmpty) {
      return const PlaylistSyncResult.notConfigured();
    }

    // Startup, resume, opening the Playlists tab and the end of every library
    // sync all ask for a refresh, often at once. A caller joins the one in
    // flight rather than stacking another 1 + N round-trips per provider, when
    // it asks the same accounts.
    final rust.PlRefresh asked = _book.refresh(
      connected: <rust.PlAsk>[
        for (final RemotePlaylistGateway g in connected)
          rust.PlAsk(
            source: playlistSourceOf(g.source),
            account: _optKey(g.accountKey),
          ),
      ],
    );
    final Future<PlaylistSyncResult>? inFlight = _refresh;
    if (asked.joined && inFlight != null) return inFlight;
    return _refresh = _fetchAndMerge(asked.ticket, connected);
  }

  /// Fetches every connected provider's playlists, then folds them into the
  /// playlists as they are *when the answers land*: the fetch is 1 + N
  /// requests per provider, and the user keeps editing while it runs.
  Future<PlaylistSyncResult> _fetchAndMerge(
    int ticket,
    List<RemotePlaylistGateway> connected,
  ) async {
    try {
      final List<RemotePlaylistGateway> asked = <RemotePlaylistGateway>[];
      for (final RemotePlaylistGateway gateway in connected) {
        final PlSource source = playlistSourceOf(gateway.source);
        if (!_book.asks(
          ticket: ticket,
          source: source,
          account: _optKey(_connectedAccount(gateway)),
        )) {
          continue;
        }
        asked.add(gateway);
        rust.PlListing? listing;
        try {
          listing = _listingOf(await gateway.fetchPlaylists());
        } on RemoteSyncException {
          // Offline or transient for this provider: keep its synced playlists
          // and move on to the others.
        }
        _book.answered(ticket: ticket, source: source, listing: listing);
      }
      // In turn from here: nothing else changes the playlists between the
      // merge reading them and the result being saved.
      return await _inTurn(() => _mergeAnswers(ticket, asked));
    } finally {
      _book.refreshEnded(ticket: ticket);
    }
  }

  static String? _connectedAccount(RemotePlaylistGateway gateway) =>
      gateway.isConnected ? gateway.accountKey : null;

  /// Merges every answer to the refresh [ticket] and saves the result. A save
  /// the disk refuses throws, and the refresh reports it failed, with the
  /// playlists left as they were. Called in turn.
  Future<PlaylistSyncResult> _mergeAnswers(
    int ticket,
    List<RemotePlaylistGateway> asked,
  ) async {
    List<Playlist> next = _playlists;
    final List<String> imported = <String>[];
    try {
      for (final RemotePlaylistGateway gateway in asked) {
        final List<rust.PlNext>? merged = _book.merge(
          ticket: ticket,
          source: playlistSourceOf(gateway.source),
          account: _optKey(_connectedAccount(gateway)),
          view: songOriginView(_origins),
        );
        if (merged != null) next = _listOf(merged, next, imported: imported);
      }
    } catch (_) {
      _book.discard();
      rethrow;
    }
    if (!identical(next, _playlists)) await _write(next, imported: imported);
    final rust.PlMerged result = _book.merged(ticket: ticket);
    // A create is a push, and a push records its outcome in turn, so it can
    // only start after this one. The refresh doesn't wait for it: it reports
    // what it fetched, and the create settles its playlist when it lands.
    if (result.retries.isNotEmpty) {
      unawaited(_retryCreates(_texts(result.retries)));
    }
    return switch (result.outcome) {
      rust.PlOutcome.synced => PlaylistSyncResult.synced(result.count),
      rust.PlOutcome.failed => const PlaylistSyncResult.failed(),
      rust.PlOutcome.notConfigured => const PlaylistSyncResult.notConfigured(),
    };
  }

  /// Sends again the create of each playlist in [ids], whose earlier one
  /// failed (or never answered) and which the server does not list.
  Future<void> _retryCreates(List<String> ids) async {
    for (final String id in ids) {
      final Playlist? failed = _byId(id);
      if (failed == null) continue;
      final RemotePlaylistGateway? gateway = _gatewayForSource(failed.source);
      if (gateway == null) continue;
      final int? ticket =
          _book.retry(id: _key(id), account: _optKey(gateway.accountKey));
      if (ticket == null) continue;
      try {
        await _pushInOrder(id, () async {
          final Playlist? pending =
              await _record(id, () => _book.retryMarked(id: _key(id)));
          if (pending == null || !_book.awaitsCreate(id: _key(id))) return;
          await _pushCreate(ticket, pending, gateway);
        });
      } finally {
        _book.createEnded(ticket: ticket);
      }
    }
  }

  @override
  Future<void> clearRemote({PlaylistSource? source}) async {
    // Counted before anything else, so a refresh whose fetch is in flight
    // drops the signed-out account's answer instead of re-importing it.
    // With the bridge not up yet, nothing has been asked of a server.
    if (LinthraBridgeLoader.isUp) {
      _book.signedOut(sources: <PlSource>[
        for (final RemotePlaylistGateway g in _gateways)
          if (source == null || g.source == source) playlistSourceOf(g.source),
      ]);
    }
    await _ensureLoaded();
    // Unlike an edit, this stands even when the disk refuses it: the account
    // is signed out either way, and keeping its playlists would show them to
    // whoever signs in next. The next save that lands writes it too.
    await _change(
      () => _book.clear(
        source: source == null ? null : playlistSourceOf(source),
        view: songOriginView(_origins),
      ),
      _changed,
      keepIfRefused: true,
    );
  }

  /// Carries a moved local file to its new path in every device playlist that
  /// holds it, in the same place, so tidying a folder doesn't leave the song
  /// missing from them.
  ///
  /// Only device playlists and local paths take part: a synced playlist holds
  /// its server's songs, and a `scheme:` uri is a server's to change, so one
  /// is refused rather than rewritten. Nothing is pushed anywhere. A playlist
  /// that already lists the new path keeps whichever entry came first. Not an
  /// edit, so [Playlist.updatedAt] stays as it was.
  ///
  /// Never throws: a save the disk refuses leaves every playlist as it was
  /// and completes with false, so the move is kept and asked again
  /// rather than failing the scan that asked. Asked again, it finds the old
  /// path gone from every playlist and saves nothing.
  @override
  Future<bool> reassignTrack({
    required String fromUri,
    required String toUri,
  }) async {
    if (fromUri == toUri) return true;
    if (_isRemoteUri(fromUri) || _isRemoteUri(toUri)) return true;
    try {
      await _ensureLoaded();
      await _change(
          () => _book.reassign(from: _key(fromUri), to: _key(toUri)), _changed);
      return true;
    } on LocalStoreWriteException {
      return false; // Already reported by [_write].
    } catch (error) {
      StabilityDiagnostics.trackMoveFailedUnexpectedly('playlists', error);
      return false;
    }
  }

  static bool _isRemoteUri(String trackUri) =>
      MusicProviders.bareRemoteIdForTrackUri(trackUri) != null;

  // --- Internal helpers --------------------------------------------------

  /// Re-keys a pre-uri store's bare-`id` membership onto the provider-namespaced
  /// [Track.uri], once, after the catalog is available.
  ///
  /// A remote-synced playlist could only ever hold its provider's items, so each
  /// of its bare ids is namespaced with that scheme unambiguously. A local
  /// playlist's members are resolved against the catalog: a local path is
  /// already its own uri; a bare remote id adopts its catalog owner's uri when a
  /// single provider exposes it, and is left untouched when more than one does -
  /// or when the catalog doesn't have it. Persists locally only (never pushes).
  Future<void> _migrateLegacyTrackIdsOnce() async {
    if (_migratedLegacyTrackIds) return;
    final rust.PlHolds holds = _book.holdsSongs();
    if (!holds.any) {
      _migratedLegacyTrackIds = true;
      return;
    }

    List<Track> catalog = const <Track>[];
    final Future<List<Track>> Function()? oracle = _catalogForMigration;
    if (oracle != null && holds.device) {
      final List<Track> tracks;
      try {
        tracks = await oracle();
      } catch (_) {
        return; // Transient read failure: defer so a later call can retry.
      }
      // An empty catalog this early is "not loaded yet", not "no library";
      // defer so an unambiguous local membership isn't stranded as a bare id.
      if (tracks.isEmpty) return;
      catalog = tracks;
    }
    _migratedLegacyTrackIds = true;

    // In turn, and kept even when the disk refuses it: it re-keys the same
    // way on every try, so the next save that lands writes it.
    await _change(
      () => _book.migrate(
        catalogIds: <Uint16List>[for (final Track t in catalog) _key(t.id)],
        catalogUris: <Uint16List>[for (final Track t in catalog) _key(t.uri)],
      ),
      _changed,
      keepIfRefused: true,
    );
  }

  /// Sends the create [ticket] of [playlist] to its server, returning the
  /// updated playlist (with a [Playlist.remoteId] + [PlaylistSyncState.synced]
  /// on success, or [PlaylistSyncState.syncFailed] + a friendly error on
  /// failure).
  Future<Playlist> _pushCreate(
    int ticket,
    Playlist playlist,
    RemotePlaylistGateway gateway,
  ) async {
    final Uint16List id = _key(playlist.id);
    if (!_book.createSent(
      ticket: ticket,
      account: _optKey(gateway.accountKey),
    )) {
      return playlist;
    }
    final String remoteId;
    try {
      remoteId = await gateway.createRemotePlaylist(
        playlist.name,
        playlist.trackIds,
      );
    } on RemoteSyncException catch (failure) {
      final Playlist? failed = await _record(
        playlist.id,
        () => _book.createAnswered(
          ticket: ticket,
          id: id,
          error: _key(failure.message),
        ),
      );
      return failed ?? playlist;
    }
    // In turn, so a delete or a sign-out made while the server was making it
    // has settled by the time this reads the playlist.
    final Playlist? bound = await _record(
      playlist.id,
      () => _book.createAnswered(
        ticket: ticket,
        id: id,
        remoteId: _key(remoteId),
      ),
    );
    if (bound != null) return bound;
    // Deleted here while the server was still making it: left there, it would
    // come back with the next refresh.
    final int? orphan = _book.createOrphaned(
      ticket: ticket,
      remoteId: _key(remoteId),
      account: _optKey(gateway.accountKey),
    );
    if (orphan != null) await _deleteRemote(orphan, gateway, remoteId);
    return playlist;
  }

  /// Queues a push of the songs of [id] behind any push for it still out
  /// (see [_pushInOrder]), when its server takes one.
  ///
  /// [added]/[removed] are the delta; the full ordered membership is read as
  /// the push goes out and passed too, so a full-replace provider (Subsonic)
  /// has the exact list while an incremental one (Jellyfin) uses the delta.
  Future<void> _pushSongs(
    String id, {
    List<String> added = const <String>[],
    List<String> removed = const <String>[],
  }) async {
    if (!_queues(id, rust.PlPush.songs)) return;
    await _pushInOrder(
      id,
      () => _send(
        id,
        rust.PlPush.songs,
        (RemotePlaylistGateway gateway, String remoteId, Playlist playlist) =>
            gateway.syncMembership(
          remoteId,
          orderedTrackUris: playlist.trackIds,
          added: added,
          removed: removed,
        ),
      ),
    );
  }

  /// Runs [send] once every push queued before it for [playlistId] has
  /// finished, and keeps that playlist out of refresh merges until then.
  ///
  /// Two pushes for one playlist on the wire at once can reach the server in
  /// either order, and a Subsonic push replaces the whole song list: the
  /// older list landing last would quietly undo the newer edit there, as would
  /// the older of two renames. And a refresh answered while a push is still
  /// out may carry the server's copy from before it. Adopting that would drop
  /// the edit on screen, and the next Subsonic push, sending the list as it
  /// then stood, would drop it on the server too.
  Future<T> _pushInOrder<T>(String playlistId, Future<T> Function() send) {
    final Uint16List id = _key(playlistId);
    _book.pushQueued(id: id);
    final Future<void>? earlier = _pushes[playlistId];
    final Future<T> push = earlier == null
        ? send()
        // Only when it ends matters here. Whoever made the earlier edit gets
        // its result, an error included, from their own future.
        : earlier.then((_) {}, onError: (Object _) {}).then((_) => send());
    _pushes[playlistId] = push;
    return push.whenComplete(() {
      _book.pushEnded(id: id);
      if (identical(_pushes[playlistId], push)) _pushes.remove(playlistId);
    });
  }

  Playlist? _byId(String id) {
    for (final Playlist p in _playlists) {
      if (p.id == id) return p;
    }
    return null;
  }

  /// Runs [change] once every change queued before it has finished, so each
  /// one starts from what the last one left and nothing else changes the
  /// playlists between its read and its save.
  Future<T> _inTurn<T>(Future<T> Function() change) {
    final Future<T> run = _queue.then((_) => change());
    _queue = run.then((_) {}, onError: (Object _) {});
    return run;
  }

  /// Saves [next], the list the core has staged, and only then makes it the
  /// playlists, there and here, and emits it. Called in turn (see [_inTurn]).
  ///
  /// A save the disk refuses throws with memory, the stream and the disk all
  /// as they were: the edit is not half there, where the next save that works
  /// would write it after all. With [keepIfRefused], for what stands
  /// whatever the disk says, [next] is made current anyway before it throws.
  Future<void> _write(
    List<Playlist> next, {
    List<String> imported = const <String>[],
    bool keepIfRefused = false,
  }) async {
    try {
      await _store.save(next);
    } catch (error) {
      if (error is LocalStoreWriteException) {
        StabilityDiagnostics.localStoreWriteFailure(error.area.name);
      }
      if (keepIfRefused) {
        _commit(next, imported);
      } else {
        _book.discard();
      }
      rethrow;
    }
    _commit(next, imported);
  }

  void _commit(List<Playlist> next, List<String> imported) {
    _book.commit(ids: _keys(imported));
    _playlists = next;
    _emit();
  }

  /// Saves, in turn, what [stage] makes of the playlists, then answers
  /// [result], told whether it changed any. A refused save throws, having
  /// changed nothing unless [keepIfRefused].
  Future<T> _change<T>(
    List<rust.PlNext>? Function() stage,
    T Function(bool changed) result, {
    String newId = '',
    DateTime? now,
    bool keepIfRefused = false,
  }) =>
      _inTurn(() async {
        final List<Playlist> next;
        try {
          final List<rust.PlNext>? staged = stage();
          if (staged == null) return result(false);
          next = _listOf(staged, _playlists, newId: newId, now: now);
        } catch (_) {
          _book.discard();
          rethrow;
        }
        await _write(next, keepIfRefused: keepIfRefused);
        return result(true);
      });

  static bool _changed(bool changed) => changed;

  /// [_change] for what a server answered about [id] (a create's id, a push
  /// landing or failing): true whether or not the disk takes it, so it is
  /// kept when the save is refused, and the next save that lands writes it.
  /// Never throws: the listener's own change was saved already. Returns the
  /// playlist it left, or null when there is none.
  Future<Playlist?> _record(
    String id,
    List<rust.PlNext>? Function() stage,
  ) async {
    try {
      return await _change(stage, (_) => _byId(id), keepIfRefused: true);
    } catch (_) {
      return _byId(id);
    }
  }

  /// The playlists the core staged as [next], from [before]. One it imported
  /// gets an id, added to [imported] for the core to have too; a new one of
  /// the listener's is [newId], made at [now].
  List<Playlist> _listOf(
    List<rust.PlNext> next,
    List<Playlist> before, {
    List<String>? imported,
    String newId = '',
    DateTime? now,
  }) {
    final List<Playlist> list = <Playlist>[];
    for (final rust.PlNext step in next) {
      final int? from = step.from;
      final rust.PlChanged? c = step.change;
      final Playlist? old = from == null ? null : before[from];
      if (c == null) {
        if (old != null) list.add(old);
        continue;
      }
      String id = old?.id ?? newId;
      if (old == null && imported != null) imported.add(id = _newId());
      final List<Uint16List>? tracks = c.tracks;
      final List<SongOriginEntry>? origins = c.origins;
      list.add(Playlist(
        id: id,
        name: String.fromCharCodes(c.name),
        description: _optText(c.description),
        source: _sourceFrom(c.source),
        remoteId: _optText(c.remoteId),
        trackIds: tracks == null ? old!.trackIds : _texts(tracks),
        createdAt: old == null ? now ?? _now() : old.createdAt,
        updatedAt: c.touched ? now ?? _now() : old?.updatedAt,
        syncState: _stateFrom(c.state),
        lastSyncError: _optText(c.error),
        owner: _optText(c.owner),
        entryOrigins: origins == null
            ? old!.entryOrigins
            : <String, String>{
                for (final SongOriginEntry e in origins)
                  String.fromCharCodes(e.key): String.fromCharCodes(e.origin),
              },
      ));
    }
    return list;
  }

  List<Playlist> _snapshot() => List<Playlist>.unmodifiable(_playlists);

  void _emit() {
    if (!_changes.isClosed) _changes.add(_snapshot());
  }

  Future<void> dispose() => _changes.close();
}

/// A string as the code units the Rust core works on, so it comes back
/// exactly.
Uint16List _key(String text) => Uint16List.fromList(text.codeUnits);

Uint16List? _optKey(String? text) => text == null ? null : _key(text);

List<Uint16List> _keys(Iterable<String> texts) =>
    <Uint16List>[for (final String t in texts) _key(t)];

List<String> _texts(List<Uint16List> units) =>
    <String>[for (final Uint16List u in units) String.fromCharCodes(u)];

String? _optText(Uint16List? units) =>
    units == null ? null : String.fromCharCodes(units);

rust.PlStored _stored(Playlist p) => rust.PlStored(
      id: _key(p.id),
      name: _key(p.name),
      description: _optKey(p.description),
      source: playlistSourceOf(p.source),
      remoteId: _optKey(p.remoteId),
      tracks: _keys(p.trackIds),
      state: _stateOf(p.syncState),
      error: _optKey(p.lastSyncError),
      owner: _optKey(p.owner),
      origins: <SongOriginEntry>[
        for (final MapEntry<String, String> e in p.entryOrigins.entries)
          SongOriginEntry(key: _key(e.key), origin: _key(e.value)),
      ],
    );

rust.PlListing _listingOf(RemotePlaylistListing listing) => rust.PlListing(
      playlists: <rust.PlRemote>[
        for (final RemotePlaylistData p in listing.playlists)
          rust.PlRemote(
            remoteId: _key(p.remoteId),
            name: _key(p.name),
            tracks: _keys(p.trackUris),
          ),
      ],
      unread: _keys(listing.unread),
    );

PlaylistSource _sourceFrom(PlSource source) => switch (source) {
      PlSource.local => PlaylistSource.local,
      PlSource.jellyfin => PlaylistSource.jellyfin,
      PlSource.subsonic => PlaylistSource.subsonic,
    };

rust.PlSyncState _stateOf(PlaylistSyncState state) => switch (state) {
      PlaylistSyncState.localOnly => rust.PlSyncState.localOnly,
      PlaylistSyncState.synced => rust.PlSyncState.synced,
      PlaylistSyncState.pendingCreate => rust.PlSyncState.pendingCreate,
      PlaylistSyncState.pendingUpdate => rust.PlSyncState.pendingUpdate,
      PlaylistSyncState.pendingDelete => rust.PlSyncState.pendingDelete,
      PlaylistSyncState.syncFailed => rust.PlSyncState.syncFailed,
    };

PlaylistSyncState _stateFrom(rust.PlSyncState state) => switch (state) {
      rust.PlSyncState.localOnly => PlaylistSyncState.localOnly,
      rust.PlSyncState.synced => PlaylistSyncState.synced,
      rust.PlSyncState.pendingCreate => PlaylistSyncState.pendingCreate,
      rust.PlSyncState.pendingUpdate => PlaylistSyncState.pendingUpdate,
      rust.PlSyncState.pendingDelete => PlaylistSyncState.pendingDelete,
      rust.PlSyncState.syncFailed => PlaylistSyncState.syncFailed,
    };
