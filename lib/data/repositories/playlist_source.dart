import '../../core/models/playlist.dart';
import '../../core/native/api/playlists.dart' show PlSource;

/// [source] as the Rust core names it.
PlSource playlistSourceOf(PlaylistSource source) => switch (source) {
      PlaylistSource.local => PlSource.local,
      PlaylistSource.jellyfin => PlSource.jellyfin,
      PlaylistSource.subsonic => PlSource.subsonic,
    };
