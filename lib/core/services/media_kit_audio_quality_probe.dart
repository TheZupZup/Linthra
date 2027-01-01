import 'dart:async';

import 'package:just_audio_media_kit/just_audio_media_kit.dart';
import 'package:media_kit/media_kit.dart';

import '../models/audio_stream_quality.dart';
import 'audio_quality_probe.dart';

/// What libmpv hands to the sound system, as it writes it.
typedef MpvOutputFormat = ({String rate, String format});

/// The Linux [AudioQualityProbe]: reads what libmpv reports about the stream
/// it is decoding.
///
/// It only reads state media_kit already keeps. media_kit observes libmpv's
/// `track-list` and `audio-params` for every player it creates and mirrors them
/// into [Player.state], so reading the stream's side is a field access in Dart.
/// Only the output's side is asked of libmpv, every [pollInterval] while
/// someone listens. Nothing of it is on the playback path. The live player is
/// reached the same way the output device service reaches it, through the
/// vendored plugin's `JustAudioMediaKit.livePlayers` registry.
///
/// What it reports, and where each value comes from:
///
///  * codec: the audio track's `codec` from `track-list`, the stream as
///    demuxed (a server-side transcode reads as the transcode);
///  * sample rate: `audio-params/samplerate`, what the decoder outputs, or the
///    track's `demux-samplerate` before the decoder has said;
///  * bitrate: the track's `demux-bitrate`, the container's average. libmpv's
///    packet-level `audio-bitrate` is left out: libmpv itself calls it a guess;
///  * bit depth: only from an uncompressed PCM codec id, which states it. The
///    decoder's sample format does not (FLAC above 16 bits decodes to `s32`
///    whatever the file's depth), so a FLAC's depth stays unknown;
///  * output rate and bit depth: `audio-out-params`, what libmpv hands to the
///    sound system. PipeWire, PulseAudio or ALSA's own plugins may convert it
///    once more on the way to the card, which libmpv can't see.
class MediaKitAudioQualityProbe implements AudioQualityProbe {
  MediaKitAudioQualityProbe({
    Future<MpvOutputFormat?> Function() readOutput = _askLibmpv,
    this.pollInterval = const Duration(seconds: 2),
  }) : _readOutput = readOutput;

  final Future<MpvOutputFormat?> Function() _readOutput;
  final Duration pollInterval;

  MpvOutputFormat? _output;

  @override
  bool get isAvailable => true;

  @override
  AudioStreamQuality? current() {
    try {
      final List<Player> live = JustAudioMediaKit.livePlayers.values.toList();
      // Linthra plays through one player. Two means the engine is between
      // players, and there is no telling which one is the song.
      if (live.length != 1) return null;
      return fromPlayerState(live.single.state, output: _output);
    } catch (_) {
      return null;
    }
  }

  @override
  Stream<void> changes() {
    final Map<String, List<StreamSubscription<Object?>>> attached =
        <String, List<StreamSubscription<Object?>>>{};
    StreamSubscription<void>? registry;
    Timer? polls;
    // An answer that comes once this listener is gone is about the song before.
    bool over = false;
    late StreamController<void> controller;

    Future<void> askOutput() async {
      MpvOutputFormat? output;
      try {
        output = await _readOutput();
      } catch (_) {
        // Nothing to say about the output.
      }
      if (over || output == _output) return;
      _output = output;
      controller.add(null);
    }

    void notify(Object? _) {
      if (!controller.isClosed) controller.add(null);
    }

    // Same bookkeeping as the output device watch: attach to players as the
    // engine creates them, let go as it releases them.
    void sync() {
      final Map<String, Player> live = JustAudioMediaKit.livePlayers;
      for (final MapEntry<String, Player> entry in live.entries) {
        if (attached.containsKey(entry.key)) continue;
        final PlayerStream stream = entry.value.stream;
        attached[entry.key] = <StreamSubscription<Object?>>[
          stream.tracks.listen(notify, onError: (Object _) {}),
          stream.track.listen(notify, onError: (Object _) {}),
          stream.audioParams.listen(notify, onError: (Object _) {}),
        ];
      }
      for (final String id in attached.keys.toList()) {
        if (live.containsKey(id)) continue;
        for (final StreamSubscription<Object?> s in attached.remove(id)!) {
          unawaited(s.cancel());
        }
      }
      notify(null);
    }

    controller = StreamController<void>(
      onListen: () {
        registry = JustAudioMediaKit.livePlayersChanged.stream
            .listen((void _) => sync());
        sync();
        unawaited(askOutput());
        polls = Timer.periodic(pollInterval, (_) => unawaited(askOutput()));
      },
      onCancel: () async {
        over = true;
        polls?.cancel();
        _output = null;
        await registry?.cancel();
        registry = null;
        for (final List<StreamSubscription<Object?>> subscriptions
            in attached.values.toList()) {
          for (final StreamSubscription<Object?> s in subscriptions) {
            await s.cancel();
          }
        }
        attached.clear();
      },
    );
    return controller.stream;
  }

