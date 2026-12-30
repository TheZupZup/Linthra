import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/lifecycle/async_disposal_registry.dart';
import '../../core/services/optical/audio_cd_toc_service.dart';
import '../../core/services/optical/optical_media_service.dart';
import '../../core/services/optical/platform_audio_cd_toc_service.dart';
import '../../core/services/optical/platform_optical_media_service.dart';
import '../../core/services/optical/rust_audio_cd.dart';
import '../../core/services/optical/unsupported_audio_cd_toc_service.dart';
import '../../core/services/optical/unsupported_optical_media_service.dart';

/// Which CD drives there are, and what is in them.
///
/// No drive at all by default, so no test opens the system bus. The running
/// app overrides these with [platformOpticalMediaOverrides].
final opticalMediaServiceProvider = Provider<OpticalMediaService>(
  (ref) => const UnsupportedOpticalMediaService(),
);

/// Reads what is on an audio CD.
final audioCdTocServiceProvider = Provider<AudioCdTocService>(
  (ref) => const UnsupportedAudioCdTocService(),
);

/// Opens the tracks of an audio CD for the player.
final audioCdTrackOpenerProvider = Provider<AudioCdTrackOpener>(
  (ref) => RustAudioCd(),
);

/// The real drives on Linux, and none on every other platform.
final List<Override> platformOpticalMediaOverrides = <Override>[
  opticalMediaServiceProvider.overrideWith((ref) {
    final PlatformOpticalMediaService service = PlatformOpticalMediaService();
    ref.onDisposeAsync(service.dispose);
    return service;
  }),
  audioCdTocServiceProvider.overrideWith((ref) => PlatformAudioCdTocService()),
];
