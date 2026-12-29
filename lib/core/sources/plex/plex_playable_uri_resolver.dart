import '../../models/playback_failure.dart';
import '../../models/playback_source.dart';
import '../../models/track.dart';
import '../../services/playable_uri_resolver.dart';
import '../../services/stream_quality_service.dart';
import 'plex_exception.dart';
import 'plex_stream_source.dart';
import 'plex_track_mapper.dart';

/// Resolves Plex tracks to authenticated streaming URLs at play time.
///
/// The `X-Plex-Token` is woven into the URL here, on demand by the
/// [PlexStreamSource], and never stored on the track or in the catalog - a
/// Plex stream URL carries the token in its **query**, so persisting one would
/// persist the credential (see docs/servers/plex.md → Token safety rules). Before
/// minting, this verifies the session is still valid and the server reachable,
/// so the player can show a precise, friendly error instead of an opaque
/// audio-engine failure. The minted URL is returned to the controller and
/// handed to the engine - never logged, never placed in [Track].
///
/// The current signed-in source is read through a getter so signing in or out
/// is reflected without rebuilding the controller; with no Plex session every
/// `plex:` track resolves to a friendly "not signed in" - recognized, but
/// unavailable. The resolver depends only on the narrow [PlexStreamSource],
/// never on Riverpod or HTTP.
class PlexPlayableUriResolver implements PlayableUriResolver {
  const PlexPlayableUriResolver(this._source, {this.quality});

  /// Supplies the current signed-in source, or `null` when not connected.
  final PlexStreamSource? Function() _source;

  /// Picks how much data each song may take. Null always plays the original.
  final StreamQualityService? quality;

  @override
  bool handles(Track track) => track.uri.startsWith(PlexTrackMapper.uriScheme);

  @override
  Future<ResolvedPlayable> resolve(Track track) async {
    final PlexStreamSource? source = _source();
    if (source == null) {
      throw const PlaybackResolutionException(
        'Connect to your Plex server in Settings before streaming this track.',
        reason: PlaybackFailureReason.plexSignIn,
        kind: PlaybackResolutionErrorKind.notSignedIn,
      );
    }

    // Confirm the session still works while minting the stream URL. Both can
    // throw a typed [PlexException], which becomes a precise, secret-free
    // message rather than the engine's opaque "couldn't play".
    final AdaptiveStream? stream;
    try {
      stream = await sessionCheckedWhileMinting(
        source.verifyReachable,
        () => _mint(source, track),
      );
    } on PlexException catch (error) {
      throw _mapFailure(error);
    }

    if (stream == null) {
      // A null is precise, not vague: the lookup *succeeded* but the item
      // carries no Part - there is no file to play - so say that instead of a generic "couldn't
      // stream" that reads like a network failure.
      throw const PlaybackResolutionException(
        'This track has no playable file on your Plex server.',
        reason: PlaybackFailureReason.plexNoFile,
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

  Future<AdaptiveStream?> _mint(PlexStreamSource source, Track track) async {
    final StreamQualityService? quality = this.quality;
    if (quality != null && source is AdaptiveStreamSource) {
      return (source as AdaptiveStreamSource).resolveStream(track, quality);
    }
    final Uri? uri = await source.resolvePlayableUri(track);
    return uri == null ? null : AdaptiveStream(uri);
  }

  /// Maps a Plex failure to a friendly, secret-free playback error. Branches
  /// on [PlexErrorKind] so wording can change without breaking it, and so a
  /// new kind is a compile error here rather than a silent generic message.
  PlaybackResolutionException _mapFailure(PlexException error) {
    switch (error.kind) {
      case PlexErrorKind.unauthorized:
        // Plex has no sign-in here - the user pastes a token - so steer to the
        // connect flow, matching the Settings/sync wording.
        return const PlaybackResolutionException(
          'Your Plex session was rejected by the server. Connect again in '
          'Settings with a new token.',
          reason: PlaybackFailureReason.plexSessionRejected,
          kind: PlaybackResolutionErrorKind.sessionExpired,
        );
      case PlexErrorKind.notPlex:
        return const PlaybackResolutionException(
          'Your server returned a web page instead of audio. Check your '
          'reverse proxy / server address.',
          reason: PlaybackFailureReason.plexWebPage,
          kind: PlaybackResolutionErrorKind.serverReturnedWebPage,
        );
      case PlexErrorKind.notFound:
        return const PlaybackResolutionException(
          "This track isn't available from your Plex server right now.",
          reason: PlaybackFailureReason.plexUnavailable,
          kind: PlaybackResolutionErrorKind.streamUnavailable,
        );
      case PlexErrorKind.unsupportedResponse:
        return const PlaybackResolutionException(
          'Your Plex server returned a response Linthra could not use. '
          'It may be running an unsupported version.',
          reason: PlaybackFailureReason.plexUnsupported,
          kind: PlaybackResolutionErrorKind.invalidStream,
        );
      case PlexErrorKind.notReachable:
      case PlexErrorKind.serverError:
        return const PlaybackResolutionException(
          "Couldn't reach your Plex server.",
          reason: PlaybackFailureReason.plexUnreachable,
          kind: PlaybackResolutionErrorKind.serverUnreachable,
        );
      case PlexErrorKind.invalidUrl:
      case PlexErrorKind.unexpected:
        return const PlaybackResolutionException(
          "Couldn't stream this track.",
          reason: PlaybackFailureReason.cantStream,
          kind: PlaybackResolutionErrorKind.streamUnavailable,
        );
    }
  }
}
