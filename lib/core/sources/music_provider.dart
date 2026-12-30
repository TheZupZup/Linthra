import 'package:flutter/foundation.dart';

import 'audio_cd/audio_cd_track_mapper.dart';
import 'jellyfin/jellyfin_track_mapper.dart';
import 'plex/plex_track_mapper.dart';
import 'subsonic/subsonic_track_mapper.dart';
import 'webdav/webdav_track_mapper.dart';

/// What a music provider can do, so the UI can show only the actions a given
/// source actually supports rather than offering ones that would silently fail.
///
/// This is the capability model the roadmap calls for: each provider declares
/// its abilities once, here, and features read them (e.g. a cast affordance is
/// only meaningful when [canCast]). Keeping it a plain value makes the matrix
/// trivial to unit-test and a single source of truth as providers are added.
@immutable
class MusicProviderCapabilities {
  const MusicProviderCapabilities({
    required this.canStream,
    required this.canCache,
    required this.canFavoriteTracks,
    required this.canReadFavoriteState,
    required this.canSyncFavorites,
    required this.canLyrics,
    required this.canCast,
    required this.canRemoveFromLibrary,
    required this.canRemoveOfflineCopy,
    required this.canDeleteLocalFile,
    required this.canDeleteRemoteItem,
    required this.canListPlaylists,
    required this.canCreatePlaylist,
    required this.canEditPlaylist,
    required this.canDeletePlaylist,
    required this.canSyncPlaylists,
  });

  /// Tracks can be played by resolving a stream URL at play time.
  final bool canStream;

  /// Tracks can be downloaded for offline use safely (a token-free cache file).
  final bool canCache;

  /// A track's favourite/like state can be toggled for this provider (the heart
  /// button is meaningful). For a remote provider that also implies pushing the
  /// change to the server when [canSyncFavorites] is true.
  final bool canFavoriteTracks;

  /// This provider exposes a readable favourite/like state for its tracks, so
  /// Linthra can show the right heart state. True for on-device tracks (stored
  /// locally) and for servers that report a per-user favourite flag.
  final bool canReadFavoriteState;

  /// Favourites are mirrored with this provider's server (two-way): liking a
  /// track here pushes to the server, and a server-side change is adopted on the
  /// next sync. False for the on-device source, whose favourites stay local.
  final bool canSyncFavorites;

  /// Lyrics can be fetched for this provider's tracks.
  final bool canLyrics;

  /// A track's playback URL is network-reachable, so it can be handed to a Cast
  /// receiver. False for on-device files a receiver can't reach.
  final bool canCast;

  /// The track can be removed from Linthra's local catalog/index - a safe,
  /// reversible action that never deletes the underlying file or server item.
  /// True for every provider.
  final bool canRemoveFromLibrary;

  /// The provider's tracks can have an app-managed offline copy that Linthra may
  /// safely delete (the same managed cache the download repository owns).
  /// Whether a *specific* track actually has a copy to remove is a per-track
  /// download-status check on top of this static capability.
  final bool canRemoveOfflineCopy;

  /// Linthra can delete the underlying file from the device for this provider's
  /// tracks. Only meaningful for on-device files and only when platform
  /// permissions allow it safely; left `false` until that path is robust.
  final bool canDeleteLocalFile;

  /// Linthra can delete the underlying item from the provider's server/library.
  /// Strongly destructive (affects every device), so it is only enabled when it
  /// can be done safely with explicit confirmation; left `false` otherwise.
  final bool canDeleteRemoteItem;

  /// This provider can enumerate its own (server-side) playlists, so Linthra can
  /// import and list them. True for Jellyfin; false for the on-device source and
  /// providers whose playlist listing isn't wired up yet.
  final bool canListPlaylists;

  /// A playlist of this provider's kind can be created from Linthra.
  final bool canCreatePlaylist;

  /// A playlist of this provider's kind can be edited (rename, add/remove/reorder
  /// tracks) from Linthra.
  final bool canEditPlaylist;

