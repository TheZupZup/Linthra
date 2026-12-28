import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart'
    show PanicException;
import 'package:flutter_test/flutter_test.dart';
import 'package:linthra/core/diagnostics/safe_event_log.dart';
import 'package:linthra/core/models/playback_source.dart';
import 'package:linthra/core/models/track.dart';
import 'package:linthra/core/services/playable_uri_resolver.dart';
import 'package:linthra/core/services/provider_reachability.dart';
import 'package:linthra/core/services/reachability.dart';
import 'package:linthra/core/services/reachability_aware_playable_uri_resolver.dart';
import 'package:linthra/core/services/reachability_rules.dart';

/// The reachability memory and rules are in the Rust core. When it breaks,
/// the second track gives the answers that can't hold playback back: these
/// break the core and check nothing is remembered, blocked or retried, and
/// that a server answering is still reported.
void main() {
  setUp(SafeEventLog.instance.clear);
  tearDown(ReachabilityCore.rail.reset);

  void breakCore() => ReachabilityCore.rail.trip(PanicException('injected'));

  test('no rule holds a request back on the second track', () {
    breakCore();
    for (final PlaybackResolutionErrorKind kind
        in PlaybackResolutionErrorKind.values) {
      expect(
        reachabilityRetriesQuickly(kind, Duration.zero,
            mayRetry: true, hasPause: true),
        isFalse,
        reason: '$kind',
      );
    }
    for (final ReachabilityStatus? s in <ReachabilityStatus?>[
      null,
      ...ReachabilityStatus.values,
    ]) {
      expect(reachabilityFailsFast(s), isFalse, reason: '$s');
    }
  });

  test('the memory remembers nothing once the core breaks', () {
    final CachingProviderReachability memory = CachingProviderReachability();
    memory.record('jellyfin', ReachabilityStatus.serverUnreachable);
    expect(memory.statusOf('jellyfin'), ReachabilityStatus.serverUnreachable);

    breakCore();
    expect(memory.statusOf('jellyfin'), isNull);
    memory.record('jellyfin', ReachabilityStatus.timeout);
    expect(memory.statusOf('jellyfin'), isNull);
    memory.forget('jellyfin');
    memory.clear();
  });

  test('only a resolved attempt is reported on the second track', () {
    final ReachabilityAttempts attempts = ReachabilityAttempts();
    breakCore();
    for (final ReachabilityOutcome outcome in ReachabilityOutcome.values) {
      for (final PlaybackResolutionErrorKind? error
          in <PlaybackResolutionErrorKind?>[
        null,
        ...PlaybackResolutionErrorKind.values,
      ]) {
        final ReachabilityVerdict v = attempts.settle(
          'plex',
          attempts.start(),
          outcome,
          error: error,
          remembersOutage: false,
        );
        expect(v.record, isNull);
        expect(
          v.observe,
          outcome == ReachabilityOutcome.resolved
              ? ReachabilityStatus.reachable
              : isNull,
        );
      }
    }
  });

  test('attempts started before a break don\'t outrank the ones after it', () {
    final ReachabilityAttempts attempts = ReachabilityAttempts();
    int last = 0;
    for (int i = 0; i < 50; i++) {
      last = attempts.start();
    }
    // The core breaks while the 50th attempt is still in flight.
    breakCore();
    final int fresh = attempts.start();
    expect(fresh, greaterThan(last));

    // The old attempt answers late, then a newer one reaches the server:
    // the newer answer must be taken in.
    attempts.settle('jellyfin', last, ReachabilityOutcome.failed,
        error: PlaybackResolutionErrorKind.serverUnreachable,
        remembersOutage: false);
    final ReachabilityVerdict verdict = attempts.settle(
      'jellyfin',
      fresh,
      ReachabilityOutcome.resolved,
      remembersOutage: true,
    );
    expect(verdict.observe, ReachabilityStatus.reachable);
  });

  test('a server the core saw go down is asked again on every play', () async {
    final _Inner inner = _Inner();
    final List<ReachabilityStatus> observed = <ReachabilityStatus>[];
    final CachingProviderReachability memory = CachingProviderReachability();
    final ReachabilityAwarePlayableUriResolver resolver =
        ReachabilityAwarePlayableUriResolver(
      inner: inner,
      providerKey: () => 'jellyfin',
      reachability: memory,
      onReachabilityObserved: observed.add,
      quickFailureRetryDelay: Duration.zero,
    );
    const Track track = Track(id: 't1', title: 'One', uri: 'jellyfin:t1');

    // On the core: one outage is remembered and the next play fails fast.
    inner.fails = true;
    await expectLater(resolver.resolve(track), throwsA(anything));
    final int onCore = inner.calls;
    await expectLater(resolver.resolve(track), throwsA(anything));
    expect(inner.calls, onCore, reason: 'the core fails fast');

    breakCore();
    // Every play now reaches the server, once each, and the first answer
    // brings the library back.
    await expectLater(resolver.resolve(track), throwsA(anything));
    expect(inner.calls, onCore + 1);
    inner.fails = false;
    await resolver.resolve(track);
    expect(inner.calls, onCore + 2);
    expect(observed.last, ReachabilityStatus.reachable);
  });

  test('the switch is logged once, whatever runs on the second track', () {
    breakCore();
    final CachingProviderReachability memory = CachingProviderReachability();
    for (int i = 0; i < 5; i++) {
      memory.record('plex', ReachabilityStatus.serverUnreachable);
      reachabilityFailsFast(ReachabilityStatus.timeout);
    }
    breakCore();
    expect(
      SafeEventLog.instance.events
          .where((SafeEvent e) => e.category == 'rust-rail')
          .map((SafeEvent e) => e.detail),
      <String>['reachability:panic'],
    );
  });
}

class _Inner implements PlayableUriResolver {
  bool fails = false;
  int calls = 0;

  @override
  bool handles(Track track) => true;

  @override
  Future<ResolvedPlayable> resolve(Track track) async {
    calls++;
    if (fails) {
      throw const PlaybackResolutionException(
        'down',
        kind: PlaybackResolutionErrorKind.serverUnreachable,
      );
    }
    return ResolvedPlayable(
      Uri.parse('https://stream/${track.id}'),
      PlaybackSource.streamingDirect,
    );
  }
}
