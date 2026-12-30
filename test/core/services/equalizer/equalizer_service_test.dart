import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:linthra/core/models/equalizer_settings.dart';
import 'package:linthra/core/services/equalizer/equalizer_output.dart';
import 'package:linthra/core/services/equalizer/equalizer_service.dart';

class _Output implements EqualizerOutput {
  _Output({this.supported = true});

  final bool supported;
  final StreamController<void> restarts = StreamController<void>.broadcast();
  final List<EqualizerTuning?> asked = <EqualizerTuning?>[];

  /// What the next requests answer. True once empty.
  final List<Future<bool> Function()> answers = <Future<bool> Function()>[];

  @override
  Future<bool> isSupported() async => supported;

  @override
  Stream<void> get restarted => restarts.stream;

  @override
  Future<bool> apply(EqualizerTuning? tuning) {
    asked.add(tuning);
    return answers.isEmpty ? Future<bool>.value(true) : answers.removeAt(0)();
  }
}

EqualizerTuning _tuning(double gain) =>
    EqualizerSettings.fromStored('1;on;custom;$gain,0,0,0,0').tuning!;

void main() {
  test('leaves a player alone that was never asked for an equalizer', () async {
    final _Output output = _Output();
    final EqualizerService service = EqualizerService(output);
    addTearDown(service.dispose);
    service.setTuning(null);
    output.restarts.add(null);
    await pumpEventQueue();
    expect(output.asked, isEmpty);
    expect(service.status.value, EqualizerStatus.ready);
  });

  test('only the newest of the settings that came meanwhile is asked for',
      () async {
    final _Output output = _Output();
    final EqualizerService service = EqualizerService(output);
    addTearDown(service.dispose);
    final Completer<bool> first = Completer<bool>();
    output.answers.add(() => first.future);
    final EqualizerTuning last = _tuning(4);
    service
      ..setTuning(_tuning(1))
      ..setTuning(_tuning(2))
      ..setTuning(null)
      ..setTuning(last);
    await pumpEventQueue();
    expect(output.asked, hasLength(1));
    first.complete(true);
    await pumpEventQueue();
    expect(output.asked, hasLength(2));
    expect(output.asked.last, same(last));
  });

  test('a player that starts over is asked again', () async {
    final _Output output = _Output();
    final EqualizerService service = EqualizerService(output);
    addTearDown(service.dispose);
    final EqualizerTuning tuning = _tuning(3);
    service.setTuning(tuning);
    await pumpEventQueue();
    output.restarts.add(null);
    await pumpEventQueue();
    expect(output.asked, <EqualizerTuning?>[tuning, tuning]);
  });

  test('a refusal and an error show, and the next success clears them',
      () async {
    final _Output output = _Output()
      ..answers.add(() async => false)
      ..answers.add(() async => throw StateError('gone'));
    final EqualizerService service = EqualizerService(output);
    addTearDown(service.dispose);
    for (final EqualizerStatus status in <EqualizerStatus>[
      EqualizerStatus.refused,
      EqualizerStatus.refused,
      EqualizerStatus.ready,
    ]) {
      service.setTuning(_tuning(3));
      await pumpEventQueue();
      expect(service.status.value, status);
    }
  });

  test('a device without one says so', () async {
    final EqualizerService service =
        EqualizerService(_Output(supported: false));
    addTearDown(service.dispose);
    expect(service.status.value, EqualizerStatus.checking);
    service.setTuning(_tuning(3));
    await pumpEventQueue();
    expect(service.status.value, EqualizerStatus.unsupported);
  });

  test('an answer after the app closed is nothing', () async {
    final _Output output = _Output();
    final EqualizerService service = EqualizerService(output);
    final Completer<bool> late = Completer<bool>();
    output.answers.add(() => late.future);
    service
      ..setTuning(_tuning(3))
      ..setTuning(_tuning(4));
    await service.dispose();
    late.complete(false);
    await pumpEventQueue();
    expect(output.asked, hasLength(1));
  });
}
