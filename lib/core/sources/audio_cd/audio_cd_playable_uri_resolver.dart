import '../../models/optical_media.dart';
import '../../models/playback_failure.dart';
import '../../models/playback_source.dart';
import '../../models/track.dart';
import '../../services/optical/cdrom_toc_source.dart';
import '../../services/optical/optical_media_service.dart';
import '../../services/optical/rust_audio_cd.dart';
import '../../services/playable_uri_resolver.dart';
import 'audio_cd_track_mapper.dart';

/// Resolves a track of an audio CD to an address on this device, where the
/// Rust core reads it from the drive (native/linthra_core/src/optical/).
///
/// Every drive with an audio CD in it is asked for the track's own disc.
class AudioCdPlayableUriResolver implements PlayableUriResolver {
  const AudioCdPlayableUriResolver(this._drives, this._disc);

  final OpticalMediaService Function() _drives;
  final AudioCdTrackOpener Function() _disc;

  /// Said when the drive has trouble with a disc that is there.
  static const PlaybackResolutionException unreadable =
      PlaybackResolutionException(
    "Linthra couldn't read this CD. It may be scratched or dirty, or the drive "
    'may need another try.',
    reason: PlaybackFailureReason.discUnreadable,
    kind: PlaybackResolutionErrorKind.localFileMissing,
  );

  static const PlaybackResolutionException missing =
      PlaybackResolutionException(
    "This song is on a CD that isn't in the drive. Put the disc back in, then "
    'try again.',
    reason: PlaybackFailureReason.discMissing,
    kind: PlaybackResolutionErrorKind.localFileMissing,
  );

  @override
  bool handles(Track track) => AudioCdTrackMapper.isOnDisc(track.uri);

  @override
  Future<ResolvedPlayable> resolve(Track track) async {
    final ({String discId, int number})? wanted =
        AudioCdTrackMapper.parse(track.uri);
    if (wanted == null) throw missing;
    bool hadTrouble = false;
    final OpticalMediaSnapshot found = await _drives().inspect();
    for (final OpticalDrive drive in found.audioCdDrives) {
      try {
        final Uri uri = await _disc().openTrack(
          deviceNode: drive.id,
          discId: wanted.discId,
          number: wanted.number,
        );
        return ResolvedPlayable(uri, PlaybackSource.audioCd);
      } on CdromTocException catch (error) {
        hadTrouble |= switch (error.failure) {
          CdromTocFailure.unreadable ||
          CdromTocFailure.permissionDenied =>
            true,
          CdromTocFailure.noDisc ||
          CdromTocFailure.discChanged ||
          CdromTocFailure.driveUnavailable ||
          CdromTocFailure.unsupported =>
            false,
        };
      }
    }
    throw hadTrouble ? unreadable : missing;
  }
}
