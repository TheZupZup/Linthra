// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Portuguese (`pt`).
class AppLocalizationsPt extends AppLocalizations {
  AppLocalizationsPt([String locale = 'pt']) : super(locale);

  @override
  String get navigationLibrary => 'Biblioteca';

  @override
  String get navigationFolders => 'Pastas';

  @override
  String get downloadsDownloadAll => 'Download all';

  @override
  String get downloadsStatusQueued => 'Queued';

  @override
  String get downloadsStatusFailed => 'Download failed';

  @override
  String get downloadsUnpin => 'Unpin';

  @override
  String get downloadsKeepOffline => 'Keep offline';

  @override
  String get downloadsDownload => 'Download';

  @override
  String downloadsStarted(String label) {
    return 'Downloading “$label”.';
  }

  @override
  String get downloadsView => 'View';

  @override
  String get downloadsStop => 'Stop';

  @override
  String get downloadsLoading => 'Loading downloads';

  @override
  String get downloadsLoadFailed => 'Couldn\'t load downloads';

  @override
  String get downloadsLoadFailedHint =>
      'Something went wrong reading your downloads. Try again later.';

  @override
  String get downloadsNone => 'Nothing downloaded';

  @override
  String get downloadsNoneHint => 'Downloads you start will appear here.';

  @override
  String get downloadsInProgress => 'In progress';

  @override
  String get downloadsDownloaded => 'Downloaded';

  @override
  String get downloadsRetry => 'Retry download';

  @override
  String get downloadsCancel => 'Cancel download';

  @override
  String get downloadsRemove => 'Remove download';

  @override
  String get downloadsWifiOnly =>
      'Downloads are limited to Wi-Fi. Turn on \"Allow mobile data\" in Settings to download over mobile data.';

  @override
  String get downloadsOfflineQueued =>
      'You\'re offline. This download will start automatically when you\'re back online.';

