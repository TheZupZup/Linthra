import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';

import '../native/api/session.dart' as rust;
import 'repeat_mode.dart';
import 'replay_gain.dart';
import 'track.dart';

/// Crash-safe snapshot of non-secret playback state that can survive a process
/// restart.
///
/// Carries only **logical** track identity (provider-namespaced uris like
/// `jellyfin:101`, local paths), queue order/modes, and a seek position - never
/// an authenticated stream URL, provider token, or raw resolver output. Remote
/// playback always re-resolves through the normal provider/session path after
/// restore.
@immutable
class PersistedPlaybackSession {
  const PersistedPlaybackSession({
    required this.tracks,
    required this.currentIndex,
    this.position = Duration.zero,
    this.shuffleEnabled = false,
    this.repeatMode = RepeatMode.off,
    this.originalOrder,
    this.owners,
    this.schemaVersion = currentSchemaVersion,
  });

  /// Bump when the on-disk shape changes in a way older readers cannot ignore.
  /// Unknown/future versions are dropped wholesale on load (fail safe).
  static const int currentSchemaVersion = 1;

  /// Effective play order at the time of the snapshot (already shuffled when
  /// [shuffleEnabled] is true).
  final List<Track> tracks;

  /// Index of the current track within [tracks].
  final int currentIndex;

  /// Seek position within the current track. Clamped on restore when duration
  /// is known.
  final Duration position;

  final bool shuffleEnabled;
  final RepeatMode repeatMode;

  /// Pre-shuffle order when [shuffleEnabled], otherwise null. Same logical
  /// track identity rules as [tracks].
  final List<Track>? originalOrder;

  /// Whose songs each remote provider's tracks are, by provider source id
  /// (`subsonic`, …): the same non-secret account fingerprint the sync stores
  /// keep, or the Plex server's `machineIdentifier`. A remote track id only
  /// means something there, so a restore under anyone else leaves them out.
  /// A provider missing from it is one nobody could say for.
  ///
  /// Null for a record saved before Linthra wrote this, whose tracks restore
  /// as they always did.
  final Map<String, String>? owners;

  final int schemaVersion;

  bool get isEmpty => tracks.isEmpty;

  Track? get current {
    if (currentIndex < 0 || currentIndex >= tracks.length) return null;
    return tracks[currentIndex];
  }

  /// This session with [owners] in place of its own.
  PersistedPlaybackSession withOwners(Map<String, String>? owners) {
    return PersistedPlaybackSession(
      tracks: tracks,
      currentIndex: currentIndex,
      position: position,
      shuffleEnabled: shuffleEnabled,
      repeatMode: repeatMode,
      originalOrder: originalOrder,
      owners: owners == null ? null : _safeOwners(owners),
      schemaVersion: schemaVersion,
    );
  }

  /// [owners] without an entry that is blank or could carry a secret. Leaving
  /// one out only makes its provider's tracks wait.
  static Map<String, String> _safeOwners(Map<String, String> owners) {
    final List<rust.SessionOwner> kept = rust.sessionSafeOwners(
      owners: <rust.SessionOwner>[
        for (final MapEntry<String, String> entry in owners.entries)
          rust.SessionOwner(
            key: Uint16List.fromList(entry.key.codeUnits),
            value: Uint16List.fromList(entry.value.codeUnits),
          ),
      ],
    );
    return <String, String>{
      for (final rust.SessionOwner owner in kept)
        String.fromCharCodes(owner.key): String.fromCharCodes(owner.value),
    };
  }

