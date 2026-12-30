import '../../native/api/audio_cd.dart';
import '../../native/linthra_bridge.dart';
import '../../platform/host_platform.dart';
import 'cdrom_toc_source.dart';

/// Gives an address on this device where a track of an audio CD plays from.
///
/// Throws a [CdromTocException] when it doesn't: [CdromTocFailure.discChanged]
/// when the disc in [deviceNode] isn't the one called [discId].
abstract interface class AudioCdTrackOpener {
  Future<Uri> openTrack({
    required String deviceNode,
    required String discId,
    required int number,
  });
}

/// The drive itself, which the Rust core asks and reads
/// (native/linthra_core/src/optical/).
///
/// The device node never leaves this machine, and neither does the address a
/// track plays from.
class RustAudioCd implements CdromTocSource, AudioCdTrackOpener {
  RustAudioCd({HostPlatform? host}) : _host = host;

  final HostPlatform? _host;

  /// Made with the first track, and kept: the addresses it gave work only as
  /// long as it lives.
  AudioCdPlayer? _player;

  @override
  bool get isSupported => (_host ?? HostPlatform.current) == HostPlatform.linux;

  @override
  Future<RawCdToc> readToc(String deviceNode) async {
    await _ready();
    final AudioCdContents contents =
        await readAudioCd(device: deviceNode).firstWhere(
      (_) => true,
      orElse: () => throw const CdromTocException(CdromTocFailure.unreadable),
    );
    final AudioCdProblem? problem = contents.problem;
    if (problem != null) throw CdromTocException(_failureFor(problem));
    return RawCdToc(
      firstTrack: contents.firstTrack,
      lastTrack: contents.lastTrack,
      leadOutLba: contents.leadOutLba,
      cdText: contents.cdText,
      tracks: <RawCdTocTrack>[
        for (final AudioCdEntry entry in contents.tracks)
          RawCdTocTrack(
            number: entry.number,
            startLba: entry.startLba,
            control: entry.control,
          ),
      ],
    );
  }

  @override
  Future<Uri> openTrack({
    required String deviceNode,
    required String discId,
    required int number,
  }) async {
    await _ready();
    final AudioCdStream stream = await (_player ??= AudioCdPlayer())
        .open(device: deviceNode, discId: discId, number: number)
        .firstWhere(
          (_) => true,
          orElse: () =>
              throw const CdromTocException(CdromTocFailure.unreadable),
        );
    final String? url = stream.url;
    if (url != null) return Uri.parse(url);
    throw CdromTocException(
      _failureFor(stream.problem ?? AudioCdProblem.internal),
    );
  }

  Future<void> _ready() async {
    if (!isSupported) {
      throw const CdromTocException(CdromTocFailure.unsupported);
    }
    await LinthraBridgeLoader.ensureReady();
  }

  static CdromTocFailure _failureFor(AudioCdProblem problem) =>
      switch (problem) {
        AudioCdProblem.noDisc => CdromTocFailure.noDisc,
        AudioCdProblem.discChanged ||
        AudioCdProblem.otherDisc =>
          CdromTocFailure.discChanged,
        AudioCdProblem.unreadable ||
        AudioCdProblem.internal =>
          CdromTocFailure.unreadable,
        AudioCdProblem.driveUnavailable => CdromTocFailure.driveUnavailable,
        AudioCdProblem.permissionDenied => CdromTocFailure.permissionDenied,
        AudioCdProblem.unsupported => CdromTocFailure.unsupported,
      };
}
