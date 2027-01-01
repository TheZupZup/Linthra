import 'dart:async';

import '../../catalog/library_grouping.dart';
import '../../models/album.dart';
import '../../models/artist.dart';
import '../../models/local_file_stamp.dart';
import '../../models/track.dart';
import '../../native/api/scan.dart' as rust;
import '../../native/linthra_bridge.dart';
import '../../native/linthra_core_ffi.dart';
import '../../native/native_document_plan.dart';
import '../../native/native_scan_plan.dart';
import '../../services/local_playable_uri_resolver.dart';
import '../../services/music_source.dart';
import 'android_media_library.dart';
import 'audio_file_scanner.dart';
import 'audio_file_types.dart';
import 'cue_sheet.dart';
import 'directory_readability.dart';
import 'folder_location.dart';
import 'local_audio_metadata.dart';
import 'local_file_stat.dart';
import 'local_metadata_reader.dart';
import 'local_root_fault.dart';
import 'local_scan_report.dart';
import 'local_track_mapper.dart';
import 'native_audio_file_scanner.dart';
import 'saf_document_lister.dart';

/// The tracks a local scan discovered, paired with a secret-free
/// [LocalScanReport] describing what the scan saw.
class LocalScan {
  const LocalScan({
    required this.tracks,
    required this.report,
    this.stamps = const <String, LocalFileStamp>{},
    this.unreadableDirectories = const <String>[],
    this.hasUnlocatedReadFailures = false,
    this.vanished = const <String>{},
    this.foundNoFiles = false,
  });

  final List<Track> tracks;
  final LocalScanReport report;

  /// What each discovered file looked like on disk, keyed by [Track.uri].
  ///
  /// Empty for the sources that have no such thing: MediaStore rows, and any
  /// scan running without a [LocalFileStatReader].
  /// A track missing from here is stored with no stamp, and a track with no
  /// stamp is re-parsed on the next scan, which is what scanning did before
  /// incremental scans existed.
  final Map<String, LocalFileStamp> stamps;

  /// The subfolders the walk could not list, as absolute paths.
  ///
  /// A file under one of these is missing from [tracks] because the walk never
  /// saw it, not because it is gone, so the files indexed under them are kept
  /// rather than removed. Empty when the walk read everything, and for a walk
  /// that cannot name what it missed (see [hasUnlocatedReadFailures]).
  final List<String> unreadableDirectories;

  /// The walk could not read part of the folder and cannot say which part.
  ///
  /// Android's SAF walk counts the subfolders it could not list (a card pulled
  /// mid-walk, a provider that stopped answering) but does not name them, so
  /// any file indexed under this folder could be one it missed, and all of
  /// them are kept until a walk reads the whole folder again.
  final bool hasUnlocatedReadFailures;

  /// The files the walk listed that could then be neither stat'ed nor read,
  /// whose rows were kept as they were (they are in [tracks] under their old
  /// path). The walk saw them, and then they were not there to read: moved or
  /// deleted while the scan ran, or on a drive that went away.
  final Set<String> vanished;

  /// A walk of a filesystem folder that found no files at all, not even ones
  /// that aren't music. Said only of a walk that read everything ([isComplete]):
  /// that is the state a drive or network share that isn't mounted leaves its
  /// mount point in, and not just a folder with no music in it.
  final bool foundNoFiles;

  /// Whether the walk read the whole folder, so that a file it did not return
  /// is really gone.
  bool get isComplete =>
      unreadableDirectories.isEmpty && !hasUnlocatedReadFailures;
}

