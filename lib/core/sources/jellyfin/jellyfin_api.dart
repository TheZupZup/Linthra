/// Wire models for the Jellyfin REST API.
///
/// These mirror the JSON shapes the server returns and live behind
/// [JellyfinClient]; nothing outside the Jellyfin source should touch them.
/// Mapping them to Linthra's [Track]/[Album]/[Artist] is the
/// `JellyfinTrackMapper`'s job, keeping HTTP parsing and domain mapping
/// separate.
library;

import '../media_content_type.dart';
import 'jellyfin_server_capabilities.dart';

/// Which kind of music item to list. Maps to a Jellyfin item type / endpoint
/// inside the client, so the source can ask for "tracks" without knowing the
/// query string.
enum JellyfinItemKind { audio, album, artist }

/// A playback lifecycle event reported to Jellyfin's play-session endpoints.
///
/// The client maps each value to the right endpoint and body: [started] posts
/// to `/Sessions/Playing`, [stopped] to `/Sessions/Playing/Stopped`, and the
/// middle three to `/Sessions/Playing/Progress` (with `IsPaused` telling the
/// server whether the player is paused). The reporter only ever picks an
/// event; how Jellyfin spells it on the wire stays inside the client.
enum JellyfinPlaybackEvent { started, progress, paused, resumed, stopped }

/// What a tiny pre-flight request to a minted stream URL observed.
///
/// The playback source probes the stream URL before handing it to the audio
/// engine so a Cloudflare page, an expired token, or a non-audio response
/// becomes a precise, friendly error instead of an opaque engine failure. Only
/// the (non-secret) HTTP status and content type are carried - never the URL or
/// the token woven into it. The classification getters keep the "is this
/// playable audio?" rules in one pure, testable place.
class JellyfinStreamProbe {
  const JellyfinStreamProbe({
    required this.statusCode,
    this.contentType,
    this.totalBytes,
  });

  /// How large the whole stream is, when the server says.
  final int? totalBytes;

  /// The HTTP status the probe saw (after following any redirects).
  final int statusCode;

  /// The response's `Content-Type`, when present (parameters like `; charset`
  /// are ignored by the classifiers below).
  final String? contentType;

  /// A 2xx response (covers `206 Partial Content` from the ranged probe).
  bool get isSuccess => statusCode >= 200 && statusCode < 300;

  /// The server answered with an HTML page - a Cloudflare challenge/block, a
  /// login page, or a reverse-proxy error page - where audio was expected.
  bool get isHtml {
    final String? type = _mimeType;
    return type != null && type.startsWith('text/html');
  }

  /// The body looks like something the audio engine can open: anything that
  /// isn't plainly a document ([MediaContentType.isDocument]), a missing type
  /// included. Servers label media inconsistently: a Go server with no system
  /// mime table sniffs an Ogg or Opus file as `application/ogg`, and object
  /// storage gives `binary/octet-stream`. The engine sniffs the container
  /// itself, so only a document (an error envelope, a login page) is refused.
  /// It is the same rule downloads and the cast relay apply, so a track the
  /// app will download is never one it refuses to stream.
  bool get isAudio => !MediaContentType.isDocument(contentType);

  /// The bare MIME type, lower-cased and without parameters.
  String? get _mimeType {
    final String? raw = contentType;
    if (raw == null) return null;
    final String type = raw.split(';').first.trim().toLowerCase();
    return type.isEmpty ? null : type;
  }
}

/// Public server info from `GET /System/Info/Public` - enough to confirm the
/// address is a Jellyfin server, to show the user which one they reached, and to
/// record the server's version/product for compatibility and diagnostics.
///
/// The extra fields ([productName], [operatingSystem]) are optional because
/// Jellyfin only includes them on some versions; they're used for display and
/// the diagnostics report, never to branch request behavior.
class JellyfinServerInfo {
  const JellyfinServerInfo({
    required this.serverName,
    required this.version,
    this.id,
    this.productName,
    this.operatingSystem,
  });

  final String serverName;
  final String version;
  final String? id;

  /// The server's product name (e.g. `Jellyfin Server`), when reported.
  final String? productName;

  /// The host OS the server reports, when present (often absent in the public
  /// info on locked-down servers).
  final String? operatingSystem;

  /// The reported [version] parsed into a comparable value, or `null` when it
  /// has no recognizable `major.minor`.
  JellyfinServerVersion? get parsedVersion =>
      JellyfinServerVersion.tryParse(version);

