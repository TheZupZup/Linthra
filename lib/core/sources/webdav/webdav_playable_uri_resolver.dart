import '../../models/playback_failure.dart';
import '../../models/playback_source.dart';
import '../../models/track.dart';
import '../../native/api/webdav.dart';
import '../../services/local_network/local_network_access.dart';
import '../../services/playable_uri_resolver.dart';
import 'webdav_client.dart';
import 'webdav_exception.dart';
import 'webdav_track_mapper.dart';

/// Resolves WebDAV tracks to an address on this device, where the Rust core
/// passes on what the server sends (native/linthra_core/src/webdav/stream.rs).
///
/// The player never learns the server's address or the password. The song is
/// opened on the way, so what is wrong with it or with the server is known
/// here rather than as an error of the audio engine.
class WebDavPlayableUriResolver implements PlayableUriResolver {
  const WebDavPlayableUriResolver(this._client);

  /// The connected server, or null while there is none.
  final WebDavClient? Function() _client;

  @override
  bool handles(Track track) =>
      track.uri.startsWith(WebDavTrackMapper.uriScheme);

  @override
  Future<ResolvedPlayable> resolve(Track track) async {
    final WebDavClient? client = _client();
    if (client == null) {
      throw const PlaybackResolutionException(
        'Connect to your WebDAV server in Settings before streaming this track.',
        reason: PlaybackFailureReason.webDavSignIn,
        kind: PlaybackResolutionErrorKind.notSignedIn,
      );
    }
    try {
      final Uri uri = await client.openSong(
        track.uri.substring(WebDavTrackMapper.uriScheme.length),
        duration: track.duration,
      );
      return ResolvedPlayable(uri, PlaybackSource.streamingDirect);
    } on WebDavException catch (error) {
      throw _failure(error.problem);
    } on LocalNetworkBlockedException {
      throw _unreachable;
    }
  }

  static const PlaybackResolutionException _unreachable =
      PlaybackResolutionException(
    "Couldn't reach your music server.",
    reason: PlaybackFailureReason.couldntReachServer,
    kind: PlaybackResolutionErrorKind.serverUnreachable,
  );

  static PlaybackResolutionException _failure(WebdavProblem problem) =>
      switch (problem) {
        WebdavProblem.unreachable ||
        WebdavProblem.timedOut ||
        WebdavProblem.serverError =>
          _unreachable,
        WebdavProblem.insecure => const PlaybackResolutionException(
            "Couldn't make a secure connection to your music server.",
            reason: PlaybackFailureReason.secureConnectionFailed,
            kind: PlaybackResolutionErrorKind.serverUnreachable,
          ),
        WebdavProblem.certificateChanged => const PlaybackResolutionException(
            'Your WebDAV server shows a different certificate from the one you '
            'trusted. If you renewed it, sign out and connect again.',
            reason: PlaybackFailureReason.webDavCertificateChanged,
            kind: PlaybackResolutionErrorKind.sessionExpired,
          ),
        WebdavProblem.loginNeeded ||
        WebdavProblem.loginRefused ||
        WebdavProblem.loginUnsupported ||
        WebdavProblem.cleartext =>
          const PlaybackResolutionException(
            'Your WebDAV server no longer accepts this sign-in. Sign out and '
            'connect again.',
            reason: PlaybackFailureReason.webDavLoginRefused,
            kind: PlaybackResolutionErrorKind.sessionExpired,
          ),
        WebdavProblem.forbidden => const PlaybackResolutionException(
            "This account isn't allowed to open this file on your WebDAV "
            'server.',
            reason: PlaybackFailureReason.webDavForbidden,
            kind: PlaybackResolutionErrorKind.streamUnavailable,
          ),
        WebdavProblem.missing => const PlaybackResolutionException(
            "This file isn't on your WebDAV server any more. Sync to update "
            'your library.',
            reason: PlaybackFailureReason.webDavMissing,
            kind: PlaybackResolutionErrorKind.streamUnavailable,
          ),
        WebdavProblem.notWebdav => const PlaybackResolutionException(
            'Your server returned a web page instead of audio. Check your '
            'reverse proxy or sign-in page.',
            reason: PlaybackFailureReason.webDavWebPage,
            kind: PlaybackResolutionErrorKind.serverReturnedWebPage,
          ),
        WebdavProblem.badAddress ||
        WebdavProblem.redirected ||
        WebdavProblem.badAnswer ||
        WebdavProblem.internal =>
          const PlaybackResolutionException(
            "Couldn't stream this track.",
            reason: PlaybackFailureReason.cantStream,
            kind: PlaybackResolutionErrorKind.streamUnavailable,
          ),
      };
}
