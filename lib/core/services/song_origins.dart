import 'dart:async';
import 'dart:typed_data';

import '../native/api/song_origins.dart' as rust;
import '../native/api/song_origins.dart' show SongScheme;
import '../repositories/song_origin_legacy_store.dart';

export '../native/api/song_origins.dart' show SongScheme;

/// Where the songs a stored reference names came from, for the providers
/// whose song ids only mean something on one server.
///
/// A Plex ratingKey and most Subsonic song ids are numbers their server hands
/// out: `subsonic:48211` names one song on server A and another, or none, on
/// server B. A local playlist entry or a play count that keeps only the uri
/// would follow the user to B and stand for B's song 48211. So such a
/// reference records the origin it was made under, and only counts while
/// that origin is signed in again.
///
/// The origin is the identity the saved play queue already uses: the
/// signed-in account for Subsonic, whose library is synced per account, and
/// the server for Plex, whose profiles share their server's ids. Jellyfin item
/// ids are unique across servers, so Jellyfin references record nothing.
///
/// This answers by [SongScheme]. Which uri belongs to which scheme, and
/// everything decided from these answers, is the Rust core's
/// (native/linthra_core/src/song_origins.rs): the functions below hand it a
/// whole list at once.
abstract interface class SongOrigins {
  /// Whether references to [scheme]'s songs record where they were made.
  bool binds(SongScheme scheme);

  /// The origin [scheme]'s provider is signed in to now, or null while it
  /// is signed out.
  String? current(SongScheme scheme);

  /// The origin references saved before origins were recorded belong to: the
  /// one signed in when Linthra first started with this rule, or null when
  /// none was (they then match no origin, ever) or that isn't settled yet.
  String? legacy(SongScheme scheme);

  /// Fires whenever [current] or [legacy] may have changed.
  Stream<void> get changes;
}

/// The data-layer default: nothing is bound, so every reference matches. What
/// tests and builds without remote providers get.
class UnboundSongOrigins implements SongOrigins {
  const UnboundSongOrigins();

  @override
  bool binds(SongScheme scheme) => false;

  @override
  String? current(SongScheme scheme) => null;

  @override
  String? legacy(SongScheme scheme) => null;

  @override
  Stream<void> get changes => const Stream<void>.empty();
}

/// Recorded for a reference made while its provider was signed out: it
/// belongs to no origin, and so never matches one.
const String noSongOrigin = '';

/// What [origins] answers now, as the Rust core reads it.
rust.SongOriginView songOriginView(SongOrigins origins) => rust.SongOriginView(
      subsonic: _stateOf(origins, SongScheme.subsonic),
      plex: _stateOf(origins, SongScheme.plex),
    );

rust.SongOriginState _stateOf(SongOrigins origins, SongScheme scheme) =>
    rust.SongOriginState(
      binds: origins.binds(scheme),
      current: _optKey(origins.current(scheme)),
      legacy: _optKey(origins.legacy(scheme)),
    );

/// The positions in [uris] whose references name the song the library has
/// under that uri now, each recorded with its origin in [recorded] (a device
/// playlist's entry origins), or saved before origins were recorded when it
/// has none there.
///
/// Never one from another origin, or from no origin at all, and never while
/// its provider is signed out: no stored reference says which server it
/// would mean then.
List<int> songRefsHere(
  SongOrigins origins,
  List<String> uris,
  Map<String, String> recorded,
) =>
    rust.songRefsHere(
      view: songOriginView(origins),
      uris: _keys(uris),
      recorded: _entries(recorded),
    );

/// The positions in [uris] whose references count now, every one recorded
/// with [origin] (null: saved before origins were recorded).
List<int> songRefsHereFrom(
  SongOrigins origins,
  List<String> uris,
  String? origin,
) =>
    rust.songRefsHereFrom(
      view: songOriginView(origins),
      uris: _keys(uris),
      origin: _optKey(origin),
    );

/// What a new reference to each of [uris] records: null when its provider
/// isn't bound, the origin signed in now, or [noSongOrigin] while signed
/// out.
List<String?> songOriginsToRecord(SongOrigins origins, List<String> uris) =>
    <String?>[
      for (final Uint16List? origin in rust.songOriginsToRecord(
        view: songOriginView(origins),
        uris: _keys(uris),
      ))
        origin == null ? null : String.fromCharCodes(origin),
    ];

/// The positions in [uris] whose references record where they were made.
List<int> songRefsBound(SongOrigins origins, List<String> uris) =>
    rust.songRefsBound(view: songOriginView(origins), uris: _keys(uris));

/// The play-history key a play of [trackUri] finished now counts under: the
/// uri itself when its provider records nothing, otherwise the uri and the
/// origin signed in now, so two servers' plays of the same id count apart.
/// Null while its provider is signed out: no stored reference could say
/// which server's song it was, so it counts for none.
String? songHistoryKeyToRecord(SongOrigins origins, String trackUri) {
  final Uint16List? key = rust.songHistoryKeyToRecord(
    view: songOriginView(origins),
    uri: _key(trackUri),
  );
  return key == null ? null : String.fromCharCodes(key);
}

/// The stored play-history [keys] whose plays count now, each with the uri
/// it was recorded for, in the order given.
Iterable<({int key, String uri})> songHistoryHere(
  SongOrigins origins,
  List<String> keys,
) sync* {
  final rust.SongHistoryHere here = rust.songHistoryHere(
    view: songOriginView(origins),
    keys: _keys(keys),
  );
  for (int i = 0; i < here.keys.length; i++) {
    final int at = here.keys[i];
    yield (key: at, uri: keys[at].substring(0, here.uriEnds[i]));
  }
}

