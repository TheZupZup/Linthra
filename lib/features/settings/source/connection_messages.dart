import '../../../core/native/api/webdav.dart';
import '../../../core/repositories/secure_storage_exception.dart';
import '../../../core/services/local_network/local_network_access.dart';
import '../../../core/services/local_network/local_network_permission.dart';
import '../../../core/sources/audiobookshelf/audiobookshelf_exception.dart';
import '../../../core/sources/jellyfin/jellyfin_exception.dart';
import '../../../core/sources/plex/plex_exception.dart';
import '../../../core/sources/server_url_normalizer.dart';
import '../../../core/sources/subsonic/subsonic_exception.dart';
import '../../../core/sources/webdav/webdav_exception.dart';
import '../../../l10n/app_localizations.dart';

/// The words the connection controllers show for failures that the core layer
/// reports as kinds and faults. Core carries English text for logs and
/// diagnostics; these functions say the same thing in the app language.

/// The tail of a "couldn't save/remove your sign-in" line: what went wrong with
/// the keyring and what to do. Never carries any part of the stored value.
String storageRemedyMessage(AppLocalizations l10n, Object error) {
  if (error is! SecureStorageException) return l10n.ctrlStorageUnknown;
  switch (error.failure) {
    case SecureStorageFailure.unavailable:
      return l10n.ctrlStorageUnavailable;
    case SecureStorageFailure.locked:
      return l10n.ctrlStorageLocked;
    case SecureStorageFailure.denied:
      return l10n.ctrlStorageDenied;
    case SecureStorageFailure.unknown:
      return l10n.ctrlStorageUnknown;
  }
}

/// The sentence shown when Android's local network permission keeps Linthra
/// off a server on the user's network.
String localNetworkBlockedMessage(
  AppLocalizations l10n,
  LocalNetworkPermissionStatus blocker,
) {
  return blocker == LocalNetworkPermissionStatus.permanentlyDenied
      ? l10n.ctrlLocalNetworkPermanent
      : l10n.ctrlLocalNetworkNeeded;
}

/// [error] as a local network sentence, or null when it isn't that failure.
String? localNetworkBlockedMessageFor(AppLocalizations l10n, Object error) {
  return error is LocalNetworkBlockedException
      ? localNetworkBlockedMessage(l10n, error.status)
      : null;
}

/// What was wrong with a typed server address. [provider] is the brand shown in
/// the "enter your ... address" line (null for the generic wording); the three
/// examples are addresses, never translated.
String serverUrlProblemMessage(
  AppLocalizations l10n,
  ServerUrlErrorKind problem, {
  String? provider,
  required String exampleUrl,
  required String exampleHost,
  required String examplePort,
}) {
  switch (problem) {
    case ServerUrlErrorKind.empty:
      return provider == null
          ? l10n.ctrlUrlEmptyGeneric(exampleUrl)
          : l10n.ctrlUrlEmpty(provider, exampleUrl);
    case ServerUrlErrorKind.unparseable:
      return l10n.ctrlUrlUnparseable;
    case ServerUrlErrorKind.unsupportedScheme:
      return l10n.ctrlUrlScheme;
    case ServerUrlErrorKind.emptyHost:
      return l10n.ctrlUrlEmptyHost(exampleHost);
    case ServerUrlErrorKind.invalidPort:
      return l10n.ctrlUrlInvalidPort(examplePort);
  }
}

/// A Jellyfin failure in the app language. Anything the core layer didn't
/// classify keeps its own message.
String jellyfinErrorMessage(AppLocalizations l10n, JellyfinException error) {
  final int? status = error.statusCode;
  switch (error.kind) {
    case JellyfinErrorKind.invalidUrl:
      final ServerUrlErrorKind? problem = error.urlProblem;
      if (problem == null) return error.message;
      return serverUrlProblemMessage(
        l10n,
        problem,
        provider: 'Jellyfin',
        exampleUrl: 'https://music.example.com',
        exampleHost: 'music.example.com',
        examplePort: ':8096',
      );
    case JellyfinErrorKind.notReachable:
      return l10n.ctrlJellyfinNotReachable;
    case JellyfinErrorKind.unauthorized:
      return error.fault == JellyfinFault.usernameMissing
          ? l10n.ctrlJellyfinUsernameMissing
          : l10n.ctrlJellyfinUnauthorized;
    case JellyfinErrorKind.notJellyfin:
      return l10n.ctrlJellyfinNotJellyfin;
    case JellyfinErrorKind.serverError:
      return status == null
          ? error.message
          : l10n.ctrlJellyfinServerError(status);
    case JellyfinErrorKind.webPage:
      return l10n.ctrlJellyfinWebPage;
    case JellyfinErrorKind.notAudioStream:
      return l10n.ctrlJellyfinNotAudio;
    case JellyfinErrorKind.streamUnavailable:
      return l10n.ctrlJellyfinStreamUnavailable;
    case JellyfinErrorKind.unsupportedResponse:
      return status == null
          ? l10n.ctrlJellyfinUnsupported
          : l10n.ctrlJellyfinUnsupportedStatus(status);
    case JellyfinErrorKind.unexpected:
      return status == null
          ? error.message
          : l10n.ctrlJellyfinUnexpected(status);
  }
}

