import 'dart:async';

import 'package:flutter/services.dart';

import '../models/audio_output_device.dart';
import '../native/api/android_outputs.dart';
import 'audio_output_device_service.dart';

/// Android's outputs, and the one the player asks for.
///
/// What is asked for is a preference to Android: it moves the music back to
/// its own choice by itself when the output goes away. The system default asks
/// for nothing, and leaves it all to Android, as before.
class AndroidAudioOutputDeviceService implements AudioOutputDeviceService {
  AndroidAudioOutputDeviceService({
    MethodChannel channel = const MethodChannel(channelName),
  }) : _channel = channel;

  /// In the vendored just_audio, see third_party/just_audio/PATCHES.md.
  static const String channelName = 'com.ryanheise.just_audio.linthra_output';

  final MethodChannel _channel;

  /// The output asked for, and Android's number for it then.
  AndroidOutput? _asked;

  @override
  bool get isSupported => true;

  @override
  Future<List<AudioOutputDevice>> devices() async {
    final List<AndroidOutput> outputs = await _list();
    if (outputs.isEmpty) return const <AudioOutputDevice>[];
    return audioOutputDevicesFromBackend(<({String id, String description})>[
      for (final AndroidOutput output in outputs)
        (id: output.id, description: output.name),
    ]);
  }

  @override
  Future<bool> select(AudioOutputDevice device) async {
    if (device.isSystemDefault) {
      _asked = null;
      return _ask(null);
    }
    for (final AndroidOutput output in await _list()) {
      if (output.id != device.id) continue;
      if (!await _ask(output.number)) return false;
      _asked = output;
      return true;
    }
    return false;
  }

  @override
  late final Stream<List<AudioOutputDevice>> deviceChanges = _watch();

  Stream<List<AudioOutputDevice>> _watch() {
    late final StreamController<List<AudioOutputDevice>> changes;
    changes = StreamController<List<AudioOutputDevice>>.broadcast(
      onListen: () {
        _channel.setMethodCallHandler((MethodCall call) async {
          if (call.method != 'devicesChanged') return;
          await _askAgain();
          final List<AudioOutputDevice> now = await devices();
          if (!changes.isClosed) changes.add(now);
        });
        unawaited(_invoke<void>('watch'));
      },
      onCancel: () => _channel.setMethodCallHandler(null),
    );
    return changes.stream;
  }

  /// An output unplugged and back before anyone looked has a new number, and
  /// Android still holds the old one.
  Future<void> _askAgain() async {
    final AndroidOutput? asked = _asked;
    if (asked == null) return;
    for (final AndroidOutput output in await _list()) {
      if (output.id != asked.id || output.number == asked.number) continue;
      if (_asked == asked && await _ask(output.number)) _asked = output;
      return;
    }
  }

  Future<bool> _ask(int? number) async =>
      await _invoke<bool>('select', <String, Object?>{'id': number}) ?? false;

  Future<List<AndroidOutput>> _list() async {
    final List<Object?> listed =
        await _invoke<List<Object?>>('devices') ?? const <Object?>[];
    return androidOutputs(
      listed: <AndroidListedOutput>[
        for (final Object? entry in listed)
          if (entry
              case {
                'id': final int number,
                'type': final int type,
                'name': final String name,
              })
            AndroidListedOutput(
              number: number,
              deviceType: type,
              product: name,
            ),
      ],
    );
  }

  Future<T?> _invoke<T>(String method, [Object? arguments]) async {
    try {
      return await _channel.invokeMethod<T>(method, arguments);
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }
}
