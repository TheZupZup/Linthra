import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/services/playback_source_label.dart';
import '../../l10n/l10n_context.dart';
import '../library/source_preference_controller.dart';
import '../settings/source/default_provider_section.dart';
import 'source_status.dart';
import 'source_status_providers.dart';

/// The desktop sidebar's default source: which one is preferred, and a menu to
/// change it.
///
/// The same choice as the "Default source" card in Settings, read and written
/// through [defaultProviderControllerProvider], so the two always agree. Like
/// the card, it is only there with two or more sources to choose between.
///
/// It changes which copy of a song is preferred from the next one picked on.
/// What is queued stays as it is.
class SidebarSourceSwitcher extends ConsumerWidget {
  const SidebarSourceSwitcher({super.key});

  /// The menu's value for Automatic: a menu closed without a choice is null.
  static const String _automatic = '';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!DefaultProviderSettingsSection.isOffered(ref)) {
      return const SizedBox.shrink();
    }
    final ThemeData theme = Theme.of(context);
    final String? selected = ref.watch(defaultProviderControllerProvider);
    final List<DefaultSourceOption> options =
        defaultSourceOptions(context.l10n, ref);
    final Map<String, SourceStatusPresentation> away =
        <String, SourceStatusPresentation>{
      for (final ConfiguredSourceStatus source
          in ref.watch(configuredSourceStatusesProvider))
        if (source.presentation.needsAttention)
          source.sourceId: source.presentation,
    };
    final Color color = away.containsKey(selected)
        ? theme.colorScheme.error
        : theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.75);

    return Semantics(
      button: true,
      child: PopupMenuButton<String>(
        key: const Key('sidebar_source_switcher'),
        tooltip: context.l10n.providerDefaultSource,
        initialValue: selected ?? _automatic,
        onSelected: (String id) => ref
            .read(defaultProviderControllerProvider.notifier)
            .setDefaultProvider(id),
        itemBuilder: (BuildContext context) => <PopupMenuEntry<String>>[
          for (final DefaultSourceOption option in options)
            CheckedPopupMenuItem<String>(
              value: option.id ?? _automatic,
              checked: option.id == selected,
              // Preferring a server that is away would only send every song
              // through a failure first.
              enabled: !away.containsKey(option.id),
              child: Text(
                away[option.id]?.description(context.l10n) ?? option.title,
              ),
            ),
        ],
        child: Container(
          constraints: const BoxConstraints(minWidth: 80, minHeight: 48),
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(Icons.library_music_outlined, size: 18, color: color),
              const SizedBox(height: 2),
              Text(
                selected == null
                    ? context.l10n.providerAutomatic
                    : PlaybackSourceLabel.forSourceId(selected),
                style: theme.textTheme.labelSmall?.copyWith(color: color),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
