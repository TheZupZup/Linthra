import '../models/playback_failure.dart';
import '../models/playback_source.dart';
import '../models/track.dart';

/// The outcome of resolving a [Track]: the URI the audio engine should open and
/// where those bytes come from.
///
/// Carrying the [source] alongside the [uri] lets the player show an honest
/// "LOCAL FILE / STREAMING DIRECT / OFFLINE CACHE" badge without re-deriving it
/// (a `file://` URI alone can't tell an on-device track from a downloaded remote
/// one). The resolver that actually produces the URI is the one that knows, so
/// it reports both together.
class ResolvedPlayable {
  const ResolvedPlayable(
    this.uri,
    this.source, {
    this.stream = 0,
    this.provisional = false,
  });

  final Uri uri;
  final PlaybackSource source;

  /// What the player's reports about this stream are filed under (see
  /// `StreamQualityService`). 0 when nobody asked for any.
  final int stream;

  /// Whether asking again later may well give a better answer, so this one is
  /// for playing now and not for keeping.
  final bool provisional;
}

/// Why resolving a [Track] to a playable URI failed.
///
/// Lets the player surface a specific, user-friendly message - and lets tests
/// assert the *kind* of failure - without matching on message text.
enum PlaybackResolutionErrorKind {
  /// No signed-in account backs this track's source (e.g. a Jellyfin track but
  /// no Jellyfin session).
  notSignedIn,

  /// The source rejected the session - the token is no longer valid.
  sessionExpired,

  /// The source could not be reached (offline, server down, bad address).
  serverUnreachable,

  /// The source answered, but with something that isn't an audio stream (an
  /// unexpected content type or status when the stream URL was probed).
  invalidStream,

  /// The source returned an HTML page (a Cloudflare challenge/block, login, or
  /// reverse-proxy error page) where audio was expected.
  serverReturnedWebPage,

  /// The source is reachable and authorized, but no playable URL is available
  /// for this track right now.
  streamUnavailable,

  /// An on-device track whose file is no longer at the path the catalog has
  /// for it: moved, deleted, or on a drive that isn't mounted right now.
  ///
  /// Distinct from [streamUnavailable] because nothing here is a server or a
  /// network: the recovery is a rescan (which drops the row, or finds the file
  /// at its new path), or plugging the drive back in. Nothing on disk is
  /// touched either way, because Linthra never deletes or moves the user's audio.
  localFileMissing,

  /// The URI resolved and the bytes were reachable, but the audio backend could
  /// not play them: an unsupported container or codec, a corrupt file, or a
  /// decoder this platform doesn't have.
  ///
  /// Raised where a *load* fails rather than a resolve: the engine's own error
  /// is classified (never echoed) to tell this apart from a source that simply
  /// stopped answering, because the two have different recoveries. Retrying the
  /// same bytes cannot fix a decode, but another copy of the song might play.
  mediaUnsupported,

  /// Nothing was wrong with this track: the audio engine itself cannot accept
  /// a source, because the native runtime it plays through is missing, could
  /// not be loaded, or would not start.
  ///
  /// Distinct from [mediaUnsupported], which is a verdict on these particular
  /// bytes by an engine that is working. This one is a verdict on the engine,
  /// so it applies to every track equally and the fix is on the machine rather
  /// than in the library. Only the Linux backend raises it, where libmpv is a
  /// system package rather than something the app ships.
  playbackEngineUnavailable,
}

/// A typed, user-facing failure raised while resolving a [Track] to a URI the
/// audio engine can open.
///
/// Security invariant: a [message] must NEVER contain an access token or the
/// authenticated streaming URL. Construct it only with generic, safe text - the
/// resolver that throws it supplies wording appropriate to its source.
class PlaybackResolutionException implements Exception {
  const PlaybackResolutionException(
    this.message, {
    required this.kind,
    this.reason,
    this.acrossSources = false,
  });

  /// A user-facing explanation safe to show in the UI.
  final String message;

  /// Which fixed sentence [message] is, for the UI to say in the app language.
  final PlaybackFailureReason? reason;

  /// What broadly went wrong, for the UI to branch on.
  final PlaybackResolutionErrorKind kind;

  /// Whether this sums up every copy of a song failing, on more than one
  /// provider, rather than one source's own failure.
  final bool acrossSources;

  @override
  String toString() => message;
}

/// Resolves a [Track] to a URI the audio backend can actually open.
///
/// This is the seam the playback controller uses instead of assuming every
/// track is a local file path. Each implementation handles one family of tracks
/// (local files, Jellyfin items, …); a routing resolver composes them. Keeping
/// resolution out of the engine adapter means remote URL minting - and the
/// secrets it weaves in - never lives in the audio layer.
abstract interface class PlayableUriResolver {
  /// Whether this resolver can produce a URI for [track].
  bool handles(Track track);

  /// Resolves [track] to a playable URI and its source, or throws a
  /// [PlaybackResolutionException] with a friendly, secret-free message.
  Future<ResolvedPlayable> resolve(Track track);
}

/// Runs a remote resolver's session check and its stream minting at the same
/// time, and returns what [mint] returned.
///
/// The two are independent requests to the same server, so sending them one
/// after the other only made every remote track wait an extra round trip
/// before the engine got its URL. [checkSession]'s failure still wins when
/// both fail, so a rejected session reads as one exactly as it did when it ran
/// first; [mint]'s outcome is let go of then, and never waited for.
Future<T> sessionCheckedWhileMinting<T>(
  Future<void> Function() checkSession,
  Future<T> Function() mint,
) async {
  // Its failure can land before the session check is through, while nothing
  // awaits it yet; it is still delivered to the await below.
  final Future<T> minting = mint()..ignore();
  await checkSession();
  return minting;
}
