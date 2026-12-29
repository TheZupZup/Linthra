import '../../models/cast_media.dart';
import '../../models/track.dart';
import '../../native/api/cast.dart';
import '../../services/cast/cast_media_resolver.dart';
import '../../services/local_network/local_network_access.dart';
import 'webdav_artwork.dart';
import 'webdav_client.dart';
import 'webdav_exception.dart';
import 'webdav_track_mapper.dart';

/// Resolves WebDAV songs for the Cast agent.
///
/// The addresses are the ones the player on this device gets (see
/// `WebDavPlayableUriResolver`): the agent fetches the song from there and
/// passes it on under an address of its own. So casting needs the password in
/// no address, and the agent doesn't learn it either.
class WebDavCastMediaResolver implements CastMediaResolver {
  const WebDavCastMediaResolver(this._client);

  /// The connected server, or null while there is none.
  final WebDavClient? Function() _client;

  /// The server sends files as they are, so only what a device can play.
  @override
  bool canCast(Track track) =>
      track.uri.startsWith(WebDavTrackMapper.uriScheme) &&
      castTypeOf(file: track.uri) != null;

  @override
  Future<CastMedia> resolve(Track track) async {
    final WebDavClient? client = _client();
    if (client == null) {
      throw const CastMediaException(CastMediaErrorKind.notSignedIn);
    }
    final String? contentType = castTypeOf(file: track.uri);
    if (contentType == null) {
      throw const CastMediaException(CastMediaErrorKind.unavailable);
    }
    final Uri url;
    try {
      url = await client.openSong(
        track.uri.substring(WebDavTrackMapper.uriScheme.length),
      );
    } on WebDavException catch (error) {
      throw CastMediaException(
        error.needsSignIn
            ? CastMediaErrorKind.notSignedIn
            : CastMediaErrorKind.unavailable,
      );
    } on LocalNetworkBlockedException {
      throw const CastMediaException(CastMediaErrorKind.unavailable);
    }
    final Uri? cover = track.artworkUri;
    return CastMedia(
      url: url,
      contentType: contentType,
      title: track.title,
      artist: track.artistName,
      album: track.albumName,
      duration: track.duration > Duration.zero ? track.duration : null,
      artworkUrl: cover == null
          ? null
          : WebDavArtwork.resolve(cover, client)?.removeFragment(),
    );
  }
}
