import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/dimens.dart';
import '../../../core/models/audio_output_device.dart';
import '../../../core/models/equalizer_settings.dart';
import '../../../core/native/api/audio_backend.dart';
import '../../../core/services/audio_backend_service.dart';
import '../../../core/services/audio_decoder_service.dart';
import '../../../data/repositories/audio_backend_service_provider.dart';
import '../../../data/repositories/audio_decoder_service_provider.dart';
import '../../../l10n/app_localizations.dart';
import '../../../l10n/l10n_context.dart';
import '../../../shared/widgets/settings_card_title.dart';
import 'audio_backend_controller.dart';
import 'audio_decoder_controller.dart';
import 'audio_output_controller.dart';
import 'crossfade_controller.dart';
import 'equalizer_controller.dart';
import 'normalize_volume_controller.dart';

/// The "Advanced audio" card: what hardly anyone needs until something is
/// wrong with the sound, and the way back from it.
class AdvancedAudioSection extends ConsumerWidget {
  const AdvancedAudioSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            SettingsCardTitle(
              icon: Icons.tune,
              title: context.l10n.settingsAudioAdvanced,
            ),
            if (ref.watch(audioBackendServiceProvider)
                case final AudioBackendService service) ...<Widget>[
              const SizedBox(height: AppSpacing.md),
              _BackendPicker(offered: service.offered),
            ],
            if (ref.watch(audioDecoderServiceProvider) != null) ...<Widget>[
              const SizedBox(height: AppSpacing.md),
              const _DecoderPicker(),
            ],
            const SizedBox(height: AppSpacing.sm),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton.icon(
                icon: const Icon(Icons.restart_alt),
                label: Text(context.l10n.settingsAudioReset),
                onPressed: () => _askToReset(context, ref),
              ),
            ),
          ],
        ),
      ),
    );
  }

  static Future<void> _askToReset(BuildContext context, WidgetRef ref) async {
    final bool? yes = await showDialog<bool>(
      context: context,
      builder: (BuildContext context) => AlertDialog(
        title: Text(context.l10n.settingsAudioResetTitle),
        content: Text(context.l10n.settingsAudioResetBody),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(context.l10n.commonCancel),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(context.l10n.settingsAudioResetConfirm),
          ),
        ],
      ),
    );
    if (yes != true || !context.mounted) return;
    await resetAudioSettings(ref);
  }
}

/// Puts every choice about how music sounds back to how it came.
Future<void> resetAudioSettings(WidgetRef ref) async {
  final CrossfadeController crossfade =
      ref.read(crossfadeControllerProvider.notifier);
  final AudioOutputController output =
      ref.read(audioOutputControllerProvider.notifier);
  final AudioBackendController backend =
      ref.read(audioBackendControllerProvider.notifier);
  final AudioDecoderController decoders =
      ref.read(audioDecoderControllerProvider.notifier);
  await ref.read(normalizeVolumeControllerProvider.notifier).setEnabled(false);
  await ref
      .read(equalizerControllerProvider.notifier)
      .put(EqualizerSettings.fromStored(null));
  crossfade.choose(0);
  await crossfade.save();
  await output.select(AudioOutputDevice.systemDefault);
  await backend.choose(AudioBackend.auto);
  await decoders.choose(AudioDecoderOrder.automatic);
}

