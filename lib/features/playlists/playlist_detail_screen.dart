import 'dart:async';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/dimens.dart';
import '../../core/models/playlist.dart';
import '../../core/models/playlist_move.dart';
import '../../core/models/track.dart';
import '../../core/repositories/download_store.dart';
import '../../core/repositories/playlist_repository.dart';
import '../../core/services/bulk_downloader.dart';
import '../../core/services/bulk_track_actions.dart';
import '../../core/services/remote_track_downloader.dart';
import '../../data/repositories/download_repository_provider.dart';
import '../../data/repositories/favorites_repository_provider.dart';
import '../../data/repositories/playlist_repository_provider.dart';
import '../../l10n/app_localizations.dart';
import '../../l10n/l10n_context.dart';
import '../../shared/widgets/confirm_dialog.dart';
import '../../shared/widgets/empty_state.dart';
import '../../shared/widgets/loading_indicator.dart';
import '../../shared/widgets/neutral_button_style.dart';
import '../../shared/widgets/reorder_focus_walk.dart';
import '../../shared/widgets/reorder_handle.dart';
import '../../shared/widgets/unsaved_change_notice.dart';
import '../downloads/collection_download_actions.dart';
import '../downloads/download_providers.dart';
import '../library/song_actions.dart';
import '../player/favorites_providers.dart';
import '../player/now_playing.dart';
import '../player/now_playing_after_play.dart';
import '../player/player_providers.dart';
import '../player/shuffle_play.dart';
import '../player/widgets/album_artwork.dart';
import '../player/widgets/track_artwork.dart';
import '../player/widgets/track_duration_label.dart';
import 'kept_playlists.dart';
import 'playlist_add.dart';
import 'playlist_drag.dart';
import 'playlist_providers.dart';
import 'widgets/add_to_playlist_sheet.dart';
import 'widgets/create_playlist_dialog.dart';

/// A single playlist's tracks, with Play / Shuffle, drag-to-reorder, per-row
/// actions, and multi-select bulk actions. Tapping a row plays the playlist
/// from that track; reordering and removals persist through the repository.
class PlaylistDetailScreen extends ConsumerStatefulWidget {
  const PlaylistDetailScreen({required this.playlistId, super.key});

  final String playlistId;

  @override
  ConsumerState<PlaylistDetailScreen> createState() =>
      _PlaylistDetailScreenState();
}

class _PlaylistDetailScreenState extends ConsumerState<PlaylistDetailScreen> {
  final Set<String> _selectedIds = <String>{};
  bool _selecting = false;

  /// Where the songs removed from their rows were, for their Undos.
  final _RemovalTrail _removals = _RemovalTrail();

