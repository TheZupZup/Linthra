import 'package:flutter_test/flutter_test.dart';
import 'package:linthra/core/services/playback_recovery_policy.dart';
import 'package:linthra/core/services/provider_reachability.dart';

/// The limits the player starts with. What it does with them is tested where
/// it is decided (native/linthra_core/src/player_desk_test.rs).
void main() {
  const PlaybackRecoveryPolicy policy = PlaybackRecoveryPolicy();

  test('the whole walk is bounded in time as well as in tracks', () {
    final Duration total = policy.retryDelay +
        policy.maxAdvanceDelay * (policy.maxConsecutiveFailures - 1);
    expect(total, lessThanOrEqualTo(const Duration(seconds: 40)));
  });

  test('every automatic skip gets the same visible countdown', () {
    expect(policy.advanceDelay, const Duration(seconds: 5));
    expect(policy.maxAdvanceDelay, policy.advanceDelay);
  });

  test('the retry waits out the provider reachability memory', () {
    // Otherwise the retry of a server that just failed would be answered
    // from memory with that same failure, without contacting the server.
    expect(
      policy.retryDelay,
      greaterThanOrEqualTo(CachingProviderReachability.defaultTtl),
    );
  });
}
