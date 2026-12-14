/// A playlist's standing with its server (its source, sync state, error,
/// server id and account) as the Rust core decides it changes
/// (native/linthra_core/src/playlist_status.rs): a create sent or
/// answered, a push landing or failing, a failed create sent again, the
/// server's copy adopted, a sign-out leaving a device playlist, a create the
/// app closed on. No song crosses: only the standing and, for a create's
/// answer, the account it went to.
///
/// What only Dart has is filled in here: the error message, the account
/// signed in and the server id an answer came with.
library;

import 'dart:typed_data';

import '../../core/models/playlist.dart';
import '../../core/native/api/playlists.dart' as rust;

rust.PlSource playlistSourceOf(PlaylistSource source) => switch (source) {
      PlaylistSource.local => rust.PlSource.local,
      PlaylistSource.jellyfin => rust.PlSource.jellyfin,
      PlaylistSource.subsonic => rust.PlSource.subsonic,
    };

PlaylistSource _sourceFrom(rust.PlSource source) => switch (source) {
      rust.PlSource.local => PlaylistSource.local,
      rust.PlSource.jellyfin => PlaylistSource.jellyfin,
      rust.PlSource.subsonic => PlaylistSource.subsonic,
    };

rust.PlSyncState playlistSyncStateOf(PlaylistSyncState state) =>
    switch (state) {
      PlaylistSyncState.localOnly => rust.PlSyncState.localOnly,
      PlaylistSyncState.synced => rust.PlSyncState.synced,
      PlaylistSyncState.pendingCreate => rust.PlSyncState.pendingCreate,
      PlaylistSyncState.pendingUpdate => rust.PlSyncState.pendingUpdate,
      PlaylistSyncState.pendingDelete => rust.PlSyncState.pendingDelete,
      PlaylistSyncState.syncFailed => rust.PlSyncState.syncFailed,
    };

PlaylistSyncState _stateFrom(rust.PlSyncState state) => switch (state) {
      rust.PlSyncState.localOnly => PlaylistSyncState.localOnly,
      rust.PlSyncState.synced => PlaylistSyncState.synced,
      rust.PlSyncState.pendingCreate => PlaylistSyncState.pendingCreate,
      rust.PlSyncState.pendingUpdate => PlaylistSyncState.pendingUpdate,
      rust.PlSyncState.pendingDelete => PlaylistSyncState.pendingDelete,
      rust.PlSyncState.syncFailed => PlaylistSyncState.syncFailed,
    };

/// [p]'s standing with its server as the Rust core reads it
/// (native/linthra_core/src/playlist_status.rs). No song crosses.
rust.PlStatus playlistStatusOf(Playlist p) => rust.PlStatus(
      source: playlistSourceOf(p.source),
      state: playlistSyncStateOf(p.syncState),
      error: p.lastSyncError != null,
      bound: p.remoteId != null,
      owner: _optKey(p.owner),
    );

/// [p] after [step], as the Rust core decides it; [p] itself when it stays
/// as it is.
Playlist playlistStepped(
  Playlist p,
  rust.PlStep step, {
  String? error,
  String? account,
  String? remoteId,
}) =>
    playlistWithStatus(
      p,
      rust.playlistStatusStep(status: playlistStatusOf(p), step: step),
      error: error,
      account: account,
      remoteId: remoteId,
    );

/// [p] with the standing [change] describes, filled in with what only Dart
/// has: the [error] message, the [account] signed in and the server id
/// ([remoteId]) an answer came with. [p] itself for no change. Always a new
/// playlist otherwise, even when nothing on it differs (see
/// `SyncedPlaylistRepository._confirmedPush`).
Playlist playlistWithStatus(
  Playlist p,
  rust.PlStatusChange? change, {
  String? error,
  String? account,
  String? remoteId,
}) {
  if (change == null) return p;
  return p.copyWith(
    source: _sourceFrom(change.source),
    syncState: _stateFrom(change.state),
    lastSyncError: switch (change.error) {
      rust.PlErrorChange.keep => null,
      rust.PlErrorChange.clear => () => null,
      rust.PlErrorChange.message => () => error,
    },
    owner: switch (change.owner) {
      rust.PlOwnerChange.keep => null,
      rust.PlOwnerChange.clear => () => null,
      rust.PlOwnerChange.account => () => account,
    },
    remoteId: change.bind ? () => remoteId : null,
  );
}

Uint16List? _optKey(String? text) =>
    text == null ? null : Uint16List.fromList(text.codeUnits);
