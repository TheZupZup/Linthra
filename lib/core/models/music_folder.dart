import 'track.dart';

/// A browsable directory exposed by a music provider.
///
/// [id] is opaque and only meaningful to the source that returned it. It must
/// never contain a credential or an authenticated URL.
class MusicFolder {
  const MusicFolder({required this.id, required this.name});

  final String id;
  final String name;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is MusicFolder && other.id == id && other.name == name;

  @override
  int get hashCode => Object.hash(id, name);
}

/// A playlist file in a [MusicFolder]. [id] is opaque like the folder's.
class MusicPlaylistFile {
  const MusicPlaylistFile({required this.id, required this.name});

  final String id;
  final String name;
}

/// The songs a [MusicPlaylistFile] lists.
class PlaylistContents {
  const PlaylistContents({
    required this.name,
    required this.trackUris,
    this.missing = 0,
  });

  final String name;

  /// The ones the library has, in the file's order.
  final List<String> trackUris;

  /// How many it doesn't have.
  final int missing;
}

/// The immediate children of one [MusicFolder].
///
/// Folder browsing is intentionally non-recursive: the UI asks for one level at
/// a time, keeping requests small even for very large server libraries.
class MusicFolderListing {
  const MusicFolderListing({
    this.folders = const <MusicFolder>[],
    this.tracks = const <Track>[],
    this.playlists = const <MusicPlaylistFile>[],
  });

  static const MusicFolderListing empty = MusicFolderListing();

  final List<MusicFolder> folders;
  final List<Track> tracks;
  final List<MusicPlaylistFile> playlists;

  bool get isEmpty => folders.isEmpty && tracks.isEmpty && playlists.isEmpty;
}
