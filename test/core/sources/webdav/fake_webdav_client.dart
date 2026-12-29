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

  WebDavClient connect(WebDavSession session) {
    sessions.add(session);
    return _FakeWebDavClient(this, session);
  }
}

class _FakeWebDavClient implements WebDavClient {
  _FakeWebDavClient(this._server, this._session);

  final FakeWebDavServer _server;
  final WebDavSession _session;

  @override
  Future<WebdavAnswer> openFolder(String folder) async {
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
      audioFiles: _server.songs[folder] ?? 0,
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
/// [more] follow.
WebdavBatch songBatch(
  List<String> paths, {
  bool more = false,
  bool stopped = false,
  int unread = 0,
}) =>
    WebdavBatch(
      deviceFailed: false,
      stopped: stopped,
      songs: <WebdavSong>[
        for (final String path in paths)
          WebdavSong(id: 'id-$path', uri: 'webdav:$path', title: path),
      ],
      foldersWaiting: more ? 1 : 0,
      foldersUnread: unread,
      finished: !more && !stopped,
    );
