import '../../models/local_file_stamp.dart';
import 'local_audio_metadata.dart';

/// One audio document discovered by walking an Android SAF tree.
///
/// Carries the `content://` document [uri] the platform can open, the display
/// [name] (with extension), and the provider-reported [mimeType] when known. The
/// name is kept because a bare content URI does not reliably expose a real title
/// or file type; the MIME type is kept so an audio file the platform recognises
/// by content (e.g. `audio/mpeg`) is still treated as audio even when its name
/// lacks a known extension - the catalog needs both signals to recognise audio.
///
/// [metadata] carries the audio tags the native walk extracted for this document
/// (title/artist/album/duration/track number/disc number) and a `file://` URI to
/// its cached embedded cover art, or null when none were available - an older
/// native build, an unreadable file, or a format with no tags. It is only a
/// *hint*: [LocalTrackMapper] still falls back to the name when a field is
/// missing, so a document without metadata indexes exactly as before (and shows
/// the artwork placeholder).
class SafAudioDocument {
  const SafAudioDocument({
    required this.uri,
    required this.name,
    this.relativePath,
    this.mimeType,
    this.metadata,
    this.stamp,
    this.unchanged = false,
    this.readFailed = false,
  });

  /// The `content://` document URI, openable by the platform and stable enough
  /// to use as a track id.
  final String uri;

  /// The document's display name, including its extension (e.g. `Song.flac`).
  final String name;

  /// The path below the selected tree, using `/` separators.
  ///
  /// This lets CUE `FILE` entries be matched to audio documents without
  /// attempting to derive a filesystem path from an opaque content URI.
  final String? relativePath;

  /// The provider-reported MIME type (e.g. `audio/flac`), or null when the
  /// provider did not expose one.
  final String? mimeType;

  /// The audio tags the native side read for this document, or null when none
  /// were available. See the class doc - purely a hint over the name fallback.
  final LocalAudioMetadata? metadata;

  /// Its size and last-modified time, when the provider says both.
  final LocalFileStamp? stamp;

  /// It is the file an earlier scan read, so it wasn't opened and there is no
  /// [metadata]: the library already has it.
  final bool unchanged;

  /// Its tags couldn't be read, which says nothing about whether it has any.
  final bool readFailed;
}

/// What a scan already knows of a song: see [SafDocumentLister].
typedef SafKnownDocument = ({LocalFileStamp stamp, bool hasCover});

/// A decoded CUE document discovered in the selected SAF tree.
class SafCueSheet {
  const SafCueSheet({
    required this.uri,
    required this.relativePath,
    required this.contents,
    this.sizeBytes,
    this.modifiedAtMs,
  });

  final String uri;
  final String relativePath;
  final String contents;
  final int? sizeBytes;
  final int? modifiedAtMs;
}

/// The result of walking an Android SAF tree: the audio documents found plus
/// secret-free counters the diagnostics layer surfaces.
///
/// [filesVisited] counts every non-directory entry the walk saw (audio and
/// non-audio); [foldersVisited] counts the directories it successfully listed
/// (the selected root plus any readable subfolders); [documents] are the audio
/// ones; [readFailures] counts subfolders whose listing failed and were
/// skipped - the scoped-storage / removable-SD signal that tells an empty
/// result apart from a permission problem.
class SafScanResult {
  const SafScanResult({
    this.documents = const <SafAudioDocument>[],
    this.cueSheets = const <SafCueSheet>[],
    this.filesVisited = 0,
    this.foldersVisited = 0,
    this.readFailures = 0,
  });

  final List<SafAudioDocument> documents;
  final List<SafCueSheet> cueSheets;
  final int filesVisited;
  final int foldersVisited;
  final int readFailures;
}

/// Thrown when SAF document traversal is not available on this build/platform,
/// so the caller can fall back to the legacy path-resolution scanner instead of
/// surfacing an error. Deliberately distinct from a real traversal failure
/// (which is a `FolderScanException`).
class SafUnsupportedException implements Exception {
  const SafUnsupportedException();

  @override
  String toString() => 'SAF document traversal is not available here.';
}

/// Lists the audio documents under an Android SAF `content://` tree URI using
/// the platform content resolver - the scoped-storage-friendly way to read a
/// user-picked folder without any broad storage permission.
///
/// This is the seam that lets a content-URI folder actually be scanned. The
/// production binding is `MethodChannelSafDocumentLister` (Android only); tests
/// inject a fake. An implementation either:
///  - returns a [SafScanResult] for the tree (possibly with no documents), or
///  - throws [SafUnsupportedException] when traversal isn't available on this
///    build (the caller then falls back to filesystem path resolution), or
///  - throws a `FolderScanException` when traversal is available but fails.
abstract interface class SafDocumentLister {
  ///
  /// A document in [known] that still has the same stamp, and its cover in the
  /// cache when it has one, comes back as [SafAudioDocument.unchanged].
  Future<SafScanResult> listAudioDocuments(
    String treeUri, {
    Map<String, SafKnownDocument> known = const <String, SafKnownDocument>{},
  });

  /// Stops the walk in flight, if any, without starting another.
  ///
  /// Starting a scan already supersedes the one before it, which covers the
  /// user picking a different folder. This covers abandoning the scan instead:
  /// forgetting the folder, or switching to the device-wide library. Without
  /// it the native walk runs to completion for a result nobody will read,
  /// competing for content-resolver I/O with whatever replaced it.
  ///
  /// Best-effort and never throws: a platform that cannot cancel simply has
  /// nothing to stop, and the Dart-side generation guard still discards the
  /// result either way.
  Future<void> cancelScan();
}

/// The default [SafDocumentLister] for platforms without native SAF traversal
/// (desktop, tests): it always reports SAF traversal unavailable, so the caller
/// falls back to the existing filesystem path scanner and behaviour there is
/// unchanged.
class UnsupportedSafDocumentLister implements SafDocumentLister {
  const UnsupportedSafDocumentLister();

  @override
  Future<SafScanResult> listAudioDocuments(
    String treeUri, {
    Map<String, SafKnownDocument> known = const <String, SafKnownDocument>{},
  }) async {
    throw const SafUnsupportedException();
  }

  @override
  Future<void> cancelScan() async {}
}
