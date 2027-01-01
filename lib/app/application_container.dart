import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/models/app_language.dart';
import '../core/models/theme_mode_preference.dart';
import '../core/platform/host_platform.dart';
import '../data/repositories/app_icon_variant_store_provider.dart';
import '../data/repositories/app_language_store_provider.dart';
import '../data/repositories/audio_backend_service_provider.dart';
import '../data/repositories/audio_decoder_service_provider.dart';
import '../data/repositories/audio_output_device_service_provider.dart';
import '../data/repositories/audio_quality_probe_provider.dart';
import '../data/repositories/audiobookshelf_session_store_provider.dart';
import '../data/repositories/background_permission_provider.dart';
import '../data/repositories/cast_receiver_pin_store_provider.dart';
import '../data/repositories/default_provider_store_provider.dart';
import '../data/repositories/desktop_window_controller_provider.dart';
import '../data/repositories/desktop_window_preferences_provider.dart';
import '../data/repositories/download_repository_provider.dart';
import '../data/repositories/favorites_repository_provider.dart';
import '../data/repositories/jellyfin_auto_sync_store_provider.dart';
import '../data/repositories/jellyfin_session_store_provider.dart';
import '../data/repositories/kept_playlists_store_provider.dart';
import '../data/repositories/launcher_icon_service_provider.dart';
import '../data/repositories/library_added_store_provider.dart';
import '../data/repositories/library_album_sort_store_provider.dart';
import '../data/repositories/library_song_sort_store_provider.dart';
import '../data/repositories/library_tab_store_provider.dart';
import '../data/repositories/local_tag_revision_store_provider.dart';
import '../data/repositories/music_library_repository_provider.dart';
import '../data/repositories/optical_media_provider.dart';
import '../data/repositories/pending_track_move_store_provider.dart';
import '../data/repositories/play_history_repository_provider.dart';
import '../data/repositories/playback_preferences_provider.dart';
import '../data/repositories/playback_session_store_provider.dart';
import '../data/repositories/playlist_repository_provider.dart';
import '../data/repositories/plex_session_store_provider.dart';
import '../data/repositories/preferred_source_store_provider.dart';
import '../data/repositories/remote_catalog_owner_store_provider.dart';
import '../data/repositories/selected_music_folder_repository_provider.dart';
import '../data/repositories/share_service_provider.dart';
import '../data/repositories/song_origins_provider.dart';
import '../data/repositories/subsonic_auto_sync_store_provider.dart';
import '../data/repositories/subsonic_session_store_provider.dart';
import '../data/repositories/sync_record_store_provider.dart';
import '../data/repositories/theme_mode_store_provider.dart';
import '../data/repositories/webdav_scan_records.dart';
import '../data/repositories/webdav_session_store_provider.dart';
import '../features/appearance/theme_mode_controller.dart';
import '../features/automotive/automotive.dart';
import '../features/downloads/download_providers.dart';
import '../features/language/app_language_controller.dart';
import '../features/library/local_root_availability_controller.dart';
import '../features/library/playback_candidates_provider.dart';
import '../features/player/cast/cast_providers.dart';
import '../features/player/equalizer_providers.dart';
import '../features/player/favorites_providers.dart';
import '../features/player/lyrics_providers.dart';
import '../features/player/online_lyrics_providers.dart';
import '../features/player/player_providers.dart';
import '../features/player/song_origins_binding.dart';
import '../features/settings/jellyfin/jellyfin_availability_controller.dart';
import 'car_application.dart';

