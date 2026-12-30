// Linux native audio lifecycle smoke.
//
// Drives Linthra's real Linux playback controller (the same
// media_kit/libmpv stack the shipped app uses) through a full transport
// lifecycle against a generated local fixture:
//
//   initialize -> load -> play -> pause -> seek -> stop -> dispose
//   CUE segment playback -> relative seek -> automatic and manual transitions
//   the equalizer turned on, changed and off while a song plays
//   one song fading into the next, in a player each
//
// It runs in two places, from the same source (#446):
//
//   * the native Linux workflow, against the host's libmpv, and
//   * an installed Flatpak, against the libmpv built by the manifest
//     (scripts/flatpak_audio_smoke.sh).
//
// The Flatpak run is the one that catches packaging mistakes, and it only
// catches them if the library under test really is the packaged one. Set
// LINTHRA_AUDIO_SMOKE_REQUIRE_LIBMPV_PREFIX and this smoke reads back the
// libmpv the process actually mapped and fails when it came from anywhere
// else, so a host install can never stand in for a broken package.
//
// Nothing here touches the network or any credential: the fixture is a few
// dozen kilobytes of PCM generated at startup into a private temp directory,
// so there is no fixture binary to license, host, or keep in sync.

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:just_audio_media_kit/just_audio_media_kit.dart';
import 'package:linthra/core/models/equalizer_settings.dart';
import 'package:linthra/core/models/playback_source.dart';
import 'package:linthra/core/models/playback_state.dart';
import 'package:linthra/core/models/track.dart';
import 'package:linthra/core/native/linthra_bridge.dart';
import 'package:linthra/core/services/equalizer/linux_equalizer_output.dart';
import 'package:linthra/core/services/linux_playback_controller.dart';
import 'package:linthra/core/sources/local/cue_track_uri.dart';

/// How long the generated fixture plays for.
///
/// Long enough that a seek lands well inside it and playback can be observed
/// advancing both before and after that seek, short enough that three cycles
/// stay a smoke test. At 8 kHz mono 16-bit this is 80 KB of PCM.
const Duration _fixtureDuration = Duration(seconds: 5);

/// Where the seek step aims. Comfortably inside [_fixtureDuration] so the
/// track cannot complete while the assertion is still polling.
const Duration _seekTarget = Duration(seconds: 2);

/// Position reporting is coalesced onto a ~4 Hz flush by the controller
/// (`_positionFlushInterval`), and libmpv only reports whole audio frames, so
/// every position assertion below is a band, never an equality.
const Duration _positionTolerance = Duration(milliseconds: 600);

/// The most a paused position may drift over [_pauseObservation] before the
/// pause is considered not to have taken. One coalesced flush of a tick
/// sampled just before the pause is legitimate; a second one is playback.
const Duration _pauseDriftAllowance = Duration(milliseconds: 300);

/// How long a paused position is watched to prove it is actually held.
const Duration _pauseObservation = Duration(milliseconds: 1000);

/// Bound on every wait for the engine to reach a state.
const Duration _stepTimeout = Duration(seconds: 15);

const Duration _pollInterval = Duration(milliseconds: 50);

/// How long one phase (a lifecycle cycle, the CUE segments, the unplayable
/// file) may run. Each takes a few seconds; the limit is for a libmpv call
/// that never answers, which would otherwise hold the run, and a CI job,
/// until something outside kills it with nothing in the log to say where.
const Duration _phaseLimit = Duration(seconds: 60);

