import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/routes.dart';
import '../../../core/models/music_folder.dart';
import '../../../core/models/playlist.dart';
import '../../../core/repositories/playlist_repository.dart';
import '../../../core/services/folder_browsable_music_source.dart';
import '../../../data/repositories/playlist_repository_provider.dart';
import '../../../l10n/app_localizations.dart';
import '../../../l10n/l10n_context.dart';
import '../../../shared/widgets/unsaved_change_notice.dart';
import '../folder_browser_providers.dart';

/// A playlist file in a folder. A tap makes a playlist on this device of it,
/// which from then on is the user's own: the file is never written to, and
/// changes to it don't come after.
class PlaylistFileTile extends ConsumerStatefulWidget {
  const PlaylistFileTile({
    required this.sourceId,
    required this.file,
    super.key,
  });

  final String sourceId;
  final MusicPlaylistFile file;

  @override
  ConsumerState<PlaylistFileTile> createState() => _PlaylistFileTileState();
}

class _PlaylistFileTileState extends ConsumerState<PlaylistFileTile> {
  bool _busy = false;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      leading: const Icon(Icons.queue_music),
      title: Text(
        widget.file.name,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Text(context.l10n.foldersPlaylistImport),
      trailing: _busy
          ? const SizedBox.square(
              dimension: 20,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : const Icon(Icons.playlist_add),
      onTap: _busy ? null : _import,
    );
  }

  Future<void> _import() async {
    // Read before the first wait: the row may be gone by the time it is over.
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    final AppLocalizations l10n = context.l10n;
    final GoRouter? router = GoRouter.maybeOf(context);
    final PlaylistRepository playlists = ref.read(playlistRepositoryProvider);
    setState(() => _busy = true);
    try {
      final PlaylistContents? file = await _read();
      if (file == null) {
        _say(messenger, l10n.foldersPlaylistFailed(widget.file.name));
        return;
      }
      if (file.trackUris.isEmpty) {
        _say(messenger, l10n.foldersPlaylistNothing(file.name));
        return;
      }
      final ({String id, String message})? done =
          await _save(playlists, file, messenger, l10n);
      if (done == null) return;
      _say(
        messenger,
        done.message,
        action: router == null
            ? null
            : SnackBarAction(
                label: l10n.foldersPlaylistOpen,
                onPressed: () =>
                    router.push(AppRoutes.playlistDetailPath(done.id)),
              ),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Null when the server doesn't give it.
  Future<PlaylistContents?> _read() async {
    for (final FolderBrowsableMusicSource source
        in ref.read(folderBrowsableSourcesProvider)) {
      if (source.id == widget.sourceId && source is PlaylistFileSource) {
        try {
          return await (source as PlaylistFileSource)
              .readPlaylist(widget.file.id);
        } on Exception {
          return null;
        }
      }
    }
    return null;
  }

  /// Null when this device couldn't save it, which is said then.
  Future<({String id, String message})?> _save(
    PlaylistRepository playlists,
    PlaylistContents file,
    ScaffoldMessengerState messenger,
    AppLocalizations l10n,
  ) async {
    final List<String> songs = file.trackUris.toSet().toList();
    for (final Playlist one in await playlists.getAllPlaylists()) {
      if (!one.isRemote &&
          one.name == file.name &&
          listEquals(one.trackIds, songs)) {
        return (id: one.id, message: l10n.foldersPlaylistThere(file.name));
      }
    }
    final Playlist? created = await saveOrReport(
      messenger,
      () => playlists.createPlaylist(file.name),
    );
    if (created == null) return null;
    final bool? saved = await saveOrReport(
      messenger,
      () async {
        await playlists.addTracks(created.id, songs);
        return true;
      },
      failureMessage: l10n.unsavedPlaylistSongs(file.name),
    );
    if (saved == null) return null;
    return (
      id: created.id,
      message: file.missing == 0
          ? l10n.foldersPlaylistImported(songs.length, file.name)
          : l10n.foldersPlaylistImportedSome(file.missing, file.name),
    );
  }

  void _say(
    ScaffoldMessengerState messenger,
    String message, {
    SnackBarAction? action,
  }) {
    if (!messenger.mounted) return;
    messenger
      ..removeCurrentSnackBar()
      ..showSnackBar(
          SnackBar(content: Text(message), action: action, persist: false));
  }
}
