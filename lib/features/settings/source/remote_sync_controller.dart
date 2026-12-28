import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/models/track.dart';
import '../../../core/native/api/library_sync.dart';
import '../../../core/native/linthra_bridge.dart';
import '../../../core/repositories/catalog_track_counter.dart';
import '../../../core/repositories/music_library_repository.dart';
import '../../../core/repositories/reconciling_catalog_writer.dart';
import '../../../core/services/sync_traffic.dart';
import '../../../core/sources/music_provider.dart';
import '../../../data/repositories/download_repository_provider.dart';
import '../../../data/repositories/music_library_repository_provider.dart';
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

  /// Every uri written: what a prune keeps, and the count of songs saved.
  final Set<String> seen = <String>{};

  /// What a fetch that comes whole brought.
  List<Track> tracks = const <Track>[];
}

/// "Sync library" for one server.
///
/// Every decision is made in the Rust core
/// (native/linthra_core/src/library_sync.rs): which requests start a sync or
/// wait behind one, what follows each step, when a sync must stop because its
/// sign-in is over, and what the settings card shows. This carries out one
/// step at a time (the fetch, the writes, the saved records) and answers how
/// it went. Subclasses say how their server is read and put the card in words.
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

  /// Reads the library through [SyncRun.traffic], saving batches through
  /// [saveBatch] or leaving it in [SyncRun.tracks].
  Future<SyncAnswer> fetch(SyncRun<M> run);

  /// Asks the server whether it answers. Throws what it says otherwise.
  Future<void> askServer(M source) async {}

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
      if (act == SyncAct.resume) {
        return run(why: SyncWhy.back, lane: SyncLane.resume);
      }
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
      case SyncAct.fetch:
        try {
          return await fetch(current!);
        } on SyncCalledOff {
          return const SyncAnswer(leftOut: true);
        }
      case SyncAct.count:
        return SyncAnswer(
          count: await (_library as CatalogTrackCounter)
              .countTracks(sourceId: provider.sourceId),
        );
      case SyncAct.saveAll:
        final List<Track> tracks = current!.tracks;
        for (int i = 0; i < tracks.length; i += _batchSize) {
          final int end = math.min(i + _batchSize, tracks.length);
          if (!await saveBatch(current, tracks.sublist(i, end))) {
            return const SyncAnswer(leftOut: true);
          }
        }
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

  /// How many songs a fetch that came whole is written in at once: each step
  /// on the main isolate stays small, and the library fills as it goes.
  static const int _batchSize = 100;

  /// Writes [batch] over what is there, and shows the first one at once.
  /// False when the sync must stop.
  Future<bool> saveBatch(SyncRun<M> run, List<Track> batch) async {
    final SyncAnswer wrote = await write(
      run,
      () => (_library as ReconcilingCatalogWriter)
          .upsertTracks(sourceId: provider.sourceId, tracks: batch),
    );
    if (wrote.leftOut) return false;
    for (final Track track in batch) {
      run.seen.add(track.uri);
    }
    final SyncStep step = _desk.answer(
      lane: SyncLane.batch,
      live: _live(),
      answer: SyncAnswer(count: run.seen.length),
    );
    _show(step, null, SyncLane.batch);
    if (step.act == SyncAct.showLibrary) await refreshLibrary();
    return step.act != SyncAct.stop;
  }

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
