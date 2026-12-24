import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:go_router/go_router.dart';
import '../../app/dimens.dart';
import '../../app/routes.dart';
import '../../core/catalog/library_grouping.dart';
import '../../core/catalog/library_rules.dart';
import '../../core/models/album.dart';
import '../../core/models/artist.dart';
import '../../core/models/track.dart';
import '../../data/repositories/download_repository_provider.dart';
import '../../l10n/l10n_context.dart';
import '../../shared/layout/adaptive_layout.dart';
import '../../shared/layout/pane_layout.dart';
import '../../shared/widgets/empty_state.dart';
import '../../shared/widgets/loading_indicator.dart';
import '../../shared/widgets/neutral_button_style.dart';
import '../downloads/collection_download_actions.dart';
import '../player/widgets/album_artwork.dart';
import '../playlists/widgets/add_to_playlist_sheet.dart';
import 'library_browse_providers.dart';
import 'library_controller.dart';
import 'library_state.dart';
import 'track_selection.dart';
import 'unified_library_providers.dart';
import 'widgets/album_track_number.dart';
import 'widgets/collection_menu.dart';
import 'widgets/selection_escape_scope.dart';
import 'widgets/track_tile.dart';

/// One album's tracks, in album order, with Play / Shuffle, the queue actions
/// and tap-to-play.
///
/// Reads the same derived grouping the Albums tab uses, so it stays in sync
/// with the catalog: tapping a track plays it and queues the rest of *this
/// album*, never the whole library. Reuses [TrackTile], so per-track actions
/// and download state look identical to the main library. The app-bar playlist
/// action sends every album track through the shared bulk playlist flow.
/// Long-pressing a track starts multi-select so any subset can use that same
/// playlist flow.
///
/// Play, Shuffle, Play next and Add to queue all go through the one shared
/// [runCollectionAction] the album rows and cards use, over the very list this
/// page renders. So the page and its Albums-tab card do the same thing to the
/// queue on every platform, and the queue receives the album exactly as shown:
/// disc then track order, one entry per logical song, each carrying its
/// provider fallbacks.
class AlbumDetailScreen extends ConsumerStatefulWidget {
  const AlbumDetailScreen({
    required this.albumId,
    this.selection,
    super.key,
  });

  final String albumId;

  /// The selection to work in, when a host owns one.
  ///
  /// As a pushed route the screen keeps its own, and its lifetime is the
  /// route's. As a detail pane it does not get to: the pane is dropped whenever
  /// the window narrows past [listDetailMinWidth], which would reset a
  /// selection the user is in the middle of on an ordinary resize. So the host
  /// that holds *which* album is open holds what is picked inside it too, and
  /// the pane can come and go without losing either.
  final TrackSelection? selection;

  @override
  ConsumerState<AlbumDetailScreen> createState() => _AlbumDetailScreenState();
}

class _AlbumDetailScreenState extends ConsumerState<AlbumDetailScreen> {
  /// The selection used when no host supplied one.
  final TrackSelection _ownSelection = TrackSelection();

  /// Which songs are picked, and where a Shift-click measures from.
  TrackSelection get _selection => widget.selection ?? _ownSelection;

  bool get _selecting => _selection.isActive;

