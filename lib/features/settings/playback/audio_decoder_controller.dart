import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/services/audio_decoder_service.dart';
import '../../../data/repositories/audio_decoder_service_provider.dart';
import '../../../data/repositories/playback_preferences_provider.dart';

/// Owns which decoders are tried first on Android. Building it puts the saved
/// choice back.
class AudioDecoderController extends AsyncNotifier<AudioDecoderOrder> {
  @override
  Future<AudioDecoderOrder> build() async {
    final AudioDecoderService? service = ref.read(audioDecoderServiceProvider);
    if (service == null) return AudioDecoderOrder.automatic;
    final AudioDecoderOrder saved = AudioDecoderOrder.values.asNameMap()[
            await ref.read(playbackPreferencesProvider).audioDecoders()] ??
        AudioDecoderOrder.automatic;
    if (saved == AudioDecoderOrder.automatic) return saved;
    return await service.use(saved) ? saved : AudioDecoderOrder.automatic;
  }

  Future<void> choose(AudioDecoderOrder order) async {
    final AudioDecoderService? service = ref.read(audioDecoderServiceProvider);
    if (service == null) return;
    await future;
    if (!await service.use(order)) return;
    state = AsyncData<AudioDecoderOrder>(order);
    await ref.read(playbackPreferencesProvider).setAudioDecoders(order.name);
  }
}

final audioDecoderControllerProvider =
    AsyncNotifierProvider<AudioDecoderController, AudioDecoderOrder>(
  AudioDecoderController.new,
);
