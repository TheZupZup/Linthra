import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/dimens.dart';
import '../../../core/models/playback_state.dart';
import '../../../core/models/repeat_mode.dart';
import '../../../core/services/playback_controller.dart';
import '../../../l10n/l10n_context.dart';
import '../player_providers.dart';

/// The transport row: shuffle · previous · play/pause · next · repeat.
///
/// Shuffle and repeat are live, controller-driven modes (read from
/// [PlaybackState], toggled/cycled through the [PlaybackController]); the active
/// state is shown in the accent colour and the button's selected styling.
/// Previous/next reflect the live queue (disabled at the ends) and delegate to
/// the existing queue controls; play/pause forwards straight to the controller
/// and shows a spinner while a track loads.
class PlaybackControls extends ConsumerWidget {
  const PlaybackControls({required this.state, super.key});

  final PlaybackState state;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = ref.read(playbackControllerProvider);

    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
      children: [
        _ShuffleButton(state: state, controller: controller),
        IconButton(
          iconSize: 38,
          onPressed: state.hasPrevious ? controller.skipToPrevious : null,
          icon: const Icon(Icons.skip_previous),
          tooltip: context.l10n.playerPrevious,
        ),
        _PlayPauseButton(state: state, controller: controller),
        IconButton(
          iconSize: 38,
          onPressed: state.hasNext ? controller.skipToNext : null,
          icon: const Icon(Icons.skip_next),
          tooltip: context.l10n.playerNext,
        ),
        _RepeatButton(state: state, controller: controller),
      ],
    );
  }
}

/// Toggles shuffle. Tinted with the accent colour and shown selected while on,
/// so the active state reads at a glance.
class _ShuffleButton extends StatelessWidget {
  const _ShuffleButton({required this.state, required this.controller});

  final PlaybackState state;
  final PlaybackController controller;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final enabled = state.shuffleEnabled;
    return IconButton(
      iconSize: 24,
      onPressed: () => controller.setShuffleEnabled(!enabled),
      icon: const Icon(Icons.shuffle),
      isSelected: enabled,
      // Recede when off so the transport's centre of gravity stays on the
      // play button; accent when on, matching the rest of the app.
      color: enabled
          ? theme.colorScheme.secondary
          : theme.colorScheme.onSurface.withValues(alpha: 0.65),
      tooltip:
          enabled ? context.l10n.playerShuffleOn : context.l10n.playerShuffle,
    );
  }
}

/// Cycles repeat off → all → one → off. The glyph switches to repeat-one in
/// that mode, and the button is tinted/selected whenever repeat is active.
class _RepeatButton extends StatelessWidget {
  const _RepeatButton({required this.state, required this.controller});

  final PlaybackState state;
  final PlaybackController controller;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final mode = state.repeatMode;
    final active = mode != RepeatMode.off;
    return IconButton(
      iconSize: 24,
      onPressed: () => controller.setRepeatMode(mode.next),
      icon: Icon(
        mode == RepeatMode.one ? Icons.repeat_one : Icons.repeat,
      ),
      isSelected: active,
      color: active
          ? theme.colorScheme.secondary
          : theme.colorScheme.onSurface.withValues(alpha: 0.65),
      tooltip: _tooltipFor(context, mode),
    );
  }

  static String _tooltipFor(BuildContext context, RepeatMode mode) {
    switch (mode) {
      case RepeatMode.off:
        return context.l10n.playerRepeatOff;
      case RepeatMode.all:
        return context.l10n.playerRepeatAll;
      case RepeatMode.one:
        return context.l10n.playerRepeatOne;
    }
  }
}

/// The dominant control: a large accent circle that toggles play/pause and
/// shows a spinner while the next track resolves/buffers.
///
/// The only filled control on the screen, which is all it takes to lead the
/// row. A [FilledButton], so hover, press and the keyboard focus outline are the
/// ones every other button has.
class _PlayPauseButton extends StatelessWidget {
  const _PlayPauseButton({required this.state, required this.controller});

  final PlaybackState state;
  final PlaybackController controller;

  @override
  Widget build(BuildContext context) {
    final ColorScheme colors = Theme.of(context).colorScheme;

    // Only the initial prepare shows the spinner-and-disabled state. A mid-stream
    // re-buffer keeps the (active) pause button so the user stays in control -
    // the calm "Buffering…" hint on Now Playing signals the wait instead.
    final bool loading = state.status == PlaybackStatus.loading;
    final bool playing = state.isPlayingOrStalled;
    final VoidCallback? onTap =
        loading ? null : (playing ? controller.pause : controller.play);

    // Merged, so the tooltip's label, the button and the buffering hint are one
    // node to a screen reader instead of three.
    return MergeSemantics(
      child: Tooltip(
        message: playing ? context.l10n.playerPause : context.l10n.playerPlay,
        child: Semantics(
          // The spinner says "wait" to the eye. Without this a screen reader
          // only hears a Play button that has stopped working. Same word
          // the mini player uses for its spinner.
          value: loading ? context.l10n.playerBuffering : null,
          child: FilledButton(
            onPressed: onTap,
            style: FilledButton.styleFrom(
              backgroundColor: colors.secondary,
              foregroundColor: colors.onSecondary,
              // Preparing is a pause in a control that is still there, so it
              // keeps its fill instead of greying out for a moment per track.
              disabledBackgroundColor: colors.secondary,
              disabledForegroundColor: colors.onSecondary,
              elevation: AppElevation.flat,
              fixedSize: const Size.square(72),
              padding: EdgeInsets.zero,
              shape: const CircleBorder(),
              visualDensity: VisualDensity.standard,
            ),
            child: loading
                ? _loadingIcon(colors.onSecondary)
                : _playIcon(playing, colors.onSecondary),
          ),
        ),
      ),
    );
  }

  Widget _loadingIcon(Color color) {
    return SizedBox.square(
      dimension: 26,
      child: CircularProgressIndicator(
        strokeWidth: 2.5,
        valueColor: AlwaysStoppedAnimation<Color>(color),
      ),
    );
  }

  Widget _playIcon(bool playing, Color color) {
    return Icon(
      playing ? Icons.pause : Icons.play_arrow,
      size: 40,
      color: color,
    );
  }
}
