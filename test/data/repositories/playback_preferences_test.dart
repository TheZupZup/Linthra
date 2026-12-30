import 'package:flutter_test/flutter_test.dart';
import 'package:linthra/data/repositories/in_memory_playback_preferences.dart';
import 'package:linthra/data/repositories/shared_preferences_playback_preferences.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('normalizeVolume preference', () {
    test('in-memory defaults to off and round-trips', () async {
      final prefs = InMemoryPlaybackPreferences();
      expect(await prefs.normalizeVolume(), isFalse);

      await prefs.setNormalizeVolume(true);
      expect(await prefs.normalizeVolume(), isTrue);

      await prefs.setNormalizeVolume(false);
      expect(await prefs.normalizeVolume(), isFalse);
    });

    test('in-memory honours an initial value', () async {
      final prefs = InMemoryPlaybackPreferences(normalizeVolume: true);
      expect(await prefs.normalizeVolume(), isTrue);
    });

    group('shared_preferences', () {
      setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

      test('defaults to off when never set', () async {
        const prefs = SharedPreferencesPlaybackPreferences();
        expect(await prefs.normalizeVolume(), isFalse);
      });

      test('persists the choice across instances', () async {
        const prefs = SharedPreferencesPlaybackPreferences();
        await prefs.setNormalizeVolume(true);

        const reopened = SharedPreferencesPlaybackPreferences();
        expect(await reopened.normalizeVolume(), isTrue);
      });
    });
  });

  group('crossfade preference', () {
    test('in-memory defaults to off and round-trips', () async {
      final prefs = InMemoryPlaybackPreferences();
      expect(await prefs.crossfadeSeconds(), 0);
      await prefs.setCrossfadeSeconds(5);
      expect(await prefs.crossfadeSeconds(), 5);
    });

    test('shared_preferences keeps it, and reads anything else as off',
        () async {
      const prefs = SharedPreferencesPlaybackPreferences();
      SharedPreferences.setMockInitialValues(<String, Object>{});
      expect(await prefs.crossfadeSeconds(), 0);
      await prefs.setCrossfadeSeconds(5);
      expect(await prefs.crossfadeSeconds(), 5);
      SharedPreferences.setMockInitialValues(
        <String, Object>{'playback_crossfade_seconds': 'long'},
      );
      expect(await prefs.crossfadeSeconds(), 0);
    });
  });

  group('showAudioQuality preference', () {
    test('in-memory defaults to off and round-trips', () async {
      final prefs = InMemoryPlaybackPreferences();
      expect(await prefs.showAudioQuality(), isFalse);

      await prefs.setShowAudioQuality(true);
      expect(await prefs.showAudioQuality(), isTrue);

      await prefs.setShowAudioQuality(false);
      expect(await prefs.showAudioQuality(), isFalse);
    });

    group('shared_preferences', () {
      setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

      test('defaults to off when never set', () async {
        expect(
          await const SharedPreferencesPlaybackPreferences().showAudioQuality(),
          isFalse,
        );
      });

      test('persists the choice across instances', () async {
        for (final bool value in <bool>[true, false]) {
          await const SharedPreferencesPlaybackPreferences()
              .setShowAudioQuality(value);
          expect(
            await const SharedPreferencesPlaybackPreferences()
                .showAudioQuality(),
            value,
          );
        }
      });

      test('a value of the wrong type reads as off, not a crash', () async {
        SharedPreferences.setMockInitialValues(<String, Object>{
          'playback_show_audio_quality': 'yes',
        });
        expect(
          await const SharedPreferencesPlaybackPreferences().showAudioQuality(),
          isFalse,
        );
      });

      test('is stored apart from the other playback choices', () async {
        await const SharedPreferencesPlaybackPreferences()
            .setShowAudioQuality(true);
        const prefs = SharedPreferencesPlaybackPreferences();
        expect(await prefs.normalizeVolume(), isFalse);
      });
    });
  });

  test('the equalizer comes back after a restart', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    const prefs = SharedPreferencesPlaybackPreferences();
    expect(await prefs.equalizer(), isNull);
    await prefs.setEqualizer('1;on;vocal;0,0,0,0,0');
    const reopened = SharedPreferencesPlaybackPreferences();
    expect(await reopened.equalizer(), '1;on;vocal;0,0,0,0,0');
  });
}
