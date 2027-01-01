import '../../models/music_folder.dart';
import '../../models/track.dart';
import '../../native/api/scan.dart';
import '../../repositories/music_library_repository.dart';
import '../../services/folder_browsable_music_source.dart';

/// Browses the music folders on this device, out of the songs the library
/// already has. Nothing is read from the disk, so a folder on a drive that is
/// asleep or away opens like any other.
class LocalFolderBrowserSource implements FolderBrowsableMusicSource {
  const LocalFolderBrowserSource({required this.library});

  static const String sourceId = 'local';

  final MusicLibraryRepository library;

  @override
  String get id => sourceId;

  @override
  String get displayName => '';

  /// The Folders page lists the selected ones itself and opens them as [root].
  @override
  Future<List<MusicFolder>> fetchRootFolders() async => const <MusicFolder>[];

  /// A selected music folder.
  static MusicFolder root(String folder) =>
      MusicFolder(id: folder, name: localFolderName(root: folder));

  @override
  Future<MusicFolderListing> fetchFolder(String folderId) async {
    final List<Track> tracks = await library.getAllTracks();
    final LocalFolderLevel level = await openLocalFolder(
      folder: folderId,
      uris: <String>[for (final Track track in tracks) track.uri],
    );
    return MusicFolderListing(
      folders: <MusicFolder>[
        for (final LocalFolder folder in level.folders)
          MusicFolder(id: folder.id, name: folder.name),
      ],
      tracks: <Track>[for (final int song in level.songs) tracks[song]],
    );
  }
}
