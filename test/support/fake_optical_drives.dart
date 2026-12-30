import 'dart:async';

import 'package:linthra/core/models/audio_cd.dart';
import 'package:linthra/core/models/optical_media.dart';
import 'package:linthra/core/services/optical/audio_cd_toc_service.dart';
import 'package:linthra/core/services/optical/cdrom_toc_source.dart';
import 'package:linthra/core/services/optical/optical_media_service.dart';
import 'package:linthra/core/services/optical/rust_audio_cd.dart';

/// CD drives whose discs a test puts in and takes out.
class FakeOpticalDrives implements OpticalMediaService, AudioCdTrackOpener {
  final Map<String, AudioCdDisc?> discs = <String, AudioCdDisc?>{};

  /// What a drive has trouble with, whatever is in it.
  final Map<String, CdromTocFailure> trouble = <String, CdromTocFailure>{};

  /// The drives whose disc was read, once for each time.
  final List<String> reads = <String>[];

  /// `device disc/track`, for each track the player asked for.
  final List<String> opened = <String>[];

  /// Holds back every read until it completes.
  Completer<void>? holdsReads;

  final StreamController<OpticalMediaSnapshot> _changes =
      StreamController<OpticalMediaSnapshot>.broadcast(sync: true);

  void insert(AudioCdDisc disc) {
    discs[disc.driveId] = disc;
    _changes.add(_now);
  }

  void eject([String drive = '/dev/sr0']) {
    discs[drive] = null;
    _changes.add(_now);
  }

  OpticalMediaSnapshot get _now => OpticalMediaSnapshot(
        availability: OpticalMediaAvailability.supported,
        drives: <OpticalDrive>[
          for (final MapEntry<String, AudioCdDisc?> drive in discs.entries)
            OpticalDrive(
              id: drive.key,
              disc: drive.value == null
                  ? OpticalDiscState.empty
                  : OpticalDiscState.audioCd,
            ),
        ],
      );

  @override
  bool get isSupported => true;

  @override
  Stream<OpticalMediaSnapshot> get changes => _changes.stream;

  @override
  Future<OpticalMediaSnapshot> inspect() async => _now;

  @override
  Future<void> dispose() => _changes.close();

  /// What the page reads the disc with.
  AudioCdTocService get contents => _Contents(this);

  @override
  Future<Uri> openTrack({
    required String deviceNode,
    required String discId,
    required int number,
  }) async {
    opened.add('$deviceNode $discId/$number');
    final CdromTocFailure? failure = trouble[deviceNode];
    if (failure != null) throw CdromTocException(failure);
    final AudioCdDisc? disc = discs[deviceNode];
    if (disc == null) throw const CdromTocException(CdromTocFailure.noDisc);
    if (disc.discId != discId) {
      throw const CdromTocException(CdromTocFailure.discChanged);
    }
    return Uri.parse('http://127.0.0.1:4/$number/track.wav');
  }
}

class _Contents implements AudioCdTocService {
  _Contents(this._drives);

  final FakeOpticalDrives _drives;

  @override
  bool get isSupported => true;

  @override
  Future<AudioCdInspection> inspect(OpticalDrive drive) async {
    _drives.reads.add(drive.id);
    final AudioCdDisc? disc = _drives.discs[drive.id];
    await _drives.holdsReads?.future;
    if (_drives.trouble[drive.id] != null) {
      return const AudioCdInspection.unreadable();
    }
    return disc == null
        ? const AudioCdInspection.noDisc()
        : AudioCdInspection.success(disc);
  }
}

/// A disc of [seconds] long tracks. [titles] are its CD-Text.
AudioCdDisc audioCd(
  String discId, {
  String drive = '/dev/sr0',
  String? title,
  String? artist,
  List<int> seconds = const <int>[200, 185, 240],
  List<String> titles = const <String>[],
}) {
  int start = 0;
  return AudioCdDisc(
    driveId: drive,
    discId: discId,
    title: title,
    artist: artist,
    tracks: <AudioCdTrack>[
      for (int i = 0; i < seconds.length; i++)
        AudioCdTrack(
          number: i + 1,
          startFrame: (start += seconds[i] * 75) - seconds[i] * 75,
          frameCount: seconds[i] * 75,
          title: i < titles.length ? titles[i] : null,
          artist: artist,
        ),
    ],
  );
}
