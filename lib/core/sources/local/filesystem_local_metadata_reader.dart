import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:audio_metadata_reader/audio_metadata_reader.dart';
import 'package:flutter/foundation.dart';

import '../../models/local_file_stamp.dart';
import '../../native/native_tags.dart';
import '../../native/rust_rail.dart';
import '../../services/local_artwork_cache.dart';
import 'local_audio_metadata.dart';
import 'local_metadata_reader.dart';
import 'mp4_box_guard.dart';

/// Reads audio tags - and embedded cover art - from a real file on disk: the
/// desktop/Linux half of [LocalMetadataReader], where Android's SAF walk reads
/// both natively.
///
/// Without this, a Linux library shows filenames and folder names: the mapper's
/// fallback is deliberately decent, but "03 - Track.flac" in a folder called
/// "Album" is not the same as a real title, artist, duration and cover. This is
/// what makes a local Linux library look like a library.
///
/// The Rust core reads the tags ([NativeTags], native/linthra_core/src/tags/):
/// FLAC, Ogg Vorbis, Opus, MP3, MP4, WAV, AIFF, Monkey's Audio, WavPack and
/// Matroska/WebM, by their specs, cover and disc number included. A file it
/// doesn't take keeps its filename-derived metadata; the corpus in
/// test/fixtures/tags/corpus_cases.txt is what showed the package reader that
/// used to be tried next added nothing but a few files with a damaged
/// container header.
///
/// `audio_metadata_reader` (MIT, pure Dart) stays as a [RustRail]'s second
/// track: only if the core itself breaks (its library or its answer gone,
/// not a file it rejects) does this read through the package instead, for
/// the rest of the session. Every read runs on an isolate of its own (see
/// [_parseStoppably]), so a slow drive or a parser loop is stopped rather than
/// waited on. Cover art is asked for only on a cache miss: [_artworkCache] is
/// consulted first, so a file whose cover was already extracted on an earlier
/// scan costs exactly what a tags-only read costs.
///
/// Deliberately total, like the SAF reader it mirrors: an unreadable file, an
/// unsupported container, a truncated tag or a read stopped at its time limit
/// all return no tags, so the track still appears with its filename-derived
/// metadata instead of vanishing from the library.
class FilesystemLocalMetadataReader
    implements
        LocalMetadataReader,
        LocalMetadataReadOutcomes,
        LocalArtworkMaintainer,
        LocalArtworkInventory,
        LocalTagRevision {
  FilesystemLocalMetadataReader({
    LocalArtworkCache? artworkCache,
    Duration parseLimit = const Duration(seconds: 10),
    @visibleForTesting
    bool Function(File file) guard = Mp4BoxGuard.isSafeToParse,
    @visibleForTesting bool useNativeTags = true,
    @visibleForTesting RustRail? rail,
    @visibleForTesting NativeTagReader nativeRead = readNativeTags,
  })  : _artworkCache = artworkCache ?? LocalArtworkCache(),
        _parseLimit = parseLimit,
        _guard = guard,
        _useNativeTags = useNativeTags,
        _rail = rail ?? RustRail('tags'),
        _nativeRead = nativeRead;

  final LocalArtworkCache _artworkCache;

  /// How long a tag parse may run on its own isolate before it is taken for a
  /// parser loop and stopped. A healthy file takes milliseconds, even on a
  /// slow drive; this only has to tell "slow" from "never".
  final Duration _parseLimit;

  /// Bump this whenever a change here, or an `audio_metadata_reader` update,
  /// changes what a file reads as. Folders indexed before then are read in
  /// full once more, so the change reaches files that haven't changed since.
  ///
  /// 2: OGG and Opus files with one tag field the package can't parse keep
  /// their tags, length and cover, and so do FLACs their cover.
  /// 3: `audio_metadata_reader` 1.8.0. An MP3 with an odd track number
  /// (`A1`, `3 of 12`) keeps its other tags, and OGG and Opus files their
  /// album artist.
  /// 4: FLAC, OGG and Opus are read by the Rust core when the build has it:
  /// the first non-blank title and album, and a length read from the stream.
  /// 5: MP3 too. A UTF-8 frame holding Latin-1, or an ID3v1 tag alone, no
  /// longer drops the file's tags.
  /// 6: MP4 too, album artist (`aART`) included. An MP4 the package would
  /// loop on, or one with a CDDB track number of `A1`, keeps its tags.
  /// 7: WAV, AIFF and Monkey's Audio too, and APE tags on MP3. A WAV's `id3 `
  /// chunk is read, cover included, and a Monkey's Audio file has a length.
  /// 8: disc numbers, so multi-disc albums sort by disc (#85); Matroska/WebM
  /// and WavPack, and a FLAC behind an ID3v2 tag, read in Rust too. A file
  /// the Rust core doesn't take is no longer handed to the package.
  /// 9: ReplayGain, for "Normalize volume".
  static const int revision = 9;

  @override
  int get tagRevision => revision;

  /// The check that refuses a file the package's MP4 parser would loop on,
  /// run on the parse's isolate right before a parse on the second track.
  /// [Mp4BoxGuard.isSafeToParse]; replaceable only so a test can show a loop
  /// that gets past it is still stopped. Must be a top-level or static
  /// function, to cross to the isolate.
  final bool Function(File file) _guard;

  /// Whether reads start on the Rust core. False only in tests of the second
  /// track, such as the ones that fail a file's reads through [IOOverrides],
  /// which the Rust core's reads don't go through.
  final bool _useNativeTags;

  /// Switched to the package for the rest of the session by the first read
  /// the Rust core itself couldn't answer.
  final RustRail _rail;

  /// [readNativeTags]; replaceable so a test can break the core. Must be a
  /// top-level or static function, to cross to the isolate.
  final NativeTagReader _nativeRead;

  bool get _onRust => _useNativeTags && !_rail.switched;

  /// The isolate parses run on: started by the first read, kept for the next
  /// one, and replaced only after a parse runs past [_parseLimit] or the
  /// isolate dies (see [_ParserIsolate]).
  _ParserIsolate? _parser;

  /// The last parse handed to [_parser]. Parses run one at a time, each after
  /// the one before, so a parse's [_parseLimit] counts its own time on the
  /// isolate, never time spent queued behind another file.
  Future<void> _lastParse = Future<void>.value();

  int _parsersStarted = 0;

  /// How many parser isolates this reader has started: one for a whole scan,
  /// plus one for each parse that had to be stopped.
  @visibleForTesting
  int get parsersStarted => _parsersStarted;

  /// Stops the parser isolate once the parse in progress, if any, is done. A
  /// read after this starts another.
  Future<void> close() {
    final Future<void> closed = _lastParse.then((_) {
      _parser?.stop();
      _parser = null;
    });
    _lastParse = closed;
    return closed;
  }

  @override
  Future<void> retainArtwork(Set<Uri> live) => _artworkCache.retainOnly(live);

  @override
  Future<Set<Uri>> missingArtwork(Set<Uri> referenced) =>
      _artworkCache.missing(referenced);

  @override
  Future<LocalAudioMetadata?> readFromPath(String path) async =>
      (await readWithOutcome(path)).metadata;

  /// A read that came to nothing because the file could not be read: not a
  /// regular file (any more), a parse refused, thrown, stopped at its time
  /// limit or lost with its isolate, or an I/O error on the way.
  static const LocalMetadataRead _failed = (metadata: null, failed: true);

  @override
  Future<LocalMetadataRead> readWithOutcome(String path) async {
    try {
      final File file = File(path);
      // `await`, and an asynchronous `stat()` rather than `statSync()`, is
      // load-bearing: for a missing file or a directory it is the only point
      // in this method that reaches the event loop (a parse does too, by
      // waiting on the parser isolate). Without a real asynchronous call
      // there, this method would do all its work before returning an
      // already-completed Future. A caller awaiting that gets a
      // microtask, and the microtask queue drains completely before the event
      // loop runs again, so a scan of thousands of files would be one
      // unbroken chain with no frame rendered and no input handled from the
      // first file to the last. Measured on a 2000-iteration stand-in: zero
      // event-loop ticks with the synchronous check, one per file with this.
      // Switching this back to a synchronous check re-freezes the desktop UI
      // for the length of the scan, silently (see the test that asserts the
      // yield).
      //
      // `stat` rather than `exists` because it is the same one syscall and
      // answers strictly more: whether this is a regular file (a *directory*
      // named `Album.mp3` would read as "exists" and then fail deeper in),
      // and the size and mtime that identify which bytes any cached cover was
      // extracted from.
      final FileStat stat = await file.stat();
      if (stat.type != FileSystemEntityType.file) return _failed;
      final LocalFileStamp stamp = LocalFileStamp(
        sizeBytes: stat.size,
        modifiedAtMs: stat.modified.millisecondsSinceEpoch,
      );

      // A cover cached from an earlier scan needs no re-extraction: checking
      // first means a hit costs nothing beyond this stat, and only a genuine
      // miss asks the parser for the (possibly large) embedded picture. The
      // lookup is keyed by the stamp too, so a file re-tagged with new art
      // misses here and re-extracts rather than serving the cover from before
      // the edit.
      final File? cachedArtwork = await _artworkCache.cachedFile(path, stamp);
      final bool needsArtwork = cachedArtwork == null;

      final _Parsed? parsed =
          await _parseStoppably(path, getImage: needsArtwork);
      if (parsed?.coreFault ?? false) {
        _rail.trip(RustCoreUnavailable('the Rust tag reader gave no answer'));
      }
      if (parsed == null || parsed.failed) return _failed;
      final LocalAudioMetadata textMetadata =
          parsed.tags ?? LocalAudioMetadata.empty;

      Uri? artworkUri =
          cachedArtwork == null ? null : Uri.file(cachedArtwork.path);
      final TransferableTypedData? cover = parsed.cover;
      if (cover != null) {
        artworkUri = await _artworkCache.store(
          path,
          stamp,
          cover.materialize().asUint8List(),
        );
      }

      final LocalAudioMetadata result = LocalAudioMetadata(
        title: textMetadata.title,
        artist: textMetadata.artist,
        albumArtist: textMetadata.albumArtist,
        album: textMetadata.album,
        albumId: textMetadata.albumId,
        trackNumber: textMetadata.trackNumber,
        discNumber: textMetadata.discNumber,
        duration: textMetadata.duration,
        artworkUri: artworkUri,
        replayGain: textMetadata.replayGain,
      );
      // Read, and found nothing: a settled answer, unlike a failed read.
      return (metadata: result.isEmpty ? null : result, failed: false);
    } catch (_) {
      // Any failure is a failed read, never a failed scan: an I/O error on the
      // way says nothing about the tags, so nothing read before it is kept.
      // The path is not logged: a user's file path is private data (see
      // CONTRIBUTING, Privacy).
      return _failed;
    }
  }

  /// The file's tags, and its cover when [getImage] asks for it, read on the
  /// parser isolate; null for a file that fails to read, and for one whose
  /// read runs past [_parseLimit] (the isolate is killed then, and the next
  /// file gets a new one), so the track keeps its filename and the scan goes
  /// on.
  ///
  /// A read through the Rust core can still hang on a drive or a share that
  /// stops answering, and on the second track the package's MP4 parser loops
  /// forever, synchronously and without throwing, on some box layouts an
  /// interrupted encode leaves behind (see [Mp4BoxGuard]). Nothing on the
  /// isolate running either can end that, so every read runs where it can be
  /// stopped. The guard runs there too, right before a package parse, so the
  /// files that are already broken are refused at once rather than waited
  /// out.
  Future<_Parsed?> _parseStoppably(String path, {required bool getImage}) {
    final Future<_Parsed?> parsed =
        _lastParse.then((_) => _parseNext(path, getImage));
    _lastParse = parsed.then<void>((_) {}, onError: (Object _) {});
    return parsed;
  }

  Future<_Parsed?> _parseNext(String path, bool getImage) async {
    _ParserIsolate? parser = _parser;
    if (parser == null || !parser.isRunning) {
      parser = _parser =
          await _ParserIsolate.start(_guard, _nativeRead, _parseLimit);
      _parsersStarted++;
    }
    // Asked per read: the rail can switch between two reads.
    return parser.parse(path, getImage, _onRust, _parseLimit);
  }

  /// The parser isolate's entry point: hands back the port it listens on,
  /// then answers each request (a path, whether to pull out the cover, and
  /// whether to read on the Rust core) with [_parse].
  static void _serve(
    (SendPort, bool Function(File), NativeTagReader) message,
  ) {
    final (SendPort replies, guard, nativeRead) = message;
    final RawReceivePort requests = RawReceivePort((Object? request) {
      final (String path, bool getImage, bool onRust) =
          request! as (String, bool, bool);
      replies.send(_parse(path, getImage, guard, nativeRead, onRust));
    });
    replies.send(requests.sendPort);
  }

  /// A read that came to nothing because the file couldn't be read.
  static const _Parsed _unreadable =
      (tags: null, cover: null, failed: true, coreFault: false);

  /// One file's read, on the parser isolate: through the Rust core while
  /// [onRust], otherwise (or when the core gives no answer at all) through
  /// the package, behind [guard]. Only the few fields Linthra keeps cross
  /// back, and of the pictures only the one picked as the cover, as
  /// transferable bytes the reader takes over without copying them again.
  static _Parsed _parse(
    String path,
    bool getImage,
    bool Function(File file) guard,
    NativeTagReader nativeRead,
    bool onRust,
  ) {
    if (onRust) {
      NativeTagRead? native;
      try {
        native = nativeRead(path, getImage);
      } on Object {
        // The library or a symbol in it is missing: the core broke, not the
        // file. The package reads this one, and the rail every later one.
      }
      switch (native?.outcome) {
        case NativeTagOutcome.read:
          final Uint8List? cover = native!.cover;
          return (
            tags: native.tags,
            cover: cover == null
                ? null
                : TransferableTypedData.fromList(<TypedData>[cover]),
            failed: false,
            coreFault: false,
          );
        case NativeTagOutcome.notHandled:
          // Not a format the core takes, or one that doesn't hold together:
          // read, with nothing in it the library can use.
          return (tags: null, cover: null, failed: false, coreFault: false);
        case NativeTagOutcome.ioError:
          // Nothing is known about the tags.
          return _unreadable;
        case null:
          final _Parsed second = _parseWithPackage(path, getImage, guard);
          return (
            tags: second.tags,
            cover: second.cover,
            failed: second.failed,
            coreFault: true,
          );
      }
    }
    return _parseWithPackage(path, getImage, guard);
  }

  /// The second track: `audio_metadata_reader`, behind [guard].
  static _Parsed _parseWithPackage(
    String path,
    bool getImage,
    bool Function(File file) guard,
  ) {
    final File file = File(path);
    try {
      if (!guard(file)) return _unreadable;
    } catch (_) {
      // The guard reads the file first, so this is the file that couldn't be
      // read (a drive or a share answering with an I/O error, a file gone):
      // nothing is known about its tags.
      return _unreadable;
    }
    try {
      // Format-specific rather than the package's unified `readMetadata`:
      // that one folds ID3's TPE2 (album artist) into a single `artist`
      // field, which would lose the distinction the catalog groups albums by.
      final Object tag = readAllMetadata(file, getImage: getImage);
      final Picture? cover = getImage ? _bestCover(_picturesOf(tag)) : null;
      return (
        tags: _fromParserTag(tag),
        cover: cover == null
            ? null
            : TransferableTypedData.fromList(<TypedData>[cover.bytes]),
        failed: false,
        coreFault: false,
      );
    } catch (_) {
      // The parser gave up, or an I/O error it wraps the same way: nothing
      // read before it is kept.
      return _unreadable;
    }
  }

  /// The embedded pictures a parsed container carries, regardless of which
  /// format-specific field they live under. Every format but MP4 collects them
  /// as `pictures`; MP4's `covr` atom is modeled as a single nullable picture.
  static List<Picture> _picturesOf(Object tag) => switch (tag) {
        Mp3Metadata() => tag.pictures,
        ApeMetadata() => tag.pictures,
        VorbisMetadata() => tag.pictures,
        RiffMetadata() => tag.pictures,
        Mp4Metadata() =>
          tag.picture == null ? const <Picture>[] : <Picture>[tag.picture!],
        _ => const <Picture>[],
      };

  /// The picture to treat as *the* cover, when a file carries more than one
  /// (a front cover alongside a back cover or a band photo, say): the one
  /// explicitly tagged as the front cover, or the first attached picture when
  /// none is.
  static Picture? _bestCover(List<Picture> pictures) {
    for (final Picture picture in pictures) {
      if (picture.pictureType == PictureType.coverFront) return picture;
    }
    return pictures.isEmpty ? null : pictures.first;
  }

  /// Every non-blank value of a repeated field, joined: the spec's way to
  /// write a joint credit is to repeat the field.
  static String? _joined(List<String> values) {
    final List<String> kept = <String>[
      for (final String value in values)
        if (value.trim().isNotEmpty) value.trim(),
    ];
    return kept.isEmpty ? null : kept.join(', ');
  }

  /// Maps one parsed container to Linthra's source-agnostic holder.
  ///
  /// Only the fields the catalog can actually store are mapped. The package
  /// also exposes year and genre, which `Track` has nowhere to put, and a
  /// disc number this second track leaves to the Rust reader.
  ///
  /// Typed as [Object] on purpose: the package's common supertype (`ParserTag`)
  /// lives under `src/` and is not exported, and reaching into another
  /// package's private library to name it would be worse than matching the
  /// public container types directly.
  static LocalAudioMetadata? _fromParserTag(Object tag) {
    return switch (tag) {
      // ID3: TIT2 / TPE1 / TPE2 / TALB. The one format where the track artist
      // and the album artist are unambiguously separate.
      Mp3Metadata() => _metadata(
          title: tag.songName,
          artist: tag.leadPerformer,
          albumArtist: tag.bandOrOrchestra,
          album: tag.album,
          trackNumber: tag.trackNumber,
          duration: tag.duration,
        ),
      // APEv2 names its album artist outright.
      ApeMetadata() => _metadata(
          title: tag.title,
          artist: tag.artist,
          albumArtist: tag.albumArtist,
          album: tag.album,
          trackNumber: tag.trackNumber,
          duration: tag.duration,
        ),
      // Vorbis comments (FLAC, OGG, Opus): ARTIST, and ALBUMARTIST apart
      // from it, each joined when repeated.
      VorbisMetadata() => _metadata(
          title: tag.title.firstOrNull,
          artist: _joined(tag.artist),
          albumArtist: _joined(tag.albumArtist),
          album: tag.album.firstOrNull,
          trackNumber: tag.trackNumber.firstOrNull,
          duration: tag.duration,
        ),
      // iTunes-style atoms. The package does not read `aART`, so no album
      // artist.
      Mp4Metadata() => _metadata(
          title: tag.title,
          artist: tag.artist,
          album: tag.album,
          trackNumber: tag.trackNumber,
          duration: tag.duration,
        ),
      // RIFF INFO chunks (WAV), which have no album-artist concept at all.
      RiffMetadata() => _metadata(
          title: tag.title,
          artist: tag.artist,
          album: tag.album,
          trackNumber: tag.trackNumber,
          duration: tag.duration,
        ),
      _ => null,
    };
  }

  /// Builds the holder, or null when the file carried nothing usable.
  ///
  /// Blank and whitespace-only tags (common in files written by sloppy
  /// taggers) are normalized to absent here so the mapper's filename fallback wins
  /// instead of a track showing an empty title. A non-positive track number is
  /// meaningless as an index and folds to null the same way.
  static LocalAudioMetadata? _metadata({
    String? title,
    String? artist,
    String? albumArtist,
    String? album,
    int? trackNumber,
    Duration? duration,
  }) {
    final LocalAudioMetadata metadata = LocalAudioMetadata(
      title: _blankToNull(title),
      artist: _blankToNull(artist),
      albumArtist: _blankToNull(albumArtist),
      album: _blankToNull(album),
      trackNumber:
          (trackNumber != null && trackNumber > 0) ? trackNumber : null,
      duration:
          (duration != null && duration > Duration.zero) ? duration : null,
    );
    return metadata.isEmpty ? null : metadata;
  }

  static String? _blankToNull(String? value) {
    if (value == null) return null;
    final String trimmed = value.trim();
    return trimmed.isEmpty ? null : trimmed;
  }
}