  /// A playlist of this provider's kind can be deleted from Linthra.
  final bool canDeletePlaylist;

  /// Playlists can be synced with this provider's server (two-way where the API
  /// supports it).
  final bool canSyncPlaylists;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is MusicProviderCapabilities &&
          other.canStream == canStream &&
          other.canCache == canCache &&
          other.canFavoriteTracks == canFavoriteTracks &&
          other.canReadFavoriteState == canReadFavoriteState &&
          other.canSyncFavorites == canSyncFavorites &&
          other.canLyrics == canLyrics &&
          other.canCast == canCast &&
          other.canRemoveFromLibrary == canRemoveFromLibrary &&
          other.canRemoveOfflineCopy == canRemoveOfflineCopy &&
          other.canDeleteLocalFile == canDeleteLocalFile &&
          other.canDeleteRemoteItem == canDeleteRemoteItem &&
          other.canListPlaylists == canListPlaylists &&
          other.canCreatePlaylist == canCreatePlaylist &&
          other.canEditPlaylist == canEditPlaylist &&
          other.canDeletePlaylist == canDeletePlaylist &&
          other.canSyncPlaylists == canSyncPlaylists);

  @override
  int get hashCode => Object.hash(
        canStream,
        canCache,
        canFavoriteTracks,
        canReadFavoriteState,
        canSyncFavorites,
        canLyrics,
        canCast,
        canRemoveFromLibrary,
        canRemoveOfflineCopy,
        canDeleteLocalFile,
        canDeleteRemoteItem,
        canListPlaylists,
        canCreatePlaylist,
        canEditPlaylist,
        canDeletePlaylist,
        canSyncPlaylists,
      );
}

/// The identity + capabilities of one music provider (local files, Jellyfin,
/// Subsonic/Navidrome, Plex, WebDAV). The [serverUrlLabel] is the field label a
/// settings section shows for the server address, or null for the on-device
/// source which has no server.
@immutable
class MusicProvider {
  const MusicProvider({
    required this.sourceId,
    required this.displayName,
    required this.serverUrlLabel,
    required this.capabilities,
  });

  final String sourceId;
  final String displayName;
  final String? serverUrlLabel;
  final MusicProviderCapabilities capabilities;
}

/// The registry of known providers and the lookup from a [Track.uri] to the
/// provider that owns it. The lookup keys off the same `scheme:` prefixes the
/// resolvers use, so capabilities and routing can never disagree.
abstract final class MusicProviders {
  static const MusicProvider local = MusicProvider(
    sourceId: 'local',
    displayName: 'Local music',
    serverUrlLabel: null,
    capabilities: MusicProviderCapabilities(
      canStream: true,
      canCache: false,
      // On-device favourites are toggled and read locally; there is no server to
      // sync them to.
      canFavoriteTracks: true,
      canReadFavoriteState: true,
      canSyncFavorites: false,
      // Sidecar `.lrc`/`.txt` lyrics next to the audio file (see
      // LocalLyricsProvider); this flag lagged behind when they shipped.
      canLyrics: true,
      canCast: false,
      canRemoveFromLibrary: true,
      // On-device tracks are already local - there is no separate app-managed
      // copy to remove.
      canRemoveOfflineCopy: false,
      // Deleting the real on-device file is not wired up safely yet.
      canDeleteLocalFile: false,
      canDeleteRemoteItem: false,
      // No server playlists to enumerate; local playlists are created here.
      canListPlaylists: false,
      canCreatePlaylist: true,
      canEditPlaylist: true,
      canDeletePlaylist: true,
      canSyncPlaylists: false,
    ),
  );

