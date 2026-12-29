import 'dart:async';

import 'package:linthra/core/models/jellyfin_session.dart';
import 'package:linthra/core/models/lyrics.dart';
import 'package:linthra/core/services/sync_traffic.dart';
import 'package:linthra/core/sources/jellyfin/jellyfin_api.dart';
import 'package:linthra/core/sources/jellyfin/jellyfin_client.dart';
import 'package:linthra/core/sources/jellyfin/jellyfin_exception.dart';
import 'package:linthra/core/sources/library_reading.dart';

/// A configurable [JellyfinClient] that returns canned responses (or throws)
/// and records what it was asked, so the source/authenticator can be tested
/// without a real server or HTTP.
class FakeJellyfinClient implements JellyfinClient {
  FakeJellyfinClient({
    this.serverInfo,
    this.authResult,
    this.itemsByKind = const <JellyfinItemKind, List<JellyfinItemDto>>{},
    this.serverInfoError,
    this.authError,
    this.itemsError,
    this.verifyError,
    this.streamProbe,
    this.probeError,
  });

  /// What [libraryMark] says. Null as from a server whose clock isn't known.
  LibraryMark? mark;

  /// The songs a listing of the changes gives.
  List<JellyfinItemDto> changedItems = const <JellyfinItemDto>[];

  /// How many items [fetchItems] hands over at once.
  int batchItems = 100;

  /// Where each listing went on from, and since when it asked for changes.
  final List<(int, String?)> listings = <(int, String?)>[];

  JellyfinServerInfo? serverInfo;
  JellyfinAuthResult? authResult;
  Map<JellyfinItemKind, List<JellyfinItemDto>> itemsByKind;
  JellyfinException? serverInfoError;
  JellyfinException? authError;
  JellyfinException? itemsError;
  JellyfinException? verifyError;

  /// How many entries [fetchItems] reports as skipped per kind, so a sync test
  /// can exercise the "synced with skipped items" outcome without a real
  /// malformed payload.
  Map<JellyfinItemKind, int> skippedByKind = const <JellyfinItemKind, int>{};

  /// A failure [fetchItems] throws for one specific kind only (takes precedence
  /// over [itemsError]), so a test can fail e.g. the albums read while the
  /// tracks read succeeds - proving the best-effort secondary fetches don't sink
  /// a good track sync.
  Map<JellyfinItemKind, JellyfinException> errorByKind =
      const <JellyfinItemKind, JellyfinException>{};

  /// When set, every [fetchItems] call awaits this before returning, so a test
  /// can hold a sync "in flight" and prove a second concurrent sync is bounced
  /// by the controller's guard rather than running in parallel.
  Completer<void>? itemsGate;

  /// Canned result for [probeStream]; defaults to a healthy `audio/mpeg` 200 so
  /// tests that only care about the minted URL don't have to set it.
  JellyfinStreamProbe? streamProbe;

  /// A transport failure for [probeStream] to throw instead of returning.
  JellyfinException? probeError;

  // Recorded inputs.
  String? lastBaseUrl;
  String? lastUsername;
  String? lastPassword;
  String? lastDeviceId;
  final List<JellyfinItemKind> requestedKinds = <JellyfinItemKind>[];
  int verifyCount = 0;

  /// The last URL [probeStream] was asked about, so a test can prove the probe
  /// ran against the minted stream URL.
  Uri? lastProbedUrl;

  /// Canned lyrics for [fetchLyrics]; `null` models "no lyrics" (a 404).
  Lyrics? lyrics;
  JellyfinException? lyricsError;
  String? lastLyricsItemId;

  /// When set, every [reportPlayback] call throws it (after being recorded),
  /// so reporters can prove failures are swallowed. Set [playbackReportError]
  /// for a typed failure or [playbackReportUnexpectedError] for an untyped one.
  JellyfinException? playbackReportError;
  Object? playbackReportUnexpectedError;

  /// Every playback report received, in order, so tests can assert the exact
  /// event/position sequence a playback scenario produced.
  final List<
      ({
        String itemId,
        JellyfinPlaybackEvent event,
        Duration position,
      })> playbackReports = <({
    String itemId,
    JellyfinPlaybackEvent event,
    Duration position,
  })>[];

  /// The session the last [reportPlayback] call carried, so a test can prove
  /// the live (current) session was used.
  JellyfinSession? lastReportSession;

  /// Canned favourite ids for [fetchFavoriteIds] (also updated by [setFavorite]
  /// so a round-trip reads back consistently).
  Set<String> favoriteIds = <String>{};
  JellyfinException? favoritesError;

  /// Recorded favourite toggles in order, as (itemId, favorite) pairs.
  final List<({String itemId, bool favorite})> favoriteCalls =
      <({String itemId, bool favorite})>[];

  // --- Playlists ---------------------------------------------------------

  /// Canned playlists for [fetchPlaylists] (id + name).
  List<JellyfinPlaylistDto> playlists = <JellyfinPlaylistDto>[];

