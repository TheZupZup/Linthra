import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/models/streaming_quality.dart';
import '../../../data/repositories/playback_preferences_provider.dart';
import '../../onboarding/onboarding_controller.dart';

/// Owns the "Streaming quality" choice.
///
/// A new install starts on [StreamingQuality.automatic]. One that was there
/// before the choice was has always played what the server sends, so it stays
/// on [StreamingQuality.original] until the listener says otherwise. Which of
/// the two this is can only be told before onboarding is over, so it is saved
/// the first time it is read.
class StreamingQualityController extends AsyncNotifier<StreamingQuality> {
  @override
  Future<StreamingQuality> build() async {
    final StreamingQuality? stored =
        await ref.read(playbackPreferencesProvider).streamingQuality();
    if (stored != null) return stored;
    final bool existing = await ref.read(onboardingBootstrapProvider.future);
    final StreamingQuality first =
        existing ? StreamingQuality.original : StreamingQuality.automatic;
    await ref.read(playbackPreferencesProvider).setStreamingQuality(first);
    return first;
  }

  Future<void> choose(StreamingQuality quality) async {
    await ref.read(playbackPreferencesProvider).setStreamingQuality(quality);
    state = AsyncData<StreamingQuality>(quality);
  }
}

final streamingQualityControllerProvider =
    AsyncNotifierProvider<StreamingQualityController, StreamingQuality>(
  StreamingQualityController.new,
);
