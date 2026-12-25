import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/dimens.dart';
import '../../../app/shortcuts/shortcut_action.dart';
import '../../../app/shortcuts/shortcut_binding.dart';
import '../../../app/shortcuts/shortcut_labels.dart';
import '../../../l10n/l10n_context.dart';
import '../../help/keyboard_shortcuts_help.dart';

/// The "Keyboard shortcuts" card on the Music & playback settings page.
///
/// Desktop-only (the screen decides that). A read-only list of what each
/// action answers to, plus the way into the help window, which shows the same
/// map grouped and described and is also what `Ctrl+/` opens from anywhere.
class KeyboardShortcutsSettingsSection extends ConsumerWidget {
  const KeyboardShortcutsSettingsSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ThemeData theme = Theme.of(context);
    final Color muted = theme.colorScheme.onSurfaceVariant;
    final Map<ShortcutAction, ShortcutBinding> bindings =
        ref.watch(activeShortcutBindingsProvider);

    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.md,
          AppSpacing.md,
          AppSpacing.md,
          AppSpacing.sm,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Text(context.l10n.shortcutsTitle,
                style: theme.textTheme.titleMedium),
            const SizedBox(height: AppSpacing.xs),
            Text(
              context.l10n.shortcutsMediaKeys,
              style: theme.textTheme.bodySmall?.copyWith(color: muted),
            ),
            const SizedBox(height: AppSpacing.sm),
            for (final ShortcutActionDefinition definition
                in ShortcutActions.definitions)
              _ShortcutRow(
                definition: definition,
                binding:
                    bindings[definition.action] ?? definition.defaultBinding,
              ),
            const Align(
              alignment: Alignment.centerRight,
              child: _ShowAllShortcutsButton(),
            ),
          ],
        ),
      ),
    );
  }
}

/// The way into the help window from Settings.
///
/// Stateful only to own a [FocusNode]: the window hands the keyboard back to
/// whatever opened it, and a button that was clicked never had focus for
/// Flutter to restore on its own. Naming the node means a mouse user comes back
/// to this button rather than to a page with no focus at all.
class _ShowAllShortcutsButton extends StatefulWidget {
  const _ShowAllShortcutsButton();

  @override
  State<_ShowAllShortcutsButton> createState() =>
      _ShowAllShortcutsButtonState();
}

class _ShowAllShortcutsButtonState extends State<_ShowAllShortcutsButton> {
  final FocusNode _node = FocusNode(debugLabel: 'show all shortcuts');

  @override
  void dispose() {
    _node.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return TextButton.icon(
      focusNode: _node,
      onPressed: () => unawaited(
        showKeyboardShortcutsHelp(context, returnFocusTo: _node),
      ),
      icon: const Icon(Icons.keyboard_outlined, size: 18),
      label: Text(context.l10n.shortcutsShowAll),
    );
  }
}

/// One action's row: what it is and what it is bound to.
class _ShortcutRow extends StatelessWidget {
  const _ShortcutRow({required this.definition, required this.binding});

  final ShortcutActionDefinition definition;
  final ShortcutBinding binding;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
      child: Row(
        children: <Widget>[
          // Both texts give way, and the chord gets the larger share: it is the
          // longer of the two.
          Expanded(
              flex: 3,
              child: Text(shortcutLabel(context.l10n, definition.action))),
          const SizedBox(width: AppSpacing.xs),
          Expanded(
            flex: 4,
            child: Text(
              binding.label,
              textAlign: TextAlign.end,
              style: theme.textTheme.bodyMedium?.copyWith(
                fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
