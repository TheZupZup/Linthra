import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show mapEquals;

import '../../core/models/playlist.dart';
import '../../core/models/track.dart';
import '../../core/native/api/playlists.dart' as rust;
import '../../core/native/linthra_bridge.dart';
import '../../core/repositories/local_store_write_exception.dart';
import '../../core/repositories/playlist_repository.dart';
import '../../core/repositories/playlist_store.dart';
import '../../core/repositories/remote_sync_gateway.dart';
import '../../core/repositories/remote_sync_result.dart';
import '../../core/repositories/track_identity_reassignable.dart';
import '../../core/services/song_origins.dart';
import '../../core/services/stability_diagnostics.dart';
import '../../core/sources/jellyfin/jellyfin_track_mapper.dart';
import '../../core/sources/music_provider.dart';
import '../../core/sources/plex/plex_track_mapper.dart';
import '../../core/sources/subsonic/subsonic_track_mapper.dart';
import 'playlist_status.dart';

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
/// What each change and each server answer does to the playlists is decided
/// in the Rust core (native/linthra_core/src/playlists.rs): how an answer
/// folds in, what an edit does to a song list, how old bare ids are
/// re-keyed, what a sign-out leaves. Where each playlist stands with its
/// server (sync state, error, server id, account) after a create, a push or
/// an answer is decided there too (src/playlist_status.rs, through
/// playlist_status.dart). This class holds the playlists, the
/// turn changes wait in, the pushes, creates and deletes in flight, and the
/// store; it builds the playlists those decisions describe, in their order.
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

  List<Playlist> _playlists = <Playlist>[];
  bool _loaded = false;

  /// The end of the queue every change to [_playlists] waits in. See
  /// [_inTurn].
  Future<void> _queue = Future<void>.value();

  /// Guards the one-time legacy bare-id → uri membership migration so it runs at
  /// most once, after the catalog is available (see [_migrateLegacyTrackIdsOnce]).
  bool _migratedLegacyTrackIds = false;

  /// How many times each provider's synced playlists have been cleared (its
  /// sign-out). A refresh notes the counts before fetching and discards a
  /// provider's answer if its count moved meanwhile (see [refreshFromRemote]).
  final Map<PlaylistSource, int> _clears = <PlaylistSource, int>{};

  /// The refresh currently fetching, and the clear count and account of each
  /// provider it is asking, so an overlapping caller can join it.
  Future<PlaylistSyncResult>? _refreshInFlight;
  Map<PlaylistSource, ({int clears, String? account})> _refreshInFlightAsks =
      const <PlaylistSource, ({int clears, String? account})>{};

  /// Numbers each provider fetch in the order it was sent, so a later request
  /// (a newer answer) can be told from an earlier one.
  int _fetchesSent = 0;

  /// How many refreshes have fetches out, and, while any do, which playlist
  /// object each merge left in place and the number of the fetch it came
  /// from. Two refreshes overlap when a provider signs in or out while one is
  /// out; this is how each tells the other's merge from the user's edit (see
  /// [_mergeRemote]). Only a refresh already out when a merge landed can ask
  /// about it, so it is dropped once none are.
  int _refreshesOut = 0;
  final Map<String, ({Playlist playlist, int fetch})> _mergedBy =
      <String, ({Playlist playlist, int fetch})>{};

  /// The latest rename or membership push queued for each synced playlist,
  /// until it has finished. See [_pushInOrder].
  final Map<String, Future<void>> _pushes = <String, Future<void>>{};

  /// The creates still out, each as the provider and account it went to and
  /// that provider's sign-out count when it left. See [_mergeRemote].
  final List<({PlaylistSource source, int clears, String? account})>
      _createsOut = <({PlaylistSource source, int clears, String? account})>[];

  /// Server playlists deleted here, with the account they were deleted from,
  /// that a refresh answer for that account may still list: `null` while the
  /// delete is out, then the number of the last fetch sent before it settled.
  /// Kept while a refresh that may have read the server before it is out; see
  /// [_mergeRemote] and [_settleDelete].
  final Map<({PlaylistSource source, String? account, String remoteId}), int?>
      _deletes =
      <({PlaylistSource source, String? account, String remoteId}), int?>{};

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
      _playlists = <Playlist>[
        for (final Playlist p in await _store.load())
          // A create still out when the app last closed is a create that
          // failed: no answer is coming.
          playlistStepped(p, rust.PlStep.loaded, error: _unfinishedCreate),
      ];
      _loaded = true;
    }
    await _migrateLegacyTrackIdsOnce();
  }

  /// The [Playlist.lastSyncError] of a playlist whose create never answered.
  static const String _unfinishedCreate =
      'Linthra closed before the server confirmed this playlist was created.';

  /// The connected gateway that serves [source], or `null` when that provider is
  /// local-only, not registered, or not signed in.
  RemotePlaylistGateway? _gatewayForSource(PlaylistSource source) {
    for (final RemotePlaylistGateway gateway in _gateways) {
      if (gateway.source == source && gateway.isConnected) return gateway;
    }
    return null;
  }

  /// The gateway [playlist] may be pushed through: its provider's, signed in
  /// to the account it belongs to. Null otherwise, an unowned playlist from
  /// before owners were recorded included: nothing of it is pushed until a
  /// refresh has adopted it.
  ///
  /// Asked right before each request: a gateway reads its session when the
  /// request starts, so nothing can switch accounts in between.
  RemotePlaylistGateway? _gatewayFor(Playlist playlist) {
    final RemotePlaylistGateway? gateway = _gatewayForSource(playlist.source);
    final String? account = gateway?.accountKey;
    if (account == null || account != playlist.owner) return null;
    return gateway;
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
    Playlist playlist = playlistWithStatus(
      Playlist(
        id: _newId(),
        name: name,
        description: description,
        createdAt: now,
        updatedAt: now,
      ),
      rust.playlistNewStatus(
        target: playlistSourceOf(source),
        signedIn: account != null,
      ),
      account: account,
    );
    await _inTurn(() => _write(<Playlist>[..._playlists, playlist]));
    if (gateway != null && playlist.isRemote) {
      // On the push queue like every later push for it: the playlist is on
      // screen and editable at once, but an edit has no server id to go to
      // until this lands, so it waits for it instead of being skipped.
      final Playlist pending = playlist;
      // Out until it has settled (bound to its server id, failed, or deleted
      // on the server again); see [_mergeRemote].
      final ({PlaylistSource source, int clears, String? account}) create =
          (source: source, clears: _clearsOf(source), account: account);
      _createsOut.add(create);
      try {
        playlist = await _pushInOrder(
          pending.id,
          () => _pushCreate(pending, gateway),
        );
      } finally {
        _createsOut.remove(create);
      }
    }
    return playlist;
  }

  @override
  Future<void> renamePlaylist(
    String id,
    String name, {
    String? description,
  }) async {
    await _ensureLoaded();
    await _edit(
      id,
      (Playlist p) => p.copyWith(
        name: name,
        description: description == null
            ? null
            : () => description.isEmpty ? null : description,
        updatedAt: _now(),
      ),
    );
    // Push the rename only for a synced playlist whose provider supports it
    // (Subsonic does; a Jellyfin rename stays local-only, and a refresh
    // re-adopts the server name). See docs/features/playlists-and-delete.md.
    final Playlist? playlist = _byId(id);
    if (playlist == null || !playlist.isRemote) return;
    if (!(_gatewayFor(playlist)?.pushesRename ?? false)) return;
    await _pushInOrder(id, () => _sendRename(id, name));
  }

  /// Sends a rename to the server, reading the playlist when it goes out.
  Future<void> _sendRename(String id, String name) async {
    final Playlist? playlist = _byId(id);
    if (playlist == null || !playlist.isRemote || playlist.remoteId == null) {
      return;
    }
    final RemotePlaylistGateway? gateway = _gatewayFor(playlist);
    if (gateway == null || !gateway.pushesRename) return;
    try {
      await gateway.renameRemote(playlist.remoteId!, name);
      await _record(id, _confirmedPush);
    } on RemoteSyncException catch (error) {
      await _record(
        id,
        (Playlist p) =>
            playlistStepped(p, rust.PlStep.pushFailed, error: error.message),
      );
    }
  }

  @override
  Future<void> deletePlaylist(String id) async {
    await _ensureLoaded();
    final Playlist? playlist = await _inTurn(() async {
      final Playlist? found = _byId(id);
      if (found == null) return null;
      await _write(<Playlist>[
        for (final Playlist p in _playlists)
          if (p.id != id) p,
      ]);
      return found;
    });
    if (playlist == null) return;
    // Best-effort server delete for a synced playlist (only ever reached after
    // the UI's explicit delete confirmation). A failure can't restore the local
    // copy, so it is intentionally swallowed - the local delete stands.
    if (playlist.isRemote && playlist.remoteId != null) {
      final RemotePlaylistGateway? gateway = _gatewayFor(playlist);
      if (gateway != null) {
        final ({
          PlaylistSource source,
          String? account,
          String remoteId
        }) deleted = (
          source: playlist.source,
          account: playlist.owner,
          remoteId: playlist.remoteId!,
        );
        _deletes[deleted] = null;
        try {
          await gateway.deleteRemote(playlist.remoteId!);
        } on RemoteSyncException catch (_) {
          // Swallowed: the playlist is already gone locally. It may reappear on a
          // later refresh if the server still has it (documented limitation).
        } finally {
          _settleDelete(deleted);
        }
      }
    }
  }

  /// Notes that the server delete of [deleted] has settled. A refresh that
  /// asked the server before this may still have it in its answer; one that
  /// asks after won't, unless the delete failed (then it is back, as a failed
  /// delete always was).
  void _settleDelete(
      ({PlaylistSource source, String? account, String remoteId}) deleted) {
    if (_refreshesOut == 0) {
      _deletes.remove(deleted);
    } else {
      _deletes[deleted] = _fetchesSent;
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

  /// [p]'s entry origins with [uris], just added, recorded as the origin
  /// signed in now. Only a device playlist keeps them: a synced one's songs
  /// are its account's.
  Map<String, String> _withOrigins(Playlist p, Iterable<String> uris) {
    if (p.isRemote) return p.entryOrigins;
    final Map<String, String> origins = <String, String>{...p.entryOrigins};
    final List<String> added = uris.toList();
    final List<String?> recorded = songOriginsToRecord(_origins, added);
    for (int i = 0; i < added.length; i++) {
      final String? origin = recorded[i];
      if (origin != null) origins[added[i]] = origin;
    }
    return origins;
  }

  /// [origins] without the entries [trackIds] no longer lists.
  static Map<String, String> _keptOrigins(
    Map<String, String> origins,
    List<String> trackIds,
  ) {
    if (origins.isEmpty) return origins;
    final Set<String> listed = trackIds.toSet();
    return <String, String>{
      for (final MapEntry<String, String> entry in origins.entries)
        if (listed.contains(entry.key)) entry.key: entry.value,
    };
  }

  @override
  Future<void> addTrack(String playlistId, String trackUri) =>
      addTracks(playlistId, <String>[trackUri]);

  @override
  Future<void> addTracks(String playlistId, List<String> trackUris) async {
    await _ensureLoaded();
    final List<String> added = <String>[];
    await _edit(playlistId, (Playlist p) {
      final rust.PlAdded result = rust.playlistAddTracks(
        tracks: _keys(p.trackIds),
        uris: _keys(trackUris),
      );
      added.addAll(_texts(result.added));
      if (added.isEmpty) return p;
      return p.copyWith(
        trackIds: _texts(result.tracks),
        updatedAt: _now(),
        entryOrigins: _withOrigins(p, added),
      );
    });
    if (added.isEmpty) return;
    await _pushMembership(playlistId, added: added, removed: const <String>[]);
  }

  @override
  Future<List<int>> removeTrack(String playlistId, String trackUri) async {
    await _ensureLoaded();
    List<int> positions = const <int>[];
    await _edit(playlistId, (Playlist p) {
      final rust.PlRemoved result = rust.playlistRemoveTrack(
        tracks: _keys(p.trackIds),
        uri: _key(trackUri),
      );
      positions = <int>[for (final rust.PlAt p in result.positions) p.at];
      if (positions.isEmpty) return p;
      final List<String> kept = _texts(result.tracks);
      return p.copyWith(
        trackIds: kept,
        updatedAt: _now(),
        entryOrigins: _keptOrigins(p.entryOrigins, kept),
      );
    });
    if (positions.isEmpty) return positions;
    await _pushMembership(
      playlistId,
      added: const <String>[],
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
    bool restored = false;
    await _edit(playlistId, (Playlist p) {
      // Each copy goes back in its place, lowest first.
      final List<Uint16List>? updated = rust.playlistRestoreTrack(
        tracks: _keys(p.trackIds),
        uri: _key(trackUri),
        positions: <rust.PlAt>[
          for (final int at in positions) rust.PlAt(at: at)
        ],
      );
      if (updated == null) return p;
      restored = true;
      return p.copyWith(
        trackIds: _texts(updated),
        updatedAt: _now(),
        entryOrigins: _withOrigins(p, <String>[trackUri]),
      );
    });
    if (!restored) return;
    // Subsonic replaces the whole ordered list, so the server gets the track
    // back in its place; Jellyfin appends it there, the same as a reorder,
    // which stays local until the next refresh adopts the server's order.
    await _pushMembership(
      playlistId,
      added: <String>[for (final int _ in positions) trackUri],
      removed: const <String>[],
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
    bool moved = false;
    await _edit(playlistId, (Playlist p) {
      // A downward move reports a newIndex one past the intended slot, as
      // ReorderableListView does; with [shown], the song moved is found by
      // identity, the order the caller saw being maybe no longer the stored
      // one.
      final List<Uint16List>? ids = rust.playlistReordered(
        tracks: _keys(p.trackIds),
        oldIndex: oldIndex,
        newIndex: newIndex,
        shown: shown == null ? null : _keys(shown),
      );
      if (ids == null) return p;
      moved = true;
      return p.copyWith(trackIds: _texts(ids), updatedAt: _now());
    });
    if (!moved) return;
    // Push reorder only for a provider that mirrors order (Subsonic replaces the
    // full ordered list; Jellyfin reorder stays local-only, and a refresh
    // re-adopts the server order).
    final Playlist? current = _byId(playlistId);
    if (current == null || !current.isRemote || current.remoteId == null) {
      return;
    }
    final RemotePlaylistGateway? gateway = _gatewayFor(current);
    if (gateway == null || !gateway.pushesReorder) return;
    await _pushMembership(
      playlistId,
      added: const <String>[],
      removed: const <String>[],
    );
  }

  @override
  Future<void> markSyncState(
    String id,
    PlaylistSyncState state, {
    String? error,
  }) async {
    await _ensureLoaded();
    await _edit(
      id,
      (Playlist p) => p.copyWith(
        syncState: state,
        lastSyncError: () => error,
      ),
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
    // flight rather than stacking another 1 + N round-trips per provider, but
    // only when that one is asking exactly the providers this call would ask,
    // under the same sign-in: one that started before a sign-in (or a sign-out)
    // would answer for the wrong set of accounts, and could still be waiting
    // on one that is gone.
    final Map<PlaylistSource, int> clears = <PlaylistSource, int>{
      for (final RemotePlaylistGateway g in connected)
        g.source: _clearsOf(g.source),
    };
    // An account can take over without a sign-out in between, so the clear
    // counts alone don't say it's the same sign-in.
    final Map<PlaylistSource, ({int clears, String? account})> asks =
        <PlaylistSource, ({int clears, String? account})>{
      for (final RemotePlaylistGateway g in connected)
        g.source: (clears: clears[g.source]!, account: g.accountKey),
    };
    final Future<PlaylistSyncResult>? inFlight = _refreshInFlight;
    if (inFlight != null && mapEquals(asks, _refreshInFlightAsks)) {
      return inFlight;
    }
    final Future<PlaylistSyncResult> refresh =
        _fetchAndMerge(connected, clears);
    _refreshInFlight = refresh;
    _refreshInFlightAsks = asks;
    try {
      return await refresh;
    } finally {
      if (identical(_refreshInFlight, refresh)) _refreshInFlight = null;
    }
  }

  /// Fetches every connected provider's playlists, then folds them into the
  /// playlists as they are *when the answers land*.
  ///
  /// The fetch is 1 + N requests per provider, and the user keeps editing
  /// while it runs. So nothing read from [_playlists] before an await is ever
  /// written back after it: the merge reads the current list in its turn with
  /// the edits, and nothing else changes it before the result is saved (see
  /// [_mergeAnswers]).
  Future<PlaylistSyncResult> _fetchAndMerge(
    List<RemotePlaylistGateway> connected,
    Map<PlaylistSource, int> clears,
  ) async {
    _refreshesOut++;
    try {
      return await _fetchAndMergeOnce(connected, clears);
    } finally {
      if (--_refreshesOut == 0) {
        _mergedBy.clear();
        _deletes.removeWhere((_, int? settled) => settled != null);
      }
    }
  }

  Future<PlaylistSyncResult> _fetchAndMergeOnce(
    List<RemotePlaylistGateway> connected,
    Map<PlaylistSource, int> clears,
  ) async {
    // Playlists are immutable and every edit replaces the object, so keeping
    // the ones present now lets the merge tell, by identity, which playlists
    // were created, edited or deleted while the fetch was in flight.
    final Map<String, Playlist> before = <String, Playlist>{
      for (final Playlist p in _playlists) p.id: p,
    };

    final Map<RemotePlaylistGateway,
            ({RemotePlaylistListing answer, int fetch, String account})>
        fetched = <RemotePlaylistGateway,
            ({RemotePlaylistListing answer, int fetch, String account})>{};
    int failures = 0;
    for (final RemotePlaylistGateway gateway in connected) {
      // Signed out while an earlier provider answered: don't ask for an
      // account that is gone.
      final String? account = gateway.accountKey;
      if (!gateway.isConnected ||
          account == null ||
          _clearsOf(gateway.source) != clears[gateway.source]) {
        continue;
      }
      final int fetch = ++_fetchesSent;
      try {
        fetched[gateway] = (
          answer: await gateway.fetchPlaylists(),
          fetch: fetch,
          account: account,
        );
      } on RemoteSyncException {
        // Offline or transient for this provider: keep its synced playlists and
        // move on to the others.
        failures++;
      }
    }

    // In turn from here: nothing else changes the playlists between the
    // merge reading them and the result being saved.
    return _inTurn(
      () => _mergeAnswers(fetched, clears, before, failures),
    );
  }

  /// Sends again the create of each playlist in [ids], whose earlier one
  /// failed (or never answered) and which the server does not list.
  ///
  /// Without this a playlist made while the server could not be reached
  /// stayed "Sync failed" for good: nothing retried it, and later edits
  /// skipped it for having no server id. Each goes out the way a first
  /// create does, so the refresh that follows can't import its copy as a
  /// second playlist while it is out.
  Future<void> _retryCreates(List<String> ids) async {
    for (final String id in ids) {
      final Playlist? failed = _byId(id);
      if (failed == null ||
          rust.playlistStatusStep(
                status: playlistStatusOf(failed),
                step: rust.PlStep.retryCreate,
              ) ==
              null) {
        continue;
      }
      final RemotePlaylistGateway? gateway = _gatewayFor(failed);
      if (gateway == null) continue;
      final ({PlaylistSource source, int clears, String? account}) create = (
        source: failed.source,
        clears: _clearsOf(failed.source),
        account: failed.owner,
      );
      _createsOut.add(create);
      try {
        await _pushInOrder(id, () async {
          final Playlist? pending = await _record(
            id,
            (Playlist p) => playlistStepped(p, rust.PlStep.retryCreate),
          );
          if (pending == null ||
              !rust.playlistAwaitsCreate(status: playlistStatusOf(pending))) {
            return;
          }
          await _pushCreate(pending, gateway);
        });
      } finally {
        _createsOut.remove(create);
      }
    }
  }

  /// Merges every provider's answer in [fetched] (see [_mergeRemote]) and
  /// saves the result. A save the disk refuses throws, and the refresh reports
  /// it failed, with the playlists left as they were. Called in turn.
  Future<PlaylistSyncResult> _mergeAnswers(
    Map<RemotePlaylistGateway,
            ({RemotePlaylistListing answer, int fetch, String account})>
        fetched,
    Map<PlaylistSource, int> clears,
    Map<String, Playlist> before,
    int failures,
  ) async {
    List<Playlist> next = _playlists;
    // The playlists whose create is to be sent again once this turn is over.
    final List<String> retries = <String>[];
    final List<({Playlist playlist, int fetch})> merged =
        <({Playlist playlist, int fetch})>[];
    int total = 0;
    int complete = 0;
    for (final MapEntry<RemotePlaylistGateway,
            ({RemotePlaylistListing answer, int fetch, String account})> entry
        in fetched.entries) {
      final RemotePlaylistGateway gateway = entry.key;
      // Signed out (or cleared) while the fetch was in flight: the answer is
      // that account's, which is gone. A Subsonic fetch keeps the session it
      // started with, so the gateway can still look connected; the clear count
      // is what says so.
      if (!gateway.isConnected ||
          gateway.accountKey != entry.value.account ||
          _clearsOf(gateway.source) != clears[gateway.source]) {
        continue;
      }
      final RemotePlaylistListing answer = entry.value.answer;
      total += answer.playlists.length;
      if (answer.unread.isEmpty) {
        complete++;
      } else {
        // What it read is merged, but some playlists it listed could not be
        // read: report it like a provider that could not be reached.
        failures++;
      }
      next = _mergeRemote(
        next,
        gateway.source,
        entry.value.account,
        answer,
        before,
        entry.value.fetch,
        merged,
        retries,
      );
    }

    if (!identical(next, _playlists)) await _write(next);
    if (_refreshesOut > 1) {
      // Another refresh is still out and will ask what set these.
      for (final ({Playlist playlist, int fetch}) m in merged) {
        _mergedBy[m.playlist.id] = m;
      }
    }
    // A create is a push, and a push records its outcome in turn, so it can
    // only start after this one. The refresh doesn't wait for it: it reports
    // what it fetched, and the create settles its playlist when it lands.
    if (retries.isNotEmpty) unawaited(_retryCreates(retries));
    if (complete == 0) {
      return failures > 0
          ? const PlaylistSyncResult.failed()
          : const PlaylistSyncResult.notConfigured();
    }
    return PlaylistSyncResult.synced(total);
  }

  /// Folds one provider's server playlists ([listing], the answer to request
  /// number [fetch], sent while [before] was the list) into [current], the
  /// playlists as they are now, returning the result ([current] itself when
  /// nothing changed) and adding each playlist it set from the answer to
  /// [merged].
  ///
  /// The server is the source of truth for synced playlists, but only as of
  /// the fetch. A synced playlist the user created, edited or deleted while it
  /// was in flight is newer than that answer, so it is left as the user left
  /// it: not reverted to the older server copy, not dropped because the answer
  /// predates its create, and not re-imported after a local delete. Its edit
  /// was pushed (or marked syncFailed) as usual, and the next refresh
  /// reconciles it against a server that has seen it. Local-only playlists are
  /// never touched.
  ///
  /// Only a playlist missing from the listing was deleted on the server. One
  /// the server listed but whose tracks could not be read
  /// ([RemotePlaylistListing.unread]) is not known to have changed at all, so
  /// it is kept exactly as it is, under the same id and with any unpushed
  /// edit, until a refresh can read it.
  ///
  /// A refresh that overlaps this one (a provider signed in while it was out)
  /// replaces playlists too, and that is not an edit: whichever of the two
  /// asked the server later has the newer answer, and it wins, whichever
  /// order they land in.
  ///
  /// The answer is [account]'s. Another account's synced playlists go first,
  /// the way its sign-out drops them: one bound to a server playlist is
  /// dropped, one that never reached a server stays as a device playlist.
  /// One saved before owners were recorded can't say whose it is: it is
  /// adopted from the answer like any synced playlist, and so becomes
  /// [account]'s with the server's own name and songs, or dropped when the
  /// answer doesn't list it. Nothing of it was ever pushed meanwhile.
  List<Playlist> _mergeRemote(
    List<Playlist> current,
    PlaylistSource source,
    String account,
    RemotePlaylistListing listing,
    Map<String, Playlist> before,
    int fetch,
    List<({Playlist playlist, int fetch})> merged,
    List<String> retries,
  ) {
    final List<RemotePlaylistData> remote = listing.playlists;
    // A create still out may already be on the server, and in this answer,
    // under an id nothing here has yet: imported now, it would be a second
    // copy of that playlist, bound to the same server playlist. What is new
    // on the server waits for the next refresh instead.
    final bool creating = _createsOut.any(
      (({PlaylistSource source, int clears, String? account}) c) =>
          c.source == source &&
          c.clears == _clearsOf(source) &&
          c.account == account,
    );
    // Playlists are immutable and every edit replaces the object, so what
    // happened to each one since the fetch went out is told by identity
    // here; the Rust core decides what that means for it.
    final rust.PlMergePlan plan = rust.planPlaylistMerge(
      current: <rust.PlEntry>[
        for (final Playlist p in current)
          rust.PlEntry(
            source: playlistSourceOf(p.source),
            owner: _optKey(p.owner),
            remoteId: _optKey(p.remoteId),
            pushing: _pushes.containsKey(p.id),
            mergedBy: _mergedFetchOf(p),
            edited: !identical(before[p.id], p),
            name: _key(p.name),
            tracks: _keys(p.trackIds),
            state: playlistSyncStateOf(p.syncState),
            error: p.lastSyncError != null,
          ),
      ],
      source: playlistSourceOf(source),
      account: _key(account),
      answer: <rust.PlRemote>[
        for (final RemotePlaylistData dto in remote)
          rust.PlRemote(
            remoteId: _key(dto.remoteId),
            name: _key(dto.name),
            tracks: _keys(dto.trackUris),
          ),
      ],
      unread: _keys(listing.unread),
      before: <rust.PlBefore>[
        for (final Playlist p in before.values)
          rust.PlBefore(
            source: playlistSourceOf(p.source),
            remoteId: _optKey(p.remoteId),
            owner: _optKey(p.owner),
          ),
      ],
      fetch: fetch,
      creating: creating,
      deletes: <rust.PlDelete>[
        for (final MapEntry<
            ({PlaylistSource source, String? account, String remoteId}),
            int?> d in _deletes.entries)
          if (d.key.source == source && d.key.account == account)
            rust.PlDelete(remoteId: _key(d.key.remoteId), settled: d.value),
      ],
    );
    final List<Playlist> next = <Playlist>[];
    for (int i = 0; i < current.length; i++) {
      final Playlist p = current[i];
      final rust.PlAction action = plan.actions[i];
      switch (action.kind) {
        case rust.PlActionKind.keep:
          next.add(p);
        case rust.PlActionKind.drop:
          break;
        case rust.PlActionKind.asDevice:
          next.add(_asDevicePlaylist(p));
        case rust.PlActionKind.retry:
          next.add(p);
          retries.add(p.id);
        case rust.PlActionKind.adopt:
          final Playlist adopted = action.changed
              ? _serverCopy(p, remote[action.remote], account)
              : p;
          next.add(adopted);
          merged.add((playlist: adopted, fetch: fetch));
      }
    }
    for (final int i in plan.imports) {
      final RemotePlaylistData dto = remote[i];
      final Playlist imported = Playlist(
        id: _newId(),
        name: dto.name,
        source: source,
        remoteId: dto.remoteId,
        trackIds: dto.trackUris,
        createdAt: _now(),
        updatedAt: _now(),
        syncState: PlaylistSyncState.synced,
        owner: account,
      );
      next.add(imported);
      merged.add((playlist: imported, fetch: fetch));
    }
    return plan.changed ? next : current;
  }

  /// The fetch of the other refresh whose merge left [p] as it is, or null
  /// when [p] has been replaced since (or no merge set it).
  int? _mergedFetchOf(Playlist p) {
    final ({Playlist playlist, int fetch})? last = _mergedBy[p.id];
    return last != null && identical(last.playlist, p) ? last.fetch : null;
  }

  /// [p] with the server's name and membership adopted, as [account]'s.
  /// Asked only when something differs, so [Playlist.updatedAt] moves only
  /// when something did.
  Playlist _serverCopy(
    Playlist p,
    RemotePlaylistData dto,
    String account,
  ) =>
      // A create that landed after all (its answer never came back) has no
      // id here yet: the copy found is that create, so it binds to it.
      playlistStepped(
        p,
        rust.PlStep.adopted,
        account: account,
        remoteId: dto.remoteId,
      ).copyWith(
        name: dto.name,
        trackIds: dto.trackUris,
        updatedAt: _now(),
      );

  /// [p], a synced playlist that never reached a server, as the device
  /// playlist it becomes once its account is gone: this device holds the
  /// only copy, so there is nothing to drop it in favour of.
  ///
  /// Its songs keep naming its account's: an account's songs are what
  /// the origin of a device playlist's entry records for it.
  Playlist _asDevicePlaylist(Playlist p) {
    final String? owner = p.owner;
    return playlistStepped(p, rust.PlStep.asDevice).copyWith(
      updatedAt: _now(),
      entryOrigins: owner == null
          ? const <String, String>{}
          : <String, String>{
              for (final int at in songRefsBound(_origins, p.trackIds))
                p.trackIds[at]: owner,
            },
    );
  }

  int _clearsOf(PlaylistSource source) => _clears[source] ?? 0;

  @override
  Future<void> clearRemote({PlaylistSource? source}) async {
    // Counted before anything else, so a refresh whose fetch is in flight
    // drops the signed-out account's answer instead of re-importing it.
    for (final RemotePlaylistGateway g in _gateways) {
      if (source == null || g.source == source) {
        _clears[g.source] = _clearsOf(g.source) + 1;
      }
    }
    await _ensureLoaded();
    await _inTurn(() => _clearSynced(source));
  }

  /// Drops [source]'s synced playlists (every provider's when null). Called in
  /// turn. Unlike an edit, this stands even when the disk refuses it: the
  /// account is signed out either way, and keeping its playlists would show
  /// them to whoever signs in next. The next save that lands writes it too.
  Future<void> _clearSynced(PlaylistSource? source) async {
    // A playlist that never reached the server (created while it couldn't be
    // reached) is the only copy there is, so signing out has nothing to drop
    // it in favour of. It stays, as the device playlist it now is.
    final List<Playlist> current = _playlists;
    final List<rust.PlActionKind>? actions = rust.planPlaylistClear(
      current: <rust.PlClear>[
        for (final Playlist p in current)
          rust.PlClear(
              source: playlistSourceOf(p.source), bound: p.remoteId != null),
      ],
      source: source == null ? null : playlistSourceOf(source),
    );
    if (actions == null) return;
    final List<Playlist> next = <Playlist>[
      for (int i = 0; i < current.length; i++)
        if (actions[i] == rust.PlActionKind.keep)
          current[i]
        else if (actions[i] == rust.PlActionKind.asDevice)
          _asDevicePlaylist(current[i]),
    ];
    await _write(next, keepIfRefused: true);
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
      await _inTurn(() async {
        bool changed = false;
        final List<Playlist> next = <Playlist>[];
        for (final Playlist p in _playlists) {
          if (p.source != PlaylistSource.local ||
              !p.trackIds.contains(fromUri)) {
            next.add(p);
            continue;
          }
          changed = true;
          // In place; where the playlist lists the new path already, the
          // entry that came first stays.
          final List<Uint16List>? moved = rust.playlistReplaceTrack(
            tracks: _keys(p.trackIds),
            from: _key(fromUri),
            to: _key(toUri),
          );
          next.add(p.copyWith(
            trackIds: moved == null ? p.trackIds : _texts(moved),
          ));
        }
        if (changed) await _write(next);
      });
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
    final bool anyMembers =
        _playlists.any((Playlist p) => p.trackIds.isNotEmpty);
    if (!anyMembers) {
      _migratedLegacyTrackIds = true;
      return;
    }

    List<Track> catalog = const <Track>[];
    final Future<List<Track>> Function()? oracle = _catalogForMigration;
    final bool needCatalog = oracle != null &&
        _playlists.any((Playlist p) =>
            p.source == PlaylistSource.local && p.trackIds.isNotEmpty);
    if (needCatalog) {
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
    await _inTurn(() async {
      final List<Playlist> current = _playlists;
      final List<List<Uint16List>?> migrated = rust.playlistMigrations(
        playlists: <rust.PlMigrate>[
          for (final Playlist p in current)
            rust.PlMigrate(
              tracks: _keys(p.trackIds),
              sourceScheme: _optKey(_schemeOf(p.source)),
            ),
        ],
        schemes: _keys(_remoteSchemes),
        catalogIds: <Uint16List>[for (final Track t in catalog) _key(t.id)],
        catalogUris: <Uint16List>[for (final Track t in catalog) _key(t.uri)],
      );
      bool changed = false;
      final List<Playlist> next = <Playlist>[];
      for (int i = 0; i < current.length; i++) {
        final List<Uint16List>? ids = migrated[i];
        if (ids == null) {
          next.add(current[i]);
        } else {
          changed = true;
          next.add(current[i].copyWith(trackIds: _texts(ids)));
        }
      }
      if (changed) await _write(next, keepIfRefused: true);
    });
  }

  /// The schemes of the servers' song uris: an entry under one is already
  /// a uri.
  static const List<String> _remoteSchemes = <String>[
    JellyfinTrackMapper.uriScheme,
    SubsonicTrackMapper.uriScheme,
    PlexTrackMapper.uriScheme,
  ];

  /// The scheme of a synced playlist's songs: its bare ids can only be its
  /// server's items. None for a device playlist.
  static String? _schemeOf(PlaylistSource source) => switch (source) {
        PlaylistSource.jellyfin => JellyfinTrackMapper.uriScheme,
        PlaylistSource.subsonic => SubsonicTrackMapper.uriScheme,
        PlaylistSource.local => null,
      };

  /// Pushes a freshly created playlist to its server, returning the updated
  /// playlist (with a [Playlist.remoteId] + [PlaylistSyncState.synced] on
  /// success, or [PlaylistSyncState.syncFailed] + a friendly error on failure).
  Future<Playlist> _pushCreate(
    Playlist playlist,
    RemotePlaylistGateway gateway,
  ) async {
    // Signing out while the create is out turns the playlist into a device
    // playlist (see [clearRemote]). What the create says after that is about
    // an account that is gone: neither its failure nor its server id belongs
    // on the device's copy.
    final int clears = _clearsOf(gateway.source);
    // Signed in as someone else since it was made here: not theirs to have.
    // It waits as it is; the next refresh of that account makes it a device
    // playlist (see [_mergeRemote]).
    if (gateway.accountKey != playlist.owner) return playlist;
    final String remoteId;
    try {
      remoteId = await gateway.createRemotePlaylist(
        playlist.name,
        playlist.trackIds,
      );
    } on RemoteSyncException catch (error) {
      return await _record(
            playlist.id,
            (Playlist p) => _createAnswered(p, playlist, gateway, clears,
                error: error.message),
          ) ??
          playlist;
    }
    // In turn, so a delete or a sign-out made while the server was making it
    // has settled by the time this reads the playlist.
    //
    // Another account may also have taken over meanwhile, and its refresh
    // made this a device playlist: the server id is the previous account's,
    // and only its own copy may carry it.
    final Playlist? bound = await _record(
      playlist.id,
      (Playlist p) =>
          _createAnswered(p, playlist, gateway, clears, remoteId: remoteId),
    );
    // Gone here, but only this account's server copy can be deleted through
    // the gateway now. Another account's stays there, as a sign-out leaves it.
    if (bound != null ||
        _clearsOf(gateway.source) != clears ||
        gateway.accountKey != playlist.owner) {
      return bound ?? playlist;
    }
    // Deleted here while the server was still making it. That delete had
    // no server id to send, so it goes now: left there, the playlist would
    // come back with the next refresh.
    final ({PlaylistSource source, String? account, String remoteId}) deleted =
        (source: gateway.source, account: playlist.owner, remoteId: remoteId);
    _deletes[deleted] = null;
    try {
      await gateway.deleteRemote(remoteId);
    } on RemoteSyncException catch (_) {
      // Best-effort, like every server delete (see [deletePlaylist]).
    } finally {
      _settleDelete(deleted);
    }
    return playlist;
  }

  /// [p] once the create of [sent] to [gateway] has answered: bound to
  /// [remoteId] when it landed, failed with [error] otherwise. Unchanged
  /// when the answer is about an account that is gone (someone signed out
  /// since [clears], or another account's refresh made it a device
  /// playlist).
  Playlist _createAnswered(
    Playlist p,
    Playlist sent,
    RemotePlaylistGateway gateway,
    int clears, {
    String? remoteId,
    String? error,
  }) =>
      playlistWithStatus(
        p,
        rust.playlistCreateAnswered(
          status: playlistStatusOf(p),
          sentSource: playlistSourceOf(sent.source),
          sentOwner: _optKey(sent.owner),
          signedOutSince: _clearsOf(gateway.source) != clears,
          landed: remoteId != null,
        ),
        error: error,
        remoteId: remoteId,
      );

  /// Queues a membership push for a synced playlist behind any push for it
  /// still out (see [_pushInOrder]). A local-only playlist is left alone.
  Future<void> _pushMembership(
    String playlistId, {
    required List<String> added,
    required List<String> removed,
  }) async {
    if (!(_byId(playlistId)?.isRemote ?? false)) return;
    await _pushInOrder(
      playlistId,
      () => _sendMembership(playlistId, added: added, removed: removed),
    );
  }

  /// Runs a best-effort membership change against the server for a synced
  /// playlist, flipping its sync state to synced or syncFailed accordingly. A
  /// local-only playlist (or one not yet created on the server) is left alone.
  ///
  /// [added]/[removed] are the delta; the current full ordered membership is
  /// read fresh when the push goes out and passed too, so a full-replace
  /// provider (Subsonic) has the exact list while an incremental one
  /// (Jellyfin) uses the delta.
  Future<void> _sendMembership(
    String playlistId, {
    required List<String> added,
    required List<String> removed,
  }) async {
    final Playlist? playlist = _byId(playlistId);
    if (playlist == null || !playlist.isRemote || playlist.remoteId == null) {
      return;
    }
    final RemotePlaylistGateway? gateway = _gatewayFor(playlist);
    if (gateway == null) return;
    try {
      await gateway.syncMembership(
        playlist.remoteId!,
        orderedTrackUris: playlist.trackIds,
        added: added,
        removed: removed,
      );
      await _record(playlistId, _confirmedPush);
    } on RemoteSyncException catch (error) {
      await _record(
        playlistId,
        (Playlist p) =>
            playlistStepped(p, rust.PlStep.pushFailed, error: error.message),
      );
    }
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
    final Future<void>? earlier = _pushes[playlistId];
    final Future<T> push = earlier == null
        ? send()
        // Only when it ends matters here. Whoever made the earlier edit gets
        // its result, an error included, from their own future.
        : earlier.then((_) {}, onError: (Object _) {}).then((_) => send());
    _pushes[playlistId] = push;
    return push.whenComplete(() {
      if (identical(_pushes[playlistId], push)) _pushes.remove(playlistId);
    });
  }

  /// [p] once a rename or membership push for it has landed: synced, unless
  /// an earlier push for it failed. A push carries only its own change (a
  /// Jellyfin edit sends just what it added or removed, and a Subsonic song
  /// list goes without the name), so it landing says nothing about the one
  /// that didn't. That one stays marked until a refresh reconciles the
  /// playlist with the server, rather than the marker quietly going away and
  /// the next refresh dropping the edit with no sign it never got there.
  ///
  /// Always a new object, though, even when nothing on it changes: a refresh
  /// that read the server before this push landed tells that its answer is
  /// older only by identity (see [_mergeRemote]), and by then the push has
  /// left [_pushes]. Handing back [p] itself let that answer undo the edit.
  static Playlist _confirmedPush(Playlist p) =>
      playlistStepped(p, rust.PlStep.pushLanded);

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

  /// Saves [next] and only then makes it the playlists and emits it. Called in
  /// turn (see [_inTurn]).
  ///
  /// A save the disk refuses throws with memory, the stream and the disk all
  /// as they were: the edit is not half there, where the next save that works
  /// would write it after all. With [keepIfRefused], for what stands
  /// whatever the disk says, [next] is made current anyway before it throws.
  Future<void> _write(List<Playlist> next, {bool keepIfRefused = false}) async {
    try {
      await _store.save(next);
    } catch (error) {
      if (error is LocalStoreWriteException) {
        StabilityDiagnostics.localStoreWriteFailure(error.area.name);
      }
      if (keepIfRefused) _commit(next);
      rethrow;
    }
    _commit(next);
  }

  void _commit(List<Playlist> next) {
    _playlists = next;
    _emit();
  }

  /// Applies [transform], in turn, to the playlist with [id] as it is by then,
  /// and saves the result: a change the listener made. Returns the playlist
  /// it left (unchanged, with nothing saved, when [transform] hands it back as
  /// is), or null when there is no such playlist. A refused save throws,
  /// having changed nothing.
  Future<Playlist?> _edit(String id, Playlist Function(Playlist) transform) =>
      _inTurn(() => _replace(id, transform));

  /// [_edit] for what a server answered (a create's id, a push landing or
  /// failing): true whether or not the disk takes it, so it is kept when the
  /// save is refused, and the next save that lands writes it. Never throws:
  /// the listener's own change was saved already.
  Future<Playlist?> _record(
    String id,
    Playlist Function(Playlist) transform,
  ) async {
    try {
      return await _inTurn(() => _replace(id, transform, keepIfRefused: true));
    } catch (_) {
      return _byId(id);
    }
  }

  Future<Playlist?> _replace(
    String id,
    Playlist Function(Playlist) transform, {
    bool keepIfRefused = false,
  }) async {
    final Playlist? current = _byId(id);
    if (current == null) return null;
    final Playlist next = transform(current);
    if (identical(next, current)) return current;
    await _write(
      <Playlist>[
        for (final Playlist p in _playlists) identical(p, current) ? next : p,
      ],
      keepIfRefused: keepIfRefused,
    );
    return next;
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