/// A [MusicSource] that scans audio files already present on the device.
///
/// Three storage strategies sit behind it:
///  - filesystem paths on desktop/Linux;
///  - Android SAF `content://` trees for a targeted folder grant;
///  - Android MediaStore when the user explicitly selects "All music on this
///    device" and grants the normal Music and audio runtime permission.
///
/// Every seam is injectable so scanning stays testable without a real disk,
/// device, permission dialog, or platform channel.
class LocalMusicSource implements MusicSource {
  const LocalMusicSource({
    required this.folderPath,
    AudioFileScanner scanner = const NativeAudioFileScanner(),
    SafDocumentLister safDocumentLister = const UnsupportedSafDocumentLister(),
    AndroidMediaLibrary androidMediaLibrary =
        const UnsupportedAndroidMediaLibrary(),
    LocalMetadataReader metadataReader = const UnsupportedLocalMetadataReader(),
    LocalFileStatReader statReader = const UnsupportedLocalFileStatReader(),
    DirectoryReadability presence = const IoDirectoryReadability(),
    Duration stallLimit = storageStallLimit,
    Map<String, StampedTrack> alreadyIndexed = const <String, StampedTrack>{},
    bool readUnchanged = false,
    Set<Uri> missingArtwork = const <Uri>{},
  })  : _scanner = scanner,
        _safDocumentLister = safDocumentLister,
        _androidMediaLibrary = androidMediaLibrary,
        _metadataReader = metadataReader,
        _statReader = statReader,
        _presence = presence,
        _stallLimit = stallLimit,
        _alreadyIndexed = alreadyIndexed,
        _readUnchanged = readUnchanged,
        _missingArtwork = missingArtwork;

  /// Filesystem path, SAF tree URI, [FolderLocation.androidMediaStoreAudio], or
  /// null when the user has not configured local music.
  final String? folderPath;

  final AudioFileScanner _scanner;
  final SafDocumentLister _safDocumentLister;
  final AndroidMediaLibrary _androidMediaLibrary;
  final LocalMetadataReader _metadataReader;

  /// Reads the size and mtime an incremental scan compares against what was
  /// stored. The default reads nothing, so every file is parsed: a scan that
  /// was not handed a stat reader behaves exactly as scans did before
  /// incremental scans existed.
  final LocalFileStatReader _statReader;

  /// Asks whether a selected folder still answers, when reading one of its
  /// files never came back.
  final DirectoryReadability _presence;

  /// How long a file's tags may take to come back before the read counts as
  /// one that stalled. See [storageStallLimit].
  final Duration _stallLimit;

  /// What the catalog already holds for this source, keyed by file path, so a
  /// file whose stamp is unchanged can be carried over without being opened.
  /// Empty means "nothing is known", which parses everything: the safe default,
  /// and the one a full rescan asks for.
  final Map<String, StampedTrack> _alreadyIndexed;

  /// Reads every file, unchanged ones included, because the way tags are read
  /// changed since they were indexed. [_alreadyIndexed] still stands in
  /// for a file whose read fails: it read fine before, and an unchanged file
  /// has the same tags, so the row it had beats one built from its file name.
  /// That file is stored without its stamp, so the next scan reads it again.
  final bool _readUnchanged;

  /// Covers that rows in [_alreadyIndexed] point at and that the reader's
  /// artwork cache no longer holds (see [LocalArtworkInventory]). A row whose
  /// cover is one of these is not reused even when its file is unchanged: the
  /// file is read again, which is what brings the cover back.
  final Set<Uri> _missingArtwork;

  @override
  String get id => 'local';

  @override
  String get displayName => 'Local music';

  @override
  Future<List<Track>> fetchTracks() async => (await scanTracks()).tracks;

  Future<LocalScan> scanTracks() async {
    final String? folder = folderPath;
    if (folder == null || folder.isEmpty) {
      return const LocalScan(
        tracks: <Track>[],
        report: LocalScanReport(
          folderSelected: false,
          isContentUri: false,
          filesVisited: 0,
          audioCandidates: 0,
          skippedUnsupported: 0,
          readFailures: 0,
          rootsScanned: 0,
        ),
      );
    }

    final FolderLocation location = FolderLocation.parse(folder);
    if (location.isAndroidMediaStore) {
      return _scanAndroidMediaStore();
    }
    if (location.isContentUri) {
      return _scanSaf(folder);
    }
    return _scanFiles(folder, isContentUri: false);
  }

  Future<LocalScan> _scanAndroidMediaStore() async {
    final SafScanResult result = await _androidMediaLibrary.listDeviceAudio();
    return _scanDocuments(result, isContentUri: false, isDeviceLibrary: true);
  }

  /// Walks an Android SAF tree through the content resolver. Falls back to the
  /// filesystem path scanner only when SAF traversal isn't available here.
  Future<LocalScan> _scanSaf(String folder) async {
    try {
      final SafScanResult result =
          await _safDocumentLister.listAudioDocuments(folder, known: _known());
      return _scanDocuments(result, isContentUri: true);
    } on SafUnsupportedException {
      return _scanFiles(folder, isContentUri: true);
    }
  }

