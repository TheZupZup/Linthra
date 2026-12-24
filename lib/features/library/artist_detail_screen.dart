import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/dimens.dart';
import '../../app/routes.dart';
import '../../core/catalog/library_grouping.dart';
import '../../core/models/album.dart';
import '../../core/models/artist.dart';
import '../../core/models/track.dart';
import '../../l10n/l10n_context.dart';
import '../../shared/layout/adaptive_layout.dart';
import '../../shared/layout/pane_layout.dart';
import '../../shared/widgets/artwork_image.dart';
import '../../shared/widgets/empty_state.dart';
import '../../shared/widgets/loading_indicator.dart';
import '../../shared/widgets/neutral_button_style.dart';
import '../player/now_playing_after_play.dart';
import '../player/player_providers.dart';
import '../player/shuffle_play.dart';
import '../playlists/widgets/add_to_playlist_sheet.dart';
import 'library_browse_providers.dart';
import 'library_controller.dart';
import 'library_state.dart';
import 'track_selection.dart';
import 'unified_library_providers.dart';
import 'widgets/album_tile.dart';
import 'widgets/collection_menu.dart';
import 'widgets/selection_escape_scope.dart';
import 'widgets/track_tile.dart';

/// One artist's catalog: their albums (each opening its album detail) and all
/// their tracks, with Play all / Shuffle all.
class ArtistDetailScreen extends ConsumerStatefulWidget {
  const ArtistDetailScreen({
    required this.artistId,
    this.selection,
    super.key,
  });

  final String artistId;

  /// The selection to work in, when a host owns one. See
  /// [AlbumDetailScreen.selection]: as a detail pane the screen is unmounted by
  /// an ordinary resize, so what is picked has to outlive it.
  final TrackSelection? selection;

  @override
  ConsumerState<ArtistDetailScreen> createState() => _ArtistDetailScreenState();
}

