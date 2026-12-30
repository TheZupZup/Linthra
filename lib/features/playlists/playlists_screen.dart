import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/dimens.dart';
import '../../app/routes.dart';
import '../../core/models/playlist.dart';
import '../../core/models/track.dart';
import '../../core/repositories/playlist_repository.dart';
import '../../data/repositories/playlist_repository_provider.dart';
import '../../l10n/app_localizations.dart';
import '../../l10n/l10n_context.dart';
import '../../shared/layout/adaptive_layout.dart';
import '../../shared/layout/desktop_presentation.dart';
import '../../shared/widgets/confirm_dialog.dart';
import '../../shared/widgets/context_menu_region.dart';
import '../../shared/widgets/empty_state.dart';
import '../../shared/widgets/loading_indicator.dart';
import '../../shared/widgets/unsaved_change_notice.dart';
import '../library/remote_library_refresher.dart';
import 'kept_playlists.dart';
import 'playlist_add.dart';
import 'playlist_drag.dart';
import 'playlist_providers.dart';
import 'widgets/create_playlist_dialog.dart';

/// The Playlists tab: the user's playlists, with the always-present Favorites
/// collection pinned at the top. Playlists can be created here, and each one can
/// be opened, renamed, or deleted (with confirmation).
///
/// Opening the tab triggers a smart, throttled refresh so playlists (and
/// favourites) changed on a connected server from another client show up without
/// pressing "Sync".
class PlaylistsScreen extends ConsumerStatefulWidget {
  const PlaylistsScreen({super.key});

  @override
  ConsumerState<PlaylistsScreen> createState() => _PlaylistsScreenState();
}

