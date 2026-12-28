import 'package:flutter_test/flutter_test.dart';
import 'package:linthra/core/sources/music_provider.dart';
import 'package:linthra/data/repositories/sync_record_store_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/sync_records.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  SharedPreferencesSyncRecordStore open(MusicProvider provider) =>
      SharedPreferencesSyncRecordStore(provider);

  test('each server keeps its own record across a restart', () async {
    await open(MusicProviders.jellyfin).write('sync 1 one');
    await open(MusicProviders.plex).write('sync 1 two');

    expect(await open(MusicProviders.jellyfin).read(), 'sync 1 one');
    expect(await open(MusicProviders.plex).read(), 'sync 1 two');
    expect(await open(MusicProviders.subsonic).read(), isNull);

    await open(MusicProviders.jellyfin).clear();
    expect(await open(MusicProviders.jellyfin).read(), isNull);
    expect(await open(MusicProviders.plex).read(), 'sync 1 two');
  });

  test('a Subsonic sync an older version left unfinished still counts',
      () async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'subsonic_sync_pending_account_v1': 'alice-account',
    });

    expect(
      await cutOff(open(MusicProviders.subsonic), 'alice-account'),
      isTrue,
    );
    expect(await cutOff(open(MusicProviders.subsonic), 'bob'), isFalse);
  });
}
