import '../../core/models/playback_failure.dart';
import '../../l10n/app_localizations.dart';

/// What the player says about [failure], in the app's language.
///
/// The core hands over fixed English text and, where it knows which sentence
/// that is, a [PlaybackFailure.reason]. A failure without one (a message the
/// core has not classified) is shown by its own text, which is secret-free by
/// the model's contract.
String playbackFailureMessage(AppLocalizations l10n, PlaybackFailure failure) {
  final PlaybackFailureReason? reason = failure.reason;
  if (reason == null) return failure.message;
  return switch (reason) {
    PlaybackFailureReason.cantPlay => l10n.playbackMsgCantPlay,
    PlaybackFailureReason.cantStream => l10n.playbackMsgCantStream,
    PlaybackFailureReason.cantPlayAnySource =>
      l10n.playbackMsgCantPlayAnySource,
    PlaybackFailureReason.notPlayableNow => l10n.playbackMsgNotPlayableNow,
    PlaybackFailureReason.formatUnsupported =>
      l10n.playbackMsgFormatUnsupported,
    PlaybackFailureReason.offline => l10n.playbackMsgOffline,
    PlaybackFailureReason.serverNotResponding =>
      l10n.playbackMsgServerNotResponding,
    PlaybackFailureReason.serverMaybeOffline =>
      l10n.playbackMsgServerMaybeOffline,
    PlaybackFailureReason.couldntReachServer =>
      l10n.playbackMsgCouldntReachServer,
    PlaybackFailureReason.serverUnreachableCheckConnection =>
      l10n.playbackMsgServerCheckConnection,
    PlaybackFailureReason.secureConnectionFailed =>
      l10n.playbackMsgSecureConnection,
    PlaybackFailureReason.connectionDropped =>
      l10n.playbackMsgConnectionDropped,
    PlaybackFailureReason.interrupted => l10n.playbackMsgInterrupted,
    PlaybackFailureReason.sessionExpired => l10n.playbackMsgSessionExpired,
    PlaybackFailureReason.localNetworkOff => l10n.playbackMsgLocalNetworkOff,
    PlaybackFailureReason.localNetworkNeeded =>
      l10n.playbackMsgLocalNetworkNeeded,
    PlaybackFailureReason.fileMissing => l10n.playbackMsgFileMissing,
    PlaybackFailureReason.fileUnreadable => l10n.playbackMsgFileUnreadable,
    PlaybackFailureReason.documentUnreadable =>
      l10n.playbackMsgDocumentUnreadable,
    PlaybackFailureReason.discMissing => l10n.playbackMsgDiscMissing,
    PlaybackFailureReason.discUnreadable => l10n.playbackMsgDiscUnreadable,
    PlaybackFailureReason.noAudioOutput => l10n.playbackMsgNoAudioOutput,
    PlaybackFailureReason.platformUnsupported =>
      l10n.playbackMsgPlatformUnsupported,
    PlaybackFailureReason.subsonicSignIn => l10n.playbackMsgSubsonicSignIn,
    PlaybackFailureReason.subsonicSessionRejected =>
      l10n.playbackMsgSubsonicSessionRejected,
    PlaybackFailureReason.subsonicWebPage => l10n.playbackMsgSubsonicWebPage,
    PlaybackFailureReason.subsonicUnavailable =>
      l10n.playbackMsgSubsonicUnavailable,
    PlaybackFailureReason.subsonicUnsupported =>
      l10n.playbackMsgSubsonicUnsupported,
    PlaybackFailureReason.jellyfinSignIn => l10n.playbackMsgJellyfinSignIn,
    PlaybackFailureReason.jellyfinSessionExpired =>
      l10n.playbackMsgJellyfinSessionExpired,
    PlaybackFailureReason.jellyfinWebPage => l10n.playbackMsgJellyfinWebPage,
    PlaybackFailureReason.jellyfinNoStream => l10n.playbackMsgJellyfinNoStream,
    PlaybackFailureReason.jellyfinUnsupported =>
      l10n.playbackMsgJellyfinUnsupported,
    PlaybackFailureReason.jellyfinUnavailable =>
      l10n.playbackMsgJellyfinUnavailable,
    PlaybackFailureReason.jellyfinUnreachable =>
      l10n.playbackMsgJellyfinUnreachable,
    PlaybackFailureReason.plexSignIn => l10n.playbackMsgPlexSignIn,
    PlaybackFailureReason.plexNoFile => l10n.playbackMsgPlexNoFile,
    PlaybackFailureReason.plexSessionRejected =>
      l10n.playbackMsgPlexSessionRejected,
    PlaybackFailureReason.plexWebPage => l10n.playbackMsgPlexWebPage,
    PlaybackFailureReason.plexUnavailable => l10n.playbackMsgPlexUnavailable,
    PlaybackFailureReason.plexUnsupported => l10n.playbackMsgPlexUnsupported,
    PlaybackFailureReason.plexUnreachable => l10n.playbackMsgPlexUnreachable,
    PlaybackFailureReason.webDavSignIn => l10n.playbackMsgWebDavSignIn,
    PlaybackFailureReason.webDavLoginRefused =>
      l10n.playbackMsgWebDavLoginRefused,
    PlaybackFailureReason.webDavCertificateChanged =>
      l10n.playbackMsgWebDavCertificateChanged,
    PlaybackFailureReason.webDavForbidden => l10n.playbackMsgWebDavForbidden,
    PlaybackFailureReason.webDavMissing => l10n.playbackMsgWebDavMissing,
    PlaybackFailureReason.webDavWebPage => l10n.playbackMsgWebDavWebPage,
  };
}
