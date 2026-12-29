import '../../models/music_folder.dart';
import '../../models/track.dart';
import '../../models/webdav_session.dart';
import '../../native/api/webdav.dart';
import '../../services/folder_browsable_music_source.dart';
import '../music_provider.dart';
import 'webdav_client.dart';
import 'webdav_track_mapper.dart';

/// Browses the folders of the connected WebDAV server as they are now, from the
/// music folder down.
class WebDavFolderBrowserSource implements FolderBrowsableMusicSource {
  const WebDavFolderBrowserSource({
    required this.session,
    required this.client,
    required this.inLibrary,
  });

  final WebDavSession session;
  final WebDavClient client;

  /// The song with a uri as the library has it, which knows more of it than
  /// its file name.
  final Future<Track?> Function(String uri) inLibrary;

  @override
  String get id => 'webdav';

  @override
  String get displayName => MusicProviders.webdav.displayName;

  @override
  Future<List<MusicFolder>> fetchRootFolders() async => <MusicFolder>[
        MusicFolder(id: session.musicFolder, name: _rootName),
      ];

  /// What the music folder is called, or where the server is when that is all
  /// of it.
  String get _rootName {
    final String label = session.musicFolderLabel;
    return label.isEmpty
        ? Uri.parse(session.address).host
        : label.split('/').last;
  }

  @override
  Future<MusicFolderListing> fetchFolder(String folderId) async {
    final WebdavAnswer open = await client.openFolder(
      folderId,
      musicFolder: session.musicFolder,
    );
    return MusicFolderListing(
      folders: <MusicFolder>[
        for (final WebdavFolder folder in open.folders)
          MusicFolder(id: folder.path, name: folder.name),
      ],
      tracks: await Future.wait(<Future<Track>>[
        for (final WebdavSong song in open.songs)
          inLibrary(song.uri).then(
            (Track? known) => known ?? WebDavTrackMapper.fromSong(song),
          ),
      ]),
    );
  }
}