  @override
  Widget build(BuildContext context) {
    final Playlist? playlist =
        ref.watch(playlistByIdProvider(widget.playlistId));
    final AsyncValue<PlaylistTracks> tracksAsync =
        ref.watch(playlistTracksProvider(widget.playlistId));

    if (playlist == null) {
      return Scaffold(
        appBar: AppBar(),
        body: EmptyState(
          icon: Icons.queue_music_outlined,
          title: context.l10n.playlistNotFound,
          message: context.l10n.playlistMaybeDeleted,
        ),
      );
    }

    final PlaylistTracks resolved =
        tracksAsync.valueOrNull ?? PlaylistTracks.empty;
    final List<Track> selected = <Track>[
      for (final Track track in resolved.tracks)
        if (_selectedIds.contains(track.uri)) track,
    ];
    // "Download all" is offered only when something here actually streams from
    // a server: an all-local playlist is already on disk, and the per-track menu
    // hides offline actions for those rows for the same reason.
    final bool canDownloadAll =
        resolved.tracks.any(ref.watch(remoteTrackDownloaderProvider).isRemote);
    final bool kept = ref.watch(
      keptPlaylistsProvider.select((k) => k.ids.contains(playlist.id)),
    );

    return PopScope(
      canPop: !_selecting,
      onPopInvokedWithResult: (bool didPop, _) {
        if (!didPop && _selecting) _exitSelection();
      },
      child: Scaffold(
        appBar: _selecting
            ? _selectionAppBar(selected)
            : AppBar(
                title: Text(
                  playlist.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                actions: <Widget>[
                  PopupMenuButton<_DetailMenuAction>(
                    tooltip: context.l10n.playlistActions,
                    onSelected: (a) => _runMenu(playlist, a),
                    itemBuilder: (context) =>
                        <PopupMenuEntry<_DetailMenuAction>>[
                      PopupMenuItem<_DetailMenuAction>(
                        value: _DetailMenuAction.rename,
                        child: ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: const Icon(Icons.edit_outlined),
                          title: Text(context.l10n.playlistRename),
                        ),
                      ),
                      if (canDownloadAll ||
                          kept) ...<PopupMenuEntry<_DetailMenuAction>>[
                        if (!kept)
                          PopupMenuItem<_DetailMenuAction>(
                            value: _DetailMenuAction.downloadAll,
                            child: ListTile(
                              contentPadding: EdgeInsets.zero,
                              leading: const Icon(Icons.download_outlined),
                              title: Text(context.l10n.playlistDownloadAll),
                            ),
                          ),
                        PopupMenuItem<_DetailMenuAction>(
                          value: _DetailMenuAction.keepOffline,
                          child: Semantics(
                            checked: kept,
                            child: ListTile(
                              contentPadding: EdgeInsets.zero,
                              leading: const Icon(Icons.offline_pin_outlined),
                              title: Text(context.l10n.playlistKeepOffline),
                              trailing: kept ? const Icon(Icons.check) : null,
                            ),
                          ),
                        ),
                        // Keeps the destructive entry a deliberate reach away
                        // from the new one directly above it.
                        const PopupMenuDivider(),
                      ],
                      PopupMenuItem<_DetailMenuAction>(
                        value: _DetailMenuAction.delete,
                        child: ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: const Icon(Icons.delete_outline),
                          title: Text(context.l10n.playlistDelete),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
        // The whole page takes a dropped track, not just the list: the
        // rail's spring can land a drag here rather than on the Playlists tab
        // when this playlist was already open, and an empty playlist is
        // exactly the one somebody wants to drag songs into.
        body: PlaylistDropRegion(
          playlist: playlist,
          onDrop: (List<Track> tracks) => _addDropped(playlist, tracks),
          onRefused: _say,
          builder: (BuildContext context, PlaylistDropState state) {
            return PlaylistDropHighlight(
              state: state,
              child: tracksAsync.when(
                // Every edit - a reorder, a removal - re-runs the uri-to-Track
                // resolution, and a spinner over the list on each one would
                // both flash and tear down the reorder list's focus nodes
                // mid-keyboard walk. Only the genuine first load shows the
                // spinner.
                skipLoadingOnReload: true,
                loading: () =>
                    LoadingIndicator(label: context.l10n.playlistLoading),
                error: (_, __) => EmptyState(
                  icon: Icons.error_outline,
                  title: context.l10n.playlistLoadFailed,
                  message: context.l10n.commonTryAgainInAMoment,
                ),
                data: (PlaylistTracks data) => _content(playlist, data),
              ),
            );
          },
        ),
      ),
    );
  }

  /// Adds dropped tracks to the open playlist, through the same plan the
  /// "Add to playlist" sheet and the Playlists tab both use.
  Future<void> _addDropped(Playlist playlist, List<Track> tracks) async {
    final AppLocalizations l10n = context.l10n;
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    final PlaylistAddPlan? plan = await saveOrReport(
      messenger,
      () => addTracksToPlaylist(
        repository: ref.read(playlistRepositoryProvider),
        playlist: playlist,
        tracks: tracks,
      ),
    );
    if (plan == null || !mounted) return;
    messenger.showSnackBar(SnackBar(content: Text(plan.resultMessage(l10n))));
  }

  void _say(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  Widget _content(Playlist playlist, PlaylistTracks data) {
    if (data.tracks.isEmpty) {
      return EmptyState(
        icon: Icons.queue_music_outlined,
        title: context.l10n.playlistNoSongs,
        message: data.missingCount > 0
            ? context.l10n.playlistMissingSongs(data.missingCount)
            : context.l10n.playlistAddSongsHint,
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        _Header(
          onPlay: () => _play(data.tracks),
          onShuffle: () => _shuffle(data.tracks),
        ),
        _KeptOfflineLine(playlistId: playlist.id, tracks: data.tracks),
        if (data.missingCount > 0)
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.md,
              0,
              AppSpacing.md,
              AppSpacing.sm,
            ),
            child: Text(
              context.l10n.playlistMissingSongs(data.missingCount),
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: Theme.of(context)
                        .colorScheme
                        .onSurface
                        .withValues(alpha: 0.6),
                  ),
            ),
          ),
        Expanded(
          child: _selecting
              ? _selectionList(data.tracks)
              : _reorderableList(playlist, data),
        ),
      ],
    );
  }

  /// Ties the three list variants below to one saved scroll offset.
  ///
  /// Entering selection swaps a ReorderableListView for a plain ListView, which
  /// mounts a fresh Scrollable and would otherwise drop the user back at the top
  /// of a long playlist. They are different widgets on purpose (a drag
  /// handle has no place in selection mode), so the position is carried across
  /// by PageStorage rather than by keeping one widget alive.
  static const PageStorageKey<String> _listPosition =
      PageStorageKey<String>('playlist_tracks');

  /// The plain checkbox list shown while selecting (no drag-to-reorder).
  Widget _selectionList(List<Track> tracks) {
    return ListView.builder(
      key: _listPosition,
      itemCount: tracks.length,
      itemBuilder: (context, index) {
        final Track track = tracks[index];
        final bool selected = _selectedIds.contains(track.uri);
        return ListTile(
          selected: selected,
          leading: SizedBox.square(
            dimension: 44,
            child: AlbumArtwork(
              artworkUri: track.artworkUri,
              borderRadius:
                  const BorderRadius.all(Radius.circular(AppRadii.sm)),
            ),
          ),
          title: Text(
            track.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          subtitle: _subtitleWidget(track),
          trailing: Checkbox(
            value: selected,
            onChanged: (_) => _toggle(track),
          ),
          onTap: () => _toggle(track),
        );
      },
    );
  }

  /// The default list: drag-to-reorder (when nothing is missing) + per-row menu.
  Widget _reorderableList(Playlist playlist, PlaylistTracks data) {
    final List<Track> tracks = data.tracks;
    final List<String> rowKeys = _rowKeys(tracks);
    // Reorder maps 1:1 to stored ids only when every id resolved; if some are
    // missing, fall back to a plain list so a drag can't scramble the order.
    final bool canReorder = data.missingCount == 0;

    if (!canReorder) {
      return ListView.builder(
        key: _listPosition,
        itemCount: tracks.length,
        itemBuilder: (context, index) =>
            _trackRow(playlist, tracks, rowKeys, index),
      );
    }

    return _ReorderableTrackList(
      key: _listPosition,
      playlistId: playlist.id,
      tracks: tracks,
      rowBuilder: (int index, Widget handle) =>
          _trackRow(playlist, tracks, rowKeys, index, handle: handle),
    );
  }

  /// A key for every row. A synced playlist can hold a song twice (Navidrome
  /// allows it, and a refresh keeps it as it is), and the reorderable list
  /// needs each row's key to be its own: the first copy of a song is keyed by
  /// its uri, any later one by the uri and which copy it is.
  static List<String> _rowKeys(List<Track> tracks) {
    final Map<String, int> seen = <String, int>{};
    return <String>[
      for (final Track track in tracks)
        switch (seen.update(track.uri, (int n) => n + 1, ifAbsent: () => 0)) {
          0 => track.uri,
          final int copy => '${track.uri}#$copy',
        },
    ];
  }

  Widget _trackRow(
    Playlist playlist,
    List<Track> tracks,
    List<String> rowKeys,
    int index, {
    Widget? handle,
  }) {
    final Track track = tracks[index];
    final NowPlayingRowState? nowPlaying =
        ref.watch(nowPlayingProvider.select((n) => n.stateForRow(track)));
    // Keyed by the provider-namespaced uri so each source's heart is its own.
    final bool isFavorite = ref.watch(isFavoriteProvider(track.uri));
    return ListTile(
      key: ValueKey<String>(rowKeys[index]),
      leading: TrackArtwork(
        artworkUri: track.artworkUri,
        nowPlaying: nowPlaying,
        dimension: 44,
      ),
      title: Text(track.title, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: _subtitleWidget(track),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          TrackDurationLabel(duration: track.duration),
          PopupMenuButton<_RowAction>(
            icon: const Icon(Icons.more_vert),
            tooltip: context.l10n.playlistTrackActions,
            onSelected: (a) => _runRow(playlist, track, a),
            itemBuilder: (context) => <PopupMenuEntry<_RowAction>>[
              PopupMenuItem<_RowAction>(
                value: _RowAction.toggleFavorite,
                child: ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(
                    isFavorite ? Icons.favorite : Icons.favorite_border,
                  ),
                  title: Text(
                    isFavorite
                        ? context.l10n.playerRemoveFavorite
                        : context.l10n.playlistAddToFavorites,
                  ),
                ),
              ),
              PopupMenuItem<_RowAction>(
                value: _RowAction.playNext,
                child: ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.queue_music),
                  title: Text(context.l10n.playlistPlayNext),
                ),
              ),
              PopupMenuItem<_RowAction>(
                value: _RowAction.addToQueue,
                child: ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.add_to_queue),
                  title: Text(context.l10n.playlistAddToQueue),
                ),
              ),
              PopupMenuItem<_RowAction>(
                value: _RowAction.addToPlaylist,
                child: ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.playlist_add),
                  title: Text(context.l10n.playerAddToPlaylist),
                ),
              ),
              PopupMenuItem<_RowAction>(
                value: _RowAction.removeFromPlaylist,
                child: ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.playlist_remove),
                  title: Text(context.l10n.playlistRemoveFrom),
                ),
              ),
            ],
          ),
          if (handle != null) handle,
        ],
      ),
      onTap: () => _playFrom(tracks, index),
      onLongPress: () => _enterSelection(track),
    );
  }

  PreferredSizeWidget _selectionAppBar(List<Track> selected) {
    final BulkActionAvailability actions =
        bulkActionsFor(selected, inPlaylist: true);
    return AppBar(
      leading: IconButton(
        icon: const Icon(Icons.close),
        tooltip: context.l10n.playlistCancelSelection,
        onPressed: _exitSelection,
      ),
      title: Text('${selected.length} selected'),
      actions: <Widget>[
        if (actions.canAddToPlaylist)
          IconButton(
            icon: const Icon(Icons.playlist_add),
            tooltip: context.l10n.playerAddToPlaylist,
            onPressed: selected.isEmpty ? null : () => _addToPlaylist(selected),
          ),
        if (actions.canRemoveFromPlaylist)
          IconButton(
            icon: const Icon(Icons.playlist_remove),
            tooltip: context.l10n.playlistRemoveFrom,
            onPressed:
                selected.isEmpty ? null : () => _removeFromPlaylist(selected),
          ),
        if (actions.canRemoveOfflineCopy)
          IconButton(
            icon: const Icon(Icons.delete_outline),
            tooltip: context.l10n.playlistRemoveOfflineCopies,
            onPressed: selected.isEmpty ? null : () => _removeOffline(selected),
          ),
        if (actions.canRemoveFromLibrary)
          IconButton(
            icon: const Icon(Icons.remove_circle_outline),
            tooltip: context.l10n.playlistRemoveFromLinthra,
            onPressed:
                selected.isEmpty ? null : () => _removeFromLibrary(selected),
          ),
      ],
    );
  }

  // --- Playback ---------------------------------------------------------

  void _play(List<Track> tracks) {
    if (tracks.isEmpty) return;
    ref.read(playbackControllerProvider).playTracks(tracks);
    showNowPlayingAfterPlay(context);
  }

  void _shuffle(List<Track> tracks) {
    if (tracks.isEmpty) return;
    playShuffled(ref.read(playbackControllerProvider), tracks);
    showNowPlayingAfterPlay(context);
  }

  void _playFrom(List<Track> tracks, int index) {
    ref.read(playbackControllerProvider).playTracks(tracks, startIndex: index);
    showNowPlayingAfterPlay(context);
  }

  // --- Selection --------------------------------------------------------

  void _enterSelection(Track track) {
    setState(() {
      _selecting = true;
      _selectedIds
        ..clear()
        ..add(track.uri);
    });
  }

  void _toggle(Track track) {
    setState(() {
      if (!_selectedIds.add(track.uri)) {
        _selectedIds.remove(track.uri);
      }
      if (_selectedIds.isEmpty) _selecting = false;
    });
  }

  void _exitSelection() {
    setState(() {
      _selecting = false;
      _selectedIds.clear();
    });
  }

  // --- Actions ----------------------------------------------------------

  Future<void> _runMenu(Playlist playlist, _DetailMenuAction action) async {
    switch (action) {
      case _DetailMenuAction.rename:
        await _rename(playlist);
      case _DetailMenuAction.downloadAll:
        await _downloadAll(playlist);
      case _DetailMenuAction.keepOffline:
        await _toggleKeepOffline(playlist);
      case _DetailMenuAction.delete:
        await _deletePlaylist(playlist);
    }
  }

  Future<void> _runRow(
    Playlist playlist,
    Track track,
    _RowAction action,
  ) async {
    switch (action) {
      case _RowAction.toggleFavorite:
        // Like/unlike from the playlist row without touching playback or the
        // queue. Re-read the current state so the toggle is correct even if the
        // heart changed after the menu opened; the real [Track] uri routes the
        // favourite to the right source (and its Subsonic sync push).
        final bool isFavorite = ref.read(isFavoriteProvider(track.uri));
        await saveOrReport(
          ScaffoldMessenger.maybeOf(context),
          () => ref
              .read(favoritesRepositoryProvider)
              .setFavorite(track, !isFavorite),
        );
      case _RowAction.playNext:
        ref.read(playbackControllerProvider).playNext(track);
      case _RowAction.addToQueue:
        ref.read(playbackControllerProvider).addToQueue(track);
      case _RowAction.addToPlaylist:
        await showAddToPlaylistSheet(context, <Track>[track]);
      case _RowAction.removeFromPlaylist:
        await _removeOneFromPlaylist(playlist, track);
    }
  }

  Future<void> _rename(Playlist playlist) async {
    final PlaylistEdit? edit = await showRenamePlaylistDialog(
      context,
      initialName: playlist.name,
      initialDescription: playlist.description,
    );
    if (edit == null || !mounted) return;
    await saveOrReport(
      ScaffoldMessenger.maybeOf(context),
      () => ref.read(playlistRepositoryProvider).renamePlaylist(
            playlist.id,
            edit.name,
            description: edit.description,
          ),
    );
  }

  /// Downloads every song currently in this playlist for offline use, through
  /// the shared collection action (which confirms first and reuses the one
  /// download repository, cache limit and network policy).
  ///
  /// The tracks are read here, when the action is chosen, rather than captured
  /// when the menu was built, so a playlist that changed in between downloads
  /// what it holds now.
  Future<void> _downloadAll(Playlist playlist) async {
    final List<Track> tracks = ref
            .read(playlistTracksProvider(widget.playlistId))
            .valueOrNull
            ?.tracks ??
        const <Track>[];
    if (tracks.isEmpty) return;
    await CollectionDownloadActions.downloadAll(
      context,
      ref,
      label: playlist.name,
      tracks: tracks,
    );
  }

  /// Keeps the playlist offline from now on, after asking, or stops to.
  Future<void> _toggleKeepOffline(Playlist playlist) async {
    final AppLocalizations l10n = context.l10n;
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    final KeptPlaylistsController kept =
        ref.read(keptPlaylistsProvider.notifier);
    if (ref.read(keptPlaylistsProvider).ids.contains(playlist.id)) {
      final bool? done = await saveOrReport(messenger, () async {
        await kept.release(playlist.id);
        return true;
      });
      if (done == null) return;
      messenger.showSnackBar(
        SnackBar(
          content: Text(l10n.playlistKeepOfflineStopped(playlist.name)),
        ),
      );
      return;
    }
    final int count = _downloadable(
      ref,
      ref.read(playlistTracksProvider(playlist.id)).valueOrNull?.tracks ??
          const <Track>[],
    ).length;
    final bool confirmed = await showConfirmDialog(
      context,
      title: l10n.playlistKeepOffline,
      message: l10n.playlistKeepOfflineConfirm(count, playlist.name),
      confirmLabel: l10n.playlistKeepOfflineAction,
      destructive: false,
    );
    if (!confirmed || !mounted) return;
    // The dialog may have been open for a while.
    final Playlist? now = ref.read(playlistByIdProvider(playlist.id));
    if (now == null) return;
    await saveOrReport(messenger, () => kept.keep(now));
  }

  Future<void> _deletePlaylist(Playlist playlist) async {
    final NavigatorState navigator = Navigator.of(context);
    final ModalRoute<Object?>? route = ModalRoute.of(context);
    final ScaffoldMessengerState? messenger =
        ScaffoldMessenger.maybeOf(context);
    final repository = ref.read(playlistRepositoryProvider);
    final bool confirmed = await showConfirmDialog(
      context,
      title: context.l10n.playlistDelete,
      message: context.l10n.playlistDeleteQuestion(playlist.name),
      confirmLabel: context.l10n.playlistDeleteConfirm,
    );
    if (!confirmed || !mounted) return;
    if (!await _deletedHere(playlist.id, repository, messenger)) return;
    // Only this playlist's page, and only while it is the one showing: the
    // listener may have gone back, or opened something over it, while the
    // delete was saving, and a pop now would close that instead.
    if (navigator.mounted && (route?.isCurrent ?? false)) navigator.pop();
  }

  /// Deletes the playlist with [id], completing with whether it is gone from
  /// this device: once its delete has saved, not once [deletePlaylist] has
  /// returned, which for a synced playlist also waits on the server (up to its
  /// timeout). A delete the device refuses completes with false, the
  /// listener told through [messenger].
  Future<bool> _deletedHere(
    String id,
    PlaylistRepository repository,
    ScaffoldMessengerState? messenger,
  ) {
    final Completer<bool> gone = Completer<bool>();
    final ProviderSubscription<Playlist?> watching =
        ref.listenManual<Playlist?>(playlistByIdProvider(id), (_, now) {
      if (now == null && !gone.isCompleted) gone.complete(true);
    });
    unawaited(saveOrReport<bool>(messenger, () async {
      await repository.deletePlaylist(id);
      return true;
    }).then(
      (bool? deleted) {
        if (!gone.isCompleted) gone.complete(deleted ?? false);
      },
      onError: (Object error, StackTrace stack) {
        if (!gone.isCompleted) gone.complete(false);
        // Not a refused save, so not this screen's to explain; still loud.
        Error.throwWithStackTrace(error, stack);
      },
    ));
    return gone.future.whenComplete(() {
      if (mounted) watching.close();
    });
  }

  Future<void> _removeOneFromPlaylist(Playlist playlist, Track track) async {
    final AppLocalizations l10n = context.l10n;
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    final repository = ref.read(playlistRepositoryProvider);
    final _RemovalTrail removals = _removals..note(playlist.trackIds);
    final List<int>? positions = await saveOrReport(
      messenger,
      () => repository.removeTrack(playlist.id, track.uri),
    );
    if (positions == null) return;
    messenger.showSnackBar(
      SnackBar(
        content: Text(l10n.playlistRemovedOne(track.title)),
        action: SnackBarAction(
          label: l10n.playlistUndo,
          // Back where it was, not at the end.
          onPressed: () async {
            final Playlist? now = await repository.getPlaylistById(playlist.id);
            await saveOrReport(
              messenger,
              () => repository.restoreTrack(
                playlist.id,
                track.uri,
                (now == null
                        ? null
                        : removals.positionsFor(track.uri, now.trackIds)) ??
                    positions,
              ),
            );
          },
        ),
      ),
    );
  }

  Future<void> _removeFromPlaylist(List<Track> selected) async {
    final AppLocalizations l10n = context.l10n;
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    final repository = ref.read(playlistRepositoryProvider);
    final bool confirmed = await showConfirmDialog(
      context,
      title: l10n.playlistRemoveFrom,
      message: selected.length == 1
          ? l10n.playlistRemoveOneQuestion(selected.first.title)
          : l10n.playlistRemoveManyQuestion(selected.length),
      confirmLabel: l10n.playlistRemoveConfirm,
      destructive: false,
    );
    if (!confirmed) return;
    for (int i = 0; i < selected.length; i++) {
      final int left = selected.length - i;
      final List<int>? removed = await saveOrReport(
        messenger,
        () => repository.removeTrack(widget.playlistId, selected[i].uri),
        // The ones removed before it are gone from the list already.
        failureMessage: i == 0 ? null : l10n.unsavedOtherRemovals(left),
      );
      // The rest would most likely be refused too.
      if (removed == null) return;
    }
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          selected.length == 1
              ? l10n.playlistRemovedSingle
              : l10n.playlistRemovedMany(selected.length),
        ),
      ),
    );
    // The listener may have left while the removals were saving.
    if (!mounted) return;
    _exitSelection();
  }

  Future<void> _addToPlaylist(List<Track> selected) async {
    await showAddToPlaylistSheet(context, selected);
    _exitSelection();
  }

  Future<void> _removeFromLibrary(List<Track> selected) async {
    final bool removed = await SongActions.removeFromLibrary(
      context,
      ref,
      selected,
      playlistId: widget.playlistId,
    );
    if (removed) _exitSelection();
  }

  Future<void> _removeOffline(List<Track> selected) async {
    final bool ran =
        await SongActions.removeOfflineCopies(context, ref, selected);
    if (ran) _exitSelection();
  }

  Widget? _subtitleWidget(Track track) {
    final String? subtitle = _subtitle(track);
    if (subtitle == null) return null;
    return Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis);
  }

  String? _subtitle(Track track) {
    final String? artist = track.artistName;
    if (artist == null || artist.isEmpty) return null;
    final String? album = track.albumName;
    return (album == null || album.isEmpty) ? artist : '$artist • $album';
  }
}

