import '../../models/audio_cd.dart';
import '../../models/track.dart';

/// The tracks of an audio CD as the player's own [Track]s.
///
/// They are played and queued like any song, and never enter the library: a
/// disc is borrowed from the drive, not owned by Linthra.
abstract final class AudioCdTrackMapper {
  /// `cdda:<disc id>/<track number>`. The disc and not the drive, so a queued
  /// song never plays from another disc that was put in the same drive, and
  /// plays again once its own is back, in any drive.
  static const String uriScheme = 'cdda:';

  static bool isOnDisc(String uri) => uri.startsWith(uriScheme);

  /// [disc]'s tracks in its order. What the disc doesn't name is called
  /// [untitledDisc], and what [untitledTrack] makes of its number.
  ///
  /// None for a disc without an id: nothing could tell it from another.
  static List<Track> tracksOf(
    AudioCdDisc disc, {
    required String untitledDisc,
    required String Function(int number) untitledTrack,
  }) {
    final String? discId = disc.discId;
    if (discId == null) return const <Track>[];
    return <Track>[
      for (final AudioCdTrack track in disc.tracks)
        Track(
          id: '$discId/${track.number}',
          uri: '$uriScheme$discId/${track.number}',
          title: track.title ?? untitledTrack(track.number),
          artistName: track.artist ?? disc.artist,
          albumName: disc.title ?? untitledDisc,
          albumArtistName: disc.artist,
          trackNumber: track.number,
          duration: track.duration,
        ),
    ];
  }

  /// The disc and the track [uri] names, or null when it names none.
  static ({String discId, int number})? parse(String uri) {
    if (!isOnDisc(uri)) return null;
    final int slash = uri.lastIndexOf('/');
    if (slash <= uriScheme.length) return null;
    final int? number = int.tryParse(uri.substring(slash + 1));
    if (number == null || number < 1 || number > 99) return null;
    return (discId: uri.substring(uriScheme.length, slash), number: number);
  }
}
