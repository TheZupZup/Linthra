import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/models/track.dart';
import '../../../core/native/api/library_sync.dart';
import '../../../core/native/linthra_bridge.dart';
import '../../../core/repositories/catalog_track_counter.dart';
import '../../../core/repositories/music_library_repository.dart';
import '../../../core/repositories/reconciling_catalog_writer.dart';
import '../../../core/repositories/sync_record_store.dart';
import '../../../core/services/sync_traffic.dart';
import '../../../core/sources/library_reading.dart';
import '../../../core/sources/music_provider.dart';
import '../../../data/repositories/download_repository_provider.dart';
import '../../../data/repositories/music_library_repository_provider.dart';
import '../../../data/repositories/sync_record_store_provider.dart';
import '../../../l10n/app_localizations.dart';
import '../../language/app_language_controller.dart';
import '../../library/library_controller.dart';

/// One run of a sync: the server it reads, who was signed in when it began,
/// and what it read.
class SyncRun<M> {
  SyncRun(this.source, this.live, this.traffic);

  final M source;
  final SyncLive live;

  /// How its requests go out: after playback, and only while [live] is the
  /// one signed in.
  final SyncTraffic traffic;

  /// Every uri the fetch under way wrote: what a prune keeps, and the count of
  /// songs saved.
  final Set<String> seen = <String>{};

  /// The same for all fetches of this sync together.
  final Set<String> ever = <String>{};
}

/// "Sync library" for one server.
///
/// Every decision is made in the Rust core
/// (native/linthra_core/src/library_sync.rs): which requests start a sync or
/// wait behind one, what follows each step, when a sync must stop because its
/// sign-in is over, and what the settings card shows. This carries out one
/// step at a time (the fetch, the writes, the saved record) and answers how
/// it went. Songs are saved as they arrive, over those already there, and what
/// the server no longer lists goes only after a reading that saw everything: a
/// sync cut off halfway never leaves the library shorter than it was, and the
/// next one goes on from there where the server allows it. Subclasses say how their server is read and put the card in words.
///
/// Riverpod keeps a notifier across `ref.invalidate` (a sign-out does that),
/// so the core's desk and the queue of writes outlive the account they began
/// with: a sync for the next account still takes its turn behind the last
/// one's.
///
/// Security: a source mints any authenticated URL at play time, so nothing
/// saved here carries a credential. The session is never logged, and cards
/// only show friendly, secret-free messages.
abstract class RemoteSyncController<S, M extends Object> extends Notifier<S> {
  RemoteSyncController(this._kind, this.provider);

  final SyncProvider _kind;
  final MusicProvider provider;

  late SyncDesk _desk = SyncDesk.open(provider: _kind);

  /// The catalog write most recently handed out; the next one waits for it.
  Future<void> _lastWrite = Future<void>.value();

  /// The signed-in server, or null.
  M? connected();

  /// Who [source] is signed in as.
  SyncLive liveOf(M source);

  /// What the library of [source] is like now, and what changed since the mark
  /// [since]. Null when the server doesn't say.
  Future<LibraryMark?> look(M source, SyncTraffic traffic, String? since);

  /// Reads the library, saving it through [reading].
  Future<SyncAnswer> fetch(SyncRun<M> run, LibraryReading reading);

  /// Asks the server whether it answers. Throws what it says otherwise.
  Future<void> askServer(M source);

  /// What [error], thrown by a step, means.
  SyncFault faultOf(Object error);

  /// The card for what [step] shows, or null to leave it. [error] is why a
  /// failed sync failed.
  S? card(SyncStep step, Object? error, {required bool resuming});

  /// Carries out a step that not every server has.
  Future<SyncAnswer> carryOut(SyncStep step, SyncRun<M>? run) =>
      throw UnsupportedError('${step.act}');

  /// The manual "Sync library" action. Never throws.
  Future<void> sync() => run(why: SyncWhy.asked);

  /// Runs a sync that started for the signed-in account but never ended again:
  /// the app was frozen or killed partway, or the server dropped out. Called on
  /// launch and on every return to the app; nothing happens unless one is on
  /// record for this account and the server answers. Never throws.
  Future<void> resumeIncompleteSync() =>
      run(why: SyncWhy.back, lane: SyncLane.resume);

  /// Asks the core for a sync and sees it through. Never throws.
  Future<void> run({
    required SyncWhy why,
    String? record,
    SyncLane lane = SyncLane.main,
  }) async {
    try {
      if (!LinthraBridgeLoader.isUp) await LinthraBridgeLoader.ensureReady();
      await _drive(_desk.begin(live: _live(), record: record, why: why), lane);
    } catch (_) {
      // A step settles its own failures. This is one that couldn't even be
      // answered: the container going away at shutdown.
      _desk = SyncDesk.open(provider: _kind);
    }
  }

  Future<void> _drive(SyncStep step, SyncLane lane) async {
    SyncRun<M>? current;
    Object? error;
    while (true) {
      if (step.begins) {
        final M source = connected()!;
        final SyncLive live = liveOf(source);
        current = SyncRun<M>(
          source,
          live,
          SyncTraffic(
            wanted: () => isLive(live),
            scheduler: ref.read(downloadSchedulerProvider),
          ),
        );
      }
      _show(step, error, lane);
      final SyncAct act = step.act;
      if (act == SyncAct.over) return;
      if (act == SyncAct.resume) return resumeIncompleteSync();
      SyncAnswer answer;
      try {
        answer = await _carryOut(step, current);
      } catch (thrown) {
        // What the server says when a sync asks it about a failure doesn't
        // replace the failure.
        if (act != SyncAct.askServer || current == null) error = thrown;
        answer = SyncAnswer(fault: faultOf(thrown));
      }
      step = _desk.answer(lane: lane, live: _live(), answer: answer);
    }
  }