Future<void> main() async {
  final _SmokeConfig config = _SmokeConfig.fromEnvironment();

  // No CI runner has an audio device, so the default output is libmpv's own
  // `null` AO: it discards the samples but still paces them against the system
  // clock, which is what the position, pause and seek assertions below need.
  // ALSA's null PCM is not a substitute, since it accepts data as fast as the
  // decoder produces it, so a five-second fixture finishes in milliseconds and
  // there is no playback left to observe.
  //
  // Decode, timing, seeking and the transport are all real; the final hop to
  // hardware is not exercised, and stays a manual check
  // (docs/distribution/flatpak/audio-smoke.md). Set LINTHRA_AUDIO_SMOKE_AO=pulse to hear it.
  //
  // This is merged into Linthra's production libmpv properties rather than
  // replacing them (see resolveLinuxMpvProperties), so the smoke exercises the
  // same libmpv configuration users run, with only the output swapped.
  JustAudioMediaKit.mpvProperties = <String, String>{'ao': config.audioOutput};

  WidgetsFlutterBinding.ensureInitialized();
  // The player decides in the Rust core, which main() starts in the app.
  await LinthraBridgeLoader.ensureReady();

  final Directory directory =
      await Directory.systemTemp.createTemp('linthra_linux_audio_smoke_');
  final _Sanitizer sanitizer = _Sanitizer(fixtureDirectory: directory.path);
  final File audioFile = File('${directory.path}/fixture.wav');
  await audioFile.writeAsBytes(_fixtureWav(_fixtureDuration), flush: true);
  int result = 0;
  final _Watchdog watchdog = _Watchdog(_phaseLimit);

  stdout.writeln(
    'Linux native audio lifecycle smoke: '
    '${config.cycles} cycle(s), ao=${config.audioOutput}.',
  );

  try {
    for (int cycle = 1; cycle <= config.cycles; cycle++) {
      watchdog.phase('cycle $cycle/${config.cycles}');
      await _exerciseLifecycle(config, audioFile.path);
    }
    watchdog.phase('CUE segments');
    await _exerciseCueSegments(audioFile.path);
    watchdog.phase('equalizer');
    await _exerciseEqualizer(audioFile.path);
    watchdog.phase('crossfade');
    await _exerciseCrossfade(audioFile.path);
    watchdog.phase('a file libmpv cannot play');
    await _exerciseUnplayableFile(directory.path);
    stdout.writeln('PASS: Linux native audio lifecycle smoke passed.');
  } catch (error, stackTrace) {
    // Sanitized on the way out: a failure here is pasted into issues and CI
    // logs, and the raw text carries the host's home directory, login name and
    // XDG runtime path through libmpv's own error strings.
    stderr.writeln('FAIL: Linux native audio lifecycle smoke failed.');
    stderr.writeln(sanitizer.clean(error.toString()));
    stderr.writeln(sanitizer.clean(stackTrace.toString()));
    result = 1;
  } finally {
    watchdog.stop();
    if (directory.existsSync()) {
      await directory.delete(recursive: true);
    }
  }
  exit(result);
}

