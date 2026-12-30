import 'package:flutter_test/flutter_test.dart';
import 'package:linthra/core/platform/host_platform.dart';
import 'package:linthra/core/services/optical/cdrom_toc_source.dart';
import 'package:linthra/core/services/optical/rust_audio_cd.dart';

Matcher _fails(CdromTocFailure failure) => throwsA(
      isA<CdromTocException>().having((e) => e.failure, 'failure', failure),
    );

// Reading and playing a disc is tested in the Rust core, on drives that only
// exist there. This is the way to it and back.
void main() {
  test('a drive that is not there answers so', () async {
    final RustAudioCd cd = RustAudioCd(host: HostPlatform.linux);
    expect(cd.isSupported, isTrue);
    await expectLater(
      cd.readToc('/dev/sr987'),
      _fails(CdromTocFailure.driveUnavailable),
    );
    await expectLater(
      cd.openTrack(deviceNode: '/dev/sr987', discId: 'x', number: 1),
      _fails(CdromTocFailure.driveUnavailable),
    );
  });

  test('nothing but a CD drive is ever opened', () async {
    final RustAudioCd cd = RustAudioCd(host: HostPlatform.linux);
    for (final String node in <String>['/dev/sda', '/etc/hostname', '']) {
      await expectLater(
        cd.readToc(node),
        _fails(CdromTocFailure.driveUnavailable),
        reason: node,
      );
    }
  });

  test('no other platform asks at all', () async {
    for (final HostPlatform host in HostPlatform.values) {
      if (host == HostPlatform.linux) continue;
      final RustAudioCd cd = RustAudioCd(host: host);
      expect(cd.isSupported, isFalse);
      await expectLater(
        cd.readToc('/dev/sr0'),
        _fails(CdromTocFailure.unsupported),
      );
      await expectLater(
        cd.openTrack(deviceNode: '/dev/sr0', discId: 'x', number: 1),
        _fails(CdromTocFailure.unsupported),
      );
    }
  });
}
