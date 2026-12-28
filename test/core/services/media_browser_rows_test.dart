import 'package:flutter_test/flutter_test.dart';
import 'package:linthra/core/native/native_hash.dart';
import 'package:linthra/core/services/media_browser_tree.dart';

void main() {
  test('a published row reads back as the id it was made from', () {
    final String hash = sha256Hex('jellyfin:t1');
    for (final String id in <String>[
      MediaId.albumTrack('a', 3),
      MediaId.artistTrack('b', 0),
      MediaId.playlistTrack('p', 12),
      MediaId.favoriteItem(4),
      MediaId.offlineItem(9),
    ]) {
      final row = MediaId.listedTrackOf(MediaId.listing(id, 'jellyfin:t1'));
      expect(row.id, id);
      expect(row.trackHash, hash);
    }
    // Rows that already carry their track are published as they are.
    expect(MediaId.listing(MediaId.queueItem(2, 'jellyfin:t1'), 'x'),
        MediaId.queueItem(2, 'jellyfin:t1'));
  });

  test('a page option that is not an integer counts as absent', () {
    final List<int> list = <int>[0, 1, 2];
    expect(
        MediaBrowseOptions.applyPage(
            list, <String, dynamic>{MediaBrowseOptions.extraPage: '1'}),
        list);
    expect(
        MediaBrowseOptions.applyPage(
            list, <String, dynamic>{MediaBrowseOptions.extraPageSize: 1.5}),
        list);
  });

  test('a page option that overflows lists nothing instead of throwing', () {
    final List<int> list = <int>[0, 1, 2];
    const int max = 9223372036854775807;
    expect(
      MediaBrowseOptions.applyPage(list, <String, dynamic>{
        MediaBrowseOptions.extraPage: max,
        MediaBrowseOptions.extraPageSize: max,
      }),
      isEmpty,
    );
  });
}
