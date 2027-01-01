import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/platform/host_platform.dart';
import '../../core/services/audio_backend_service.dart';

/// Null where there is no sound system to choose, and in tests, so those never
/// load libmpv.
final audioBackendServiceProvider =
    Provider<AudioBackendService?>((ref) => null);

/// Production binding, applied in `createApplicationContainer`.
final platformAudioBackendServiceOverride =
    audioBackendServiceProvider.overrideWithValue(
  HostPlatform.current == HostPlatform.linux
      ? const LinuxAudioBackendService()
      : null,
);