class _ArtistDetailScreenState extends ConsumerState<ArtistDetailScreen> {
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
        body: LoadingIndicator(label: context.l10n.libraryLoadingArtist),
      );
    }

    Artist? artist;
    for (final Artist candidate in ref.watch(libraryArtistsProvider)) {
      if (candidate.id == widget.artistId) {
        artist = candidate;
        break;
      }
    }
    final List<Track> songs = ref.watch(libraryUnifiedTracksProvider);
    final List<Track> tracks = tracksForArtist(songs, widget.artistId);
    if (artist == null || tracks.isEmpty) {
      return Scaffold(
        appBar: AppBar(),
        body: EmptyState(
          icon: Icons.person_outline,
          title: context.l10n.libraryArtistNotFound,
          message: context.l10n.libraryArtistRemoved,
        ),
      );
    }

    final Artist resolved = artist;
    final List<Album> albums = albumsForArtist(songs, widget.artistId);
    final List<Track> selected = _selection.resolve(tracks);

    final Widget scaffold = Scaffold(
      appBar: _selecting
          ? _selectionAppBar(selected)
          : AppBar(
              title: Text(
                artist.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              actions: <Widget>[
                IconButton(
                  icon: const Icon(Icons.playlist_add),
                  tooltip: context.l10n.libraryAddAllToPlaylist,
                  onPressed: () => showAddToPlaylistSheet(context, tracks),
                ),
                // Play all and Shuffle all replace the queue; these extend it,
                // with the same entries and commands as the artist row's
                // right-click menu, over the list this page shows (#418).
                PopupMenuButton<CollectionAction>(
                  icon: const Icon(Icons.more_vert),
                  tooltip: context.l10n.libraryMoreArtistActions,
                  itemBuilder: (BuildContext context) =>
                      queueMenuItems(context.l10n),
                  onSelected: (CollectionAction action) => unawaited(
                    runCollectionAction(context, ref, action, tracks),
                  ),
                ),
              ],
            ),
      body: AdaptiveLayoutBuilder(
        builder: (
          BuildContext context,
          BoxConstraints constraints,
          WindowSizeClass sizeClass,
        ) {
          if (!_selecting && sizeClass.isAtLeast(WindowSizeClass.expanded)) {
            return SplitPanes(
              fixedWidth: sidePaneWidth,
              fixed: SingleChildScrollView(
                child: _ArtistHeader(
                  artist: resolved,
                  albumCount: albums.length,
                  trackCount: tracks.length,
                  stacked: true,
                  onPlay: () => _play(context, tracks),
                  onShuffle: () => _shuffle(context, tracks),
                ),
              ),
              flexible: _catalogList(albums, tracks),
            );
          }
          return AdaptiveContentWidth(
            child: _singleColumnBody(resolved, albums, tracks),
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

  Widget _singleColumnBody(
    Artist artist,
    List<Album> albums,
    List<Track> tracks,
  ) {
    return CustomScrollView(
      slivers: <Widget>[
        if (!_selecting)
          SliverToBoxAdapter(
            child: _ArtistHeader(
              artist: artist,
              albumCount: albums.length,
              trackCount: tracks.length,
              onPlay: () => _play(context, tracks),
              onShuffle: () => _shuffle(context, tracks),
            ),
          ),
        ..._catalogSlivers(albums, tracks),
      ],
    );
  }

  Widget _catalogList(List<Album> albums, List<Track> tracks) {
    return CustomScrollView(
      key: const Key('artist_detail_catalog'),
      slivers: _catalogSlivers(albums, tracks),
    );
  }

  List<Widget> _catalogSlivers(List<Album> albums, List<Track> tracks) {
    return <Widget>[
      if (!_selecting) ...<Widget>[
        if (albums.length > 1) ...<Widget>[
          SliverToBoxAdapter(
              child: _SectionHeader(label: context.l10n.libraryAlbums)),
          SliverList.builder(
            itemCount: albums.length,
            itemBuilder: (BuildContext context, int index) {
              final Album album = albums[index];
              return AlbumTile(
                album: album,
                onTap: () => _openAlbum(context, album.id),
              );
            },
          ),
        ],
        SliverToBoxAdapter(
            child: _SectionHeader(label: context.l10n.librarySongs)),
      ],
      SliverList.builder(
        itemCount: tracks.length,
        itemBuilder: (BuildContext context, int index) {
          final Track track = tracks[index];
          return TrackTile(
            tracks: tracks,
            index: index,
            selectable: true,
            selectionActive: _selecting,
            selected: _selection.contains(track.uri),
            onSelectStart: () => _enterSelection(track),
            onSelectToggle: () => _toggle(track),
            onSelectRange: _extendSelection,
            dragSelection: () => _selection.resolve(tracks),
          );
        },
      ),
    ];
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
  /// selection outlives this screen on purpose (see [ArtistDetailScreen.selection]), so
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

  void _openAlbum(BuildContext context, String albumId) {
    context.push(AppRoutes.albumDetailPath(albumId));
  }

  void _play(BuildContext context, List<Track> tracks) {
    ref.read(playbackControllerProvider).playTracks(tracks);
    showNowPlayingAfterPlay(context);
  }

  void _shuffle(BuildContext context, List<Track> tracks) {
    playShuffled(ref.read(playbackControllerProvider), tracks);
    showNowPlayingAfterPlay(context);
  }
}

class _ArtistHeader extends StatelessWidget {
  const _ArtistHeader({
    required this.artist,
    required this.albumCount,
    required this.trackCount,
    required this.onPlay,
    required this.onShuffle,
    this.stacked = false,
  });

  final Artist artist;
  final int albumCount;
  final int trackCount;
  final VoidCallback onPlay;
  final VoidCallback onShuffle;
  final bool stacked;

  static const double _stackedPortraitRadius = 72;

  @override
  Widget build(BuildContext context) {
    final String songs = trackCount == 1 ? '1 song' : '$trackCount songs';
    final String summary = albumCount > 0
        ? '${albumCount == 1 ? '1 album' : '$albumCount albums'} • $songs'
        : songs;
    return Padding(
      padding: const EdgeInsets.all(AppSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          if (stacked) ...<Widget>[
            _ArtistPortrait(artist: artist, radius: _stackedPortraitRadius),
            const SizedBox(height: AppSpacing.md),
            _ArtistTitleBlock(
              name: artist.name,
              summary: summary,
              center: true,
            ),
          ] else
            Row(
              children: <Widget>[
                _ArtistPortrait(artist: artist, radius: 36),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: _ArtistTitleBlock(
                    name: artist.name,
                    summary: summary,
                  ),
                ),
              ],
            ),
          const SizedBox(height: AppSpacing.md),
          if (stacked) ...<Widget>[
            FilledButton.icon(
              onPressed: onPlay,
              icon: const Icon(Icons.play_arrow),
              label: Text(context.l10n.libraryPlayAll),
            ),
            const SizedBox(height: AppSpacing.sm),
            FilledButton.tonalIcon(
              style: neutralButtonStyle(context),
              onPressed: onShuffle,
              icon: const Icon(Icons.shuffle),
              label: Text(context.l10n.libraryShuffleAll),
            ),
          ] else
            Row(
              children: <Widget>[
                Expanded(
                  child: FilledButton.icon(
                    onPressed: onPlay,
                    icon: const Icon(Icons.play_arrow),
                    label: Text(context.l10n.libraryPlayAll),
                  ),
                ),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: FilledButton.tonalIcon(
                    style: neutralButtonStyle(context),
                    onPressed: onShuffle,
                    icon: const Icon(Icons.shuffle),
                    label: Text(context.l10n.libraryShuffleAll),
                  ),
                ),
              ],
            ),
        ],
      ),
    );
  }
}

class _ArtistPortrait extends StatelessWidget {
  const _ArtistPortrait({required this.artist, required this.radius});

  final Artist artist;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final Uri? uri = artist.artworkUri;
    return Center(
      child: CircleAvatar(
        radius: radius,
        backgroundColor: theme.colorScheme.surfaceContainerHighest,
        backgroundImage: uri == null
            ? null
            : artworkImageProvider(
                uri,
                decodeExtent: artworkDecodeExtent(context, radius * 2),
              ),
        child: uri == null
            ? Icon(
                Icons.person,
                size: radius,
                color: theme.colorScheme.onSurface.withValues(alpha: 0.35),
              )
            : null,
      ),
    );
  }
}

class _ArtistTitleBlock extends StatelessWidget {
  const _ArtistTitleBlock({
    required this.name,
    required this.summary,
    this.center = false,
  });

  final String name;
  final String summary;
  final bool center;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final TextAlign align = center ? TextAlign.center : TextAlign.start;
    return Column(
      crossAxisAlignment:
          center ? CrossAxisAlignment.center : CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          name,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          textAlign: align,
          style: theme.textTheme.titleLarge?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: AppSpacing.xs),
        Text(
          summary,
          textAlign: align,
          style: theme.textTheme.bodyMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.md,
        AppSpacing.md,
        AppSpacing.md,
        AppSpacing.xs,
      ),
      child: Text(
        label,
        style: theme.textTheme.titleSmall?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}