/// The playlist's drag-to-reorder list.
///
/// Its own widget for the same reason the queue's Up Next list is: keyboard
/// reordering needs to know when the rows have caught up with a move, and
/// `didUpdateWidget` on a list that is handed its tracks is the honest signal
/// for that. Everything about *how* a row is reordered - the grab cursor, the
/// lift, the Ctrl/Cmd + arrow chord, the screen-reader move actions - lives in
/// the shared [ReorderHandle] and [ReorderFocusWalk], so the playlist editor
/// and the queue cannot drift into two different gestures.
///
/// Every route (drag, chord, screen reader) lands on the same
/// [PlaylistRepository.reorderTracks] call, so there is one persistence path
/// rather than a keyboard copy of one. The repository writes locally first and
/// never throws, so a server that refuses the new order leaves the local order
/// applied and the playlist marked as failed to sync, rather than losing the
/// edit.
class _ReorderableTrackList extends ConsumerStatefulWidget {
  const _ReorderableTrackList({
    required this.playlistId,
    required this.tracks,
    required this.rowBuilder,
    super.key,
  });

  final String playlistId;
  final List<Track> tracks;

  /// Builds the row at an index, handed the reorder handle to put in it.
  final Widget Function(int index, Widget handle) rowBuilder;

  @override
  ConsumerState<_ReorderableTrackList> createState() =>
      _ReorderableTrackListState();
}