/// Reads one file's tags through the Rust core: [NativeTags.read].
typedef NativeTagReader = NativeTagRead? Function(String path, bool withCover);

/// [NativeTags.read], as a [NativeTagReader].
NativeTagRead? readNativeTags(String path, bool withCover) =>
    NativeTags.read(path, withCover: withCover);

/// What a read sends back: the file's tags (none when it holds nothing
/// usable), and the picture picked as its cover when one was asked for and
/// there is one. [failed] when the file couldn't be read. [coreFault] when
/// the Rust core gave no answer at all, so the package read it instead.
typedef _Parsed = ({
  LocalAudioMetadata? tags,
  TransferableTypedData? cover,
  bool failed,
  bool coreFault,
});

/// The reply [_ParserIsolate] gets when its isolate is gone. Never a parse's
/// answer, which is a [_Parsed] or null.
const String _exited = 'exited';

/// The isolate a [FilesystemLocalMetadataReader] runs its parses on, one at a
/// time, kept from file to file so a scan starts one isolate rather than one
/// per file.
///
/// It is killed outright when a parse runs past its limit: a parser loop
/// never gives its isolate back to the event loop to hear anything gentler.
/// If it dies on its own, the read waiting on it is answered (with null) at
/// once, not when its limit runs out. Either way the reader starts a new one
/// for the next file.
final class _ParserIsolate {
  _ParserIsolate._(this._isolate, this._requests, this._inbox) {
    _inbox.handler = _receive;
  }