  static const MusicProvider jellyfin = MusicProvider(
    sourceId: 'jellyfin',
    displayName: 'Jellyfin',
    serverUrlLabel: 'Server URL',
    capabilities: MusicProviderCapabilities(
      canStream: true,
      canCache: true,
      // Jellyfin tracks favourite/read/sync against the server's per-user state,
      // so the heart follows the user across clients.
      canFavoriteTracks: true,
      canReadFavoriteState: true,
      canSyncFavorites: true,
      canLyrics: true,
      canCast: true,
      canRemoveFromLibrary: true,
      canRemoveOfflineCopy: true,
      canDeleteLocalFile: false,
      // Server-side delete (removing the item from Jellyfin for every device)
      // is intentionally not enabled in this release; see
      // docs/features/playlists-and-delete.md.
      canDeleteRemoteItem: false,
      canListPlaylists: true,
      canCreatePlaylist: true,
      canEditPlaylist: true,
      canDeletePlaylist: true,
      canSyncPlaylists: true,
    ),
  );

  /// Subsonic/Navidrome. Streaming, offline caching, casting, lyrics,
  /// favourites (star/unstar/getStarred2), and playlist sync (getPlaylists /
  /// createPlaylist / updatePlaylist / deletePlaylist) are all implemented.
  static const MusicProvider subsonic = MusicProvider(
    sourceId: 'subsonic',
    displayName: 'Navidrome / Subsonic',
    serverUrlLabel: 'Server URL',
    capabilities: MusicProviderCapabilities(
      canStream: true,
      canCache: true,
      // Subsonic favourites map to star/unstar, read from getStarred2, and
      // mirror two-way with the server - so the heart follows the user across
      // clients, exactly like Jellyfin.
      canFavoriteTracks: true,
      canReadFavoriteState: true,
      canSyncFavorites: true,
      // Lyrics via the OpenSubsonic getLyricsBySongId extension (Navidrome),
      // with a legacy getLyrics fallback.
      canLyrics: true,
      canCast: true,
      canRemoveFromLibrary: true,
      canRemoveOfflineCopy: true,
      canDeleteLocalFile: false,
      canDeleteRemoteItem: false,
      // Subsonic/Navidrome playlists are imported, created, edited, and (behind
      // an explicit confirmation) deleted on the server via the Subsonic
      // playlist API; its tracks can also be added to local Linthra playlists.
      canListPlaylists: true,
      canCreatePlaylist: true,
      canEditPlaylist: true,
      canDeletePlaylist: true,
      canSyncPlaylists: true,
    ),
  );

  /// Plex (see docs/servers/plex.md).
  /// `plex:<ratingKey>` URIs are recognized end to end, and the Settings card
  /// lets the user connect with their Plex account (or a manual server URL +
  /// token) and pick which music libraries to include.
  ///
  /// Stream, lyrics, and offline caching are implemented; favorites, playlists,
  /// and cast stay declared unsupported so their actions stay hidden/disabled
  /// rather than failing - exactly how Subsonic shipped streaming first.
  /// Caching fetches the original Part file (`download=1`) through the shared,
  /// provider-agnostic offline cache, keyed by the stable `plex:<ratingKey>`
  /// identity and named only from the non-secret track id, so the token never
  /// reaches a cache file (docs/servers/plex.md → Token safety rules). Lyrics are
  /// fetched on demand from the track's Plex lyric stream (synced `.lrc` or
  /// plain). Cast stays off for now to keep the credential-in-URL surface
  /// small (a Plex stream URL carries the token as a query param).
  static const MusicProvider plex = MusicProvider(
    sourceId: 'plex',
    displayName: 'Plex',
    serverUrlLabel: 'Server URL',
    capabilities: MusicProviderCapabilities(
      canStream: true,
      // Offline caching fetches the original Part file into the shared cache,
      // named only from the non-secret track id - so an app-managed copy exists
      // to remove (canRemoveOfflineCopy below).
      canCache: true,
      canFavoriteTracks: false,
      canReadFavoriteState: false,
      canSyncFavorites: false,
      // Lyrics are fetched on demand from the track's Plex lyric stream (synced
      // `.lrc` or plain text), parsed into the shared Lyrics model.
      canLyrics: true,
      canCast: false,
      canRemoveFromLibrary: true,
      canRemoveOfflineCopy: true,
      canDeleteLocalFile: false,
      // Read-only: Linthra never writes to a Plex server.
      canDeleteRemoteItem: false,
      canListPlaylists: false,
      canCreatePlaylist: false,
      canEditPlaylist: false,
      canDeletePlaylist: false,
      canSyncPlaylists: false,
    ),
  );