/// Exercises the real just_audio/media_kit/libmpv clip and queue path.
Future<void> _exerciseCueSegments(String path) async {
  Track segment(String id, int number, Duration start, Duration end) => Track(
        id: id,
        title: id,
        uri: CueTrackUri.forTrack(
          audioPath: path,
          cuePath: '$path.cue',
          trackNumber: number,
        ),
        cueStart: start,
        cueEnd: end,
        duration: end - start,
      );
  final first = segment(
    'cue-first',
    1,
    const Duration(milliseconds: 500),
    const Duration(milliseconds: 2500),
  );
  final second = segment(
    'cue-second',
    2,
    const Duration(milliseconds: 2500),
    const Duration(milliseconds: 4500),
  );
  final controller = LinuxPlaybackController();
  try {
    await controller.playTracks(<Track>[first, second]).timeout(_stepTimeout);
    await _waitFor(
      controller,
      (state) =>
          state.currentTrack?.id == first.id &&
          state.status == PlaybackStatus.playing &&
          state.position > Duration.zero &&
          (state.duration - const Duration(seconds: 2)).abs() <
              _positionTolerance,
      'cue: first segment did not play with its clipped duration',
    );
    await controller.pause();
    await controller.seek(const Duration(milliseconds: 1300));
    await _waitFor(
      controller,
      (state) =>
          (state.position - const Duration(milliseconds: 1300)).abs() <
          const Duration(milliseconds: 400),
      'cue: seek did not land at the segment-relative position',
    );
    final Stopwatch transition = Stopwatch()..start();
    await controller.play();
    await _waitFor(
      controller,
      (state) =>
          state.currentTrack?.id == second.id &&
          state.status == PlaybackStatus.playing &&
          state.position > Duration.zero,
      'cue: playback did not advance to the second segment at the boundary',
    );
    if (transition.elapsed > const Duration(seconds: 3)) {
      throw StateError('cue: first segment played beyond its end boundary.');
    }
    if (controller.state.position >= const Duration(seconds: 2)) {
      throw StateError('cue: second segment did not start at its beginning.');
    }
    await controller.skipToPrevious().timeout(_stepTimeout);
    await _waitFor(
      controller,
      (state) =>
          state.currentTrack?.id == first.id &&
          state.status == PlaybackStatus.playing &&
          state.position < const Duration(seconds: 1),
      'cue: previous did not restart the first segment',
    );
    await controller.skipToNext().timeout(_stepTimeout);
    await _waitFor(
      controller,
      (state) =>
          state.currentTrack?.id == second.id &&
          state.status == PlaybackStatus.playing &&
          state.position < const Duration(seconds: 1),
      'cue: next did not start the second segment',
    );
    await controller.seek(const Duration(milliseconds: 1500));
    final Stopwatch finish = Stopwatch()..start();
    await _waitFor(
      controller,
      (state) => state.status == PlaybackStatus.completed,
      'cue: final segment did not complete at its end boundary',
    );
    if (finish.elapsed > const Duration(seconds: 3)) {
      throw StateError('cue: final segment played beyond its end boundary.');
    }
    // libmpv can report its buffer once more just after the end, which must
    // not bring the segment back to playing (#1151).
    await Future<void>.delayed(const Duration(milliseconds: 500));
    if (controller.state.status != PlaybackStatus.completed) {
      throw StateError(
        'cue: final segment went back to ${controller.state.status} '
        'after its end.',
      );
    }
  } finally {
    await controller.dispose();
  }
}

/// Plays through the equalizer, which asks libmpv for ffmpeg's filters by
/// name: this fails on a libmpv or an ffmpeg built without them.
Future<void> _exerciseEqualizer(String path) async {
  const LinuxEqualizerOutput equalizer = LinuxEqualizerOutput();
  EqualizerTuning? tuning(EqualizerPreset preset) =>
      EqualizerSettings.fromStored(null)
          .copyWith(enabled: true, preset: preset)
          .tuning;
  final controller = LinuxPlaybackController();
  Future<void> stillPlaying(String step) async {
    final Duration from = controller.state.position;
    await _waitFor(
      controller,
      (state) =>
          state.status == PlaybackStatus.playing && state.position > from,
      'equalizer: playback stopped once it was $step',
    );
  }

  try {
    await controller.playTrack(
      Track(id: 'equalizer', title: 'equalizer', uri: path),
    );
    await stillPlaying('loaded');
    for (final EqualizerPreset preset in <EqualizerPreset>[
      EqualizerPreset.bassBoost,
      EqualizerPreset.vocal,
    ]) {
      if (!await equalizer.apply(tuning(preset))) {
        throw StateError('equalizer: libmpv refused the filters.');
      }
      await stillPlaying('set to ${preset.name}');
    }
    await equalizer.apply(null);
    await stillPlaying('turned off');
  } finally {
    await equalizer.apply(null);
    await controller.dispose();
  }
}