  /// Builds a session from live playback, or `null` when there is nothing
  /// useful / safe to persist (no current track, or any identity that is not
  /// logical).
  static PersistedPlaybackSession? fromPlayback({
    required List<Track> previous,
    required Track current,
    required List<Track> upNext,
    required Duration position,
    required bool shuffleEnabled,
    required RepeatMode repeatMode,
    List<Track>? originalOrder,
  }) {
    final List<Track> tracks = <Track>[...previous, current, ...upNext];
    if (!_allLogical(tracks)) return null;
    if (originalOrder != null && !_allLogical(originalOrder)) return null;
    return PersistedPlaybackSession(
      tracks: tracks,
      currentIndex: previous.length,
      position: position < Duration.zero ? Duration.zero : position,
      shuffleEnabled: shuffleEnabled,
      repeatMode: repeatMode,
      originalOrder:
          originalOrder == null ? null : List<Track>.of(originalOrder),
    );
  }

  /// Serializes to a JSON-compatible map. Never includes stream URLs or tokens.
  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'v': schemaVersion,
      'i': currentIndex,
      'p': position.inMilliseconds,
      's': shuffleEnabled,
      'r': repeatMode.name,
      't': <Map<String, dynamic>>[
        for (final Track track in tracks) logicalTrackToJson(track),
      ],
      if (originalOrder != null)
        'o': <Map<String, dynamic>>[
          for (final Track track in originalOrder!) logicalTrackToJson(track),
        ],
      if (owners != null) 'a': Map<String, String>.of(owners!),
    };
  }

  /// Rebuilds a session from [toJson] output, or `null` if the record is
  /// unusable (wrong version, corrupt shape, no restorable tracks).
  ///
  /// Invalid individual tracks are dropped; [currentIndex] is remapped onto the
  /// surviving list. The saved position comes back only with the saved current
  /// song (or another copy of it): a song standing in for one that was dropped
  /// starts from the top. A wholly empty result yields `null`. When that
  /// is only because [isTrackRestorable] turned every track down, the record
  /// itself is still sound and is not a reason to clear the store.
  static PersistedPlaybackSession? fromJson(
    Map<String, dynamic> json, {
    bool Function(Track track)? isTrackRestorable,
  }) {
    // The rules are in the Rust core (native/linthra_core/src/
    // playback_session.rs). Which songs can play now is Dart's to say, so it
    // answers for each candidate the core names, and the core reads the
    // record with the answers.
    final String text = jsonEncode(json);
    List<bool>? tracksOk;
    List<bool>? orderOk;
    if (isTrackRestorable != null) {
      final rust.SessionCandidates? candidates =
          rust.sessionCandidates(json: text);
      if (candidates == null) return null;
      tracksOk = <bool>[
        for (final rust.SessionTrackData t in candidates.tracks)
          isTrackRestorable(_trackFrom(t)),
      ];
      orderOk = <bool>[
        for (final rust.SessionTrackData t in candidates.order)
          isTrackRestorable(_trackFrom(t)),
      ];
    }
    final rust.SessionData? read = rust.readSession(
      json: text,
      tracksOk: tracksOk,
      orderOk: orderOk,
    );
    if (read == null) return null;
    final List<rust.SessionOwner>? owners = read.owners;
    final List<rust.SessionTrackData>? order = read.originalOrder;
    return PersistedPlaybackSession(
      tracks: <Track>[
        for (final rust.SessionTrackData t in read.tracks) _trackFrom(t)
      ],
      currentIndex: read.currentIndex,
      position: Duration(microseconds: read.positionUs),
      shuffleEnabled: read.shuffle,
      repeatMode: RepeatMode.values[read.repeat],
      originalOrder: order == null
          ? null
          : <Track>[for (final rust.SessionTrackData t in order) _trackFrom(t)],
      owners: owners == null
          ? null
          : <String, String>{
              for (final rust.SessionOwner o in owners)
                String.fromCharCodes(o.key): String.fromCharCodes(o.value),
            },
    );
  }

  static bool _allLogical(List<Track> tracks) {
    for (final Track track in tracks) {
      if (!isLogicalTrackUri(track.uri)) return false;
    }
    return true;
  }
}

