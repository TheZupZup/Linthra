import 'package:flutter/material.dart';

import '../../../app/dimens.dart';
import '../../../core/catalog/library_grouping.dart';
import '../../../core/models/track.dart';
import '../../../l10n/l10n_context.dart';
import '../../../shared/focus/focus_ring.dart';
import '../../../shared/focus/list_keyboard_navigation.dart';
import '../song_sort.dart';
import 'track_tile.dart';

/// A track list with first-letter section grouping and an A–Z fast-scroll
/// index pinned to the trailing edge, so large libraries stay navigable.
///
/// Tracks are ordered by [sort] (by title, A to Z, unless told otherwise),
/// ignoring case, common accents and leading spaces, and grouped under a
/// header for each leading letter of the sorted-by value: "Été" files under E.
/// Values that don't start with A–Z (digits, symbols, other scripts) share one
/// '#' section, and songs with no artist or album to sort by share a last one.
/// An order by date added has no letters to jump to, so it shows neither
/// headers nor the rail.
/// The vertical index rail mirrors exactly the sections present, in list
/// order, and jumps the list to a section on tap or drag (a contacts-app style
/// scrubber).
///
/// Both the rows and the index work off the *same* sorted list, so a row's tap
/// queues the rest of the library in the order the user sees - see [TrackTile].
class AlphabetTrackList extends StatefulWidget {
  const AlphabetTrackList({
    required this.tracks,
    this.sort = SongSort.fallback,
    this.addedAt = const <String, DateTime>{},
    this.catalog,
    this.selectable = false,
    this.selectionActive = false,
    this.selectedUris = const <String>{},
    this.onSelectToggle,
    this.onSelectStart,
    this.onSelectRange,
    super.key,
  });

  final List<Track> tracks;

  /// The order the rows are in, and so what the sections and the rail index.
  final SongSort sort;

  /// When each track first entered the library, by [Track.uri], for the date
  /// added orders. Ignored by the others.
  final Map<String, DateTime> addedAt;

  /// The whole list [tracks] was filtered from, when a search narrowed it, so
  /// the artist and album orders file each song under the album its other
  /// songs name. See [SongAlbums].
  final List<Track>? catalog;

  /// Whether rows can enter multi-select (long-press) and toggle selection.
  final bool selectable;

  /// Whether the host is currently in selection mode.
  final bool selectionActive;

  /// Provider-namespaced uris ([Track.uri]) of the currently-selected tracks.
  /// Keyed by uri, not the bare id, so two different-provider songs that share a
  /// server-side id are never selected together.
  final Set<String> selectedUris;

  /// Toggles a track's selection (tap while in selection mode).
  final void Function(Track track)? onSelectToggle;

  /// Starts selection with a track (long-press, or a Ctrl-click from nothing).
  final void Function(Track track)? onSelectStart;

  /// Shift-click: extend the selection to a row, over the list *as sorted
  /// here*. This list sorts its own rows, so the host cannot compute a range
  /// against the tracks it handed in.
  final void Function(List<Track> tracks, int index)? onSelectRange;

  @override
  State<AlphabetTrackList> createState() => _AlphabetTrackListState();
}

class _AlphabetTrackListState extends State<AlphabetTrackList> {
  /// Fixed extents let the index compute an exact scroll offset for any letter
  /// without measuring laid-out widgets.
  ///
  /// The row extent follows the theme's [VisualDensity] rather than being one
  /// number for everyone: a desktop theme is compact, and a list of song
  /// rows is where that difference is worth the most - eight pixels a row is a
  /// couple more songs per screen on every scroll. Touch keeps 64 exactly.
  static const double _baseTrackExtent = 64;
  static const double _headerExtent = 36;

  double _trackExtent = _baseTrackExtent;

  /// Width of the trailing A–Z rail. The list reserves this much right-side
  /// padding so rows (and the 3-dot overflow menu) never sit under the rail.
  static const double _railWidth = 28;

  final ScrollController _controller = ScrollController();

  late List<Track> _sorted;

  /// [AlphabetTrackList.catalog]'s albums, and the catalog they came from, so
  /// each search sorts against them rather than walking the catalog again.
  SongAlbums? _albums;
  List<Track>? _albumsCatalog;
  late List<_Entry> _entries;
  late List<String> _letters;
  late Map<String, double> _letterOffsets;