  @override
  String downloadsOfflineQueuedMany(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'You\'re offline. They will start automatically when you\'re back online.',
      one:
          'You\'re offline. It will start automatically when you\'re back online.',
    );
    return '$_temp0';
  }

  @override
  String get downloadsCacheFull =>
      'Not enough cache space. Free up space or raise the cache limit in Settings, then try again.';

  @override
  String get downloadsRecordNotSaved =>
      'Couldn\'t save the download. Your device may be out of storage space. Free up some space, then try again.';

  @override
  String get downloadsNothingToDownload => 'Nothing to download.';

  @override
  String downloadsAllAlreadyOffline(String label) {
    return 'Every song in “$label” is already available offline.';
  }

  @override
  String downloadsQueued(int count, String label) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count songs from “$label” are queued.',
      one: '1 song from “$label” is queued.',
    );
    return '$_temp0';
  }

  @override
  String downloadsNotEnoughSpace(String progress, String note) {
    return '$progress There is not enough cache space for the rest. Free up space or raise the cache limit in Settings.$note';
  }

  @override
  String downloadsStopped(String progress, String note) {
    return 'Stopped. $progress$note';
  }

  @override
  String downloadsAllAvailable(int count, String label) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'All $count songs from “$label” are available offline.',
      one: '“$label” is available offline.',
    );
    return '$_temp0';
  }

  @override
  String downloadsProgressSentence(int done, int total, String label) {
    return 'Downloaded $done of $total songs from “$label”.';
  }

  @override
  String downloadsQueuedForLater(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: ' $count are queued for later.',
      one: ' 1 is queued for later.',
    );
    return '$_temp0';
  }

  @override
  String downloadsFailedRetry(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: ' $count failed. Retry them from Downloads.',
      one: ' 1 failed. Retry it from Downloads.',
    );
    return '$_temp0';
  }

  @override
  String downloadsTooLarge(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: ' $count were too large for the cache limit.',
      one: ' 1 was too large for the cache limit.',
    );
    return '$_temp0';
  }

  @override
  String downloadsEvicted(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          ' $count earlier downloads were removed to stay under the cache limit.',
      one: ' 1 earlier download was removed to stay under the cache limit.',
    );
    return '$_temp0';
  }

  @override
  String get downloadsStartFailed =>
      'Couldn\'t start that download. Try again in a moment.';

  @override
  String get downloadsBusy =>
      'Another download is still running. Wait for it to finish, or stop it on the Downloads screen.';

  @override
  String downloadsConfirmOne(String label) {
    return 'Make 1 song from “$label” available offline?';
  }

  @override
  String downloadsConfirmMany(int count, String label) {
    return 'Make all $count songs from “$label” available offline?';
  }

  @override
  String get downloadsConfirmPolicy =>
      ' Anything not already downloaded is fetched over Wi-Fi (or mobile data if you have allowed it) and counts towards your cache limit.';

  @override
  String get downloadsConfirmLarge =>
      ' That is a lot of songs, so it may take a while and use a lot of storage.';

  @override
  String downloadsProgressBatch(String label, int done, int total) {
    return 'Downloading “$label”: $done of $total';
  }

  @override
  String downloadsCacheUsed(String used, String max) {
    return '$used of $max cache used';
  }

  @override
  String downloadsLine(int percent, String received, String total) {
    return 'Downloading… $percent%  •  $received of $total';
  }

  @override
  String downloadsLineBytes(String received) {
    return 'Downloading… $received';
  }

  @override
  String get downloadsLinePlain => 'Downloading…';

  @override
  String get navigationPlaylists => 'Playlists';

  @override
  String get navigationDownloads => 'Downloads';

  @override
  String get navigationSettings => 'Configurações';

  @override
  String get settingsTitle => 'Settings';

  @override
  String get settingsPickCategory => 'Pick a category to see its settings.';

  @override
  String get settingsSectionMusicLibrary => 'Music & library';

  @override
  String get settingsSectionStorageOffline => 'Storage & offline';

  @override
  String get settingsSectionPersonalization => 'Personalization';

  @override
  String get settingsSectionAboutHelp => 'About & help';

  @override
  String get settingsConnectionsTitle => 'Connections';

  @override
  String get settingsConnectionsSubtitle =>
      'Jellyfin, Plex, Navidrome/Subsonic, local files, Audiobookshelf';

  @override
  String get settingsPlaybackTitle => 'Music & playback';

  @override
  String get settingsPlaybackSubtitle =>
      'Default source and playback behaviour';

  @override
  String get settingsStorageTitle => 'Downloads & storage';

  @override
  String get settingsStorageSubtitleMobile =>
      'Offline downloads, cache and mobile data';

  @override
  String get settingsStorageSubtitleDesktop =>
      'Offline downloads, cache and metered connections';

  @override
  String get settingsLanguageTitle => 'Language';

  @override
  String get settingsLanguageSubtitle => 'Choose the app language';

  @override
  String get settingsAppearanceTitle => 'Appearance';

  @override
  String get settingsAppearanceSubtitle => 'App icon and in-app branding';

  @override
  String get settingsDiagnosticsTitle => 'Diagnostics & support';

  @override
  String get settingsDiagnosticsSubtitle => 'Report a bug, copy diagnostics';

  @override
  String get settingsAboutTitle => 'About';

  @override
  String get onboardingWelcomeBack => 'Welcome back to Linthra';

  @override
  String get onboardingWelcome => 'Welcome to Linthra';

  @override
  String get onboardingTagline => 'Your music. Your servers. Your choice.';

  @override
  String get onboardingIntro =>
      'Linthra brings local music, Jellyfin, Navidrome / Subsonic and Plex into one private, open-source library.';

  @override
  String get onboardingExploreSources => 'Explore music sources';

  @override
  String get onboardingGetStarted => 'Get started';

  @override
  String get onboardingDone => 'Done';

  @override
  String get onboardingSkip => 'Skip for now';

  @override
  String get onboardingLocalTitle => 'Local music';

  @override
  String get onboardingLocalSubtitle => 'A folder on this phone or an SD card';

  @override
  String get onboardingJellyfinSubtitle =>
      'Stream your personal Jellyfin music library';

  @override
  String get onboardingSubsonicSubtitle =>
      'Connect to a Subsonic-compatible server';

  @override
  String get onboardingPlexSubtitle => 'Use music from your Plex server';

  @override
  String get onboardingBack => 'Back';

  @override
  String get onboardingWhere => 'Where is your music?';

  @override
  String get onboardingPickSource =>
      'Pick one source to start. You can add the others later from Settings → Connections.';

  @override
  String get onboardingBackToLinthra => 'Back to Linthra';

  @override
  String onboardingCardSettingUp(String title, String subtitle) {
    return '$title. $subtitle. Setting up';
  }

  @override
  String get settingsAboutSubtitle => 'Version, help, and project links';

  @override
  String get settingsSupportTitle => 'Support Linthra';

  @override
  String get settingsSupportSubtitle =>
      'Help keep Linthra free and open source';

  @override
  String get settingsSupportCardBody =>
      'Help keep Linthra free and open source. Support is always optional.';

  @override
  String get libraryLoadingArtist => 'Loading artist';

  @override
  String get libraryArtistNotFound => 'Artist not found';

  @override
  String get libraryArtistRemoved =>
      'They may have been removed from your library.';

  @override
  String get libraryAddAllToPlaylist => 'Add all songs to playlist';

  @override
  String get libraryAlbums => 'Albums';

  @override
  String get librarySongs => 'Songs';

  @override
  String get libraryCancelSelection => 'Cancel selection';

  @override
  String get libraryPlayAll => 'Play all';

  @override
  String get settingsSectionMusic => 'Music';

  @override
  String get settingsSectionAudiobooks => 'Audiobooks';

  @override
  String get settingsDiagnosticsSupportTitle => 'Diagnostics & support';

  @override
  String get settingsMusicPlaybackTitle => 'Music & playback';

  @override
  String get settingsDownloadsStorageTitle => 'Downloads & storage';

  @override
  String get settingsManageDownloads => 'Manage downloads';

  @override
  String get settingsManageDownloadsHint =>
      'See and remove the tracks you kept for offline play.';

  @override
  String get settingsWelcomeTour => 'Welcome tour';

  @override
  String get settingsWelcomeTourHint => 'Replay the Linthra introduction';

  @override
  String get settingsShareFailed => 'Couldn\'t open the share sheet.';

  @override
  String get settingsLinkFailed => 'Couldn\'t open the link.';

  @override
  String get settingsVersion => 'Version';

  @override
  String get settingsReleaseChannel => 'Release channel';

  @override
  String get settingsJoinCommunity => 'Join the community';

  @override
  String get settingsShareLinthra => 'Share Linthra';

  @override
  String get settingsGitHub => 'GitHub';

  @override
  String get settingsSourceCode => 'Source code';

  @override
  String get settingsReleases => 'Releases';

  @override
  String get settingsLicense => 'License (AGPL-3.0-or-later)';

  @override
  String get settingsSupportDescription =>
      'Open-source music player for local and self-hosted libraries.';

  @override
  String get settingsSupportSectionTitle => 'Support';

  @override
  String get settingsReportBug => 'Report a bug';

  @override
  String get settingsReportBugHint => 'Email us a prefilled report';

  @override
  String get settingsCopyAppInfo => 'Copy app info';

  @override
  String get settingsCopyAppInfoHint =>
      'Version & device details for a bug report';

  @override
  String get settingsEmailSupport => 'Email support';

  @override
  String get settingsPrivacyPolicy => 'Privacy policy';

  @override
  String get settingsAppInfoCopied => 'App info copied to the clipboard.';

  @override
  String get settingsWhatsNew => 'What\'s new';

  @override
  String get settingsAudio => 'Audio';

  @override
  String get settingsAudioOutput => 'Audio output';

  @override
  String get settingsAudioRefresh => 'Refresh outputs';

  @override
  String get settingsAudioIntro =>
      'Choose which speakers, headset or DAC Linthra plays through. \"System default\" follows whatever your desktop is using.';

  @override
  String get settingsAudioGone =>
      'The audio output went away and Linthra could not fall back to the system default, so playback may be silent. Try again once your device is back.';

  @override
  String get settingsTryAgain => 'Try again';

  @override
  String get settingsAudioSavedMissing =>
      'Your saved output is not available right now, so playback is using the system default. It will be used again as soon as it is back.';

  @override
  String settingsAudioFailed(String name) {
    return 'That output could not be used, so playback stayed on $name. Refresh the list and try again.';
  }

  @override
  String get settingsAudioHandle =>
      'This output is named by a handle that can change when you plug something in, so it is used for this session only.';

  @override
  String get settingsAudioNone =>
      'No outputs were reported by the audio backend. Playback uses the system default.';

  @override
  String get settingsAudioLooking => 'Looking for audio outputs…';

  @override
  String get settingsAudioDevice => 'Output device';

  @override
  String get settingsNormalizeIntro =>
      'Normalize volume evens out loudness between tracks using ReplayGain tags when a track has them. It only turns loud tracks down (never up) and never changes the files themselves.';

  @override
  String get settingsNormalize => 'Normalize volume';

  @override
  String get settingsNormalizeHint =>
      'Play tracks at a more even loudness using their ReplayGain tags. Off by default.';

  @override
  String get settingsShowQuality => 'Show audio quality';

  @override
  String get settingsShowQualityHint =>
      'Show the format, sample rate and bitrate of what is playing on Now Playing, as the audio engine reports them. Anything it does not report stays hidden.';

  @override
  String get settingsPrecache => 'Smart pre-cache';

  @override
  String get settingsPrecacheIntro =>
      'Linthra quietly caches the next few tracks in your queue so they play instantly - even offline. Pre-cached tracks are automatic and may be removed automatically to stay under your cache limit.';

  @override
  String get settingsPrecacheOff =>
      'This is Linthra\'s automatic song cache. Turn it off to stop Linthra fetching song data on its own - streaming still works, and any song you explicitly download stays available offline.';

  @override
  String get settingsPrecacheKeep =>
      'To keep a song for good, use \"Keep offline\" on a download - pinned tracks are protected and never removed automatically.';

  @override
  String get settingsPrecacheToggle => 'Pre-cache upcoming tracks';

  @override
  String get settingsPrecacheToggleHint =>
      'Follows your mobile-data setting and cache limit';

  @override
  String get settingsChange => 'Change';

  @override
  String get settingsSave => 'Save';

  @override
  String get settingsCacheTitle => 'Offline downloads & cache';

  @override
  String get settingsCacheIntro =>
      'Offline downloads are songs you download to play offline. Cache is storage Linthra manages automatically to make playback faster and available offline. Both share this space and stay under your limit; when it fills, cached then least-recently-played tracks go first - your offline downloads and the track playing now are kept. (Local music lives on the device and is not stored here.)';

  @override
  String get settingsCacheChangeLimit => 'Change limit';

  @override
  String get settingsCacheFreeUp => 'Free up storage';

  @override
  String get settingsCacheMax => 'Maximum cache size';

  @override
  String get settingsCacheClear => 'Clear cache';

  @override
  String get settingsCacheClearHint =>
      'Free cached tracks and downloads, except songs set to \"Keep offline\".';

  @override
  String get settingsCacheClearAll => 'Clear offline downloads';

  @override
  String get settingsCacheClearAllHint =>
      'Remove every downloaded and cached track.';

  @override
  String get settingsDesktopWindow => 'Desktop window';

  @override
  String get settingsDesktopWindowIntro =>
      'Choose what closing the window does. Keeping playback running hides the window and leaves your desktop media controls working, but only while something is playing: with nothing to play, closing the window still quits.';

  @override
  String get settingsDesktopWindowBlocked =>
      'Your desktop isn\'t letting Linthra run with its window closed, so closing the window quits instead. Allow Linthra to run in the background in your system settings, then check again.';

  @override
  String get settingsCheckAgain => 'Check again';

  @override
  String get settingsQuitNow => 'Quit Linthra now';

  @override
  String get settingsQuitNowHint =>
      'Stops playback and closes the app, background playback included.';

  @override
  String get settingsLocalNetwork => 'Local network access';

  @override
  String get settingsLocalNetworkOff =>
      'One of your servers is on your local network, and Android has local network access turned off for Linthra. Turn it on under Permissions > Nearby devices to reach that server again. Music on this device keeps playing either way.';

  @override
  String get settingsLocalNetworkAsk =>
      'One of your servers is on your local network. Android needs your OK before Linthra can reach it. Linthra only uses this to talk to the servers you set up and the cast devices you choose. Music on this device keeps playing either way.';

  @override
  String get settingsOpenAndroidSettings => 'Open Android settings';

  @override
  String get settingsAllow => 'Allow';

  @override
  String get settingsKeyboardShortcuts => 'Keyboard shortcuts';

  @override
  String get settingsClose => 'Close';

  @override
  String get settingsMediaKeysNote =>
      'Media keys are handled by your desktop, so they are not listed here.';

  @override
  String get appearanceTitle => 'App icon & branding';

  @override
  String get appearanceIconUpdated =>
      'Launcher icon updated. Some launchers take a few seconds - or a refresh - to show the new icon.';

  @override
  String get appearanceIdea =>
      'Have an idea for another color theme? I\'m open to suggestions.';

  @override
  String get appearanceMakeYours => 'Make Linthra yours';

  @override
  String get appearanceIntroCustom =>
      'Choose how the Linthra mark looks across the app and, on Android, on your home screen. Classic, Neon, Gold, and Black & White are free for everyone. The optional custom palette below changes colors only - never how Linthra plays, syncs, or stores your music.';

  @override
  String get appearanceIntro =>
      'Choose how the Linthra mark looks across the app and, on Android, on your home screen. Classic, Neon, Gold, and Black & White are free for everyone.';

  @override
  String get appearanceCardTitle => 'Appearance';

  @override
  String get appearanceFollowsSystem =>
      'Linthra follows your device’s light/dark setting.';

  @override
  String appearanceAlwaysTheme(String mode) {
    return 'Linthra always uses the $mode theme, whatever your device is set to.';
  }

  @override
  String get supportTitle => 'Support Linthra';

  @override
  String get supportFree => 'Linthra is free and open source';

  @override
  String get supportOptional =>
      'Supporting Linthra is completely optional and never required. Every core music feature is free, with no ads and no tracking - support simply helps the project keep going.';

  @override
  String get supportNoAds => 'No ads. No tracking. No locked core features.';

  @override
  String get supportSponsorUnlocks =>
      'An active monthly GitHub sponsorship unlocks the custom color palette. Classic, Neon, Gold, and Black & White icon themes stay free, alongside playback, offline listening, server connections, and Android Auto. Every music feature works without a GitHub account.';

  @override
  String get supportWhere => 'Where your support goes';

  @override
  String get supportWhereDev => 'Development and new features';

  @override
  String get supportWhereDevices => 'Testing devices';

  @override
  String get supportWhereStores => 'App store and distribution costs';

  @override
  String get supportWhereMaintenance => 'Long-term maintenance';

  @override
  String get supportComingSoon => 'Coming soon';

  @override
  String get supportAllFree =>
      'All core features and built-in icon themes stay free and unlocked. GitHub sponsorship may unlock the custom palette - never change how the app plays, syncs, caches, or connects to your music.';

  @override
  String get supportSponsorAccount => 'GitHub Sponsor account';

  @override
  String get supportSponsorConnectHint =>
      'Already a GitHub Sponsor? Connect your account to verify your sponsorship.';

  @override
  String get supportSponsorVerified => 'Monthly sponsorship verified.';

  @override
  String get supportConnectGitHub => 'Connect GitHub';

  @override
  String get supportDisconnectGitHub => 'Disconnect GitHub';

  @override
  String get supportAuthStartFailed => 'Could not start GitHub authorization.';

  @override
  String get supportDialogBody =>
      'Open GitHub, enter this code, and approve Linthra. The app will then verify your active monthly sponsorship.';

  @override
  String get supportDialogWaiting => 'Waiting for GitHub authorization…';

  @override
  String get supportDialogOpen => 'Open GitHub and verify';

  @override
  String get supportDialogOpenFailed =>
      'Could not open GitHub. Open github.com/login/device manually.';

  @override
  String get supportDialogNoSponsorship =>
      'No active monthly GitHub sponsorship was found for this account.';

  @override
  String get libraryShuffleAll => 'Shuffle all';

  @override
  String get libraryArtists => 'Artists';

  @override
  String get libraryAll => 'All';

  @override
  String get libraryNoSyncedSongs => 'No songs in the synced catalog';

  @override
  String get libraryBrowseFromFolders =>
      'You can still browse the connected server from Folders.';

  @override
  String get libraryNoSyncedAlbums => 'No albums in the synced catalog';

  @override
  String get librarySortingAlbums => 'Sorting your albums';

  @override
  String get libraryPickAlbum => 'Pick an album to see its songs here.';

  @override
  String get libraryNoSyncedArtists => 'No artists in the synced catalog';

  @override
  String get libraryPickArtist => 'Pick an artist to see their albums here.';

  @override
  String get librarySortingSongs => 'Sorting your songs';

  @override
  String get libraryRemoveOfflineCopies => 'Remove offline copies';

  @override
  String get libraryRemoveFromLinthra => 'Remove from Linthra';

  @override
  String get librarySyncingMessage =>
      'Your songs will appear here as soon as they’re in. You can browse the connected server from Folders meanwhile.';

  @override
  String get libraryNoResults => 'No results found.';

  @override
  String get libraryTryDifferentSearch => 'Try a different search.';

  @override
  String get libraryScanningMessage =>
      'This may take a moment. Your songs will appear here as soon as they\'re in.';

  @override
  String libraryFoldersUnavailable(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count of your music folders aren\'t available',
      one: 'Your music folder isn\'t available',
    );
    return '$_temp0';
  }

  @override
  String get libraryNoMusicFound => 'No music found';

  @override
  String get libraryNoFolderSelected => 'No music folder selected';

  @override
  String get libraryDeviceNoAudio =>
      'Android\'s music library reported no audio on this device.';

  @override
  String libraryNothingInFolders(int count) {
    return 'Nothing playable turned up in your $count music folders.';
  }

  @override
  String libraryNothingInFolder(String folder) {
    return 'Nothing playable turned up in:\n$folder';
  }

  @override
  String get libraryChooseFolderHint =>
      'Choose a folder on your device to scan for music.';

  @override
  String get libraryChooseFolderAgain =>
      'Choose the folder again so Linthra can read it.';

  @override
  String get libraryRescanDevice => 'Rescan this device';

  @override
  String get libraryRescanFolders => 'Rescan folders';

  @override
  String get libraryRescanFolder => 'Rescan folder';

  @override
  String get libraryUseFolderInstead => 'Use a folder instead';

  @override
  String get libraryAddAFolder => 'Add a folder';

  @override
  String get libraryChangeFolder => 'Change folder';

  @override
  String get librarySelectFolder => 'Select a folder';

  @override
  String get libraryLoadFailed => 'Couldn\'t load your library';

  @override
  String get commonRetry => 'Retry';

  @override
  String get libraryLoadingAlbum => 'Loading album';

  @override
  String get libraryAlbumNotFound => 'Album not found';

  @override
  String get libraryAlbumRemoved =>
      'It may have been removed from your library.';

  @override
  String get libraryDownloadAll => 'Download all songs';

  @override
  String get libraryMoreAlbumActions => 'More album actions';

  @override
  String get libraryMoreArtistActions => 'More artist actions';

  @override
  String get foldersAddMusicFolder => 'Add music folder';

  @override
  String get foldersLoading => 'Loading folders';

  @override
  String get foldersNone => 'No music folders yet';

  @override
  String get foldersNoneHint =>
      'Add a folder from this device, or connect Jellyfin or Navidrome / Subsonic to browse its folder hierarchy.';

  @override
  String get foldersAddFolder => 'Add folder';

  @override
  String get foldersOnThisDevice => 'On this device';

  @override
  String get foldersManageHint =>
      'Rescan, remove or forget these in Settings ▸ Connections ▸ Local music.';

  @override
  String foldersLoadFailed(String source) {
    return 'Could not load folders from $source.';
  }

  @override
  String get foldersNoneReported => 'No music folders reported';

  @override
  String get audiobooksTitle => 'Audiobooks';

  @override
  String get audiobooksLoading => 'Loading audiobooks';

  @override
  String get audiobooksNoLibraries => 'No audiobook libraries';

  @override
  String get audiobooksNoLibrariesHint =>
      'This account can\'t see a book library on your Audiobookshelf server yet. Add one there, then refresh.';

  @override
  String get audiobooksNoServer => 'No Audiobookshelf server';

  @override
  String get audiobooksNoServerHint =>
      'Connect your self-hosted Audiobookshelf server to browse your audiobooks here.';

  @override
  String get audiobooksSetUp => 'Set up the connection';

  @override
  String get audiobooksNone => 'No audiobooks yet';

  @override
  String get audiobooksNoneHint =>
      'This library is empty. Add books on your Audiobookshelf server and scan it, then refresh.';

  @override
  String audiobooksReadBy(String name) {
    return 'Read by $name';
  }

  @override
  String get audiobooksPageUnreadable =>
      'Nothing on this page could be read. There\'s more in this library, though.';

  @override
  String get audiobooksLoadNext => 'Load the next page';

  @override
  String audiobooksLoadMore(int loaded, int total) {
    return 'Load more ($loaded of $total)';
  }

  @override
  String get providerPlexPinProtected => 'PIN protected';

  @override
  String get providerJellyfinDiagCopied =>
      'Jellyfin diagnostics copied (no password or token).';

  @override
  String get providerJellyfinUnreachable =>
      'Your Jellyfin server can\'t be reached right now, so its tracks are hidden from your library. Nothing was deleted - they come back automatically when the server is reachable again. Downloaded tracks stay playable.';

  @override
  String get providerJellyfinRejected =>
      'Your Jellyfin server rejected this sign-in, so its tracks are hidden from your library. Nothing was deleted - sign in again to restore them. Downloaded tracks stay playable.';

  @override
  String get providerJellyfinName => 'Jellyfin';

  @override
  String get providerJellyfinIntro =>
      'Stream from your own Jellyfin music server, including one behind an HTTPS Cloudflare domain.';

  @override
  String get providerJellyfinCopyDiag => 'Copy Jellyfin diagnostics';

  @override
  String get providerServerUrl => 'Server URL';

  @override
  String get providerServerUrlHint => 'https://music.example.com';

  @override
  String get providerUsername => 'Username';

  @override
  String get providerPassword => 'Password';

  @override
  String get providerShowPassword => 'Show password';

  @override
  String get providerHidePassword => 'Hide password';

  @override
  String get providerTestConnection => 'Test connection';

  @override
  String get providerSignIn => 'Sign in';

  @override
  String get providerConnected => 'Connected';

  @override
  String get providerServerChecking => 'Checking the server…';

  @override
  String get providerServerReachable => 'The server is answering';

  @override
  String get providerServerUnreachable => 'Server unreachable';

  @override
  String get providerServerUnreachableHint =>
      'Is the server turned on, and can this device reach it?';

  @override
  String get providerServerRefused => 'Sign-in refused';

  @override
  String get providerServerRefusedHint =>
      'The server answered but didn\'t accept your sign-in. Sign out and sign in again under Manage.';

  @override
  String get providerServerCheckAgain => 'Check again';

  @override
  String providerSignedInAs(String name) {
    return 'Signed in as $name';
  }

  @override
  String get providerJellyfinOld =>
      'This Jellyfin version is older than Linthra is tested against. Streaming should still work, but is untested.';

  @override
  String get providerJellyfinNew =>
      'This is a newer major version of Jellyfin than Linthra has been tested against. Streaming should still work - please report any issues.';

  @override
  String get providerSyncing => 'Syncing…';

  @override
  String get providerSyncLibrary => 'Sync library';

  @override
  String get providerJellyfinRefresh =>
      'You\'re still signed in, but your Jellyfin session needs refreshing.';

  @override
  String get providerSyncUnfinishedKept =>
      'Connected - the library sync didn\'t finish, but your existing music is still available.';

  @override
  String get providerSyncUnfinished =>
      'Connected, but the library sync didn\'t finish.';

  @override
  String get providerRetrySync => 'Retry sync';

  @override
  String get providerDisconnect => 'Disconnect';

  @override
  String get providerSignOutClear => 'Sign out & clear';

  @override
  String providerJellyfinVersion(String version) {
    return 'Jellyfin $version';
  }

  @override
  String get providerSubsonicLegacyNote =>
      'With legacy sign-in, your password is kept encrypted on this device and sent with every request.';

  @override
  String get providerSubsonicTokenNote =>
      'Your password is never stored - only a derived token is kept.';

  @override
  String get providerSubsonicName => 'Navidrome / Subsonic';

  @override
  String providerSubsonicIntro(String note) {
    return 'Stream from your own Navidrome or other Subsonic-compatible server, including one behind an HTTPS reverse proxy. $note';
  }

  @override
  String get providerSubsonicLegacy => 'Legacy sign-in (https only)';

  @override
  String get providerSubsonicLegacyHint =>
      'For servers that refuse token sign-in, like Nextcloud Music. Sends your password with every request, so use an app password or API key if your server has one.';

  @override
  String get providerCapStreaming => 'Streaming';

  @override
  String get providerCapOffline => 'Offline';

  @override
  String get providerCapCast => 'Cast';

  @override
  String get providerCapFavorites => 'Favorites';

  @override
  String get providerCapPlaylists => 'Playlists';

  @override
  String get providerCapLyrics => 'Lyrics';

  @override
  String get providerSignedInLegacy => 'Signed in with legacy sign-in';

  @override
  String get providerSyncNavidrome => 'Sync Navidrome library';

  @override
  String get providerPlexName => 'Plex';

  @override
  String get providerPlexIntro =>
      'Stream from your own Plex Media Server. Connect with your Plex account, pick your server, and choose which music libraries to play.';

  @override
  String get providerPlexReconnect => 'Reconnect with Plex';

  @override
  String get providerPlexFindingUsers => 'Finding your Plex users…';

  @override
  String get providerPlexFindingServers => 'Finding your Plex Media Servers…';

  @override
  String get providerPlexConnecting => 'Connecting to your Plex server…';

  @override
  String get providerPlexConnect => 'Connect with Plex';

  @override
  String get providerPlexBrowserHint =>
      'Sign in with your Plex account in the browser - no token needed. Linthra never sees your password and stores only the access token Plex grants, encrypted on this device.';

  @override
  String get providerPlexManual => 'Manual setup (advanced)';

  @override
  String get providerPlexManualHint =>
      'Already have an X-Plex-Token? Paste the server address and the token - it is stored encrypted on this device and never shown again.';

  @override
  String get providerPlexToken => 'Plex token';

  @override
  String get providerShowToken => 'Show token';

  @override
  String get providerHideToken => 'Hide token';

  @override
  String get providerConnect => 'Connect';

  @override
  String get providerPlexWaiting => 'Waiting for your Plex sign-in…';

  @override
  String get providerPlexApprove =>
      'Approve Linthra on the Plex sign-in page in your browser, then come back here.';

  @override
  String get providerPlexOpenAgain => 'Open the sign-in page again';

  @override
  String get providerPlexUser => 'Plex user';

  @override
  String get providerPlexChooseUser => 'Choose your Plex user';

  @override
  String get providerPlexChooseUserHint =>
      'Pick the profile to use on this device - only its library is synced, so onboarding stays fast.';

  @override
  String get providerPlexOwner => 'Account owner';

  @override
  String get providerPlexManaged => 'Managed profile';

  @override
  String providerPlexPinTitle(String title) {
    return 'Enter the PIN for $title';
  }

  @override
  String get providerPlexPinHint =>
      'This Plex profile is protected - enter its PIN to switch into it.';

  @override
  String get providerPlexPin => 'Profile PIN';

  @override
  String get providerBack => 'Back';

  @override
  String get providerContinue => 'Continue';

  @override
  String get providerPlexNoServer => 'No Plex Media Server found';

  @override
  String get providerPlexNoServerHint =>
      'You\'re signed in, but this Plex account has no Plex Media Server linked to it yet. Set up your server (or ask its owner to share it with you), then connect again.';

  @override
  String get providerPlexChooseServer => 'Choose your Plex server';

  @override
  String get providerPlexChooseServerHint =>
      'Your account can reach more than one server - pick the one with your music.';

  @override
  String providerPlexServerVersion(String version) {
    return 'Plex Media Server $version';
  }

  @override
  String get providerPlexServerName => 'Plex Media Server';

  @override
  String get providerPlexShared => 'Shared with you';

  @override
  String get providerPlexLibraries => 'Music libraries';

  @override
  String get providerRefreshLibraries => 'Refresh libraries';

  @override
  String get providerPlexLibrariesHint =>
      'Choose which Plex music libraries Linthra plays from.';

  @override
  String get providerPlexLoadingLibraries => 'Loading music libraries…';

  @override
  String get providerPlexLibrariesNotLoaded =>
      'Your music libraries haven\'t loaded yet.';

  @override
  String get providerTryAgain => 'Try again';

  @override
  String get providerPlexNoLibraries =>
      'No music libraries found on this server. Create a music library in Plex, then refresh.';

  @override
  String get providerRefresh => 'Refresh';

  @override
  String get providerPlexNoneSelected =>
      'No libraries selected yet - select at least one to play its music.';

  @override
  String get providerScanning => 'Scanning…';

  @override
  String get providerSaving => 'Saving…';

  @override
  String get providerSyncPlex => 'Sync Plex library';

  @override
  String get providerPlexDisconnect => 'Disconnect Plex';

  @override
  String get providerAbsName => 'Audiobookshelf';

  @override
  String get providerAbsIntro =>
      'Connect your self-hosted Audiobookshelf server to browse your audiobooks. Your password is never stored - only the sign-in token the server returns is kept, in encrypted storage. This connection is separate from your music sources.';

  @override
  String get providerAbsUrlHint => 'https://audiobooks.example.com';

  @override
  String providerAbsServerVersion(String version) {
    return 'Server $version';
  }

  @override
  String get providerLoadingLibraries => 'Loading libraries…';

  @override
  String get providerLoadingYourLibraries => 'Loading your libraries…';

  @override
  String get providerAbsNoLibraries =>
      'No libraries yet. Add one on your Audiobookshelf server, then refresh.';

  @override
  String get providerAbsSignInHint =>
      'Sign in to browse your self-hosted audiobooks.';

  @override
  String get providerNotConnected => 'Not connected';

  @override
  String get providerBrowse => 'Browse';

  @override
  String get providerManage => 'Manage';

  @override
  String get providerJellyfinSignInHint =>
      'Sign in to stream your Jellyfin library.';

  @override
  String get providerSyncingYourLibrary => 'Syncing your library…';

  @override
  String get providerSyncNow => 'Sync now';

  @override
  String get providerSubsonicSignInHint =>
      'Sign in to stream your Navidrome / Subsonic library.';

  @override
  String get providerPlexSignInHint =>
      'Connect your Plex account to stream your music.';

  @override
  String get providerScanningLibraries => 'Scanning your libraries…';

  @override
  String get providerSavingLibraries => 'Saving your libraries…';

  @override
  String get providerLocalAll => 'All music on this device';

  @override
  String get providerLocalNoFolder => 'No folder selected';

  @override
  String get providerLocalPick =>
      'Pick a folder on this device to play your own music.';

  @override
  String get providerLocalAccessOff => 'Device music access off';

  @override
  String get providerLocalFolderOffline => 'A folder is offline';

  @override
  String get providerLocalAccessLost => 'Folder access lost';

  @override
  String get providerLocalSelected => 'Device music selected';

  @override
  String get providerLocalFoldersSelected => 'Folders selected';

  @override
  String get providerLocalFolderSelected => 'Folder selected';

  @override
  String get providerLocalName => 'Local music';

  @override
  String get providerRescan => 'Rescan';

  @override
  String get providerRescanning => 'Rescanning…';

  @override
  String get providerSelectFolder => 'Select a folder';

  @override
  String get providerAutomatic => 'Automatic';

  @override
  String get providerAutomaticHint =>
      'Use the server you most recently signed into.';

  @override
  String get providerPreferLocal =>
      'Prefer a copy on this device when one exists.';

  @override
  String get providerDefaultSource => 'Default source';

  @override
  String get providerDefaultSourceHint =>
      'When the same song is available from more than one place, play it from this source. If that source does not have the song, Linthra uses another available copy.';

  @override
  String get foldersBack => 'Back to previous folder';

  @override
  String get foldersOpenFailed => 'Could not open this folder.';

  @override
  String get foldersEmpty => 'This folder is empty';

  @override
  String get foldersEmptyHint =>
      'No child folders or playable songs were found.';

  @override
  String get commonTryAgain => 'Try again';

  @override
  String libraryRemoveOneQuestion(String title) {
    return 'Remove “$title” from Linthra? This will not delete the original file or server item.';
  }

  @override
  String libraryRemoveManyQuestion(int count) {
    return 'Remove $count songs from Linthra? This will not delete the original files or server items.';
  }

  @override
  String get commonRemove => 'Remove';

  @override
  String libraryRemovedOne(String title) {
    return 'Removed “$title” from Linthra.';
  }

  @override
  String libraryRemovedMany(int count) {
    return 'Removed $count songs from Linthra.';
  }

  @override
  String get libraryRemoveOfflineCopy => 'Remove offline copy';

  @override
  String libraryRemoveOfflineOneQuestion(String title) {
    return 'Remove offline copy of “$title”? You can still stream it if your server is available.';
  }

  @override
  String libraryRemoveOfflineManyQuestion(int count) {
    return 'Remove offline copies for $count songs?';
  }

  @override
  String libraryRemovedOffline(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Removed offline copies for $count songs.',
      one: 'Removed offline copy for 1 song.',
    );
    return '$_temp0';
  }

  @override
  String libraryRemovedOfflineFailed(int count) {
    return ' $count failed.';
  }

  @override
  String libraryRemovedOfflineSkipped(int count) {
    return ' $count skipped (currently playing).';
  }

  @override
  String alphabetJumpSymbol(String kind) {
    String _temp0 = intl.Intl.selectLogic(
      kind,
      {
        'artists': 'Jump to artists starting with a number or symbol',
        'albums': 'Jump to albums starting with a number or symbol',
        'other': 'Jump to songs starting with a number or symbol',
      },
    );
    return '$_temp0';
  }

  @override
  String get alphabetJumpNoAlbum => 'Jump to songs with no album';

  @override
  String get alphabetJumpNoArtist => 'Jump to songs with no artist';

  @override
  String alphabetJumpTo(String letter) {
    return 'Jump to $letter';
  }

  @override
  String get libraryPlayNext => 'Play next';

  @override
  String get libraryAddToQueue => 'Add to queue';

  @override
  String get libraryMoreActions => 'More actions';

  @override
  String get libraryAddToFavorites => 'Add to favorites';

  @override
  String get libraryDownloadOffline => 'Download for offline';

  @override
  String get libraryCancelDownload => 'Cancel download';

  @override
  String get libraryRetryDownload => 'Retry download';

  @override
  String get libraryShowAlbum => 'Show album';

  @override
  String get libraryShowArtist => 'Show artist';

  @override
  String get localRootSelectAgain => 'Select folder again';

  @override
  String get localRootEmptyOnPurpose => 'It\'s empty on purpose';

  @override
  String get localRootRemoveFolder => 'Remove folder';

  @override
  String get localRootRemoveHint =>
      'Removing a folder only takes it out of Linthra. Your files are never deleted.';

  @override
  String get trackStatusQueued => 'Queued';

  @override
  String get trackStatusDownloading => 'Downloading';

  @override
  String get trackStatusDownloadFailed => 'Download failed';

  @override
  String get trackStatusDownloaded => 'Downloaded';

  @override
  String get trackStatusCached => 'Cached for offline play';

  @override
  String get trackStatusOfflineCopy => 'Playing from offline copy';

  @override
  String get sortTitleAsc => 'Title (A to Z)';

  @override
  String get sortTitleDesc => 'Title (Z to A)';

  @override
  String get sortArtistAsc => 'Artist (A to Z)';

  @override
  String get sortArtistDesc => 'Artist (Z to A)';

  @override
  String get sortAlbumAsc => 'Album (A to Z)';

  @override
  String get sortAlbumDesc => 'Album (Z to A)';

  @override
  String get sortNewest => 'Date added (newest first)';

  @override
  String get sortOldest => 'Date added (oldest first)';

  @override
  String get sortSongs => 'Sort songs';

  @override
  String get localScanFailed => 'Last scan couldn\'t finish';

  @override
  String localScanAdded(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Last scan: $count tracks added',
      one: 'Last scan: 1 track added',
    );
    return '$_temp0';
  }

  @override
  String get localScanNoMusic => 'Last scan: no music on this device';

  @override
  String get localScanNoTracks => 'Last scan: no tracks found';

  @override
  String localCountFoldersRead(int read, int scanned) {
    return '$read/$scanned folders read';
  }

  @override
  String localCountFolders(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count folders',
      one: '1 folder',
    );
    return '$_temp0';
  }

  @override
  String localCountFiles(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count files',
      one: '1 file',
    );
    return '$_temp0';
  }

  @override
  String localCountAudio(int count) {
    return '$count audio';
  }

  @override
  String localCountSkipped(int count) {
    return '$count skipped';
  }

  @override
  String localCountUnreadable(int count) {
    return '$count unreadable';
  }

  @override
  String localCountBadNames(int count) {
    return '$count with unreadable names';
  }

  @override
  String localHintPartial(int down, int total) {
    String _temp0 = intl.Intl.pluralLogic(
      down,
      locale: localeName,
      other: '$down of $total folders couldn\'t be read.',
      one: '1 of $total folders couldn\'t be read.',
    );
    return '$_temp0 Their music stays in your library - reconnect the drive or select the folder again, then rescan.';
  }

  @override
  String localHintBadNames(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          '$count files or folders have names that aren\'t valid UTF-8, often from an old Windows copy or a share mounted without UTF-8, so Linthra can\'t open them. Renaming them makes the music show up.',
      one:
          '1 file or folder has a name that isn\'t valid UTF-8, often from an old Windows copy or a share mounted without UTF-8, so Linthra can\'t open it. Renaming it makes the music show up.',
    );
    return '$_temp0';
  }

  @override
  String get localHintPermissionOff =>
      'Device music access is off. Re-enable it in Android settings or select a folder instead.';

  @override
  String get localHintMediaStoreFailed =>
      'Linthra couldn\'t read Android\'s shared music library. Try scanning this device again. Your indexed music stays as it is.';

  @override
  String get localHintMediaStoreEmpty =>
      'Android\'s music library reported no audio on this device. Music added since the last scan shows up after another scan.';

  @override
  String localHintUnreadable(String note, String chooser) {
    return 'Linthra couldn\'t read this folder$note. Select it again with $chooser to restore access.';
  }

  @override
  String get localHintSdCards => ' - common with SD cards';

  @override
  String localHintNoAudio(String chooser) {
    return 'This folder doesn\'t seem to contain audio Linthra recognizes. Check that it has supported audio files (like MP3, M4A, FLAC, or OGG), or select the folder again with $chooser.';
  }

  @override
  String get localChooserAndroid => 'Android\'s folder chooser';

  @override
  String get localChooserSystem => 'the system folder chooser';

  @override
  String get localNoSource => 'No local music source selected yet.';

  @override
  String get localBlurbAndroid =>
      'Choose all music on this device for device-wide MediaStore access, or select folders for narrower Android folder access. Android 13+ uses the Music and audio permission; Android 12 and older use the legacy shared-storage read permission. Linthra never requests All files access.';

  @override
  String get localBlurbDesktop =>
      'Play music from folders on this computer or on external drives. Add as many as you like - they are scanned together as one library. Linthra reads only the folders you choose in the system file chooser: it needs no broad filesystem permission, and your files are never moved or copied.';

  @override
  String get localPrivacy => 'Privacy & permissions';

  @override
  String localAccessLine(String status) {
    return 'Device music access: $status';
  }

  @override
  String get localAndroidSettings => 'Android settings';

  @override
  String get localRefreshStatus => 'Refresh status';

  @override
  String get localPermAllowed => 'Allowed';

  @override
  String get localPermDenied => 'Denied';

  @override
  String get localPermNotRequested => 'Not requested';

  @override
  String get localPermUnavailable => 'Unavailable';

  @override
  String get localPermChecking => 'Checking…';

  @override
  String get localAccessMediaStore =>
      'Local library mode: all device music through Android MediaStore. Android 13+ exposes Music and audio; older Android versions use the legacy shared-storage read permission for this device-wide mode. Revoking that access stops this scan.';

  @override
  String get localAccessSaf =>
      'Selected folder: targeted Storage Access Framework grant. This folder grant may not appear as a normal Android runtime permission.';

  @override
  String get localAccessNote =>
      'Device-wide access is requested only if you choose All music on this device. Folder access stays targeted and separate.';

  @override
  String get localRemoveFolder => 'Remove this folder';

  @override
  String get localAddFolder => 'Add a folder';

  @override
  String get localUseFolder => 'Use a folder';

  @override
  String get localChangeFolder => 'Change folder';

  @override
  String get localForget => 'Forget local music';

  @override
  String get bugIntro =>
      'Linthra can build a safe diagnostic report to help fix bugs. It is generated on your device - review it before sharing, then copy it or open a prefilled GitHub issue.';

  @override
  String get bugCopiedReview => 'Bug report copied. Review it before sharing.';

  @override
  String get bugCopiedPaste =>
      'Bug report copied - paste it into an email, chat, or issue.';

  @override
  String get bugOpeningIssue =>
      'Opening a prefilled issue - review and submit it yourself.';

  @override
  String get bugBrowserFailed =>
      'Couldn\'t open the browser - issue link copied instead.';

  @override
  String get bugSaveDialog => 'Save bug report';

  @override
  String diagSavedTo(String path) {
    return 'Saved to $path.';
  }

  @override
  String get bugSaveFailed => 'Couldn\'t save the report. Try Copy instead.';

  @override
  String get bugBuilding => 'Building report';

  @override
  String get bugGatherFailed =>
      'Couldn\'t gather diagnostics right now. You can still open an issue from the project README.';

  @override
  String get bugSafeReport =>
      'Linthra can generate a safe diagnostic report to help fix bugs.';

  @override
  String get bugSummary => 'Summary';

  @override
  String get bugSummaryHint => 'A one-line summary of the problem';

  @override
  String get bugWhatHappened => 'What happened';

  @override
  String get bugWhatHappenedHint => 'What did you do, and what went wrong?';

  @override
  String get bugSteps => 'Steps to reproduce';

  @override
  String get bugExpected => 'Expected behavior';

  @override
  String get bugExpectedHint => 'What did you expect to happen?';

  @override
  String get bugOpenIssue => 'Open GitHub issue';

  @override
  String get bugCopy => 'Copy bug report';

  @override
  String get bugShare => 'Share bug report';

  @override
  String get bugSaveFile => 'Save report file';

  @override
  String get bugOnDevice =>
      'The report is generated on your device. Review it before sharing - nothing is sent anywhere automatically.';

  @override
  String get bugIncludePlayback => 'Include playback state';

  @override
  String get bugIncludePlaybackHint =>
      'Output, status, and a hashed track tag.';

  @override
  String get bugIncludeCache => 'Include cache state';

  @override
  String get bugIncludeCacheHint =>
      'How much offline cache is used of the limit.';

  @override
  String get bugIncludeEvents => 'Include recent app events';

  @override
  String get bugIncludeEventsHint =>
      'The last few secret-free app events (lifecycle, playback).';

  @override
  String get bugNoEvents => 'No recent events recorded yet.';

  @override
  String get bugPreview => 'Preview';

  @override
  String get bugPreviewHint =>
      'This is exactly what will be copied, saved, or prefilled.';

  @override
  String get diagCopied =>
      'Diagnostics copied (no passwords, tokens, or URLs).';

  @override
  String get diagSaveDialog => 'Save diagnostics';

  @override
  String get diagSaveFailed => 'Couldn\'t save diagnostics. Try Copy instead.';

  @override
  String get diagTitle => 'Diagnostics';

  @override
  String get diagIntro =>
      'Copy a safe snapshot of the app to paste into a bug report. It never includes your password, tokens, or full server URLs - just versions, connection state, server host, counts, and feature status.';

  @override
  String get diagCopy => 'Copy diagnostics';

  @override
  String get linuxDiagReadFailed =>
      'Couldn\'t read the playback backend just now.';

  @override
  String get linuxDiagCopied =>
      'Playback diagnostics copied (no URLs, tokens or device names).';

  @override
  String get linuxDiagTitle => 'Linux playback';

  @override
  String get linuxDiagIntro =>
      'What Linthra is playing through on this machine: the backend, libmpv, the selected output and anything that has been failing. It carries no stream URLs, tokens, headers or device names - only the audio subsystem and the kind of output.';

  @override
  String get linuxDiagCopy => 'Copy playback report';

  @override
  String get linuxDiagShow => 'Show report';

  @override
  String get sortAlbums => 'Sort albums';

  @override
  String get searchKindArtist => 'Artist';

  @override
  String get searchKindAlbum => 'Album';

  @override
  String get searchQuick => 'Quick search';

  @override
  String get searchHintAll => 'Search songs, albums, artists, playlists';

  @override
  String get searchClear => 'Clear search';

  @override
  String get searchLoadingLibrary => 'Loading your library…';

  @override
  String get searchReadySoon => 'Search will be ready in a moment.';

  @override
  String get searchYourLibrary => 'Search your library';

  @override
  String get searchScope => 'Songs, albums, artists and playlists.';

  @override
  String get searchSearching => 'Searching…';

  @override
  String get searchPartialTitle => 'Some of your library could not be loaded';

  @override
  String get searchPartialMessage =>
      'Search results are incomplete until it loads again.';

  @override
  String searchNoResultsFor(String query) {
    return 'No results for “$query”';
  }

  @override
  String get searchTryFewer => 'Try fewer words, or part of a name.';

  @override
  String get searchKeyboardHint => '↑ ↓ to move · Enter to open · Esc to close';

  @override
  String get searchHintLibrary => 'Search songs, albums, artists';

  @override
  String librarySyncingOne(String source) {
    return 'Your $source library is syncing';
  }

  @override
  String get librarySyncingMany => 'Your libraries are syncing';

  @override
  String get localRootMediaOffTitle => 'Device music access is off';

  @override
  String get localRootMediaOffExplanation =>
      'Linthra can no longer read this device\'s music library. The music it already indexed stays in your library.';

  @override
  String get localRootMediaOffGuidance =>
      'Re-enable music access in Android settings, then retry. You can use a folder instead at any time.';

  @override
  String get localRootMediaErrorTitle => 'Device music can\'t be read';

  @override
  String get localRootMediaErrorExplanation =>
      'Linthra couldn\'t read this device\'s music library, and Android didn\'t say why. The music it already indexed stays in your library.';

  @override
  String get localRootMediaErrorGuidance =>
      'Retry. You can select a folder instead at any time.';

  @override
  String get localRootRevokedTitle => 'Folder access was revoked';

  @override
  String get localRootRevokedExplanation =>
      'Linthra no longer has permission to read this folder. Its music stays in your library.';

  @override
  String get localRootRevokedGuidance =>
      'Select the folder again with the system folder chooser to restore access.';

  @override
  String get localRootMissingTitle => 'Folder not found';

  @override
  String get localRootMissingExplanation =>
      'Linthra can\'t find this folder any more. The drive may be disconnected, or the folder may have been moved, renamed or deleted. Its music stays in your library either way.';

  @override
  String get localRootMissingGuidance =>
      'Reconnect the drive and retry, or select the folder again if the music moved.';

  @override
  String get localRootDeniedTitle => 'Permission denied';

  @override
  String get localRootDeniedExplanation =>
      'This folder is still there, but Linthra isn\'t allowed to read it. Its permissions may have changed, or the access Linthra was given was withdrawn. Its music stays in your library.';

  @override
  String get localRootDeniedGuidance =>
      'Check the folder\'s permissions and retry, or select the folder again to grant access.';

  @override
  String get localRootUnavailableTitle => 'Storage isn\'t responding';

  @override
  String get localRootUnavailableExplanation =>
      'The drive or network share this folder lives on isn\'t responding right now. Nothing about your setup changed, and its music stays in your library.';

  @override
  String get localRootUnavailableGuidance =>
      'Reconnect it, or wait for it to come back: Linthra retries on its own and picks the folder up as soon as it answers.';

  @override
  String get localRootUnknownTitle => 'Folder can\'t be read';

  @override
  String get localRootUnknownExplanation =>
      'Linthra couldn\'t read this folder, and the system didn\'t say why. Its music stays in your library.';

  @override
  String get localRootUnknownGuidance =>
      'Retry, or select the folder again to restore access.';

  @override
  String get localRootEmptyTitle => 'Folder is empty';

  @override
  String get localRootEmptyExplanation =>
      'This folder is there but empty, though your library has music from it. If it\'s a drive or network share, it may not be mounted. Its music stays in your library.';

  @override
  String get localRootEmptyGuidance =>
      'Mount the drive or share and Linthra picks the folder up on its own. If you emptied it on purpose, say so to take its music out of your library.';

  @override
  String get libraryScanFailed =>
      'Couldn\'t scan that folder. Try selecting it again, or pick a different folder.';

  @override
  String get libraryOpenFailed =>
      'Couldn\'t open your music library. Try again, or rescan your music folder.';

  @override
  String get languageSystemDefault => 'System default';

  @override
  String get languageSystemDefaultDescription =>
      'Uses your device language when Linthra has it, English otherwise.';

  @override
  String get languageTranslationNote =>
      'Translations are still in progress. Anything not translated yet is shown in English.';

  @override
  String get languageRestartNotice =>
      'Close Linthra completely and open it again to apply the new language.';

  @override
  String get sourceStatusConnected => 'Connected';

  @override
  String get sourceStatusChecking => 'Checking';

  @override
  String get sourceStatusUnreachable => 'Unreachable';

  @override
  String get sourceStatusSignInNeeded => 'Sign-in needed';

  @override
  String sourceStatusConnectedDescription(String source) {
    return '$source connected';
  }

  @override
  String sourceStatusCheckingDescription(String source) {
    return 'Checking $source';
  }

  @override
  String sourceStatusUnreachableDescription(String source) {
    return '$source unavailable';
  }

  @override
  String sourceStatusSignInNeededDescription(String source) {
    return '$source sign-in needed';
  }

  @override
  String get sourceStatusOpenConnectionsHint => 'Opens connection settings';

  @override
  String get playerNowPlaying => 'Now Playing';

  @override
  String get playerClose => 'Close';

  @override
  String get shortcutPlayPause => 'Play / pause';

  @override
  String get shortcutPlayPauseHint => 'Start or pause whatever is loaded.';

  @override
  String get shortcutNext => 'Next track';

  @override
  String get shortcutNextHint => 'Skip to the next track in the queue.';

  @override
  String get shortcutPrevious => 'Previous track';

  @override
  String get shortcutPreviousHint => 'Go back to the previous track.';

  @override
  String get shortcutSearch => 'Search';

  @override
  String get shortcutSearchHint => 'Open quick search.';

  @override
  String get shortcutLibrary => 'Library';

  @override
  String get shortcutLibraryHint => 'Go to the Library tab.';

  @override
  String get shortcutQueue => 'Queue';

  @override
  String get shortcutQueueHint => 'Show or hide what is up next.';

  @override
  String get shortcutNowPlaying => 'Now Playing';

  @override
  String get shortcutNowPlayingHint => 'Open the full-screen player.';

  @override
  String get shortcutHelp => 'Shortcut help';

  @override
  String get shortcutHelpHint => 'Show every shortcut and what it is bound to.';

  @override
  String get shortcutGroupPlayback => 'Playback';

  @override
  String get shortcutGroupNavigation => 'Navigation';

  @override
  String get shortcutGroupLibrary => 'Library';

  @override
  String get shortcutGroupHelp => 'Help';

  @override
  String get shortcutsTitle => 'Keyboard shortcuts';

  @override
  String get shortcutsMediaKeys =>
      'Media keys are handled by your desktop, so they are not listed here.';

  @override
  String get shortcutsShowAll => 'Show all shortcuts';

  @override
  String get meteredTitleDesktop => 'Metered connections';

  @override
  String get meteredTitleMobile => 'Wi-Fi & mobile data';

  @override
  String get meteredIntroDesktop =>
      'Choose how Linthra uses connections your system marks as metered, such as a phone hotspot. Offline and unknown connections remain protected.';

  @override
  String get meteredIntroMobile =>
      'Choose how Linthra uses metered networks such as LTE, 5G, or a metered Wi-Fi hotspot. Offline and unknown connections remain protected.';

  @override
  String get meteredSettingDesktop => 'Downloads on metered connections';

  @override
  String get meteredSettingMobile => 'Mobile data usage';

  @override
  String get meteredWifiOnlyDesktop => 'Unmetered only';

  @override
  String get meteredWifiOnlyMobile => 'Wi-Fi only';

  @override
  String get meteredSaveData => 'Save data';

  @override
  String get meteredUnlimitedDesktop => 'Unlimited';

  @override
  String get meteredUnlimitedMobile => 'Unlimited plan';

  @override
  String get meteredWifiOnlyHintDesktop =>
      'Downloads and smart pre-cache wait for an unmetered connection.';

  @override
  String get meteredWifiOnlyHintMobile =>
      'Downloads and smart pre-cache wait for an unmetered network.';

  @override
  String get meteredSaveDataHintDesktop =>
      'Manual downloads may use a metered connection. Smart pre-cache is paused.';

  @override
  String get meteredSaveDataHintMobile =>
      'Manual downloads may use mobile data. Smart pre-cache is paused.';

  @override
  String get meteredUnlimitedHintDesktop =>
      'Downloads and smart pre-cache may use a metered connection.';

  @override
  String get meteredUnlimitedHintMobile =>
      'Downloads and smart pre-cache may use mobile data.';

  @override
  String get colorViolet => 'Violet';

  @override
  String get colorOrange => 'Orange';

  @override
  String get colorCyan => 'Cyan';

  @override
  String get colorBlue => 'Blue';

  @override
  String get colorTeal => 'Teal';

  @override
  String get colorGreen => 'Green';

  @override
  String get colorGold => 'Gold';

  @override
  String get colorPink => 'Pink';

  @override
  String get colorRed => 'Red';

  @override
  String get colorWhite => 'White';

  @override
  String get themeModeSystem => 'System';

  @override
  String get themeModeLight => 'Light';

  @override
  String get themeModeDark => 'Dark';

  @override
  String get iconClassic => 'Classic';

  @override
  String get iconClassicHint =>
      'Linthra\'s signature violet-to-orange equalizer.';

  @override
  String get iconNeon => 'Neon';

  @override
  String get iconNeonHint => 'High-energy violet into electric cyan.';

  @override
  String get iconGold => 'Gold';

  @override
  String get iconGoldHint => 'A black-and-gold treatment of the mark.';

  @override
  String get iconBlackWhite => 'Black & White';

  @override
  String get iconBlackWhiteHint =>
      'Strictly black and white - pure, high-contrast, minimal.';

  @override
  String get customThemeIntro =>
      'Choose separate colors for Linthra’s identity and playback accent. This changes appearance only - never music features.';

  @override
  String get customThemeUse => 'Use custom palette';

  @override
  String get customThemeUseHint =>
      'Override the colors selected by the app icon theme.';

  @override
  String get customThemeIdentity => 'Identity color';

  @override
  String get customThemeAccent => 'Playback accent';

  @override
  String get customThemeReset => 'Reset colors';

  @override
  String get customThemeBadgeIncluded => 'Included';

  @override
  String get customThemeBadgeSponsor => 'GitHub Sponsor';

  @override
  String get customThemeBadgeMonthly => 'Monthly sponsor';

  @override
  String get customThemeTitle => 'Custom color palette';

  @override
  String get customThemeLocked =>
      'Custom colors unlock for active monthly GitHub Sponsors. Every built-in icon theme and every core music feature remain free.';

  @override
  String get customThemeSponsor => 'Sponsor monthly on GitHub';

  @override
  String get customThemeChecking => 'Checking GitHub…';

  @override
  String get customThemeUnlocked =>
      'GitHub Sponsor verified. Custom colors unlocked.';

  @override
  String get customThemeVerified => 'GitHub Sponsor verified';

  @override
  String get customThemeActive => 'Monthly sponsorship is active.';

  @override
  String customThemeConnectedAs(String login) {
    return 'Connected as @$login.';
  }

  @override
  String get customThemeDisconnect => 'Disconnect';

  @override
  String get playerNothingPlayingTitle => 'Nothing playing';

  @override
  String get playerNothingPlayingMessage => 'Pick a track to start listening.';

  @override
  String get playerPlay => 'Play';

  @override
  String get playerPause => 'Pause';

  @override
  String get playerPrevious => 'Previous';

  @override
  String get playerNext => 'Next';

  @override
  String get playerBuffering => 'Buffering';

  @override
  String get playerBufferingHint => 'Buffering…';

  @override
  String get playerReconnecting => 'Reconnecting…';

  @override
  String get playerShuffle => 'Shuffle';

  @override
  String get playerShuffleOn => 'Shuffle on';

  @override
  String get playerRepeatOff => 'Repeat';

  @override
  String get playerRepeatAll => 'Repeat all';

  @override
  String get playerRepeatOne => 'Repeat one';

  @override
  String get playerFavorite => 'Favorite';

  @override
  String get playerRemoveFavorite => 'Remove from favorites';

  @override
  String get playerAddToPlaylist => 'Add to playlist';

  @override
  String get playerQueue => 'Queue';

  @override
  String get playerShowQueue => 'Show queue';

  @override
  String get playerHideQueue => 'Hide queue';

  @override
  String get playerLyrics => 'Lyrics';

  @override
  String get playerHideLyrics => 'Hide lyrics';

  @override
  String get playerSleepTimer => 'Sleep timer';

  @override
  String get playerSleepTimerOn => 'Sleep timer (on)';

  @override
  String get playerMute => 'Mute';

  @override
  String get playerUnmute => 'Unmute';

  @override
  String get playerVolume => 'Volume';

  @override
  String playerVolumePercent(int percent) {
    return '$percent%';
  }

  @override
  String get playerCasting => 'Casting';

  @override
  String playerCastingTo(String device) {
    return 'Casting to $device';
  }

  @override
  String get playerPosition => 'Playback position';

  @override
  String playerPositionOf(String position, String duration) {
    return '$position of $duration';
  }

  @override
  String get playerPositionUnknown => 'Unknown';

  @override
  String get castTitle => 'Cast';

  @override
  String get castNotAvailableHere => 'Casting isn\'t available here';

  @override
  String get castNeedsMobile =>
      'Streaming to Chromecast needs Android or iOS. The control is here; pick a device on a supported platform to cast.';

  @override
  String get castSameWifi =>
      'Make sure a cast device is on the same Wi-Fi network.';

  @override
  String get castSearchAgain => 'Search again';

  @override
  String castConnectingTo(String device) {
    return 'Connecting to $device…';
  }

  @override
  String get castSearching => 'Searching for devices…';

  @override
  String get castNoDevicesFound => 'No devices found';

  @override
  String get castForgetDeviceQuestion => 'Forget this device?';

  @override
  String castForgetDeviceBody(String device) {
    return 'Linthra will stop checking that $device is the same device it cast to before, and will trust whichever device answers to that name next time. Do this if you replaced it.';
  }

  @override
  String get commonCancel => 'Cancel';

  @override
  String get playlistNotFound => 'Playlist not found';

  @override
  String get playlistMaybeDeleted => 'It may have been deleted.';

  @override
  String get playlistActions => 'Playlist actions';

  @override
  String get playlistRename => 'Rename';

  @override
  String get playlistDownloadAll => 'Download all';

  @override
  String get playlistDelete => 'Delete playlist';

  @override
  String get playlistLoading => 'Loading playlist';

  @override
  String get playlistLoadFailed => 'Couldn\'t load this playlist';

  @override
  String get commonTryAgainInAMoment => 'Try again in a moment.';

  @override
  String get playlistNoSongs => 'No songs yet';

  @override
  String playlistMissingSongs(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count songs are no longer in your library.',
      one: '1 song is no longer in your library.',
    );
    return '$_temp0';
  }

  @override
  String get playlistAddSongsHint =>
      'Add songs from your library or the Now Playing screen.';

  @override
  String get playlistTrackActions => 'Track actions';

  @override
  String get playlistAddToFavorites => 'Add to favorites';

  @override
  String get playlistPlayNext => 'Play next';

  @override
  String get playlistAddToQueue => 'Add to queue';

  @override
  String get playlistRemoveFrom => 'Remove from playlist';

  @override
  String get playlistCancelSelection => 'Cancel selection';

  @override
  String get playlistRemoveOfflineCopies => 'Remove offline copies';

  @override
  String get playlistRemoveFromLinthra => 'Remove from Linthra';

  @override
  String playlistDeleteQuestion(String name) {
    return 'Delete playlist “$name”? This removes the playlist from Linthra. Synced playlists may also be removed from the server if sync is enabled.';
  }

  @override
  String get playlistDeleteConfirm => 'Delete';

  @override
  String playlistRemovedOne(String title) {
    return 'Removed “$title” from playlist.';
  }

  @override
  String get playlistUndo => 'Undo';

  @override
  String playlistRemoveOneQuestion(String title) {
    return 'Remove “$title” from this playlist?';
  }

  @override
  String playlistRemoveManyQuestion(int count) {
    return 'Remove $count songs from this playlist?';
  }

  @override
  String get playlistRemoveConfirm => 'Remove';

  @override
  String get playlistRemovedSingle => 'Removed 1 song from playlist.';

  @override
  String playlistRemovedMany(int count) {
    return 'Removed $count songs from playlist.';
  }

  @override
  String get playlistNew => 'New playlist';

  @override
  String get favoritesTitle => 'Favorites';

  @override
  String get mixFavoritesDescription => 'Tracks you’ve liked';

  @override
  String get mixesTitle => 'Smart mixes';

  @override
  String get mixesMadeByLinthra => 'Made by Linthra';

  @override
  String get playlistsLoading => 'Loading playlists';

  @override
  String get playlistsNone => 'No playlists yet';

  @override
  String get playlistsNoneSynced =>
      'Create one with “New playlist”. Your server playlists appear here after you sync your library.';

  @override
  String get playlistsNoneLocal =>
      'Create one with “New playlist”, or sign in to Jellyfin or Navidrome in Settings to import your server playlists.';

  @override
  String get playlistsLoadFailed => 'Couldn\'t load your playlists';

  @override
  String playlistAddManyTitle(int count) {
    return 'Add $count songs to playlist';
  }

  @override
  String get playlistsCreateToAdd => 'Create one to start adding songs.';

  @override
  String get playlistCreate => 'Create';

  @override
  String get playlistRenameTitle => 'Rename playlist';

  @override
  String get playlistSave => 'Save';

  @override
  String get playlistName => 'Name';

  @override
  String get playlistNameHint => 'My playlist';

  @override
  String get playlistDescription => 'Description (optional)';

  @override
  String playlistSyncWith(String server) {
    return 'Sync with $server';
  }

  @override
  String get playlistSyncWithHint => 'Create this playlist on your server too.';

  @override
  String get playlistSyncTo => 'Sync to';

  @override
  String get playlistDeviceOnly => 'On this device only';

  @override
  String get favoritesLoading => 'Loading favorites';

  @override
  String get favoritesNone => 'No favorites yet';

  @override
  String get favoritesNoneHint => 'Use the heart on a track to add it here.';

  @override
  String get favoritesLoadFailed => 'Couldn\'t load your favorites';

  @override
  String get mixNotFound => 'Mix not found';

  @override
  String get mixNoLongerAvailable => 'This smart mix is no longer available.';

  @override
  String get mixLoadingTracks => 'Loading tracks';

  @override
  String get mixBuildFailed => 'Couldn\'t build this mix';

  @override
  String get mixEmpty => 'Nothing here yet';

  @override
  String get mixesLoading => 'Loading smart mixes';

  @override
  String get mixesBuildFailed => 'Couldn\'t build your mixes';

  @override
  String playlistOnlyServerTracks(String server, String name) {
    return 'Only $server tracks can be added to $name.';
  }

  @override
  String playlistAlreadyHasOne(String name) {
    return 'That song\'s already in $name.';
  }

  @override
  String playlistAlreadyHasMany(String name) {
    return 'Those songs are already in $name.';
  }

  @override
  String playlistAddedOne(String name) {
    return 'Added to $name.';
  }

  @override
  String playlistAddedMany(int count, String name) {
    return 'Added $count songs to $name.';
  }

  @override
  String playlistAddedWithSkipped(String base, int count) {
    return '$base $count skipped (already added or not supported).';
  }

  @override
  String playlistSongCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count songs',
      one: '1 song',
    );
    return '$_temp0';
  }

  @override
  String get playlistSyncFailed => 'Sync failed';

  @override
  String get mixRecentlyAddedTitle => 'Recently added';

  @override
  String get mixRecentlyAddedDescription => 'New in your library';

  @override
  String get mixRecentlyAddedEmptyHint =>
      'Add a music folder or sync a server to fill your library.';

  @override
  String get mixRecentlyPlayedTitle => 'Recently played';

  @override
  String get mixRecentlyPlayedDescription => 'Jump back in';

  @override
  String get mixRecentlyPlayedEmptyHint =>
      'Play some music and it’ll show up here.';

  @override
  String get mixMostPlayedTitle => 'Most played';

  @override
  String get mixMostPlayedDescription => 'The songs you reach for';

  @override
  String get mixMostPlayedEmptyHint =>
      'Your most-played tracks appear here as you listen.';

  @override
  String get mixFavoritesTitle => 'Favorites';

  @override
  String get mixFavoritesEmptyHint =>
      'Use the heart on a track to add it here.';

  @override
  String get mixDownloadedTitle => 'Downloaded';

  @override
  String get mixDownloadedDescription => 'Available offline';

  @override
  String get mixDownloadedEmptyHint =>
      'Download tracks for offline and they’ll appear here.';

  @override
  String get mixRandomTitle => 'Random mix';

  @override
  String get mixRandomDescription => 'A fresh shuffle every time';

  @override
  String get mixRandomEmptyHint =>
      'Add some music and Linthra will shuffle up a mix.';

  @override
  String get mixNeverPlayedTitle => 'Never played';

  @override
  String get mixNeverPlayedDescription => 'Hidden gems you haven’t heard yet';

  @override
  String get mixNeverPlayedEmptyHint =>
      'Once you’ve heard everything, this mix will be empty.';

  @override
  String get castForget => 'Forget';

  @override
  String castForgetFailed(String device) {
    return 'Linthra couldn\'t forget $device.';
  }

  @override
  String castForgotten(String device) {
    return 'Linthra will check $device again when it connects.';
  }

  @override
  String get castConnected => 'Connected';

  @override
  String get castDisconnect => 'Disconnect';

  @override
  String castMoreOptions(String device) {
    return 'More options for $device';
  }

  @override
  String get castForgetDevice => 'Forget this device';

  @override
  String get castVolume => 'Cast volume';

  @override
  String get castNoVolumeControl =>
      'This device doesn\'t support volume control from Linthra.';

  @override
  String get castNotAvailable => 'Cast (not available here)';

  @override
  String get castNoticeSearchFailed =>
      'Couldn\'t search for cast devices. Check your Wi-Fi and try again.';

  @override
  String get castNoticeLocalNetworkOff =>
      'Linthra needs local network access to find cast devices. Allow it when Android asks, or in Android settings under Permissions > Nearby devices.';

  @override
  String get castNoticeUnreachable =>
      'Couldn\'t connect to this device. Make sure it\'s on and on the same Wi-Fi network.';

  @override
  String get castNoticeNotGenuine =>
      'This device couldn\'t prove it\'s a genuine Cast device, so nothing was sent to it.';

  @override
  String get castNoticeChangedDevice =>
      'This isn\'t the device you cast to before under this name, so nothing was sent to it. If you replaced it, forget the device below and connect again.';

  @override
  String get castNoticeCannotRemember =>
      'Linthra couldn\'t check which device this is, so it didn\'t connect. Try again.';

  @override
  String get castNoticeNoPlayer =>
      'This device answered but couldn\'t start playing. Try again, or restart the device.';

  @override
  String get castNoticeConnectionLost =>
      'The connection to the cast device was lost.';

  @override
  String get castNoticeStoppedElsewhere =>
      'Casting was stopped from the device or another app.';

  @override
  String get castNoticeLocalTrack =>
      'This track is a file on this device. Only tracks from Jellyfin, Navidrome or Subsonic can be cast for now.';

  @override
  String get castNoticeSignInNeeded =>
      'Sign in to this track\'s server again to cast it.';

  @override
  String get castNoticeTrackUnavailable =>
      'Couldn\'t get this track from your server.';

  @override
  String get castNoticeTrackNotPlayed =>
      'The cast device couldn\'t play this track.';

  @override
  String get castPrivacy =>
      'The device gets the music from Linthra, never your server\'s address or sign-in.';

  @override
  String get castShowDetails => 'Show the song on the device';

  @override
  String get castShowDetailsHelp =>
      'Sends its title, artist, album and cover, from the next song on. Google\'s player on the device can read them.';

  @override
  String playerFailureSkipping(String reason) {
    return '$reason, skipping to the next song';
  }

  @override
  String get failureKindPlaybackProblem => 'Playback problem';

  @override
  String get failureKindFileUnavailable => 'File unavailable';

  @override
  String get failureKindSignInNeeded => 'Sign-in needed';

  @override
  String get failureKindCantPlay => 'Can\'t play this track';

  @override
  String get failureKindEngineUnavailable => 'Audio engine unavailable';

  @override
  String get ctrlStorageUnavailable =>
      'This device has no keyring available to store it securely.';

  @override
  String get ctrlStorageLocked => 'Unlock your keyring and try again.';

  @override
  String get ctrlStorageDenied => 'Your keyring refused access to Linthra.';

  @override
  String get ctrlStorageUnknown => 'Try again.';

  @override
  String get ctrlLocalNetworkPermanent =>
      'Local network access is off for Linthra, so it can\'t reach a server on your network. Turn it on in Android settings: Apps > Linthra > Permissions > Nearby devices.';

  @override
  String get ctrlLocalNetworkNeeded =>
      'Linthra needs local network access to reach a server on your network. Allow it when Android asks, or under Settings > Connections > Local network access.';

  @override
  String get ctrlUrlUnparseable =>
      'That doesn\'t look like a valid web address.';

  @override
  String get ctrlUrlScheme =>
      'The address must start with https:// (or http:// on a local network).';

  @override
  String ctrlUrlEmpty(String provider, String example) {
    return 'Enter your $provider server address, e.g. $example';
  }

  @override
  String ctrlUrlEmptyGeneric(String example) {
    return 'Enter your server address, e.g. $example';
  }

  @override
  String ctrlUrlEmptyHost(String example) {
    return 'The address is missing a server name, e.g. $example';
  }

  @override
  String ctrlUrlInvalidPort(String example) {
    return 'The port must be a number from 1 to 65535, e.g. $example';
  }

  @override
  String ctrlListAnd(String head, String last) {
    return '$head and $last';
  }

  @override
  String ctrlSyncTracks(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count tracks',
      one: '1 track',
    );
    return '$_temp0';
  }

  @override
  String ctrlSyncPlaylists(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count playlists',
      one: '1 playlist',
    );
    return '$_temp0';
  }

  @override
  String ctrlSyncFavorites(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count favorites',
      one: '1 favorite',
    );
    return '$_temp0';
  }

  @override
  String get ctrlSyncPlaylistsFailed => 'Playlists could not be loaded.';

  @override
  String get ctrlSyncFavoritesFailed => 'Favorites could not be synced.';

  @override
  String get ctrlSyncBothFailed =>
      'Playlists could not be loaded and favorites could not be synced.';

  @override
  String get ctrlSyncSomeSkipped => 'Some items could not be synced.';

  @override
  String ctrlJellyfinRestoreFailed(String remedy) {
    return 'Couldn\'t restore your saved Jellyfin sign-in from this device. $remedy';
  }

  @override
  String ctrlJellyfinSaveFailed(String remedy) {
    return 'Couldn\'t save your Jellyfin sign-in on this device. $remedy';
  }

  @override
  String ctrlJellyfinRemoveFailed(String remedy) {
    return 'Couldn\'t remove your Jellyfin sign-in from this device. $remedy';
  }

  @override
  String ctrlJellyfinTested(String server, String version) {
    return 'Connected to $server (Jellyfin $version).';
  }

  @override
  String get ctrlConnectionStopped => 'Disconnected. You can try again.';

  @override
  String get ctrlJellyfinSignedOut =>
      'Signed out. Your Jellyfin settings were cleared.';

  @override
  String ctrlJellyfinSignedIn(String who) {
    return 'Signed in as $who.';
  }

  @override
  String ctrlJellyfinSignedInOn(String who, String server) {
    return 'Signed in as $who on $server.';
  }

  @override
  String get ctrlSignedInYou => 'you';

  @override
  String get ctrlJellyfinNotReachable =>
      'Couldn\'t reach the server. Check the address and that you\'re online. If your server is behind Cloudflare, make sure the tunnel is running.';

  @override
  String get ctrlJellyfinUnauthorized =>
      'Your username or password was not accepted by the server.';

  @override
  String get ctrlJellyfinUsernameMissing => 'Enter your Jellyfin username.';

  @override
  String get ctrlJellyfinNotJellyfin =>
      'That address responded, but it doesn\'t look like a Jellyfin server. Double-check the URL - if you use Cloudflare, confirm the domain points to your Jellyfin instance.';

  @override
  String ctrlJellyfinServerError(int status) {
    return 'The Jellyfin server reported an error (HTTP $status). Try again in a moment.';
  }

  @override
  String get ctrlJellyfinWebPage =>
      'Your server returned a web page instead of audio. Check your Cloudflare/Jellyfin access.';

  @override
  String get ctrlJellyfinNotAudio =>
      'Jellyfin didn\'t return an audio stream for this track.';

  @override
  String get ctrlJellyfinStreamUnavailable =>
      'This track isn\'t available to stream from your server right now. It may have been moved or removed.';

  @override
  String get ctrlJellyfinUnsupported =>
      'Your Jellyfin server returned a response Linthra could not use. It may be running an unsupported version.';

  @override
  String ctrlJellyfinUnsupportedStatus(int status) {
    return 'Your Jellyfin server returned a response Linthra could not use (HTTP $status). It may be running an unsupported version.';
  }

  @override
  String ctrlJellyfinUnexpected(int status) {
    return 'Unexpected response from the server (HTTP $status).';
  }

  @override
  String get ctrlJellyfinSyncConnectFirst =>
      'Connect to your Jellyfin server in Settings before syncing.';

  @override
  String get ctrlJellyfinSyncSaveFailed =>
      'Something went wrong saving your Jellyfin library. Please try again.';

  @override
  String get ctrlJellyfinSyncing => 'Syncing your Jellyfin library…';

  @override
  String get ctrlJellyfinSyncEmpty =>
      'Your Jellyfin library looks empty - nothing to sync yet.';

  @override
  String ctrlJellyfinSynced(String parts) {
    return 'Synced $parts from your Jellyfin library.';
  }

  @override
  String get ctrlJellyfinSkippedAll =>
      'Some items in your Jellyfin library could not be synced.';

  @override
  String get ctrlJellyfinSyncUnreachable =>
      'Couldn\'t reach your Jellyfin server. Check your connection and that the server is online.';

  @override
  String get ctrlJellyfinSyncSignIn =>
      'Your Jellyfin session has expired. Sign out and sign in again to refresh it.';

  @override
  String get ctrlJellyfinSyncPartial =>
      'Your server is connected, but the library could not be fully synced just now. Your existing music is still here - try again in a moment.';

  @override
  String get ctrlJellyfinSyncRetry =>
      'Your Jellyfin server reported an error. Try again in a moment.';

  @override
  String ctrlSubsonicRestoreFailed(String remedy) {
    return 'Couldn\'t restore your saved Navidrome/Subsonic sign-in from this device. $remedy';
  }

  @override
  String ctrlSubsonicSaveFailed(String remedy) {
    return 'Couldn\'t save your Navidrome/Subsonic sign-in on this device. $remedy';
  }

  @override
  String ctrlSubsonicRemoveFailed(String remedy) {
    return 'Couldn\'t remove your Navidrome/Subsonic sign-in from this device. $remedy';
  }

  @override
  String ctrlSubsonicTested(String product) {
    return 'Connected to $product.';
  }

  @override
  String ctrlSubsonicTestedVersion(String product, String version) {
    return 'Connected to $product $version.';
  }

  @override
  String get ctrlSubsonicSignedOut =>
      'Signed out. Your Subsonic settings were cleared.';

  @override
  String ctrlSubsonicSignedIn(String who) {
    return 'Signed in as $who.';
  }

  @override
  String ctrlSubsonicSignedInOn(String who, String server) {
    return 'Signed in as $who on $server.';
  }

  @override
  String get ctrlSubsonicNotReachable =>
      'Couldn\'t reach the server. Check the address and that you\'re online. If your server is behind a reverse proxy or Cloudflare, make sure it is running.';

  @override
  String get ctrlSubsonicCleartext =>
      'The insecure http:// connection to your server was blocked. Use an https:// address, or allow cleartext (http) access for a server on your local network.';

  @override
  String get ctrlSubsonicLegacyHttps =>
      'Legacy sign-in sends your password with every request, so it only works with an https:// address.';

  @override
  String get ctrlSubsonicRedirect =>
      'Your server redirected the request. With legacy sign-in, Linthra only sends your password to the exact address you entered, so sign in with the address your server redirects to.';

  @override
  String get ctrlSubsonicInsecure =>
      'Couldn\'t verify your server\'s security certificate. If it uses a self-signed certificate, put it behind a reverse proxy with a trusted certificate, or use http:// on a trusted local network.';

  @override
  String get ctrlSubsonicUnauthorized =>
      'Your username or password was not accepted by the server.';

  @override
  String get ctrlSubsonicUsernameMissing => 'Enter your username.';

  @override
  String get ctrlSubsonicPasswordMissing => 'Enter your password.';

  @override
  String get ctrlSubsonicNotSubsonic =>
      'That address responded, but it doesn\'t look like a Subsonic-compatible server (such as Navidrome). Double-check the URL - point it at the server root, not a sub-page.';

  @override
  String get ctrlSubsonicServerError =>
      'Your music server reported an error. Try again in a moment.';

  @override
  String ctrlSubsonicServerErrorStatus(int status) {
    return 'Your music server reported an error (HTTP $status). Try again in a moment.';
  }

  @override
  String get ctrlSubsonicStreamUnavailable =>
      'This track isn\'t available from your server right now. It may have been moved or removed.';

  @override
  String get ctrlSubsonicUnsupported =>
      'Your music server returned a response Linthra could not use. It may be running an unsupported version.';

  @override
  String ctrlSubsonicUnsupportedStatus(int status) {
    return 'Your music server returned a response Linthra could not use (HTTP $status). It may be running an unsupported version.';
  }

  @override
  String get ctrlSubsonicPlaylistTooLarge =>
      'This playlist has too many songs to send to your server in one request: the server, or a proxy in front of it, turned it down as too large (HTTP 413). Raise the proxy\'s request size limit.';

  @override
  String ctrlSubsonicPlaylistTooLong(int status) {
    return 'This playlist has too many songs to send to your server in one request: the server, or a proxy in front of it, turned it down as too long (HTTP $status). Raise the proxy\'s URL length limit, or use a server version that supports OpenSubsonic form posts.';
  }

  @override
  String get ctrlSubsonicSyncConnectFirst =>
      'Connect to your Subsonic/Navidrome server in Settings before syncing.';

  @override
  String get ctrlSubsonicSyncSaveFailed =>
      'Something went wrong saving your library. Please try again.';

  @override
  String ctrlSubsonicSavedKept(String message, int saved) {
    String _temp0 = intl.Intl.pluralLogic(
      saved,
      locale: localeName,
      other: '$saved tracks were',
      one: '1 track was',
    );
    return '$message $_temp0 saved.';
  }

  @override
  String ctrlSubsonicSavedRetry(String message, int saved) {
    String _temp0 = intl.Intl.pluralLogic(
      saved,
      locale: localeName,
      other: '$saved tracks were',
      one: '1 track was',
    );
    return '$message $_temp0 saved; Linthra will try again when you come back to the app.';
  }

  @override
  String get ctrlSubsonicSyncing => 'Syncing your library…';

  @override
  String get ctrlSubsonicSyncEmpty =>
      'Your library looks empty - nothing to sync yet.';

  @override
  String get ctrlSubsonicSyncedLibrary => 'Synced your library.';

  @override
  String ctrlSubsonicSynced(String parts) {
    return 'Synced $parts.';
  }

  @override
  String ctrlSubsonicUnreadAlbums(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          '$count albums couldn\'t be read, so nothing was removed this time. Sync again to retry them.',
      one:
          '1 album couldn\'t be read, so nothing was removed this time. Sync again to retry it.',
    );
    return '$_temp0';
  }

  @override
  String get ctrlSubsonicIncomplete =>
      'Linthra couldn\'t confirm it read your whole library, so nothing was removed this time.';

  @override
  String ctrlSubsonicSomeFailed(String failures) {
    return 'Some items could not be synced ($failures).';
  }

  @override
  String get ctrlSubsonicPlaylistsPart => 'playlists could not be loaded';

  @override
  String get ctrlSubsonicFavoritesPart => 'favorites could not be synced';

  @override
  String get ctrlSubsonicSyncUnreachable =>
      'Couldn\'t reach your music server. Check your connection and that the server is online.';

  @override
  String get ctrlSubsonicSyncRejected =>
      'Your session was rejected. Sign out and sign in again to refresh it.';

  @override
  String get ctrlSubsonicSyncNotSubsonic =>
      'That server didn\'t respond like Subsonic. Double-check the server address in Settings.';

  @override
  String ctrlPlexRestoreFailed(String remedy) {
    return 'Couldn\'t restore your saved Plex connection from this device. $remedy If you use Plex, connect again below.';
  }

  @override
  String get ctrlPlexTested =>
      'Found your Plex Media Server and it accepted the token.';

  @override
  String ctrlPlexTestedVersion(String version) {
    return 'Found your Plex Media Server ($version) and it accepted the token.';
  }

  @override
  String get ctrlPlexContacting => 'Contacting plex.tv…';

  @override
  String get ctrlPlexApprove =>
      'Approve Linthra on the Plex sign-in page that just opened, then come back here.';

  @override
  String get ctrlPlexFindingUsers => 'Signed in. Finding your Plex users…';

  @override
  String get ctrlPlexFindingServers => 'Finding your Plex Media Servers…';

  @override
  String ctrlPlexSwitching(String who) {
    return 'Switching to $who…';
  }

  @override
  String get ctrlPlexYourUser => 'your Plex user';

  @override
  String get ctrlPlexUserFallback => 'Plex user';

  @override
  String get ctrlPlexPinRejected =>
      'That PIN wasn\'t accepted. Check it and try again.';

  @override
  String ctrlPlexConnectingTo(String server) {
    return 'Connecting to $server…';
  }

  @override
  String get ctrlPlexYourServer => 'your Plex server';

  @override
  String ctrlPlexSessionSaveFailed(String remedy) {
    return 'Couldn\'t save your Plex session on this device. $remedy';
  }

  @override
  String ctrlPlexSelectionSaveFailed(String remedy) {
    return 'Couldn\'t save your library selection. $remedy';
  }

  @override
  String ctrlPlexRemoveFailed(String remedy) {
    return 'Couldn\'t remove your Plex session from this device. $remedy';
  }

  @override
  String get ctrlPlexDisconnectedAll =>
      'Disconnected. Your Plex session and synced Plex tracks were removed from this device.';

  @override
  String get ctrlPlexDisconnected =>
      'Disconnected. Your Plex session was removed from this device.';

  @override
  String ctrlPlexConnected(String where) {
    return 'Connected to $where.';
  }

  @override
  String ctrlPlexConnectedVersion(String where, String version) {
    return 'Connected to $where (Plex Media Server $version).';
  }

  @override
  String get ctrlPlexNotReachable =>
      'Couldn\'t reach your Plex server. Check the address and that you\'re online. If your server is behind a reverse proxy or tunnel, make sure it is running.';

  @override
  String get ctrlPlexUnauthorized =>
      'Your Plex token was not accepted by the server. Check that the token is correct and still valid.';

  @override
  String get ctrlPlexNotPlex =>
      'That address responded, but it doesn\'t look like a Plex Media Server. Double-check the URL - point it at the server root (Plex normally listens on port 32400).';

  @override
  String ctrlPlexServerError(int status) {
    return 'Your Plex server reported an error (HTTP $status). Try again in a moment.';
  }

  @override
  String get ctrlPlexNotFound =>
      'This item isn\'t available from your Plex server right now. It may have been moved or removed.';

  @override
  String get ctrlPlexUnsupported =>
      'Your Plex server returned a response Linthra could not use. It may be running an unsupported version.';

  @override
  String ctrlPlexUnsupportedStatus(int status) {
    return 'Your Plex server returned a response Linthra could not use (HTTP $status). It may be running an unsupported version.';
  }

  @override
  String ctrlPlexUnexpected(int status) {
    return 'Unexpected response from your Plex server (HTTP $status).';
  }

  @override
  String get ctrlPlexTvUnreachable =>
      'Couldn\'t reach plex.tv to sign you in. Check that you\'re online, then try again.';

  @override
  String ctrlPlexTvError(int status) {
    return 'plex.tv reported an error (HTTP $status). Try again in a moment.';
  }

  @override
  String get ctrlPlexTvUnexpected =>
      'plex.tv returned a response Linthra could not use. Try again in a moment.';

  @override
  String ctrlPlexTvUnexpectedStatus(int status) {
    return 'plex.tv returned a response Linthra could not use (HTTP $status). Try again in a moment.';
  }

  @override
  String get ctrlPlexSignInExpired =>
      'Your Plex sign-in expired before it finished. Choose \"Connect with Plex\" to try again.';

  @override
  String get ctrlPlexSignInRejected =>
      'plex.tv didn\'t accept the sign-in request. Try connecting again.';

  @override
  String get ctrlPlexServerUnreachable =>
      'Couldn\'t reach your Plex server at any of its addresses. Make sure it\'s online and reachable from this device, then try again.';

  @override
  String get ctrlPlexBrowserUnavailable =>
      'Couldn\'t open the Plex sign-in page in a browser on this device. Try again, or use manual setup below.';

  @override
  String get ctrlPlexTokenMissing => 'Enter your Plex token.';

  @override
  String get ctrlPlexSyncConnectFirst =>
      'Connect to your Plex server in Settings before syncing.';

  @override
  String get ctrlPlexSyncSaveFailed =>
      'Something went wrong saving your Plex library. Please try again.';

  @override
  String get ctrlPlexSyncNoLibraries =>
      'No music libraries are selected - choose at least one above to sync its music.';

  @override
  String get ctrlPlexSyncNoTracks =>
      'Your selected libraries have no tracks yet - nothing to sync.';

  @override
  String ctrlPlexSyncUpToDate(String tracks) {
    return 'Your Plex library is already up to date ($tracks).';
  }

  @override
  String ctrlPlexSynced(String tracks) {
    return 'Synced $tracks from your Plex libraries.';
  }

  @override
  String get ctrlPlexSyncUnreachable =>
      'Couldn\'t reach your Plex server. Check your connection and that the server is online.';

  @override
  String get ctrlPlexSyncRejected =>
      'Your Plex session was rejected by the server. Disconnect and connect again with a new token.';

  @override
  String get ctrlPlexSyncNotPlex =>
      'That server didn\'t respond like a Plex Media Server. Double-check the server address in Settings.';

  @override
  String get ctrlPlexSyncServerError =>
      'Your Plex server reported an error. Try again in a moment.';

  @override
  String get ctrlPlexSyncSectionMissing =>
      'A selected library wasn\'t found on your Plex server. Refresh your music libraries in Settings, then sync again.';

  @override
  String get ctrlPlexScanning => 'Scanning your Plex libraries…';

  @override
  String get ctrlPlexSaving => 'Saving your Plex libraries…';

  @override
  String ctrlAbsRestoreFailed(String remedy) {
    return 'Couldn\'t restore your saved Audiobookshelf sign-in from this device. $remedy';
  }

  @override
  String ctrlAbsSaveFailed(String remedy) {
    return 'Couldn\'t save your Audiobookshelf sign-in on this device. $remedy';
  }

  @override
  String ctrlAbsRenewSaveFailed(String remedy) {
    return 'Couldn\'t save your renewed Audiobookshelf sign-in on this device, so you may have to sign in again after restarting Linthra. $remedy';
  }

  @override
  String ctrlAbsRemoveFailed(String remedy) {
    return 'Couldn\'t remove your Audiobookshelf sign-in from this device. $remedy';
  }

  @override
  String get ctrlAbsSignedOut =>
      'Signed out. Your Audiobookshelf settings were cleared.';

  @override
  String get ctrlAbsSignedIn => 'Signed in to Audiobookshelf.';

  @override
  String ctrlAbsSignedInAs(String who) {
    return 'Signed in as $who.';
  }

  @override
  String get ctrlAbsReached =>
      'Reached an Audiobookshelf server. Sign in to continue.';

  @override
  String ctrlAbsReachedVersion(String version) {
    return 'Reached Audiobookshelf $version. Sign in to continue.';
  }

  @override
  String get ctrlAbsNotReachable =>
      'Couldn\'t reach the server. Check the address and that you\'re online.';

  @override
  String get ctrlAbsUnauthorized =>
      'Your username or password was not accepted by the server.';

  @override
  String get ctrlAbsUsernameMissing => 'Enter your Audiobookshelf username.';

  @override
  String get ctrlAbsSessionExpired =>
      'Your Audiobookshelf sign-in is no longer valid. Sign out in Settings, then sign in again to keep browsing.';

  @override
  String get ctrlAbsNotAbs =>
      'That address responded, but it doesn\'t look like an Audiobookshelf server. Double-check the URL.';

  @override
  String ctrlAbsServerError(int status) {
    return 'The Audiobookshelf server reported an error (HTTP $status). Try again in a moment.';
  }

  @override
  String get ctrlAbsUnsupported =>
      'Your Audiobookshelf server returned a response Linthra could not use. It may be running an unsupported version.';

  @override
  String get commonDetails => 'Details';

  @override
  String get lyricsPlayFromLine => 'Play from this line';

  @override
  String get queueSaveAsPlaylist => 'Save queue as playlist';

  @override
  String get queueClear => 'Clear';

  @override
  String get queueClose => 'Close queue';

  @override
  String get queuePreviouslyPlayed => 'Previously played';

  @override
  String get queueNowPlaying => 'Now playing';

  @override
  String get queueUpNext => 'Up next';

  @override
  String get mediaSongs => 'Songs';

  @override
  String get mediaAlbums => 'Albums';

  @override
  String get mediaArtists => 'Artists';

  @override
  String get mediaPlaylists => 'Playlists';

  @override
  String get mediaFavorites => 'Favorites';

  @override
  String get mediaOffline => 'Offline';

  @override
  String get mediaQueue => 'Queue';

  @override
  String get mediaSyncFirst => 'Sync your library first';

  @override
  String get mediaNoAlbums => 'No albums yet';

  @override
  String get mediaNoArtists => 'No artists yet';

  @override
  String get mediaNoPlaylists => 'No playlists yet';

  @override
  String get mediaNoFavorites => 'No favorites yet';

  @override
  String get mediaNoOffline => 'No offline tracks yet';

  @override
  String mediaTrackCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count tracks',
      one: '1 track',
    );
    return '$_temp0';
  }

  @override
  String mediaSongCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count songs',
      one: '1 song',
    );
    return '$_temp0';
  }

  @override
  String mediaAlbumCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count albums',
      one: '1 album',
    );
    return '$_temp0';
  }

  @override
  String get mediaShuffleAction => 'Shuffle';

  @override
  String get mediaFavoriteAction => 'Favorite';

  @override
  String get mediaPlaybackChannel => 'Linthra playback';

  @override
  String get queueRecentlyPlayed => 'Recently played';

  @override
  String playlistSavedSongs(int count, String playlist) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Saved $count songs to “$playlist”.',
      one: 'Saved 1 song to “$playlist”.',
    );
    return '$_temp0';
  }

  @override
  String get queuePlayedToEnd => 'Played to the end';

  @override
  String get queueSkipped => 'Skipped';

  @override
  String queueHistoryNote(int count) {
    return 'The last $count tracks of this session. Nothing is saved to disk.';
  }

  @override
  String get queueRemove => 'Remove from queue';

  @override
  String get queueEmptyUpNext =>
      'Nothing up next. Use “Play next” or “Add to queue” from any song.';

  @override
  String get queueEmptyMessage => 'Pick a track to start a queue.';

  @override
  String unsavedPlaylistSongs(String playlist) {
    return 'Couldn\'t save the songs for “$playlist”. Check that your device has free storage, then try again.';
  }

  @override
  String get unsavedFavorite =>
      'Couldn\'t save that favorite. Check that your device has free storage, then try again.';

  @override
  String get unsavedPlaylistChange =>
      'Couldn\'t save that playlist change. Check that your device has free storage, then try again.';

  @override
  String get unsavedPlayHistory =>
      'Couldn\'t save your listening history. Check that your device has free storage, then try again.';

  @override
  String get unsavedLibraryAdded =>
      'Couldn\'t save when your songs were added. Check that your device has free storage, then try again.';

  @override
  String get unsavedTrackMoves =>
      'Couldn\'t save where your moved songs went. Check that your device has free storage, then try again.';

  @override
  String unsavedOtherRemovals(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'Couldn\'t save the other $count removals. Check that your device has free storage, then try again.',
      one:
          'Couldn\'t save the other removal. Check that your device has free storage, then try again.',
    );
    return '$_temp0';
  }

  @override
  String get lyricsLoading => 'Loading lyrics';

  @override
  String get lyricsLoadFailed => 'Couldn\'t load lyrics';

  @override
  String get commonCheckConnection => 'Check your connection and try again.';

  @override
  String get lyricsNone => 'No lyrics available yet.';

  @override
  String get lyricsNoneHint =>
      'They\'ll appear here when your server has them.';

  @override
  String failureSource(String source) {
    return 'Source: $source';
  }

  @override
  String get failureWhatYouCanDo => 'What you can do';

  @override
  String get commonCopyDiagnostics => 'Copy diagnostics';

  @override
  String get failureDiagnosticsCopied => 'Copied. Paste it into a bug report.';

  @override
  String get failureDiagnosticsCopyFailed => 'Couldn\'t copy the diagnostics.';

  @override
  String get failureDiagnosticsHint =>
      'For a bug report: versions, what failed and the source\'s state. Never passwords, tokens, server addresses or file paths.';

  @override
  String get sleepTimerPauseAfter => 'Pause playback after';

  @override
  String get sleepTimerCustom => 'Custom';

  @override
  String get sleepTimerPausingIn => 'Pausing playback in';

  @override
  String get sleepTimerCancel => 'Cancel timer';

  @override
  String get sleepTimerInvalidMinutes => 'Enter a whole number of minutes.';

  @override
  String get sleepTimerCustomTitle => 'Custom sleep timer';

  @override
  String get sleepTimerMinutes => 'Minutes';

  @override
  String get sleepTimerStart => 'Start';

  @override
  String get failureDetailsSemantics => 'Details about this problem';

  @override
  String failurePlayingFrom(String source) {
    return 'Playing from $source.';
  }

  @override
  String get failureTryAnotherSource => 'Try another source';

  @override
  String get failureSkip => 'Skip';

  @override
  String get failureTryingAgain => 'Trying again…';

  @override
  String get failureTryingAnotherSource => 'Trying another source…';

  @override
  String get failureSkipping => 'Skipping…';

  @override
  String autoSkipCountdown(int seconds) {
    String _temp0 = intl.Intl.pluralLogic(
      seconds,
      locale: localeName,
      other: 'Skipping to the next song in $seconds seconds.',
      one: 'Skipping to the next song in 1 second.',
      zero: 'Skipping to the next song…',
    );
    return '$_temp0';
  }

  @override
  String autoSkipAnnouncement(String reason) {
    return 'Couldn\'t play this song. $reason Linthra will skip to the next song shortly.';
  }

  @override
  String get autoSkipStay => 'Stay on this track';

  @override
  String get localMusicDeviceAlreadyAdded =>
      'All music on this device is already in your library. Use Change to pick folders instead.';

  @override
  String get localMusicFolderAlreadyAdded =>
      'That folder is already part of your library.';

  @override
  String get localMusicFolderRemoved =>
      'Folder removed. Your files were not deleted.';

  @override
  String get localMusicDevicePermissionDenied =>
      'Device music access was not granted. You can keep using a selected folder instead.';

  @override
  String get localMusicForgotten =>
      'Local music forgotten. Your files were not deleted.';

  @override
  String get localMusicLibraryUpdateFailed =>
      'Couldn\'t update your library, so nothing was changed. Try again.';

  @override
  String get localMusicScanDevicePermission =>
      'Could not scan the device music library. Check device music access in Android settings, or choose a folder instead.';

  @override
  String get localMusicScanDeviceFailed =>
      'Couldn\'t read Android\'s shared music library. Try again, or choose a folder instead.';

  @override
  String get localMusicScanAllFoldersFailed =>
      'Couldn\'t read any of your music folders. Check that the drives are connected, or select them again.';

  @override
  String get localMusicScanFolderFailed =>
      'Couldn\'t scan that folder. Try selecting it again.';

  @override
  String get localMusicSourceDevice => 'this device';

  @override
  String get localMusicSourceThisFolder => 'this folder';

  @override
  String localMusicSourceFolders(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count folders',
      one: '1 folder',
    );
    return '$_temp0';
  }

  @override
  String localMusicTracksCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count tracks',
      one: '1 track',
    );
    return '$_temp0';
  }

  @override
  String localMusicAdded(String tracks, String source) {
    return 'Added $tracks from $source.';
  }

  @override
  String localMusicAddedPartial(String tracks, String source, String note) {
    return 'Added $tracks from $source. $note';
  }

  @override
  String localMusicUnavailableNote(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          '$count folders could not be read, so their music was kept as it was.',
      one: '1 folder could not be read, so their music was kept as it was.',
    );
    return '$_temp0';
  }

  @override
  String get localMusicNoneInMediaStore =>
      'No music was found in Android MediaStore.';

  @override
  String localMusicNonePartial(String note) {
    return 'No music found in the folders Linthra could read. $note';
  }

  @override
  String get localMusicNoneMaybeBlocked =>
      'No music found. Linthra may not have access to that folder - try selecting it again.';

  @override
  String get localMusicNoneInFolders =>
      'No playable audio found in those folders.';

  @override
  String get localMusicNoneInFolder =>
      'No playable audio found in that folder.';

  @override
  String get localMusicStillDevicePermission =>
      'Linthra still isn\'t allowed to read this device\'s music library. Re-enable music access in Android settings, or use a folder instead.';

  @override
  String get localMusicStillDeviceFailed =>
      'Linthra still couldn\'t read this device\'s music library. Try again, or use a folder instead.';

  @override
  String get localMusicStillMissing =>
      'That folder still isn\'t there. Reconnect the drive, or select the folder again if the music moved.';

  @override
  String get localMusicStillPermission =>
      'Linthra still isn\'t allowed to read that folder. Check its permissions, or select the folder again.';

  @override
  String get localMusicStillUnavailable =>
      'That storage still is not responding. Reconnect it and try again.';

  @override
  String get localMusicStillUnknown =>
      'Linthra still couldn\'t read that folder. Try selecting it again.';

  @override
  String get localMusicStillEmpty =>
      'That folder is still empty. Mount the drive or share it\'s on, or tell Linthra it is empty on purpose.';

  @override
  String get localMusicReplaceMissing =>
      'Linthra can\'t find that folder, so your library was left as it was. Reconnect the drive, or pick another folder.';

  @override
  String get localMusicReplacePermission =>
      'Linthra isn\'t allowed to read that folder, so your library was left as it was. Check its permissions, or pick another folder.';

  @override
  String get localMusicReplaceUnavailable =>
      'That folder\'s storage isn\'t responding, so your library was left as it was. Reconnect it, or pick another folder.';

  @override
  String get localMusicReplaceUnknown =>
      'Linthra couldn\'t read that folder, so your library was left as it was. Try again, or pick another folder.';

  @override
  String get localMusicReplaceEmpty =>
      'That folder is empty, so your library was left as it was. Mount the drive or share it is on, or pick another folder.';

  @override
  String get commonLoading => 'Loading';

  @override
  String get libraryLoadingLibrary => 'Loading your library';

  @override
  String get nowPlayingIndicator => 'Now playing';

  @override
  String get nowPlayingIndicatorPaused => 'Now playing, paused';

  @override
  String get reorderMoveUp => 'Move up';

  @override
  String get reorderMoveDown => 'Move down';

  @override
  String get reorderHandleLabel => 'Reorder';

  @override
  String reorderHandleTooltip(String modifier) {
    return 'Reorder (drag, or $modifier + ↑ / ↓)';
  }

  @override
  String get audioQualityLossless => 'Lossless';

  @override
  String get audioQualityLosslessSpoken => 'lossless';

  @override
  String audioQualityKilohertzSpoken(String value) {
    return '$value kilohertz';
  }

  @override
  String audioQualityBitrateSpoken(int value) {
    return '$value kilobits per second';
  }

  @override
  String audioQualitySpoken(String parts) {
    return 'Audio quality: $parts';
  }

  @override
  String get supportActionSponsorsTitle => 'GitHub Sponsors';

  @override
  String get supportActionSponsorsHint =>
      'Sponsor Linthra on GitHub - one-off or monthly.';

  @override
  String get supportActionModelTitle => 'Funding & supporter model';

  @override
  String get supportActionModelHint =>
      'How support is used and what is planned.';

  @override
  String get supportActionSourceTitle => 'View source code';

  @override
  String get supportActionSourceHint =>
      'Linthra is open source - read, build, and contribute.';

  @override
  String get supportActionPlayTitle => 'Become a supporter';

  @override
  String get supportActionPlayHint =>
      'One-time supporter purchases are coming to the Play Store edition.';

  @override
  String get sponsorNotConfigured =>
      'GitHub sponsor verification is not configured in this build.';

  @override
  String get sponsorRemoveFailed =>
      'Could not remove the GitHub authorization from this device. Try again.';

  @override
  String get sponsorNoActive =>
      'This GitHub account does not have an active monthly sponsorship.';

  @override
  String get sponsorAuthChanged =>
      'GitHub authorization changed while checking. Try again.';

  @override
  String get sponsorVerifyFailed =>
      'GitHub sponsor verification failed. Try again.';

  @override
  String get sponsorSignInCancelled => 'GitHub sign-in was cancelled.';

  @override
  String get sponsorAuthorizationCancelled =>
      'GitHub authorization was cancelled.';

  @override
  String get sponsorCodeExpired =>
      'The GitHub sign-in code expired. Start again.';

  @override
  String get playbackMsgCantPlay => 'Couldn\'t play this track.';

  @override
  String get playbackMsgCantStream => 'Couldn\'t stream this track.';

  @override
  String get playbackMsgCantPlayAnySource =>
      'Couldn\'t play this track from any available source.';

  @override
  String get playbackMsgNotPlayableNow =>
      'This track can\'t be played right now.';

  @override
  String get playbackMsgFormatUnsupported =>
      'This track\'s format isn\'t supported on this device.';

  @override
  String get playbackMsgOffline =>
      'You appear to be offline. Connect to a network to stream this track, or play a downloaded copy.';

  @override
  String get playbackMsgServerNotResponding =>
      'Your music server isn\'t responding right now.';

  @override
  String get playbackMsgServerMaybeOffline =>
      'Couldn\'t reach your music server. It may be offline.';

  @override
  String get playbackMsgCouldntReachServer =>
      'Couldn\'t reach your music server.';

  @override
  String get playbackMsgServerCheckConnection =>
      'Couldn\'t reach your music server. Check your connection and try again.';

  @override
  String get playbackMsgSecureConnection =>
      'Couldn\'t make a secure connection to your music server.';

  @override
  String get playbackMsgConnectionDropped =>
      'The connection dropped while streaming. Check your connection and try again.';

  @override
  String get playbackMsgInterrupted =>
      'Playback was interrupted. Trying again…';

  @override
  String get playbackMsgSessionExpired =>
      'Your session expired. Sign in again to keep streaming.';

  @override
  String get playbackMsgLocalNetworkOff =>
      'Local network access is off for Linthra, so it can\'t reach a server on your network. Turn it on in Android settings: Apps > Linthra > Permissions > Nearby devices.';

  @override
  String get playbackMsgLocalNetworkNeeded =>
      'Linthra needs local network access to reach a server on your network. Allow it when Android asks, or under Settings > Connections > Local network access.';

  @override
  String get playbackMsgFileMissing =>
      'This file isn\'t where Linthra last saw it. It may have been moved or deleted, or the drive it lives on may not be connected. Rescan your music folders to update the library.';

  @override
  String get playbackMsgFileUnreadable =>
      'This file is still there, but Linthra couldn\'t read it. It may be damaged, or the drive it\'s on or its permissions may be getting in the way.';

  @override
  String get playbackMsgDocumentUnreadable =>
      'Linthra couldn\'t read this file. It may have been moved or deleted, the drive it lives on may not be connected, or the file may be damaged. If it moved, rescan your music folders.';

  @override
  String get playbackMsgPlatformUnsupported =>
      'Audio playback is not available on this platform yet.';

  @override
  String get playbackMsgSubsonicSignIn =>
      'Sign in to your Subsonic/Navidrome server before streaming this track.';

  @override
  String get playbackMsgSubsonicSessionRejected =>
      'Your Subsonic session was rejected. Sign in again.';

  @override
  String get playbackMsgSubsonicWebPage =>
      'Your server returned a web page instead of audio. Check your reverse proxy / Cloudflare access.';

  @override
  String get playbackMsgSubsonicUnavailable =>
      'This track isn\'t available from your server right now.';

  @override
  String get playbackMsgSubsonicUnsupported =>
      'Your music server returned a response Linthra could not use. It may be running an unsupported version.';

  @override
  String get playbackMsgJellyfinSignIn =>
      'Sign in to Jellyfin before streaming this track.';

  @override
  String get playbackMsgJellyfinSessionExpired =>
      'Your Jellyfin session expired. Sign in again.';

  @override
  String get playbackMsgJellyfinWebPage =>
      'Your server returned a web page instead of audio. Check Cloudflare/Jellyfin access.';

  @override
  String get playbackMsgJellyfinNoStream =>
      'Jellyfin did not return an audio stream.';

  @override
  String get playbackMsgJellyfinUnsupported =>
      'Your Jellyfin server returned a response Linthra could not use. It may be running an unsupported version.';

  @override
  String get playbackMsgJellyfinUnavailable =>
      'This track isn\'t available to stream from your server right now.';

  @override
  String get playbackMsgJellyfinUnreachable =>
      'Couldn\'t reach your Jellyfin server.';

  @override
  String get playbackMsgPlexSignIn =>
      'Connect to your Plex server in Settings before streaming this track.';

  @override
  String get playbackMsgPlexNoFile =>
      'This track has no playable file on your Plex server.';

  @override
  String get playbackMsgPlexSessionRejected =>
      'Your Plex session was rejected by the server. Connect again in Settings with a new token.';

  @override
  String get playbackMsgPlexWebPage =>
      'Your server returned a web page instead of audio. Check your reverse proxy / server address.';

  @override
  String get playbackMsgPlexUnavailable =>
      'This track isn\'t available from your Plex server right now.';

  @override
  String get playbackMsgPlexUnsupported =>
      'Your Plex server returned a response Linthra could not use. It may be running an unsupported version.';

  @override
  String get playbackMsgPlexUnreachable => 'Couldn\'t reach your Plex server.';

  @override
  String get settingsLyricsTitle => 'Lyrics';

  @override
  String get settingsOnlineLyrics => 'Find synced lyrics online';

  @override
  String get settingsOnlineLyricsHint =>
      'When a song has no lyrics, Linthra asks LRCLIB (lrclib.net) for them. It sends the song\'s title, artist, album and length, plus your IP address like any web request. Nothing else is sent. LRCLIB is a free community service not run by Linthra and has no published privacy policy.';

  @override
  String get settingsOnlineLyricsClear => 'Clear saved lyrics';

  @override
  String get settingsOnlineLyricsClearHint =>
      'Forgets lyrics found on LRCLIB, including the ones you marked as wrong.';

  @override
  String get settingsOnlineLyricsCleared => 'Saved lyrics cleared';

  @override
  String get settingsOnlineLyricsClearFailed => 'Couldn\'t clear saved lyrics';

  @override
  String get settingsOnlineLyricsCredit => 'About LRCLIB';

  @override
  String get settingsOnlineLyricsCreditHint =>
      'Lyrics are shared by the LRCLIB community. Wrong or missing lyrics can be fixed on lrclib.net.';

  @override
  String get lyricsFromLrclib => 'Lyrics from LRCLIB';

  @override
  String get lyricsWrongMatch => 'Wrong lyrics?';

  @override
  String get lyricsWrongMatchHidden =>
      'Hidden. Linthra won\'t look these up again for this song.';
}

/// The translations for Portuguese, as used in Brazil (`pt_BR`).
class AppLocalizationsPtBr extends AppLocalizationsPt {
  AppLocalizationsPtBr() : super('pt_BR');

  @override
  String get navigationLibrary => 'Biblioteca';

  @override
  String get navigationFolders => 'Pastas';

  @override
  String get navigationPlaylists => 'Playlists';

  @override
  String get navigationDownloads => 'Downloads';

  @override
  String get navigationSettings => 'Configurações';
}