/// Whether [uri] is a persistable logical track identity.
///
/// Accepts provider-namespaced remote ids (`jellyfin:…`, `subsonic:…`,
/// `plex:…`) and non-HTTP local paths. Rejects authenticated stream URLs,
/// token-bearing query strings, and blank values so a bad write can never put a
/// secret on disk.
bool isLogicalTrackUri(String uri) => rust.sessionUriIsLogical(uri: uri);

/// JSON shape for one logical [Track]. Its ReplayGain comes along: a restored
/// queue plays from here, not from the catalog, and without it "Normalize
/// volume" would leave every song of it at full volume.
Map<String, dynamic> logicalTrackToJson(Track track) {
  return <String, dynamic>{
    'id': track.id,
    'title': track.title,
    'uri': track.uri,
    if (track.artistName != null) 'artist': track.artistName,
    if (track.albumName != null) 'album': track.albumName,
    if (track.albumId != null) 'albumId': track.albumId,
    if (track.albumArtistName != null) 'albumArtist': track.albumArtistName,
    'durationMs': track.duration.inMilliseconds,
    if (track.trackNumber != null) 'trackNumber': track.trackNumber,
    if (track.cueStart != null) 'cueStartMs': track.cueStart!.inMilliseconds,
    if (track.cueEnd != null) 'cueEndMs': track.cueEnd!.inMilliseconds,
    if (track.artworkUri != null && isPersistableArtworkUri(track.artworkUri!))
      'artwork': track.artworkUri.toString(),
    if (track.replayGain != ReplayGain.none)
      'replayGain': _replayGainToJson(track.replayGain),
  };
}

/// OpenSubsonic's names for them, which the Rust core reads.
Map<String, double> _replayGainToJson(ReplayGain gain) => <String, double>{
      if (gain.trackGainDb != null) 'trackGain': gain.trackGainDb!,
      if (gain.trackPeak != null) 'trackPeak': gain.trackPeak!,
      if (gain.albumGainDb != null) 'albumGain': gain.albumGainDb!,
      if (gain.albumPeak != null) 'albumPeak': gain.albumPeak!,
    };

/// Rebuilds a [Track] from [logicalTrackToJson] output, or `null` when the
/// identity is missing/unsafe.
Track? logicalTrackFromJson(Map<String, dynamic> json) {
  final rust.SessionTrackData? read =
      rust.readSessionTrack(json: jsonEncode(json));
  return read == null ? null : _trackFrom(read);
}

/// The [Track] a record's track is, its cover reference parsed as a [Uri] and
/// kept only when it is [isPersistableArtworkUri].
Track _trackFrom(rust.SessionTrackData data) {
  String? text(Uint16List? units) =>
      units == null ? null : String.fromCharCodes(units);
  Duration? micros(int? value) =>
      value == null ? null : Duration(microseconds: value);

  Uri? artworkUri;
  final String? artwork = text(data.artwork);
  if (artwork != null) {
    final Uri? parsed = Uri.tryParse(artwork);
    if (parsed != null && isPersistableArtworkUri(parsed)) artworkUri = parsed;
  }
  return Track(
    id: String.fromCharCodes(data.id),
    title: String.fromCharCodes(data.title),
    uri: String.fromCharCodes(data.uri),
    artistName: text(data.artist),
    albumName: text(data.album),
    albumId: text(data.albumId),
    albumArtistName: text(data.albumArtist),
    duration: Duration(microseconds: data.durationUs),
    trackNumber: data.trackNumber,
    cueStart: micros(data.cueStartUs),
    cueEnd: micros(data.cueEndUs),
    artworkUri: artworkUri,
    replayGain: ReplayGain.fromNative(data.gain),
  );
}

/// Artwork is safe to persist when it is a credential-free reference (Jellyfin
/// primary-image URL without a token, `subsonic-cover:…`, `plex-thumb:…`, or a
/// local path). Token-bearing query strings are rejected.
bool isPersistableArtworkUri(Uri uri) => rust.sessionArtworkIsPersistable(
      text: uri.toString(),
      userInfo: uri.userInfo,
      query: uri.query,
    );
