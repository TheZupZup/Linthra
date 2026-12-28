import '../../models/playback_failure.dart';
import '../../models/playback_source.dart';
import '../../models/track.dart';
import '../../services/playable_uri_resolver.dart';
import '../../services/stream_quality_service.dart';
import 'subsonic_exception.dart';
import 'subsonic_stream_source.dart';
import 'subsonic_track_mapper.dart';

/// Resolves Subsonic/Navidrome tracks to authenticated streaming URLs at play
/// time.
///
/// The salt+token is woven into the URL here, on demand by the
/// [SubsonicStreamSource], and never stored on the track or in the catalog.
/// Alongside minting, this verifies the session is still valid and the server
/// reachable, so the player can show a precise, friendly error instead of an
/// opaque audio-engine failure. The minted URL is returned to the controller
/// and handed to the engine - never logged, never placed in [Track].
///
/// The current signed-in source is read through a getter so signing in or out
/// is reflected without rebuilding the controller; the resolver depends only on
/// the narrow [SubsonicStreamSource], never on Riverpod or HTTP.
class SubsonicPlayableUriResolver implements PlayableUriResolver {
  const SubsonicPlayableUriResolver(this._source, {this.quality});

  /// Supplies the current signed-in source, or `null` when not connected.
  final SubsonicStreamSource? Function() _source;

  /// Picks how much data each song may take. Null always plays the original.
  final StreamQualityService? quality;

  @override
  bool handles(Track track) =>
      track.uri.startsWith(SubsonicTrackMapper.uriScheme);

  @override
  Future<ResolvedPlayable> resolve(Track track) async {
    final SubsonicStreamSource? source = _source();
    if (source == null) {
      throw const PlaybackResolutionException(
        'Sign in to your Subsonic/Navidrome server before streaming this track.',
        reason: PlaybackFailureReason.subsonicSignIn,
        kind: PlaybackResolutionErrorKind.notSignedIn,
      );
    }

    final AdaptiveStream? stream;
    try {
      stream = await sessionCheckedWhileMinting(
        source.verifyReachable,
        () => _mint(source, track),
      );
    } on SubsonicException catch (error) {
      throw _mapFailure(error);
    }

    if (stream == null) {
      throw const PlaybackResolutionException(
        "Couldn't stream this track.",
        reason: PlaybackFailureReason.cantStream,
        kind: PlaybackResolutionErrorKind.streamUnavailable,
      );
    }
    return ResolvedPlayable(
      stream.uri,
      PlaybackSource.streamingDirect,
      stream: stream.stream,
      provisional: stream.provisional,
    );
  }

  Future<AdaptiveStream?> _mint(
      SubsonicStreamSource source, Track track) async {
    final StreamQualityService? quality = this.quality;
    if (quality != null && source is AdaptiveStreamSource) {
      return (source as AdaptiveStreamSource).resolveStream(track, quality);
    }
    final Uri? uri = await source.resolvePlayableUri(track);
    return uri == null ? null : AdaptiveStream(uri);
  }

  /// Maps a Subsonic failure to a friendly, secret-free playback error. Branches
  /// on [SubsonicErrorKind] so wording can change without breaking it, and so a
  /// new kind is a compile error here rather than a silent generic message.
  PlaybackResolutionException _mapFailure(SubsonicException error) {
    switch (error.kind) {
      case SubsonicErrorKind.unauthorized:
        return const PlaybackResolutionException(
          'Your Subsonic session was rejected. Sign in again.',
          reason: PlaybackFailureReason.subsonicSessionRejected,
          kind: PlaybackResolutionErrorKind.sessionExpired,
        );
      case SubsonicErrorKind.notSubsonic:
        return const PlaybackResolutionException(
          'Your server returned a web page instead of audio. Check your '
          'reverse proxy / Cloudflare access.',
          reason: PlaybackFailureReason.subsonicWebPage,
          kind: PlaybackResolutionErrorKind.serverReturnedWebPage,
        );
      case SubsonicErrorKind.streamUnavailable:
        return const PlaybackResolutionException(
          "This track isn't available from your server right now.",
          reason: PlaybackFailureReason.subsonicUnavailable,
          kind: PlaybackResolutionErrorKind.streamUnavailable,
        );
      case SubsonicErrorKind.unsupportedResponse:
        return const PlaybackResolutionException(
          'Your music server returned a response Linthra could not use. '
          'It may be running an unsupported version.',
          reason: PlaybackFailureReason.subsonicUnsupported,
          kind: PlaybackResolutionErrorKind.invalidStream,
        );
      case SubsonicErrorKind.notReachable:
      case SubsonicErrorKind.serverError:
        return const PlaybackResolutionException(
          "Couldn't reach your music server.",
          reason: PlaybackFailureReason.couldntReachServer,
          kind: PlaybackResolutionErrorKind.serverUnreachable,
        );
      case SubsonicErrorKind.cleartextBlocked:
      case SubsonicErrorKind.insecureConnection:
        return const PlaybackResolutionException(
          "Couldn't make a secure connection to your music server.",
          reason: PlaybackFailureReason.secureConnectionFailed,
          kind: PlaybackResolutionErrorKind.serverUnreachable,
        );
      case SubsonicErrorKind.invalidUrl:
      case SubsonicErrorKind.unexpected:
        return const PlaybackResolutionException(
          "Couldn't stream this track.",
          reason: PlaybackFailureReason.cantStream,
          kind: PlaybackResolutionErrorKind.streamUnavailable,
        );
    }
  }
}