/// Fades one song into the next, which takes two players at once, and checks
/// that only the new song's is left afterwards.
Future<void> _exerciseCrossfade(String path) async {
  Track song(String id) =>
      Track(id: id, title: id, uri: path, duration: _fixtureDuration);
  final controller = LinuxPlaybackController()..setCrossfade(1);
  try {
    await controller.playTracks(<Track>[song('fades-out'), song('fades-in')]);
    await _waitFor(
      controller,
      (state) =>
          state.currentTrack?.id == 'fades-in' &&
          state.status == PlaybackStatus.playing,
      'crossfade: the next song did not start',
    );
    if (JustAudioMediaKit.livePlayers.length != 2) {
      throw StateError('crossfade: the song before stopped at once.');
    }
    await _waitFor(
      controller,
      (state) => state.position > const Duration(seconds: 2),
      'crossfade: the next song did not play on',
    );
    if (JustAudioMediaKit.livePlayers.length != 1) {
      throw StateError('crossfade: the song before was never let go.');
    }
    await _waitFor(
      controller,
      (state) => state.status == PlaybackStatus.completed,
      'crossfade: the last song did not end',
    );
  } finally {
    await controller.dispose();
  }
}

/// One full pass: initialize, load, play, pause, seek, stop, dispose.
///
/// Each step asserts before moving on, so a failure names the transition that
/// broke rather than reporting that the whole lifecycle "did not work".
Future<void> _exerciseLifecycle(_SmokeConfig config, String path) async {
  // initialize: constructing the controller is what registers media_kit and
  // brings libmpv into the process. It does not throw when that fails (#404:
  // a broken runtime is reported to the listener with a Retry rather than
  // taking the app down), so the proof that libmpv really loaded is
  // _checkLoadedLibmpv below, after the first load.
  final LinuxPlaybackController controller = LinuxPlaybackController();
  try {
    // load: playTrack resolves the URI and starts the engine on it.
    await controller.playTrack(
      Track(id: 'smoke', title: 'Linthra audio smoke fixture', uri: path),
    );

    // The mapping only exists once the backend has really been brought up, so
    // this is checked after the first load rather than at construction.
    _checkLoadedLibmpv(config);

    _failOnError(controller, 'load');
    if (controller.state.source != PlaybackSource.localFile) {
      throw StateError(
        'load: the native backend did not load the local WAV '
        '(source=${controller.state.source}).',
      );
    }
    await _waitFor(
      controller,
      (PlaybackState state) => state.duration > Duration.zero,
      'load: libmpv never reported a duration for the fixture',
    );
    final Duration duration = controller.state.duration;
    if ((duration - _fixtureDuration).abs() >
        const Duration(milliseconds: 500)) {
      throw StateError(
        'load: libmpv reported ${_ms(duration)} for a '
        '${_ms(_fixtureDuration)} fixture, so it decoded something other than '
        'the file that was written.',
      );
    }

    // play, and prove the clock is really running, not just that a status
    // flipped.
    await controller.play();
    await _waitFor(
      controller,
      (PlaybackState state) => state.status == PlaybackStatus.playing,
      'play: the engine never reached the playing state',
    );
    await _waitFor(
      controller,
      (PlaybackState state) => state.position > Duration.zero,
      'play: the position never advanced past zero',
    );

    // pause: the position must stop moving, not merely report paused.
    await controller.pause();
    await _waitFor(
      controller,
      (PlaybackState state) => state.status == PlaybackStatus.paused,
      'pause: the engine never reported paused',
    );
    // Let one already-sampled position tick flush before taking the baseline.
    await Future<void>.delayed(const Duration(milliseconds: 400));
    final Duration pausedAt = controller.state.position;
    await Future<void>.delayed(_pauseObservation);
    final Duration afterPause = controller.state.position;
    if ((afterPause - pausedAt).abs() > _pauseDriftAllowance) {
      throw StateError(
        'pause: the position moved from ${_ms(pausedAt)} to '
        '${_ms(afterPause)} while paused.',
      );
    }

    // seek, while paused, which is the harder case: the position only moves
    // if the seek itself reports back.
    await controller.seek(_seekTarget);
    await _waitFor(
      controller,
      (PlaybackState state) =>
          (state.position - _seekTarget).abs() <= _positionTolerance,
      'seek: the position never landed within ${_ms(_positionTolerance)} of '
      '${_ms(_seekTarget)}',
    );
    _failOnError(controller, 'seek');

    // Playing on from the seek point proves the engine seeked the decoder and
    // not just its reported position.
    //
    // Measured from where the seek actually landed, not from the target. The
    // band above accepts a position slightly past ${_ms(_seekTarget)}, so
    // comparing against the target again would already be true before the
    // engine resumed, and would pass even if play() left it paused.
    final Duration landedAt = controller.state.position;
    await controller.play();
    await _waitFor(
      controller,
      (PlaybackState state) =>
          state.status == PlaybackStatus.playing && state.position > landedAt,
      'seek: playback did not resume past ${_ms(landedAt)}, where the seek '
      'landed',
    );

    // stop: a definitive stop clears the loaded source.
    await controller.stop();
    if (controller.state.source != null) {
      throw StateError(
        'stop: the loaded source survived stop '
        '(source=${controller.state.source}).',
      );
    }
    if (controller.state.status != PlaybackStatus.idle) {
      throw StateError(
        'stop: the engine settled on ${controller.state.status} rather than '
        'idle.',
      );
    }
  } finally {
    // dispose, always, so a failed cycle cannot leave libmpv holding the
    // audio device for the cycles after it.
    await controller.dispose();
  }
}

