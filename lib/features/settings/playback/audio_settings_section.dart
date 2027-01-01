import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/dimens.dart';
import '../../../core/models/audio_output_device.dart';
import '../../../core/native/api/audio_backend.dart';
import '../../../core/native/api/crossfade.dart';
import '../../../core/platform/host_platform.dart';
import '../../../data/repositories/audio_output_device_service_provider.dart';
import '../../../data/repositories/host_platform_provider.dart';
import '../../../l10n/app_localizations.dart';
import '../../../l10n/l10n_context.dart';
import '../../../shared/widgets/settings_card_title.dart';
import 'audio_backend_controller.dart';
import 'audio_output_controller.dart';
import 'crossfade_controller.dart';
import 'normalize_volume_controller.dart';

/// The "Audio" card on the Music & playback settings page.
///
/// "Normalize volume" is offered everywhere. The output device picker below it
/// only shows where Linthra can route audio itself: Linux, through libmpv, and
/// Android, as the output the player prefers. A car decides for itself.
///
/// The card never touches the audio engine directly: the output choice goes
/// through [AudioOutputController], which applies it to the backend and decides
/// whether it is stable enough to remember, and the normalize switch only
/// writes the preference the playback layer reads.
class AudioSettingsSection extends ConsumerStatefulWidget {
  const AudioSettingsSection({super.key});

  @override
  ConsumerState<AudioSettingsSection> createState() =>
      _AudioSettingsSectionState();
}

class _AudioSettingsSectionState extends ConsumerState<AudioSettingsSection> {
  @override
  void initState() {
    super.initState();
    // Enumerating means asking the platform, so it happens when the page is opened
    // rather than at launch. Deferred past the first frame so building this
    // widget never drives a provider mid-build.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (!ref.read(audioOutputDeviceServiceProvider).isSupported) return;
      final AudioOutputSettingsState? current =
          ref.read(audioOutputControllerProvider).valueOrNull;
      if (current != null && current.hasEnumerated) return;
      ref.read(audioOutputControllerProvider.notifier).refresh();
    });
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final Color muted = theme.colorScheme.onSurfaceVariant;
    final bool canRoute =
        ref.watch(audioOutputDeviceServiceProvider).isSupported;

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
            SettingsCardTitle(
                icon: Icons.speaker_outlined,
                title: context.l10n.settingsAudio),
            const SizedBox(height: AppSpacing.xs),
            Text(
              context.l10n.settingsNormalizeIntro,
              style: theme.textTheme.bodySmall?.copyWith(color: muted),
            ),
            const SizedBox(height: AppSpacing.xs),
            const NormalizeVolumeTile(contentPadding: EdgeInsets.zero),
            // Only libmpv's engine plays two songs at once.
            if (ref.watch(hostPlatformProvider) == HostPlatform.linux)
              const CrossfadeTile(),
            if (canRoute) ...<Widget>[
              const Divider(),
              const _OutputSettings(),
            ],
          ],
        ),
      ),
    );
  }
}

