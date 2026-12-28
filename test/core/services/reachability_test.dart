import 'package:flutter_test/flutter_test.dart';
import 'package:linthra/core/services/reachability.dart';

void main() {
  test('only a missing network is offline', () {
    expect(
      ReachabilityStatus.values.where((ReachabilityStatus s) => s.isOffline),
      <ReachabilityStatus>[ReachabilityStatus.networkUnavailable],
    );
  });

  test('only a server that is down or silent is an outage worth remembering',
      () {
    // A missing network is judged fresh each time, and a rejected session has
    // to work again the moment the user signs in: neither may be remembered
    // as "don't bother".
    expect(
      ReachabilityStatus.values
          .where((ReachabilityStatus s) => s.isServerOutage),
      <ReachabilityStatus>[
        ReachabilityStatus.serverUnreachable,
        ReachabilityStatus.timeout,
      ],
    );
  });
}