  void _show(SyncStep step, Object? error, SyncLane lane) {
    if (step.shows == null) return;
    final S? next = card(step, error, resuming: lane == SyncLane.resume);
    if (next != null) state = next;
  }

  Future<SyncAnswer> _carryOut(SyncStep step, SyncRun<M>? current) async {
    switch (step.act) {
      case SyncAct.readRecord:
        return SyncAnswer(text: await _records.read());
      case SyncAct.saveRecord:
        final String? record = step.text;
        await (record == null ? _records.clear() : _records.write(record));
      case SyncAct.look:
        final LibraryMark? mark =
            await look(current!.source, current.traffic, step.text);
        return SyncAnswer(
          text: mark?.text,
          total: mark?.total,
          changed: mark?.changed,
        );
      case SyncAct.fetch:
      case SyncAct.fetchFrom:
      case SyncAct.fetchSince:
        final SyncRun<M> run = current!;
        run.seen.clear();
        try {
          return await fetch(
            run,
            LibraryReading(
              traffic: run.traffic,
              from: step.act == SyncAct.fetchFrom ? step.text : null,
              since: step.act == SyncAct.fetchSince ? step.text : null,
              onBatch: (LibraryBatch batch) => _saveBatch(run, batch),
            ),
          );
        } on SyncCalledOff {
          return const SyncAnswer(leftOut: true);
        }
      case SyncAct.count:
        return SyncAnswer(
          count: await (_library as CatalogTrackCounter)
              .countTracks(sourceId: provider.sourceId),
        );
      case SyncAct.prune:
        return write(current!, () async {
          await (_library as ReconcilingCatalogWriter).removeTracksNotIn(
            sourceId: provider.sourceId,
            keepUris: current.seen,
          );
        });
      case SyncAct.showLibrary:
        await refreshLibrary();
      case SyncAct.askServer:
        final M? source = current?.source ?? connected();
        if (source != null) await askServer(source);
      case SyncAct.run:
        await run(why: SyncWhy.resumed, record: step.text);
      default:
        return carryOut(step, current);
    }
    return const SyncAnswer();
  }

  /// Writes [batch] over what is there, and shows the first one at once.
  /// False when the sync must stop.
  Future<bool> _saveBatch(SyncRun<M> run, LibraryBatch batch) async {
    final SyncAnswer wrote = await write(
      run,
      () => (_library as ReconcilingCatalogWriter)
          .upsertTracks(sourceId: provider.sourceId, tracks: batch.tracks),
    );
    if (wrote.leftOut) return false;
    for (final Track track in batch.tracks) {
      run.seen.add(track.uri);
      run.ever.add(track.uri);
    }
    final SyncStep step = _desk.answer(
      lane: SyncLane.batch,
      live: _live(),
      answer: SyncAnswer(
        count: run.seen.length,
        text: batch.position,
        total: batch.upTo,
      ),
    );
    final String? record = step.record;
    if (record != null) {
      // In turn, like the songs it speaks of: a sign-out takes both.
      await quietly(() => write(run, () => _records.write(record)));
    }
    _show(step, null, SyncLane.batch);
    if (step.act == SyncAct.showLibrary) await refreshLibrary();
    return step.act != SyncAct.stop;
  }

  /// Forgets what the last sync left, which described songs that are gone.
  /// Best-effort: what it says is checked against the songs the library holds.
  Future<void> forgetRecord() => quietly(() => inTurn(_records.clear));

  SyncRecordStore get _records => ref.read(syncRecordStoreProvider(provider));

  /// [write], in turn, unless [run]'s sign-in is over by then.
  Future<SyncAnswer> write(SyncRun<M> run, Future<void> Function() write) =>
      inTurn(() async {
        if (!isLive(run.live)) return const SyncAnswer(leftOut: true);
        await write();
        return const SyncAnswer();
      });

  /// Runs [write] once the catalog write handed out before it has finished.
  ///
  /// A check made just before a write can't stop it once it has started, and
  /// the repository may await something else before the write reaches storage.
  /// Songs taken out in that gap would come back with the late write. Taking
  /// turns, whatever takes them out runs after the write under way, and a
  /// write still waiting sees that its sign-in is over.
  Future<T> inTurn<T>(Future<T> Function() write) {
    final Future<T> turn = _lastWrite.then((_) => write());
    _lastWrite = turn.then<void>((_) {}, onError: (Object _) {});
    return turn;
  }

  /// Whether [live] is still the one signed in.
  bool isLive(SyncLive live) => _live() == live;

  SyncLive? _live() {
    try {
      final M? source = connected();
      return source == null ? null : liveOf(source);
    } on StateError {
      // The app's container is gone: nothing may be written after that.
      return null;
    }
  }

  MusicLibraryRepository get _library =>
      ref.read(musicLibraryRepositoryProvider);

  /// Why a sync failed, and what of it was saved.
  String withSaved(String message, SyncStep step) => step.tracks == 0
      ? message
      : step.retried
          ? l10n.ctrlSubsonicSavedRetry(message, step.tracks)
          : l10n.ctrlSubsonicSavedKept(message, step.tracks);

  Future<void> refreshLibrary() =>
      ref.read(libraryControllerProvider.notifier).refresh();

  AppLocalizations get l10n => ref.read(appStringsProvider);
}

/// [read]'s answer, or null when it failed. For what only saves work later or
/// falls back on something else.
Future<T?> quietly<T>(Future<T?> Function() read) async {
  try {
    return await read();
  } catch (_) {
    return null;
  }
}