class _ReorderableTrackListState extends ConsumerState<_ReorderableTrackList> {
  final ReorderFocusWalk _walk =
      ReorderFocusWalk(debugLabelPrefix: 'playlist-handle');

  /// The row focus was last handed to, and the direction it moved in, until
  /// the rows show that move.
  ///
  /// A move reaches the rows a few frames late: the playlist is saved and its
  /// songs are looked up again first. Focus handed over at once lands on the
  /// row still showing in that place, and is dropped when the rows catch up
  /// and swap their focus nodes, so it is handed over again then.
  (int, int)? _follow;

  /// How many moves this list has asked for, so a refused one can tell
  /// whether a later move was asked for since.
  int _moves = 0;

  @override
  void didUpdateWidget(_ReorderableTrackList oldWidget) {
    super.didUpdateWidget(oldWidget);
    // A reorder always resolves to a fresh list, so a changed identity means
    // the rows now carry post-move indices and the walk has served its turn.
    if (!identical(widget.tracks, oldWidget.tracks)) {
      _walk.reset();
      final (int, int)? follow = _follow;
      _follow = null;
      if (follow != null) _walk.followTo(follow.$1, follow.$2);
    }
  }

  void _followTo(int index, int delta) {
    _follow = (index, delta);
    _walk.followTo(index, delta);
  }

