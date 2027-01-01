import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';

import '../../models/local_file_stamp.dart';
import '../../models/replay_gain.dart';
import 'cue_sheet.dart';
import 'folder_scan_exception.dart';
import 'local_audio_metadata.dart';
import 'local_metadata_reader.dart';
import 'local_root_fault.dart';
import 'saf_document_lister.dart';

/// A [SafDocumentLister] backed by a platform method channel into native
/// Android, which walks the picked SAF tree with the content resolver
/// (`DocumentsContract`) and returns the audio documents it finds.
///
/// This is the only Dart file that talks to the native SAF channel. Everything
/// above it depends on [SafDocumentLister], so the scan flow stays testable
/// with a fake and the UI never sees a platform channel.
///
/// On any non-Android platform, or when the native handler isn't registered
/// ([MissingPluginException]), it throws [SafUnsupportedException] so the
/// caller falls back to filesystem path resolution. A real native failure
/// becomes a [FolderScanException] with a friendly message - never a raw one.
class MethodChannelSafDocumentLister
    implements SafDocumentLister, LocalTagRevision {
  const MethodChannelSafDocumentLister();

  /// Raise it when SafDocumentScanner.kt reads more or other tags, so that
  /// files it read before are read once more.
  @override
  int get tagRevision => 1;

  static const String _channelName = 'io.github.thezupzup.linthra/saf';
  static const MethodChannel _channel = MethodChannel(_channelName);

  @override
  Future<SafScanResult> listAudioDocuments(
    String treeUri, {
    Map<String, SafKnownDocument> known = const <String, SafKnownDocument>{},
  }) async {
    if (!Platform.isAndroid) {
      throw const SafUnsupportedException();
    }

    final Map<Object?, Object?>? result;
    try {
      result = await _channel.invokeMapMethod<Object?, Object?>(
        'listAudioDocuments',
        <String, Object?>{'treeUri': treeUri, ...knownArguments(known)},
      );
    } on MissingPluginException {
      throw const SafUnsupportedException();
    } on PlatformException catch (error) {
      throw safChannelFailure(treeUri, error.code);
    }

    return parseScanResult(result);
  }

  @override
  Future<void> cancelScan() async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod<void>('cancelScan');
    } on MissingPluginException {
      // An older native build with no cancel handler: the walk finishes on its
      // own and the generation guard drops it, exactly as before.
    } on PlatformException {
      // Nothing to cancel, or the native side refused. There is no result to
      // salvage here and no user-visible outcome, so this stays silent.
    }
  }

  /// [known] as SafKnownDocuments.kt takes it. Typed lists, which cross the
  /// channel without boxing a number for each song.
  static Map<String, Object?> knownArguments(
    Map<String, SafKnownDocument> known,
  ) {
    final List<SafKnownDocument> songs = known.values.toList();
    return <String, Object?>{
      'knownUris': known.keys.toList(),
      'knownSizes': Int64List.fromList(<int>[
        for (final SafKnownDocument song in songs) song.stamp.sizeBytes,
      ]),
      'knownModified': Int64List.fromList(<int>[
        for (final SafKnownDocument song in songs) song.stamp.modifiedAtMs,
      ]),
      'knownCovers': Uint8List.fromList(<int>[
        for (final SafKnownDocument song in songs) song.hasCover ? 1 : 0,
      ]),
    };
  }

  /// Parses the native `listAudioDocuments` reply into a [SafScanResult].
  ///
  /// Pure and public so the parsing - the part with real logic - is unit-testable
  /// without a device or platform channel. Deliberately tolerant: a null reply,
  /// a malformed entry, or a missing count never throws; counts fall back so an
  /// older native build that only returned documents still scans.
  static SafScanResult parseScanResult(Map<Object?, Object?>? result) {
    if (result == null) {
      return const SafScanResult();
    }
    final List<SafAudioDocument> documents = <SafAudioDocument>[];
    final Object? rawDocuments = result['documents'];
    if (rawDocuments is List) {
      for (final Object? entry in rawDocuments) {
        if (entry is Map) {
          final Object? uri = entry['uri'];
          final Object? name = entry['name'];
          final Object? mime = entry['mime'];
          if (uri is String && uri.isNotEmpty && name is String) {
            documents.add(
              SafAudioDocument(
                uri: uri,
                name: name,
                relativePath: _nonEmptyString(entry['relativePath']),
                mimeType: mime is String ? mime : null,
                metadata: parseMetadata(entry),
                stamp: _stamp(entry),
                unchanged: entry['unchanged'] == true,
                readFailed: entry['readFailed'] == true,
              ),
            );
          }
        }
      }
    }
    final List<SafCueSheet> cueSheets = <SafCueSheet>[];
    final Object? rawCueSheets = result['cueSheets'];
    if (rawCueSheets is List) {
      for (final Object? entry in rawCueSheets) {
        if (entry is! Map) continue;
        final Object? uri = entry['uri'];
        final Object? relativePath = entry['relativePath'];
        final Object? bytes = entry['bytes'];
        final Object? contents =
            bytes is List<int> ? CueSheet.decode(bytes) : entry['contents'];
        if (uri is! String ||
            uri.isEmpty ||
            relativePath is! String ||
            contents is! String) {
          continue;
        }
        cueSheets.add(
          SafCueSheet(
            uri: uri,
            relativePath: relativePath,
            contents: contents,
            sizeBytes: _integer(entry['sizeBytes']),
            modifiedAtMs: _integer(entry['modifiedAtMs']),
          ),
        );
      }
    }
    final Object? filesVisited = result['filesVisited'];
    final Object? foldersVisited = result['foldersVisited'];
    final Object? readFailures = result['readFailures'];
    return SafScanResult(
      documents: documents,
      cueSheets: cueSheets,
      // Fall back to the document count if the native side is an older build
      // that didn't report a visited total, so the scan still works.
      filesVisited: filesVisited is int ? filesVisited : documents.length,
      foldersVisited: foldersVisited is int ? foldersVisited : 0,
      readFailures: readFailures is int ? readFailures : 0,
    );
  }

  /// Builds the [LocalAudioMetadata] for one document [entry] from the optional
  /// tag fields the native walk attached (`title`, `artist`, `albumArtist`,
  /// `album`, `albumId`, `track`, `disc`, `durationMs`, `artworkUri`,
  /// `gain`), or null when none are present - an older native build, or a file
  /// the platform could not read tags from.
  ///
  /// Pure and tolerant so it is unit-testable and never throws on a malformed or
  /// partial reply: a non-string text field, a `track` like `"3/12"`, a `disc`
  /// like `"1/2"` or `"02"`, a `durationMs` sent as either an int or a numeric
  /// string, and a malformed `artworkUri` are all handled, and a blank or
  /// unparseable value simply drops to null (the mapper then falls back to the
  /// file name, and the row keeps the artwork placeholder).
  static LocalAudioMetadata? parseMetadata(Map<Object?, Object?> entry) {
    final String? title = _string(entry['title']);
    final String? artist = _string(entry['artist']);
    final String? albumArtist = _string(entry['albumArtist']);
    final String? album = _string(entry['album']);
    final String? albumId = _string(entry['albumId']);
    final int? trackNumber = _trackNumber(entry['track']);
    final int? discNumber = _discNumber(entry['disc']);
    final Duration? duration = _durationMs(entry['durationMs']);
    final Uri? artworkUri = _artworkUri(entry['artworkUri']);
    final ReplayGain replayGain = _replayGain(entry['gain']);
    if (title == null &&
        artist == null &&
        albumArtist == null &&
        album == null &&
        albumId == null &&
        trackNumber == null &&
        discNumber == null &&
        duration == null &&
        artworkUri == null &&
        replayGain == ReplayGain.none) {
      return null;
    }
    return LocalAudioMetadata(
      title: title,
      artist: artist,
      albumArtist: albumArtist,
      album: album,
      albumId: albumId,
      trackNumber: trackNumber,
      discNumber: discNumber,
      duration: duration,
      artworkUri: artworkUri,
      replayGain: replayGain,
    );
  }

  /// A non-blank trimmed string, or null for anything else (absent, non-string,
  /// or blank).
  static String? _string(Object? value) {
    if (value is! String) return null;
    final String trimmed = value.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  static String? _nonEmptyString(Object? value) =>
      value is String && value.isNotEmpty ? value : null;

  /// Null unless the provider said both: 0 is what some answer for not knowing.
  static LocalFileStamp? _stamp(Map<Object?, Object?> entry) {
    final int size = _integer(entry['sizeBytes']) ?? 0;
    final int modified = _integer(entry['modifiedAtMs']) ?? 0;
    return size > 0 && modified > 0
        ? LocalFileStamp(sizeBytes: size, modifiedAtMs: modified)
        : null;
  }

  static int? _integer(Object? value) {
    if (value is int) return value;
    if (value is String) return int.tryParse(value);
    return null;
  }

  /// The leading integer of a track field, which a tagger may store as `"3"` or
  /// `"3/12"` (track/total). Non-positive or unparseable values are null.
  static int? _trackNumber(Object? value) {
    if (value is int) return value > 0 ? value : null;
    if (value is! String) return null;
    final RegExpMatch? match = RegExp(r'\d+').firstMatch(value);
    if (match == null) return null;
    final int? parsed = int.tryParse(match.group(0)!);
    return (parsed != null && parsed > 0) ? parsed : null;
  }

  /// The disc number of a multi-disc album, from the leading integer of the
  /// native `disc` field. Taggers write it as `"1"`, `"1/2"` (disc/total) or a
  /// zero-padded `"02"`, and the platform reports whichever form the file has,
  /// so all three parse to the same number.
  ///
  /// Anchored at the start deliberately, unlike [_trackNumber]: a disc tag that
  /// doesn't *begin* with a number (`"-1"`, `"/2"`, `"Disc"`) is malformed, and
  /// taking some digit from the middle of it would invent an ordering the file
  /// never claimed. Zero, negative and unparseable values are null - a disc
  /// number is 1-based, and null simply means "no disc info", which is also what
  /// a single-disc album reports.
  static int? _discNumber(Object? value) {
    if (value is int) return value > 0 ? value : null;
    if (value is! String) return null;
    final RegExpMatch? match = _leadingInteger.firstMatch(value.trim());
    if (match == null) return null;
    final int? parsed = int.tryParse(match.group(1)!);
    return (parsed != null && parsed > 0) ? parsed : null;
  }

  /// The run of digits a string starts with, if it starts with one. Matches a
  /// zero-padded value too (`"02"`), and an absurdly long run simply fails
  /// [int.tryParse] and drops to null rather than throwing.
  static final RegExp _leadingInteger = RegExp(r'^(\d+)');

  /// A duration from a milliseconds value sent as an int or a numeric string.
  /// Zero/negative/unparseable maps to null (unknown), so the mapper leaves the
  /// duration at zero rather than inventing one.
  static Duration? _durationMs(Object? value) {
    int? ms;
    if (value is int) {
      ms = value;
    } else if (value is String) {
      ms = int.tryParse(value.trim());
    }
    if (ms == null || ms <= 0) return null;
    return Duration(milliseconds: ms);
  }

  /// The four numbers `NativeTags.readGain` reports, NaN for each the file
  /// doesn't say.
  static ReplayGain _replayGain(Object? value) {
    if (value is! Float64List || value.length != 4) return ReplayGain.none;
    double? number(int index) => value[index].isNaN ? null : value[index];
    return ReplayGain(
      trackGainDb: number(0),
      trackPeak: number(1),
      albumGainDb: number(2),
      albumPeak: number(3),
    );
  }

  /// The native-reported cover-art location parsed to a [Uri], or null when
  /// absent, blank, or unparseable. The native side sends a `file://` URI into
  /// Linthra's own cache; an unparseable value simply leaves the track without
  /// artwork (the calm placeholder) rather than throwing.
  static Uri? _artworkUri(Object? value) {
    if (value is! String) return null;
    final String trimmed = value.trim();
    if (trimmed.isEmpty) return null;
    return Uri.tryParse(trimmed);
  }
}

/// What `SafDocumentScanner.kt` reports when the content resolver refuses the
/// tree: a `SecurityException`, which on Android means the grant is gone.
const String safPermissionDeniedCode = 'saf_permission';

/// The failure a native SAF error becomes.
///
/// The native side ran and failed, so the user gets a friendly, secret-free
/// message rather than the raw platform exception. Its *kind* does travel,
/// though, when the native side knew one: a withdrawn grant has a recovery
/// (pick the folder again) that a provider which simply failed does not, and
/// dropping the distinction here would have the UI tell one of them the wrong
/// thing until some later probe corrected it. Only the fixed code crosses,
/// never the platform's own message.
FolderScanException safChannelFailure(String treeUri, String platformCode) {
  if (platformCode == safPermissionDeniedCode) {
    return FolderScanException(
      "Linthra no longer has permission to read this folder through Android's "
      'Storage Access Framework. Select it again to restore access.',
      folder: treeUri,
      code: LocalRootFault.permissionDenied.code,
    );
  }
  return FolderScanException(
    "Couldn't read this folder through Android's Storage Access Framework. "
    'Try selecting it again, or pick a different folder.',
    folder: treeUri,
  );
}