  /// Where each song's row sits in [_entries], by uri.
  ///
  /// The list stays on screen while it updates (a rescan, a sync, a heart), so
  /// a row has to follow its song to its new place rather than stay at its
  /// index and take whatever song lands there: a song's menu that is open at
  /// that moment would otherwise act on the song now drawn in that row.
  late Map<String, int> _entryIndexByUri;

  /// The section the list is currently parked at - highlighted in the rail and
  /// shown in the scrub bubble. Tracks both manual scrolling and rail drags.
  String? _activeLetter;

  /// True while the user is touching/dragging the rail, which surfaces the
  /// larger active-letter bubble.
  bool _scrubbing = false;

  @override
  void initState() {
    super.initState();
    _rebuildIndex();
    _controller.addListener(_syncActiveLetter);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // The per-letter offsets are measured in row extents, so a density change
    // (a theme swap, or this list being rebuilt on another platform in a test)
    // has to re-derive them or the rail would scroll to the wrong song.
    final double extent = (_baseTrackExtent +
            Theme.of(context).visualDensity.baseSizeAdjustment.dy)
        .clamp(48.0, _baseTrackExtent);
    if (extent != _trackExtent) {
      _trackExtent = extent;
      _rebuildIndex();
    }
  }

  @override
  void didUpdateWidget(AlphabetTrackList oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.tracks, widget.tracks) ||
        oldWidget.sort != widget.sort ||
        !identical(oldWidget.addedAt, widget.addedAt) ||
        !identical(oldWidget.catalog, widget.catalog)) {
      _rebuildIndex();
    }
  }

  @override
  void dispose() {
    _controller.removeListener(_syncActiveLetter);
    _controller.dispose();
    super.dispose();
  }

  /// (Re)derives the sorted list, the flat header/track entry list, and the
  /// per-letter scroll offsets from the current tracks.
  ///
  /// The order and the sections come from the same key, so every section is
  /// one contiguous run and each letter appears once. Sorting on one
  /// key and grouping on another put '#' at both ends of the list.
  void _rebuildIndex() {
    final List<Track>? catalog = widget.catalog;
    final bool filesByAlbum = widget.sort.field == SongSortField.artist ||
        widget.sort.field == SongSortField.album;
    if (catalog != null &&
        filesByAlbum &&
        !identical(catalog, _albumsCatalog)) {
      _albums = SongAlbums.of(catalog);
      _albumsCatalog = catalog;
    }
    final SortedSongs sorted = sortSongs(
      widget.tracks,
      widget.sort,
      addedAt: widget.addedAt,
      albums: catalog != null && filesByAlbum ? _albums : null,
    );
    _sorted = sorted.tracks;
    final List<String>? sections = sorted.sections;

    _entries = <_Entry>[];
    _letters = <String>[];
    _letterOffsets = <String, double>{};
    _entryIndexByUri = <String, int>{};

    double offset = 0;
    String? current;
    for (var i = 0; i < _sorted.length; i++) {
      final String? letter = sections?[i];
      if (letter != null && letter != current) {
        current = letter;
        _letters.add(letter);
        _letterOffsets[letter] = offset;
        _entries.add(_Entry.header(letter));
        offset += _headerExtent;
      }
      _entryIndexByUri[_sorted[i].uri] = _entries.length;
      _entries.add(_Entry.track(i));
      offset += _trackExtent;
    }
    _activeLetter = _letters.isNotEmpty ? _letters.first : null;
  }

  /// What a section's header reads: its letter, or what its songs are missing.
  String _sectionTitle(String letter) {
    if (letter != kUnknownSongSection) return letter;
    return widget.sort.field == SongSortField.album
        ? kUnknownAlbum
        : kUnknownArtist;
  }

  /// What a screen reader says for a section's letter on the rail.
  String _sectionSemanticsLabel(String letter) {
    final String things = switch (widget.sort.field) {
      SongSortField.artist => 'artists',
      SongSortField.album => 'albums',
      SongSortField.title || SongSortField.dateAdded => 'songs',
    };
    return switch (letter) {
      '#' => context.l10n.alphabetJumpSymbol(things),
      kUnknownSongSection => widget.sort.field == SongSortField.album
          ? context.l10n.alphabetJumpNoAlbum
          : context.l10n.alphabetJumpNoArtist,
      _ => context.l10n.alphabetJumpTo(letter),
    };
  }

  /// Keeps [_activeLetter] in step with normal list scrolling so the rail
  /// highlight reflects where the user actually is, not just where they tapped.
  void _syncActiveLetter() {
    if (!_controller.hasClients) return;
    final letter = _letterForOffset(_controller.offset);
    if (letter != null && letter != _activeLetter) {
      setState(() => _activeLetter = letter);
    }
  }

  /// The last section whose header sits at or above [offset] - i.e. the section
  /// currently scrolled to the top of the viewport.
  String? _letterForOffset(double offset) {
    String? result;
    for (final entry in _letterOffsets.entries) {
      if (entry.value <= offset + 1) {
        result = entry.key;
      } else {
        break;
      }
    }
    return result ?? (_letters.isNotEmpty ? _letters.first : null);
  }

  void _jumpToLetter(String letter) {
    final offset = _letterOffsets[letter];
    if (offset == null || !_controller.hasClients) return;
    final max = _controller.position.maxScrollExtent;
    _controller.jumpTo(offset.clamp(0.0, max));
    if (letter != _activeLetter) {
      setState(() => _activeLetter = letter);
    }
  }

  @override
  Widget build(BuildContext context) {
    final showRail = _letters.length >= 2;
    // Home and End jump to the ends of the library the way they do in any
    // desktop list; the arrow keys already walk it row by row. It wraps
    // the list alone: the rail's letters are focus stops too, and inside the
    // same region End would take the rail's last letter for the bottom row.
    return Stack(
      children: [
        ListKeyboardNavigation(
          child: ListView.builder(
            key: const Key('library_track_list'),
            controller: _controller,
            // Reserve room for the rail so rows never render beneath it.
            padding:
                EdgeInsets.only(right: showRail ? _railWidth : AppSpacing.md),
            itemCount: _entries.length,
            itemExtentBuilder: (index, _) =>
                _entries[index].isHeader ? _headerExtent : _trackExtent,
            findChildIndexCallback: (Key key) =>
                key is ValueKey<String> ? _entryIndexByUri[key.value] : null,
            itemBuilder: (context, i) {
              final entry = _entries[i];
              if (entry.isHeader) {
                return _SectionHeader(title: _sectionTitle(entry.letter!));
              }
              final int trackIndex = entry.trackIndex!;
              final Track track = _sorted[trackIndex];
              return TrackTile(
                key: ValueKey<String>(track.uri),
                tracks: _sorted,
                index: trackIndex,
                selectable: widget.selectable,
                selectionActive: widget.selectionActive,
                selected: widget.selectedUris.contains(track.uri),
                onSelectToggle: widget.onSelectToggle == null
                    ? null
                    : () => widget.onSelectToggle!(track),
                onSelectStart: widget.onSelectStart == null
                    ? null
                    : () => widget.onSelectStart!(track),
                onSelectRange: widget.onSelectRange,
                // Resolved from the sorted list the rows are drawn from, so a
                // drag carries the selection in the order the user sees it.
                // Only runs when a drag actually starts.
                dragSelection: () => <Track>[
                  for (final Track candidate in _sorted)
                    if (widget.selectedUris.contains(candidate.uri)) candidate,
                ],
              );
            },
          ),
        ),
        if (showRail)
          Positioned(
            top: 0,
            bottom: 0,
            right: 0,
            width: _railWidth,
            child: _AlphabetIndex(
              letters: _letters,
              semanticsLabel: _sectionSemanticsLabel,
              activeLetter: _activeLetter,
              onSelected: _jumpToLetter,
              onScrubChanged: (scrubbing) =>
                  setState(() => _scrubbing = scrubbing),
            ),
          ),
        if (showRail && _scrubbing && _activeLetter != null)
          Positioned(
            right: _railWidth + AppSpacing.sm,
            top: 0,
            bottom: 0,
            child: Center(child: _ScrubBubble(letter: _activeLetter!)),
          ),
      ],
    );
  }
}