  @override
  void dispose() {
    _walk.dispose();
    super.dispose();
  }

  /// Moves the track at [from] to [to], both 0-based into the visible list,
  /// [to] being the destination *after* removal.
  ///
  /// Out-of-range moves are dropped here as well as in the repository, so a
  /// chord at either end of the list - or an index left stale by a playlist
  /// that changed under the open screen - is simply harmless.
  ///
  /// [shown] is the order [from] and [to] index into: the repository moves
  /// the song at [from] in it by identity, wherever the stored order has it.
  bool _move(int from, int to, {required List<String> shown}) {
    final int count = widget.tracks.length;
    if (from < 0 || from >= count) return false;
    if (to < 0 || to >= count || to == from) return false;
    // The repository still takes the legacy pre-removal insertion index, so a
    // downward move is converted at this one boundary and persistence
    // behaviour stays exactly what it was.
    unawaited(_reorder(from, to > from ? to + 1 : to, shown));
    return true;
  }

  Future<void> _reorder(int oldIndex, int newIndex, List<String> shown) async {
    final int move = ++_moves;
    final ScaffoldMessengerState? messenger =
        ScaffoldMessenger.maybeOf(context);
    final bool? saved = await saveOrReport(messenger, () async {
      await ref.read(playlistRepositoryProvider).reorderTracks(
            widget.playlistId,
            oldIndex,
            newIndex,
            shown: shown,
          );
      return true;
    });
    // A later move owns where focus goes now.
    if (saved != null || !mounted || move != _moves) return;
    _refocusAfterRefusal(shown, oldIndex);
  }

