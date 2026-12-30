import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models/audio_cd.dart';
import '../../core/models/optical_media.dart';
import '../../core/services/optical/optical_media_service.dart';
import '../../data/repositories/optical_media_provider.dart';

/// Which CD drives there are and what is in them, now and as it changes.
///
/// The drive isn't touched for it: UDisks2 knows already.
final opticalMediaProvider = StreamProvider<OpticalMediaSnapshot>((ref) {
  final OpticalMediaService service = ref.watch(opticalMediaServiceProvider);
  final StreamController<OpticalMediaSnapshot> snapshots =
      StreamController<OpticalMediaSnapshot>();
  bool changed = false;
  final StreamSubscription<OpticalMediaSnapshot> changes =
      service.changes.listen((OpticalMediaSnapshot snapshot) {
    changed = true;
    snapshots.add(snapshot);
  });
  unawaited(service.inspect().then((OpticalMediaSnapshot first) {
    // A change that came in meanwhile is newer than this look.
    if (!changed && !snapshots.isClosed) snapshots.add(first);
  }));
  ref.onDispose(() {
    unawaited(changes.cancel());
    unawaited(snapshots.close());
  });
  return snapshots.stream;
});

/// The drives with an audio CD in them.
final audioCdDrivesProvider = Provider<List<OpticalDrive>>(
  (ref) =>
      ref.watch(opticalMediaProvider).valueOrNull?.audioCdDrives.toList() ??
      const <OpticalDrive>[],
);

/// What is on the audio CD in the drive with this id.
///
/// The disc is read once, when it is first shown, and again when the drive
/// gets another one. Nothing else spins it up.
final audioCdProvider = FutureProvider.family<AudioCdInspection, String>(
  (ref, String driveId) async {
    final OpticalDrive? drive = ref.watch(
      opticalMediaProvider.select(
        (AsyncValue<OpticalMediaSnapshot> found) => found.valueOrNull?.drives
            .where((OpticalDrive drive) => drive.id == driveId)
            .firstOrNull,
      ),
    );
    return switch (drive?.disc) {
      null => const AudioCdInspection.driveUnavailable(),
      OpticalDiscState.empty => const AudioCdInspection.noDisc(),
      OpticalDiscState.otherMedia => const AudioCdInspection.notAudioCd(),
      OpticalDiscState.audioCd =>
        ref.watch(audioCdTocServiceProvider).inspect(drive!),
    };
  },
);