  final Isolate _isolate;
  final SendPort _requests;

  /// Where answers, and the exit notice, arrive. It doesn't keep the reader's
  /// isolate alive: an idle parser is no reason for anything to stay up.
  final RawReceivePort _inbox;

  Completer<Object?>? _answer;
  bool _running = true;

  bool get isRunning => _running;

  static Future<_ParserIsolate> start(
    bool Function(File file) guard,
    NativeTagReader nativeRead,
    Duration limit,
  ) async {
    final Completer<Object?> hello = Completer<Object?>();
    final RawReceivePort inbox = RawReceivePort((Object? message) {
      if (!hello.isCompleted) hello.complete(message);
    })
      ..keepIsolateAlive = false;
    Isolate? isolate;
    try {
      // Started paused, so the exit listener is on before it can exit.
      isolate = await Isolate.spawn(
        FilesystemLocalMetadataReader._serve,
        (inbox.sendPort, guard, nativeRead),
        paused: true,
        debugName: 'tag parser',
      );
      isolate.addOnExitListener(inbox.sendPort, response: _exited);
      isolate.resume(isolate.pauseCapability!);
      final Object? requests =
          await hello.future.timeout(limit, onTimeout: () => null);
      if (requests is! SendPort) {
        throw StateError('the tag parser isolate did not start');
      }
      return _ParserIsolate._(isolate, requests, inbox);
    } catch (_) {
      isolate?.kill(priority: Isolate.immediate);
      inbox.close();
      rethrow;
    }
  }

  /// [path]'s parse, or null: refused or failed, run past [limit] (this
  /// isolate is stopped then), or this isolate died on it.
  Future<_Parsed?> parse(
    String path,
    bool getImage,
    bool onRust,
    Duration limit,
  ) async {
    final Completer<Object?> answer = _answer = Completer<Object?>();
    _requests.send((path, getImage, onRust));
    final Object? reply = await answer.future.timeout(
      limit,
      onTimeout: () {
        stop();
        return null;
      },
    );
    return reply is _Parsed ? reply : null;
  }

  void _receive(Object? message) {
    if (message == _exited) {
      _running = false;
      _inbox.close();
    }
    final Completer<Object?>? answer = _answer;
    _answer = null;
    answer?.complete(message);
  }

  /// Kills the isolate, answering a parse still waiting on it with null.
  void stop() {
    if (!_running) return;
    _running = false;
    _isolate.kill(priority: Isolate.immediate);
    _inbox.close();
    final Completer<Object?>? answer = _answer;
    _answer = null;
    answer?.complete(null);
  }
}
