import '../../native/api/webdav.dart';
import '../../services/local_network/local_network_access.dart';
import '../server_url_normalizer.dart';

/// Why a WebDAV server couldn't be used.
///
/// Carries kinds and never words from the server, an address, a path or a
/// password: the settings page words it in the app language.
class WebDavException implements Exception {
  const WebDavException(this.problem, {this.status, this.certificate})
      : urlProblem = null,
        passwordInAddress = false;

  /// What was typed isn't an address.
  const WebDavException.invalidUrl(ServerUrlErrorKind this.urlProblem)
      : problem = WebdavProblem.badAddress,
        status = null,
        certificate = null,
        passwordInAddress = false;

  /// The address has a name or password in it (`https://me:secret@nas.example`),
  /// where it would end up in lists and logs.
  const WebDavException.passwordInAddress()
      : problem = WebdavProblem.badAddress,
        status = null,
        certificate = null,
        urlProblem = null,
        passwordInAddress = true;

  final WebdavProblem problem;

  /// The HTTP status, for [WebdavProblem.serverError].
  final int? status;

  /// The certificate the connection was refused for, when there was one.
  final WebdavCertificate? certificate;

  final ServerUrlErrorKind? urlProblem;
  final bool passwordInAddress;

  /// Whether the server is there but turns this sign-in down, so that only
  /// signing in again helps.
  bool get needsSignIn => switch (problem) {
        WebdavProblem.loginNeeded ||
        WebdavProblem.loginRefused ||
        WebdavProblem.loginUnsupported ||
        WebdavProblem.cleartext ||
        WebdavProblem.insecure ||
        WebdavProblem.certificateChanged =>
          true,
        _ => false,
      };

  @override
  String toString() => 'WebDAV: ${problem.name}';
}

/// What went wrong, for the diagnostics report: a fixed name, and the server's
/// status when it gave one.
String webDavErrorKind(Object error) => switch (error) {
      WebDavException(:final WebdavProblem problem, :final int? status) =>
        status == null ? problem.name : '${problem.name} $status',
      LocalNetworkBlockedException() => 'localNetworkBlocked',
      _ => 'storage',
    };

/// This device couldn't keep what a scan found.
class WebDavIndexException implements Exception {
  const WebDavIndexException();

  @override
  String toString() => 'WebDAV: the scan index could not be written';
}