/// The output device part of the card, where the platform lets Linthra route.
class _OutputSettings extends ConsumerWidget {
  const _OutputSettings();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ThemeData theme = Theme.of(context);
    final Color muted = theme.colorScheme.onSurfaceVariant;
    final AsyncValue<AudioOutputSettingsState> async =
        ref.watch(audioOutputControllerProvider);
    final AudioOutputSettingsState state =
        async.valueOrNull ?? const AudioOutputSettingsState();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Row(
          children: <Widget>[
            Expanded(
              child: Text(
                context.l10n.settingsAudioOutput,
                style: theme.textTheme.titleSmall,
              ),
            ),
            IconButton(
              tooltip: context.l10n.settingsAudioRefresh,
              icon: const Icon(Icons.refresh),
              onPressed: async.isLoading
                  ? null
                  : () => ref
                      .read(audioOutputControllerProvider.notifier)
                      .refresh(),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.xs),
        Text(
          ref.watch(hostPlatformProvider) == HostPlatform.android
              ? context.l10n.settingsAudioIntroAndroid
              : context.l10n.settingsAudioIntro,
          style: theme.textTheme.bodySmall?.copyWith(color: muted),
        ),
        const SizedBox(height: AppSpacing.md),
        _OutputPicker(state: state, isBusy: async.isLoading),
        if (state.outputRecoveryFailed) ...<Widget>[
          const SizedBox(height: AppSpacing.sm),
          // The one case where playback may not be coming out anywhere:
          // the chosen output went away and the system default was refused
          // too. Recoverable, and said so - never left silently muted.
          _Note(
            icon: Icons.volume_off_outlined,
            text: context.l10n.settingsAudioGone,
            color: theme.colorScheme.error,
            action: (
              label: context.l10n.settingsTryAgain,
              onPressed: async.isLoading
                  ? null
                  : () => ref
                      .read(audioOutputControllerProvider.notifier)
                      .refresh(),
            ),
          ),
        ] else if (state.savedDeviceUnavailable) ...<Widget>[
          const SizedBox(height: AppSpacing.sm),
          _Note(
            icon: Icons.info_outline,
            text: context.l10n.settingsAudioSavedMissing,
            color: muted,
          ),
        ],
        if (state.selectionFailed) ...<Widget>[
          const SizedBox(height: AppSpacing.sm),
          _Note(
            icon: Icons.error_outline,
            text: context.l10n.settingsAudioFailed(
              audioOutputLabel(context.l10n, state.selected),
            ),
            color: theme.colorScheme.error,
          ),
        ],
        if (!state.selected.isSystemDefault && !state.isRemembered) ...[
          const SizedBox(height: AppSpacing.sm),
          _Note(
            icon: Icons.history_toggle_off,
            text: state.selected.isPhoneSpeaker
                ? context.l10n.settingsAudioSpeakerKept
                : context.l10n.settingsAudioHandle,
            color: muted,
          ),
        ],
      ],
    );
  }
}

/// The "Normalize volume" switch. Writes the preference through
/// [normalizeVolumeControllerProvider]; the playback engine reads it and applies
/// the gain. Disabled while the stored value is still loading.
class NormalizeVolumeTile extends ConsumerWidget {
  const NormalizeVolumeTile({super.key, this.contentPadding});

  final EdgeInsetsGeometry? contentPadding;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AsyncValue<bool> normalize =
        ref.watch(normalizeVolumeControllerProvider);
    final bool isOn = normalize.valueOrNull ?? false;
    return SwitchListTile(
      contentPadding: contentPadding,
      secondary: const Icon(Icons.volume_up_outlined),
      title: Text(context.l10n.settingsNormalize),
      subtitle: Text(context.l10n.settingsNormalizeHint),
      value: isOn,
      onChanged: normalize.isLoading
          ? null
          : (value) => ref
              .read(normalizeVolumeControllerProvider.notifier)
              .setEnabled(value),
    );
  }
}

/// How long songs fade into each other: a slider from off to the longest.
class CrossfadeTile extends ConsumerWidget {
  const CrossfadeTile({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AsyncValue<int> chosen = ref.watch(crossfadeControllerProvider);
    final int seconds = chosen.valueOrNull ?? 0;
    final CrossfadeController controller =
        ref.read(crossfadeControllerProvider.notifier);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.compare_arrows),
          title: Text(context.l10n.settingsCrossfade),
          subtitle: Text(context.l10n.settingsCrossfadeHint),
          // The slider says it to a screen reader.
          trailing: ExcludeSemantics(child: Text(_length(context, seconds))),
        ),
        MergeSemantics(
          child: Semantics(
            label: context.l10n.settingsCrossfade,
            child: Slider(
              max: crossfadeMaxSeconds().toDouble(),
              divisions: crossfadeMaxSeconds(),
              value: seconds.toDouble(),
              semanticFormatterCallback: (double value) =>
                  _length(context, value.round()),
              onChanged: chosen.hasValue
                  ? (double value) => controller.choose(value.round())
                  : null,
              onChangeEnd: (_) => controller.save(),
            ),
          ),
        ),
      ],
    );
  }

  static String _length(BuildContext context, int seconds) => seconds == 0
      ? context.l10n.settingsCrossfadeOff
      : context.l10n.settingsCrossfadeSeconds(seconds);
}

