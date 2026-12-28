import '../../models/playback_failure.dart';
import '../../models/playback_source.dart';
import '../../models/track.dart';
import '../../services/playable_uri_resolver.dart';
import '../../services/stream_quality_service.dart';
import 'jellyfin_exception.dart';
import 'jellyfin_stream_source.dart';
import 'jellyfin_track_mapper.dart';

/// Resolves Jellyfin tracks to authenticated streaming URLs at play time.
///
/// The token is woven into the URL here, on demand by the
/// [JellyfinStreamSource], and never stored on the track or in the catalog.
/// Alongside minting, this verifies the session is still valid and the server
/// reachable, so the player can show a precise, friendly error (expired session
/// vs. unreachable server) instead of an opaque audio-engine failure. The
/// minted URL is returned to the controller and handed to the engine - it is
/// never logged, never placed in [Track], and never put into player state.
///
/// The current signed-in source is read through a getter so signing in or out
/// is reflected without rebuilding the controller; the resolver depends only on
/// the narrow [JellyfinStreamSource], never on Riverpod or HTTP.
class JellyfinPlayableUriResolver implements PlayableUriResolver {
  const JellyfinPlayableUriResolver(this._source, {this.quality});

  /// Supplies the current signed-in source, or `null` when not connected.
  final JellyfinStreamSource? Function() _source;

  /// Picks how much data each song may take. Null always plays the original.
  final StreamQualityService? quality;

  @override
  bool handles(Track track) =>
      track.uri.startsWith(JellyfinTrackMapper.uriScheme);

  @override
  Future<ResolvedPlayable> resolve(Track track) async {
    final JellyfinStreamSource? source = _source();
    if (source == null) {
      throw const PlaybackResolutionException(
        'Sign in to Jellyfin before streaming this track.',
        reason: PlaybackFailureReason.jellyfinSignIn,
        kind: PlaybackResolutionErrorKind.notSignedIn,
      );
    }

    // Confirm the session still works while minting and probing the stream
    // URL. Both can throw a typed [JellyfinException], which becomes a
    // precise, secret-free message rather than the engine's opaque "couldn't
    // play".
    final AdaptiveStream? stream;
    try {
      stream = await sessionCheckedWhileMinting(
        source.verifyReachable,
        () => _mint(source, track),
      );
    } on JellyfinException catch (error) {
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
      JellyfinStreamSource source, Track track) async {
    final StreamQualityService? quality = this.quality;
    if (quality != null && source is AdaptiveStreamSource) {
      return (source as AdaptiveStreamSource).resolveStream(track, quality);
    }
    final Uri? uri = await source.resolvePlayableUri(track);
    return uri == null ? null : AdaptiveStream(uri);
  }

  /// Maps a Jellyfin failure (from the session check or the stream probe) to a
  /// friendly, secret-free playback error. Branches on [JellyfinErrorKind] so
  /// wording can change without breaking it, and so a new kind is a compile
  /// error here rather than a silent generic message.
  PlaybackResolutionException _mapFailure(JellyfinException error) {
    switch (error.kind) {
      case JellyfinErrorKind.unauthorized:
        return const PlaybackResolutionException(
          'Your Jellyfin session expired. Sign in again.',
          reason: PlaybackFailureReason.jellyfinSessionExpired,
          kind: PlaybackResolutionErrorKind.sessionExpired,
        );
      case JellyfinErrorKind.webPage:
      case JellyfinErrorKind.notJellyfin:
        return const PlaybackResolutionException(
          'Your server returned a web page instead of audio. Check '
          'Cloudflare/Jellyfin access.',
          reason: PlaybackFailureReason.jellyfinWebPage,
          kind: PlaybackResolutionErrorKind.serverReturnedWebPage,
        );
      case JellyfinErrorKind.notAudioStream:
        return const PlaybackResolutionException(
          'Jellyfin did not return an audio stream.',
          reason: PlaybackFailureReason.jellyfinNoStream,
          kind: PlaybackResolutionErrorKind.invalidStream,
        );
      case JellyfinErrorKind.unsupportedResponse:
        return const PlaybackResolutionException(
          'Your Jellyfin server returned a response Linthra could not use. '
          'It may be running an unsupported version.',
          reason: PlaybackFailureReason.jellyfinUnsupported,
          kind: PlaybackResolutionErrorKind.invalidStream,
        );
      case JellyfinErrorKind.streamUnavailable:
        return const PlaybackResolutionException(
          "This track isn't available to stream from your server right now.",
          reason: PlaybackFailureReason.jellyfinUnavailable,
          kind: PlaybackResolutionErrorKind.streamUnavailable,
        );
      case JellyfinErrorKind.notReachable:
      case JellyfinErrorKind.serverError:
        return const PlaybackResolutionException(
          "Couldn't reach your Jellyfin server.",
          reason: PlaybackFailureReason.jellyfinUnreachable,
          kind: PlaybackResolutionErrorKind.serverUnreachable,
        );
      case JellyfinErrorKind.invalidUrl:
      case JellyfinErrorKind.unexpected:
        return const PlaybackResolutionException(
          "Couldn't stream this track.",
          reason: PlaybackFailureReason.cantStream,
          kind: PlaybackResolutionErrorKind.streamUnavailable,
        );
    }
  }
}
