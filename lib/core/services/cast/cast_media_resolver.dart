import '../../models/cast_media.dart';
import '../../models/track.dart';

/// Why resolving a [Track] into castable media failed.
enum CastMediaErrorKind {
  /// No signed-in account backs this track's source (e.g. a Jellyfin track but
  /// no Jellyfin session), so a reachable URL can't be minted.
  notSignedIn,

  /// The source was reachable/authorized, but no castable URL is available for
  /// this track right now (server error, expired session, non-audio response…).
  unavailable,
}

/// Why a [Track] couldn't be resolved into a [CastMedia]. Carries no message:
/// the UI words the failure, and an address or a login has no way in here.
class CastMediaException implements Exception {
  const CastMediaException(this.kind);

  final CastMediaErrorKind kind;

  @override
  String toString() => 'CastMediaException(${kind.name})';
}

/// Resolves a [Track] into [CastMedia] on demand, at cast time.
///
/// This is the cast-side counterpart to `PlayableUriResolver`: that one yields a
/// `file://`/`content://`/`https://` URI for the on-device audio engine, while
/// this one yields only a server's URL, for the agent to fetch and pass on.
/// [canCast] is false for on-device files, so the caller can say so instead of
/// trying.
abstract interface class CastMediaResolver {
  /// Whether [track] could be cast at all (i.e. has a network source). False
  /// for purely on-device files.
  bool canCast(Track track);

  /// Resolves [track] into castable media, minting any token-bearing URL on
  /// demand, or throws a [CastMediaException]. Only call when [canCast] is
  /// true.
  Future<CastMedia> resolve(Track track);
}
