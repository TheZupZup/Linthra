import 'dart:async';

import 'package:linthra/core/models/webdav_session.dart';
import 'package:linthra/core/native/api/webdav.dart';
import 'package:linthra/core/sources/webdav/webdav_client.dart';
import 'package:linthra/core/sources/webdav/webdav_exception.dart';

/// A certificate nobody vouches for, as the Rust core describes one.
const WebdavCertificate nasCertificate = WebdavCertificate(
  sha256: 'ab12cd34ab12cd34ab12cd34ab12cd34ab12cd34ab12cd34ab12cd34ab12cd34',
  subject: 'nas.example.com',
  issuer: 'NAS maker',
  notBefore: 1767225600,
  notAfter: 1798761600,
);

/// A WebDAV server that answers from [folders].
class FakeWebDavServer {
  /// Folder path to the names of the folders in it.
  Map<String, List<String>> folders = <String, List<String>>{
    '': <String>['Music', 'Photos'],
    'Music': <String>['Jazz'],
    'Music/Jazz': <String>[],
    'Photos': <String>[],
  };
  Map<String, int> songs = <String, int>{'Music/Jazz': 12};

  /// What to refuse a session with, null to let it in.
  Object? Function(WebDavSession session)? refuse;

  /// Runs before each answer; a test holds or fails one here.
  Future<void> Function(String folder)? before;

  final List<WebDavSession> sessions = <WebDavSession>[];
  final List<String> asked = <String>[];

  /// What the next scans give, batch by batch: a [WebdavBatch], or an error to
  /// throw. A scan with nothing left finds nothing.
  final List<List<Object>> scans = <List<Object>>[];
  final List<FakeWebDavScan> started = <FakeWebDavScan>[];

  /// A batch waits for this before it is given.
  Completer<void>? gate;

  /// The songs opened, by the path they were asked for with.
  final List<String> opened = <String>[];

  /// The ones opened to be downloaded.
  final List<String> downloaded = <String>[];

  /// The files next to its songs, by path.
  Map<String, String> lyrics = <String, String>{};

  /// What its playlist files list, by path.
  Map<String, List<String>> playlists = <String, List<String>>{};

  /// The clients made, in order.
  final List<FakeWebDavClient> clients = <FakeWebDavClient>[];

  WebDavClient connect(WebDavSession session) {
    sessions.add(session);
    final FakeWebDavClient client = FakeWebDavClient(this, session);
    clients.add(client);
    return client;
  }
}

class FakeWebDavClient implements WebDavClient {
  FakeWebDavClient(this._server, this._session);

  final FakeWebDavServer _server;
  final WebDavSession _session;
  bool closed = false;

  /// Of the song opened last.
  Duration? duration;

  /// Whether the player waits, each time it was told.
  final List<bool> waits = <bool>[];

  @override
  void playback({required bool waitsForSound}) => waits.add(waitsForSound);

  @override
  Future<Uri> openSong(
    String path, {
    bool toKeep = false,
    Duration? duration,
  }) async {
    this.duration = duration;
    (toKeep ? _server.downloaded : _server.opened).add(path);
    await _server.before?.call(path);
    final Object? refusal = _server.refuse?.call(_session);
    if (refusal != null) throw refusal;
    return Uri.parse('http://127.0.0.1:4000/${_server.opened.length}/song');
  }

  @override
  Uri? coverUrl(String path) =>
      closed ? null : Uri.parse('http://127.0.0.1:4001/token/$path');

  @override
  Future<String?> readLyrics(String path, {required String extension}) async {
    _server.asked.add('$path $extension');
    final Object? refusal = _server.refuse?.call(_session);
    if (refusal != null) throw refusal;
    return _server.lyrics[path.replaceFirst(RegExp(r'[^.]+$'), extension)];
  }

