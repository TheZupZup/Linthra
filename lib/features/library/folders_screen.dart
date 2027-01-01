import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/dimens.dart';
import '../../core/models/music_folder.dart';
import '../../core/services/folder_browsable_music_source.dart';
import '../../core/sources/local/folder_location.dart';
import '../../core/sources/local/local_folder_browser_source.dart';
import '../../l10n/l10n_context.dart';
import '../../shared/widgets/empty_state.dart';
import '../../shared/widgets/loading_indicator.dart';
import '../settings/source/local_music_controller.dart';
import 'folder_browser_providers.dart';
import 'selected_folder_controller.dart';
import 'widgets/playlist_file_tile.dart';
import 'widgets/track_tile.dart';

/// Browses the music folders on this device and the directory hierarchy of
/// Jellyfin, Navidrome/Subsonic and WebDAV, one level at a time.
///
/// A top-level destination beside Library, Playlists, Downloads and Settings,
/// with its own navigation branch - so a folder you were three levels deep in
/// is still open when you come back to it from another tab.
///
/// A server's hierarchy is fetched on demand, so this does not require the
/// directory tree to be persisted or recursively synced first. With no folder-capable
/// server connected it shows an empty state pointing at Connections rather
/// than disappearing, so the feature is discoverable before it is usable.
///
/// Android's system Back first walks up the folder trail; only at the roots
/// does it leave the screen.
///
/// This is also where the local library's folders are managed from. The music
/// folders you configured are listed above the servers, and **Add folder** in
/// the header runs the same `LocalMusicController.addFolder` command that
/// Settings ▸ Local music does, so there is one folder picker, one selection,
/// and one scan, whichever of the two you reach for. Library is left to
/// browsing and searching music.
class FoldersScreen extends ConsumerStatefulWidget {
  const FoldersScreen({super.key});

  @override
  ConsumerState<FoldersScreen> createState() => _FoldersScreenState();
}

class _FoldersScreenState extends ConsumerState<FoldersScreen> {
  final List<_FolderLocation> _trail = <_FolderLocation>[];

  @override
  Widget build(BuildContext context) {
    final List<FolderBrowsableMusicSource> sources =
        ref.watch(folderBrowsableSourcesProvider);
    // A pick or a scan already running is the reason to grey the action out,
    // and that is the local-music controller's own state rather than a second
    // copy of it kept here.
    final bool busy =
        ref.watch(localMusicControllerProvider.select((state) => state.busy));
    // The stored selection, which is also the second reason to hold the action
    // back. `addAndPersist` merges the chosen folder into whatever it can read
    // at that moment, so a pick answered before the stored list has loaded
    // would persist the new folder *alone* and drop the roots already
    // configured. Waiting for it to resolve costs a few milliseconds of a
    // shared-preferences read and removes that window entirely. An error
    // releases the action too: the rest of the app reads this selection the
    // same way, and leaving the button dead forever would be worse than
    // matching them.
    final AsyncValue<List<String>> selection =
        ref.watch(selectedFolderControllerProvider);
    // One notion of "resolved", so the action and the body can never disagree:
    // null only while the read is genuinely in flight. A read that *failed*
    // resolves to nothing rather than to a spinner that never stops, which is
    // also how the rest of the app reads this selection.
    final List<String>? localFolders = selection.hasValue || selection.hasError
        ? selection.valueOrNull ?? const <String>[]
        : null;
    final VoidCallback? onAddFolder =
        busy || localFolders == null ? null : _addFolder;

    return Scaffold(
      appBar: AppBar(
        title: Text(context.l10n.navigationFolders),
        actions: <Widget>[
          IconButton(
            key: const Key('folders_add_folder'),
            icon: const Icon(Icons.create_new_folder_outlined),
            // Icon-only, so this label is the only name the action has, for
            // a pointer hovering it and for a screen reader alike.
            tooltip: context.l10n.foldersAddMusicFolder,
            onPressed: onAddFolder,
          ),
        ],
      ),
      body: _body(
        sources,
        localFolders: localFolders,
        onAddFolder: onAddFolder,
      ),
    );
  }