/// Production [ProviderContainer] overrides - the same list `main()` applies
/// before bootstrap. Tests build their own override list and may include these
/// selectively; they are extracted so the real startup graph can be wired
/// without calling `runApp`.
List<Override> productionApplicationOverrides({
  required ThemeModePreference storedThemeMode,
  AppLanguage storedAppLanguage = AppLanguage.fallback,
  HostPlatform? host,
  bool automotive = isAutomotiveBuild,
}) {
  final HostPlatform resolvedHost = host ?? HostPlatform.current;
  return <Override>[
    recordingCatalogMusicLibraryRepositoryOverride,
    sharedPreferencesLibraryAddedStoreOverride,
    sharedPreferencesKeptPlaylistsStoreOverride,
    sharedPreferencesPendingTrackMoveStoreOverride,
    sharedPreferencesLocalTagRevisionStoreOverride,
    sharedPreferencesLibraryTabStoreOverride,
    sharedPreferencesLibrarySongSortStoreOverride,
    sharedPreferencesLibraryAlbumSortStoreOverride,
    sharedPreferencesSelectedMusicFolderRepositoryOverride,
    sharedPreferencesPreferredSourceStoreOverride,
    sharedPreferencesDefaultProviderStoreOverride,
    offlineAvailableTrackKeysOverride,
    sharedPreferencesDownloadStoreOverride,
    sharedPreferencesDownloadPreferencesOverride,
    sharedPreferencesPlaybackPreferencesOverride,
    sharedPreferencesOnlineLyricsPreferenceOverride,
    sharedPreferencesDesktopWindowPreferencesOverride,
    if (keepsPlaybackSession(resolvedHost))
      sharedPreferencesPlaybackSessionStoreOverride,
    if (resolvedHost == HostPlatform.linux) ...<Override>[
      // The window-lifecycle channel is Linthra's own GTK runner, so
      // only the Linux build ever opens it. Everywhere else the app keeps the
      // no-op window controller and closing a window means whatever the host
      // already made it mean.
      linuxDesktopWindowControllerOverride,
      // The network monitor portal is read over the session bus.
      linuxSessionBusOverride,
      // Inside the Flatpak, the Background portal is asked before "Keep
      // playing" relies on running with the window closed.
      linuxBackgroundPermissionOverride,
      // libmpv is the one engine whose audio quality Linthra can read, so the
      // "Show audio quality" setting only exists here.
      mediaKitAudioQualityProbeOverride,
      linuxEqualizerOutputOverride,
    ],
    // ExoPlayer's input and output format, read through the vendored
    // just_audio.
    if (resolvedHost == HostPlatform.android) ...<Override>[
      androidAudioQualityProbeOverride,
      androidEqualizerOutputOverride,
    ],
    fileSystemOfflineFileStoreOverride,
    remoteTrackDownloaderOverride,
    playbackCandidateSourceOverride,
    currentlyPlayingTrackOverride,
    downloadAccountScopeOverride,
    offlineCopyOriginsOverride,
    songOriginsOverride,
    sharedPreferencesSongOriginLegacyStoreOverride,
    nowPlayingOverride,
    secureJellyfinSessionStoreOverride,
    jellyfinAvailabilityPollOverride,
    // Ask an absent music folder again every few seconds, so a removable drive
    // that is plugged back in is picked up without the user pressing anything.
    // Off by default (no timer in tests); armed only while a folder is away.
    localRootAvailabilityPollOverride,
    sharedPreferencesJellyfinAutoSyncStoreOverride,
    secureSubsonicSessionStoreOverride,
    sharedPreferencesSubsonicAutoSyncStoreOverride,
    sharedPreferencesSyncRecordStoreOverride,
    sharedPreferencesRemoteCatalogOwnerStoreOverride,
    securePlexSessionStoreOverride,
    secureWebDavSessionStoreOverride,
    ...webDavScanRecordOverrides,
    // The audiobook seam's own credential, stored the same encrypted way as
    // the music providers' but entirely separate from them.
    secureAudiobookshelfSessionStoreOverride,
    sharedPreferencesFavoritesStoreOverride,
    remoteFavoritesSyncOverride,
    sharedPreferencesPlaylistStoreOverride,
    remotePlaylistSyncOverride,
    sharedPreferencesPlayHistoryStoreOverride,
    sharedPreferencesAppIconVariantStoreOverride,
    sharedPreferencesThemeModeStoreOverride,
    initialThemeModeProvider.overrideWithValue(storedThemeMode),
    sharedPreferencesAppLanguageStoreOverride,
    initialAppLanguageProvider.overrideWithValue(storedAppLanguage),
    platformLauncherIconServiceOverride,
    platformShareServiceOverride,
    platformAudioBackendServiceOverride,
    ...platformOpticalMediaOverrides,
    lyricsServiceOverride,
    // The car plays through its own speakers.
    if (!automotive) ...<Override>[
      productionCastServiceOverride,
      platformAudioOutputDeviceServiceOverride,
      platformAudioDecoderServiceOverride,
    ],
    // Which receiver each cast device is, remembered across restarts.
    sharedPreferencesCastReceiverPinStoreOverride,
    if (automotive) ...carApplicationOverrides,
  ];
}
