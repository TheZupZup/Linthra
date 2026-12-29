import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/lifecycle/async_disposal_registry.dart';
import '../../../core/models/cast_state.dart';
import '../../../core/platform/host_platform.dart';
import '../../../core/services/cast/bonsoir_cast_discovery.dart';
import '../../../core/services/cast/cast_discovery.dart';
import '../../../core/services/cast/cast_media_resolver.dart';
import '../../../core/services/cast/cast_receiver_pinning.dart';
import '../../../core/services/cast/cast_service.dart';
import '../../../core/services/cast/default_cast_service.dart';
import '../../../core/services/cast/routing_cast_media_resolver.dart';
import '../../../core/services/cast/unavailable_cast_service.dart';
import '../../../core/services/local_network/local_network_permission.dart';
import '../../../core/services/local_playback_controller.dart';
import '../../../core/sources/jellyfin/jellyfin_cast_media_resolver.dart';
import '../../../core/sources/subsonic/subsonic_cast_media_resolver.dart';
import '../../../core/sources/webdav/webdav_cast_media_resolver.dart';
import '../../../data/repositories/cast_receiver_pin_store_provider.dart';
import '../../../data/repositories/host_platform_provider.dart';
import '../../settings/jellyfin/jellyfin_settings_controller.dart';
import '../../settings/local_network/local_network_providers.dart';
import '../../settings/subsonic/subsonic_settings_controller.dart';
import '../../settings/webdav/webdav_settings_controller.dart';
import '../player_providers.dart';

/// The single [CastService] the app drives casting through.
///
/// Defaults to [UnavailableCastService] so tests (and any platform without a
/// cast backend) keep an honest, inert cast button. A service test that needs
/// live behaviour overrides this provider with its own fake; production applies
/// [productionCastServiceOverride].
final castServiceProvider = Provider<CastService>((ref) {
  final service = UnavailableCastService();
  ref.onDisposeAsync(service.dispose);
  return service;
});

/// Streams [CastState] for the UI. Until the first event arrives, callers fall
/// back to the service's synchronous [CastService.state].
final castStateProvider = StreamProvider<CastState>((ref) {
  return ref.watch(castServiceProvider).stateStream;
});

/// Resolves the current track into what the Cast agent needs, at cast time.
/// On-device files report [CastMediaResolver.canCast] false.
final castMediaResolverProvider = Provider<CastMediaResolver>((ref) {
  return RoutingCastMediaResolver(<CastMediaResolver>[
    JellyfinCastMediaResolver(() => ref.read(jellyfinMusicSourceProvider)),
    SubsonicCastMediaResolver(
      () => ref.read(subsonicMusicSourceProvider),
      session: () => ref.read(subsonicMusicSourceProvider)?.session,
    ),
    WebDavCastMediaResolver(() => ref.read(webDavClientProvider)),
  ]);
});

/// Finds the Cast devices on the network. A provider of its own so a test can
/// drive the production [castServiceProvider] without one.
final castDiscoveryProvider =
    Provider<CastDiscovery>((ref) => const BonsoirCastDiscovery());

/// Whether a cast device may show what is playing. Off until the user turns it
/// on: Google's player runs there, and can read what it shows.
class CastShowsDetails extends AsyncNotifier<bool> {
  static const String _key = 'cast_shows_details';

  @override
  Future<bool> build() async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    // Anything but a stored `true` (absent, wrong type) is off.
    return prefs.get(_key) == true;
  }

  Future<void> set(bool value) async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_key, value);
    state = AsyncData<bool>(value);
  }
}

final castShowsDetailsProvider =
    AsyncNotifierProvider<CastShowsDetails, bool>(CastShowsDetails.new);

/// Production binding: casting on Android and iOS, where devices can be found
/// without anything to install. Elsewhere the button says it isn't available.
final productionCastServiceOverride = castServiceProvider.overrideWith((ref) {
  final HostPlatform host = ref.watch(hostPlatformProvider);
  final CastService service;
  if (host == HostPlatform.android || host == HostPlatform.ios) {
    final LocalPlaybackController phone =
        ref.read(localPlaybackControllerProvider);
    service = DefaultCastService(
      discovery: ref.read(castDiscoveryProvider),
      mediaResolver: ref.read(castMediaResolverProvider),
      pins: ref.read(castReceiverPinStoreProvider),
      phone: () => phone.state,
      phoneChanges: phone.stateStream,
      // Searching follows the user opening the cast sheet, so this is a place
      // to ask.
      mayUseNetwork: () async {
        final LocalNetworkPermissionStatus status =
            await ref.read(localNetworkAccessProvider).request();
        return status.allowsLocalNetwork ||
            status == LocalNetworkPermissionStatus.unknown;
      },
      mayShowDetails: () => ref.read(castShowsDetailsProvider.future),
    );
  } else {
    service = UnavailableCastService();
  }
  ref.onDisposeAsync(service.dispose);
  return service;
});

/// Whether Linthra already remembers which receiver a cast device is, so the
/// sheet only offers "forget this device" where there is something to forget.
///
/// Auto-disposing and per-device: the sheet is opened, used and closed, and a
/// pin read on one visit says nothing about the next. Invalidate it after a
/// [CastReceiverPinStore.forget] so the row stops offering an action that has
/// already been taken.
///
/// A store that throws answers *true* here. This provider decides whether a
/// menu item is drawn, not whether a receiver is trusted. That is
/// [DefaultCastService]'s job, and it refuses on the same throw. Hiding
/// the recovery because the store is unhappy would strand a user whose only way
/// forward is to clear a pin, and forgetting a device that has none does
/// nothing.
final castDeviceIsPinnedProvider = FutureProvider.autoDispose
    .family<bool, String>((ref, String deviceId) async {
  final CastReceiverPinStore store = ref.watch(castReceiverPinStoreProvider);
  try {
    return await store.pinFor(deviceId) != null;
  } catch (_) {
    return true;
  }
});