class _PlaylistsScreenState extends ConsumerState<PlaylistsScreen> {
  @override
  void initState() {
    super.initState();
    // After the first frame (so it can't touch provider state mid-build), pull
    // any server-side playlist/favourite changes. Throttled + best-effort.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ref.read(remoteLibraryRefresherProvider).refresh();
    });
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final Color accent = theme.colorScheme.primary;
    final AsyncValue<List<Playlist>> playlists = ref.watch(playlistsProvider);
    final bool serverConnected =
        ref.watch(playlistSyncTargetsProvider).isNotEmpty;
    // A floating button over the list is where a thumb reaches on a phone. A
    // desktop keeps a page's actions in its header, so New playlist goes there.
    final bool desktop = usesDesktopPresentation(context);

    return Scaffold(
      appBar: AppBar(
        title: Text(context.l10n.navigationPlaylists),
        actions: <Widget>[
          if (desktop)
            Padding(
              padding: const EdgeInsetsDirectional.only(end: AppSpacing.md),
              child: FilledButton.tonalIcon(
                onPressed: () => _create(context, ref),
                icon: const Icon(Icons.add),
                label: Text(context.l10n.playlistNew),
              ),
            ),
        ],
      ),
      floatingActionButton: desktop
          ? null
          : FloatingActionButton.extended(
              onPressed: () => _create(context, ref),
              icon: const Icon(Icons.add),
              label: Text(context.l10n.playlistNew),
            ),
      // Rows of one playlist each: capped on a wide window rather than
      // stretched edge to edge.
      body: AdaptiveContentWidth(
        child: Column(
          children: <Widget>[
            ListTile(
              leading: CircleAvatar(
                backgroundColor: accent.withValues(alpha: 0.12),
                child: Icon(Icons.favorite, color: accent),
              ),
              title: Text(context.l10n.favoritesTitle),
              subtitle: Text(context.l10n.mixFavoritesDescription),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => context.push(AppRoutes.favorites),
            ),
            const Divider(height: 0),
            ListTile(
              leading: CircleAvatar(
                backgroundColor: accent.withValues(alpha: 0.12),
                child: Icon(Icons.auto_awesome, color: accent),
              ),
              title: Text(context.l10n.mixesTitle),
              subtitle: Text(context.l10n.mixesMadeByLinthra),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => context.push(AppRoutes.smartMixes),
            ),
            const Divider(height: 0),
            Expanded(
              child: playlists.when(
                loading: () =>
                    LoadingIndicator(label: context.l10n.playlistsLoading),
                error: (_, __) => const _PlaylistsError(),
                data: (List<Playlist> items) => items.isEmpty
                    ? _PlaylistsEmpty(serverConnected: serverConnected)
                    : ListView.builder(
                        // Room for the last row to scroll clear of the
                        // floating button, where there is one.
                        padding: EdgeInsets.only(bottom: desktop ? 0 : 88),
                        itemCount: items.length,
                        itemBuilder: (context, index) =>
                            _PlaylistTile(playlist: items[index]),
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _create(BuildContext context, WidgetRef ref) async {
    final List<PlaylistSyncTarget> targets =
        ref.read(playlistSyncTargetsProvider);
    final PlaylistEdit? edit = await showCreatePlaylistDialog(
      context,
      syncTargets: targets,
    );
    if (edit == null || !context.mounted) return;
    await saveOrReport(
      ScaffoldMessenger.maybeOf(context),
      () => ref.read(playlistRepositoryProvider).createPlaylist(
            edit.name,
            description: edit.description,
            source: edit.source,
          ),
    );
  }
}

class _PlaylistTile extends ConsumerWidget {
  const _PlaylistTile({required this.playlist});

  final Playlist playlist;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ThemeData theme = Theme.of(context);
    // The same two actions the trailing button offers, on right-click and on
    // the keyboard's menu key. Rename and delete are all the domain
    // layer supports for a playlist from here, so that is all the menu claims.
    final Widget row = ContextMenuRegion<_PlaylistMenuAction>(
      itemBuilder: (BuildContext context) => _menuItems(context),
      onSelected: (action) => _run(context, ref, action),
      child: ListTile(
        leading: CircleAvatar(
          backgroundColor: theme.colorScheme.primary.withValues(alpha: 0.12),
          child: Icon(
            playlist.isRemote ? Icons.cloud_outlined : Icons.queue_music,
            color: theme.colorScheme.primary,
          ),
        ),
        title: Text(
          playlist.name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        subtitle: Text(
          _subtitle(
            context.l10n,
            kept: ref.watch(
              keptPlaylistsProvider.select((k) => k.ids.contains(playlist.id)),
            ),
          ),
        ),
        trailing: PopupMenuButton<_PlaylistMenuAction>(
          icon: const Icon(Icons.more_vert),
          tooltip: context.l10n.playlistActions,
          onSelected: (action) => _run(context, ref, action),
          itemBuilder: (context) => _menuItems(context),
        ),
        onTap: () => context.push(AppRoutes.playlistDetailPath(playlist.id)),
      ),
    );
    // Dropping tracks here adds them. The row is the clear target the
    // issue asks for: it is the playlist, named, with its song count.
    return PlaylistDropRegion(
      playlist: playlist,
      onDrop: (List<Track> tracks) => _addDropped(context, ref, tracks),
      onRefused: (String message) => _say(context, message),
      builder: (BuildContext context, PlaylistDropState state) =>
          PlaylistDropHighlight(state: state, child: row),
    );
  }

  /// Adds dropped tracks through the same plan the "Add to playlist" sheet
  /// uses, so a drop can never put a track in a playlist the sheet would have
  /// refused, and reports what actually landed.
  Future<void> _addDropped(
    BuildContext context,
    WidgetRef ref,
    List<Track> tracks,
  ) async {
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
    if (plan == null) return;
    messenger.showSnackBar(SnackBar(content: Text(plan.resultMessage(l10n))));
  }

  void _say(BuildContext context, String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  /// One list for both the button and the right-click menu, so they can never
  /// offer different things.
  List<PopupMenuEntry<_PlaylistMenuAction>> _menuItems(BuildContext context) {
    return <PopupMenuEntry<_PlaylistMenuAction>>[
      PopupMenuItem<_PlaylistMenuAction>(
        value: _PlaylistMenuAction.rename,
        child: ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.edit_outlined),
          title: Text(context.l10n.playlistRename),
        ),
      ),
      PopupMenuItem<_PlaylistMenuAction>(
        value: _PlaylistMenuAction.delete,
        child: ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.delete_outline),
          title: Text(context.l10n.playlistDeleteConfirm),
        ),
      ),
    ];
  }

  /// "{n} songs", with a subtle source/status suffix: "· Sync failed" when a
  /// sync didn't land, otherwise the server label ("· Jellyfin", "· Navidrome")
  /// for a synced playlist so its origin is clear without cluttering the row.
  /// Local playlists show none. Then whether it is kept offline.
  String _subtitle(AppLocalizations l10n, {required bool kept}) {
    final String? label = playlist.syncState == PlaylistSyncState.syncFailed
        ? l10n.playlistSyncFailed
        : playlist.source.serverLabel;
    return <String>[
      l10n.playlistSongCount(playlist.length),
      if (label != null) label,
      if (kept) l10n.playlistKept,
    ].join(' · ');
  }

  Future<void> _run(
    BuildContext context,
    WidgetRef ref,
    _PlaylistMenuAction action,
  ) async {
    switch (action) {
      case _PlaylistMenuAction.rename:
        await _rename(context, ref);
      case _PlaylistMenuAction.delete:
        await _delete(context, ref);
    }
  }

  Future<void> _rename(BuildContext context, WidgetRef ref) async {
    // Read before the dialog, not after it. The list can rebuild this row
    // while the dialog is up (the phone turned sideways to type, a shorter
    // window, a refresh that dropped a playlist), and reading through its ref
    // then throws: the name the listener saved would never be applied.
    final PlaylistRepository repository = ref.read(playlistRepositoryProvider);
    final ScaffoldMessengerState? messenger =
        ScaffoldMessenger.maybeOf(context);
    final PlaylistEdit? edit = await showRenamePlaylistDialog(
      context,
      initialName: playlist.name,
      initialDescription: playlist.description,
    );
    if (edit == null) return;
    await saveOrReport(
      messenger,
      () => repository.renamePlaylist(
        playlist.id,
        edit.name,
        description: edit.description,
      ),
    );
  }

  Future<void> _delete(BuildContext context, WidgetRef ref) async {
    // Read before the dialog, for the same reason as in [_rename].
    final PlaylistRepository repository = ref.read(playlistRepositoryProvider);
    final ScaffoldMessengerState? messenger =
        ScaffoldMessenger.maybeOf(context);
    final bool confirmed = await showConfirmDialog(
      context,
      title: context.l10n.playlistDelete,
      message: context.l10n.playlistDeleteQuestion(playlist.name),
      confirmLabel: context.l10n.playlistDeleteConfirm,
    );
    if (!confirmed) return;
    await saveOrReport(messenger, () => repository.deletePlaylist(playlist.id));
  }
}

enum _PlaylistMenuAction { rename, delete }

/// The empty Playlists state, worded for the situation: signed in to a server
/// (your server playlists land here after a sync) vs not (create one, or sign in
/// to import). A failed *load* is a separate state - see [_PlaylistsError].
class _PlaylistsEmpty extends StatelessWidget {
  const _PlaylistsEmpty({required this.serverConnected});

  final bool serverConnected;

  @override
  Widget build(BuildContext context) {
    return EmptyState(
      icon: Icons.queue_music_outlined,
      title: context.l10n.playlistsNone,
      message: serverConnected
          ? context.l10n.playlistsNoneSynced
          : context.l10n.playlistsNoneLocal,
    );
  }
}

class _PlaylistsError extends StatelessWidget {
  const _PlaylistsError();

  @override
  Widget build(BuildContext context) {
    return EmptyState(
      icon: Icons.error_outline,
      title: context.l10n.playlistsLoadFailed,
      message: context.l10n.commonTryAgainInAMoment,
    );
  }
}