/// A flat-list entry: either a section header (carrying its [letter]) or a
/// track (carrying its index into the sorted track list).
class _Entry {
  const _Entry.header(this.letter) : trackIndex = null;
  const _Entry.track(this.trackIndex) : letter = null;

  final String? letter;
  final int? trackIndex;

  bool get isHeader => letter != null;
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.title});

  final String title;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.md,
        AppSpacing.sm,
        AppSpacing.md,
        AppSpacing.xs,
      ),
      child: Align(
        alignment: Alignment.centerLeft,
        child: Text(
          title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.labelLarge?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
            fontWeight: FontWeight.bold,
          ),
        ),
      ),
    );
  }
}

/// The big translucent letter shown beside the rail while the user is
/// scrubbing, so the target section is legible even under a fingertip.
class _ScrubBubble extends StatelessWidget {
  const _ScrubBubble({required this.letter});

  final String letter;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      width: 48,
      height: 48,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: theme.colorScheme.primary,
        borderRadius: const BorderRadius.all(Radius.circular(AppRadii.md)),
      ),
      child: Text(
        letter,
        style: theme.textTheme.titleLarge?.copyWith(
          color: theme.colorScheme.onPrimary,
          fontWeight: FontWeight.bold,
        ),
      ),
    );
  }
}

