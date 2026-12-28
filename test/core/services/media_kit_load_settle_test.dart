import 'package:flutter_test/flutter_test.dart';
import 'package:just_audio_media_kit/mediakit_player.dart';

// The report that settles a load can land while media_kit's `open` is still
// running, when the adapter can't tell it from one about the source being
// replaced, and drops it. For a small local file it is the only report, so
// the load waited forever (the Linux audio smoke hung on it). Once `open`
// returns, the player's state still says how the load went.
void main() {
  group('MediaKitPlayer.readyAfterOpen', () {
    test('a loaded file that is no longer buffering is ready', () {
      expect(
        MediaKitPlayer.readyAfterOpen(
          buffering: false,
          duration: const Duration(seconds: 5),
          start: null,
          buffered: Duration.zero,
        ),
        isTrue,
      );
    });

    test('no duration yet means the file has not loaded', () {
      // open's stop resets the duration, so this is the state between the
      // stop and the new file's start, when nothing is ready.
      expect(
        MediaKitPlayer.readyAfterOpen(
          buffering: false,
          duration: Duration.zero,
          start: null,
          buffered: Duration.zero,
        ),
        isFalse,
      );
    });

    test('a file still buffering is not ready', () {
      expect(
        MediaKitPlayer.readyAfterOpen(
          buffering: true,
          duration: const Duration(seconds: 5),
          start: null,
          buffered: const Duration(seconds: 5),
        ),
        isFalse,
      );
    });

    test('a clipped source waits for the buffer to pass its start', () {
      bool ready(Duration buffered) => MediaKitPlayer.readyAfterOpen(
            buffering: false,
            duration: const Duration(seconds: 2),
            start: const Duration(milliseconds: 2500),
            buffered: buffered,
          );

      expect(ready(Duration.zero), isFalse);
      expect(ready(const Duration(milliseconds: 2500)), isFalse);
      expect(ready(const Duration(milliseconds: 4864)), isTrue);
    });
  });

  group('MediaKitPlayer.readyOnBuffer', () {
    bool ready({
      bool buffering = false,
      bool completed = false,
      Duration? start = const Duration(milliseconds: 2500),
      Duration buffered = const Duration(milliseconds: 4969),
    }) =>
        MediaKitPlayer.readyOnBuffer(
          buffering: buffering,
          completed: completed,
          start: start,
          buffered: buffered,
        );

    test('a clipped source is ready once the buffer passes its start', () {
      expect(ready(), isTrue);
      expect(ready(buffered: const Duration(milliseconds: 2500)), isFalse);
      expect(ready(buffering: true), isFalse);
    });

    test('a buffer update after the end does not bring the source back', () {
      expect(ready(completed: true), isFalse);
    });

    test('an unclipped source is left to the buffering listener', () {
      expect(ready(start: null), isFalse);
    });
  });

  group('MediaKitPlayer.failsAfterOpen', () {
    test('a format error on a file that never loaded fails the load', () {
      expect(
        MediaKitPlayer.failsAfterOpen(
          formatErrorDuringOpen: true,
          duration: Duration.zero,
        ),
        isTrue,
      );
    });

    test('a file that loaded after the error is not failed by it', () {
      expect(
        MediaKitPlayer.failsAfterOpen(
          formatErrorDuringOpen: true,
          duration: const Duration(seconds: 5),
        ),
        isFalse,
      );
    });

    test('no error during the open fails nothing', () {
      expect(
        MediaKitPlayer.failsAfterOpen(
          formatErrorDuringOpen: false,
          duration: Duration.zero,
        ),
        isFalse,
      );
    });
  });
}