  /// How well Linthra expects to work with this server's version. Diagnostic
  /// only - see [jellyfinServerSupportFor].
  JellyfinServerSupport get support => jellyfinServerSupportFor(version);
}

/// Result of `POST /Users/AuthenticateByName`.
///
/// Carries the secret [accessToken]; [toString] redacts it so the result can't
/// leak the token through logs.
class JellyfinAuthResult {
  const JellyfinAuthResult({
    required this.accessToken,
    required this.userId,
    this.userName,
    this.serverId,
  });

  final String accessToken;
  final String userId;
  final String? userName;
  final String? serverId;

  @override
  String toString() => 'JellyfinAuthResult(userId: $userId, '
      'userName: $userName, serverId: $serverId, accessToken: <redacted>)';
}

/// A single library item (track, album, or artist) from `/Items` or `/Artists`.
///
/// Only the fields Linthra maps today are kept; the rest of the (large)
/// Jellyfin item payload is ignored.
class JellyfinItemDto {
  const JellyfinItemDto({
    required this.id,
    required this.name,
    this.album,
    this.albumId,
    this.albumArtist,
    this.artists = const <String>[],
    this.runTimeTicks,
    this.indexNumber,
    this.productionYear,
    this.dateCreated,
    this.childCount,
    this.hasPrimaryImage = false,
    this.primaryImageTag,
    this.normalizationGainDb,
  });

  final String id;
  final String name;
  final String? album;
  final String? albumId;
  final String? albumArtist;
  final List<String> artists;

  /// Duration in Jellyfin "ticks" (100-nanosecond units), when present.
  final int? runTimeTicks;
  final int? indexNumber;
  final int? productionYear;

  /// The date when this item is added to jellyfin.
  final DateTime? dateCreated;

  final int? childCount;

  /// Whether the server has primary cover art for this item, so the mapper only
  /// builds an artwork URL when there's actually an image to fetch.
  final bool hasPrimaryImage;

  /// The primary image's tag, which changes when the image does. Part of the
  /// cover URL, so a replaced cover is fetched again rather than served from
  /// the artwork cache for good.
  final String? primaryImageTag;

  /// The gain that brings this item to the reference loudness, in dB: its
  /// ReplayGain tag, or what the server measured when it scans loudness.
  final double? normalizationGainDb;
}

/// The outcome of listing one [JellyfinItemKind] from the server: the items
/// that parsed cleanly, plus how many wire entries were **skipped** because
/// they were too malformed to use (missing id/name, or not an object).
///
/// Carrying [skippedCount] alongside the items lets a sync stay tolerant -
/// drop the bad entries rather than fail - while still telling the user, calmly,
/// that "some items could not be synced". It is a plain count, never the raw
/// entries, so nothing sensitive rides along.
class JellyfinItemListing {
  const JellyfinItemListing({
    required this.items,
    this.skippedCount = 0,
    this.capped = false,
    this.moved = false,
  });

  /// An empty listing (nothing fetched, nothing skipped) - the "valid but empty
  /// library" outcome a missing `Items` array maps to.
  static const JellyfinItemListing empty =
      JellyfinItemListing(items: <JellyfinItemDto>[]);

  /// The items that parsed into a usable DTO, in server order.
  final List<JellyfinItemDto> items;

  /// How many wire entries were dropped as unparseable across every page.
  final int skippedCount;

  /// The listing stopped at the page cap: there may be more.
  final bool capped;

  /// Items moved about in the server's list meanwhile, so some may never have
  /// come.
  final bool moved;
}

/// A playlist item from `GET /Users/<userId>/Items?IncludeItemTypes=Playlist`.
///
/// Only the fields Linthra mirrors are kept: the server playlist [id] (used as
/// the local playlist's `remoteId`) and its [name]. No token or URL is carried.
class JellyfinPlaylistDto {
  const JellyfinPlaylistDto({required this.id, required this.name});

  final String id;
  final String name;
}

/// One entry inside a Jellyfin playlist, from `GET /Playlists/<id>/Items`.
///
/// Carries both the underlying media [itemId] (what Linthra stores as a track
/// reference) and the playlist-scoped [playlistItemId] (the *entry* id Jellyfin
/// requires to remove that entry - distinct from the media id). The entry id is
/// optional because some server versions omit it; removal falls back to a
/// no-entry-id outcome the caller can treat as "couldn't remove on server".
class JellyfinPlaylistEntry {
  const JellyfinPlaylistEntry({required this.itemId, this.playlistItemId});

  final String itemId;
  final String? playlistItemId;
}
