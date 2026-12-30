import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/dimens.dart';
import '../../core/models/audio_cd.dart';
import '../../core/models/track.dart';
import '../../core/sources/audio_cd/audio_cd_track_mapper.dart';
import '../../l10n/app_localizations.dart';
import '../../l10n/l10n_context.dart';
import '../../shared/focus/focus_ring.dart';
import '../../shared/layout/adaptive_layout.dart';
import '../../shared/widgets/context_menu_region.dart';
import '../../shared/widgets/empty_state.dart';
import '../../shared/widgets/loading_indicator.dart';
import '../../shared/widgets/neutral_button_style.dart';
import '../library/widgets/album_track_number.dart';
import '../library/widgets/collection_menu.dart';
import '../player/now_playing.dart';
import '../player/now_playing_after_play.dart';
import '../player/player_providers.dart';
import '../player/widgets/track_duration_label.dart';
import 'audio_cd_providers.dart';

/// The audio CD in one drive: its tracks, played and queued like any song.
///
/// It follows the drive: another disc shows its own tracks, and an ejected one
/// leaves the page saying so.
class AudioCdScreen extends ConsumerWidget {
  const AudioCdScreen({required this.driveId, super.key});

  final String driveId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AppLocalizations l10n = context.l10n;
    final AsyncValue<AudioCdInspection> read =
        ref.watch(audioCdProvider(driveId));
    // Not the last disc's tracks while the next one is read.
    final AudioCdInspection? inspection =
        read.isLoading ? null : read.valueOrNull;
    final AudioCdDisc? disc = inspection?.disc;
    final List<Track> tracks = disc == null
        ? const <Track>[]
        : AudioCdTrackMapper.tracksOf(
            disc,
            untitledDisc: l10n.audioCdTitle,
            untitledTrack: (int number) =>
                l10n.audioCdTrack(number.toString().padLeft(2, '0')),
          );
    return Scaffold(
      appBar: AppBar(title: Text(l10n.audioCdTitle)),
      body: read.isLoading
          ? LoadingIndicator(label: l10n.audioCdReading)
          : tracks.isEmpty
              ? _NoTracks(
                  status: inspection?.status,
                  onRetry: () => ref.invalidate(audioCdProvider(driveId)),
                )
              : AdaptiveContentWidth(
                  child: ListView.builder(
                    itemCount: tracks.length + 1,
                    itemBuilder: (BuildContext context, int index) => index == 0
                        ? _Header(disc: disc!, tracks: tracks)
                        : _TrackRow(tracks: tracks, index: index - 1),
                  ),
                ),
    );
  }
}

class _Header extends ConsumerWidget {
  const _Header({required this.disc, required this.tracks});

  final AudioCdDisc disc;
  final List<Track> tracks;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ThemeData theme = Theme.of(context);
    final AppLocalizations l10n = context.l10n;
    final TextStyle? quiet = theme.textTheme.bodyMedium?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    void run(CollectionAction action) =>
        unawaited(runCollectionAction(context, ref, action, tracks));
    return Padding(
      padding: const EdgeInsets.all(AppSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Text(
            disc.title ?? l10n.audioCdTitle,
            style: theme.textTheme.titleLarge?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: AppSpacing.xs),
          if (disc.artist != null) Text(disc.artist!, style: quiet),
          Text(
            l10n.audioCdContents(tracks.length, disc.totalDuration.inMinutes),
            style: quiet,
          ),
          const SizedBox(height: AppSpacing.md),
          Row(
            children: <Widget>[
              Expanded(
                child: FilledButton.icon(
                  onPressed: () => run(CollectionAction.play),
                  icon: const Icon(Icons.play_arrow),
                  label: Text(l10n.playerPlay),
                ),
              ),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: FilledButton.tonalIcon(
                  style: neutralButtonStyle(context),
                  onPressed: () => run(CollectionAction.shuffle),
                  icon: const Icon(Icons.shuffle),
                  label: Text(l10n.playerShuffle),
                ),
              ),
              PopupMenuButton<CollectionAction>(
                icon: const Icon(Icons.more_vert),
                tooltip: l10n.audioCdMoreActions,
                itemBuilder: (BuildContext context) =>
                    queueMenuItems(context.l10n),
                onSelected: run,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// One track. Tapping it plays the disc from there.
class _TrackRow extends ConsumerWidget {
  const _TrackRow({required this.tracks, required this.index});

  final List<Track> tracks;
  final int index;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final Track track = tracks[index];
    final String? artist = track.artistName;
    final NowPlayingRowState? nowPlaying =
        ref.watch(nowPlayingProvider.select((n) => n.stateForRow(track)));
    void run(CollectionAction action) => unawaited(
          runCollectionAction(context, ref, action, <Track>[track]),
        );
    return ContextMenuRegion<CollectionAction>(
      itemBuilder: (BuildContext context) => queueMenuItems(context.l10n),
      onSelected: run,
      child: FocusRing(
        child: ListTile(
          leading: AlbumTrackNumber(
            trackNumber: track.trackNumber,
            nowPlaying: nowPlaying,
          ),
          title: Text(
            track.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          // On most discs it is the disc's own, said above already.
          subtitle: artist == null || artist == track.albumArtistName
              ? null
              : Text(artist, maxLines: 1, overflow: TextOverflow.ellipsis),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              TrackDurationLabel(duration: track.duration),
              PopupMenuButton<CollectionAction>(
                icon: const Icon(Icons.more_vert),
                tooltip: context.l10n.libraryMoreActions,
                itemBuilder: (BuildContext context) =>
                    queueMenuItems(context.l10n),
                onSelected: run,
              ),
            ],
          ),
          onTap: () {
            unawaited(
              ref
                  .read(playbackControllerProvider)
                  .playTracks(tracks, startIndex: index),
            );
            showNowPlayingAfterPlay(context);
          },
        ),
      ),
    );
  }
}

/// Why there is nothing to play.
class _NoTracks extends StatelessWidget {
  const _NoTracks({required this.status, required this.onRetry});

  final AudioCdInspectionStatus? status;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final AppLocalizations l10n = context.l10n;
    final (String title, String message, bool canRetry) = switch (status) {
      AudioCdInspectionStatus.noDisc => (
          l10n.audioCdNoDisc,
          l10n.audioCdNoDiscHint,
          false,
        ),
      AudioCdInspectionStatus.notAudioCd => (
          l10n.audioCdNoAudio,
          l10n.audioCdNoAudioHint,
          false,
        ),
      AudioCdInspectionStatus.discChanged => (
          l10n.audioCdChanged,
          l10n.audioCdChangedHint,
          true,
        ),
      AudioCdInspectionStatus.driveUnavailable ||
      AudioCdInspectionStatus.unsupported =>
        (l10n.audioCdNoDrive, l10n.audioCdNoDriveHint, false),
      AudioCdInspectionStatus.permissionDenied => (
          l10n.audioCdNotAllowed,
          l10n.audioCdNotAllowedHint,
          true,
        ),
      // A disc whose contents give no id can't be told from another one.
      AudioCdInspectionStatus.success ||
      AudioCdInspectionStatus.unreadable ||
      null =>
        (l10n.audioCdUnreadable, l10n.audioCdUnreadableHint, true),
    };
    return EmptyState(
      icon: Icons.album_outlined,
      title: title,
      message: message,
      action: canRetry
          ? FilledButton(
              onPressed: onRetry,
              child: Text(l10n.commonTryAgain),
            )
          : null,
    );
  }
}