  /// The songs whose tags the walk doesn't have to read again when their file
  /// is the same.
  Map<String, SafKnownDocument> _known() => <String, SafKnownDocument>{
        if (!_readUnchanged)
          for (final MapEntry<String, StampedTrack> row
              in _alreadyIndexed.entries)
            if (row.value.stamp case final LocalFileStamp stamp)
              row.key: (
                stamp: stamp,
                hasCover: row.value.track.artworkUri?.scheme == 'file',
              ),
      };

  /// Turns content-resolver rows (SAF or MediaStore) into local tracks using the
  /// same mapper, so title/artist/album/duration/track-number behavior stays
  /// identical across Android's two local-library modes.
  ///
  /// Which rows are audio, and which tracks a SAF tree's CUE sheets cut from
  /// them, is decided in the Rust core
  /// (native/linthra_core/src/scan/documents.rs).
  LocalScan _scanDocuments(
    SafScanResult result, {
    required bool isContentUri,
    bool isDeviceLibrary = false,
  }) {
    final List<SafAudioDocument> documents = result.documents;
    final List<SafCueSheet> sheets = result.cueSheets;
    final List<NativeDocumentEntry> plan = NativeDocumentPlan.plan(
      documents: <NativeListedDocument>[
        for (final SafAudioDocument d in documents)
          (
            uri: d.uri,
            name: d.name,
            relativePath: d.relativePath,
            mimeType: d.mimeType,
          ),
      ],
      sheets: <NativeListedSheet>[
        for (final SafCueSheet s in sheets)
          (relativePath: s.relativePath, contents: s.contents),
      ],
      splitBySheets: isContentUri && !isDeviceLibrary,
    );
    final Map<String, LocalFileStamp> stamps = <String, LocalFileStamp>{};
    int reused = 0;
    final List<Track> tracks = <Track>[];
    for (final NativeDocumentEntry entry in plan) {
      final SafAudioDocument audio = documents[entry.document];
      final StampedTrack? indexed = _alreadyIndexed[audio.uri];
      if (entry.cue != null || isDeviceLibrary) {
        tracks.add(_documentTrack(entry, documents, sheets, indexed));
        continue;
      }
      if (audio.unchanged && indexed != null) {
        tracks.add(indexed.track);
        if (indexed.stamp case final LocalFileStamp stamp) {
          stamps[audio.uri] = stamp;
        }
        reused++;
        continue;
      }
      // The same rules as for a file on a path: a read that failed doesn't
      // replace a row that was right, and is tried again by the next scan.
      final NativeScanSettled settled = NativeScanPlan.settle(
        stamp: audio.stamp,
        indexed: indexed,
        cue: const <NativeScanCueEntry>[],
        readUnchanged: _readUnchanged,
        hasTags: audio.metadata != null,
        failed: audio.readFailed,
      );
      tracks.add(
        settled.keep && indexed != null
            ? indexed.track
            : _documentTrack(entry, documents, sheets, indexed),
      );
      if (audio.stamp case final LocalFileStamp stamp when settled.stamp) {
        stamps[audio.uri] = stamp;
      }
    }
    final int candidates = result.documents.length;
    final int imported = tracks.length;
    final int skipped =
        result.filesVisited > candidates ? result.filesVisited - candidates : 0;
    return LocalScan(
      tracks: tracks,
      stamps: stamps,
      // The native walk sends back how many subfolders it skipped, not which,
      // so nothing it did not return may be called deleted. MediaStore always
      // reports none: it answers a query and walks no folders.
      hasUnlocatedReadFailures: result.readFailures > 0,
      report: LocalScanReport(
        folderSelected: true,
        isContentUri: isContentUri,
        isDeviceLibrary: isDeviceLibrary,
        filesVisited: result.filesVisited,
        foldersVisited: result.foldersVisited,
        audioCandidates: candidates,
        importedTracks: imported,
        reusedTracks: reused,
        skippedUnsupported: skipped,
        readFailures: result.readFailures,
      ),
    );
  }

