import '../../models/cast_state.dart';

/// A Cast device found on the network, and where it answers.
class CastReceiver {
  const CastReceiver({
    required this.device,
    required this.host,
    required this.port,
  });

  final CastDevice device;

  /// Its IPv4 address.
  final String host;
  final int port;
}

/// Finds the Cast devices on the network.
///
/// What it finds is only a name and an address somebody announced. Whether a
/// real Cast device answers there is settled when a session is opened (see
/// native/linthra_core/src/cast/).
abstract interface class CastDiscovery {
  /// Every device found so far, each time there is one more. Searches until
  /// the subscription is cancelled; fails when the network can't be searched.
  Stream<List<CastReceiver>> search();
}