Uint16List _key(String text) => Uint16List.fromList(text.codeUnits);

Uint16List? _optKey(String? text) => text == null ? null : _key(text);

List<Uint16List> _keys(List<String> texts) =>
    <Uint16List>[for (final String text in texts) _key(text)];

List<rust.SongOriginEntry> _entries(Map<String, String> map) =>
    <rust.SongOriginEntry>[
      for (final MapEntry<String, String> e in map.entries)
        rust.SongOriginEntry(key: _key(e.key), origin: _key(e.value)),
    ];

/// [SongOrigins] read from the signed-in sessions, with the origin of older
/// references settled once, from the sessions restored when this rule first
/// ran (see [settleLegacy]).
class SessionSongOrigins implements SongOrigins {
  SessionSongOrigins({
    required String? Function(SongScheme scheme) signedIn,
    required SongOriginLegacyStore legacyStore,
    bool Function(SongScheme scheme)? restoreFailed,
  })  : _signedIn = signedIn,
        _legacyStore = legacyStore,
        _restoreFailed = restoreFailed ?? _restoredFine;

  /// The origin signed in now for a bound scheme, or null.
  final String? Function(SongScheme scheme) _signedIn;
  final SongOriginLegacyStore _legacyStore;

  /// Whether a bound scheme's saved sign-in couldn't be read at startup (a
  /// locked or missing keyring), which says nothing about whether one was
  /// saved.
  final bool Function(SongScheme scheme) _restoreFailed;

  static bool _restoredFine(SongScheme scheme) => false;

  Map<SongScheme, String> _legacy = const <SongScheme, String>{};
  Future<void>? _settling;

  /// What was settled but couldn't be saved yet, and the last save queued
  /// for it.
  Map<String, String>? _unsaved;
  Future<void>? _saving;
  final StreamController<void> _changes = StreamController<void>.broadcast();

  @override
  bool binds(SongScheme scheme) => true;

  @override
  String? current(SongScheme scheme) => _signedIn(scheme);

  @override
  String? legacy(SongScheme scheme) => _legacy[scheme];

  @override
  Stream<void> get changes => _changes.stream;

  /// Settles whose the references saved before origins were recorded are:
  /// for each bound scheme not settled yet, the origin signed in now, or
  /// nobody's when it is signed out. Kept from then on.
  ///
  /// Called once at startup, after the saved sign-ins are restored and before
  /// anyone can sign in to something else: an older reference was made under
  /// the account in use until this version, which is the one restored now. A
  /// later sign-in, to another server or the same one, never claims them.
  /// A scheme whose saved sign-in couldn't be read isn't settled this time:
  /// its older references match nothing until a start that can read it. A
  /// record that can't be read settles nothing this time; one that can't be
  /// written still holds for this run, and is saved again at the next sign-in
  /// or sign-out, before a later start could settle it from another account.
  ///
  /// The Rust core decides (`song_origins::settle`); only the schemes it
  /// finds unsettled have their sessions asked.
  Future<void> settleLegacy() => _settling ??= _settle();

  Future<void> _settle() async {
    final Map<String, String> settled;
    try {
      settled = await _legacyStore.read();
    } catch (_) {
      return;
    }
    final List<rust.SongOriginEntry> stored = _entries(settled);
    final rust.SongSettlement settlement = rust.songOriginsSettle(
      settled: stored,
      sessions: <rust.SongOriginSession>[
        for (final SongScheme scheme
            in rust.songOriginsUnsettled(settled: stored))
          _sessionOf(scheme),
      ],
    );
    _legacy = <SongScheme, String>{
      if (settlement.subsonic case final Uint16List origin)
        SongScheme.subsonic: String.fromCharCodes(origin),
      if (settlement.plex case final Uint16List origin)
        SongScheme.plex: String.fromCharCodes(origin),
    };
    changed();
    if (settlement.added.isEmpty) return;
    _unsaved = <String, String>{
      ...settled,
      for (final rust.SongOriginEntry entry in settlement.added)
        String.fromCharCodes(entry.key): String.fromCharCodes(entry.origin),
    };
    await _save();
  }

  /// What [scheme]'s provider says now. Whether its restore failed is only
  /// asked while it is signed out, the one case where that counts.
  rust.SongOriginSession _sessionOf(SongScheme scheme) {
    final String? origin = _signedIn(scheme);
    return rust.SongOriginSession(
      scheme: scheme,
      signedIn: _optKey(origin),
      restoreFailed: origin == null && _restoreFailed(scheme),
    );
  }

  /// Tries the unsaved settlement once more, after any try still out: a
  /// change while one is out must not ride on it, since it may be refused.
  Future<void> _save() =>
      _saving = (_saving ?? Future<void>.value()).then((_) => _saveUnsaved());

  Future<void> _saveUnsaved() async {
    final Map<String, String>? unsaved = _unsaved;
    if (unsaved == null) return;
    try {
      await _legacyStore.write(unsaved);
      if (identical(_unsaved, unsaved)) _unsaved = null;
    } catch (_) {
      // Holds for this run, and is tried again at the next change.
    }
  }

  /// Tells listeners the answers may have changed. A settlement the disk
  /// refused is saved again first: a sign-in or sign-out is what would let a
  /// later start settle it from another account.
  void changed() {
    if (_unsaved != null) unawaited(_save());
    if (!_changes.isClosed) _changes.add(null);
  }

  Future<void> close() => _changes.close();
}