  static Track _documentTrack(
    NativeDocumentEntry entry,
    List<SafAudioDocument> documents,
    List<SafCueSheet> sheets,
    StampedTrack? indexed,
  ) {
    final SafAudioDocument audio = documents[entry.document];
    final NativeDocumentCue? cue = entry.cue;
    final int? sheetIndex = entry.sheet;
    if (cue == null || sheetIndex == null) {
      return LocalTrackMapper.fromSafDocument(audio);
    }
    final SafCueSheet sheet = sheets[sheetIndex];
    final int? endMs = cue.endMs;
    return LocalTrackMapper.fromCueTrack(
      CueSheetTrack(
        number: cue.number,
        audioPath: audio.uri,
        start: Duration(milliseconds: cue.startMs),
        end: endMs == null ? null : Duration(milliseconds: endMs),
        title: cue.title,
        performer: cue.performer,
        album: cue.album,
        albumPerformer: cue.albumPerformer,
      ),
      cuePath: sheet.uri,
      // A sheet put next to a song that was there already: its tags weren't
      // read this time, so they come from its row.
      metadata: audio.metadata ?? _metadataOf(indexed?.track),
      scanRoot: '',
      cueSheetSizeBytes: sheet.sizeBytes,
      cueSheetModifiedAtMs: sheet.modifiedAtMs,
    );
  }

  static LocalAudioMetadata? _metadataOf(Track? track) => track == null
      ? null
      : LocalAudioMetadata(
          title: track.title,
          artist: track.artistName,
          albumArtist: track.albumArtistName,
          album: track.albumName,
          duration: track.duration > Duration.zero ? track.duration : null,
          artworkUri: track.artworkUri,
          replayGain: track.replayGain,
        );