  /// Puts focus back on the song a refused move left where it was.
  ///
  /// It had already gone ahead to the row the song was going to, which shows
  /// another song: the next press would move that one.
  void _refocusAfterRefusal(List<String> shown, int index) {
    _walk.reset();
    _follow = null;
    if (_walk.focusedIndex < 0) return;
    final List<String> rows = <String>[
      for (final Track track in widget.tracks) track.uri,
    ];
    final int at = indexOfShownSong(rows, shown, index);
    if (at >= 0) _walk.followTo(at, 0);
    // An earlier move did land and the rows haven't caught up with it yet:
    // follow the song to where they will show it.
    final List<String>? stored =
        ref.read(playlistByIdProvider(widget.playlistId))?.trackIds;
    if (stored != null && !listEquals(stored, rows)) {
      final int landing = indexOfShownSong(stored, shown, index);
      if (landing >= 0) _follow = (landing, 0);
    }
  }

  /// The keyboard and screen-reader route: move the track the handle on row
  /// [rowIndex] belongs to by [delta] positions.
  ///
  /// By the song, like a drag. The rows can still be showing the order from
  /// before the moves this walk has made, and one of those may yet be refused:
  /// an index into an order that never happened moves another song.
  void _moveBy(int rowIndex, int delta) {
    final int from = _walk.sourceFor(rowIndex);
    final int to = from + delta;
    final List<String> shown = _walk.walkedOrder(<String>[
      for (final Track track in widget.tracks) track.uri,
    ]);
    if (!_move(from, to, shown: shown)) return;
    _walk.recordMove(rowIndex: rowIndex, to: to);
    _followTo(to, delta);
  }

