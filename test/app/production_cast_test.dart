import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linthra/app/application_container.dart';
import 'package:linthra/core/models/cast_state.dart';
import 'package:linthra/core/models/theme_mode_preference.dart';
import 'package:linthra/core/platform/host_platform.dart';
import 'package:linthra/core/services/cast/agent_cast_transport.dart';
import 'package:linthra/core/services/cast/bonsoir_cast_discovery.dart';
import 'package:linthra/core/services/cast/cast_receiver_pinning.dart';
import 'package:linthra/core/services/cast/cast_service.dart';
import 'package:linthra/core/services/cast/default_cast_service.dart';
import 'package:linthra/core/services/cast/unavailable_cast_service.dart';
import 'package:linthra/data/repositories/cast_receiver_pin_store_provider.dart';
import 'package:linthra/data/repositories/host_platform_provider.dart';
import 'package:linthra/data/repositories/shared_preferences_cast_receiver_pin_store.dart';
import 'package:linthra/features/player/cast/cast_providers.dart';
import 'package:linthra/features/player/player_providers.dart';

import '../features/player/fake_playback_controller.dart';

/// What a shipped build gets for casting, read out of the real production
/// override list.
void main() {
  ProviderContainer production(HostPlatform host) {
    final container = ProviderContainer(
      overrides: <Override>[
        ...productionApplicationOverrides(
          storedThemeMode: ThemeModePreference.system,
          host: host,
        ),
        hostPlatformProvider.overrideWithValue(host),
        localPlaybackControllerProvider
            .overrideWithValue(FakePlaybackController()),
      ],
    );
    addTearDown(container.dispose);
    return container;
  }

  for (final HostPlatform host in <HostPlatform>[
    HostPlatform.android,
    HostPlatform.ios,
  ]) {
    test('${host.name} casts, and only through the agent', () {
      final ProviderContainer container = production(host);

      final CastService service = container.read(castServiceProvider);
      expect(service, isA<DefaultCastService>());
      expect(service.state.availability, CastAvailability.idle);
      expect(container.read(castTransportProvider), isA<AgentCastTransport>());
      expect(
        container.read(castDiscoveryProvider),
        isA<BonsoirCastDiscovery>(),
      );
    });
  }

  for (final HostPlatform host in <HostPlatform>[
    HostPlatform.linux,
    HostPlatform.macOS,
    HostPlatform.windows,
    HostPlatform.other,
  ]) {
    test('${host.name} says casting is not available', () {
      final CastService service = production(host).read(castServiceProvider);

      expect(service, isA<UnavailableCastService>());
      expect(service.state.isAvailable, isFalse);
    });
  }

  test('devices are remembered in a store that outlives the app', () {
    // With one that doesn't, every launch would be a first use, and a swapped
    // device would never be noticed.
    final CastReceiverPinStore pins =
        production(HostPlatform.android).read(castReceiverPinStoreProvider);

    expect(pins, isA<SharedPreferencesCastReceiverPinStore>());
  });
}
