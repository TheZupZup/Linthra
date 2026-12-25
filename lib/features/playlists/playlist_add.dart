import 'dart:typed_data';

import 'package:flutter/foundation.dart';

import '../../core/models/playlist.dart';
import '../../core/models/track.dart';
import '../../core/native/api/playlists.dart' as rust;
import '../../core/repositories/playlist_repository.dart';
import '../../data/repositories/playlist_source.dart';
import '../../l10n/app_localizations.dart';

/// What adding a set of tracks to a playlist would actually do.
///
/// Two rules decide it, shared by everything that adds to a playlist, and
/// both live in the Rust core (`plan_add`,
/// native/linthra_core/src/playlists.rs):
///
///  * a synced playlist only takes its own server's tracks, so it stays
///    consistent with the server (a Jellyfin playlist holds only `jellyfin:`
///    uris, a Navidrome playlist only `subsonic:` ones)
///  * the repository skips uris already in the playlist (and empty ones), so
///    the count a user is told must be the genuinely-new ones
///
/// It lives here because drag-and-drop is a second way into the same
/// operation, and a drop that used its own rules could put a Jellyfin track in
/// a Navidrome playlist by going around the sheet. One plan, both paths.
///
/// Only uris cross to Rust, and only positions in the offered list come
/// back: no track is copied. The words for the user stay here.
@immutable
class PlaylistAddPlan {
  const PlaylistAddPlan._({
    required this.playlist,
    required this.requested,
    required this.uris,
    required this.added,
  });

  /// Works out what adding [tracks] to [playlist] would do.
  factory PlaylistAddPlan.of({
    required Playlist playlist,
    required List<Track> tracks,
  }) {
    // Keyed by the provider-namespaced uri, so adding `subsonic:101` to a
    // playlist holding `jellyfin:101` is a real add rather than a no-op.
    final rust.PlAddPlan plan = rust.playlistAddPlan(
      source: playlistSourceOf(playlist.source),
      songs: _keys(playlist.trackIds),
      offered: _keys(<String>[for (final Track t in tracks) t.uri]),
    );
    return PlaylistAddPlan._(
      playlist: playlist,
      requested: tracks.length,
      uris: List<String>.unmodifiable(<String>[
        for (final int i in plan.addable) tracks[i].uri,
      ]),
      added: plan.added.length,
    );
  }

  final Playlist playlist;

  /// How many tracks were offered, including ones this playlist cannot take.
  final int requested;

  /// The uris of the offered tracks this playlist's source allows, in their
  /// order: what the repository is handed.
  final List<String> uris;

  /// How many of [uris] are new to the playlist: what an add changes.
  final int added;

  /// Whether this playlist can take *any* of the offered tracks.
  ///
  /// This is the question a drop target asks while a drag hovers, so it is
  /// deliberately about the source rule alone. Tracks that are already in the
  /// playlist still count as acceptable: dropping them is a harmless no-op, and
  /// refusing the whole drop because one song is already there would be a
  /// worse answer than saying so afterwards. A hovering drag asks
  /// [PlaylistDragPayload.acceptedBy] instead, which remembers the answer.
  bool get accepts => uris.isNotEmpty;

  /// Whether performing this add would change the playlist at all.
  bool get changesAnything => added > 0;

  /// Why a drop was refused outright, or `null` when something can be added.
  ///
  /// Only a synced playlist can refuse: a local playlist takes anything, so
  /// nothing addable there means an empty selection, which has nothing to say.
  String? refusalMessage(AppLocalizations l10n) {
    if (accepts) return null;
    final String? label = playlist.source.serverLabel;
    if (label == null) return null;
    return l10n.playlistOnlyServerTracks(label, playlist.name);
  }

  /// The line to show once the add has run. Never claims more than landed.
  String resultMessage(AppLocalizations l10n) {
    if (added == 0) {
      // Nothing new landed. Either the whole selection was unsupported, or
      // every track was already in the playlist.
      final String? refusal = refusalMessage(l10n);
      if (refusal != null) return refusal;
      return requested == 1
          ? l10n.playlistAlreadyHasOne(playlist.name)
          : l10n.playlistAlreadyHasMany(playlist.name);
    }
    final int skipped = requested - added;
    final String base = added == 1
        ? l10n.playlistAddedOne(playlist.name)
        : l10n.playlistAddedMany(added, playlist.name);
    if (skipped > 0) {
      return l10n.playlistAddedWithSkipped(base, skipped);
    }
    return base;
  }
}

/// Adds [tracks] to [playlist] through [repository] and returns what happened.
///
/// The repository is passed in rather than read from a provider so this stays
/// testable with a fake, and so both entry points, the sheet and a drop,
/// persist through the same path the rest of the app uses.
///
/// A plan with nothing addable performs no write at all: an unsupported drop
/// should not touch the playlist's `updatedAt`, let alone queue a sync.
Future<PlaylistAddPlan> addTracksToPlaylist({
  required PlaylistRepository repository,
  required Playlist playlist,
  required List<Track> tracks,
}) async {
  final PlaylistAddPlan plan =
      PlaylistAddPlan.of(playlist: playlist, tracks: tracks);
  if (plan.accepts) {
    await repository.addTracks(playlist.id, plan.uris);
  }
  return plan;
}

/// Whether a playlist of [source] takes any of [tracks], as the Rust core
/// decides it (`accepts`, native/linthra_core/src/playlists.rs).
bool playlistAccepts(PlaylistSource source, List<Track> tracks) =>
    rust.playlistAccepts(
      source: playlistSourceOf(source),
      offered: _keys(<String>[for (final Track t in tracks) t.uri]),
    );

List<Uint16List> _keys(List<String> texts) => <Uint16List>[
      for (final String text in texts) Uint16List.fromList(text.codeUnits),
    ];