  /// Adds a music folder to the local library: the one command behind both the
  /// header action and the empty state.
  ///
  /// It delegates to [LocalMusicController], which owns picking, persisting and
  /// scanning, including Android's device-wide library, which a folder doesn't
  /// get added to. Nothing about folder state or scanning is decided here;
  /// this screen only reports the outcome.
  Future<void> _addFolder() async {
    await ref.read(localMusicControllerProvider.notifier).addFolder();
    if (!mounted) return;
    final String? message = ref.read(localMusicControllerProvider).message;
    if (message == null) return;
    ScaffoldMessenger.of(context)
      ..removeCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Widget _body(
    List<FolderBrowsableMusicSource> sources, {
    required List<String>? localFolders,
    required VoidCallback? onAddFolder,
  }) {
    if (_trail.isNotEmpty &&
        !_stillThere(_trail.first, sources, localFolders)) {
      // A sign-out, or a music folder being removed, can happen while this
      // screen is open. Return to roots on the
      // next frame instead of trying to fetch with a session that no longer
      // exists (and never mutate state during build).
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(_trail.clear);
      });
      return LoadingIndicator(label: context.l10n.foldersLoading);
    }

    if (_trail.isEmpty) {
      // Nothing to intercept at the roots, so no listener is registered and
      // Back behaves exactly as it does on the other top-level destinations.
      return _FolderRoots(
        sources: sources,
        localFolders: localFolders,
        onOpen: _openRoot,
        onOpenLocal: _openLocal,
        // The same callback the header carries, null and all: one command, so
        // the two ways in are tappable together or not at all. A second tap
        // during the first pick would otherwise open a second folder dialog,
        // and the two picks would race each other's scan.
        onAddFolder: onAddFolder,
      );
    }

    // BackButtonListener talks directly to the Router used by go_router, and
    // can consume the physical/system Back event before the app's root route
    // is closed - which a nested PopScope does not do reliably on every
    // Android back implementation.
    return BackButtonListener(
      onBackButtonPressed: _handleSystemBack,
      child: _FolderContents(
        location: _trail.last,
        onBack: _goBack,
        onOpen: _openChild,
      ),
    );
  }

  /// Consumes Android Back only when this branch is the one on screen and
  /// there is a folder level to leave.
  ///
  /// The shell keeps every branch mounted inside an IndexedStack, so a Folders
  /// screen sitting three levels deep behind the Library tab would otherwise
  /// swallow Back while the user is looking at Library. go_router marks the
  /// inactive branches by disabling their tickers, which is the one signal
  /// available here that distinguishes "mounted" from "visible" - the branches
  /// are all laid out at the same offset, so measuring bounds cannot.
  Future<bool> _handleSystemBack() async {
    if (_trail.isEmpty || !TickerMode.valuesOf(context).enabled) {
      return false;
    }
    // A song's menu or sheet over the list (on this tab's navigator), or a
    // dialog over the whole app (on the root one), is what Back closes first;
    // the router pops it once this declines. Walking up a level underneath it
    // left it open over a folder it no longer belonged to.
    if (!(ModalRoute.of(context)?.isCurrent ?? true) ||
        Navigator.of(context, rootNavigator: true).canPop()) {
      return false;
    }
    _goBack();
    return true;
  }

  void _openRoot(FolderBrowsableMusicSource source, MusicFolder folder) {
    setState(() {
      _trail.add(
        _FolderLocation(
          sourceId: source.id,
          sourceName: source.displayName,
          folder: folder,
        ),
      );
    });
  }

  void _openLocal(String folder) {
    setState(() {
      _trail.add(
        _FolderLocation(
          sourceId: LocalFolderBrowserSource.sourceId,
          sourceName: context.l10n.foldersOnThisDevice,
          folder: LocalFolderBrowserSource.root(folder),
        ),
      );
    });
  }

  /// Whether the folder the trail starts at can still be browsed. True while
  /// the selected folders are being read again.
  static bool _stillThere(
    _FolderLocation start,
    List<FolderBrowsableMusicSource> sources,
    List<String>? localFolders,
  ) =>
      start.sourceId == LocalFolderBrowserSource.sourceId
          ? localFolders == null || localFolders.contains(start.folder.id)
          : sources.any((source) => source.id == start.sourceId);

  void _openChild(MusicFolder folder) {
    final _FolderLocation current = _trail.last;
    setState(() {
      _trail.add(
        _FolderLocation(
          sourceId: current.sourceId,
          sourceName: current.sourceName,
          folder: folder,
        ),
      );
    });
  }

  void _goBack() {
    if (_trail.isEmpty) return;
    setState(() => _trail.removeLast());
  }
}

