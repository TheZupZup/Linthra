import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/services/android_audio_quality_probe.dart';
import '../../core/services/audio_quality_probe.dart';
import '../../core/services/media_kit_audio_quality_probe.dart';

/// The seam Now Playing asks the engine's audio quality through.
///
/// Defaults to the unavailable probe, so tests never touch libmpv and every
/// platform without a readable engine hides the setting. The Linux build
/// applies [mediaKitAudioQualityProbeOverride] and the Android build
/// [androidAudioQualityProbeOverride].
final audioQualityProbeProvider = Provider<AudioQualityProbe>(
  (ref) => const UnavailableAudioQualityProbe(),
);

/// Production binding for Linux, applied by `productionApplicationOverrides`.
final mediaKitAudioQualityProbeOverride =
    audioQualityProbeProvider.overrideWithValue(
  MediaKitAudioQualityProbe(),
);

/// Production binding for Android: the format ExoPlayer announced, read
/// through the vendored just_audio.
final androidAudioQualityProbeOverride =
    audioQualityProbeProvider.overrideWith((ref) => AndroidAudioQualityProbe());
