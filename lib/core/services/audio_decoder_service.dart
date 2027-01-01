import 'package:flutter/services.dart';

import 'android_audio_output_device_service.dart';

/// Which of the decoders a phone has for a format are tried first. The others
/// still follow, so a song that plays at all plays with any of these.
enum AudioDecoderOrder { automatic, hardwareFirst, softwareFirst }

/// Tells the player which decoders to try first, where there is a choice.
abstract interface class AudioDecoderService {
  /// From the next song on. False when the player didn't take it.
  Future<bool> use(AudioDecoderOrder order);
}

/// ExoPlayer's, on Android (see third_party/just_audio/PATCHES.md).
class AndroidAudioDecoderService implements AudioDecoderService {
  const AndroidAudioDecoderService();

  static const MethodChannel _channel =
      MethodChannel(AndroidAudioOutputDeviceService.channelName);

  @override
  Future<bool> use(AudioDecoderOrder order) async {
    try {
      await _channel.invokeMethod<void>(
        'setDecoders',
        <String, Object?>{'order': order.index},
      );
      return true;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }
}