/// A file libmpv can't play has to end in an error the listener can act on,
/// promptly, rather than in a load that never finishes.
///
/// libmpv reports a file it can't open or recognize only as an error log and
/// an idle core. Before the vendored adapter turned that into a load failure,
/// `setUrl` never returned, so the player sat on "Loading" for good: no error,
/// no Retry, no automatic recovery. The fixture is a fixed run of bytes that
/// no demuxer claims.
Future<void> _exerciseUnplayableFile(String directory) async {
  final File unplayable = File('$directory/unplayable.mp3');
  final math.Random bytes = math.Random(690);
  await unplayable.writeAsBytes(
    List<int>.generate(16384, (_) => bytes.nextInt(256)),
    flush: true,
  );
  final LinuxPlaybackController controller = LinuxPlaybackController();
  try {
    // Not awaited: on an engine that never finishes the open, this would
    // never return, and the smoke has to say so rather than hang.
    unawaited(controller.playTrack(
      Track(id: 'smoke-unplayable', title: 'Unplayable', uri: unplayable.path),
    ));
    final DateTime deadline = DateTime.now().add(_stepTimeout);
    while (controller.state.status != PlaybackStatus.error) {
      if (DateTime.now().isAfter(deadline)) {
        throw StateError(
          'unplayable: a file libmpv cannot play was still '
          '${controller.state.status} after ${_ms(_stepTimeout)}; it has to '
          'fail with a reason, not stay loading.',
        );
      }
      await Future<void>.delayed(_pollInterval);
    }
    if (controller.state.failure == null) {
      throw StateError(
        'unplayable: the error state carries no failure, so the listener '
        'gets no reason and no recovery actions.',
      );
    }
    stdout.writeln(
      'unplayable: failed as ${controller.state.failure!.kind.name}.',
    );
  } finally {
    await controller.dispose();
  }
}

/// Fails when the controller is sitting in an error state, quoting the
/// engine's own message so the reason is in the output.
void _failOnError(LinuxPlaybackController controller, String step) {
  if (controller.state.status != PlaybackStatus.error) return;
  throw StateError(
    '$step: the native backend reported an error: '
    '${controller.state.errorMessage ?? 'no message'}',
  );
}

/// Polls [controller] until [predicate] holds, or fails with [describe].
Future<void> _waitFor(
  LinuxPlaybackController controller,
  bool Function(PlaybackState state) predicate,
  String describe,
) async {
  final DateTime deadline = DateTime.now().add(_stepTimeout);
  while (!predicate(controller.state)) {
    // An engine that has failed will never satisfy the predicate; report the
    // real reason instead of timing out on it.
    if (controller.state.status == PlaybackStatus.error) {
      throw StateError(
        '$describe, and the backend errored first: '
        '${controller.state.errorMessage ?? 'no message'}',
      );
    }
    if (DateTime.now().isAfter(deadline)) {
      throw StateError(
        '$describe (after ${_ms(_stepTimeout)}; '
        'status=${controller.state.status}, '
        'position=${_ms(controller.state.position)}, '
        'duration=${_ms(controller.state.duration)}).',
      );
    }
    await Future<void>.delayed(_pollInterval);
  }
}