  @override
  Widget build(BuildContext context) {
    final LibraryState state = ref.watch(libraryControllerProvider);

    if (state.status == LibraryStatus.loading) {
      return Scaffold(
        appBar: AppBar(),
        body: LoadingIndicator(label: context.l10n.libraryLoadingAlbum),
      );
    }

    // Reuse the album grouping the Albums tab already memoized, instead of
    // re-grouping the entire catalog on every build - that O(N) pass (base64
    // key + sort per track) blocked the UI thread for seconds on large
    // libraries when opening a detail page. Only the per-album track list, a
    // single bounded filter, is derived here.
    Album? album;
    for (final Album candidate in ref.watch(libraryAlbumsProvider)) {
      if (candidate.id == widget.albumId) {
        album = candidate;
        break;
      }
    }
    final List<Track> tracks = tracksForAlbum(
      ref.watch(libraryUnifiedTracksProvider),
      widget.albumId,
    );
    if (album == null || tracks.isEmpty) {
      return Scaffold(
        appBar: AppBar(),
        body: EmptyState(
          icon: Icons.album_outlined,
          title: context.l10n.libraryAlbumNotFound,
          message: context.l10n.libraryAlbumRemoved,
        ),
      );
    }

    // Bound after the null check so the layout closures below see a non-null
    // album; a promoted local can't be captured by one.
    final Album resolved = album;
    final List<Track> selected = _selection.resolve(tracks);
    // Once for the whole list, not once per row.
    final bool numbered = canNumberAlbumRows(tracks);
    // "Download all" is offered only when something in this album actually
    // streams from a server: an all-local album is already on disk, and the
    // per-track menu hides offline actions for those rows for the same reason.
    final bool canDownloadAll =
        tracks.any(ref.watch(remoteTrackDownloaderProvider).isRemote);

    final Widget scaffold = Scaffold(
      appBar: _selecting
          ? _selectionAppBar(selected)
          : AppBar(
              title: Text(
                album.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              actions: <Widget>[
                if (canDownloadAll)
                  IconButton(
                    icon: const Icon(Icons.download_outlined),
                    tooltip: context.l10n.libraryDownloadAll,
                    onPressed: () => CollectionDownloadActions.downloadAll(
                      context,
                      ref,
                      label: resolved.title,
                      tracks: tracks,
                    ),
                  ),
                IconButton(
                  icon: const Icon(Icons.playlist_add),
                  tooltip: context.l10n.libraryAddAllToPlaylist,
                  onPressed: () => showAddToPlaylistSheet(context, tracks),
                ),
              ],
            ),
      body: AdaptiveLayoutBuilder(
        builder: (
          BuildContext context,
          BoxConstraints constraints,
          WindowSizeClass sizeClass,
        ) {
          // One album is exactly the shape a desktop window has room for: the
          // cover and its actions stay put in a side pane while the track list
          // scrolls beside them, instead of the cover scrolling away off the
          // top of a very tall list. Selection mode drops back to the single
          // column, where the whole width is the list being selected in.
          if (!_selecting && sizeClass.isAtLeast(WindowSizeClass.expanded)) {
            return _twoPaneBody(resolved, tracks, numbered: numbered);
          }
          return AdaptiveContentWidth(
            child: _singleColumnBody(resolved, tracks, numbered: numbered),
          );
        },
      ),
    );

    // Back leaves the selection on a phone; Escape is the desktop's Back, and
    // the rows here take Ctrl and Shift clicks just like the songs list does.
    // The wrapper is there in both modes: returning the bare scaffold outside
    // a selection changed the root widget, so starting or ending one unmounted
    // the list and put it back at the top (#878).
    return PopScope(
      canPop: !_selecting,
      onPopInvokedWithResult: (bool didPop, _) {
        if (!didPop && _selecting) _exitSelection();
      },
      child: SelectionEscapeScope(
        selecting: _selecting,
        onEscape: _exitSelection,
        child: scaffold,
      ),
    );
  }

  /// Phones, and any window too narrow for a second pane: the header scrolls
  /// with the tracks, exactly as it always has.
  Widget _singleColumnBody(
    Album album,
    List<Track> tracks, {
    required bool numbered,
  }) {
    return CustomScrollView(
      slivers: <Widget>[
        if (!_selecting)
          SliverToBoxAdapter(
            child: _AlbumHeader(
              album: album,
              tracks: tracks,
              trackCount: tracks.length,
              onAction: (CollectionAction action) =>
                  _runAlbumAction(action, tracks),
            ),
          ),
        SliverList.builder(
          itemCount: tracks.length,
          itemBuilder: (BuildContext context, int index) =>
              _trackTile(album, tracks, index, numbered: numbered),
        ),
      ],
    );
  }

  /// Desktop-width composition: a persistent album pane beside the scrolling
  /// track list. Both read the same `tracks` list and the same selection set,
  /// so nothing here duplicates state - it is the single-column body, laid out.
  Widget _twoPaneBody(
    Album album,
    List<Track> tracks, {
    required bool numbered,
  }) {
    return SplitPanes(
      fixedWidth: sidePaneWidth,
      fixed: SingleChildScrollView(
        child: _AlbumHeader(
          album: album,
          tracks: tracks,
          trackCount: tracks.length,
          stacked: true,
          onAction: (CollectionAction action) =>
              _runAlbumAction(action, tracks),
        ),
      ),
      flexible: ListView.builder(
        key: const Key('album_detail_tracks'),
        padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
        itemCount: tracks.length,
        itemBuilder: (BuildContext context, int index) =>
            _trackTile(album, tracks, index, numbered: numbered),
      ),
    );
  }

  /// [numbered] is [canNumberAlbumRows] over [tracks].
  Widget _trackTile(
    Album album,
    List<Track> tracks,
    int index, {
    required bool numbered,
  }) {
    final Track track = tracks[index];
    return TrackTile(
      tracks: tracks,
      index: index,
      albumPage: numbered ? album : null,
      selectable: true,
      selectionActive: _selecting,
      selected: _selection.contains(track.uri),
      onSelectStart: () => _enterSelection(track),
      onSelectToggle: () => _toggle(track),
      onSelectRange: _extendSelection,
      dragSelection: () => _selection.resolve(tracks),
    );
  }

  PreferredSizeWidget _selectionAppBar(List<Track> selected) {
    return AppBar(
      leading: IconButton(
        icon: const Icon(Icons.close),
        tooltip: context.l10n.libraryCancelSelection,
        onPressed: _exitSelection,
      ),
      title: Text('${selected.length} selected'),
      actions: <Widget>[
        IconButton(
          icon: const Icon(Icons.playlist_add),
          tooltip: context.l10n.playerAddToPlaylist,
          onPressed:
              selected.isEmpty ? null : () => _addSelectedToPlaylist(selected),
        ),
      ],
    );
  }

  void _enterSelection(Track track) {
    setState(() => _selection.start(track));
  }

  /// Shift-click: everything between the anchor and the clicked row, over the
  /// list that row is actually in.
  void _extendSelection(List<Track> tracks, int index) {
    setState(() => _selection.extendTo(tracks, index));
  }

  void _toggle(Track track) {
    setState(() {
      _selection.toggle(track);
    });
  }

  /// Leaves the selection.
  ///
  /// The clear is not guarded by [mounted], only the rebuild is: a host-owned
  /// selection outlives this screen on purpose (see [AlbumDetailScreen.selection]), so
  /// an action that finishes after a resize took the pane away still has to end
  /// the mode it belongs to. Otherwise widening the window brings back a
  /// selection whose work is already done.
  void _exitSelection() {
    _selection.clear();
    if (mounted) setState(() {});
  }

  Future<void> _addSelectedToPlaylist(List<Track> selected) async {
    await showAddToPlaylistSheet(context, selected);
    _exitSelection();
  }

  /// Runs one header action against [tracks]: this album, in the order the
  /// list above is rendering it.
  ///
  /// Nothing is re-derived here: the same list the page built is the one the
  /// queue gets, so what a listener sees is what plays. The shared runner owns
  /// the rest, including doing nothing at all for an album with no playable
  /// tracks.
  void _runAlbumAction(CollectionAction action, List<Track> tracks) {
    unawaited(runCollectionAction(context, ref, action, tracks));
  }
}

class _AlbumHeader extends StatelessWidget {
  const _AlbumHeader({
    required this.album,
    required this.trackCount,
    required this.tracks,
    required this.onAction,
    this.stacked = false,
  });