/// A Navidrome / Subsonic failure in the app language. Anything the core layer
/// didn't classify keeps its own message.
String subsonicErrorMessage(AppLocalizations l10n, SubsonicException error) {
  final int? status = error.statusCode;
  switch (error.fault) {
    case SubsonicFault.legacyNeedsHttps:
      return l10n.ctrlSubsonicLegacyHttps;
    case SubsonicFault.passwordRedirectRefused:
      return l10n.ctrlSubsonicRedirect;
    case SubsonicFault.playlistTooLong:
      if (status == null) return error.message;
      return status == 413
          ? l10n.ctrlSubsonicPlaylistTooLarge
          : l10n.ctrlSubsonicPlaylistTooLong(status);
    case SubsonicFault.usernameMissing:
      return l10n.ctrlSubsonicUsernameMissing;
    case SubsonicFault.passwordMissing:
      return l10n.ctrlSubsonicPasswordMissing;
    case null:
      break;
  }
  switch (error.kind) {
    case SubsonicErrorKind.invalidUrl:
      final ServerUrlErrorKind? problem = error.urlProblem;
      if (problem == null) return error.message;
      return serverUrlProblemMessage(
        l10n,
        problem,
        exampleUrl: 'https://music.example.com',
        exampleHost: 'music.example.com',
        examplePort: ':4533',
      );
    case SubsonicErrorKind.notReachable:
      return l10n.ctrlSubsonicNotReachable;
    case SubsonicErrorKind.cleartextBlocked:
      return l10n.ctrlSubsonicCleartext;
    case SubsonicErrorKind.insecureConnection:
      return l10n.ctrlSubsonicInsecure;
    case SubsonicErrorKind.unauthorized:
      return l10n.ctrlSubsonicUnauthorized;
    case SubsonicErrorKind.notSubsonic:
      return l10n.ctrlSubsonicNotSubsonic;
    case SubsonicErrorKind.serverError:
      return status == null
          ? l10n.ctrlSubsonicServerError
          : l10n.ctrlSubsonicServerErrorStatus(status);
    case SubsonicErrorKind.streamUnavailable:
      return l10n.ctrlSubsonicStreamUnavailable;
    case SubsonicErrorKind.unsupportedResponse:
      return status == null
          ? l10n.ctrlSubsonicUnsupported
          : l10n.ctrlSubsonicUnsupportedStatus(status);
    case SubsonicErrorKind.unexpected:
      return error.message;
  }
}

/// A Plex failure in the app language. Anything the core layer didn't classify
/// keeps its own message.
String plexErrorMessage(AppLocalizations l10n, PlexException error) {
  final int? status = error.statusCode;
  switch (error.fault) {
    case PlexFault.plexTvUnreachable:
      return l10n.ctrlPlexTvUnreachable;
    case PlexFault.plexTvError:
      return status == null ? error.message : l10n.ctrlPlexTvError(status);
    case PlexFault.plexTvUnexpected:
      return status == null
          ? l10n.ctrlPlexTvUnexpected
          : l10n.ctrlPlexTvUnexpectedStatus(status);
    case PlexFault.signInExpired:
      return l10n.ctrlPlexSignInExpired;
    case PlexFault.signInRejected:
      return l10n.ctrlPlexSignInRejected;
    case PlexFault.serverUnreachable:
      return l10n.ctrlPlexServerUnreachable;
    case PlexFault.browserUnavailable:
      return l10n.ctrlPlexBrowserUnavailable;
    case PlexFault.tokenMissing:
      return l10n.ctrlPlexTokenMissing;
    case PlexFault.localNetworkBlocked:
      final LocalNetworkPermissionStatus? blocker = error.blocker;
      return blocker == null
          ? error.message
          : localNetworkBlockedMessage(l10n, blocker);
    case null:
      break;
  }
  switch (error.kind) {
    case PlexErrorKind.invalidUrl:
      final ServerUrlErrorKind? problem = error.urlProblem;
      if (problem == null) return error.message;
      return serverUrlProblemMessage(
        l10n,
        problem,
        provider: 'Plex',
        exampleUrl: 'http://192.168.1.10:32400',
        exampleHost: '192.168.1.10:32400',
        examplePort: ':32400',
      );
    case PlexErrorKind.notReachable:
      return l10n.ctrlPlexNotReachable;
    case PlexErrorKind.unauthorized:
      return l10n.ctrlPlexUnauthorized;
    case PlexErrorKind.notPlex:
      return l10n.ctrlPlexNotPlex;
    case PlexErrorKind.serverError:
      return status == null ? error.message : l10n.ctrlPlexServerError(status);
    case PlexErrorKind.notFound:
      return l10n.ctrlPlexNotFound;
    case PlexErrorKind.unsupportedResponse:
      return status == null
          ? l10n.ctrlPlexUnsupported
          : l10n.ctrlPlexUnsupportedStatus(status);
    case PlexErrorKind.unexpected:
      return status == null ? error.message : l10n.ctrlPlexUnexpected(status);
  }
}

