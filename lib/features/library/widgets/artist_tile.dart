import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/catalog/library_grouping.dart';
import '../../../core/models/artist.dart';
import '../../../core/models/track.dart';
import '../../../l10n/l10n_context.dart';
import '../../../shared/focus/focus_ring.dart';
import '../../../shared/widgets/artwork_image.dart';
import '../../../shared/widgets/context_menu_region.dart';
import '../../playlists/widgets/add_to_playlist_sheet.dart';
import '../unified_library_providers.dart';
import 'collection_menu.dart';

/// One row in the Artists list: avatar, name, album count, and track count.
///
/// A tap opens the artist. A long-press sends every artist track through the
/// shared bulk playlist flow and its existing duplicate/source safeguards.
class ArtistTile extends ConsumerWidget {
  const ArtistTile({
    required this.artist,
    this.onTap,
    this.kindLabel,
    super.key,
  });

  final Artist artist;
  final VoidCallback? onTap;

  /// Put before the subtitle ("Artist · …") where rows of several kinds share
  /// one list, as the search's mixed results do. Null in the artists list.
  final String? kindLabel;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ThemeData theme = Theme.of(context);
    // Right-click (and the keyboard's menu key) offers what an artist page's
    // own buttons already do; the long-press stays exactly the
    // add-to-playlist shortcut a phone has always had.
    return ContextMenuRegion<CollectionAction>(
      itemBuilder: (BuildContext context) => collectionMenuItems(context.l10n),
      onSelected: (CollectionAction action) =>
          runCollectionAction(context, ref, action, _tracks(ref)),
      child: FocusRing(
        child: ListTile(
          leading: _ArtistAvatar(artworkUri: artist.artworkUri),
          title: Text(
            artist.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          subtitle: Text(
            _labelled(_subtitle(artist)),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          trailing: const Icon(Icons.chevron_right),
          onTap: onTap,
          onLongPress: () => _addAllToPlaylist(context, ref),
        ),
      ),
    );
  }

  List<Track> _tracks(WidgetRef ref) =>
      tracksForArtist(ref.read(libraryUnifiedTracksProvider), artist.id);

  void _addAllToPlaylist(BuildContext context, WidgetRef ref) {
    final List<Track> tracks = _tracks(ref);
    if (tracks.isNotEmpty) {
      showAddToPlaylistSheet(context, tracks);
    }
  }

  String _labelled(String subtitle) {
    final String? label = kindLabel;
    if (label == null) return subtitle;
    return subtitle.isEmpty ? label : '$label · $subtitle';
  }

  static String _subtitle(Artist artist) {
    final String songs =
        artist.trackCount == 1 ? '1 song' : '${artist.trackCount} songs';
    if (artist.albumCount <= 0) return songs;
    final String albums =
        artist.albumCount == 1 ? '1 album' : '${artist.albumCount} albums';
    return '$albums • $songs';
  }
}

/// A circular artist avatar: artwork when present, otherwise a tinted glyph.
class _ArtistAvatar extends StatelessWidget {
  const _ArtistAvatar({required this.artworkUri});

  /// The avatar's logical size, named so the decode bound is derived from the
  /// same number the box is rather than repeating it.
  static const double _avatarDimension = 48;

  final Uri? artworkUri;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final Uri? uri = artworkUri;
    return SizedBox.square(
      dimension: _avatarDimension,
      child: ClipOval(
        child: uri == null
            ? _placeholder(theme)
            : Image(
                image: artworkImageProvider(
                  uri,
                  decodeExtent: artworkDecodeExtent(context, _avatarDimension),
                ),
                fit: BoxFit.cover,
                gaplessPlayback: true,
                errorBuilder: (_, __, ___) => _placeholder(theme),
                frameBuilder: (context, child, frame, wasSync) {
                  if (wasSync || frame != null) return child;
                  return _placeholder(theme);
                },
              ),
      ),
    );
  }

  Widget _placeholder(ThemeData theme) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest,
      ),
      child: Icon(
        Icons.person,
        color: theme.colorScheme.onSurface.withValues(alpha: 0.35),
      ),
    );
  }
}
