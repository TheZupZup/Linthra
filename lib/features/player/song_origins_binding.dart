import '../../core/services/song_origins.dart';
import '../../core/sources/music_provider.dart';
import '../../core/sources/subsonic/subsonic_account_fingerprint.dart';
import '../../data/repositories/playback_session_store_provider.dart';
import '../../data/repositories/song_origins_provider.dart';
import '../settings/plex/plex_settings_controller.dart';
import '../settings/subsonic/subsonic_settings_controller.dart';

/// Production binding for [songOriginsProvider]: Subsonic and Plex
/// references are bound to the account or server signed in, read live from
/// the same sessions the saved play queue keys on. A change of either
/// is announced so whatever resolves stored references re-resolves. Applied
/// in `main`; tests keep the data-layer default (nothing bound).
final songOriginsOverride = songOriginsProvider.overrideWith((ref) {
  final SessionSongOrigins origins = SessionSongOrigins(
    signedIn: (SongScheme scheme) => remoteSongOwnerSignedIn(
      ref,
      switch (scheme) {
        SongScheme.subsonic => MusicProviders.subsonic,
        SongScheme.plex => MusicProviders.plex,
      },
    ),
    legacyStore: ref.read(songOriginLegacyStoreProvider),
    restoreFailed: (SongScheme scheme) => switch (scheme) {
      SongScheme.subsonic =>
        ref.read(subsonicSettingsControllerProvider.notifier).restoreFailed,
      SongScheme.plex =>
        ref.read(plexSettingsControllerProvider.notifier).restoreFailed,
    },
  );
  ref.listen<String?>(
    subsonicMusicSourceProvider.select((source) =>
        source == null ? null : subsonicAccountFingerprint(source.session)),
    (_, __) => origins.changed(),
  );
  ref.listen<String?>(
    plexMusicSourceProvider
        .select((source) => source?.session.machineIdentifier),
    (_, __) => origins.changed(),
  );
  ref.onDispose(origins.close);
  return origins;
});