/// Reads back the libmpv this process actually mapped and, when the caller
/// declared where it must come from, holds it to that.
///
/// This is the check that makes the Flatpak run meaningful. Inside the sandbox
/// there is no host `/usr/lib` to fall back to, but that is a property of the
/// sandbox rather than something this test proves, and outside it, a host
/// libmpv is exactly what would let a package that ships no libmpv at all look
/// healthy. Reading `/proc/self/maps` names the file the loader really opened.
void _checkLoadedLibmpv(_SmokeConfig config) {
  final List<String> mapped = _mappedLibmpvPaths();
  if (mapped.isEmpty) {
    throw StateError(
      'initialize: no libmpv is mapped into this process, so the media_kit '
      'backend never loaded.',
    );
  }
  stdout.writeln('libmpv in use: ${mapped.join(', ')}');

  final String? required = config.requiredLibmpvPrefix;
  if (required == null) return;

  final List<String> foreign = mapped
      .where((String path) => !path.startsWith(required))
      .toList(growable: false);
  if (foreign.isNotEmpty) {
    throw StateError(
      'initialize: libmpv was loaded from ${foreign.join(', ')}, outside the '
      'required $required. A libmpv from elsewhere can hide a package that '
      'ships a broken or missing one.',
    );
  }
}

/// Distinct on-disk paths of every mapped libmpv, from `/proc/self/maps`.
List<String> _mappedLibmpvPaths() {
  final File maps = File('/proc/self/maps');
  if (!maps.existsSync()) {
    throw StateError(
      'initialize: /proc/self/maps is unavailable, so the loaded libmpv '
      'cannot be identified.',
    );
  }
  final Set<String> paths = <String>{};
  for (final String line in maps.readAsLinesSync()) {
    // Mapping lines end with the backing file's path, when they have one:
    //   7f...-7f... r-xp 00000000 fd:00 1234  /app/lib/libmpv.so.2.5.0
    final int start = line.indexOf('/');
    if (start < 0) continue;
    final String path = line.substring(start);
    if (path.contains('/libmpv.so')) paths.add(path);
  }
  return paths.toList(growable: false)..sort();
}

/// Fails the smoke when a phase outlives [limit], naming the phase.
///
/// A future that never completes cannot be caught by the try/catch in [main],
/// so this exits from a timer instead. The temp fixture is left behind in
/// that case: the process is stuck inside libmpv, and getting out with a
/// clear failure matters more than the cleanup.
class _Watchdog {
  _Watchdog(this.limit);

  final Duration limit;
  Timer? _timer;

  /// Starts [name], replacing the previous phase's deadline.
  void phase(String name) {
    stdout.writeln('--- $name ---');
    _timer?.cancel();
    _timer = Timer(limit, () {
      stderr.writeln(
        'FAIL: Linux native audio lifecycle smoke stuck in "$name" for '
        '${limit.inSeconds}s.',
      );
      exit(1);
    });
  }

  void stop() => _timer?.cancel();
}

/// Runtime knobs, all optional so the default invocation stays the one the
/// native Linux workflow already used.
class _SmokeConfig {
  const _SmokeConfig({
    required this.audioOutput,
    required this.cycles,
    required this.requiredLibmpvPrefix,
  });

  factory _SmokeConfig.fromEnvironment() {
    final Map<String, String> env = Platform.environment;
    final String? prefix = env['LINTHRA_AUDIO_SMOKE_REQUIRE_LIBMPV_PREFIX'];
    return _SmokeConfig(
      audioOutput: _nonEmpty(env['LINTHRA_AUDIO_SMOKE_AO']) ?? 'null',
      cycles: int.tryParse(env['LINTHRA_AUDIO_SMOKE_CYCLES'] ?? '') ?? 3,
      requiredLibmpvPrefix: _nonEmpty(prefix),
    );
  }