  /// Canned entries per playlist id for [fetchPlaylistEntries], also updated by
  /// the create/add/remove calls so a round-trip reads back consistently.
  final Map<String, List<JellyfinPlaylistEntry>> playlistEntries =
      <String, List<JellyfinPlaylistEntry>>{};

  /// A single error every playlist call throws, for the error-mapping tests.
  JellyfinException? playlistError;

  /// Errors [fetchPlaylistEntries] throws for one playlist id only (a timeout
  /// or a 5xx on that read), while the listing and the other playlists answer.
  final Map<String, JellyfinException> playlistEntriesErrors =
      <String, JellyfinException>{};

  /// The id [createPlaylist] returns (and keys new entries under).
  String createdPlaylistId = 'remote-playlist-1';

  // Recorded calls, in order.
  final List<({String name, List<String> itemIds})> createPlaylistCalls =
      <({String name, List<String> itemIds})>[];
  final List<({String playlistId, List<String> itemIds})> addItemCalls =
      <({String playlistId, List<String> itemIds})>[];
  final List<({String playlistId, List<String> itemIds})> removeItemCalls =
      <({String playlistId, List<String> itemIds})>[];
  final List<String> deletedPlaylistIds = <String>[];

  @override
  Future<List<JellyfinPlaylistDto>> fetchPlaylists(
    JellyfinSession session,
  ) async {
    final JellyfinException? error = playlistError;
    if (error != null) throw error;
    return playlists;
  }

  @override
  Future<List<JellyfinPlaylistEntry>> fetchPlaylistEntries(
    JellyfinSession session,
    String playlistId,
  ) async {
    final JellyfinException? error =
        playlistError ?? playlistEntriesErrors[playlistId];
    if (error != null) throw error;
    return playlistEntries[playlistId] ?? const <JellyfinPlaylistEntry>[];
  }

  @override
  Future<String> createPlaylist(
    JellyfinSession session, {
    required String name,
    List<String> itemIds = const <String>[],
  }) async {
    final JellyfinException? error = playlistError;
    if (error != null) throw error;
    createPlaylistCalls.add((name: name, itemIds: itemIds));
    final String id = createdPlaylistId;
    playlistEntries[id] = <JellyfinPlaylistEntry>[
      for (final String itemId in itemIds)
        JellyfinPlaylistEntry(itemId: itemId, playlistItemId: 'entry-$itemId'),
    ];
    playlists = <JellyfinPlaylistDto>[
      ...playlists,
      JellyfinPlaylistDto(id: id, name: name),
    ];
    return id;
  }

  @override
  Future<void> addItemsToPlaylist(
    JellyfinSession session,
    String playlistId,
    List<String> itemIds,
  ) async {
    final JellyfinException? error = playlistError;
    if (error != null) throw error;
    addItemCalls.add((playlistId: playlistId, itemIds: itemIds));
    final List<JellyfinPlaylistEntry> entries =
        playlistEntries[playlistId] ?? <JellyfinPlaylistEntry>[];
    playlistEntries[playlistId] = <JellyfinPlaylistEntry>[
      ...entries,
      for (final String itemId in itemIds)
        JellyfinPlaylistEntry(itemId: itemId, playlistItemId: 'entry-$itemId'),
    ];
  }

  @override
  Future<void> removeItemsFromPlaylist(
    JellyfinSession session,
    String playlistId,
    List<String> itemIds,
  ) async {
    final JellyfinException? error = playlistError;
    if (error != null) throw error;
    removeItemCalls.add((playlistId: playlistId, itemIds: itemIds));
    final List<JellyfinPlaylistEntry> entries =
        playlistEntries[playlistId] ?? const <JellyfinPlaylistEntry>[];
    final Set<String> targets = itemIds.toSet();
    playlistEntries[playlistId] = <JellyfinPlaylistEntry>[
      for (final JellyfinPlaylistEntry entry in entries)
        if (!targets.contains(entry.itemId)) entry,
    ];
  }

  @override
  Future<void> deletePlaylist(
    JellyfinSession session,
    String playlistId,
  ) async {
    final JellyfinException? error = playlistError;
    if (error != null) throw error;
    deletedPlaylistIds.add(playlistId);
    playlistEntries.remove(playlistId);
    playlists = <JellyfinPlaylistDto>[
      for (final JellyfinPlaylistDto p in playlists)
        if (p.id != playlistId) p,
    ];
  }

  @override
  Future<JellyfinServerInfo> fetchServerInfo(String baseUrl) async {
    lastBaseUrl = baseUrl;
    final JellyfinException? error = serverInfoError;
    if (error != null) {
      throw error;
    }
    return serverInfo ??
        const JellyfinServerInfo(serverName: 'Test Server', version: '10.9.0');
  }

  @override
  Future<JellyfinAuthResult> authenticateByName({
    required String baseUrl,
    required String username,
    required String password,
    required String deviceId,
  }) async {
    lastBaseUrl = baseUrl;
    lastUsername = username;
    lastPassword = password;
    lastDeviceId = deviceId;
    final JellyfinException? error = authError;
    if (error != null) {
      throw error;
    }
    return authResult ??
        JellyfinAuthResult(
          accessToken: 'fake-token',
          userId: 'user-1',
          userName: username,
          serverId: 'server-1',
        );
  }