  /// A pointer drop, carrying keyboard focus along with the row that held it.
  /// Nothing happens when no handle has focus, so a plain mouse drag never
  /// pulls focus into the list.
  ///
  /// The indices are the rows', which only show a move once the playlist's
  /// songs are read again: a second drag before that comes from the old order,
  /// and applied to the stored one it moved whichever song had taken the
  /// dragged one's place. So the move goes by the song the drag was
  /// started on, as the rows showed it.
  void _moveByPointer(int from, int to) {
    final int focused = _walk.focusedIndex;
    final List<String> shown = <String>[
      for (final Track track in widget.tracks) track.uri,
    ];
    if (!_move(from, to, shown: shown)) return;
    if (focused < 0) return;
    _followTo(
      ReorderFocusWalk.positionAfterMove(focused, from: from, to: to),
      to - from,
    );
  }

  @override
  Widget build(BuildContext context) {
    final List<Track> tracks = widget.tracks;
    return ReorderableListView.builder(
      buildDefaultDragHandles: false,
      proxyDecorator: liftedReorderProxy,
      itemCount: tracks.length,
      onReorderItem: _moveByPointer,
      itemBuilder: (BuildContext context, int index) => widget.rowBuilder(
        index,
        ReorderHandle(
          index: index,
          count: tracks.length,
          focusNode: _walk.nodeAt(index),
          onMoveBy: (int delta) => _moveBy(index, delta),
        ),
      ),
    );
  }
}

