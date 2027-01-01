import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/platform/host_platform.dart';
import '../../core/services/audio_decoder_service.dart';

/// Null where there is no decoder to choose.
final audioDecoderServiceProvider =
    Provider<AudioDecoderService?>((ref) => null);

/// Production binding, applied in `createApplicationContainer`.
final platformAudioDecoderServiceOverride =
    audioDecoderServiceProvider.overrideWithValue(
  HostPlatform.current == HostPlatform.android
      ? const AndroidAudioDecoderService()
      : null,
);