/// The device list itself: a dropdown once outputs are known, and an honest
/// line of text before that (or when the backend reported none).
class _OutputPicker extends ConsumerWidget {
  const _OutputPicker({required this.state, required this.isBusy});

  final AudioOutputSettingsState state;
  final bool isBusy;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ThemeData theme = Theme.of(context);
    final Color muted = theme.colorScheme.onSurfaceVariant;

    // Only what the chosen sound system can play to.
    final AudioBackend backend =
        ref.watch(audioBackendControllerProvider).valueOrNull ??
            AudioBackend.auto;
    final List<AudioOutputDevice> devices = <AudioOutputDevice>[
      for (final AudioOutputDevice device in state.devices)
        if (audioBackendReaches(backend: backend, device: device.id)) device,
    ];

    if (devices.isEmpty) {
      return Text(
        state.hasEnumerated
            ? context.l10n.settingsAudioNone
            : context.l10n.settingsAudioLooking,
        style: theme.textTheme.bodySmall?.copyWith(color: muted),
      );
    }

    // Guard the dropdown's contract: its value has to be one of its items, and
    // a device can disappear between a refresh and this rebuild.
    final bool selectedIsListed = devices.any(
      (AudioOutputDevice device) => device.id == state.selected.id,
    );
    final String value = selectedIsListed
        ? state.selected.id
        : AudioOutputDevice.systemDefaultId;

    return InputDecorator(
      decoration: InputDecoration(
        labelText: context.l10n.settingsAudioDevice,
        border: const OutlineInputBorder(),
        isDense: true,
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<String>(
          isExpanded: true,
          value: value,
          onChanged: isBusy
              ? null
              : (String? id) {
                  if (id == null) return;
                  final AudioOutputDevice device = devices.firstWhere(
                    (AudioOutputDevice candidate) => candidate.id == id,
                    orElse: () => AudioOutputDevice.systemDefault,
                  );
                  ref
                      .read(audioOutputControllerProvider.notifier)
                      .select(device);
                },
          items: <DropdownMenuItem<String>>[
            for (final AudioOutputDevice device in devices)
              DropdownMenuItem<String>(
                value: device.id,
                child: Text(
                  audioOutputLabel(context.l10n, device),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// What the listener reads for [device]. Android names the outputs of the
/// phone itself after the phone, so those are named here by what they are.
String audioOutputLabel(AppLocalizations l10n, AudioOutputDevice device) {
  if (!device.id.startsWith('android/')) return device.label;
  final List<String> id = device.id.split('/');
  final String? name = id.length > 2 ? device.label : null;
  final String kind = switch (id[1]) {
    'speaker' => l10n.settingsAudioOutputSpeaker,
    'wired' => l10n.settingsAudioOutputWired,
    'line' => l10n.settingsAudioOutputLine,
    'usb' => 'USB',
    'bluetooth' => 'Bluetooth',
    'hdmi' => 'HDMI',
    'dock' => l10n.settingsAudioOutputDock,
    'hearing-aid' => l10n.settingsAudioOutputHearingAid,
    _ => device.label,
  };
  return name == null ? kind : '$name ($kind)';
}

class _Note extends StatelessWidget {
  const _Note({
    required this.icon,
    required this.text,
    required this.color,
    this.action,
  });

  final IconData icon;
  final String text;
  final Color color;

  /// An optional way out of the state the note describes - the retry a failed
  /// recovery needs, so "playback may be silent" is never a dead end.
  final ({String label, VoidCallback? onPressed})? action;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ({String label, VoidCallback? onPressed})? action = this.action;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Icon(icon, size: 16, color: color),
        const SizedBox(width: AppSpacing.sm),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                text,
                style: theme.textTheme.bodySmall?.copyWith(color: color),
              ),
              if (action != null)
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton(
                    onPressed: action.onPressed,
                    child: Text(action.label),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}