/// The A–Z scrubber rail, pinned to the trailing edge at a fixed [width]. It
/// renders only the letters present and maps a tap or vertical drag to the
/// nearest letter, jumping the list to that section. The active letter is
/// drawn in the accent colour; the rest stay subtle.
///
/// The pointer works on the rail as a whole, so a drag can sweep across the
/// letters. The keyboard and screen readers get each letter as its own button
/// (see [_IndexLetter]), since a single scrubber surface is nothing they can
/// act on.
class _AlphabetIndex extends StatelessWidget {
  const _AlphabetIndex({
    required this.letters,
    required this.semanticsLabel,
    required this.activeLetter,
    required this.onSelected,
    required this.onScrubChanged,
  });

  final List<String> letters;

  /// What a screen reader announces for each letter.
  final String Function(String letter) semanticsLabel;
  final String? activeLetter;
  final ValueChanged<String> onSelected;
  final ValueChanged<bool> onScrubChanged;

  void _handle(Offset localPosition, double height) {
    if (letters.isEmpty || height <= 0) return;
    final fraction = (localPosition.dy / height).clamp(0.0, 0.999);
    onSelected(letters[(fraction * letters.length).floor()]);
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        // Fill the available height so a tap/drag maps linearly across the
        // whole list, and the hit area matches the height used for mapping.
        final double height =
            constraints.hasBoundedHeight ? constraints.maxHeight : 0;
        return GestureDetector(
          key: const Key('library_alphabet_index'),
          behavior: HitTestBehavior.opaque,
          // The letters carry their own tap actions for assistive tech. The
          // drag's scroll actions would only be a second, vaguer way in.
          excludeFromSemantics: true,
          onTapDown: (d) => _handle(d.localPosition, height),
          onVerticalDragStart: (d) {
            onScrubChanged(true);
            _handle(d.localPosition, height);
          },
          onVerticalDragUpdate: (d) => _handle(d.localPosition, height),
          onVerticalDragEnd: (_) => onScrubChanged(false),
          onVerticalDragCancel: () => onScrubChanged(false),
          child: SizedBox(
            height: height > 0 ? height : null,
            // Tab walks the letters top to bottom, then leaves the rail.
            child: FocusTraversalGroup(
              child: Column(
                mainAxisSize: height > 0 ? MainAxisSize.max : MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  for (final letter in letters)
                    _IndexLetter(
                      key: ValueKey<String>(letter),
                      letter: letter,
                      semanticsLabel: semanticsLabel(letter),
                      active: letter == activeLetter,
                      onPressed: () => onSelected(letter),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

/// One letter of the rail, as a button the keyboard can reach and a screen
/// reader can press.
///
/// It handles no pointer input of its own: a tap or drag on the rail goes to
/// the rail, which is what lets a finger scrub across the letters. Enter and
/// Space arrive as [ActivateIntent] from the app's default shortcuts.
class _IndexLetter extends StatelessWidget {
  const _IndexLetter({
    required this.letter,
    required this.semanticsLabel,
    required this.active,
    required this.onPressed,
    super.key,
  });

  final String letter;
  final String semanticsLabel;
  final bool active;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      container: true,
      button: true,
      selected: active,
      label: semanticsLabel,
      onTap: onPressed,
      child: FocusRing(
        borderRadius: BorderRadius.circular(AppRadii.sm),
        child: FocusableActionDetector(
          actions: <Type, Action<Intent>>{
            ActivateIntent: CallbackAction<ActivateIntent>(
              onInvoke: (_) {
                onPressed();
                return null;
              },
            ),
          },
          child: ExcludeSemantics(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xs),
              child: Text(
                letter,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: active
                      ? theme.colorScheme.primary
                      : theme.colorScheme.onSurfaceVariant,
                  fontWeight: active ? FontWeight.bold : FontWeight.w600,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
