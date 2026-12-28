import '../../native/api/cast.dart';

/// Finds the Cast devices on the network.
///
/// What it finds is only a name and an address somebody announced. Whether a
/// real Cast device answers there is settled when a session is opened (see
/// native/linthra_core/src/cast/).
abstract interface class CastDiscovery {
  /// Everything that answers. The same device may do so more than once.
  /// Searches until the subscription is cancelled; fails when the network
  /// can't be searched.
  Stream<CastAnswer> search();
}
