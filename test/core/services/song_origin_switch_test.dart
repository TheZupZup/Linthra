import 'package:flutter_test/flutter_test.dart';
import 'package:linthra/core/models/play_history.dart';
import 'package:linthra/core/models/playlist.dart';
import 'package:linthra/core/models/track.dart';
import 'package:linthra/core/services/song_origins.dart';
import 'package:linthra/data/repositories/default_play_history_repository.dart';
import 'package:linthra/data/repositories/in_memory_play_history_store.dart';
import 'package:linthra/data/repositories/in_memory_playlist_store.dart';
import 'package:linthra/data/repositories/synced_playlist_repository.dart';

import '../../support/fake_song_origins.dart';

/// #795 across both bound providers at once: Subsonic follows the account,
/// Plex the server, and switching one never moves the other's references.

const Track _sub = Track(id: '7', title: 'Sub', uri: 'subsonic:7');
const Track _plex = Track(id: '7', title: 'Plex', uri: 'plex:7');
const Track _jelly = Track(id: '7', title: 'Jelly', uri: 'jellyfin:7');

void main() {
  late FakeSongOrigins origins;
  late InMemoryPlaylistStore playlistStore;
  late InMemoryPlayHistoryStore historyStore;

  setUp(() {
    origins = FakeSongOrigins(
      signedIn: <SongScheme, String?>{
        SongScheme.subsonic: 'acct-alice@a',
        SongScheme.plex: 'pms-1',
      },
      legacy: <SongScheme, String>{
        SongScheme.subsonic: 'acct-alice@a',
        SongScheme.plex: 'pms-1',
      },
    );
    addTearDown(origins.close);
    playlistStore = InMemoryPlaylistStore();
    historyStore = InMemoryPlayHistoryStore();
  });

  SyncedPlaylistRepository playlists() {
    final SyncedPlaylistRepository repo =
        SyncedPlaylistRepository(store: playlistStore, origins: origins);
    addTearDown(repo.dispose);
    return repo;
  }

  DefaultPlayHistoryRepository history() {
    final DefaultPlayHistoryRepository repo =
        DefaultPlayHistoryRepository(store: historyStore, origins: origins);
    addTearDown(repo.dispose);
    return repo;
  }

  Future<List<String>> here(SyncedPlaylistRepository repo, String id) async =>
      repo.entriesHere((await repo.getPlaylistById(id))!);

  test('switching the Plex server leaves Subsonic references alone, and back',
      () async {
    final SyncedPlaylistRepository repo = playlists();
    final DefaultPlayHistoryRepository plays = history();
    final Playlist mix = await repo.createPlaylist('Mix');
    await repo.addTracks(mix.id, <String>[_sub.uri, _plex.uri, _jelly.uri]);
    for (final Track t in <Track>[_sub, _plex, _jelly]) {
      await plays.recordCompletion(t);
    }

    origins.signIn(SongScheme.plex, 'pms-2');
    await pumpEventQueue();
    expect(await here(repo, mix.id), <String>[_sub.uri, _jelly.uri]);
    expect(plays.current.hasPlayed(_plex.uri), isFalse);
    expect(plays.current.playCountFor(_sub.uri), 1);

    origins.signIn(SongScheme.subsonic, 'acct-bob@a');
    await pumpEventQueue();
    expect(await here(repo, mix.id), <String>[_jelly.uri]);
    expect(plays.current.hasPlayed(_sub.uri), isFalse);
    expect(plays.current.playCountFor(_jelly.uri), 1);

    // Played on Bob's account and Plex server 2: counted for them alone.
    await plays.recordCompletion(_sub);
    await plays.recordCompletion(_plex);

    origins.signIn(SongScheme.plex, 'pms-1');
    origins.signIn(SongScheme.subsonic, 'acct-alice@a');
    await pumpEventQueue();
    expect(
      await here(repo, mix.id),
      <String>[_sub.uri, _plex.uri, _jelly.uri],
    );
    expect(plays.current.playCountFor(_sub.uri), 1);
    expect(plays.current.playCountFor(_plex.uri), 1);
  });

  test('a restart on another account keeps every stored reference', () async {
    final SyncedPlaylistRepository repo = playlists();
    final DefaultPlayHistoryRepository plays = history();
    final Playlist mix = await repo.createPlaylist('Mix');
    await repo.addTracks(mix.id, <String>[_sub.uri, _plex.uri]);
    await plays.recordCompletion(_sub);
    await plays.recordCompletion(_plex);

    // Restarted signed in elsewhere: nothing shows, nothing is dropped.
    origins.signIn(SongScheme.subsonic, 'acct-bob@b');
    origins.signIn(SongScheme.plex, null);
    final SyncedPlaylistRepository again = playlists();
    final DefaultPlayHistoryRepository playsAgain = history();
    expect(await here(again, mix.id), isEmpty);
    expect((await playsAgain.historyStream.first).stats, isEmpty);
    expect(
      (await again.getPlaylistById(mix.id))!.entryOrigins,
      <String, String>{_sub.uri: 'acct-alice@a', _plex.uri: 'pms-1'},
    );
    expect((await historyStore.load()).stats, hasLength(2));

    origins.signIn(SongScheme.subsonic, 'acct-alice@a');
    origins.signIn(SongScheme.plex, 'pms-1');
    await pumpEventQueue();
    expect(await here(again, mix.id), <String>[_sub.uri, _plex.uri]);
    expect(playsAgain.current.playCountFor(_sub.uri), 1);
    expect(playsAgain.current.playCountFor(_plex.uri), 1);
  });

  test('older references count only for the origin they were settled to',
      () async {
    // Saved before origins were recorded: no entry origin, a bare uri key.
    await playlistStore.save(<Playlist>[
      const Playlist(
        id: 'old',
        name: 'Old',
        trackIds: <String>['subsonic:7', 'plex:7', 'jellyfin:7'],
      ),
    ]);
    await historyStore.save(PlayHistory(stats: <String, TrackPlayStats>{
      'subsonic:7': TrackPlayStats(
        playCount: 3,
        lastPlayedAt: DateTime(2026, 1, 1),
      ),
      'plex:7': TrackPlayStats(
        playCount: 2,
        lastPlayedAt: DateTime(2026, 1, 1),
      ),
    }));
    // Plex was settled to nobody (signed out at the first start).
    origins.legacyOrigins[SongScheme.plex] = noSongOrigin;
    final SyncedPlaylistRepository repo = playlists();
    final DefaultPlayHistoryRepository plays = history();

    expect(await here(repo, 'old'), <String>['subsonic:7', 'jellyfin:7']);
    final PlayHistory seen = await plays.historyStream.first;
    expect(seen.playCountFor('subsonic:7'), 3);
    expect(seen.hasPlayed('plex:7'), isFalse);

    origins.signIn(SongScheme.subsonic, 'acct-bob@a');
    await pumpEventQueue();
    expect(await here(repo, 'old'), <String>['jellyfin:7']);
    expect(plays.current.hasPlayed('subsonic:7'), isFalse);
  });

  test('a large mixed playlist resolves in one pass, in order', () async {
    final List<String> songs = <String>[
      for (int i = 0; i < 20000; i++)
        switch (i % 4) {
          0 => 'subsonic:$i',
          1 => 'plex:$i',
          2 => 'jellyfin:$i',
          _ => '/music/$i.flac',
        },
    ];
    final Map<String, String> recorded = <String, String>{
      for (int i = 0; i < 20000; i++)
        if (i % 4 < 2) songs[i]: i % 8 < 4 ? 'acct-alice@a' : 'pms-1',
    };
    final SyncedPlaylistRepository repo = playlists();
    final List<String> shown = repo.entriesHere(Playlist(
      id: 'big',
      name: 'Big',
      trackIds: songs,
      entryOrigins: recorded,
    ));
    // subsonic:i shows when it was recorded for Alice (i % 8 == 0), plex:i
    // when recorded for pms-1 (i % 8 == 5); Jellyfin and local always.
    expect(shown, <String>[
      for (int i = 0; i < 20000; i++)
        if (i % 4 >= 2 || i % 8 == 0 || i % 8 == 5) songs[i],
    ]);
  });
}