class _DecoderPicker extends ConsumerWidget {
  const _DecoderPicker();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ThemeData theme = Theme.of(context);
    final AppLocalizations l10n = context.l10n;
    final AsyncValue<AudioDecoderOrder> chosen =
        ref.watch(audioDecoderControllerProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        InputDecorator(
          decoration: InputDecoration(
            labelText: l10n.settingsAudioDecoders,
            border: const OutlineInputBorder(),
            isDense: true,
          ),
          child: DropdownButtonHideUnderline(
            child: DropdownButton<AudioDecoderOrder>(
              isExpanded: true,
              value: chosen.valueOrNull ?? AudioDecoderOrder.automatic,
              onChanged: chosen.isLoading
                  ? null
                  : (AudioDecoderOrder? picked) {
                      if (picked == null) return;
                      ref
                          .read(audioDecoderControllerProvider.notifier)
                          .choose(picked);
                    },
              items: <DropdownMenuItem<AudioDecoderOrder>>[
                for (final AudioDecoderOrder order in AudioDecoderOrder.values)
                  DropdownMenuItem<AudioDecoderOrder>(
                    value: order,
                    child: Text(
                      switch (order) {
                        AudioDecoderOrder.automatic =>
                          l10n.settingsAudioBackendAuto,
                        AudioDecoderOrder.hardwareFirst =>
                          l10n.settingsAudioDecodersHardware,
                        AudioDecoderOrder.softwareFirst =>
                          l10n.settingsAudioDecodersSoftware,
                      },
                    ),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: AppSpacing.sm),
        Text(
          l10n.settingsAudioDecodersHint,
          style: theme.textTheme.bodySmall
              ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
        ),
      ],
    );
  }
}

class _BackendPicker extends ConsumerWidget {
  const _BackendPicker({required this.offered});

  final List<AudioBackend> offered;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ThemeData theme = Theme.of(context);
    final AppLocalizations l10n = context.l10n;
    final AsyncValue<AudioBackend> chosen =
        ref.watch(audioBackendControllerProvider);
    final AudioBackend backend = chosen.valueOrNull ?? AudioBackend.auto;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        InputDecorator(
          decoration: InputDecoration(
            labelText: l10n.settingsAudioBackend,
            border: const OutlineInputBorder(),
            isDense: true,
          ),
          child: DropdownButtonHideUnderline(
            child: DropdownButton<AudioBackend>(
              isExpanded: true,
              value: offered.contains(backend) ? backend : AudioBackend.auto,
              onChanged: chosen.isLoading
                  ? null
                  : (AudioBackend? picked) {
                      if (picked == null) return;
                      ref
                          .read(audioBackendControllerProvider.notifier)
                          .choose(picked);
                    },
              items: <DropdownMenuItem<AudioBackend>>[
                for (final AudioBackend option in offered)
                  DropdownMenuItem<AudioBackend>(
                    value: option,
                    child: Text(_label(l10n, option)),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: AppSpacing.sm),
        Text(
          l10n.settingsAudioBackendHint,
          style: theme.textTheme.bodySmall
              ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
        ),
        _BackendInUse(chosen: backend),
      ],
    );
  }
}

/// What the player really goes through, looked at again while it is shown:
/// libmpv changes over by itself when one stops working.
class _BackendInUse extends ConsumerStatefulWidget {
  const _BackendInUse({required this.chosen});

  final AudioBackend chosen;

  @override
  ConsumerState<_BackendInUse> createState() => _BackendInUseState();
}

class _BackendInUseState extends ConsumerState<_BackendInUse> {
  late final Timer _looks;
  String? _inUse;

  @override
  void initState() {
    super.initState();
    _looks = Timer.periodic(const Duration(seconds: 2), (_) => _look());
    unawaited(_look());
  }

  @override
  void dispose() {
    _looks.cancel();
    super.dispose();
  }

  Future<void> _look() async {
    final String? inUse = await ref.read(audioBackendServiceProvider)?.inUse();
    if (mounted && inUse != _inUse) setState(() => _inUse = inUse);
  }

  @override
  Widget build(BuildContext context) {
    final String? inUse = _inUse;
    if (inUse == null) return const SizedBox.shrink();
    final ThemeData theme = Theme.of(context);
    final AppLocalizations l10n = context.l10n;
    final bool fellBack =
        audioBackendFellBack(backend: widget.chosen, inUse: inUse);
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.sm),
      child: Text(
        fellBack
            ? l10n.settingsAudioBackendFellBack(
                _label(l10n, widget.chosen),
                _driverLabel(inUse),
              )
            : l10n.settingsAudioBackendInUse(_driverLabel(inUse)),
        style: theme.textTheme.bodySmall?.copyWith(
          color: fellBack
              ? theme.colorScheme.error
              : theme.colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }
}

String _label(AppLocalizations l10n, AudioBackend backend) => switch (backend) {
      AudioBackend.auto => l10n.settingsAudioBackendAuto,
      AudioBackend.pipeWire => 'PipeWire',
      AudioBackend.pulseAudio => 'PulseAudio',
      AudioBackend.alsa => 'ALSA',
    };

/// libmpv may play through one that isn't offered, such as JACK.
String _driverLabel(String driver) =>
    switch (audioBackendFromName(name: driver)) {
      AudioBackend.auto => driver.toUpperCase(),
      AudioBackend.pipeWire => 'PipeWire',
      AudioBackend.pulseAudio => 'PulseAudio',
      AudioBackend.alsa => 'ALSA',
    };