  /// Walks [folder] and turns every supported file into a track, **parsing
  /// only the ones that are not already indexed exactly as they are on disk**.
  ///
  /// The incremental rule is one comparison. Each candidate is stat'ed (one
  /// syscall) for its size and mtime; if the catalog already holds a track for
  /// that path with the identical stamp, the stored track is reused verbatim
  /// and its tags are never read again. Anything else falls through to the full
  /// parse: a new file, a file whose size or mtime moved, a file the stat
  /// failed on, a file whose cover the artwork cache no longer holds, and
  /// every file at all when nothing was handed in (the full-rescan path, and
  /// every platform without a stat reader).
  ///
  /// Reuse is deliberately *verbatim*. The stored track was built by this same
  /// mapper, from this same path, under this same root, so rebuilding it would
  /// produce the same object with more work; and reusing it is what keeps a
  /// rescan from touching rows that did not change.
  ///
  /// The rules are the Rust core's: which listed files are audio or CUE
  /// sheets, and which tracks those sheets cut (src/scan/listing.rs); reuse
  /// or read, and then which row a read file gets (src/scan/incremental.rs,
  /// through [NativeScanPlan]). This sequences the walk, the stamps and the
  /// tag reads around them, through the injected seams.
  Future<LocalScan> _scanFiles(
    String folder, {
    required bool isContentUri,
  }) async {
    final List<String> unreadable = <String>[];
    int unopenable = 0;
    final List<String> files = await _scanner.listFiles(
      folder,
      onUnreadableDirectory: unreadable.add,
      onUnopenableName: (_) => unopenable++,
    );
    final List<Track> tracks = <Track>[];
    final Map<String, LocalFileStamp> stamps = <String, LocalFileStamp>{};
    final Set<String> vanished = <String>{};
    final List<String> audio = <String>[];
    final List<String> cuePaths = <String>[];
    for (final String path in files) {
      switch (AudioFileTypes.kindOf(path)) {
        case LinthraScanKind.audio:
          audio.add(path);
        case LinthraScanKind.sheet:
          cuePaths.add(path);
      }
    }
    final Map<String, LocalFileStamp?> stampedAhead =
        await _stampAhead(<String>[...cuePaths, ...audio]);
    Future<LocalFileStamp?> stampOf(String path) async =>
        stampedAhead.containsKey(path)
            ? stampedAhead[path]
            : _statReader.stamp(path);
    // Every sheet is stamped before any is read, so a sheet that changes in
    // between is read again by the next scan.
    final Map<String, LocalFileStamp?> cueSheetStamps =
        <String, LocalFileStamp?>{
      for (final String cuePath in cuePaths) cuePath: await stampOf(cuePath),
    };
    final Map<int, List<rust.SheetCut>> cutsByAudio =
        <int, List<rust.SheetCut>>{};
    for (final rust.SheetCut cut in await _cutBySheets(audio, cuePaths)) {
      cutsByAudio.putIfAbsent(cut.audio, () => <rust.SheetCut>[]).add(cut);
    }
    int reused = 0;
    for (int a = 0; a < audio.length; a++) {
      final String path = audio[a];
      final LocalFileStamp? stamp = await stampOf(path);
      if (stamp != null) stamps[path] = stamp;

      final List<rust.SheetCut>? cuts = cutsByAudio[a];
      if (cuts != null) {
        stamps.remove(path);
        final List<({String cuePath, CueSheetTrack track, String uri})>
            identified = <({String cuePath, CueSheetTrack track, String uri})>[
          for (final rust.SheetCut cut in cuts)
            (
              cuePath: cuePaths[cut.sheet],
              track: _cueTrack(cut),
              uri: cut.uri,
            ),
        ];
        final List<NativeScanCueEntry> cue = <NativeScanCueEntry>[
          for (final entry in identified)
            (
              sheet: cueSheetStamps[entry.cuePath],
              indexed: _alreadyIndexed[entry.uri],
            ),
        ];
        if (NativeScanPlan.reuse(
          stamp: stamp,
          indexed: null,
          cue: cue,
          missingArtwork: _missingArtwork,
          readUnchanged: _readUnchanged,
        )) {
          for (final entry in identified) {
            tracks.add(_alreadyIndexed[entry.uri]!.track);
            stamps[entry.uri] = stamp!;
            reused++;
          }
          continue;
        }

        LocalMetadataRead read;
        try {
          read = await _readTags(path).timeout(_stallLimit);
        } on TimeoutException {
          if (!isContentUri) {
            final LocalRootFault? gone =
                await _presence.inspect(folder).timeout(
                      _stallLimit,
                      onTimeout: () => LocalRootFault.unavailable,
                    );
            if (gone != null) throw interruptedScanException(folder, gone);
          }
          read = (metadata: null, failed: true);
        }
        final NativeScanSettled settled = NativeScanPlan.settle(
          stamp: stamp,
          indexed: null,
          cue: cue,
          readUnchanged: _readUnchanged,
          hasTags: read.metadata != null,
          failed: read.failed,
        );
        if (settled.keep) {
          for (final entry in identified) {
            tracks.add(_alreadyIndexed[entry.uri]!.track);
            if (settled.stamp && stamp != null) stamps[entry.uri] = stamp;
            if (settled.reused) reused++;
          }
          continue;
        }
        for (final entry in identified) {
          final Track track = LocalTrackMapper.fromCueTrack(
            entry.track,
            cuePath: entry.cuePath,
            metadata: read.metadata,
            scanRoot: folder,
            cueSheetSizeBytes: cueSheetStamps[entry.cuePath]?.sizeBytes,
            cueSheetModifiedAtMs: cueSheetStamps[entry.cuePath]?.modifiedAtMs,
          );
          tracks.add(track);
          if (settled.stamp && stamp != null) stamps[track.uri] = stamp;
        }
        continue;
      }

      final StampedTrack? indexed = _alreadyIndexed[path];
      if (NativeScanPlan.reuse(
        stamp: stamp,
        indexed: indexed,
        cue: const <NativeScanCueEntry>[],
        missingArtwork: _missingArtwork,
        readUnchanged: _readUnchanged,
      )) {
        tracks.add(indexed!.track);
        reused++;
        continue;
      }

      LocalMetadataRead read;
      try {
        read = await _readTags(path).timeout(_stallLimit);
      } on TimeoutException {
        // The read never came back, and stays blocked where it is: the file is
        // on storage that stopped answering. If the folder itself no
        // longer answers either, every file left would stall the same way,
        // one limit each, so the folder is given up as one the scan couldn't
        // read, and keeps its music.
        if (!isContentUri) {
          final LocalRootFault? gone = await _presence.inspect(folder).timeout(
                _stallLimit,
                onTimeout: () => LocalRootFault.unavailable,
              );
          if (gone != null) throw interruptedScanException(folder, gone);
        }
        read = (metadata: null, failed: true);
      }
      // Which row the file gets now (native/linthra_core/src/scan/
      // incremental.rs). A read that says nothing new never throws away a
      // row that was right: a file listed by the walk and then gone, or an
      // unchanged one read again for its cover or for a new way of reading
      // tags, keeps its row. A row whose read failed is stored without its
      // stamp, so the next scan reads the file again instead of keeping a
      // row built from its file name for good.
      final NativeScanSettled settled = NativeScanPlan.settle(
        stamp: stamp,
        indexed: indexed,
        cue: const <NativeScanCueEntry>[],
        readUnchanged: _readUnchanged,
        hasTags: read.metadata != null,
        failed: read.failed,
      );
      if (!settled.stamp) stamps.remove(path);
      if (settled.keep) {
        tracks.add(indexed!.track);
        if (settled.vanished) vanished.add(path);
        if (settled.reused) reused++;
        continue;
      }
      tracks.add(LocalTrackMapper.fromPath(
        path,
        metadata: read.metadata,
        scanRoot: folder,
      ));
    }
    final int visited = files.length;
    final int candidates = tracks.length;
    return LocalScan(
      tracks: tracks,
      stamps: stamps,
      unreadableDirectories: List<String>.unmodifiable(unreadable),
      vanished: Set<String>.unmodifiable(vanished),
      foundNoFiles: files.isEmpty && unreadable.isEmpty && unopenable == 0,
      report: LocalScanReport(
        folderSelected: true,
        isContentUri: isContentUri,
        filesVisited: visited,
        foldersVisited: 0,
        audioCandidates: candidates,
        importedTracks: candidates,
        reusedTracks: reused,
        skippedUnsupported: visited - candidates,
        // Counted the way the SAF walk counts them, so the Settings card and
        // the diagnostics line say "unreadable" on desktop too.
        readFailures: unreadable.length,
        unopenableNames: unopenable,
      ),
    );
  }

