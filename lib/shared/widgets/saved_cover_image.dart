import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

import '../../core/services/artwork_disk_cache.dart';

/// A cover that is shown once [cache] has it, for a connection too slow to
/// fetch it twice: to show it and to keep it.
///
/// Fails like any other image when it doesn't come, and the caller shows its
/// placeholder.
@immutable
class SavedCoverImage extends ImageProvider<SavedCoverImage> {
  const SavedCoverImage(this.cover, this.cache);

  /// The credential-free reference.
  final Uri cover;
  final ArtworkDiskCache cache;

  @override
  Future<SavedCoverImage> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture<SavedCoverImage>(this);

  @override
  ImageStreamCompleter loadImage(
    SavedCoverImage key,
    ImageDecoderCallback decode,
  ) =>
      MultiFrameImageStreamCompleter(
        codec: key._load(decode),
        scale: 1.0,
        debugLabel: 'SavedCoverImage',
      );

  Future<ui.Codec> _load(ImageDecoderCallback decode) async {
    await cache.warm(cover);
    final File? file = cache.cachedFile(cover);
    if (file == null) throw const CoverNotSavedException();
    return decode(await ui.ImmutableBuffer.fromFilePath(file.path));
  }

  @override
  bool operator ==(Object other) =>
      other is SavedCoverImage && other.cover == cover && other.cache == cache;

  @override
  int get hashCode => Object.hash(cover, cache);
}

/// The cover didn't come.
class CoverNotSavedException implements Exception {
  const CoverNotSavedException();

  @override
  String toString() => "Couldn't load the cover.";
}
