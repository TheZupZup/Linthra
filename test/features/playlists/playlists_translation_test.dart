// Playlists, favorites and the smart mixes follow the chosen language.
import 'package:flutter_test/flutter_test.dart';
import 'package:linthra/core/models/playlist.dart';
import 'package:linthra/core/models/track.dart';
import 'package:linthra/core/native/api/smart_mixes.dart';
import 'package:linthra/features/playlists/playlist_add.dart';
import 'package:linthra/features/smart_mixes/smart_mix_labels.dart';
import 'package:linthra/l10n/app_localizations_en.dart';
import 'package:linthra/l10n/app_localizations_fr.dart';

void main() {
  final AppLocalizationsEn en = AppLocalizationsEn();
  final AppLocalizationsFr fr = AppLocalizationsFr();

  test('every smart mix has its own French title, description and hint', () {
    for (final MixKind kind in MixKind.values) {
      expect(smartMixTitle(fr, kind), isNot(smartMixTitle(en, kind)),
          reason: '$kind title');
      expect(smartMixDescription(fr, kind), isNotEmpty);
      expect(smartMixEmptyHint(fr, kind), isNotEmpty);
    }
  });

  test('song counts follow French plural rules', () {
    expect(fr.playlistSongCount(0), '0 titre');
    expect(fr.playlistSongCount(1), '1 titre');
    expect(fr.playlistSongCount(3), '3 titres');
    expect(en.playlistSongCount(1), '1 song');
    expect(en.playlistSongCount(2), '2 songs');
  });

  test('an add result is reported in French', () {
    const Playlist playlist = Playlist(
      id: 'p',
      name: 'Road',
      source: PlaylistSource.local,
      trackIds: <String>[],
    );
    final PlaylistAddPlan plan = PlaylistAddPlan.of(
      playlist: playlist,
      tracks: <Track>[
        const Track(id: 'a', title: 'a', uri: 'file:///a.mp3'),
        const Track(id: 'b', title: 'b', uri: 'file:///b.mp3'),
      ],
    );
    expect(plan.resultMessage(fr), '2 titres ajoutés à Road.');
  });
}