  /// WebDAV: a folder of files on a NAS or a server (see docs/design/webdav.md).
  ///
  /// The server keeps files and knows nothing of music, so favourites stay on
  /// this device and playlists of its songs are Linthra's own. Nothing on it
  /// is ever changed.
  static const MusicProvider webdav = MusicProvider(
    sourceId: 'webdav',
    displayName: 'WebDAV / NAS',
    serverUrlLabel: 'Server address',
    capabilities: MusicProviderCapabilities(
      canStream: true,
      canCache: true,
      canFavoriteTracks: true,
      canReadFavoriteState: true,
      canSyncFavorites: false,
      canLyrics: true,
      canCast: true,
      canRemoveFromLibrary: true,
      canRemoveOfflineCopy: true,
      canDeleteLocalFile: false,
      canDeleteRemoteItem: false,
      canListPlaylists: false,
      canCreatePlaylist: false,
      canEditPlaylist: false,
      canDeletePlaylist: false,
      canSyncPlaylists: false,
    ),
  );

  /// A track of an audio CD in the drive. It plays and is queued like any song,
  /// and nothing else: the disc is no part of the library, and gone once it is
  /// ejected.
  static const MusicProvider audioCd = MusicProvider(
    sourceId: 'audiocd',
    displayName: 'Audio CD',
    serverUrlLabel: null,
    capabilities: MusicProviderCapabilities(
      canStream: true,
      canCache: false,
      canFavoriteTracks: false,
      canReadFavoriteState: false,
      canSyncFavorites: false,
      canLyrics: false,
      canCast: false,
      canRemoveFromLibrary: false,
      canRemoveOfflineCopy: false,
      canDeleteLocalFile: false,
      canDeleteRemoteItem: false,
      canListPlaylists: false,
      canCreatePlaylist: false,
      canEditPlaylist: false,
      canDeletePlaylist: false,
      canSyncPlaylists: false,
    ),
  );

  /// The provider that owns [trackUri], by its `scheme:` prefix. Anything not a
  /// known remote scheme is an on-device ([local]) track.
  static MusicProvider forTrackUri(String trackUri) {
    if (trackUri.startsWith(JellyfinTrackMapper.uriScheme)) return jellyfin;
    if (trackUri.startsWith(SubsonicTrackMapper.uriScheme)) return subsonic;
    if (trackUri.startsWith(PlexTrackMapper.uriScheme)) return plex;
    if (trackUri.startsWith(WebDavTrackMapper.uriScheme)) return webdav;
    if (AudioCdTrackMapper.isOnDisc(trackUri)) return audioCd;
    return local;
  }

  /// The bare server-side id inside a remote provider's `scheme:id` [trackUri]
  /// (the `101` in `jellyfin:101`), or `null` for a local track - whose id is
  /// the uri itself. Null for a WebDAV track too: its server has no ids, and
  /// keeps no favourites or playlists to match one against. Used to clean up a pre-v2, *bare-id*-keyed store entry that
  /// the uri-keyed model no longer matches (e.g. `LibraryAddedStore`).
  static String? bareRemoteIdForTrackUri(String trackUri) {
    for (final String scheme in const <String>[
      JellyfinTrackMapper.uriScheme,
      SubsonicTrackMapper.uriScheme,
      PlexTrackMapper.uriScheme,
    ]) {
      if (trackUri.startsWith(scheme)) {
        return trackUri.substring(scheme.length);
      }
    }
    return null;
  }

  /// The capabilities of the provider that owns [trackUri].
  static MusicProviderCapabilities capabilitiesForTrackUri(String trackUri) =>
      forTrackUri(trackUri).capabilities;
}