class _FolderRoots extends ConsumerWidget {
  const _FolderRoots({
    required this.sources,
    required this.localFolders,
    required this.onOpen,
    required this.onOpenLocal,
    required this.onAddFolder,
  });

  final List<FolderBrowsableMusicSource> sources;

  /// The configured local roots, or null while the stored selection is still
  /// being read. The two are not the same thing: "none yet" is a claim about
  /// the user's library, and making it before the read lands would be a guess.
  final List<String>? localFolders;

  final void Function(FolderBrowsableMusicSource source, MusicFolder folder)
      onOpen;

  final ValueChanged<String> onOpenLocal;

  /// Null while the local-music command is running, or while the stored
  /// selection has yet to resolve, which disables the empty state's button the
  /// same way it greys out the header action.
  final VoidCallback? onAddFolder;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final List<String>? localFolders = this.localFolders;

    if (localFolders == null && sources.isEmpty) {
      // Nothing to show yet and nothing true to say about it: a spinner that
      // names itself beats an empty state that claims a library is empty when
      // it may be about to list three folders.
      return LoadingIndicator(label: context.l10n.foldersLoading);
    }

    if (sources.isEmpty && localFolders!.isEmpty) {
      return EmptyState(
        icon: Icons.folder_off_outlined,
        title: context.l10n.foldersNone,
        message: context.l10n.foldersNoneHint,
        // The same command as the header action: one way to add a folder, so
        // whichever one the user finds first behaves identically.
        action: FilledButton.icon(
          key: const Key('folders_empty_add_folder'),
          onPressed: onAddFolder,
          icon: const Icon(Icons.create_new_folder_outlined),
          label: Text(context.l10n.foldersAddFolder),
        ),
      );
    }

    // Roots are cached like any other level, so they need the same deliberate
    // way past it: a top-level folder added or renamed on the server would
    // otherwise stay hidden behind the cached list. Always-scrollable for the
    // usual reason, a couple of servers do not fill a screen.
    return RefreshIndicator(
      onRefresh: () => _refreshRoots(ref, sources),
      child: ListView(
        key: const Key('folder_browser_roots'),
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.only(bottom: AppSpacing.xl),
        children: <Widget>[
          if (localFolders != null && localFolders.isNotEmpty)
            _LocalFoldersSection(folders: localFolders, onOpen: onOpenLocal),
          for (final FolderBrowsableMusicSource source in sources)
            _SourceRootsSection(
              key: ValueKey<String>('folder_source_${source.id}'),
              source: source,
              onOpen: (folder) => onOpen(source, folder),
            ),
        ],
      ),
    );
  }
}

/// The music folders configured on this device, listed above the servers.
///
/// Removing one, rescanning and forgetting the source stay in Settings ▸ Local
/// music rather than being reimplemented here.
class _LocalFoldersSection extends StatelessWidget {
  const _LocalFoldersSection({required this.folders, required this.onOpen});