/// An Audiobookshelf failure in the app language. Anything the core layer
/// didn't classify keeps its own message.
String audiobookshelfErrorMessage(
  AppLocalizations l10n,
  AudiobookshelfException error,
) {
  switch (error.fault) {
    case AudiobookshelfFault.usernameMissing:
      return l10n.ctrlAbsUsernameMissing;
    case AudiobookshelfFault.sessionExpired:
      return l10n.ctrlAbsSessionExpired;
    case AudiobookshelfFault.unsupportedResponse:
      return l10n.ctrlAbsUnsupported;
    case AudiobookshelfFault.localNetworkBlocked:
      final LocalNetworkPermissionStatus? blocker = error.blocker;
      return blocker == null
          ? error.message
          : localNetworkBlockedMessage(l10n, blocker);
    case null:
      break;
  }
  switch (error.kind) {
    case AudiobookshelfErrorKind.invalidUrl:
      final ServerUrlErrorKind? problem = error.urlProblem;
      if (problem == null) return error.message;
      return serverUrlProblemMessage(
        l10n,
        problem,
        provider: 'Audiobookshelf',
        exampleUrl: 'https://audiobooks.example.com',
        exampleHost: 'audiobooks.example.com',
        examplePort: ':13378',
      );
    case AudiobookshelfErrorKind.notReachable:
      return l10n.ctrlAbsNotReachable;
    case AudiobookshelfErrorKind.unauthorized:
      return l10n.ctrlAbsUnauthorized;
    case AudiobookshelfErrorKind.notAudiobookshelf:
      return l10n.ctrlAbsNotAbs;
    case AudiobookshelfErrorKind.serverError:
      final int? status = error.statusCode;
      return status == null ? error.message : l10n.ctrlAbsServerError(status);
    case AudiobookshelfErrorKind.unexpected:
      return error.message;
  }
}

/// Why a WebDAV server couldn't be used, in the app language. [error] can be
/// anything the attempt threw: what isn't a [WebDavException] gets a plain
/// "try again", and never its own text.
String webDavErrorMessage(AppLocalizations l10n, Object error) {
  if (error is! WebDavException) {
    return localNetworkBlockedMessageFor(l10n, error) ??
        l10n.ctrlWebDavUnexpected;
  }
  if (error.passwordInAddress) return l10n.ctrlWebDavPasswordInAddress;
  switch (error.problem) {
    case WebdavProblem.badAddress:
      return serverUrlProblemMessage(
        l10n,
        error.urlProblem ?? ServerUrlErrorKind.unparseable,
        exampleUrl: 'https://music.example.com/dav',
        exampleHost: 'music.example.com',
        examplePort: ':5006',
      );
    case WebdavProblem.unreachable:
      return l10n.ctrlWebDavUnreachable;
    case WebdavProblem.timedOut:
      return l10n.ctrlWebDavTimedOut;
    case WebdavProblem.insecure:
      return l10n.ctrlWebDavInsecure;
    case WebdavProblem.certificateChanged:
      return l10n.ctrlWebDavCertificateChanged;
    case WebdavProblem.cleartext:
      return l10n.ctrlWebDavCleartext;
    case WebdavProblem.loginNeeded:
      return l10n.ctrlWebDavLoginNeeded;
    case WebdavProblem.loginRefused:
      return l10n.ctrlWebDavLoginRefused;
    case WebdavProblem.loginUnsupported:
      return l10n.ctrlWebDavLoginUnsupported;
    case WebdavProblem.forbidden:
      return l10n.ctrlWebDavForbidden;
    case WebdavProblem.missing:
      return l10n.ctrlWebDavMissing;
    case WebdavProblem.notWebdav:
      return l10n.ctrlWebDavNotWebDav;
    case WebdavProblem.redirected:
      return l10n.ctrlWebDavRedirected;
    case WebdavProblem.serverError:
      final int? status = error.status;
      return status == null
          ? l10n.ctrlWebDavServerErrorUnknown
          : l10n.ctrlWebDavServerError(status);
    case WebdavProblem.badAnswer:
      return l10n.ctrlWebDavBadAnswer;
    case WebdavProblem.internal:
      return l10n.ctrlWebDavUnexpected;
  }
}