  @override
  Future<WebdavPlaylist> readPlaylist(
    String path, {
    required String musicFolder,
    required List<String> library,
  }) async {
    await _server.before?.call(path);
    final Object? refusal = _server.refuse?.call(_session);
    if (refusal != null) throw refusal;
    final List<String> songs = _server.playlists[path]!;
    final List<String> found = songs.where(library.contains).toList();
    return WebdavPlaylist(
      name: path.split('/').last.split('.').first,
      songs: found,
      missing: songs.length - found.length,
    );
  }

  @override
  void close() => closed = true;

  @override
  Future<WebdavAnswer> openFolder(
    String folder, {
    String musicFolder = '',
  }) async {
    _server.asked.add(folder);
    await _server.before?.call(folder);
    final Object? refusal = _server.refuse?.call(_session);
    if (refusal != null) throw refusal;
    final List<String>? names = _server.folders[folder];
    if (names == null) throw const WebDavException(WebdavProblem.missing);
    return WebdavAnswer(
      label: folder,
      folders: <WebdavFolder>[
        for (final String name in names)
          WebdavFolder(
            path: folder.isEmpty ? name : '$folder/$name',
            name: name,
          ),
      ],
      playlists: <WebdavPlaylistFile>[
        for (final String path in _server.playlists.keys)
          if (path.startsWith('$folder/'))
            WebdavPlaylistFile(path: path, name: path.split('/').last),
      ],
      songs: <WebdavSong>[
        for (int n = 1; n <= (_server.songs[folder] ?? 0); n++)
          WebdavSong(
            id: '$folder/$n',
            uri: 'webdav:$folder/$n.mp3',
            title: '$n',
            durationMicros: 0,
          ),
      ],
    );
  }

  @override
  Future<void> checkFolder(String folder) => openFolder(folder);

  @override
  Future<WebDavScan> scan({
    required String folder,
    required String accountKey,
    required String indexFile,
  }) async {
    final FakeWebDavScan scan = FakeWebDavScan(
      _server,
      folder: folder,
      accountKey: accountKey,
      batches: _server.scans.isEmpty ? <Object>[] : _server.scans.removeAt(0),
    );
    _server.started.add(scan);
    return scan;
  }
}

class FakeWebDavScan implements WebDavScan {
  FakeWebDavScan(
    this._server, {
    required this.folder,
    required this.accountKey,
    required List<Object> batches,
  }) : _batches = List<Object>.of(batches);

  final FakeWebDavServer _server;
  final String folder;
  final String accountKey;
  final List<Object> _batches;
  bool stopped = false;
  final List<(bool, bool)> told = <(bool, bool)>[];

  @override
  Future<WebdavBatch> next() async {
    await _server.gate?.future;
    if (stopped) return songBatch(<String>[], stopped: true);
    final Object batch =
        _batches.isEmpty ? songBatch(<String>[]) : _batches.removeAt(0);
    return batch is WebdavBatch ? batch : throw batch;
  }

  @override
  void stop() => stopped = true;

  @override
  void playback({required bool streaming, required bool waitsForSound}) =>
      told.add((streaming, waitsForSound));
}

/// A batch with a song for each of [paths], the last one of its scan unless
/// [more] follow. With [tagged], they are what their tags say.
WebdavBatch songBatch(
  List<String> paths, {
  bool more = false,
  bool stopped = false,
  int unread = 0,
  int untagged = 0,
  bool tagged = false,
  String? cover,
}) =>
    WebdavBatch(
      deviceFailed: false,
      stopped: stopped,
      songs: <WebdavSong>[
        for (final String path in paths)
          WebdavSong(
            id: 'id-$path',
            uri: 'webdav:$path',
            title: tagged ? 'Title of $path' : path,
            albumArtist: tagged ? 'Someone' : null,
            durationMicros: tagged ? 61000000 : 0,
            cover: cover,
          ),
      ],
      songsUntagged: untagged,
      foldersWaiting: more && untagged == 0 ? 1 : 0,
      foldersUnread: unread,
      finished: !more && !stopped,
    );