enum _DetailMenuAction { rename, downloadAll, keepOffline, delete }

enum _RowAction {
  toggleFavorite,
  playNext,
  addToQueue,
  addToPlaylist,
  removeFromPlaylist,
}

class _Header extends StatelessWidget {
  const _Header({required this.onPlay, required this.onShuffle});

  final VoidCallback onPlay;
  final VoidCallback onShuffle;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(AppSpacing.md),
      child: Row(
        children: <Widget>[
          Expanded(
            child: FilledButton.icon(
              onPressed: onPlay,
              icon: const Icon(Icons.play_arrow),
              label: Text(context.l10n.playerPlay),
            ),
          ),
          const SizedBox(width: AppSpacing.sm),
          Expanded(
            child: FilledButton.tonalIcon(
              style: neutralButtonStyle(context),
              onPressed: onShuffle,
              icon: const Icon(Icons.shuffle),
              label: Text(context.l10n.playerShuffle),
            ),
          ),
        ],
      ),
    );
  }
}

/// The songs of [tracks] that can be downloaded, each once.
List<Track> _downloadable(WidgetRef ref, List<Track> tracks) {
  final RemoteTrackDownloader downloader =
      ref.read(remoteTrackDownloaderProvider);
  return BulkDownloader.uniqueTracks(
      tracks.where(downloader.isRemote).toList());
}

/// How far along a playlist kept offline is. Nothing for any other.
class _KeptOfflineLine extends ConsumerWidget {
  const _KeptOfflineLine({required this.playlistId, required this.tracks});

  final String playlistId;
  final List<Track> tracks;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final KeptPlaylists kept = ref.watch(keptPlaylistsProvider);
    if (!kept.ids.contains(playlistId)) return const SizedBox.shrink();
    final Map<String, CachedTrack> copies =
        ref.watch(cacheEntriesByKeyProvider);
    final List<Track> songs = _downloadable(ref, tracks);
    final int offline = songs.where((Track track) {
      final CachedTrack? copy = copies[CachedTrack.cacheKeyForTrack(track)];
      return copy != null && !copy.preloaded;
    }).length;
    final ThemeData theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.md,
        0,
        AppSpacing.md,
        AppSpacing.sm,
      ),
      child: Text(
        kept.outOfSpace && offline < songs.length
            ? context.l10n.playlistKeptFull(offline, songs.length)
            : context.l10n.playlistKeptProgress(offline, songs.length),
        style: theme.textTheme.bodySmall?.copyWith(
          color: theme.colorScheme.onSurface.withValues(alpha: 0.6),
        ),
      ),
    );
  }
}

/// Where the songs removed from a playlist one by one were, so each one's Undo
/// puts it back between the same songs, whichever order the Undos come in.
///
/// Removal messages queue up, so the first removal's Undo is offered first,
/// while each removal knows only where its song was in the playlist as it was
/// then. A song removed before another one goes back counted among songs that
/// were taken out since, too far down. One removed after another knows nothing
/// of it and goes back on the wrong side of it.
///
/// [_order] is the playlist as it was before the first removal on record, with
/// every song a removal took out still in it. While the playlist changes only
/// by removals and their Undos, every state it goes through keeps that order,
/// and a song goes back after the songs before it in [_order] that are there
/// then: where it was. A playlist changed any other way (a song added, a move,
/// a server's version adopted) starts the record afresh, and an Undo it can't
/// place puts its song back at the positions it was taken from.
class _RemovalTrail {
  List<String> _order = const <String>[];

  /// Notes a removal from [before], the playlist just before it.
  void note(List<String> before) {
    if (!_keepsOrder(before)) _order = List<String>.of(before);
  }

  /// Where [uri] goes back into [now], or null when this record can't say.
  List<int>? positionsFor(String uri, List<String> now) {
    if (!_order.contains(uri) || now.contains(uri) || !_keepsOrder(now)) {
      return null;
    }
    final List<int> positions = <int>[];
    int kept = 0;
    for (final String song in _order) {
      if (song == uri) {
        positions.add(kept + positions.length);
      } else if (kept < now.length && now[kept] == song) {
        kept++;
      }
    }
    return positions;
  }

  /// Whether every song of [songs] is in [_order], in the same order.
  bool _keepsOrder(List<String> songs) {
    int matched = 0;
    for (final String song in _order) {
      if (matched < songs.length && songs[matched] == song) matched++;
    }
    return matched == songs.length;
  }
}
