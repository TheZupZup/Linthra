import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linthra/core/models/audio_output_device.dart';
import 'package:linthra/core/services/android_audio_output_device_service.dart';
import 'package:linthra/core/services/audio_decoder_service.dart';

const MethodChannel _channel =
    MethodChannel(AndroidAudioOutputDeviceService.channelName);

void main() {
  final TestDefaultBinaryMessenger messenger =
      TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;

  const AudioOutputDevice dac =
      AudioOutputDevice(id: 'android/usb/FiiO K3', label: 'FiiO K3');

  late List<Map<String, Object?>> plugged;
  late List<Object?> asked;
  late AndroidAudioOutputDeviceService service;

  Map<String, Object?> speaker() =>
      <String, Object?>{'id': 2, 'type': 2, 'name': 'Pixel 7'};
  Map<String, Object?> fiio(int number) => <String, Object?>{
        'id': number,
        'type': 11,
        'name': 'USB-Audio - FiiO K3',
      };

  /// Android saying that something was plugged in or out.
  Future<void> changed() => messenger.handlePlatformMessage(
        _channel.name,
        _channel.codec.encodeMethodCall(const MethodCall('devicesChanged')),
        (_) {},
      );

  setUp(() {
    plugged = <Map<String, Object?>>[speaker(), fiio(30)];
    asked = <Object?>[];
    service = AndroidAudioOutputDeviceService();
    messenger.setMockMethodCallHandler(_channel, (MethodCall call) async {
      switch (call.method) {
        case 'devices':
          return plugged;
        case 'select':
          final Object? number =
              (call.arguments as Map<Object?, Object?>)['id'];
          asked.add(number);
          return number == null ||
              plugged.any((Map<String, Object?> d) => d['id'] == number);
        case 'setDecoders':
          asked.add((call.arguments as Map<Object?, Object?>)['order']);
      }
      return null;
    });
  });

  tearDown(() => messenger.setMockMethodCallHandler(_channel, null));

  test('the outputs are listed after the system default', () async {
    expect(
      (await service.devices()).map((AudioOutputDevice d) => d.id),
      <String>['auto', 'android/speaker', 'android/usb/FiiO K3'],
    );
    expect(AudioOutputDevice.isPersistableId(dac.id), isTrue);
  });

  test('one is asked for by its number, and the default asks for none',
      () async {
    expect(await service.select(dac), isTrue);
    expect(await service.select(AudioOutputDevice.systemDefault), isTrue);
    expect(asked, <Object?>[30, null]);
  });

  test('one unplugged since it was listed is refused', () async {
    plugged = <Map<String, Object?>>[speaker()];
    expect(await service.select(dac), isFalse);
    expect(asked, isEmpty);
  });

  test('plugging and unplugging is told', () async {
    final List<int> lengths = <int>[];
    final sub = service.deviceChanges
        .listen((List<AudioOutputDevice> now) => lengths.add(now.length));
    plugged = <Map<String, Object?>>[speaker()];
    await changed();
    plugged = <Map<String, Object?>>[speaker(), fiio(31)];
    await changed();
    await pumpEventQueue();
    expect(lengths, <int>[2, 3]);
    await sub.cancel();
  });

  test('one that came back under another number is asked for again', () async {
    final sub = service.deviceChanges.listen((_) {});
    await service.select(dac);
    plugged = <Map<String, Object?>>[speaker(), fiio(47)];
    await changed();
    await changed();
    await pumpEventQueue();
    expect(asked, <Object?>[30, 47]);

    await service.select(AudioOutputDevice.systemDefault);
    plugged = <Map<String, Object?>>[speaker(), fiio(52)];
    await changed();
    await pumpEventQueue();
    expect(asked, <Object?>[30, 47, null], reason: 'no longer wanted');
    await sub.cancel();
  });

  test('a player without it is left alone', () async {
    messenger.setMockMethodCallHandler(_channel, null);
    expect(await service.devices(), isEmpty);
    expect(await service.select(dac), isFalse);
    expect(
      await const AndroidAudioDecoderService()
          .use(AudioDecoderOrder.softwareFirst),
      isFalse,
    );
  });

  test('the decoders are told by their place, as the player reads them',
      () async {
    for (final AudioDecoderOrder order in AudioDecoderOrder.values) {
      expect(await const AndroidAudioDecoderService().use(order), isTrue);
    }
    expect(asked, <Object?>[0, 1, 2]);
  });
}
