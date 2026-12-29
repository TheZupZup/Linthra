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
}
