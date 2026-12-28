import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/services/cast/cast_receiver_pinning.dart';
import 'shared_preferences_cast_receiver_pin_store.dart';

/// The single [CastReceiverPinStore] the app remembers cast receivers through.
///
/// Defaults to [InMemoryCastReceiverPinStore] so widget and unit tests stay free
/// of platform plugins, and so that a missing override shortens how long the app
/// remembers rather than turning pinning off. The running app overrides this
/// with [sharedPreferencesCastReceiverPinStoreOverride].
///
/// The cast service checks every device against it, and the cast sheet offers
/// "forget this device" from it.
final castReceiverPinStoreProvider = Provider<CastReceiverPinStore>((ref) {
  return InMemoryCastReceiverPinStore();
});

/// Production binding: pins survive a restart. Applied in
/// [productionApplicationOverrides].
final sharedPreferencesCastReceiverPinStoreOverride =
    castReceiverPinStoreProvider.overrideWithValue(
  const SharedPreferencesCastReceiverPinStore(),
);
