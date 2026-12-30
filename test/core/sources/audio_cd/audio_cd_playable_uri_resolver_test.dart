import 'package:flutter_test/flutter_test.dart';
import 'package:linthra/core/models/audio_cd.dart';
import 'package:linthra/core/models/playback_failure.dart';
import 'package:linthra/core/models/playback_source.dart';
import 'package:linthra/core/models/track.dart';
import 'package:linthra/core/services/optical/cdrom_toc_source.dart';
import 'package:linthra/core/services/playable_uri_resolver.dart';
import 'package:linthra/core/sources/audio_cd/audio_cd_playable_uri_resolver.dart';
import 'package:linthra/core/sources/audio_cd/audio_cd_track_mapper.dart';
import 'package:linthra/core/sources/music_provider.dart';

import '../../../support/fake_optical_drives.dart';

List<Track> _tracksOf(AudioCdDisc disc) => AudioCdTrackMapper.tracksOf(
      disc,
      untitledDisc: 'Audio CD',
      untitledTrack: (int number) => 'Track $number',
    );

Matcher _fails(PlaybackFailureReason reason) => throwsA(
      isA<PlaybackResolutionException>()
          .having((e) => e.reason, 'reason', reason)
          .having(
            (e) => e.kind,
            'kind',
            PlaybackResolutionErrorKind.localFileMissing,
          ),
    );

void main() {
  late FakeOpticalDrives drives;
  late AudioCdPlayableUriResolver resolver;

  setUp(() {
    drives = FakeOpticalDrives();
    resolver = AudioCdPlayableUriResolver(() => drives, () => drives);
  });

  test('a disc becomes tracks named by its CD-Text, or by their number', () {
    final List<Track> named = _tracksOf(
      audioCd('one', title: 'Homework', artist: 'Daft Punk', titles: ['Daft']),
    );
    expect(
      named.map((Track t) => t.uri),
      <String>['cdda:one/1', 'cdda:one/2', 'cdda:one/3'],
    );
    expect(named.map((Track t) => t.title), ['Daft', 'Track 2', 'Track 3']);
    expect(named.first.albumName, 'Homework');
    expect(named.first.artistName, 'Daft Punk');
    expect(named.first.duration, const Duration(seconds: 200));

    final Track unnamed = _tracksOf(audioCd('two')).first;
    expect(unnamed.albumName, 'Audio CD');
    expect(unnamed.artistName, isNull);
  });

  test('a disc without an id has no tracks to play', () {
    final AudioCdDisc disc = AudioCdDisc(
      driveId: '/dev/sr0',
      tracks: audioCd('x').tracks,
    );
    expect(_tracksOf(disc), isEmpty);
  });

  test('only a disc and a track number are taken for a CD track', () {
    expect(
      AudioCdTrackMapper.parse('cdda:a.b_c-/12'),
      (discId: 'a.b_c-', number: 12),
    );
    for (final String uri in <String>[
      'cdda:',
      'cdda:/1',
      'cdda:one',
      'cdda:one/',
      'cdda:one/0',
      'cdda:one/100',
      'cdda:one/x',
      '/music/cdda:one/1',
    ]) {
      expect(AudioCdTrackMapper.parse(uri), isNull, reason: uri);
    }
  });

  test('its tracks belong to no library', () {
    final MusicProvider provider = MusicProviders.forTrackUri('cdda:one/1');
    expect(provider, same(MusicProviders.audioCd));
    expect(provider.capabilities.canFavoriteTracks, isFalse);
    expect(provider.capabilities.canCast, isFalse);
    expect(provider.capabilities.canCache, isFalse);
  });

  test('a track plays from whichever drive has its disc', () async {
    drives
      ..insert(audioCd('other'))
      ..insert(audioCd('one', drive: '/dev/sr1'));
    final Track track = _tracksOf(audioCd('one'))[1];
    expect(resolver.handles(track), isTrue);
    final ResolvedPlayable playable = await resolver.resolve(track);
    expect(playable.source, PlaybackSource.audioCd);
    expect(playable.uri.path, '/2/track.wav');
    expect(drives.opened, <String>['/dev/sr0 one/2', '/dev/sr1 one/2']);
  });

  test('without its disc a track says so, and plays once it is back', () async {
    final Track track = _tracksOf(audioCd('one')).first;
    await expectLater(
      resolver.resolve(track),
      _fails(PlaybackFailureReason.discMissing),
    );
    drives.insert(audioCd('other'));
    await expectLater(
      resolver.resolve(track),
      _fails(PlaybackFailureReason.discMissing),
    );
    drives.insert(audioCd('one'));
    await resolver.resolve(track);
  });

  test('a disc the drive has trouble with is not called missing', () async {
    final Track track = _tracksOf(audioCd('one')).first;
    drives
      ..insert(audioCd('one'))
      ..insert(audioCd('other', drive: '/dev/sr1'));
    for (final (CdromTocFailure failure, PlaybackFailureReason reason) in [
      (CdromTocFailure.unreadable, PlaybackFailureReason.discUnreadable),
      (CdromTocFailure.permissionDenied, PlaybackFailureReason.discUnreadable),
      (CdromTocFailure.driveUnavailable, PlaybackFailureReason.discMissing),
    ]) {
      drives.trouble['/dev/sr0'] = failure;
      await expectLater(resolver.resolve(track), _fails(reason));
    }
  });

  test('a track of nothing readable is a missing disc', () async {
    drives.insert(audioCd('one'));
    await expectLater(
      resolver.resolve(const Track(id: 'x', title: 'x', uri: 'cdda:one')),
      _fails(PlaybackFailureReason.discMissing),
    );
    expect(drives.opened, isEmpty);
  });
}
