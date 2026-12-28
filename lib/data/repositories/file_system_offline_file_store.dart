import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../core/native/api/offline_files.dart' as rust;
import '../../core/native/linthra_bridge.dart';
import '../../core/repositories/offline_file_store.dart';

export '../../core/native/api/offline_files.dart' show OfflineFaults;

/// The app's [OfflineFileStore]: keeps downloaded audio in an app-private
/// directory under the application *support* location (not the OS cache, which
/// can be reclaimed at any time), so explicit user downloads survive restarts
/// until the user removes them.
///
/// The files are read and written in the Rust core
/// (native/linthra_core/src/offline_files.rs): a download goes to a `.part`
/// temp file as it arrives and is renamed into place only once every byte is
/// there, a leftover temp is swept at the next launch, and a name is built so
/// it never leaves the folder.
///
/// The base directory is injected so tests can point it at a temp folder; the
/// app uses `path_provider`'s application-support directory by default.
///
/// Security: the cache file name is built only from the *non-secret* track id -
/// sanitized to filename-safe characters so an odd id can't escape the offline
/// directory - never from a token or an authenticated URL.
class FileSystemOfflineFileStore implements OfflineFileStore, OfflineDisk {
  FileSystemOfflineFileStore({
    Future<Directory> Function()? directory,
    @visibleForTesting rust.OfflineFaults? faults,
  })  : _directory = directory ?? _defaultDirectory,
        _faults = faults;

  final Future<Directory> Function() _directory;

  /// A disk that misbehaves on cue, for tests.
  final rust.OfflineFaults? _faults;

  /// Files modified after this may be ones this run is writing, so
  /// [removeAbandoned] never takes them: when this store was created, less a
  /// margin, since file times come from a coarser clock than [DateTime.now]
  /// (and are whole seconds on some filesystems).
  final DateTime _sweepCutoff =
      DateTime.now().subtract(const Duration(seconds: 10));

  /// Whether [removeAbandoned] has run.
  bool _sweptAbandoned = false;

  /// How many drafts have their temp file open, so a test can tell a
  /// failure didn't leave one open.
  @visibleForTesting
  static int get openDrafts => rust.openOfflineDrafts();

  static Future<Directory> _defaultDirectory() async {
    final Directory base = await getApplicationSupportDirectory();
    return Directory(p.join(base.path, 'offline_audio'));
  }

  Future<String> _dir() async {
    await LinthraBridgeLoader.ensureReady();
    return (await _directory()).path;
  }

  @override
  Future<OfflineFileDraft> createDraft(String trackId) async {
    final String dir = await _dir();
    // A name of its own for every draft: a download and a pre-cache of the
    // same track can be fetching at once. Still ends in the temp suffix, so
    // nothing ever mistakes it for a cache file and a leftover is cleared.
    final rust.OfflineDraft draft = await _rethrown(
      () => rust.createOfflineDraft(
        dir: dir,
        trackId: _units(trackId),
        faults: _faults,
      ),
    );
    return _RustDraft(draft);
  }

  @override
  Future<String?> pathFor(String fileName) async =>
      rust.offlineFilePath(dir: await _dir(), name: fileName);

  @override
  Future<int?> sizeFor(String fileName) async =>
      rust.offlineFileSize(dir: await _dir(), name: fileName);

  /// Deletes the file. One already gone is no error: a clear or an eviction
  /// deleting the same file alongside could take it between a check and the
  /// delete.
  @override
  Future<void> delete(String fileName) async {
    final String dir = await _dir();
    await _rethrown(() => rust.deleteOfflineFile(dir: dir, name: fileName));
  }

  @override
  Future<void> removeAbandoned(
    Set<String> referenced, {
    bool temporaryOnly = false,
  }) async {
    // Once: the repository asks at its startup load, before it writes
    // anything, and a repository built again later shares this store while
    // the first one may still be writing.
    if (_sweptAbandoned) return;
    _sweptAbandoned = true;
    try {
      // Best-effort: the cache works the same with the leftovers in place.
      await rust.removeAbandonedOfflineFiles(
        dir: await _dir(),
        referenced: referenced.toList(),
        temporaryOnly: temporaryOnly,
        cutoffMicros: _sweepCutoff.microsecondsSinceEpoch,
      );
    } on Object {
      // As above.
    }
  }

  @override
  Future<int?> freeBytes() async {
    try {
      return await rust.offlineFreeBytes(dir: await _dir());
    } on Object {
      return null;
    }
  }

  @override
  Future<void> removeLeftovers() async {
    try {
      await rust.removeOfflineLeftovers(dir: await _dir());
    } on Object {
      // Best-effort, as above.
    }
  }
}

class _RustDraft implements OfflineFileDraft {
  _RustDraft(this._draft);

  final rust.OfflineDraft _draft;

  @override
  int get length => _draft.length();

  @override
  Future<void> add(List<int> chunk) =>
      _rethrown(() => _draft.add(chunk: Uint8List.fromList(chunk)));

  @override
  Future<String> publish({String? extension}) => _rethrown(
        () => _draft.publish(
          extension_: extension == null ? null : _units(extension),
        ),
      );

  @override
  Future<void> discard() => _draft.discard();
}

Uint16List _units(String text) => Uint16List.fromList(text.codeUnits);

/// Runs [action], its failure thrown as Dart's file errors are: a
/// [StateError] for a draft no longer being written, a
/// [FileSystemException] (with the OS error, when there is one) otherwise, a
/// [DiskFullException] when that is why.
Future<T> _rethrown<T>(Future<T> Function() action) async {
  try {
    return await action();
  } on rust.OfflineFileError catch (e) {
    if (e.kind == rust.OfflineFileErrorKind.settled) {
      throw StateError(e.message);
    }
    final int? code = e.osCode;
    final OSError? osError = code == null ? null : OSError(e.message, code);
    throw e.kind == rust.OfflineFileErrorKind.noSpace
        ? DiskFullException(e.message, e.path, osError)
        : FileSystemException(e.message, e.path, osError);
  }
}