  @override
  Future<JellyfinItemListing> fetchItems(
    JellyfinSession session, {
    required JellyfinItemKind kind,
    SyncTraffic? traffic,
    int from = 0,
    String? changedSince,
    JellyfinItemBatch? onBatch,
  }) async {
    requestedKinds.add(kind);
    listings.add((from, changedSince));
    final Completer<void>? gate = itemsGate;
    if (gate != null) await gate.future;
    final JellyfinException? error = errorByKind[kind] ?? itemsError;
    if (error != null) {
      throw error;
    }
    List<JellyfinItemDto> items = changedSince == null
        ? (itemsByKind[kind] ?? const <JellyfinItemDto>[]).skip(from).toList()
        : changedItems;
    if (onBatch != null) {
      int position = from;
      while (items.isNotEmpty) {
        final List<JellyfinItemDto> batch = items.take(batchItems).toList();
        items = items.skip(batchItems).toList();
        position += batch.length;
        if (!await onBatch(batch, position)) throw const SyncCalledOff();
      }
    }
    return JellyfinItemListing(
      items: items,
      skippedCount: skippedByKind[kind] ?? 0,
    );
  }

  @override
  Future<LibraryMark?> libraryMark(
    JellyfinSession session, {
    String? since,
    SyncTraffic? traffic,
  }) async =>
      mark;

  @override
  Future<void> verifySession(JellyfinSession session) async {
    verifyCount++;
    final JellyfinException? error = verifyError;
    if (error != null) {
      throw error;
    }
  }

  @override
  Future<JellyfinStreamProbe> probeStream(Uri url) async {
    lastProbedUrl = url;
    final JellyfinException? error = probeError;
    if (error != null) {
      throw error;
    }
    return streamProbe ??
        const JellyfinStreamProbe(statusCode: 200, contentType: 'audio/mpeg');
  }

  /// What a timed read of a song brings in, in milliseconds and bytes.
  Map<int, int> measureBytes = const <int, int>{};

  @override
  Future<JellyfinStreamProbe> measureStream(
    Uri url,
    void Function(int atMs, int bytes) onProgress,
  ) {
    measureBytes.forEach(onProgress);
    return probeStream(url);
  }

  /// The play session [openConversion] answers; null refuses.
  String? conversion = 'play-1';
  JellyfinException? conversionError;
  final List<int> conversionsAsked = <int>[];

  @override
  Future<String?> openConversion(
    JellyfinSession session,
    String itemId, {
    required int maxKbps,
  }) async {
    conversionsAsked.add(maxKbps);
    final JellyfinException? error = conversionError;
    if (error != null) throw error;
    return conversion;
  }

  @override
  Future<Lyrics?> fetchLyrics(JellyfinSession session, String itemId) async {
    lastLyricsItemId = itemId;
    final JellyfinException? error = lyricsError;
    if (error != null) {
      throw error;
    }
    return lyrics;
  }

  @override
  Future<void> reportPlayback(
    JellyfinSession session, {
    required String itemId,
    required JellyfinPlaybackEvent event,
    required Duration position,
  }) async {
    lastReportSession = session;
    playbackReports.add((itemId: itemId, event: event, position: position));
    final JellyfinException? error = playbackReportError;
    if (error != null) throw error;
    final Object? unexpected = playbackReportUnexpectedError;
    if (unexpected != null) throw unexpected;
  }

  /// How many times [registerRemoteControlCapabilities] was called, and the
  /// last session it carried, so the receiver wiring can prove it registered.
  int capabilitiesRegistered = 0;
  JellyfinSession? lastCapabilitiesSession;

  /// When set, [registerRemoteControlCapabilities] throws it (after recording),
  /// so the receiver can prove registration failures are swallowed.
  JellyfinException? capabilitiesError;

  @override
  Future<void> registerRemoteControlCapabilities(
    JellyfinSession session,
  ) async {
    capabilitiesRegistered++;
    lastCapabilitiesSession = session;
    final JellyfinException? error = capabilitiesError;
    if (error != null) throw error;
  }

  @override
  Future<Set<String>> fetchFavoriteIds(JellyfinSession session) async {
    final JellyfinException? error = favoritesError;
    if (error != null) {
      throw error;
    }
    return favoriteIds;
  }

  @override
  Future<void> setFavorite(
    JellyfinSession session,
    String itemId, {
    required bool favorite,
  }) async {
    final JellyfinException? error = favoritesError;
    if (error != null) {
      throw error;
    }
    favoriteCalls.add((itemId: itemId, favorite: favorite));
    if (favorite) {
      favoriteIds = <String>{...favoriteIds, itemId};
    } else {
      favoriteIds = <String>{...favoriteIds}..remove(itemId);
    }
  }
}
