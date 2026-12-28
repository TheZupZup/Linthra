import 'package:flutter_test/flutter_test.dart';
import 'package:linthra/core/models/replay_gain.dart';

void main() {
  test('every number, the mode and the ceiling reach the rule', () {
    // The rule itself is tested in native/linthra_core/src/replay_gain.rs.
    const ReplayGain gain = ReplayGain(
      trackGainDb: -20,
      trackPeak: 2,
      albumGainDb: -40,
      albumPeak: 200,
    );
    expect(gain.linearVolume(), closeTo(0.1, 1e-9));
    expect(gain.linearVolume(maxVolume: 0.05), 0.05);
    // 200 is past 1 / 0.01, so the album's peak is the lower limit.
    expect(
      gain.linearVolume(mode: ReplayGainMode.album),
      closeTo(0.005, 1e-9),
    );
    expect(
      const ReplayGain(trackGainDb: 0, trackPeak: 4).linearVolume(),
      0.25,
    );
    expect(ReplayGain.none.linearVolume(), 1.0);
  });

  group('ReplayGain value semantics', () {
    test('isEmpty reflects absence of any gain', () {
      expect(ReplayGain.none.isEmpty, isTrue);
      expect(const ReplayGain(trackPeak: 0.9).isEmpty, isTrue);
      expect(const ReplayGain(trackGainDb: -3.0).isEmpty, isFalse);
      expect(const ReplayGain(albumGainDb: -3.0).isEmpty, isFalse);
    });

    test('equality and hashCode are value-based', () {
      const a = ReplayGain(trackGainDb: -6.0, trackPeak: 0.9);
      const b = ReplayGain(trackGainDb: -6.0, trackPeak: 0.9);
      const c = ReplayGain(trackGainDb: -7.0, trackPeak: 0.9);
      expect(a, b);
      expect(a.hashCode, b.hashCode);
      expect(a, isNot(c));
    });
  });
}