  static Future<MpvOutputFormat?> _askLibmpv() async {
    final Iterable<Player> live = JustAudioMediaKit.livePlayers.values;
    final PlatformPlayer? platform =
        live.length == 1 ? live.single.platform : null;
    if (platform is! NativePlayer) return null;
    // media_kit lets go of a player under this lock.
    return NativePlayer.lock.synchronized(() async {
      if (platform.disposed) return null;
      return (
        rate: await platform.getProperty('audio-out-params/samplerate'),
        format: await platform.getProperty('audio-out-params/format'),
      );
    });
  }

  /// The report for one media_kit player [state], or `null` when it does not
  /// name exactly one audio track to describe.
  static AudioStreamQuality? fromPlayerState(
    PlayerState state, {
    MpvOutputFormat? output,
  }) {
    final AudioTrack? track = _playingTrack(state);
    if (track == null) return null;
    final String? codec = _codecId(track.codec);
    final AudioStreamQuality quality = AudioStreamQuality(
      codec: codec,
      sampleRateHz: _positive(state.audioParams.sampleRate) ??
          _positive(track.samplerate),
      bitDepth: _pcmBitDepth(codec),
      bitrateKbps: _kbps(track.bitrate),
      outputSampleRateHz: _positive(int.tryParse(output?.rate ?? '')),
      outputBitDepth: _sampleBits(output?.format),
      outputIsFloat: _isFloat(output?.format),
    );
    return quality.isEmpty ? null : quality;
  }

  /// The audio track being played: the selected one when media_kit knows the
  /// selection, otherwise the only one there is. A file with several audio
  /// tracks and no known selection names none.
  static AudioTrack? _playingTrack(PlayerState state) {
    final List<AudioTrack> tracks =
        state.tracks.audio.where(_isRealTrack).toList();
    final AudioTrack selected = state.track.audio;
    if (_isRealTrack(selected)) {
      for (final AudioTrack track in tracks) {
        if (track.id == selected.id) return track;
      }
      return null;
    }
    return tracks.length == 1 ? tracks.single : null;
  }

  /// media_kit lists `auto` and `no` as pseudo-tracks, and an external audio
  /// file as a `uri` track; none of them is the stream in the file.
  static bool _isRealTrack(AudioTrack track) =>
      !track.uri && track.id != 'auto' && track.id != 'no';

  static final RegExp _codecPattern = RegExp(r'^[a-z0-9_]{1,32}$');

  static String? _codecId(String? raw) {
    final String? id = raw?.trim().toLowerCase();
    if (id == null || !_codecPattern.hasMatch(id)) return null;
    return id;
  }

  /// Integer (`pcm_s24le`, `pcm_u8`) and floating-point (`pcm_f32le`) PCM,
  /// whose ids state the sample width.
  static final RegExp _pcmWidth = RegExp(r'^pcm_[suf](8|16|24|32|64)(le|be)?$');

  static int? _pcmBitDepth(String? codec) {
    if (codec == null) return null;
    final RegExpMatch? match = _pcmWidth.firstMatch(codec);
    return match == null ? null : int.parse(match.group(1)!);
  }

  /// libmpv's sample formats, `p` at the end for one plane per channel.
  static int? _sampleBits(String? format) =>
      switch (format?.replaceFirst(RegExp(r'p$'), '')) {
        'u8' => 8,
        's16' => 16,
        's32' || 'float' => 32,
        's64' || 'double' => 64,
        _ => null,
      };

  static bool _isFloat(String? format) =>
      format != null &&
      (format.startsWith('float') || format.startsWith('double'));

  static int? _positive(int? value) =>
      (value != null && value > 0) ? value : null;

  static int? _kbps(int? bitsPerSecond) {
    if (bitsPerSecond == null || bitsPerSecond <= 0) return null;
    final int kbps = (bitsPerSecond / 1000).round();
    return kbps > 0 ? kbps : null;
  }
}
