import 'package:flutter_test/flutter_test.dart';
import 'package:linthra/core/models/playlist.dart';
import 'package:linthra/core/models/track.dart';
import 'package:linthra/features/playlists/playlist_drag.dart';

void main() {
  test('a drag asks once per playlist source, however often it hovers', () {
    int resolved = 0;
    final PlaylistDragPayload payload = PlaylistDragPayload(() {
      resolved++;
      return const <Track>[Track(id: '1', title: '1', uri: 'jellyfin:1')];
    });
    for (int i = 0; i < 3; i++) {
      expect(payload.acceptedBy(PlaylistSource.jellyfin), isTrue);
      expect(payload.acceptedBy(PlaylistSource.subsonic), isFalse);
      expect(payload.acceptedBy(PlaylistSource.local), isTrue);
    }
    expect(resolved, 1);
  });
}