  final Album album;
  final int trackCount;
  final List<Track> tracks;

  /// Runs the chosen action against the album. One callback for all four, so
  /// the buttons and the menu cannot drift apart into different commands.
  final ValueChanged<CollectionAction> onAction;

  /// Cover above the text rather than beside it. Used by the desktop pane,
  /// which is tall and narrow - the reverse of the phone header's proportions
  /// - so the cover gets the pane's full width instead of a 120 px thumbnail.
  final bool stacked;

  @override
  Widget build(BuildContext context) {
    final String count = trackCount == 1 ? '1 song' : '$trackCount songs';
    return Padding(
      padding: const EdgeInsets.all(AppSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          if (stacked) ...<Widget>[
            AspectRatio(
              aspectRatio: 1,
              child: AlbumArtwork(artworkUri: album.artworkUri),
            ),
            const SizedBox(height: AppSpacing.md),
            _AlbumTitleBlock(album: album, tracks: tracks, count: count),
          ] else
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                SizedBox.square(
                  dimension: 120,
                  child: AlbumArtwork(artworkUri: album.artworkUri),
                ),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                    child: _AlbumTitleBlock(
                        album: album, tracks: tracks, count: count)),
              ],
            ),
          const SizedBox(height: AppSpacing.md),
          Row(
            children: <Widget>[
              Expanded(
                child: FilledButton.icon(
                  onPressed: () => onAction(CollectionAction.play),
                  icon: const Icon(Icons.play_arrow),
                  label: Text(context.l10n.playerPlay),
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: FilledButton.tonalIcon(
                  style: neutralButtonStyle(context),
                  onPressed: () => onAction(CollectionAction.shuffle),
                  icon: const Icon(Icons.shuffle),
                  label: Text(context.l10n.playerShuffle),
                ),
              ),
              // Play and Shuffle replace the queue, so the two actions that
              // extend it sit beside them rather than competing for the same
              // prominence. Same entries and same commands as the album card's
              // right-click menu, so the page and the card agree.
              PopupMenuButton<CollectionAction>(
                icon: const Icon(Icons.more_vert),
                tooltip: context.l10n.libraryMoreAlbumActions,
                itemBuilder: (BuildContext context) =>
                    queueMenuItems(context.l10n),
                onSelected: onAction,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Title, artist and song count. Identical in both header layouts, so the only
/// thing [_AlbumHeader.stacked] changes is where the cover sits.
class _AlbumTitleBlock extends ConsumerWidget {
  const _AlbumTitleBlock(
      {required this.album, required this.tracks, required this.count});

  final Album album;
  final List<Track> tracks;
  final String count;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ThemeData theme = Theme.of(context);
    final String? artist = album.artistName;
    // Artists are keyed by their folded name, so the only artists named like
    // the album's artist are the one that name gives and, for a literal
    // "Unknown Artist", the artist of songs without one.
    final String? byName = artistIdForName(artist ?? '');
    final List<Artist> matchingArtists = ref
        .watch(libraryArtistsProvider)
        .where(
          (Artist candidate) =>
              candidate.id == byName ||
              (candidate.id == kUnknownArtistId &&
                  LibraryRules.foldAlike(candidate.name, artist ?? '')),
        )
        .toList();

    final Set<String> trackArtistIds = <String>{
      for (final ({String albumId, String artistId}) ids
          in trackGroupIds(tracks))
        ids.artistId,
    };

    final Artist? matchingTrackArtist = matchingArtists
        .where((Artist candidate) => trackArtistIds.contains(candidate.id))
        .firstOrNull;

    final String? artistId = matchingTrackArtist?.id ??
        (matchingArtists.length == 1 ? matchingArtists.first.id : null);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          album.title,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.titleLarge?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        if (artist != null && artist.isNotEmpty) ...<Widget>[
          const SizedBox(height: AppSpacing.xs),
          InkWell(
            onTap: artistId == null
                ? null
                : () => context.push(AppRoutes.artistDetailPath(artistId)),
            child: Text(
              artist,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodyLarge?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        ],
        const SizedBox(height: AppSpacing.xs),
        Text(
          count,
          style: theme.textTheme.bodyMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
}
