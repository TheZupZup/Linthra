import 'dart:convert';
import 'dart:ffi';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import 'linthra_core_ffi.dart';

/// The player's rules in the Rust core: what an engine error means, the
/// failure it records.
///
/// Every call answers with codes numbered like the Dart enums. Every code
/// sent comes from a Dart enum too, so one Rust doesn't know means the two
/// sides of the ABI disagree, and throws.
abstract final class NativePlaybackRules {
  static const int _invalid = 255;

  /// The `StreamInterruptionKind` index [text] reads as.
  static int classifyError(String text) {
    final Uint8List bytes = utf8.encode(text);
    final int kind = using((Arena arena) {
      final Pointer<Uint8> native = arena<Uint8>(bytes.length + 1);
      native.asTypedList(bytes.length).setAll(0, bytes);
      return linthraPlaybackClassifyError(native, bytes.length);
    });
    if (kind == _invalid) {
      throw StateError('linthra_playback_classify_error refused its input');
    }
    return kind;
  }

  /// The (`PlaybackFailureKind`, `PlaybackFailureCause`) indices for a
  /// `PlaybackResolutionErrorKind` index.
  static (int, int) failureForResolution(int kind) =>
      _split(linthraPlaybackFailureForResolution(kind), kind);

  /// The (`PlaybackFailureKind`, `PlaybackFailureCause`) indices for a
  /// `StreamInterruptionKind` index.
  static (int, int) failureForInterruption(int kind) =>
      _split(linthraPlaybackFailureForInterruption(kind), kind);

  static (int, int) _split(int packed, int kind) {
    if (packed == 0xFFFF) {
      throw StateError('the Rust playback rules refused kind $kind');
    }
    return (packed >> 8, packed & 0xFF);
  }
}
