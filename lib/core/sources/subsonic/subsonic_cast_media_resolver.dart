import '../../models/cast_media.dart';
import '../../models/subsonic_session.dart';
import '../../models/track.dart';
import '../../services/cast/cast_media_resolver.dart';
import '../../services/playback_diagnostics.dart';
import 'subsonic_artwork.dart';
import 'subsonic_exception.dart';
import 'subsonic_stream_source.dart';
import 'subsonic_track_mapper.dart';

/// Resolves Subsonic/Navidrome tracks into [CastMedia] for the Cast agent.
///
/// Reuses the same [SubsonicStreamSource] seam the audio engine's resolver uses
/// ([SubsonicStreamSource.verifyReachable] then
/// [SubsonicStreamSource.resolvePlayableUri]), so the cast URL is minted on
/// demand at cast time, with the salt+token woven in by the source and never
/// stored on the track or in the catalog. The cover's address is minted the same
/// way. The agent fetches both on this phone; the receiver gets neither.
///
/// The minted URLs are placed only on the returned [CastMedia], which is handed
/// straight to the cast session and never logged or persisted. The only thing
/// logged here is the secret-free [PlaybackDiagnostics] line.
class SubsonicCastMediaResolver implements CastMediaResolver {
  const SubsonicCastMediaResolver(this._source, {this.session});

  /// Supplies the current signed-in source, or `null` when not connected.
  final SubsonicStreamSource? Function() _source;

  /// Supplies the session covers are loaded with. Without one a track is cast
  /// without its cover.
  final SubsonicSession? Function()? session;

  /// How large a cover to ask for (px): sharp on a TV, and quick to load.
  static const int _coverSize = 800;

  /// A best-effort MIME hint for the receiver. The stream serves a broadly
  /// compatible audio format; an exact per-track content type is a follow-up.
  static const String _defaultContentType = 'audio/mpeg';

  @override
  bool canCast(Track track) =>
      track.uri.startsWith(SubsonicTrackMapper.uriScheme);

  @override
  Future<CastMedia> resolve(Track track) async {
    final SubsonicStreamSource? source = _source();
    if (source == null) {
      throw const CastMediaException(CastMediaErrorKind.notSignedIn);
    }

    final Uri? uri;
    try {
      await source.verifyReachable();
      uri = await source.resolvePlayableUri(track);
    } on SubsonicException catch (error) {
      throw _mapFailure(error);
    }
    if (uri == null) {
      throw const CastMediaException(CastMediaErrorKind.unavailable);
    }

    // Secret-free: the diagnostics API cannot carry the credential or full URL.
    PlaybackDiagnostics.resolved(
      source: 'subsonicCast',
      resolver: 'SubsonicCastMediaResolver',
      itemId: track.id,
    );

    return CastMedia(
      url: uri,
      contentType: _defaultContentType,
      title: track.title,
      artist: track.artistName,
      album: track.albumName,
      duration: track.duration > Duration.zero ? track.duration : null,
      artworkUrl: _cover(track.artworkUri),
    );
  }

  Uri? _cover(Uri? reference) {
    final SubsonicSession? session = this.session?.call();
    if (reference == null || session == null) return null;
    return SubsonicArtwork.resolve(reference, session, size: _coverSize);
  }

  /// Maps a Subsonic failure to a cast error. A rejected session is worth
  /// telling apart ("sign in again"); everything else comes down to "couldn't
  /// cast".
  CastMediaException _mapFailure(SubsonicException error) {
    switch (error.kind) {
      case SubsonicErrorKind.unauthorized:
        return const CastMediaException(CastMediaErrorKind.notSignedIn);
      case SubsonicErrorKind.notSubsonic:
      case SubsonicErrorKind.streamUnavailable:
      case SubsonicErrorKind.unsupportedResponse:
      case SubsonicErrorKind.notReachable:
      case SubsonicErrorKind.cleartextBlocked:
      case SubsonicErrorKind.insecureConnection:
      case SubsonicErrorKind.serverError:
      case SubsonicErrorKind.invalidUrl:
      case SubsonicErrorKind.unexpected:
        return const CastMediaException(CastMediaErrorKind.unavailable);
    }
  }
}
