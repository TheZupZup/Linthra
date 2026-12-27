import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/models/cast_state.dart';
import '../../../l10n/l10n_context.dart';
import 'cast_devices_sheet.dart';
import 'cast_providers.dart';

/// The now-playing cast affordance. Renders from [castStateProvider] and opens
/// the [CastDevicesSheet]; it never talks to a cast SDK directly.
///
/// Where casting isn't available the button is visible but muted, and the sheet
/// says why. While connected it switches to the filled cast-connected glyph,
/// and anything that interrupts casting while the sheet is closed is said in a
/// snack bar, so the music doesn't just stop without a word.
class CastButton extends ConsumerStatefulWidget {
  const CastButton({super.key});

  @override
  ConsumerState<CastButton> createState() => _CastButtonState();
}

class _CastButtonState extends ConsumerState<CastButton> {
  bool _isSheetOpen = false;

  @override
  Widget build(BuildContext context) {
    ref.listen(castStateProvider, _onState);
    final theme = Theme.of(context);
    final service = ref.watch(castServiceProvider);
    final state = ref.watch(castStateProvider).valueOrNull ?? service.state;

    final Color color;
    if (state.isConnected) {
      color = theme.colorScheme.primary;
    } else if (state.isAvailable) {
      color = theme.colorScheme.onSurface.withValues(alpha: 0.85);
    } else {
      // Unavailable: present but visibly inactive.
      color = theme.colorScheme.onSurface.withValues(alpha: 0.38);
    }

    return IconButton(
      onPressed: _openSheet,
      icon: Icon(state.isConnected ? Icons.cast_connected : Icons.cast),
      color: color,
      isSelected: state.isConnected,
      tooltip: state.isAvailable
          ? context.l10n.castTitle
          : state.message == null
              ? context.l10n.castNotAvailable
              : context.l10n.castTooltipUnavailable,
    );
  }

  void _onState(AsyncValue<CastState>? before, AsyncValue<CastState> after) {
    final CastNotice? notice = after.valueOrNull?.notice;
    final CastState? was = before?.valueOrNull;
    if (_isSheetOpen || notice == null || notice == was?.notice) return;
    if (!(was?.isConnected ?? false)) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(content: Text(castNoticeText(context.l10n, notice))),
    );
  }

  Future<void> _openSheet() async {
    _isSheetOpen = true;
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (_) => const CastDevicesSheet(),
    );
    _isSheetOpen = false;
  }
}