  final String audioOutput;
  final int cycles;

  /// Directory prefix the loaded libmpv must sit under, or null to accept
  /// whichever one the host resolved.
  final String? requiredLibmpvPrefix;

  static String? _nonEmpty(String? value) =>
      (value == null || value.isEmpty) ? null : value;
}

/// Rewrites host-identifying strings out of failure output.
///
/// libmpv quotes the file it failed on, Dart quotes the temp directory, and
/// both carry the login name on a developer machine. None of it helps anyone
/// read the failure, and all of it ends up pasted into issues.
class _Sanitizer {
  _Sanitizer({required String fixtureDirectory})
      : _replacements = <RegExp, String>{
          RegExp(RegExp.escape(fixtureDirectory)): '<fixture-dir>',
          // Home first: a login name is usually only visible as part of it.
          if (_home != null) RegExp(RegExp.escape(_home!)): '<home>',
          RegExp(r'''/home/[^/\s"']+'''): '/home/<user>',
          RegExp(r'/run/user/\d+'): '/run/user/<uid>',
          if (_user != null)
            RegExp(r'\b' + RegExp.escape(_user!) + r'\b'): '<user>',
        };

  static final String? _home = _nonEmptyEnv('HOME');
  static final String? _user = _nonEmptyEnv('USER') ?? _nonEmptyEnv('LOGNAME');

  final Map<RegExp, String> _replacements;

  String clean(String text) {
    String cleaned = text;
    _replacements.forEach((RegExp pattern, String replacement) {
      cleaned = cleaned.replaceAll(pattern, replacement);
    });
    return cleaned;
  }

  static String? _nonEmptyEnv(String name) {
    final String? value = Platform.environment[name];
    return (value == null || value.isEmpty) ? null : value;
  }
}

String _ms(Duration duration) => '${duration.inMilliseconds}ms';

/// A tiny mono 16-bit PCM WAV of [duration].
///
/// Generated rather than committed: there is no licence to track, nothing to
/// keep in sync with the test that reads it, and a reviewer can see exactly
/// what the decoder is being handed. It is a quiet tone rather than pure
/// silence so the decoder produces real sample values, and quiet enough that
/// a run against a real device on a developer machine is not startling.
Uint8List _fixtureWav(Duration duration) {
  const int sampleRate = 8000;
  const int channelCount = 1;
  const int bytesPerSample = 2;
  const int headerSize = 44;
  const double toneHz = 440;
  const double amplitude = 0.05;

  final int frameCount = (sampleRate * duration.inMilliseconds) ~/ 1000;
  final int dataSize = frameCount * channelCount * bytesPerSample;
  final ByteData bytes = ByteData(headerSize + dataSize);

  void writeAscii(int offset, String value) {
    for (int index = 0; index < value.length; index++) {
      bytes.setUint8(offset + index, value.codeUnitAt(index));
    }
  }

  writeAscii(0, 'RIFF');
  bytes.setUint32(4, 36 + dataSize, Endian.little);
  writeAscii(8, 'WAVE');
  writeAscii(12, 'fmt ');
  bytes.setUint32(16, 16, Endian.little);
  bytes.setUint16(20, 1, Endian.little); // PCM
  bytes.setUint16(22, channelCount, Endian.little);
  bytes.setUint32(24, sampleRate, Endian.little);
  bytes.setUint32(
    28,
    sampleRate * channelCount * bytesPerSample,
    Endian.little,
  );
  bytes.setUint16(32, channelCount * bytesPerSample, Endian.little);
  bytes.setUint16(34, bytesPerSample * 8, Endian.little);
  writeAscii(36, 'data');
  bytes.setUint32(40, dataSize, Endian.little);

  for (int frame = 0; frame < frameCount; frame++) {
    final double sample =
        amplitude * math.sin(2 * math.pi * toneHz * frame / sampleRate);
    bytes.setInt16(
      headerSize + frame * bytesPerSample,
      (sample * 32767).round(),
      Endian.little,
    );
  }

  return bytes.buffer.asUint8List();
}
