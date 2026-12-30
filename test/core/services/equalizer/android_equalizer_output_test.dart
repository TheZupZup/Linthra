import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linthra/core/models/equalizer_settings.dart';
import 'package:linthra/core/services/equalizer/android_equalizer_output.dart';

void main() {
  final TestWidgetsFlutterBinding binding =
      TestWidgetsFlutterBinding.ensureInitialized();
  const MethodChannel channel =
      MethodChannel(AndroidEqualizerOutput.channelName);

  /// Everything that reached the device, in order, the volume included.
  late List<String> log;
  late StreamController<int?> sessions;
  late AndroidEqualizerOutput output;
  late StreamSubscription<void> restarts;
  late Object? Function(MethodCall call) device;

  Object? works(MethodCall call) => switch (call.method) {
        'isSupported' => true,
        'open' => <String, Object>{
            'centersMilliHz': <int>[60000, 230000, 910000, 3600000, 14000000],
            'minLevel': -1500,
            'maxLevel': 1500,
          },
        'setLevels' => true,
        _ => null,
      };

  setUp(() {
    log = <String>[];
    device = works;
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel,
        (MethodCall call) async {
      final Object? arguments = call.arguments;
      log.add(arguments is Map
          ? '${call.method} ${arguments.values.single}'
          : call.method);
      return device(call);
    });
    sessions = StreamController<int?>(sync: true);
    output = AndroidEqualizerOutput(
      sessionIds: sessions.stream,
      setHeadroom: (double volume) =>
          log.add('volume ${volume.toStringAsFixed(2)}'),
    );
    restarts = output.restarted.listen((_) {});
  });

  tearDown(() async {
    await restarts.cancel();
    await sessions.close();
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
  });

  EqualizerTuning custom(double gain) =>
      EqualizerSettings.fromStored('1;on;custom;$gain,0,0,0,-2').tuning!;

  test('levels are in hundredths of a dB, on the session that plays', () async {
    sessions.add(7);
    expect(await output.apply(custom(6)), isTrue);
    expect(log, <String>[
      'volume 0.50',
      'open 7',
      'setLevels [600, 0, 0, 0, -200]',
    ]);
  });

  test('the volume goes down before a boost and up after it', () async {
    sessions.add(7);
    await output.apply(custom(6));
    log.clear();
    await output.apply(custom(12));
    await output.apply(custom(-6));
    await output.apply(null);
    expect(log, <String>[
      'volume 0.25',
      'setLevels [1200, 0, 0, 0, -200]',
      'setLevels [-600, 0, 0, 0, -200]',
      'volume 1.00',
      'release',
    ]);
  });

  test('without a session nothing is turned down', () async {
    expect(await output.apply(custom(6)), isTrue);
    expect(log, isEmpty);
  });

  test('a new session gets the effect, no session lets go of it', () async {
    sessions.add(7);
    await output.apply(custom(-6));
    sessions.add(8);
    await output.apply(custom(-6));
    sessions.add(null);
    await output.apply(custom(-6));
    expect(log.where((String l) => !l.startsWith('setLevels')),
        <String>['open 7', 'open 8', 'release']);
  });

  test('a device that refuses plays on at its own volume', () async {
    device = (MethodCall call) => call.method == 'open'
        ? throw PlatformException(code: 'equalizer')
        : works(call);
    sessions.add(7);
    expect(await output.apply(custom(6)), isFalse);
    expect(log, <String>['volume 0.50', 'open 7', 'volume 1.00']);
  });

  test('an effect that went away is made again, once', () async {
    sessions.add(7);
    await output.apply(custom(-6));
    log.clear();
    int refusals = 1;
    device = (MethodCall call) =>
        call.method == 'setLevels' ? refusals-- <= 0 : works(call);
    expect(await output.apply(custom(-3)), isTrue);
    expect(log.where((String l) => l.startsWith('open')), hasLength(1));

    log.clear();
    device =
        (MethodCall call) => call.method == 'setLevels' ? false : works(call);
    expect(await output.apply(custom(-3)), isFalse);
    expect(log.last, 'release');
    expect(log.where((String l) => l.startsWith('setLevels')), hasLength(2));
  });

  test('a device that names no bands is refused', () async {
    device = (MethodCall call) => call.method == 'open'
        ? <String, Object>{
            'centersMilliHz': <int>[],
            'minLevel': 0,
            'maxLevel': 0,
          }
        : works(call);
    sessions.add(7);
    expect(await output.apply(custom(6)), isFalse);
    expect(log.last, 'volume 1.00');
  });

  test('a build without the channel has no equalizer', () async {
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
    expect(await output.isSupported(), isFalse);
    sessions.add(7);
    expect(await output.apply(custom(6)), isFalse);
  });
}