  final List<String> folders;
  final ValueChanged<String> onOpen;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);

    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.md,
              vertical: AppSpacing.sm,
            ),
            child: Text(
              context.l10n.foldersOnThisDevice,
              style: theme.textTheme.titleSmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          for (final String folder in folders)
            _LocalFolderTile(
              key: ValueKey<String>('local_folder_$folder'),
              location: FolderLocation.parse(folder),
              onOpen: () => onOpen(folder),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.md,
              AppSpacing.xs,
              AppSpacing.md,
              0,
            ),
            child: Text(
              context.l10n.foldersManageHint,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _LocalFolderTile extends StatelessWidget {
  const _LocalFolderTile({
    required this.location,
    required this.onOpen,
    super.key,
  });

  final FolderLocation location;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      leading: Icon(
        // Android's device-wide library is a mode, not a directory, so it does
        // not get to wear a folder icon.
        location.isAndroidMediaStore
            ? Icons.library_music_outlined
            : Icons.folder_outlined,
      ),
      title: Text(
        location.displayLabel,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      // Android's library says what the songs are, not which folder they're
      // in, so there is nothing to walk down.
      trailing:
          location.isAndroidMediaStore ? null : const Icon(Icons.chevron_right),
      onTap: location.isAndroidMediaStore ? null : onOpen,
    );
  }
}

/// Re-reads every connected source's root list for one pull-to-refresh.
///
/// Failures are swallowed for the same reason as [_refresh]: each section shows
/// its own error state, and a gesture-driven future that rejects would surface
/// the same failure a second time as an unhandled async error. One slow or
/// broken server must not stop the others from refreshing, so these are awaited
/// together rather than in sequence.
Future<void> _refreshRoots(
  WidgetRef ref,
  List<FolderBrowsableMusicSource> sources,
) async {
  await Future.wait<void>(<Future<void>>[
    for (final FolderBrowsableMusicSource source in sources)
      () async {
        ref.invalidate(folderRootFoldersProvider(source.id));
        try {
          await ref.read(folderRootFoldersProvider(source.id).future);
        } catch (_) {
          // Rendered by the section's own error state.
        }
      }(),
  ]);
}

class _SourceRootsSection extends ConsumerWidget {
  const _SourceRootsSection({
    required this.source,
    required this.onOpen,
    super.key,
  });

  final FolderBrowsableMusicSource source;
  final ValueChanged<MusicFolder> onOpen;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ThemeData theme = Theme.of(context);
    final AsyncValue<List<MusicFolder>> roots =
        ref.watch(folderRootFoldersProvider(source.id));

    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.md,
              vertical: AppSpacing.sm,
            ),
            child: Text(
              source.displayName,
              style: theme.textTheme.titleSmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          roots.when(
            loading: () => Padding(
              padding: const EdgeInsets.all(AppSpacing.lg),
              child: LoadingIndicator(label: context.l10n.foldersLoading),
            ),
            error: (_, __) => _FolderError(
              message: context.l10n.foldersLoadFailed(source.displayName),
              onRetry: () =>
                  ref.invalidate(folderRootFoldersProvider(source.id)),
            ),
            data: (List<MusicFolder> folders) {
              if (folders.isEmpty) {
                return ListTile(
                  leading: const Icon(Icons.folder_off_outlined),
                  title: Text(context.l10n.foldersNoneReported),
                );
              }
              return Column(
                children: <Widget>[
                  for (final MusicFolder folder in folders)
                    ListTile(
                      key: ValueKey<String>(
                        'folder_root_${source.id}_${folder.id}',
                      ),
                      leading: const Icon(Icons.folder_outlined),
                      title: Text(
                        folder.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => onOpen(folder),
                    ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

/// Re-reads [request] for a pull-to-refresh gesture.
///
/// The failure is swallowed on purpose. RefreshIndicator drives this from a
/// gesture and does not handle a rejected future, so letting a dropped server
/// connection through would surface it as an unhandled async error on top of
/// the error state the provider already renders. The watched AsyncValue is what
/// tells the user; this future only has to end so the spinner retracts.
Future<void> _refresh(WidgetRef ref, FolderBrowseRequest request) async {
  ref.invalidate(folderListingProvider(request));
  try {
    await ref.read(folderListingProvider(request).future);
  } catch (_) {
    // Rendered by the provider's error state, not by the indicator.
  }
}

class _FolderContents extends ConsumerWidget {
  const _FolderContents({
    required this.location,
    required this.onBack,
    required this.onOpen,
  });

  final _FolderLocation location;
  final VoidCallback onBack;
  final ValueChanged<MusicFolder> onOpen;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final FolderBrowseRequest request = FolderBrowseRequest(
      sourceId: location.sourceId,
      folderId: location.folder.id,
    );
    final AsyncValue<MusicFolderListing> listing =
        ref.watch(folderListingProvider(request));
    final ThemeData theme = Theme.of(context);

    return Column(
      children: <Widget>[
        Material(
          color: theme.colorScheme.surfaceContainerLow,
          child: ListTile(
            key: const Key('folder_browser_header'),
            leading: IconButton(
              icon: const Icon(Icons.arrow_back),
              tooltip: context.l10n.foldersBack,
              onPressed: onBack,
            ),
            title: Text(
              location.folder.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            subtitle: Text(
              location.sourceName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ),
        Expanded(
          child: listing.when(
            // The library changing under an open folder keeps it on screen, and
            // where it was scrolled to, until it was read again.
            skipLoadingOnReload: true,
            loading: () => LoadingIndicator(label: context.l10n.foldersLoading),
            error: (_, __) => _FolderError(
              message: context.l10n.foldersOpenFailed,
              onRetry: () => ref.invalidate(folderListingProvider(request)),
            ),
            data: (MusicFolderListing data) {
              // Pull to refresh is the way out of the cache above: the level is
              // held for a few minutes, so a folder you just changed on the
              // server needs a deliberate way to be re-read.
              //
              // The empty state lives *inside* the refreshable scrollable, and
              // the physics are always-scrollable, because those are exactly
              // the folders that need it most: a folder that is empty or has
              // three entries cannot overscroll on clamping physics, so an
              // indicator wrapped around content alone would be unreachable in
              // the one case where the user knows the server has changed.
              return RefreshIndicator(
                onRefresh: () => _refresh(ref, request),
                child: data.isEmpty
                    ? ListView(
                        key: const Key('folder_browser_contents'),
                        physics: const AlwaysScrollableScrollPhysics(),
                        children: <Widget>[
                          SizedBox(
                            height: MediaQuery.sizeOf(context).height * 0.5,
                            child: EmptyState(
                              icon: Icons.folder_open_outlined,
                              title: context.l10n.foldersEmpty,
                              message: context.l10n.foldersEmptyHint,
                            ),
                          ),
                        ],
                      )
                    : ListView.builder(
                        key: const Key('folder_browser_contents'),
                        physics: const AlwaysScrollableScrollPhysics(),
                        itemCount: data.folders.length +
                            data.playlists.length +
                            data.tracks.length,
                        itemBuilder: (BuildContext context, int index) {
                          if (index < data.folders.length) {
                            final MusicFolder folder = data.folders[index];
                            return ListTile(
                              key: ValueKey<String>(
                                'folder_child_${folder.id}',
                              ),
                              leading: const Icon(Icons.folder_outlined),
                              title: Text(
                                folder.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              trailing: const Icon(Icons.chevron_right),
                              onTap: () => onOpen(folder),
                            );
                          }
                          final int below = index - data.folders.length;
                          if (below < data.playlists.length) {
                            final MusicPlaylistFile file =
                                data.playlists[below];
                            return PlaylistFileTile(
                              key: ValueKey<String>(
                                  'folder_playlist_${file.id}'),
                              sourceId: location.sourceId,
                              file: file,
                            );
                          }
                          final int trackIndex = below - data.playlists.length;
                          return TrackTile(
                            key: ValueKey<String>(
                              'folder_track_${data.tracks[trackIndex].uri}',
                            ),
                            tracks: data.tracks,
                            index: trackIndex,
                          );
                        },
                      ),
              );
            },
          ),
        ),
      ],
    );
  }
}

class _FolderError extends StatelessWidget {
  const _FolderError({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(AppSpacing.lg),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          const Icon(Icons.cloud_off_outlined, size: 36),
          const SizedBox(height: AppSpacing.sm),
          Text(message, textAlign: TextAlign.center),
          const SizedBox(height: AppSpacing.md),
          FilledButton.icon(
            onPressed: onRetry,
            icon: const Icon(Icons.refresh),
            label: Text(context.l10n.commonTryAgain),
          ),
        ],
      ),
    );
  }
}

class _FolderLocation {
  const _FolderLocation({
    required this.sourceId,
    required this.sourceName,
    required this.folder,
  });

  final String sourceId;
  final String sourceName;
  final MusicFolder folder;
}