  /// The tracks the sheets at [cuePaths] cut from [audio], read and cut in
  /// the Rust core (native/linthra_core/src/scan/listing.rs). A sheet that
  /// can't be read within [_stallLimit] cuts nothing, so its audio stays in
  /// the library on its own.
  Future<List<rust.SheetCut>> _cutBySheets(
    List<String> audio,
    List<String> cuePaths,
  ) async {
    if (audio.isEmpty || cuePaths.isEmpty) return const <rust.SheetCut>[];
    await LinthraBridgeLoader.ensureReady();
    return rust.cutBySheets(
      audio: audio,
      sheets: cuePaths,
      stallLimitMs: _stallLimit.inMilliseconds,
    );
  }

  static CueSheetTrack _cueTrack(rust.SheetCut cut) {
    final int? endMs = cut.endMs;
    return CueSheetTrack(
      number: cut.number,
      audioPath: cut.file,
      start: Duration(milliseconds: cut.startMs),
      end: endMs == null ? null : Duration(milliseconds: endMs),
      title: cut.title,
      performer: cut.performer,
      album: cut.album,
      albumPerformer: cut.albumPerformer,
    );
  }

  /// The stamps of [paths], taken in one call when the stat reader can
  /// ([LocalFileStampBatch]). A path it left unanswered is missing here, and
  /// stamped on its own when its turn comes.
  ///
  /// Taking them all before any file is read keeps each stamp older than the
  /// read it goes with, as stamping right before the read does: a file
  /// changed in between is read again by the next scan.
  Future<Map<String, LocalFileStamp?>> _stampAhead(List<String> paths) async {
    final LocalFileStatReader reader = _statReader;
    if (reader is! LocalFileStampBatch) return <String, LocalFileStamp?>{};
    final List<LocalFileStamp?> stamps =
        await (reader as LocalFileStampBatch).stampAll(paths);
    return <String, LocalFileStamp?>{
      for (int i = 0; i < stamps.length && i < paths.length; i++)
        paths[i]: stamps[i],
    };
  }

  /// [path]'s tags, and whether a null is a failed read. A reader that can't
  /// tell ([LocalMetadataReadOutcomes]) answers with no tags.
  Future<LocalMetadataRead> _readTags(String path) async {
    final LocalMetadataReader reader = _metadataReader;
    if (reader is LocalMetadataReadOutcomes) {
      return (reader as LocalMetadataReadOutcomes).readWithOutcome(path);
    }
    return (metadata: await reader.readFromPath(path), failed: false);
  }

  @override
  Future<List<Album>> fetchAlbums() async => groupAlbums(await fetchTracks());

  @override
  Future<List<Artist>> fetchArtists() async =>
      groupArtists(await fetchTracks());

  @override
  Future<Uri?> resolvePlayableUri(Track track) async =>
      LocalPlayableUriResolver.playableUriFor(track.uri);
}
