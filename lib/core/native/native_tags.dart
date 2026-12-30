import 'dart:convert';
import 'dart:ffi';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import '../models/replay_gain.dart';
import '../sources/local/local_audio_metadata.dart';
import 'linthra_core_ffi.dart';

/// What the Rust core made of one file.
enum NativeTagOutcome {
  /// Its tags were read: [NativeTagRead.tags] holds them.
  read,

  /// Not a format the Rust reader handles (FLAC, Ogg Vorbis, Opus, MP3, MP4,
  /// WAV, AIFF, Monkey's Audio, WavPack and Matroska/WebM), or one whose
  /// container doesn't hold together: the file has no tags to read.
  notHandled,

  /// The file could not be read, so nothing is known about its tags.
  ioError,
}

/// The tags and cover of one file, as the Rust core read them.
typedef NativeTagRead = ({
  NativeTagOutcome outcome,
  LocalAudioMetadata tags,
  Uint8List? cover,
});

/// Reads audio tags in the Rust core (native/linthra_core/src/tags/).
///
/// `FilesystemLocalMetadataReader` asks this on its parser isolate; only a
/// call that gives no answer at all (null, or the library missing) moves it
/// to `audio_metadata_reader`, its rail's second track.
abstract final class NativeTags {
  /// The tags of the file at [path], and its cover when [withCover]; null
  /// only when the read and its own panic answer both failed.
  static NativeTagRead? read(String path, {required bool withCover}) {
    return using((Arena arena) {
      // dart:io opens a path by its UTF-8 bytes, so Rust is handed the same.
      final Uint8List encoded = utf8.encode(path);
      final Pointer<Uint8> pathBytes = arena<Uint8>(encoded.length + 1);
      pathBytes.asTypedList(encoded.length).setAll(0, encoded);

      final Pointer<LinthraTagsResult> result = linthraTagsRead(
        pathBytes,
        encoded.length,
        withCover,
      );
      // Refused, or it panicked outside the read: the caller hands the file
      // to the package.
      if (result == nullptr) return null;
      try {
        final Pointer<Size> length = arena<Size>();
        String? text(int field) {
          final Pointer<Uint8> bytes = linthraTagsText(result, field, length);
          if (bytes == nullptr) return null;
          return utf8.decode(bytes.asTypedList(length.value));
        }

        double? gain(int field) {
          final double value = linthraTagsGain(result, field);
          return value.isNaN ? null : value;
        }

        final NativeTagOutcome outcome = switch (linthraTagsStatus(result)) {
          LinthraTags.read => NativeTagOutcome.read,
          LinthraTags.notHandled => NativeTagOutcome.notHandled,
          // A file the reader panicked on is one that could not be read:
          // nothing is known about its tags, and the scan goes on.
          LinthraTags.panicked => NativeTagOutcome.ioError,
          _ => NativeTagOutcome.ioError,
        };
        if (outcome != NativeTagOutcome.read) {
          return (
            outcome: outcome,
            tags: LocalAudioMetadata.empty,
            cover: null,
          );
        }
        final int track = linthraTagsTrackNumber(result);
        final int disc = linthraTagsDiscNumber(result);
        final int micros = linthraTagsDurationMicros(result);
        // Copied out at once: [length] is reused for every field below.
        final Pointer<Uint8> coverBytes = linthraTagsCover(result, length);
        final Uint8List? cover = coverBytes == nullptr
            ? null
            : Uint8List.fromList(coverBytes.asTypedList(length.value));
        return (
          outcome: outcome,
          tags: LocalAudioMetadata(
            title: text(LinthraTags.title),
            artist: text(LinthraTags.artist),
            albumArtist: text(LinthraTags.albumArtist),
            album: text(LinthraTags.album),
            trackNumber: track > 0 ? track : null,
            discNumber: disc > 0 ? disc : null,
            duration: micros > 0 ? Duration(microseconds: micros) : null,
            replayGain: ReplayGain(
              trackGainDb: gain(0),
              trackPeak: gain(1),
              albumGainDb: gain(2),
              albumPeak: gain(3),
            ),
          ),
          cover: cover,
        );
      } finally {
        linthraTagsFree(result);
      }
    });
  }
}
