import '../../models/webdav_session.dart';
import '../../native/api/webdav.dart';
import '../../native/linthra_bridge.dart';
import 'webdav_exception.dart';

/// One WebDAV server, asked about its folders. It is only ever read.
///
/// Every call throws a [WebDavException] when the server can't answer it.
abstract interface class WebDavClient {
  /// What is in [folder], a path another listing gave, or empty for the
  /// server's address itself.
  Future<WebdavAnswer> openFolder(String folder);

  /// Checks that [folder] is still there and this account may see it.
  Future<void> checkFolder(String folder);
}

/// The [WebDavClient] whose requests, sign-in and listings are the Rust
/// core's (native/linthra_core/src/webdav/).
class RustWebDavClient implements WebDavClient {
  /// [beforeAsking] runs before every request and stops it by throwing: how
  /// Android's local network permission is respected.
  RustWebDavClient(this._session, {Future<void> Function()? beforeAsking})
      : _beforeAsking = beforeAsking;

  final WebDavSession _session;
  final Future<void> Function()? _beforeAsking;
  WebdavServer? _server;

  @override
  Future<WebdavAnswer> openFolder(String folder) =>
      _ask((WebdavServer server) => server.openFolder(folder: folder));

  @override
  Future<void> checkFolder(String folder) =>
      _ask((WebdavServer server) => server.checkFolder(folder: folder));

  Future<WebdavAnswer> _ask(
    Stream<WebdavAnswer> Function(WebdavServer server) question,
  ) async {
    await _beforeAsking?.call();
    await LinthraBridgeLoader.ensureReady();
    final WebdavServer server = _server ??= WebdavServer(
      account: WebdavAccount(
        address: _session.address,
        username: _session.username,
        password: _session.password,
        allowCleartext: _session.allowCleartext,
        pinnedCertificate: _session.pinnedCertificate,
      ),
    );
    // No answer at all is the core breaking: every path in it sends one.
    final WebdavAnswer answer = await question(server).firstWhere(
      (_) => true,
      orElse: () => throw const WebDavException(WebdavProblem.internal),
    );
    final WebdavProblem? problem = answer.problem;
    if (problem != null) {
      throw WebDavException(
        problem,
        status: answer.status,
        certificate: answer.certificate,
      );
    }
    return answer;
  }
}
