# Linthra string list — user-visible UI texts (English)

Complete inventory of the app's user-visible UI strings at upstream `main`
(`2c6ecafb`), for localization. English source text only — translations
belong to the translation phase, not this table.

**1534 rows.** Columns: key / English text / source (representative site).

## Methodology & exclusions

- **What counts as user-visible**: UI labels, buttons, menus, tooltips, dialogs,
  snackbars, empty states, form validation, settings descriptions, status and
  error messages shown to the user, semantic labels, and the diagnostics / bug-
  report text the app copies for the user. One row per distinct message.
- **Composed messages** are listed reconstructed, with `{placeholders}` for the
  runtime parts (e.g. `Connected to {where} (Plex Media Server {version}).` from
  its code-time fragments). **Plural messages** are listed in their ICU plural
  form, one row.
- **Key** = a catalog key following the existing `app_en.arb` naming (kept for
  continuity; the 5 navigation keys keep the author's names from #931).
- **Source** = `file:line` of a representative use site in the current tree.
- **Excluded as not user-visible text**: developer logs/asserts and `toString()`
  dumps; HTTP/API/protocol identifiers (headers, endpoint segments, MPRIS/DBus
  member names, query-parameter names); storage keys, IDs and path builders;
  FFI/Rust symbol names; error-matching constants (e.g. dlopen error fragments);
  runtime number/unit/time formats composed from digits + unit symbols; product
  names and codec/extension identifiers kept in Latin.
- **Not in this tree**: the 5 language-picker strings (language settings screen)
  — that feature is parked on an archive branch and does not exist upstream.

## The list

| key | English text | source |
| --- | --- | --- |
| `diagnosticsSelected` | selected | lib/app/application_container.dart:40 |
| `appStartingLinthra` | Starting Linthra | lib/app/linthra_app.dart:300 |
| `audiobookshelfLibraryCount` | {count, plural, =1{1 library} other{{count} libraries}} | lib/app/router.dart:72 |
| `core1EarlierDownloadRemovedStayUnder` | {count, plural, =1{ 1 earlier download was removed to stay under the cache limit.} other{ {evictedExisting} earlier downloads were removed to stay under the cache limit.}} | lib/app/router.dart:72 |
| `core1FailedRetryDownloads` | {count, plural, =1{ 1 failed. Retry it from Downloads.} other{ {failed} failed. Retry them from Downloads.}} | lib/app/router.dart:72 |
| `core1LargeCacheLimit` | {count, plural, =1{ 1 was too large for the cache limit.} other{ {cacheRefused} were too large for the cache limit.}} | lib/app/router.dart:72 |
| `core1QueuedLater` | {count, plural, =1{ 1 is queued for later.} other{ {waitingForNetwork} are queued for later.}} | lib/app/router.dart:72 |
| `core1SongQueued` | {count, plural, =1{1 song from “{label}” is queued.} other{{waitingForNetwork} songs from “{label}” are queued.}} | lib/app/router.dart:72 |
| `core1TooLargeForCacheLimit` | {count, plural, =1{ 1 was too large for the cache limit.} other{ {cacheRefused} were too large for the cache limit.}} | lib/app/router.dart:72 |
| `coreOfflineStartLater` | {count, plural, =1{You're offline. It will start automatically when you're back online.} other{You're offline. They will start automatically when you're back online.}} | lib/app/router.dart:72 |
| `libraryAlbumCount` | {count, plural, =1{1 album} other{{count} albums}} | lib/app/router.dart:72 |
| `librarySongCount` | {count, plural, =1{1 song} other{{count} songs}} | lib/app/router.dart:72 |
| `playerAutoSkipCountdown` | {seconds, plural, =1{Skipping to the next song in 1 second.} other{Skipping to the next song in {seconds} seconds.}} | lib/app/router.dart:72 |
| `playerSaved1Song` | {count, plural, =1{Saved 1 song to “{name}”.} other{Saved {count} songs to “{name}”.}} | lib/app/router.dart:72 |
| `playlistsOtherRemovals` | {count, plural, =1{the other removal} other{the other {count} removals}} | lib/app/router.dart:72 |
| `playlistsSongLongerLibrary` | {missingCount, plural, =1{{missingCount} song is no longer in your library.} other{{missingCount} songs are no longer in your library.}} | lib/app/router.dart:72 |
| `settings1AlbumUnread` | {count, plural, =1{1 album unread, } other{{unreadAlbumCount} albums unread, }} | lib/app/router.dart:72 |
| `settings1Track` | {count, plural, =1{1 track was} other{{saved} tracks were}} | lib/app/router.dart:72 |
| `settings1UpcomingTrack` | {count, plural, =1{1 upcoming track} other{{count} upcoming tracks}} | lib/app/router.dart:72 |
| `settingsFileFolderNameArenValidUtf` | {count, plural, =1{{count} file or folder has a name that aren’t valid UTF-8, often from an old Windows copy or a share mounted without UTF-8, so Linthra can’t open it. Renaming it makes the music show up.} other{{count} files or folders have names that aren’t valid UTF-8, often from an old Windows copy or a share mounted without UTF-8, so Linthra can’t open them. Renaming them makes the music show up.}} | lib/app/router.dart:72 |
| `shared1HourAgo` | {hours, plural, =1{1 hour ago} other{{hours} hours ago}} | lib/app/router.dart:72 |
| `shared1MinuteAgo` | {minutes, plural, =1{1 minute ago} other{{minutes} minutes ago}} | lib/app/router.dart:72 |
| `shared1MonthAgo` | {months, plural, =1{1 month ago} other{{months} months ago}} | lib/app/router.dart:72 |
| `shared1WeekAgo` | {weeks, plural, =1{1 week ago} other{{weeks} weeks ago}} | lib/app/router.dart:72 |
| `shared1YearAgo` | {years, plural, =1{1 year ago} other{{years} years ago}} | lib/app/router.dart:72 |
| `sharedFavoriteCount` | {count, plural, =1{1 favorite} other{{count} favorites}} | lib/app/router.dart:72 |
| `sharedPlaylistCount` | {count, plural, =1{1 playlist} other{{count} playlists}} | lib/app/router.dart:72 |
| `sharedTrackCount` | {count, plural, =1{1 track} other{{count} tracks}} | lib/app/router.dart:72 |
| `sharedTrackWasCount` | {count, plural, =1{1 track was} other{{count} tracks were}} | lib/app/router.dart:72 |
| `sourceUnopenableNames` | {count, plural, =1{{count} file or folder has a name that isn’t valid UTF-8, often from an old Windows copy or a share mounted without UTF-8, so Linthra can’t open it. Renaming it makes the music show up.} other{{count} files or folders have names that aren’t valid UTF-8, often from an old Windows copy or a share mounted without UTF-8, so Linthra can’t open them. Renaming them makes the music show up.}} | lib/app/router.dart:72 |
| `aboutTagline` | Linthra — a free, open-source, local-first music player. Your library, your files, your playback. | lib/app/router.dart:182 |
| `coreUnsupported` | unsupported | lib/app/router.dart:206 |
| `appUsed` | Already used by {other}. | lib/app/shortcuts/keyboard_shortcuts_controller.dart:66 |
| `settingsUsed` | Already used by {shortcut}. | lib/app/shortcuts/keyboard_shortcuts_controller.dart:66 |
| `settingsPlayback` | Playback | lib/app/shortcuts/shortcut_action.dart:42 |
| `appNavigation` | Navigation | lib/app/shortcuts/shortcut_action.dart:45 |
| `navigationLibrary` | Library | lib/app/shortcuts/shortcut_action.dart:49 |
| `appHelp` | Help | lib/app/shortcuts/shortcut_action.dart:52 |
| `appPlayPause` | Play / pause | lib/app/shortcuts/shortcut_action.dart:136 |
| `appStartPauseWhateverLoaded` | Start or pause whatever is loaded. | lib/app/shortcuts/shortcut_action.dart:137 |
| `appNextTrack` | Next track | lib/app/shortcuts/shortcut_action.dart:150 |
| `appSkipNextTrackQueue` | Skip to the next track in the queue. | lib/app/shortcuts/shortcut_action.dart:151 |
| `appPreviousTrack` | Previous track | lib/app/shortcuts/shortcut_action.dart:162 |
| `appGoBackPreviousTrack` | Go back to the previous track. | lib/app/shortcuts/shortcut_action.dart:163 |
| `appSearch` | Search | lib/app/shortcuts/shortcut_action.dart:174 |
| `appOpenQuickSearch` | Open quick search. | lib/app/shortcuts/shortcut_action.dart:175 |
| `appGoLibraryTab` | Go to the Library tab. | lib/app/shortcuts/shortcut_action.dart:187 |
| `playerQueue` | Queue | lib/app/shortcuts/shortcut_action.dart:195 |
| `appShowHideWhatNext` | Show or hide what is up next. | lib/app/shortcuts/shortcut_action.dart:196 |
| `playerNowPlaying` | Now Playing | lib/app/shortcuts/shortcut_action.dart:204 |
| `appOpenFullScreenPlayer` | Open the full-screen player. | lib/app/shortcuts/shortcut_action.dart:205 |
| `appShortcutHelp` | Shortcut help | lib/app/shortcuts/shortcut_action.dart:216 |
| `appShowEveryShortcutWhatBound` | Show every shortcut and what it is bound to. | lib/app/shortcuts/shortcut_action.dart:217 |
| `appAddKeyModifierCtrlK` | Add a key to the modifier, such as Ctrl and K. | lib/app/shortcuts/shortcut_binding.dart:45 |
| `appAddCtrlAltSuperKeyStill` | Add Ctrl, Alt or Super, so the key still works when you type. | lib/app/shortcuts/shortcut_binding.dart:47 |
| `appLinthraUsesKeyMoveAroundClose` | Linthra uses this key to move around and close things. | lib/app/shortcuts/shortcut_binding.dart:49 |
| `appMediaKeysReachLinthraThroughDesktop` | Media keys already reach Linthra through your desktop. | lib/app/shortcuts/shortcut_binding.dart:51 |
| `appFocusedRowUsesReorderOpenMenu` | A focused row already uses this to reorder or to open its menu. | lib/app/shortcuts/shortcut_binding.dart:53 |
| `appDesktopUsesCloseWindow` | Your desktop uses this to close the window. | lib/app/shortcuts/shortcut_binding.dart:55 |
| `appCtrl` | Ctrl | lib/app/shortcuts/shortcut_binding.dart:375 |
| `appAlt` | Alt | lib/app/shortcuts/shortcut_binding.dart:376 |
| `appShift` | Shift | lib/app/shortcuts/shortcut_binding.dart:377 |
| `appSuper` | Super | lib/app/shortcuts/shortcut_binding.dart:378 |
| `appKeyWithId` | Key {keyId} | lib/app/shortcuts/shortcut_binding.dart:394 |
| `appSpace` | Space | lib/app/shortcuts/shortcut_binding.dart:398 |
| `appLeft` | Left | lib/app/shortcuts/shortcut_binding.dart:399 |
| `appRight` | Right | lib/app/shortcuts/shortcut_binding.dart:400 |
| `appUp` | Up | lib/app/shortcuts/shortcut_binding.dart:401 |
| `appDown` | Down | lib/app/shortcuts/shortcut_binding.dart:402 |
| `appEnter` | Enter | lib/app/shortcuts/shortcut_binding.dart:403 |
| `appEsc` | Esc | lib/app/shortcuts/shortcut_binding.dart:405 |
| `appTab` | Tab | lib/app/shortcuts/shortcut_binding.dart:406 |
| `appHome` | Home | lib/app/shortcuts/shortcut_binding.dart:407 |
| `appEnd` | End | lib/app/shortcuts/shortcut_binding.dart:408 |
| `appPage` | Page Up | lib/app/shortcuts/shortcut_binding.dart:409 |
| `appPageDown` | Page Down | lib/app/shortcuts/shortcut_binding.dart:410 |
| `appBackspace` | Backspace | lib/app/shortcuts/shortcut_binding.dart:411 |
| `playlistsDelete` | Delete | lib/app/shortcuts/shortcut_binding.dart:412 |
| `appComma` | Comma | lib/app/shortcuts/shortcut_binding.dart:413 |
| `appPeriod` | Period | lib/app/shortcuts/shortcut_binding.dart:414 |
| `appSlash` | Slash | lib/app/shortcuts/shortcut_binding.dart:415 |
| `diagnosticsSignSettings` | Sign in to {sourceName} in Settings. | lib/app/shortcuts/shortcut_binding.dart:431 |
| `diagnosticsSignSettingsContinue` | Sign in to {sourceName} again in Settings to continue. | lib/app/shortcuts/shortcut_binding.dart:431 |
| `jellyfinVersionLineProduct` | Jellyfin {version} · {product} | lib/app/shortcuts/shortcut_binding.dart:431 |
| `plexConnectedTo` | Connected to {where}. | lib/app/shortcuts/shortcut_binding.dart:431 |
| `plexConnectedToVersion` | Connected to {where} (Plex Media Server {version}). | lib/app/shortcuts/shortcut_binding.dart:431 |
| `plexFoundServerAcceptedToken` | Found your Plex Media Server{version} and it accepted the token. | lib/app/shortcuts/shortcut_binding.dart:431 |
| `settingsFoundPlexMediaServerAcceptedToken` | Found your Plex Media Server{version} and it accepted the token. | lib/app/shortcuts/shortcut_binding.dart:431 |
| `settingsString5` | {current} | lib/app/shortcuts/shortcut_binding.dart:431 |
| `settingsString6` | {preset} | lib/app/shortcuts/shortcut_binding.dart:431 |
| `subsonicConnectedTo` | Connected to {product} {version}. | lib/app/shortcuts/shortcut_binding.dart:431 |
| `subsonicConnectedToNoVersion` | Connected to {product}. | lib/app/shortcuts/shortcut_binding.dart:431 |
| `coreLinthra` | Linthra | lib/core/app_info.dart:3 |
| `coreMusicBeautifullyYours` | Your music, beautifully yours. | lib/core/app_info.dart:4 |
| `dataString` | {code} {message} | lib/core/app_info.dart:51 |
| `subsonicString` | {error} {error2} | lib/core/app_info.dart:51 |
| `plexPasteTokenHint` | Already have an X-Plex-Token? Paste the server address and the token — it is stored only on this device. | lib/core/app_info.dart:75 |
| `coreChannelStable` | Stable | lib/core/app_info.dart:77 |
| `coreChannelAlpha` | Alpha | lib/core/app_info.dart:81 |
| `coreChannelBeta` | Beta | lib/core/app_info.dart:84 |
| `coreChannelReleaseCandidate` | Release candidate | lib/core/app_info.dart:87 |
| `coreReleaseCandidate` | Release candidate | lib/core/app_info.dart:87 |
| `coreUnknownAlbum` | Unknown Album | lib/core/catalog/library_grouping.dart:45 |
| `coreUnknownArtist` | Unknown Artist | lib/core/catalog/library_grouping.dart:48 |
| `diagnosticsNotSelected` | not selected | lib/core/catalog/search_tokens.dart:27 |
| `diagnosticsNotPersisted` | not persisted | lib/core/catalog/search_tokens.dart:28 |
| `diagnosticsPersisted` | persisted | lib/core/catalog/search_tokens.dart:28 |
| `coreJellyfin` | Jellyfin | lib/core/catalog/source_capability.dart:10 |
| `onboardingNavidromeSubsonic` | Navidrome / Subsonic | lib/core/catalog/source_capability.dart:11 |
| `corePlex` | Plex | lib/core/catalog/source_capability.dart:12 |
| `coreLocalMusic` | Local music | lib/core/catalog/source_capability.dart:13 |
| `coreUnknownSource` | Unknown source | lib/core/catalog/source_capability.dart:14 |
| `corePreferDefaultProvider` | Prefer default provider | lib/core/catalog/source_strategy.dart:18 |
| `coreUseDefaultSourceOrderLinthraStill` | Use your default source order. Linthra still falls back to another copy if it fails. | lib/core/catalog/source_strategy.dart:19 |
| `corePreferLocalCache` | Prefer local/cache | lib/core/catalog/source_strategy.dart:26 |
| `corePlayDownloadedDeviceCopyBestBattery` | Play a downloaded or on-device copy when there is one. Best for battery and data. | lib/core/catalog/source_strategy.dart:27 |
| `corePreferHighestQuality` | Prefer highest quality | lib/core/catalog/source_strategy.dart:35 |
| `corePlayHigherQualityCopyLinthraKnows` | Play the higher-quality copy when Linthra knows the quality; otherwise keep your default order. | lib/core/catalog/source_strategy.dart:36 |
| `corePreferLowerDataUsage` | Prefer lower data usage | lib/core/catalog/source_strategy.dart:43 |
| `corePlayCachedDeviceCopyFirstLighter` | Play a cached/on-device copy first, then the lighter server copy when Linthra knows the bitrate. | lib/core/catalog/source_strategy.dart:44 |
| `coreStrategyAutomatic` | Automatic (balanced) | lib/core/catalog/source_strategy.dart:52 |
| `coreUseCachedDeviceCopiesHandyOtherwise` | Use cached/on-device copies when handy, otherwise your default order. | lib/core/catalog/source_strategy.dart:53 |
| `diagnosticsLinthraDiagnostics` | Linthra diagnostics | lib/core/diagnostics/app_diagnostics.dart:261 |
| `diagnosticsAppVersion` | App version: {appVersion} | lib/core/diagnostics/app_diagnostics.dart:262 |
| `jellyfinAppVersion` | App version: {appVersion} | lib/core/diagnostics/app_diagnostics.dart:262 |
| `diagnosticsAndroidVersion` | Android: {version} | lib/core/diagnostics/app_diagnostics.dart:263 |
| `diagnosticsAndroidSdk` | Android SDK: {sdk} | lib/core/diagnostics/app_diagnostics.dart:264 |
| `diagnosticsAbi` | ABI: {abis} | lib/core/diagnostics/app_diagnostics.dart:266 |
| `diagnosticsFlacDecoding` | FLAC decoding: {decoding} | lib/core/diagnostics/app_diagnostics.dart:267 |
| `diagnosticsPlatformAudioDecodersDataPlatformaudioformatsIsempty` | Platform audio decoders: {isEmpty} | lib/core/diagnostics/app_diagnostics.dart:269 |
| `diagnosticsDevice` | Device: {model} | lib/core/diagnostics/app_diagnostics.dart:271 |
| `diagnosticsJellyfinState` | Jellyfin: {state} | lib/core/diagnostics/app_diagnostics.dart:272 |
| `diagnosticsJellyfinServer` | Jellyfin server: {jellyfinServer} | lib/core/diagnostics/app_diagnostics.dart:273 |
| `diagnosticsSubsonicState` | Subsonic: {state} | lib/core/diagnostics/app_diagnostics.dart:274 |
| `diagnosticsSubsonicServer` | Subsonic server: {subsonicServer} | lib/core/diagnostics/app_diagnostics.dart:275 |
| `diagnosticsSubsonicSync` | Subsonic sync: {state} | lib/core/diagnostics/app_diagnostics.dart:277 |
| `diagnosticsSubsonicTracks` | Subsonic tracks: {count} | lib/core/diagnostics/app_diagnostics.dart:279 |
| `diagnosticsLibraryTracks` | Library tracks: {count} | lib/core/diagnostics/app_diagnostics.dart:281 |
| `diagnosticsUnavailableTracksHiddenDeleted` | Unavailable tracks (hidden, not deleted): {count} | lib/core/diagnostics/app_diagnostics.dart:283 |
| `diagnosticsLocalFolderDataLocalfolderselected` | Local folder: {localFolderSelected} | lib/core/diagnostics/app_diagnostics.dart:286 |
| `diagnosticsLocalFolderAccessDataLocalpersistedpermission` | Local folder access: {localPersistedPermission} | lib/core/diagnostics/app_diagnostics.dart:288 |
| `diagnosticsLocalScanRecursive` | Local scan recursive: {value} | lib/core/diagnostics/app_diagnostics.dart:292 |
| `diagnosticsLocalSupportedTypesDataLocalsupportedextensionsJoin` | Local supported types: {join} | lib/core/diagnostics/app_diagnostics.dart:295 |
| `diagnosticsLocalScanError` | Local scan error: {error} | lib/core/diagnostics/app_diagnostics.dart:297 |
| `diagnosticsLocalScanStatusOk` | Local scan status: ok | lib/core/diagnostics/app_diagnostics.dart:299 |
| `diagnosticsPlaybackOutput` | Playback output: {output} | lib/core/diagnostics/app_diagnostics.dart:302 |
| `diagnosticsPlaybackState` | Playback state: {status} | lib/core/diagnostics/app_diagnostics.dart:304 |
| `diagnosticsCurrentTrack` | Current track: {trackHash} | lib/core/diagnostics/app_diagnostics.dart:306 |
| `diagnosticsPlaybackLastBackground` | Playback at last background: {state} | lib/core/diagnostics/app_diagnostics.dart:308 |
| `diagnosticsLastLifecycle` | Last lifecycle: {state} | lib/core/diagnostics/app_diagnostics.dart:310 |
| `diagnosticsNotificationPermission` | Notification permission: {permission} | lib/core/diagnostics/app_diagnostics.dart:312 |
| `diagnosticsLastErrorDataLasterrorkind` | Last error: {lastErrorKind} | lib/core/diagnostics/app_diagnostics.dart:313 |
| `jellyfinLastErrorLasterrorkind` | Last error: {lastErrorKind} | lib/core/diagnostics/app_diagnostics.dart:313 |
| `diagnosticsLastInterruption` | Last interruption: {kind} | lib/core/diagnostics/app_diagnostics.dart:315 |
| `diagnosticsCastAvailable` | Cast available: {value} | lib/core/diagnostics/app_diagnostics.dart:316 |
| `diagnosticsCastConnected` | Cast connected: {value} | lib/core/diagnostics/app_diagnostics.dart:317 |
| `diagnosticsAndroidAutoSupported` | Android Auto supported: {value} | lib/core/diagnostics/app_diagnostics.dart:318 |
| `diagnosticsOfflineCache` | Offline cache: {state} | lib/core/diagnostics/app_diagnostics.dart:319 |
| `diagnosticsSmartPreCache` | Smart pre-cache: {state} | lib/core/diagnostics/app_diagnostics.dart:321 |
| `diagnosticsLocalScanVisitedFilesFoldersAudio` | Local scan: visited {files} files, {folders} folders, audio {count}, imported {imported}, skipped {skipped}, read failures {failures}{localScanUnopenableNames} | lib/core/diagnostics/app_diagnostics.dart:332 |
| `diagnosticsCacheUsedOfLimit` | Cache: {used} of {limit} | lib/core/diagnostics/app_diagnostics.dart:345 |
| `diagnosticsUnknownScheme` | unknown scheme | lib/core/diagnostics/app_diagnostics.dart:366 |
| `diagnosticsCustomPort` | custom port | lib/core/diagnostics/app_diagnostics.dart:370 |
| `diagnosticsDefaultPort` | default port | lib/core/diagnostics/app_diagnostics.dart:370 |
| `diagnosticsLocalNetworkLocalName` | local network (.local name) | lib/core/diagnostics/app_diagnostics.dart:394 |
| `diagnosticsUnknownNetworkHostname` | unknown network (hostname) | lib/core/diagnostics/app_diagnostics.dart:395 |
| `diagnosticsLocalNetwork` | local network | lib/core/diagnostics/app_diagnostics.dart:421 |
| `diagnosticsVpnCgnatRange` | VPN/CGNAT range | lib/core/diagnostics/app_diagnostics.dart:425 |
| `diagnosticsUnknownNetwork` | unknown network | lib/core/diagnostics/app_diagnostics.dart:427 |
| `diagnosticsPublicNetwork` | public network | lib/core/diagnostics/app_diagnostics.dart:428 |
| `coreNo` | no | lib/core/diagnostics/app_diagnostics.dart:457 |
| `coreYes` | yes | lib/core/diagnostics/app_diagnostics.dart:457 |
| `coreDisabled` | disabled | lib/core/diagnostics/app_diagnostics.dart:459 |
| `coreEnabled` | enabled | lib/core/diagnostics/app_diagnostics.dart:459 |
| `diagnosticsLinthraBugReport` | # Linthra bug report | lib/core/diagnostics/bug_report.dart:37 |
| `diagnosticsWhatHappened` | ## What happened | lib/core/diagnostics/bug_report.dart:42 |
| `diagnosticsStepsReproduce` | ## Steps to reproduce | lib/core/diagnostics/bug_report.dart:45 |
| `diagnosticsExpectedBehavior` | ## Expected behavior | lib/core/diagnostics/bug_report.dart:48 |
| `diagnosticsRecentAppEvents` | ## Recent app events | lib/core/diagnostics/bug_report.dart:60 |
| `diagnosticsBugReport` | Bug report | lib/core/diagnostics/bug_report.dart:88 |
| `diagnosticsNoneDeviceEngineHost` | none (no on-device engine on this host) | lib/core/diagnostics/linux_playback_diagnostics.dart:12 |
| `diagnosticsProbedNothingPlaying` | not probed (nothing playing) | lib/core/diagnostics/linux_playback_diagnostics.dart:26 |
| `diagnosticsLibmpvFound` | libmpv not found | lib/core/diagnostics/linux_playback_diagnostics.dart:45 |
| `diagnosticsLibmpvCouldLoaded` | libmpv could not be loaded | lib/core/diagnostics/linux_playback_diagnostics.dart:50 |
| `diagnosticsLibmpvCompatible` | libmpv is not compatible | lib/core/diagnostics/linux_playback_diagnostics.dart:55 |
| `diagnosticsBackendStart` | backend did not start | lib/core/diagnostics/linux_playback_diagnostics.dart:59 |
| `diagnosticsSystemDefault` | system default | lib/core/diagnostics/linux_playback_diagnostics.dart:76 |
| `diagnosticsLinthraLinuxPlaybackDiagnostics` | Linthra Linux playback diagnostics | lib/core/diagnostics/linux_playback_diagnostics.dart:377 |
| `diagnosticsBackendLine` | Backend: {backend} | lib/core/diagnostics/linux_playback_diagnostics.dart:378 |
| `diagnosticsBackendRuntime` | Backend runtime: {problem} | lib/core/diagnostics/linux_playback_diagnostics.dart:380 |
| `diagnosticsLibmpvLabel` | libmpv: {label} | lib/core/diagnostics/linux_playback_diagnostics.dart:381 |
| `diagnosticsLibmpvVersion` | libmpv version: {version} | lib/core/diagnostics/linux_playback_diagnostics.dart:382 |
| `diagnosticsMpvProperty` | mpv {key}: {value} | lib/core/diagnostics/linux_playback_diagnostics.dart:387 |
| `diagnosticsOutputSelectionDataOutputselectionsupported` | Output selection: {outputSelectionSupported} | lib/core/diagnostics/linux_playback_diagnostics.dart:388 |
| `diagnosticsOutputsFoundUnknownBackendAnswer` | Outputs found: unknown (the backend did not answer) | lib/core/diagnostics/linux_playback_diagnostics.dart:391 |
| `diagnosticsOutputsFound` | Outputs found: {count} | lib/core/diagnostics/linux_playback_diagnostics.dart:393 |
| `diagnosticsSelectedOutput` | Selected output: {output} | lib/core/diagnostics/linux_playback_diagnostics.dart:394 |
| `diagnosticsSelectedOutputRemembered` | Selected output remembered: {value} | lib/core/diagnostics/linux_playback_diagnostics.dart:396 |
| `diagnosticsSavedOutputUnavailableUsingSystemDefault` | Saved output: unavailable (using the system default) | lib/core/diagnostics/linux_playback_diagnostics.dart:398 |
| `diagnosticsLastOutputSwitchRefused` | Last output switch: refused by backend | lib/core/diagnostics/linux_playback_diagnostics.dart:399 |
| `diagnosticsSuspendResumeRecoveryDataSuspendrecoveryenabled` | Suspend/resume recovery: {suspendRecoveryEnabled} | lib/core/diagnostics/linux_playback_diagnostics.dart:400 |
| `diagnosticsKindViaDriver` | {kind}, via {driver} | lib/core/diagnostics/linux_playback_diagnostics.dart:410 |
| `diagnosticsRecentFailuresNone` | Recent playback failures: none | lib/core/diagnostics/linux_playback_diagnostics.dart:415 |
| `diagnosticsRecentPlaybackFailuresNone` | Recent playback failures: none | lib/core/diagnostics/linux_playback_diagnostics.dart:415 |
| `diagnosticsFailureCount` | {kind} ×{count} | lib/core/diagnostics/linux_playback_diagnostics.dart:420 |
| `diagnosticsRecentFailures` | Recent playback failures: {failures} | lib/core/diagnostics/linux_playback_diagnostics.dart:422 |
| `diagnosticsRecentPlaybackFailures` | Recent playback failures: {body} | lib/core/diagnostics/linux_playback_diagnostics.dart:422 |
| `diagnosticsServer` | the server | lib/core/diagnostics/playback_failure_report.dart:54 |
| `diagnosticsServer2` | your {name} server | lib/core/diagnostics/playback_failure_report.dart:55 |
| `diagnosticsServerUnreachable` | Server unreachable | lib/core/diagnostics/playback_failure_report.dart:61 |
| `diagnosticsConnectionDropped` | Connection dropped | lib/core/diagnostics/playback_failure_report.dart:62 |
| `diagnosticsServerSentWebPage` | Server sent a web page | lib/core/diagnostics/playback_failure_report.dart:64 |
| `diagnosticsStreamAvailable` | Stream not available | lib/core/diagnostics/playback_failure_report.dart:67 |
| `diagnosticsServerConnectionProblem` | Server or connection problem | lib/core/diagnostics/playback_failure_report.dart:68 |
| `diagnosticsLocalFileUnavailable` | Local file unavailable | lib/core/diagnostics/playback_failure_report.dart:70 |
| `diagnosticsSignRequired` | Sign-in required | lib/core/diagnostics/playback_failure_report.dart:71 |
| `diagnosticsAudioCouldnDecoded` | Audio couldn't be decoded | lib/core/diagnostics/playback_failure_report.dart:74 |
| `diagnosticsTrackPlayed` | This track can't be played | lib/core/diagnostics/playback_failure_report.dart:75 |
| `diagnosticsAudioEngineUnavailable` | Audio engine unavailable | lib/core/diagnostics/playback_failure_report.dart:77 |
| `diagnosticsLinthraCouldnReach` | Linthra couldn't reach {_server}. | lib/core/diagnostics/playback_failure_report.dart:84 |
| `diagnosticsConnectionDroppedTrackPlaying` | The connection to {_server} dropped while this track was playing. | lib/core/diagnostics/playback_failure_report.dart:86 |
| `diagnosticsServerAnsweredWebPageInsteadOfAudio` | {server} answered with a web page instead of the audio. | lib/core/diagnostics/playback_failure_report.dart:89 |
| `diagnosticsServerAnsweredNotAudioCouldPlay` | {server} answered, but not with audio Linthra could play. | lib/core/diagnostics/playback_failure_report.dart:92 |
| `diagnosticsServerNoStreamForTrack` | {server} didn't have a stream for this track when Linthra asked. | lib/core/diagnostics/playback_failure_report.dart:95 |
| `diagnosticsPlaybackStoppedLinthraCouldnTellWhy` | Playback stopped, and Linthra couldn't tell why. | lib/core/diagnostics/playback_failure_report.dart:98 |
| `diagnosticsLinthraCouldnGetTrack` | Linthra couldn't get this track from {_server}. | lib/core/diagnostics/playback_failure_report.dart:99 |
| `diagnosticsFileIsnWhereLibraryReadMay` | The file isn't where your library has it, or can't be read there. It may have been moved or deleted, or its drive may be disconnected. | lib/core/diagnostics/playback_failure_report.dart:102 |
| `diagnosticsAccountSigned` | No account is signed in for {_server}. | lib/core/diagnostics/playback_failure_report.dart:107 |
| `diagnosticsServerTurnedSignInDown` | {server} turned the current sign-in down. | lib/core/diagnostics/playback_failure_report.dart:108 |
| `diagnosticsAudioEngineCouldnPlayTrackAudio` | The audio engine couldn't play this track's audio. That can be a format this device can't decode or a damaged file, and Linthra can't tell which. | lib/core/diagnostics/playback_failure_report.dart:111 |
| `diagnosticsAudioEngineMachineIsnWorkingTrack` | The audio engine on this machine isn't working, so no track can play until it is. | lib/core/diagnostics/playback_failure_report.dart:115 |
| `diagnosticsAccountSetServerAnsweredLastCheck` | Your {name} account is set up, and the server answered the last check. | lib/core/diagnostics/playback_failure_report.dart:127 |
| `diagnosticsAccountStillSetLastCheckCouldn` | Your {name} account is still set up. The last check couldn't reach the server. | lib/core/diagnostics/playback_failure_report.dart:129 |
| `diagnosticsAccountStillSetServerTurnedSign` | Your {name} account is still set up, but the server turned its sign-in down on the last check. | lib/core/diagnostics/playback_failure_report.dart:132 |
| `diagnosticsAccountSet` | No {name} account is set up. | lib/core/diagnostics/playback_failure_report.dart:134 |
| `diagnosticsLinthraTriedTrackManyTimesRetry` | Linthra already tried this track again as many times as it will, so Retry isn't offered any more. | lib/core/diagnostics/playback_failure_report.dart:146 |
| `diagnosticsSignPageProxyFrontServerAnswers` | A sign-in page or a proxy in front of the server answers like this. Check the server address in Settings. | lib/core/diagnostics/playback_failure_report.dart:154 |
| `diagnosticsTryMomentPlayAnotherCopySong` | Try again in a moment, or play another copy of the song if one is offered. | lib/core/diagnostics/playback_failure_report.dart:158 |
| `diagnosticsCheckDeviceConnectionServerTry` | Check this device's connection to the server, then try again. | lib/core/diagnostics/playback_failure_report.dart:160 |
| `diagnosticsReconnectDrivePutFileBackTry` | Reconnect the drive or put the file back, then try again. If the file moved, a rescan of its folder finds it. | lib/core/diagnostics/playback_failure_report.dart:164 |
| `diagnosticsPlayAnotherCopySongOfferedSkip` | Play another copy of the song if one is offered, or skip it. | lib/core/diagnostics/playback_failure_report.dart:173 |
| `diagnosticsInstallLibmpvDistributionTry` | Install libmpv from your distribution, then try again. | lib/core/diagnostics/playback_failure_report.dart:177 |
| `diagnosticsLibmpvCouldnLoadedReinstallDistributionTry` | libmpv is there but couldn't be loaded. Reinstall it from your distribution, then try again. | lib/core/diagnostics/playback_failure_report.dart:179 |
| `diagnosticsLibmpvMachineDoesnMatchBuildLinthra` | The libmpv on this machine doesn't match this build of Linthra. Install your distribution's own libmpv, then try again. | lib/core/diagnostics/playback_failure_report.dart:182 |
| `diagnosticsLibmpvLoadedAudioBackendDidnStart` | libmpv loaded, but the audio backend didn't start. The diagnostics below help with a bug report. | lib/core/diagnostics/playback_failure_report.dart:186 |
| `diagnosticsAudioRuntimeMachineLibmpvNeedsAttention` | The audio runtime on this machine (libmpv) needs attention. Fix it, then try again. | lib/core/diagnostics/playback_failure_report.dart:188 |
| `diagnosticsAnotherSource` | another source | lib/core/diagnostics/playback_failure_report.dart:253 |
| `diagnosticsLinthraPlaybackFailure` | Linthra playback failure | lib/core/diagnostics/playback_failure_report.dart:260 |
| `playerSource` | Source: {source} | lib/core/diagnostics/playback_failure_report.dart:267 |
| `diagnosticsStatus` | {source} status: {status} | lib/core/diagnostics/playback_failure_report.dart:269 |
| `diagnosticsLastSourceCheck` | Last source check: {availability} | lib/core/diagnostics/playback_failure_report.dart:271 |
| `diagnosticsOffered` | Offered: {offered} | lib/core/diagnostics/playback_failure_report.dart:274 |
| `diagnosticsLinuxAudioRuntime` | Linux audio runtime: {runtime} | lib/core/diagnostics/playback_failure_report.dart:275 |
| `settingsString2` | {label}: {value} | lib/core/diagnostics/safe_event_log.dart:70 |
| `coreAudioCd` | Audio CD | lib/core/models/audio_cd.dart:19 |
| `coreCdTrackTitle` | Track {number} | lib/core/models/audio_cd.dart:24 |
| `coreSystemDefault` | System default | lib/core/models/audio_output_device.dart:30 |
| `coreNothingDownload` | Nothing to download. | lib/core/models/bulk_download_summary.dart:188 |
| `coreEverySongAvailableOffline` | Every song in “{label}” is already available offline. | lib/core/models/bulk_download_summary.dart:190 |
| `coreNoSpaceForRest` | {progress} There is not enough cache space for the rest. Free up space or raise the cache limit in Settings.{eviction} | lib/core/models/bulk_download_summary.dart:202 |
| `coreStoppedSummary` | Stopped. {progress}{eviction} | lib/core/models/bulk_download_summary.dart:207 |
| `coreAvailableOffline` | “{label}” is available offline. | lib/core/models/bulk_download_summary.dart:211 |
| `coreSongsAvailableOffline` | All {total} songs from “{label}” are available offline. | lib/core/models/bulk_download_summary.dart:212 |
| `settingsString4` | {toUpperCase}{substring} | lib/core/models/bulk_download_summary.dart:213 |
| `coreDownloadedSongs` | Downloaded {offlineNow} of {total} songs from “{label}”. | lib/core/models/bulk_download_summary.dart:236 |
| `coreReOfflineStartAutomaticallyReBack` | You're offline. It will start automatically when you're back online. | lib/core/models/bulk_download_summary.dart:253 |
| `coreReOfflineStartAutomaticallyReBack2` | You're offline. They will start automatically when you're back online. | lib/core/models/bulk_download_summary.dart:255 |
| `coreQuitLinthra` | Quit Linthra | lib/core/models/desktop_close_behavior.dart:27 |
| `coreKeepPlayingBackground` | Keep playing in the background | lib/core/models/desktop_close_behavior.dart:29 |
| `corePlaybackStopsAppCloses` | Playback stops and the app closes. | lib/core/models/desktop_close_behavior.dart:37 |
| `coreWindowHidesMusicKeepsPlayingLinthra` | The window hides while music keeps playing. Linthra quits on its own once the queue ends. | lib/core/models/desktop_close_behavior.dart:39 |
| `corePlaybackProblem` | Playback problem | lib/core/models/playback_failure.dart:136 |
| `coreFileUnavailable` | File unavailable | lib/core/models/playback_failure.dart:137 |
| `shellSignNeeded` | Sign-in needed | lib/core/models/playback_failure.dart:138 |
| `corePlayTrack` | Can't play this track | lib/core/models/playback_failure.dart:139 |
| `coreLocalFile` | LOCAL FILE | lib/core/models/playback_source.dart:24 |
| `coreStreamingDirect` | STREAMING DIRECT | lib/core/models/playback_source.dart:26 |
| `coreOfflineCache` | OFFLINE CACHE | lib/core/models/playback_source.dart:28 |
| `playlistsNavidrome` | Navidrome | lib/core/models/playlist.dart:29 |
| `coreRecentlyAdded` | Recently added | lib/core/models/smart_playlist.dart:56 |
| `coreNewLibrary` | New in your library | lib/core/models/smart_playlist.dart:57 |
| `playerRecentlyPlayed` | Recently played | lib/core/models/smart_playlist.dart:62 |
| `coreJumpBack` | Jump back in | lib/core/models/smart_playlist.dart:63 |
| `corePlayed` | Most played | lib/core/models/smart_playlist.dart:68 |
| `coreSongsReach` | The songs you reach for | lib/core/models/smart_playlist.dart:69 |
| `favoritesFavorites` | Favorites | lib/core/models/smart_playlist.dart:74 |
| `playlistsTracksVeLiked` | Tracks you’ve liked | lib/core/models/smart_playlist.dart:75 |
| `downloadsDownloaded` | Downloaded | lib/core/models/smart_playlist.dart:80 |
| `coreAvailableOffline2` | Available offline | lib/core/models/smart_playlist.dart:81 |
| `coreRandomMix` | Random mix | lib/core/models/smart_playlist.dart:86 |
| `coreFreshShuffleEveryTime` | A fresh shuffle every time | lib/core/models/smart_playlist.dart:87 |
| `coreNeverPlayed` | Never played | lib/core/models/smart_playlist.dart:92 |
| `coreHiddenGemsHavenHeardYet` | Hidden gems you haven’t heard yet | lib/core/models/smart_playlist.dart:93 |
| `coreSupported` | supported | lib/core/native/frb_generated.dart:2481 |
| `coreRustCoreAsyncBridgeStartLinthra` | The Rust core's async bridge did not start. Linthra cannot read local files without it; reinstall the app, or rebuild it with Rust installed. | lib/core/native/linthra_bridge.dart:37 |
| `coreRustCoreLiblinthraCoreMissingVersion` | The Rust core (liblinthra_core) is missing, or not the version this app was built with (ABI {abiVersion}). Linthra cannot run without it; reinstall the app, or rebuild it with Rust installed. | lib/core/native/linthra_core.dart:29 |
| `coreRustCoreCouldHashInput` | The Rust core could not hash its input. | lib/core/native/native_hash.dart:39 |
| `coreConnectionClosedWithoutAnswer` | The connection closed without an answer | lib/core/native/rust_http_client.dart:84 |
| `coreRequestTimed` | The request timed out | lib/core/native/rust_http_client.dart:110 |
| `coreServerCouldReached` | The server could not be reached | lib/core/native/rust_http_client.dart:111 |
| `coreServerSentInvalidAnswer` | The server sent an invalid answer | lib/core/native/rust_http_client.dart:112 |
| `coreRequestCouldMade` | The request could not be made | lib/core/native/rust_http_client.dart:113 |
| `coreDownloadsLimitedWiFiTurnAllow` | Downloads are limited to Wi-Fi. Turn on "Allow mobile data" in Settings to download over mobile data. | lib/core/repositories/download_repository.dart:33 |
| `coreReOfflineDownloadStartAutomaticallyRe` | You're offline. This download will start automatically when you're back online. | lib/core/repositories/download_repository.dart:36 |
| `coreEnoughCacheSpaceFreeSpaceRaise` | Not enough cache space. Free up space or raise the cache limit in Settings, then try again. | lib/core/repositories/download_repository.dart:52 |
| `coreOfflineDownloadRecordsCouldSaved` | The offline download records could not be saved. | lib/core/repositories/download_store.dart:255 |
| `coreDeviceKeyringAvailableStoreSecurely` | This device has no keyring available to store it securely. | lib/core/repositories/secure_storage_exception.dart:56 |
| `coreUnlockKeyringTry` | Unlock your keyring and try again. | lib/core/repositories/secure_storage_exception.dart:58 |
| `coreKeyringRefused` | Your keyring refused access to Linthra. | lib/core/repositories/secure_storage_exception.dart:60 |
| `settingsTry` | Try again. | lib/core/repositories/secure_storage_exception.dart:62 |
| `coreBuiltLibflacFallbackAvailable` | built-in libFLAC fallback available | lib/core/services/audio_decoder_capabilities.dart:76 |
| `coreBuiltLibflacFallbackLoaded` | built-in libFLAC fallback not loaded | lib/core/services/audio_decoder_capabilities.dart:77 |
| `corePlatformDecoderFirstFlacplatformdecodersJoin` | platform decoder first ({join} | lib/core/services/audio_decoder_capabilities.dart:78 |
| `coreBuiltFallbackLibflacPlatformDecoder` | built-in fallback (libFLAC), no platform decoder | lib/core/services/audio_decoder_capabilities.dart:81 |
| `coreUnavailablePlatformDecoderFallbackLoaded` | unavailable (no platform decoder, fallback not loaded) | lib/core/services/audio_decoder_capabilities.dart:83 |
| `castCastingTemporarilyTurnedOffVersionSecurity` | Casting is temporarily turned off in this version while a security fix is finished. Everything else — local playback, downloads, and your servers — works as usual, and your queue and settings are untouched. | lib/core/services/cast/cast_containment.dart:50 |
| `castSourceDeclaredWhatHandoffDelegatesTreated` | No source declared what this handoff delegates, so it is treated as handing the receiver account-level access. | lib/core/services/cast/cast_media_access.dart:69 |
| `castNothingDelegatedReceiver` | Nothing is delegated to a receiver. | lib/core/services/cast/cast_media_access.dart:77 |
| `castReceiverGivenItemAddressPhoneStops` | The receiver is given a one-item address on this phone that stops working when the cast session ends. The server credential stays on the phone. | lib/core/services/cast/cast_media_access.dart:92 |
| `castCouldnStartCastingNetworkCastingOff` | Couldn't start casting on this network, so casting is off for this session. Nothing was sent to the cast device. | lib/core/services/cast/cast_media_relay.dart:12 |
| `castLinthraVerifyDeviceYetWonSend` | Linthra can't verify this device yet, so it won't send your music to it. | lib/core/services/cast/cast_receiver_trust.dart:171 |
| `castTrackLocalFileCastingPlaysStreamed` | This track is a local file. Casting plays streamed (Jellyfin/Subsonic) tracks only — a receiver can't reach files on this device. | lib/core/services/cast/default_cast_service.dart:67 |
| `castCouldnChangeCastVolumePlaybackUnaffected` | Couldn't change the cast volume. Playback is unaffected. | lib/core/services/cast/default_cast_service.dart:71 |
| `castCouldnSearchCastDevicesCheckWi` | Couldn't search for cast devices. Check your Wi-Fi and try again. | lib/core/services/cast/default_cast_service.dart:199 |
| `castCouldnConnect` | Couldn't connect to {deviceName}. | lib/core/services/cast/default_cast_service.dart:269 |
| `castCouldnCastTrack` | Couldn't cast this track. | lib/core/services/cast/default_cast_service.dart:371 |
| `castCouldnStartPlayback` | Couldn't start playback on {deviceName}. | lib/core/services/cast/default_cast_service.dart:420 |
| `castLinthraCouldnConfirmDevicePickedStopped` | Linthra couldn't confirm that this is the device you picked, so it stopped. | lib/core/services/cast/trust_gated_cast_transport.dart:318 |
| `castLinthraCouldnFinishCheckingDeviceDidn` | Linthra couldn't finish checking that device, so it didn't send anything to it. | lib/core/services/cast/trust_gated_cast_transport.dart:328 |
| `castIsnDeviceLinthraCastBeforeStopped` | This isn't the same device Linthra cast to before, so it stopped. If you replaced it, forget it in the cast list and try again. | lib/core/services/cast/trust_gated_cast_transport.dart:332 |
| `castLinthraCouldnVerifyDeviceDidnSend` | Linthra couldn't verify that device, so it didn't send anything to it. | lib/core/services/cast/trust_gated_cast_transport.dart:336 |
| `castLinthraStoppedCastingDeviceBecauseCouldn` | Linthra stopped casting to that device because it couldn't keep verifying it. | lib/core/services/cast/trust_gated_cast_transport.dart:444 |
| `coreSelectMusicFolder` | Select your music folder | lib/core/services/file_picker_folder_picker_service.dart:31 |
| `coreSourceErrorEngineStopped` | Source error: the engine stopped on its own | lib/core/services/just_audio_playback_controller.dart:70 |
| `coreFileStillLinthraCouldnReadMay` | This file is still there, but Linthra couldn't read it. It may be damaged, or the drive it's on or its permissions may be getting in the way. | lib/core/services/just_audio_playback_controller.dart:1365 |
| `coreLinthraCouldnReadFileMayBeen` | Linthra couldn't read this file. It may have been moved or deleted, the drive it lives on may not be connected, or the file may be damaged. If it moved, rescan your music folders. | lib/core/services/just_audio_playback_controller.dart:1372 |
| `coreCouldnReachMusicServerCheckConnection` | Couldn't reach your music server. Check your connection and try again. | lib/core/services/just_audio_playback_controller.dart:1548 |
| `coreCouldnPlayTrack` | Couldn't play this track. | lib/core/services/just_audio_playback_controller.dart:2763 |
| `coreCouldnPlayTrackAvailableSource` | Couldn't play this track from any available source. | lib/core/services/just_audio_playback_controller.dart:2798 |
| `coreTrackFormatIsnSupportedDevice` | This track's format isn't supported on this device. | lib/core/services/just_audio_playback_controller.dart:3020 |
| `coreCouldnStreamTrack` | Couldn't stream this track. | lib/core/services/just_audio_playback_controller.dart:3089 |
| `coreLinthraAndroidauto` | Linthra.AndroidAuto | lib/core/services/linthra_audio_handler.dart:26 |
| `coreNone` | none | lib/core/services/linthra_audio_handler.dart:585 |
| `libraryShuffle` | Shuffle | lib/core/services/linthra_audio_handler.dart:918 |
| `playerFavorite` | Favorite | lib/core/services/linthra_audio_handler.dart:923 |
| `coreLinthraPlayback` | Linthra playback | lib/core/services/linthra_audio_handler.dart:1113 |
| `coreBeenDisposed` | has been disposed | lib/core/services/linux_playback_controller.dart:370 |
| `coreChooseRetry` |  Then choose Retry. | lib/core/services/linux_playback_runtime.dart:192 |
| `coreRestartLinthraLoadedCopyLibmpvPick` |  Then restart Linthra: it has already loaded a copy of libmpv and will not pick up a new one until it starts again. | lib/core/services/linux_playback_runtime.dart:202 |
| `coreAudioEngineMissingInstallLinthraNothing` | The audio engine is missing from this install of Linthra, so nothing can play. Reinstalling Linthra from Flathub restores it. | lib/core/services/linux_playback_runtime.dart:212 |
| `coreLinthraBundledAudioEngineWouldLoad` | Linthra's bundled audio engine would not load, so nothing can play. Reinstalling Linthra from Flathub usually fixes this. | lib/core/services/linux_playback_runtime.dart:217 |
| `coreLinthraAudioEngineStartNothingPlay` | Linthra's audio engine did not start, so nothing can play. Reinstalling Linthra from Flathub usually fixes this. | lib/core/services/linux_playback_runtime.dart:220 |
| `coreLinthraPlaysAudioThroughLibmpvSystem` | Linthra plays audio through libmpv, and this system does not have a copy it can use. Install or reinstall your distribution's libmpv package (libmpv2 on Debian and Ubuntu, mpv-libs on Fedora, mpv on Arch). | lib/core/services/linux_playback_runtime.dart:226 |
| `coreLinthraFoundLibmpvSystemCouldLoad` | Linthra found libmpv on this system but could not load it, so nothing can play. Reinstalling your distribution's libmpv package usually fixes this. | lib/core/services/linux_playback_runtime.dart:231 |
| `coreSystemLibmpvCompatibleLinthraNothingPlay` | This system's libmpv is not compatible with Linthra, so nothing can play. Updating it through your package manager should fix it. | lib/core/services/linux_playback_runtime.dart:235 |
| `coreLinthraAudioEngineStartNothingPlay2` | Linthra's audio engine did not start, so nothing can play. Check that libmpv is installed and working. | lib/core/services/linux_playback_runtime.dart:238 |
| `coreLocalNetworkAccessOffLinthraReach` | Local network access is off for Linthra, so it can't reach a server on your network. Turn it on in Android settings: Apps > Linthra > Permissions > Nearby devices. | lib/core/services/local_network/local_network_access.dart:219 |
| `coreLinthraNeedsLocalNetworkAccessReach` | Linthra needs local network access to reach a server on your network. Allow it when Android asks, or under Settings > Connections > Local network access. | lib/core/services/local_network/local_network_access.dart:223 |
| `coreFileIsnWhereLinthraLastSaw` | This file isn't where Linthra last saw it. It may have been moved or deleted, or the drive it lives on may not be connected. Rescan your music folders to update the library. | lib/core/services/local_playable_uri_resolver.dart:69 |
| `librarySongs` | Songs | lib/core/services/media_browser_tree.dart:745 |
| `libraryAlbums` | Albums | lib/core/services/media_browser_tree.dart:746 |
| `libraryArtists` | Artists | lib/core/services/media_browser_tree.dart:747 |
| `navigationPlaylists` | Playlists | lib/core/services/media_browser_tree.dart:749 |
| `settingsOffline` | Offline | lib/core/services/media_browser_tree.dart:753 |
| `coreSyncLibraryFirst` | Sync your library first | lib/core/services/media_browser_tree.dart:771 |
| `coreAlbumsYet` | No albums yet | lib/core/services/media_browser_tree.dart:784 |
| `coreArtistsYet` | No artists yet | lib/core/services/media_browser_tree.dart:806 |
| `playlistsPlaylistsYet` | No playlists yet | lib/core/services/media_browser_tree.dart:839 |
| `favoritesFavoritesYet` | No favorites yet | lib/core/services/media_browser_tree.dart:860 |
| `coreOfflineTracksYet` | No offline tracks yet | lib/core/services/media_browser_tree.dart:869 |
| `settingsTracks` | {count} tracks | lib/core/services/media_browser_tree.dart:1042 |
| `librarySongs3` | {count} songs | lib/core/services/media_browser_tree.dart:1049 |
| `playlistsSongs` | {length} songs | lib/core/services/media_browser_tree.dart:1049 |
| `playerNext` | Next | lib/core/services/mpris/mpris_player_object.dart:93 |
| `playerPrevious` | Previous | lib/core/services/mpris/mpris_player_object.dart:94 |
| `playerPause` | Pause | lib/core/services/mpris/mpris_player_object.dart:95 |
| `downloadsStop` | Stop | lib/core/services/mpris/mpris_player_object.dart:97 |
| `libraryPlay` | Play | lib/core/services/mpris/mpris_player_object.dart:98 |
| `playerVolume` | Volume | lib/core/services/mpris/mpris_player_object.dart:133 |
| `corePlaying` | Playing from {source} | lib/core/services/playback_source_label.dart:76 |
| `coreKeepPlayingMusicWindowClosed` | Keep playing music with the window closed | lib/core/services/portal_background_permission.dart:45 |
| `coreAppearOfflineConnectNetworkStreamTrack` | You appear to be offline. Connect to a network to stream this track, or play a downloaded copy. | lib/core/services/reachability_aware_playable_uri_resolver.dart:321 |
| `coreMusicServerIsnRespondingRightNow` | Your music server isn't responding right now. | lib/core/services/reachability_aware_playable_uri_resolver.dart:327 |
| `coreCouldnReachMusicServerMayOffline` | Couldn't reach your music server. It may be offline. | lib/core/services/reachability_aware_playable_uri_resolver.dart:336 |
| `coreTrackPlayedRightNow` | This track can't be played right now. | lib/core/services/routing_playable_uri_resolver.dart:30 |
| `coreRemoteDownloaderFetchTrack` | No remote downloader can fetch this track. | lib/core/services/routing_remote_track_downloader.dart:32 |
| `coreSessionExpiredSignKeepStreaming` | Your session expired. Sign in again to keep streaming. | lib/core/services/stream_interruption.dart:84 |
| `coreConnectionDroppedStreamingCheckConnectionTry` | The connection dropped while streaming. Check your connection and try again. | lib/core/services/stream_interruption.dart:102 |
| `corePlaybackInterruptedTrying` | Playback was interrupted. Trying again… | lib/core/services/stream_interruption.dart:107 |
| `coreAudioPlaybackAvailablePlatformYet` | Audio playback is not available on this platform yet. | lib/core/services/unsupported_playback_controller.dart:36 |
| `audiobookshelfEnterAudiobookshelfUsername` | Enter your Audiobookshelf username. | lib/core/sources/audiobookshelf/audiobookshelf_authenticator.dart:52 |
| `audiobookshelfCouldnReachServerCheckAddressRe` | Couldn't reach the server. Check the address and that you're online. | lib/core/sources/audiobookshelf/audiobookshelf_exception.dart:53 |
| `audiobookshelfUsernamePasswordAcceptedServer` | Your username or password was not accepted by the server. | lib/core/sources/audiobookshelf/audiobookshelf_exception.dart:63 |
| `audiobookshelfAudiobookshelfSignLongerValidSignSettings` | Your Audiobookshelf sign-in is no longer valid. Sign out in Settings, then sign in again to keep browsing. | lib/core/sources/audiobookshelf/audiobookshelf_exception.dart:75 |
| `audiobookshelfAddressRespondedDoesnLookLikeAudiobookshelf` | That address responded, but it doesn't look like an Audiobookshelf server. Double-check the URL. | lib/core/sources/audiobookshelf/audiobookshelf_exception.dart:83 |
| `audiobookshelfAudiobookshelfServerReportedErrorHttpTry` | The Audiobookshelf server reported an error (HTTP {statusCode}). Try again in a moment. | lib/core/sources/audiobookshelf/audiobookshelf_exception.dart:90 |
| `audiobookshelfAudiobookshelfServerReturnedResponseLinthraCould` | Your Audiobookshelf server returned a response Linthra could not use. It may be running an unsupported version. | lib/core/sources/audiobookshelf/audiobookshelf_exception.dart:98 |
| `audiobookshelfDoesnLookLikeValidWebAddress` | That doesn't look like a valid web address. | lib/core/sources/audiobookshelf/audiobookshelf_server_url.dart:54 |
| `audiobookshelfAddressMissingServerNameEG` | The address is missing a server name, e.g. audiobooks.example.com | lib/core/sources/audiobookshelf/audiobookshelf_server_url.dart:59 |
| `audiobookshelfPortMustNumber165535E` | The port must be a number from 1 to 65535, e.g. :13378 | lib/core/sources/audiobookshelf/audiobookshelf_server_url.dart:62 |
| `settingsUsername` | Username | lib/core/sources/jellyfin/http_jellyfin_client.dart:116 |
| `jellyfinEnterJellyfinUsername` | Enter your Jellyfin username. | lib/core/sources/jellyfin/jellyfin_authenticator.dart:60 |
| `jellyfinReceiverGivenJellyfinStreamUrlCarrying` | The receiver is given a Jellyfin stream URL carrying the session access token, which reaches the whole account and keeps working until the server revokes it. | lib/core/sources/jellyfin/jellyfin_cast_media_resolver.dart:61 |
| `jellyfinSignJellyfinBeforeCastingTrack` | Sign in to Jellyfin before casting this track. | lib/core/sources/jellyfin/jellyfin_cast_media_resolver.dart:79 |
| `jellyfinJellyfinSessionExpiredSignCast` | Your Jellyfin session expired. Sign in again to cast. | lib/core/sources/jellyfin/jellyfin_cast_media_resolver.dart:125 |
| `jellyfinCouldnCastTrackJellyfinServer` | Couldn't cast this track from your Jellyfin server. | lib/core/sources/jellyfin/jellyfin_cast_media_resolver.dart:138 |
| `jellyfinLinthraJellyfinDiagnostics` | Linthra Jellyfin diagnostics | lib/core/sources/jellyfin/jellyfin_diagnostics.dart:29 |
| `diagnosticsConnectionState` | Connection: {state} | lib/core/sources/jellyfin/jellyfin_diagnostics.dart:31 |
| `jellyfinServerName` | Server name: {serverName} | lib/core/sources/jellyfin/jellyfin_diagnostics.dart:33 |
| `diagnosticsProduct` | Product: {name} | lib/core/sources/jellyfin/jellyfin_diagnostics.dart:35 |
| `jellyfinServerVersion` | Server version: {serverVersion} | lib/core/sources/jellyfin/jellyfin_diagnostics.dart:37 |
| `jellyfinVersionSupport` | Version support: {label} | lib/core/sources/jellyfin/jellyfin_diagnostics.dart:38 |
| `jellyfinServerHost` | Server host: {serverHost} | lib/core/sources/jellyfin/jellyfin_diagnostics.dart:40 |
| `settingsLanguageSystem` | System | lib/core/sources/jellyfin/jellyfin_endpoints.dart:25 |
| `playlistsName` | Name | lib/core/sources/jellyfin/jellyfin_endpoints.dart:201 |
| `playerLyrics` | Lyrics | lib/core/sources/jellyfin/jellyfin_endpoints.dart:293 |
| `downloadsDownloadAction` | Download | lib/core/sources/jellyfin/jellyfin_endpoints.dart:359 |
| `jellyfinCouldnReachServerCheckAddressRe` | Couldn't reach the server. Check the address and that you're online. If your server is behind Cloudflare, make sure the tunnel is running. | lib/core/sources/jellyfin/jellyfin_exception.dart:74 |
| `jellyfinAddressRespondedDoesnLookLikeJellyfin` | That address responded, but it doesn't look like a Jellyfin server. Double-check the URL — if you use Cloudflare, confirm the domain points to your Jellyfin instance. | lib/core/sources/jellyfin/jellyfin_exception.dart:86 |
| `jellyfinJellyfinServerReportedErrorHttpTry` | The Jellyfin server reported an error (HTTP {statusCode}). Try again in a moment. | lib/core/sources/jellyfin/jellyfin_exception.dart:93 |
| `jellyfinServerReturnedWebPageInsteadAudio` | Your server returned a web page instead of audio. Check your Cloudflare/Jellyfin access. | lib/core/sources/jellyfin/jellyfin_exception.dart:100 |
| `jellyfinJellyfinDidnReturnAudioStreamTrack` | Jellyfin didn't return an audio stream for this track. | lib/core/sources/jellyfin/jellyfin_exception.dart:106 |
| `jellyfinTrackIsnAvailableStreamServerRight` | This track isn't available to stream from your server right now. It may have been moved or removed. | lib/core/sources/jellyfin/jellyfin_exception.dart:111 |
| `jellyfinJellyfinServerReturnedResponseLinthraCould` | Your Jellyfin server returned a response Linthra could not use{statusCode} | lib/core/sources/jellyfin/jellyfin_exception.dart:119 |
| `jellyfinUnexpectedResponseServerHttp` | Unexpected response from the server (HTTP {statusCode}). | lib/core/sources/jellyfin/jellyfin_exception.dart:127 |
| `jellyfinSourceLabel` | Jellyfin · {name} | lib/core/sources/jellyfin/jellyfin_music_source.dart:48 |
| `jellyfinSignJellyfinBeforeStreamingTrack` | Sign in to Jellyfin before streaming this track. | lib/core/sources/jellyfin/jellyfin_playable_uri_resolver.dart:36 |
| `jellyfinJellyfinSessionExpiredSign` | Your Jellyfin session expired. Sign in again. | lib/core/sources/jellyfin/jellyfin_playable_uri_resolver.dart:72 |
| `jellyfinServerReturnedWebPageInsteadAudio2` | Your server returned a web page instead of audio. Check Cloudflare/Jellyfin access. | lib/core/sources/jellyfin/jellyfin_playable_uri_resolver.dart:78 |
| `jellyfinJellyfinReturnAudioStream` | Jellyfin did not return an audio stream. | lib/core/sources/jellyfin/jellyfin_playable_uri_resolver.dart:84 |
| `jellyfinJellyfinServerReturnedResponseLinthraCould2` | Your Jellyfin server returned a response Linthra could not use. It may be running an unsupported version. | lib/core/sources/jellyfin/jellyfin_playable_uri_resolver.dart:89 |
| `jellyfinTrackIsnAvailableStreamServerRight2` | This track isn't available to stream from your server right now. | lib/core/sources/jellyfin/jellyfin_playable_uri_resolver.dart:95 |
| `jellyfinCouldnReachJellyfinServer` | Couldn't reach your Jellyfin server. | lib/core/sources/jellyfin/jellyfin_playable_uri_resolver.dart:101 |
| `jellyfinNewerTested` | newer than tested | lib/core/sources/jellyfin/jellyfin_server_capabilities.dart:86 |
| `jellyfinUntestedOlderRecommended` | untested (older than recommended) | lib/core/sources/jellyfin/jellyfin_server_capabilities.dart:88 |
| `jellyfinAddressMissingServerNameEG` | The address is missing a server name, e.g. music.example.com | lib/core/sources/jellyfin/jellyfin_server_url.dart:56 |
| `jellyfinPortMustNumber165535E` | The port must be a number from 1 to 65535, e.g. :8096 | lib/core/sources/jellyfin/jellyfin_server_url.dart:58 |
| `jellyfinSignedJellyfin` | Not signed in to Jellyfin. | lib/core/sources/jellyfin/jellyfin_track_downloader.dart:47 |
| `jellyfinJellyfinDownloadUrlTrack` | No Jellyfin download URL for this track. | lib/core/sources/jellyfin/jellyfin_track_downloader.dart:56 |
| `jellyfinJellyfinDownloadFailedHttp` | Jellyfin download failed (HTTP {statusCode}). | lib/core/sources/jellyfin/jellyfin_track_downloader.dart:71 |
| `jellyfinJellyfinDownloadFailedServerSendAudio` | Jellyfin download failed (the server did not send audio). | lib/core/sources/jellyfin/jellyfin_track_downloader.dart:79 |
| `jellyfinJellyfinDownloadFailed` | Jellyfin download failed. | lib/core/sources/jellyfin/jellyfin_track_downloader.dart:86 |
| `localLinthraCouldnFinishReadingSelectedFolder` | Linthra couldn't finish reading the selected folder. The drive may have been disconnected while it was being scanned. Reconnect it, or try selecting the folder again. | lib/core/sources/local/audio_file_scanner.dart:53 |
| `localLinthraCouldnFindSelectedFolderMay` | Linthra couldn't find the selected folder. It may have been moved or removed, the drive may not be connected, or access to it was revoked. Try selecting the folder again. | lib/core/sources/local/audio_file_scanner.dart:72 |
| `localLinthraIsnAllowedReadSelectedFolder` | Linthra isn't allowed to read the selected folder. Its permissions may have changed, or access to it was revoked. Check the folder permissions, or select the folder again. | lib/core/sources/local/audio_file_scanner.dart:76 |
| `localLinthraCouldnReachStorageFolderDrive` | Linthra couldn't reach the storage this folder is on. The drive or network share may be disconnected. Reconnect it and try again. | lib/core/sources/local/audio_file_scanner.dart:80 |
| `localLinthraCouldnReadSelectedFolderAccess` | Linthra couldn't read the selected folder. Access to it may have been revoked, or the storage was removed. Try selecting the folder again. | lib/core/sources/local/audio_file_scanner.dart:84 |
| `localSelectedFolderEmptyThoughLibraryMusic` | The selected folder is empty, though your library has music from it. If it's a drive or network share, it may not be mounted. Its music was kept. | lib/core/sources/local/audio_file_scanner.dart:88 |
| `localFolderScannedYetSharedThroughAndroid` | This folder can't be scanned yet. It was shared through Android's Storage Access Framework, which Linthra cannot walk directly on this device. Try selecting a folder on your phone or SD card storage. | lib/core/sources/local/audio_file_scanner.dart:136 |
| `localLinthraResolvedFolderAndroidLettingRead` | Linthra resolved this folder to "{path}", but Android is not letting it read that location. Picking a folder through the system chooser does not by itself grant read access on Android 11+, where shared storage is sandboxed. Choose a folder the app can already read, or wait for the upcoming Storage Access Framework support. | lib/core/sources/local/audio_file_scanner.dart:145 |
| `localAndroidMediastoreMustScannedThroughMedia` | Android MediaStore must be scanned through the media library bridge. | lib/core/sources/local/audio_file_scanner.dart:203 |
| `settingsMusicDevice` | All music on this device | lib/core/sources/local/folder_location.dart:57 |
| `localMusicAudioAccessTurnedOffEnable` | Music and audio access is turned off. Enable it in Android settings or choose a folder instead. | lib/core/sources/local/method_channel_android_media_library.dart:81 |
| `settingsCouldnReadAndroidSharedMusicLibrary` | Couldn't read Android's shared music library. Try again, or choose a folder instead. | lib/core/sources/local/method_channel_android_media_library.dart:87 |
| `localLinthraLongerPermissionReadFolderThrough` | Linthra no longer has permission to read this folder through Android's Storage Access Framework. Select it again to restore access. | lib/core/sources/local/method_channel_saf_document_lister.dart:278 |
| `localCouldnReadFolderThroughAndroidStorage` | Couldn't read this folder through Android's Storage Access Framework. Try selecting it again, or pick a different folder. | lib/core/sources/local/method_channel_saf_document_lister.dart:285 |
| `localSafDocumentTraversalAvailable` | SAF document traversal is not available here. | lib/core/sources/local/saf_document_lister.dart:100 |
| `settingsServerUrl` | Server URL | lib/core/sources/music_provider.dart:203 |
| `plexEnterPlexToken` | Enter your Plex token. | lib/core/sources/plex/plex_authenticator.dart:82 |
| `plexCouldnReachPlexServerCheckAddress` | Couldn't reach your Plex server. Check the address and that you're online. If your server is behind a reverse proxy or tunnel, make sure it is running. | lib/core/sources/plex/plex_exception.dart:69 |
| `plexPlexTokenAcceptedServerCheckToken` | Your Plex token was not accepted by the server. Check that the token is correct and still valid. | lib/core/sources/plex/plex_exception.dart:76 |
| `plexAddressRespondedDoesnLookLikePlex` | That address responded, but it doesn't look like a Plex Media Server. Double-check the URL — point it at the server root (Plex normally listens on port 32400). | lib/core/sources/plex/plex_exception.dart:83 |
| `plexPlexServerReportedErrorHttpTry` | Your Plex server reported an error (HTTP {statusCode}). Try again in a moment. | lib/core/sources/plex/plex_exception.dart:90 |
| `plexItemIsnAvailablePlexServerRight` | This item isn't available from your Plex server right now. It may have been moved or removed. | lib/core/sources/plex/plex_exception.dart:97 |
| `plexPlexServerReturnedResponseLinthraCould` | Your Plex server returned a response Linthra could not use{statusCode} | lib/core/sources/plex/plex_exception.dart:104 |
| `plexUnexpectedResponsePlexServerHttp` | Unexpected response from your Plex server (HTTP {statusCode}). | lib/core/sources/plex/plex_exception.dart:112 |
| `plexCouldnReachPlexTvSignCheck` | Couldn't reach plex.tv to sign you in. Check that you're online, then try again. | lib/core/sources/plex/plex_exception.dart:123 |
| `plexPlexTvReportedErrorHttpTry` | plex.tv reported an error (HTTP {statusCode}). Try again in a moment. | lib/core/sources/plex/plex_exception.dart:129 |
| `plexPlexTvReturnedResponseLinthraCould` | plex.tv returned a response Linthra could not use{statusCode} | lib/core/sources/plex/plex_exception.dart:135 |
| `plexPlexSignExpiredBeforeFinishedChoose` | Your Plex sign-in expired before it finished. Choose "Connect with Plex" to try again. | lib/core/sources/plex/plex_exception.dart:146 |
| `plexPlexTvDidnAcceptSignRequest` | plex.tv didn't accept the sign-in request. Try connecting again. | lib/core/sources/plex/plex_exception.dart:152 |
| `plexCouldnReachPlexServerAddressesMake` | Couldn't reach your Plex server at any of its addresses. Make sure it's online and reachable from this device, then try again. | lib/core/sources/plex/plex_exception.dart:161 |
| `plexCouldnOpenPlexSignPageBrowser` | Couldn't open the Plex sign-in page in a browser on this device. Try again, or use manual setup below. | lib/core/sources/plex/plex_exception.dart:169 |
| `plexSourceLabel` | Plex · {name} | lib/core/sources/plex/plex_music_source.dart:62 |
| `plexConnectPlexServerSettingsBeforeStreaming` | Connect to your Plex server in Settings before streaming this track. | lib/core/sources/plex/plex_playable_uri_resolver.dart:38 |
| `plexTrackPlayableFilePlexServer` | This track has no playable file on your Plex server. | lib/core/sources/plex/plex_playable_uri_resolver.dart:62 |
| `plexPlexSessionRejectedServerConnectSettings` | Your Plex session was rejected by the server. Connect again in Settings with a new token. | lib/core/sources/plex/plex_playable_uri_resolver.dart:78 |
| `plexServerReturnedWebPageInsteadAudio` | Your server returned a web page instead of audio. Check your reverse proxy / server address. | lib/core/sources/plex/plex_playable_uri_resolver.dart:84 |
| `plexTrackIsnAvailablePlexServerRight` | This track isn't available from your Plex server right now. | lib/core/sources/plex/plex_playable_uri_resolver.dart:90 |
| `plexPlexServerReturnedResponseLinthraCould2` | Your Plex server returned a response Linthra could not use. It may be running an unsupported version. | lib/core/sources/plex/plex_playable_uri_resolver.dart:95 |
| `plexCouldnReachPlexServer` | Couldn't reach your Plex server. | lib/core/sources/plex/plex_playable_uri_resolver.dart:102 |
| `plexAddressMissingServerNameEG` | The address is missing a server name, e.g. 192.168.1.10:32400 | lib/core/sources/plex/plex_server_url.dart:57 |
| `plexPortMustNumber165535E` | The port must be a number from 1 to 65535, e.g. :32400 | lib/core/sources/plex/plex_server_url.dart:59 |
| `plexSignedPlexServer` | Not signed in to your Plex server. | lib/core/sources/plex/plex_track_downloader.dart:51 |
| `plexPlexDownloadUrlTrack` | No Plex download URL for this track. | lib/core/sources/plex/plex_track_downloader.dart:60 |
| `plexPlexDownloadFailedHttp` | Plex download failed (HTTP {statusCode}). | lib/core/sources/plex/plex_track_downloader.dart:74 |
| `plexPlexDownloadFailedServerSendAudio` | Plex download failed (the server did not send audio). | lib/core/sources/plex/plex_track_downloader.dart:82 |
| `plexPlexDownloadFailed` | Plex download failed. | lib/core/sources/plex/plex_track_downloader.dart:89 |
| `coreUntitled` | Untitled | lib/core/sources/plex/plex_track_mapper.dart:62 |
| `coreConfiguredServerUnreachable` | configured (server unreachable) | lib/core/sources/source_availability.dart:133 |
| `coreConfiguredAuthenticationError` | configured (authentication error) | lib/core/sources/source_availability.dart:135 |
| `coreConfiguredChecked` | configured (not checked) | lib/core/sources/source_availability.dart:142 |
| `coreSubsonicName` | Subsonic | lib/core/sources/subsonic/subsonic_api.dart:37 |
| `subsonicEnterUsername` | Enter your username. | lib/core/sources/subsonic/subsonic_authenticator.dart:116 |
| `subsonicEnterPassword` | Enter your password. | lib/core/sources/subsonic/subsonic_authenticator.dart:126 |
| `subsonicReceiverGivenSubsonicStreamUrlCarrying` | The receiver is given a Subsonic stream URL carrying the salted credential, which reaches the whole account and stays valid until the password changes. | lib/core/sources/subsonic/subsonic_cast_media_resolver.dart:53 |
| `subsonicSignSubsonicNavidromeServerBeforeCasting` | Sign in to your Subsonic/Navidrome server before casting this track. | lib/core/sources/subsonic/subsonic_cast_media_resolver.dart:71 |
| `subsonicSubsonicSessionRejectedSignCast` | Your Subsonic session was rejected. Sign in again to cast. | lib/core/sources/subsonic/subsonic_cast_media_resolver.dart:117 |
| `subsonicCouldnCastTrackMusicServer` | Couldn't cast this track from your music server. | lib/core/sources/subsonic/subsonic_cast_media_resolver.dart:130 |
| `subsonicCouldnReachServerCheckAddressRe` | Couldn't reach the server. Check the address and that you're online. If your server is behind a reverse proxy or Cloudflare, make sure it is running. | lib/core/sources/subsonic/subsonic_exception.dart:71 |
| `subsonicServerRedirectedRequestLegacySignLinthra` | Your server redirected the request. With legacy sign-in, Linthra only sends your password to the exact address you entered, so sign in with the address your server redirects to. | lib/core/sources/subsonic/subsonic_exception.dart:96 |
| `subsonicAddressRespondedDoesnLookLikeSubsonic` | That address responded, but it doesn't look like a Subsonic-compatible server (such as Navidrome). Double-check the URL — point it at the server root, not a sub-page. | lib/core/sources/subsonic/subsonic_exception.dart:115 |
| `subsonicMusicServerReportedErrorStatuscodeNull` | Your music server reported an error{statusCode} | lib/core/sources/subsonic/subsonic_exception.dart:122 |
| `subsonicTrackIsnAvailableServerRightNow` | This track isn't available from your server right now. It may have been moved or removed. | lib/core/sources/subsonic/subsonic_exception.dart:130 |
| `subsonicMusicServerReturnedResponseLinthraCould` | Your music server returned a response Linthra could not use{statusCode} | lib/core/sources/subsonic/subsonic_exception.dart:137 |
| `subsonicPlaylistManySongsSendServerRequest` | This playlist has too many songs to send to your server in one request: the server, or a proxy in front of it, turned it down as too large (HTTP 413). Raise the proxy's request size limit. | lib/core/sources/subsonic/subsonic_exception.dart:151 |
| `subsonicPlaylistManySongsSendServerRequest2` | This playlist has too many songs to send to your server in one request: the server, or a proxy in front of it, turned it down as too long (HTTP {statusCode}). Raise the proxy's URL length limit, or use a server version that supports OpenSubsonic form posts. | lib/core/sources/subsonic/subsonic_exception.dart:155 |
| `subsonicSourceLabel` | Subsonic · {name} | lib/core/sources/subsonic/subsonic_music_source.dart:63 |
| `subsonicLibraryWalkLostTrackItself` | The library walk lost track of itself. | lib/core/sources/subsonic/subsonic_music_source.dart:213 |
| `subsonicSignSubsonicNavidromeServerBeforeStreaming` | Sign in to your Subsonic/Navidrome server before streaming this track. | lib/core/sources/subsonic/subsonic_playable_uri_resolver.dart:36 |
| `subsonicSubsonicSessionRejectedSign` | Your Subsonic session was rejected. Sign in again. | lib/core/sources/subsonic/subsonic_playable_uri_resolver.dart:67 |
| `subsonicServerReturnedWebPageInsteadAudio` | Your server returned a web page instead of audio. Check your reverse proxy / Cloudflare access. | lib/core/sources/subsonic/subsonic_playable_uri_resolver.dart:72 |
| `subsonicTrackIsnAvailableServerRightNow2` | This track isn't available from your server right now. | lib/core/sources/subsonic/subsonic_playable_uri_resolver.dart:78 |
| `subsonicMusicServerReturnedResponseLinthraCould2` | Your music server returned a response Linthra could not use. It may be running an unsupported version. | lib/core/sources/subsonic/subsonic_playable_uri_resolver.dart:83 |
| `subsonicCouldnReachMusicServer` | Couldn't reach your music server. | lib/core/sources/subsonic/subsonic_playable_uri_resolver.dart:90 |
| `subsonicCouldnMakeSecureConnectionMusicServer` | Couldn't make a secure connection to your music server. | lib/core/sources/subsonic/subsonic_playable_uri_resolver.dart:96 |
| `subsonicFailed` | {what} failed: {kind} | lib/core/sources/subsonic/subsonic_playback_reporter.dart:209 |
| `subsonicFailedUnexpected` | {what} failed: unexpected | lib/core/sources/subsonic/subsonic_playback_reporter.dart:211 |
| `subsonicPortMustNumber165535E` | The port must be a number from 1 to 65535, e.g. :4533 | lib/core/sources/subsonic/subsonic_server_url.dart:63 |
| `subsonicSignedSubsonicServer` | Not signed in to your Subsonic server. | lib/core/sources/subsonic/subsonic_track_downloader.dart:48 |
| `subsonicDownloadUrlTrack` | No download URL for this track. | lib/core/sources/subsonic/subsonic_track_downloader.dart:57 |
| `subsonicDownloadFailedHttp` | Download failed (HTTP {statusCode}). | lib/core/sources/subsonic/subsonic_track_downloader.dart:75 |
| `subsonicDownloadFailedServerSendAudio` | Download failed (the server did not send audio). | lib/core/sources/subsonic/subsonic_track_downloader.dart:84 |
| `subsonicDownloadFailed` | Download failed. | lib/core/sources/subsonic/subsonic_track_downloader.dart:91 |
| `dataCatalogClosed` | The catalog is closed. | lib/data/database/catalog_database.dart:62 |
| `dataDownloadEndedBeforeArrived` | The download ended before all of it arrived. | lib/data/repositories/cache_download_repository.dart:938 |
| `dataCouldnSaveDownloadDeviceMayStorage` | Couldn't save the download. Your device may be out of storage space. Free up some space, then try again. | lib/data/repositories/cache_download_repository.dart:1635 |
| `dataRemoteDownloaderConfigured` | No remote downloader is configured. | lib/data/repositories/download_repository_provider.dart:226 |
| `dataCacheFileLongerBeingWritten` | This cache file is no longer being written. | lib/data/repositories/in_memory_offline_file_store.dart:70 |
| `dataFailedUnlock` | failed to unlock | lib/data/repositories/secure_session_storage.dart:100 |
| `dataProvidedServiceFiles` | was not provided by any .service files | lib/data/repositories/secure_session_storage.dart:114 |
| `dataName` | no such name | lib/data/repositories/secure_session_storage.dart:115 |
| `dataProvided` | not provided | lib/data/repositories/secure_session_storage.dart:116 |
| `dataAccessDenied` | access denied | lib/data/repositories/secure_session_storage.dart:123 |
| `dataPermissionDenied` | permission denied | lib/data/repositories/secure_session_storage.dart:124 |
| `dataAllowed` | not allowed | lib/data/repositories/secure_session_storage.dart:125 |
| `dataRejectedSendMessage` | rejected send message | lib/data/repositories/secure_session_storage.dart:126 |
| `dataSignedSubsonicNavidrome` | Not signed in to Subsonic/Navidrome. | lib/data/repositories/subsonic_playlist_gateway.dart:89 |
| `dataLinthraClosedBeforeServerConfirmedPlaylist` | Linthra closed before the server confirmed this playlist was created. | lib/data/repositories/synced_playlist_repository.dart:180 |
| `dataGithubSignCancelled` | GitHub sign-in was cancelled. | lib/data/services/http_github_sponsor_client.dart:78 |
| `dataGithubSignCodeExpiredStart` | The GitHub sign-in code expired. Start again. | lib/data/services/http_github_sponsor_client.dart:106 |
| `dataGithubReturnAccessToken` | GitHub did not return an access token. | lib/data/services/http_github_sponsor_client.dart:115 |
| `dataSavedGithubAuthorizationLongerValid` | The saved GitHub authorization is no longer valid. | lib/data/services/http_github_sponsor_client.dart:162 |
| `dataGithubCouldVerifySponsorship` | GitHub could not verify the sponsorship. | lib/data/services/http_github_sponsor_client.dart:169 |
| `dataGithubSponsorAccountFound` | The GitHub sponsor account {sponsorableLogin} was not found. | lib/data/services/http_github_sponsor_client.dart:179 |
| `supportGithubSponsorVerificationConfiguredBuild` | GitHub sponsor verification is not configured in this build. | lib/data/services/http_github_sponsor_client.dart:204 |
| `dataGithubReturnedHttp` | GitHub returned HTTP {statusCode}. | lib/data/services/http_github_sponsor_client.dart:212 |
| `dataGithubReturnedInvalidResponse` | GitHub returned an invalid response. | lib/data/services/http_github_sponsor_client.dart:224 |
| `dataGithubAuthorizationFailed` | GitHub authorization failed: {error}. | lib/data/services/http_github_sponsor_client.dart:237 |
| `appearanceClassic` | Classic | lib/features/appearance/app_icon_variant.dart:81 |
| `appearanceLinthraSignatureVioletOrangeEqualizer` | Linthra's signature violet-to-orange equalizer. | lib/features/appearance/app_icon_variant.dart:82 |
| `appearanceNeon` | Neon | lib/features/appearance/app_icon_variant.dart:91 |
| `appearanceHighEnergyVioletElectricCyan` | High-energy violet into electric cyan. | lib/features/appearance/app_icon_variant.dart:92 |
| `appearanceGold` | Gold | lib/features/appearance/app_icon_variant.dart:101 |
| `appearanceBlackGoldTreatmentMark` | A black-and-gold treatment of the mark. | lib/features/appearance/app_icon_variant.dart:102 |
| `appearanceBlackWhite` | Black & White | lib/features/appearance/app_icon_variant.dart:111 |
| `appearanceStrictlyBlackWhitePureHighContrast` | Strictly black and white — pure, high-contrast, minimal. | lib/features/appearance/app_icon_variant.dart:112 |
| `appearanceAppIconBranding` | App icon & branding | lib/features/appearance/appearance_settings_screen.dart:37 |
| `appearanceLauncherIconUpdatedLaunchersTakeFew` | Launcher icon updated. Some launchers take a few seconds — or a refresh — to show the new icon. | lib/features/appearance/appearance_settings_screen.dart:91 |
| `appearanceIdeaAnotherColorThemeMOpen` | Have an idea for another color theme? I'm open to suggestions. | lib/features/appearance/appearance_settings_screen.dart:110 |
| `appearanceMakeLinthraYours` | Make Linthra yours | lib/features/appearance/appearance_settings_screen.dart:142 |
| `appearanceChooseHowLinthraMarkLooksAcross` | Choose how the Linthra mark looks across the app and, on Android, on your home screen. Classic, Neon, Gold, and Black & White are free for everyone. The optional custom palette below changes colors only — never how Linthra plays, syncs, or stores your music. | lib/features/appearance/appearance_settings_screen.dart:153 |
| `appearanceChooseHowLinthraMarkLooksAcross2` | Choose how the Linthra mark looks across the app and, on Android, on your home screen. Classic, Neon, Gold, and Black & White are free for everyone. | lib/features/appearance/appearance_settings_screen.dart:158 |
| `appearanceChooseSeparateColorsLinthraIdentityPlayback` | Choose separate colors for Linthra’s identity and playback accent. This changes appearance only — never music features. | lib/features/appearance/custom_theme_card.dart:38 |
| `appearanceUseCustomPalette` | Use custom palette | lib/features/appearance/custom_theme_card.dart:55 |
| `appearanceOverrideColorsSelectedAppIconTheme` | Override the colors selected by the app icon theme. | lib/features/appearance/custom_theme_card.dart:57 |
| `appearanceIdentityColor` | Identity color | lib/features/appearance/custom_theme_card.dart:66 |
| `appearancePlaybackAccent` | Playback accent | lib/features/appearance/custom_theme_card.dart:75 |
| `appearanceResetColors` | Reset colors | lib/features/appearance/custom_theme_card.dart:93 |
| `appearanceIncluded` | Included | lib/features/appearance/custom_theme_card.dart:113 |
| `appearanceGithubSponsor` | GitHub Sponsor | lib/features/appearance/custom_theme_card.dart:114 |
| `appearanceMonthlySponsor` | Monthly sponsor | lib/features/appearance/custom_theme_card.dart:115 |
| `appearanceCustomColorPalette` | Custom color palette | lib/features/appearance/custom_theme_card.dart:124 |
| `appearanceCustomColorsUnlockActiveMonthlyGithub` | Custom colors unlock for active monthly GitHub Sponsors. Every built-in icon theme and every core music feature remain free. | lib/features/appearance/custom_theme_card.dart:173 |
| `appearanceSponsorMonthlyGithub` | Sponsor monthly on GitHub | lib/features/appearance/custom_theme_card.dart:192 |
| `appearanceCheckingGithub` | Checking GitHub… | lib/features/appearance/custom_theme_card.dart:209 |
| `appearanceConnectGithub` | Connect GitHub | lib/features/appearance/custom_theme_card.dart:209 |
| `appearanceDisconnectGithub` | Disconnect GitHub | lib/features/appearance/custom_theme_card.dart:234 |
| `appearanceCheck` | Check again | lib/features/appearance/custom_theme_card.dart:244 |
| `appearanceGithubSponsorVerifiedCustomColorsUnlocked` | GitHub Sponsor verified. Custom colors unlocked. | lib/features/appearance/custom_theme_card.dart:288 |
| `appearanceCouldStartGithubAuthorization` | Could not start GitHub authorization. | lib/features/appearance/custom_theme_card.dart:295 |
| `appearanceGithubSponsorVerified` | GitHub Sponsor verified | lib/features/appearance/custom_theme_card.dart:317 |
| `appearanceMonthlySponsorshipActive` | Monthly sponsorship is active. | lib/features/appearance/custom_theme_card.dart:320 |
| `appearanceConnected` | Connected as @{login}. | lib/features/appearance/custom_theme_card.dart:321 |
| `appearanceDisconnect` | Disconnect | lib/features/appearance/custom_theme_card.dart:326 |
| `appearanceColorViolet` | Violet | lib/features/appearance/custom_theme_card.dart:509 |
| `appearanceColorOrange` | Orange | lib/features/appearance/custom_theme_card.dart:510 |
| `appearanceColorCyan` | Cyan | lib/features/appearance/custom_theme_card.dart:511 |
| `appearanceColorBlue` | Blue | lib/features/appearance/custom_theme_card.dart:512 |
| `appearanceColorTeal` | Teal | lib/features/appearance/custom_theme_card.dart:513 |
| `appearanceColorGreen` | Green | lib/features/appearance/custom_theme_card.dart:514 |
| `appearanceColorPink` | Pink | lib/features/appearance/custom_theme_card.dart:516 |
| `appearanceColorRed` | Red | lib/features/appearance/custom_theme_card.dart:517 |
| `appearanceColorWhite` | White | lib/features/appearance/custom_theme_card.dart:518 |
| `appearanceDensity` | Density | lib/features/appearance/desktop_density_card.dart:40 |
| `appearanceCompact` | Compact | lib/features/appearance/desktop_density_controller.dart:72 |
| `appearanceComfortable` | Comfortable | lib/features/appearance/desktop_density_controller.dart:73 |
| `appearanceTighterRowsGridsLibraryFitsScreen` | Tighter rows and grids, so more of your library fits on screen. | lib/features/appearance/desktop_density_controller.dart:85 |
| `appearanceRoomierRowsGridsEasierReadAim` | Roomier rows and grids, easier to read and to aim at. | lib/features/appearance/desktop_density_controller.dart:87 |
| `appearanceAppearance` | Appearance | lib/features/appearance/theme_mode_card.dart:34 |
| `appearanceLinthraFollowsDeviceLightDarkSetting` | Linthra follows your device’s light/dark setting. | lib/features/appearance/theme_mode_card.dart:45 |
| `appearanceLinthraAlwaysUsesThemeWhateverDevice` | Linthra always uses the {theme} theme, whatever your device is set to. | lib/features/appearance/theme_mode_card.dart:46 |
| `appearanceLight` | Light | lib/features/appearance/theme_mode_controller.dart:64 |
| `appearanceDark` | Dark | lib/features/appearance/theme_mode_controller.dart:65 |
| `audiobooksAudiobooks` | Audiobooks | lib/features/audiobooks/audiobooks_screen.dart:56 |
| `audiobooksRefresh` | Refresh | lib/features/audiobooks/audiobooks_screen.dart:62 |
| `audiobooksLoadingAudiobooks` | Loading audiobooks | lib/features/audiobooks/audiobooks_screen.dart:82 |
| `audiobooksAudiobookLibraries` | No audiobook libraries | lib/features/audiobooks/audiobooks_screen.dart:107 |
| `audiobooksAccountSeeBookLibraryAudiobookshelfServer` | This account can't see a book library on your Audiobookshelf server yet. Add one there, then refresh. | lib/features/audiobooks/audiobooks_screen.dart:108 |
| `audiobooksAudiobookshelfServer` | No Audiobookshelf server | lib/features/audiobooks/audiobooks_screen.dart:169 |
| `audiobooksConnectSelfHostedAudiobookshelfServerBrowse` | Connect your self-hosted Audiobookshelf server to browse your audiobooks here. | lib/features/audiobooks/audiobooks_screen.dart:170 |
| `audiobooksSetConnection` | Set up the connection | lib/features/audiobooks/audiobooks_screen.dart:176 |
| `audiobooksTry` | Try again | lib/features/audiobooks/audiobooks_screen.dart:214 |
| `audiobooksAudiobooksYet` | No audiobooks yet | lib/features/audiobooks/audiobooks_screen.dart:296 |
| `audiobooksLibraryEmptyAddBooksAudiobookshelfServer` | This library is empty. Add books on your Audiobookshelf server and scan it, then refresh. | lib/features/audiobooks/audiobooks_screen.dart:297 |
| `audiobooksRead` | Read by {narrator} | lib/features/audiobooks/audiobooks_screen.dart:354 |
| `audiobooksNothingPageCouldReadLibraryThough` | Nothing on this page could be read. There's more in this library, though. | lib/features/audiobooks/audiobooks_screen.dart:387 |
| `audiobooksLoadNextPage` | Load the next page | lib/features/audiobooks/audiobooks_screen.dart:410 |
| `audiobooksLoad` | Load more ({loaded} of {total}) | lib/features/audiobooks/audiobooks_screen.dart:411 |
| `backupFileValidJsonLinthraBackup` | This file is not valid JSON, so it is not a Linthra backup. | lib/features/backup_restore/backup_validation.dart:144 |
| `backupFileLookLikeLinthraBackup` | This file does not look like a Linthra backup. | lib/features/backup_restore/backup_validation.dart:151 |
| `backupFileMissingLinthraBackupMarkerCannot` | This file is missing the Linthra backup marker, so it cannot be restored. | lib/features/backup_restore/backup_validation.dart:171 |
| `backupBackupMissingValidFormatVersionCannot` | This backup is missing a valid format version and cannot be restored. | lib/features/backup_restore/backup_validation.dart:180 |
| `backupBackupReportsInvalidFormatVersion` | This backup reports an invalid format version ({version}). | lib/features/backup_restore/backup_validation.dart:186 |
| `backupBackupMadeNewerVersionLinthraBackup` | This backup was made by a newer version of Linthra (backup format v{version}). Update Linthra to restore it. | lib/features/backup_restore/backup_validation.dart:192 |
| `downloadsDownload` | Download all | lib/features/downloads/collection_download_actions.dart:80 |
| `downloadsDownloading` | Downloading “{label}”. | lib/features/downloads/collection_download_actions.dart:103 |
| `downloadsView` | View | lib/features/downloads/collection_download_actions.dart:107 |
| `downloadsCouldnStartDownloadTryMoment` | Couldn't start that download. Try again in a moment. | lib/features/downloads/collection_download_actions.dart:139 |
| `downloadsAnotherDownloadStillRunningWaitFinish` | Another download is still running. Wait for it to finish, or stop it on the Downloads screen. | lib/features/downloads/collection_download_actions.dart:142 |
| `downloadsMake1SongAvailableOffline` | Make 1 song from “{label}” available offline? | lib/features/downloads/collection_download_actions.dart:150 |
| `downloadsMakeSongsAvailableOffline` | Make all {count} songs from “{label}” available offline? | lib/features/downloads/collection_download_actions.dart:151 |
| `downloadsAnythingDownloadedFetchedWiFiMobile` |  Anything not already downloaded is fetched over Wi-Fi (or mobile data if you have allowed it) and counts towards your cache limit. | lib/features/downloads/collection_download_actions.dart:152 |
| `downloadsLotSongsMayTakeUseLot` |  That is a lot of songs, so it may take a while and use a lot of storage. | lib/features/downloads/collection_download_actions.dart:156 |
| `navigationDownloads` | Downloads | lib/features/downloads/downloads_screen.dart:34 |
| `downloadsDownloadingBatchProgress` | Downloading “{label}”: {completed} of {requested} | lib/features/downloads/downloads_screen.dart:88 |
| `downloadsLoadingDownloads` | Loading downloads | lib/features/downloads/downloads_screen.dart:184 |
| `downloadsCouldnLoadDownloads` | Couldn't load downloads | lib/features/downloads/downloads_screen.dart:191 |
| `downloadsSomethingWentWrongReadingDownloadsTry` | Something went wrong reading your downloads. Try again later. | lib/features/downloads/downloads_screen.dart:193 |
| `downloadsNothingDownloaded` | Nothing downloaded | lib/features/downloads/downloads_screen.dart:199 |
| `downloadsDownloadsStartAppear` | Downloads you start will appear here. | lib/features/downloads/downloads_screen.dart:200 |
| `downloadsProgress` | In progress | lib/features/downloads/downloads_screen.dart:223 |
| `downloadsRetryDownload` | Retry download | lib/features/downloads/downloads_screen.dart:301 |
| `downloadsCancelDownload` | Cancel download | lib/features/downloads/downloads_screen.dart:306 |
| `downloadsQueued` | Queued | lib/features/downloads/downloads_screen.dart:386 |
| `downloadsDownloadFailed` | Download failed | lib/features/downloads/downloads_screen.dart:388 |
| `downloadsDownloadingStatus` | Downloading… | lib/features/downloads/downloads_screen.dart:400 |
| `downloadsDownloadingPercentOf` | Downloading… {percent}%  •  {received} of {total} | lib/features/downloads/downloads_screen.dart:403 |
| `downloadsDownloadingReceived` | Downloading… {received} | lib/features/downloads/downloads_screen.dart:408 |
| `downloadsKeepOffline` | Keep offline | lib/features/downloads/downloads_screen.dart:442 |
| `downloadsUnpin` | Unpin | lib/features/downloads/downloads_screen.dart:442 |
| `downloadsRemoveDownload` | Remove download | lib/features/downloads/downloads_screen.dart:448 |
| `favoritesLoadingFavourites` | Loading favourites | lib/features/favorites/favorites_screen.dart:28 |
| `favoritesUseHeartTrackAdd` | Use the heart on a track to add it here. | lib/features/favorites/favorites_screen.dart:34 |
| `favoritesCouldnLoadFavorites` | Couldn't load your favorites | lib/features/favorites/favorites_screen.dart:57 |
| `helpKeyboardShortcuts` | Keyboard shortcuts | lib/features/help/keyboard_shortcuts_help.dart:81 |
| `helpClose` | Close | lib/features/help/keyboard_shortcuts_help.dart:89 |
| `helpMediaKeysHandledDesktopListed` | Media keys are handled by your desktop, so they are not listed here. | lib/features/help/keyboard_shortcuts_help.dart:165 |
| `helpShortcutsChangedSettingsMusicPlayback` | Shortcuts can be changed in Settings → Music & playback. | lib/features/help/keyboard_shortcuts_help.dart:168 |
| `helpOrAliases` | or {aliases} | lib/features/help/keyboard_shortcuts_help.dart:243 |
| `libraryLoadingAlbum` | Loading album | lib/features/library/album_detail_screen.dart:87 |
| `libraryAlbumFound` | Album not found | lib/features/library/album_detail_screen.dart:112 |
| `libraryMayBeenRemovedLibrary` | It may have been removed from your library. | lib/features/library/album_detail_screen.dart:113 |
| `libraryDownloadSongs` | Download all songs | lib/features/library/album_detail_screen.dart:143 |
| `libraryAddSongsPlaylist` | Add all songs to playlist | lib/features/library/album_detail_screen.dart:153 |
| `libraryCancelSelection` | Cancel selection | lib/features/library/album_detail_screen.dart:281 |
| `librarySelected` | {count} selected | lib/features/library/album_detail_screen.dart:284 |
| `libraryAddPlaylist` | Add to playlist | lib/features/library/album_detail_screen.dart:288 |
| `libraryAlbumActions` | More album actions | lib/features/library/album_detail_screen.dart:416 |
| `libraryLoadingArtist` | Loading artist | lib/features/library/artist_detail_screen.dart:65 |
| `libraryArtistFound` | Artist not found | lib/features/library/artist_detail_screen.dart:83 |
| `libraryMayBeenRemovedLibrary2` | They may have been removed from your library. | lib/features/library/artist_detail_screen.dart:84 |
| `libraryAlbumsSongsCounts` | {albums} • {songs} | lib/features/library/artist_detail_screen.dart:314 |
| `libraryPlay2` | Play all | lib/features/library/artist_detail_screen.dart:347 |
| `libraryShuffle2` | Shuffle all | lib/features/library/artist_detail_screen.dart:353 |
| `librarySelectedMusicSourceLongerConnected` | The selected music source is no longer connected. | lib/features/library/folder_browser_providers.dart:145 |
| `navigationFolders` | Folders | lib/features/library/folders_screen.dart:78 |
| `libraryAddMusicFolder` | Add music folder | lib/features/library/folders_screen.dart:85 |
| `libraryLoadingFolders` | Loading folders | lib/features/library/folders_screen.dart:128 |
| `libraryMusicFoldersYet` | No music folders yet | lib/features/library/folders_screen.dart:253 |
| `libraryAddFolderDeviceConnectJellyfinNavidrome` | Add a folder from this device, or connect Jellyfin or Navidrome / Subsonic to browse its folder hierarchy. | lib/features/library/folders_screen.dart:254 |
| `libraryAddFolder` | Add folder | lib/features/library/folders_screen.dart:262 |
| `libraryDevice` | On this device | lib/features/library/folders_screen.dart:319 |
| `libraryRescanRemoveForgetTheseSettingsConnections` | Rescan, remove or forget these in Settings ▸ Connections ▸ Local music. | lib/features/library/folders_screen.dart:339 |
| `libraryCouldLoadFolders` | Could not load folders from {displayName}. | lib/features/library/folders_screen.dart:440 |
| `libraryMusicFoldersReported` | No music folders reported | lib/features/library/folders_screen.dart:448 |
| `libraryBackPreviousFolder` | Back to previous folder | lib/features/library/folders_screen.dart:522 |
| `libraryCouldOpenFolder` | Could not open this folder. | lib/features/library/folders_screen.dart:541 |
| `libraryFolderEmpty` | This folder is empty | lib/features/library/folders_screen.dart:566 |
| `libraryChildFoldersPlayableSongsFound` | No child folders or playable songs were found. | lib/features/library/folders_screen.dart:568 |
| `libraryCouldnScanFolderTrySelectingPick` | Couldn't scan that folder. Try selecting it again, or pick a different folder. | lib/features/library/library_controller.dart:675 |
| `libraryCouldnOpenMusicLibraryTryRescan` | Couldn't open your music library. Try again, or rescan your music folder. | lib/features/library/library_controller.dart:679 |
| `libraryLoadingLibrary` | Loading your library | lib/features/library/library_screen.dart:416 |
| `librarySongsSyncedCatalog` | No songs in the synced catalog | lib/features/library/library_screen.dart:601 |
| `libraryStillBrowseConnectedServerFolders` | You can still browse the connected server from Folders. | lib/features/library/library_screen.dart:602 |
| `libraryAlbumsSyncedCatalog` | No albums in the synced catalog | lib/features/library/library_screen.dart:616 |
| `librarySortingAlbums` | Sorting your albums | lib/features/library/library_screen.dart:642 |
| `libraryPickAlbumSeeSongs` | Pick an album to see its songs here. | lib/features/library/library_screen.dart:676 |
| `libraryArtistsSyncedCatalog` | No artists in the synced catalog | lib/features/library/library_screen.dart:692 |
| `libraryPickArtistSeeTheirAlbums` | Pick an artist to see their albums here. | lib/features/library/library_screen.dart:722 |
| `librarySortingSongs` | Sorting your songs | lib/features/library/library_screen.dart:770 |
| `libraryRemoveOfflineCopies` | Remove offline copies | lib/features/library/library_screen.dart:815 |
| `libraryRemoveLinthra` | Remove from Linthra | lib/features/library/library_screen.dart:821 |
| `librarySongsAppearSoonReBrowseConnected` | Your songs will appear here as soon as they’re in. You can browse the connected server from Folders meanwhile. | lib/features/library/library_screen.dart:940 |
| `libraryAll` | All | lib/features/library/library_screen.dart:949 |
| `libraryResultsFound` | No results found. | lib/features/library/library_screen.dart:969 |
| `libraryTryDifferentSearch` | Try a different search. | lib/features/library/library_screen.dart:970 |
| `libraryMayTakeMomentSongsAppearSoon` | This may take a moment. Your songs will appear here as soon as they're in. | lib/features/library/library_screen.dart:1007 |
| `libraryMusicFolderIsnAvailable` | Your music folder isn't available | lib/features/library/library_screen.dart:1061 |
| `libraryFoldersArentAvailable` | {count} of your music folders aren't available | lib/features/library/library_screen.dart:1062 |
| `libraryMusicFolderSelected` | No music folder selected | lib/features/library/library_screen.dart:1149 |
| `libraryMusicFound` | No music found | lib/features/library/library_screen.dart:1149 |
| `libraryAndroidMusicLibraryReportedAudioDevice` | Android's music library reported no audio on this device. | lib/features/library/library_screen.dart:1156 |
| `libraryNothingPlayableTurnedMusicFolders` | Nothing playable turned up in your {count} music folders. | lib/features/library/library_screen.dart:1158 |
| `libraryNothingPlayableTurnedN` | Nothing playable turned up in: {displayLabel} | lib/features/library/library_screen.dart:1161 |
| `libraryChooseFolderDeviceScanMusic` | Choose a folder on your device to scan for music. | lib/features/library/library_screen.dart:1163 |
| `libraryChooseFolderLinthraRead` | Choose the folder again so Linthra can read it. | lib/features/library/library_screen.dart:1172 |
| `libraryRescanDevice` | Rescan this device | lib/features/library/library_screen.dart:1185 |
| `libraryRescanFolders` | Rescan folders | lib/features/library/library_screen.dart:1187 |
| `libraryRescanFolder` | Rescan folder | lib/features/library/library_screen.dart:1188 |
| `libraryUseFolderInstead` | Use a folder instead | lib/features/library/library_screen.dart:1196 |
| `libraryAddFolder2` | Add a folder | lib/features/library/library_screen.dart:1198 |
| `libraryChangeFolder` | Change folder | lib/features/library/library_screen.dart:1199 |
| `librarySelectFolder` | Select a folder | lib/features/library/library_screen.dart:1205 |
| `libraryCouldnLoadLibrary` | Couldn't load your library | lib/features/library/library_screen.dart:1232 |
| `libraryRetry` | Retry | lib/features/library/library_screen.dart:1249 |
| `libraryLibrarySyncing` | Your {single} library is syncing | lib/features/library/library_sync_activity.dart:57 |
| `libraryLibrariesSyncing` | Your libraries are syncing | lib/features/library/library_sync_activity.dart:59 |
| `libraryDeviceMusicAccessOff` | Device music access is off | lib/features/library/local_root_problem.dart:100 |
| `libraryLinthraLongerReadDeviceMusicLibrary` | Linthra can no longer read this device's music library. The music it already indexed stays in your library. | lib/features/library/local_root_problem.dart:101 |
| `libraryReEnableMusicAccessAndroidSettings` | Re-enable music access in Android settings, then retry. You can use a folder instead at any time. | lib/features/library/local_root_problem.dart:103 |
| `libraryDeviceMusicRead` | Device music can't be read | lib/features/library/local_root_problem.dart:110 |
| `libraryLinthraCouldnReadDeviceMusicLibrary` | Linthra couldn't read this device's music library, and Android didn't say why. The music it already indexed stays in your library. | lib/features/library/local_root_problem.dart:111 |
| `libraryRetrySelectFolderInsteadTime` | Retry. You can select a folder instead at any time. | lib/features/library/local_root_problem.dart:114 |
| `libraryFolderAccessRevoked` | Folder access was revoked | lib/features/library/local_root_problem.dart:130 |
| `libraryLinthraLongerPermissionReadFolderMusic` | Linthra no longer has permission to read this folder. Its music stays in your library. | lib/features/library/local_root_problem.dart:131 |
| `librarySelectFolderSystemFolderChooserRestore` | Select the folder again with the system folder chooser to restore access. | lib/features/library/local_root_problem.dart:133 |
| `libraryFolderFound` | Folder not found | lib/features/library/local_root_problem.dart:143 |
| `libraryLinthraFindFolderDriveMayDisconnected` | Linthra can't find this folder any more. The drive may be disconnected, or the folder may have been moved, renamed or deleted. Its music stays in your library either way. | lib/features/library/local_root_problem.dart:144 |
| `libraryReconnectDriveRetrySelectFolderMusic` | Reconnect the drive and retry, or select the folder again if the music moved. | lib/features/library/local_root_problem.dart:147 |
| `libraryPermissionDenied` | Permission denied | lib/features/library/local_root_problem.dart:154 |
| `libraryFolderStillLinthraIsnAllowedRead` | This folder is still there, but Linthra isn't allowed to read it. Its permissions may have changed, or the access Linthra was given was withdrawn. Its music stays in your library. | lib/features/library/local_root_problem.dart:155 |
| `libraryCheckFolderPermissionsRetrySelectFolder` | Check the folder's permissions and retry, or select the folder again to grant access. | lib/features/library/local_root_problem.dart:158 |
| `libraryStorageIsnResponding` | Storage isn't responding | lib/features/library/local_root_problem.dart:165 |
| `libraryDriveNetworkShareFolderLivesIsn` | The drive or network share this folder lives on isn't responding right now. Nothing about your setup changed, and its music stays in your library. | lib/features/library/local_root_problem.dart:166 |
| `libraryReconnectWaitComeBackLinthraRetries` | Reconnect it, or wait for it to come back: Linthra retries on its own and picks the folder up as soon as it answers. | lib/features/library/local_root_problem.dart:169 |
| `libraryFolderRead` | Folder can't be read | lib/features/library/local_root_problem.dart:176 |
| `libraryLinthraCouldnReadFolderSystemDidn` | Linthra couldn't read this folder, and the system didn't say why. Its music stays in your library. | lib/features/library/local_root_problem.dart:177 |
| `libraryRetrySelectFolderRestoreAccess` | Retry, or select the folder again to restore access. | lib/features/library/local_root_problem.dart:179 |
| `libraryFolderEmpty2` | Folder is empty | lib/features/library/local_root_problem.dart:185 |
| `libraryFolderEmptyThoughLibraryMusicDrive` | This folder is there but empty, though your library has music from it. If it's a drive or network share, it may not be mounted. Its music stays in your library. | lib/features/library/local_root_problem.dart:186 |
| `libraryMountDriveShareLinthraPicksFolder` | Mount the drive or share and Linthra picks the folder up on its own. If you emptied it on purpose, say so to take its music out of your library. | lib/features/library/local_root_problem.dart:189 |
| `libraryRemoveLinthraDeleteOriginalFileServer` | Remove “{title}” from Linthra? This will not delete the original file or server item. | lib/features/library/song_actions.dart:52 |
| `libraryRemoveSongsLinthraDeleteOriginalFiles` | Remove {count} songs from Linthra? This will not delete the original files or server items. | lib/features/library/song_actions.dart:54 |
| `libraryRemove` | Remove | lib/features/library/song_actions.dart:56 |
| `libraryRemovedLinthra` | Removed “{title}” from Linthra. | lib/features/library/song_actions.dart:72 |
| `libraryRemovedSongsLinthra` | Removed {count} songs from Linthra. | lib/features/library/song_actions.dart:73 |
| `libraryRemoveOfflineCopy` | Remove offline copy | lib/features/library/song_actions.dart:98 |
| `libraryRemoveOfflineCopyStillStreamServer` | Remove offline copy of “{title}”? You can still stream it if your server is available. | lib/features/library/song_actions.dart:100 |
| `libraryRemoveOfflineCopiesSongs` | Remove offline copies for {count} songs? | lib/features/library/song_actions.dart:102 |
| `libraryRemovedOfflineCopy1Song` | Removed offline copy for 1 song. | lib/features/library/song_actions.dart:159 |
| `libraryRemovedOfflineCopiesSongs` | Removed offline copies for {removed} songs. | lib/features/library/song_actions.dart:160 |
| `libraryFailed` |  {failed} failed. | lib/features/library/song_actions.dart:162 |
| `librarySkippedCurrentlyPlaying` |  {skipped} skipped (currently playing). | lib/features/library/song_actions.dart:163 |
| `coreBrandLine` | {brand} · {name} | lib/features/library/widgets/album_tile.dart:87 |
| `libraryString` | {label} · {subtitle} | lib/features/library/widgets/album_tile.dart:87 |
| `libraryJumpStartingNumberSymbol` | Jump to {things} starting with a number or symbol | lib/features/library/widgets/alphabet_track_list.dart:231 |
| `libraryJumpSongsAlbum` | Jump to songs with no album | lib/features/library/widgets/alphabet_track_list.dart:233 |
| `libraryJumpSongsArtist` | Jump to songs with no artist | lib/features/library/widgets/alphabet_track_list.dart:234 |
| `libraryJump` | Jump to {letter} | lib/features/library/widgets/alphabet_track_list.dart:235 |
| `libraryPlayNext` | Play next | lib/features/library/widgets/collection_menu.dart:49 |
| `libraryAddQueue` | Add to queue | lib/features/library/widgets/collection_menu.dart:50 |
| `librarySearchSongsAlbumsArtists` | Search songs, albums, artists | lib/features/library/widgets/library_search_field.dart:40 |
| `libraryClearSearch` | Clear search | lib/features/library/widgets/library_search_field.dart:46 |
| `librarySelectFolder2` | Select folder again | lib/features/library/widgets/local_root_problem_panel.dart:116 |
| `libraryEmptyPurpose` | It's empty on purpose | lib/features/library/widgets/local_root_problem_panel.dart:122 |
| `libraryRemoveFolder` | Remove folder | lib/features/library/widgets/local_root_problem_panel.dart:128 |
| `libraryRemovingFolderTakesLinthraFilesNever` | Removing a folder only takes it out of Linthra. Your files are never deleted. | lib/features/library/widgets/local_root_problem_panel.dart:135 |
| `libraryQuickSearch` | Quick search | lib/features/library/widgets/quick_search_overlay.dart:29 |
| `librarySearchSongsAlbumsArtistsPlaylists` | Search songs, albums, artists, playlists | lib/features/library/widgets/quick_search_overlay.dart:364 |
| `libraryLoadingLibrary2` | Loading your library… | lib/features/library/widgets/quick_search_overlay.dart:396 |
| `librarySearchReadyMoment` | Search will be ready in a moment. | lib/features/library/widgets/quick_search_overlay.dart:397 |
| `librarySearchLibrary` | Search your library | lib/features/library/widgets/quick_search_overlay.dart:403 |
| `librarySongsAlbumsArtistsPlaylists` | Songs, albums, artists and playlists. | lib/features/library/widgets/quick_search_overlay.dart:404 |
| `libraryLibraryCouldLoaded` | Some of your library could not be loaded | lib/features/library/widgets/quick_search_overlay.dart:420 |
| `librarySearchResultsIncompleteUntilLoads` | Search results are incomplete until it loads again. | lib/features/library/widgets/quick_search_overlay.dart:421 |
| `libraryResults` | No results for “{trim}” | lib/features/library/widgets/quick_search_overlay.dart:427 |
| `libraryTryFewerWordsPartName` | Try fewer words, or part of a name. | lib/features/library/widgets/quick_search_overlay.dart:428 |
| `libraryMoveEnterOpenEscClose` | ↑ ↓ to move · Enter to open · Esc to close | lib/features/library/widgets/quick_search_overlay.dart:510 |
| `libraryArtist` | Artist | lib/features/library/widgets/search_all_results.dart:54 |
| `libraryAlbum` | Album | lib/features/library/widgets/search_all_results.dart:60 |
| `libraryTrackSelection` | track selection | lib/features/library/widgets/selection_escape_scope.dart:38 |
| `libraryTitleZ2` | Title (A to Z) | lib/features/library/widgets/song_sort_button.dart:9 |
| `libraryTitleZ` | Title (Z to A) | lib/features/library/widgets/song_sort_button.dart:10 |
| `libraryArtistZ` | Artist (A to Z) | lib/features/library/widgets/song_sort_button.dart:11 |
| `libraryArtistZ2` | Artist (Z to A) | lib/features/library/widgets/song_sort_button.dart:12 |
| `libraryAlbumZ` | Album (A to Z) | lib/features/library/widgets/song_sort_button.dart:13 |
| `libraryAlbumZ2` | Album (Z to A) | lib/features/library/widgets/song_sort_button.dart:14 |
| `libraryDateAddedNewestFirst` | Date added (newest first) | lib/features/library/widgets/song_sort_button.dart:15 |
| `libraryDateAddedOldestFirst` | Date added (oldest first) | lib/features/library/widgets/song_sort_button.dart:16 |
| `librarySortSongs` | Sort songs | lib/features/library/widgets/song_sort_button.dart:42 |
| `librarySortAlbums` | Sort albums | lib/features/library/widgets/song_sort_button.dart:65 |
| `libraryDownloading` | Downloading | lib/features/library/widgets/track_status_glyph.dart:84 |
| `libraryCachedOfflinePlay` | Cached for offline play | lib/features/library/widgets/track_status_glyph.dart:158 |
| `libraryPlayingOfflineCopy` | Playing from offline copy | lib/features/library/widgets/track_status_glyph.dart:167 |
| `libraryChecking` | Checking {server} | lib/features/library/widgets/track_status_glyph.dart:174 |
| `shellChecking2` | Checking {sourceName} | lib/features/library/widgets/track_status_glyph.dart:174 |
| `libraryUnavailable` | {server} unavailable | lib/features/library/widgets/track_status_glyph.dart:181 |
| `shellUnavailable` | {sourceName} unavailable | lib/features/library/widgets/track_status_glyph.dart:181 |
| `librarySignNeeded` | {server} sign-in needed | lib/features/library/widgets/track_status_glyph.dart:188 |
| `shellSignNeeded2` | {sourceName} sign-in needed | lib/features/library/widgets/track_status_glyph.dart:188 |
| `libraryActions` | More actions | lib/features/library/widgets/track_tile.dart:368 |
| `libraryAddFavorites` | Add to favorites | lib/features/library/widgets/track_tile.dart:435 |
| `libraryRemoveFavorites` | Remove from favorites | lib/features/library/widgets/track_tile.dart:435 |
| `libraryDownloadOffline` | Download for offline | lib/features/library/widgets/track_tile.dart:445 |
| `libraryShowAlbum` | Show album | lib/features/library/widgets/track_tile.dart:471 |
| `libraryShowArtist` | Show artist | lib/features/library/widgets/track_tile.dart:475 |
| `onboardingWelcomeBackLinthra` | Welcome back to Linthra | lib/features/onboarding/onboarding_screen.dart:260 |
| `onboardingWelcomeLinthra` | Welcome to Linthra | lib/features/onboarding/onboarding_screen.dart:260 |
| `onboardingMusicServersChoice` | Your music. Your servers. Your choice. | lib/features/onboarding/onboarding_screen.dart:274 |
| `onboardingLinthraBringsLocalMusicJellyfinNavidrome` | Linthra brings local music, Jellyfin, Navidrome / Subsonic and Plex into one private, open-source library. | lib/features/onboarding/onboarding_screen.dart:285 |
| `onboardingExploreMusicSources` | Explore music sources | lib/features/onboarding/onboarding_screen.dart:303 |
| `onboardingGetStarted` | Get started | lib/features/onboarding/onboarding_screen.dart:303 |
| `onboardingDone` | Done | lib/features/onboarding/onboarding_screen.dart:316 |
| `onboardingSkipNow` | Skip for now | lib/features/onboarding/onboarding_screen.dart:316 |
| `onboardingFolderPhoneSdCard` | A folder on this phone or an SD card | lib/features/onboarding/onboarding_screen.dart:366 |
| `onboardingStreamPersonalJellyfinMusicLibrary` | Stream your personal Jellyfin music library | lib/features/onboarding/onboarding_screen.dart:372 |
| `onboardingConnectSubsonicCompatibleServer` | Connect to a Subsonic-compatible server | lib/features/onboarding/onboarding_screen.dart:378 |
| `onboardingUseMusicPlexServer` | Use music from your Plex server | lib/features/onboarding/onboarding_screen.dart:384 |
| `onboardingBack` | Back | lib/features/onboarding/onboarding_screen.dart:402 |
| `onboardingWhereMusic` | Where is your music? | lib/features/onboarding/onboarding_screen.dart:412 |
| `onboardingPickSourceStartAddLaterSettings` | Pick one source to start. You can add the others later from Settings → Connections. | lib/features/onboarding/onboarding_screen.dart:425 |
| `onboardingBackLinthra` | Back to Linthra | lib/features/onboarding/onboarding_screen.dart:458 |
| `playerCast` | Cast | lib/features/player/cast/cast_button.dart:49 |
| `playerCastTemporarilyUnavailable` | Cast (temporarily unavailable) | lib/features/player/cast/cast_button.dart:51 |
| `playerCastComingSoon` | Cast (coming soon) | lib/features/player/cast/cast_button.dart:52 |
| `playerCastingTemporarilyUnavailable` | Casting is temporarily unavailable | lib/features/player/cast/cast_devices_sheet.dart:115 |
| `playerCastingIsnAvailable` | Casting isn't available here | lib/features/player/cast/cast_devices_sheet.dart:116 |
| `playerStreamingChromecastNeedsAndroidIosControl` | Streaming to Chromecast needs Android or iOS. The control is here; pick a device on a supported platform to cast. | lib/features/player/cast/cast_devices_sheet.dart:118 |
| `playerCastDevices` | No cast devices | lib/features/player/cast/cast_devices_sheet.dart:143 |
| `playerMakeSureCastDeviceWiFi` | Make sure a cast device is on the same Wi-Fi network. | lib/features/player/cast/cast_devices_sheet.dart:145 |
| `playerSearch` | Search again | lib/features/player/cast/cast_devices_sheet.dart:151 |
| `playerConnecting` | Connecting to {name}… | lib/features/player/cast/cast_devices_sheet.dart:169 |
| `plexConnectingTo` | Connecting to {server}… | lib/features/player/cast/cast_devices_sheet.dart:169 |
| `playerSearchingDevices` | Searching for devices… | lib/features/player/cast/cast_devices_sheet.dart:189 |
| `playerDevicesFound` | No devices found | lib/features/player/cast/cast_devices_sheet.dart:198 |
| `playerForgetDevice` | Forget this device? | lib/features/player/cast/cast_devices_sheet.dart:279 |
| `playerLinthraStopCheckingDeviceCastBefore` | Linthra will stop checking that {name} is the same device it cast to before, and will trust whichever device answers to that name next time. Do this if you replaced it. | lib/features/player/cast/cast_devices_sheet.dart:281 |
| `playerCancel` | Cancel | lib/features/player/cast/cast_devices_sheet.dart:291 |
| `playerForget` | Forget | lib/features/player/cast/cast_devices_sheet.dart:295 |
| `playerLinthraCouldnForget` | Linthra couldn't forget {name}. | lib/features/player/cast/cast_devices_sheet.dart:309 |
| `playerLinthraCheckConnects` | Linthra will check {name} again when it connects. | lib/features/player/cast/cast_devices_sheet.dart:318 |
| `playerConnected` | Connected | lib/features/player/cast/cast_devices_sheet.dart:340 |
| `playerOptions` | More options for {name} | lib/features/player/cast/cast_devices_sheet.dart:351 |
| `playerForgetDevice2` | Forget this device | lib/features/player/cast/cast_devices_sheet.dart:355 |
| `playerCastVolume` | Cast volume | lib/features/player/cast/cast_devices_sheet.dart:428 |
| `playerMute` | Mute | lib/features/player/cast/cast_devices_sheet.dart:444 |
| `playerUnmute` | Unmute | lib/features/player/cast/cast_devices_sheet.dart:444 |
| `playerDeviceDoesnSupportVolumeControlLinthra` | This device doesn't support volume control from Linthra. | lib/features/player/cast/cast_devices_sheet.dart:466 |
| `playerCasting` | Casting | lib/features/player/mini_player.dart:297 |
| `playerHideQueue` | Hide queue | lib/features/player/mini_player.dart:610 |
| `playerShowQueue` | Show queue | lib/features/player/mini_player.dart:610 |
| `playerBuffering` | Buffering | lib/features/player/mini_player.dart:633 |
| `playerFolderSelected` | folder selected | lib/features/player/playback_failure_details_providers.dart:113 |
| `playerFolderSelected2` | no folder selected | lib/features/player/playback_failure_details_providers.dart:113 |
| `playerNothingPlaying` | Nothing playing | lib/features/player/player_screen.dart:160 |
| `playerPickTrackStartListening` | Pick a track to start listening. | lib/features/player/player_screen.dart:161 |
| `playerNowPlayingQueue` | now playing queue | lib/features/player/player_screen.dart:209 |
| `playerCasting2` | Casting to {deviceName} | lib/features/player/player_screen.dart:931 |
| `playerSorryLinthraCouldnPlaySong` | Sorry, Linthra couldn't play this song | lib/features/player/widgets/auto_skip_intro_panel.dart:91 |
| `playerLinthraAutomaticallyMoveNextSongTrack` | Linthra can automatically move to the next song when a track can't be played after its recovery attempts, so your music doesn't stop. | lib/features/player/widgets/auto_skip_intro_panel.dart:101 |
| `playerWhatHappened` | What happened: {failure}. | lib/features/player/widgets/auto_skip_intro_panel.dart:109 |
| `playerBeforeMovingLinthraShowsReasonCounts` | Before moving on, Linthra shows the reason and counts down for a few seconds, so you can stay on the track instead. Retry, another source and Skip stay available whenever it stops. You can change this any time in Settings, under Playback. | lib/features/player/widgets/auto_skip_intro_panel.dart:114 |
| `playerAllowAutomaticSkip` | Allow automatic skip | lib/features/player/widgets/auto_skip_intro_panel.dart:133 |
| `playerNow` | Not now | lib/features/player/widgets/auto_skip_intro_panel.dart:138 |
| `playerDetails` | Details | lib/features/player/widgets/auto_skip_intro_panel.dart:143 |
| `playerHideDetails` | Hide details | lib/features/player/widgets/auto_skip_intro_panel.dart:143 |
| `playerSkippingNextSongSeconds1` | Skipping to the next song in {seconds} {seconds} | lib/features/player/widgets/auto_skip_notice.dart:80 |
| `playerSkippingNextSong` | Skipping to the next song… | lib/features/player/widgets/auto_skip_notice.dart:82 |
| `playerCouldnPlaySongLinthraSkipNext` | Couldn't play this song. {message} Linthra will skip to the next song shortly. | lib/features/player/widgets/auto_skip_notice.dart:109 |
| `playerStayTrack` | Stay on this track | lib/features/player/widgets/auto_skip_notice.dart:158 |
| `playerPlayLine` | Play from this line | lib/features/player/widgets/lyrics/lyric_line_tile.dart:108 |
| `playerLoadingLyrics` | Loading lyrics | lib/features/player/widgets/lyrics_view.dart:36 |
| `playerCouldnLoadLyrics` | Couldn't load lyrics | lib/features/player/widgets/lyrics_view.dart:40 |
| `playerCheckConnectionTry` | Check your connection and try again. | lib/features/player/widgets/lyrics_view.dart:41 |
| `playerLyricsAvailableYet` | No lyrics available yet. | lib/features/player/widgets/lyrics_view.dart:46 |
| `playerLlAppearServer` | They'll appear here when your server has them. | lib/features/player/widgets/lyrics_view.dart:47 |
| `playerHideLyrics` | Hide lyrics | lib/features/player/widgets/now_playing_actions.dart:142 |
| `playerSleepTimer` | Sleep timer | lib/features/player/widgets/now_playing_actions.dart:152 |
| `playerSleepTimer2` | Sleep timer (on) | lib/features/player/widgets/now_playing_actions.dart:152 |
| `playerShuffle` | Shuffle on | lib/features/player/widgets/playback_controls.dart:72 |
| `playerRepeat` | Repeat | lib/features/player/widgets/playback_controls.dart:107 |
| `playerRepeatAll` | Repeat all | lib/features/player/widgets/playback_controls.dart:109 |
| `playerRepeat2` | Repeat one | lib/features/player/widgets/playback_controls.dart:111 |
| `playerDetailsAboutProblem` | Details about this problem | lib/features/player/widgets/playback_error_notice.dart:136 |
| `playerTryAnotherSource` | Try another source | lib/features/player/widgets/playback_error_notice.dart:217 |
| `playerSkip` | Skip | lib/features/player/widgets/playback_error_notice.dart:218 |
| `playerTrying` | Trying again… | lib/features/player/widgets/playback_error_notice.dart:223 |
| `playerTryingAnotherSource` | Trying another source… | lib/features/player/widgets/playback_error_notice.dart:224 |
| `playerSkipping` | Skipping… | lib/features/player/widgets/playback_error_notice.dart:225 |
| `playerWhat` | What you can do | lib/features/player/widgets/playback_failure_details_sheet.dart:134 |
| `playerCopyDiagnostics` | Copy diagnostics | lib/features/player/widgets/playback_failure_details_sheet.dart:145 |
| `playerCopiedPasteBugReport` | Copied. Paste it into a bug report. | lib/features/player/widgets/playback_failure_details_sheet.dart:155 |
| `playerCouldnCopyDiagnostics` | Couldn't copy the diagnostics. | lib/features/player/widgets/playback_failure_details_sheet.dart:156 |
| `playerBugReportVersionsWhatFailedSource` | For a bug report: versions, what failed and the source's state. Never passwords, tokens, server addresses or file paths. | lib/features/player/widgets/playback_failure_details_sheet.dart:157 |
| `playerPlaybackPosition` | Playback position | lib/features/player/widgets/playback_progress_bar.dart:307 |
| `playerUnknown` | Unknown | lib/features/player/widgets/playback_progress_bar.dart:312 |
| `playerValueOfTotal` | {value} of {total} | lib/features/player/widgets/playback_progress_bar.dart:313 |
| `playerSaveQueuePlaylist` | Save queue as playlist | lib/features/player/widgets/queue_sheet.dart:287 |
| `playerClear` | Clear | lib/features/player/widgets/queue_sheet.dart:302 |
| `playerCloseQueue` | Close queue | lib/features/player/widgets/queue_sheet.dart:308 |
| `playerPreviouslyPlayed` | Previously played | lib/features/player/widgets/queue_sheet.dart:323 |
| `playerNowPlaying2` | Now playing | lib/features/player/widgets/queue_sheet.dart:334 |
| `playerNext2` | Up next | lib/features/player/widgets/queue_sheet.dart:338 |
| `playerSongs` | the songs for “{name}” | lib/features/player/widgets/queue_sheet.dart:438 |
| `playlistsSongs2` | the songs for “{name}” | lib/features/player/widgets/queue_sheet.dart:438 |
| `playerPlayedEnd` | Played to the end | lib/features/player/widgets/queue_sheet.dart:607 |
| `playerSkipped` | Skipped | lib/features/player/widgets/queue_sheet.dart:607 |
| `playerLastTracksSessionNothingSavedDisk` | The last {limit} tracks of this session. Nothing is saved to disk. | lib/features/player/widgets/queue_sheet.dart:638 |
| `playerRemoveQueue` | Remove from queue | lib/features/player/widgets/queue_sheet.dart:804 |
| `playerNothingNextUsePlayNextAdd` | Nothing up next. Use “Play next” or “Add to queue” from any song. | lib/features/player/widgets/queue_sheet.dart:835 |
| `playerPickTrackStartQueue` | Pick a track to start a queue. | lib/features/player/widgets/queue_sheet.dart:865 |
| `playerPausePlaybackAfter` | Pause playback after | lib/features/player/widgets/sleep_timer_sheet.dart:92 |
| `playerMin` | {minutes} min | lib/features/player/widgets/sleep_timer_sheet.dart:104 |
| `playerCustom` | Custom | lib/features/player/widgets/sleep_timer_sheet.dart:111 |
| `playerPausingPlayback` | Pausing playback in | lib/features/player/widgets/sleep_timer_sheet.dart:143 |
| `playerCancelTimer` | Cancel timer | lib/features/player/widgets/sleep_timer_sheet.dart:165 |
| `playerEnterWholeNumberMinutes` | Enter a whole number of minutes. | lib/features/player/widgets/sleep_timer_sheet.dart:201 |
| `playerCustomSleepTimer` | Custom sleep timer | lib/features/player/widgets/sleep_timer_sheet.dart:210 |
| `playerMinutes` | Minutes | lib/features/player/widgets/sleep_timer_sheet.dart:219 |
| `playerStart` | Start | lib/features/player/widgets/sleep_timer_sheet.dart:232 |
| `playlistsTracksAdded` | Only {label} tracks can be added to {playlistName}. | lib/features/playlists/playlist_add.dart:96 |
| `playlistsSong` | That song's already in {playlistName}. | lib/features/playlists/playlist_add.dart:108 |
| `playlistsThoseSongs` | Those songs are already in {playlistName}. | lib/features/playlists/playlist_add.dart:109 |
| `playlistsAdded` | Added to {playlistName}. | lib/features/playlists/playlist_add.dart:113 |
| `playlistsAddedSongs` | Added {added} songs to {playlistName}. | lib/features/playlists/playlist_add.dart:114 |
| `playlistsSkippedAddedSupported` | {base} {skipped} skipped (already added or not supported). | lib/features/playlists/playlist_add.dart:116 |
| `playlistsPlaylistFound` | Playlist not found | lib/features/playlists/playlist_detail_screen.dart:70 |
| `playlistsMayBeenDeleted` | It may have been deleted. | lib/features/playlists/playlist_detail_screen.dart:71 |
| `playlistsPlaylistActions` | Playlist actions | lib/features/playlists/playlist_detail_screen.dart:104 |
| `playlistsRename` | Rename | lib/features/playlists/playlist_detail_screen.dart:113 |
| `playlistsDeletePlaylist` | Delete playlist | lib/features/playlists/playlist_detail_screen.dart:135 |
| `playlistsLoadingPlaylist` | Loading playlist | lib/features/playlists/playlist_detail_screen.dart:161 |
| `playlistsCouldnLoadPlaylist` | Couldn't load this playlist | lib/features/playlists/playlist_detail_screen.dart:164 |
| `playlistsTryMoment` | Try again in a moment. | lib/features/playlists/playlist_detail_screen.dart:165 |
| `playlistsSongsYet` | No songs yet | lib/features/playlists/playlist_detail_screen.dart:202 |
| `playlistsAddSongsLibraryNowPlayingScreen` | Add songs from your library or the Now Playing screen. | lib/features/playlists/playlist_detail_screen.dart:207 |
| `playlistsTrackActions` | Track actions | lib/features/playlists/playlist_detail_screen.dart:359 |
| `playlistsRemovePlaylist` | Remove from playlist | lib/features/playlists/playlist_detail_screen.dart:403 |
| `playlistsDeletePlaylistRemovesPlaylistLinthraSynced` | Delete playlist “{playlistName}”? This removes the playlist from Linthra. Synced playlists may also be removed from the server if sync is enabled. | lib/features/playlists/playlist_detail_screen.dart:593 |
| `playlistsRemovedPlaylist` | Removed “{title}” from playlist. | lib/features/playlists/playlist_detail_screen.dart:650 |
| `playlistsUndo` | Undo | lib/features/playlists/playlist_detail_screen.dart:652 |
| `playlistsRemovePlaylist2` | Remove “{title}” from this playlist? | lib/features/playlists/playlist_detail_screen.dart:680 |
| `playlistsRemoveSongsPlaylist` | Remove {count} songs from this playlist? | lib/features/playlists/playlist_detail_screen.dart:681 |
| `playlistsLeft1` | the other {left} | lib/features/playlists/playlist_detail_screen.dart:694 |
| `playlistsRemoved1SongPlaylist` | Removed 1 song from playlist. | lib/features/playlists/playlist_detail_screen.dart:703 |
| `playlistsRemovedSongsPlaylist` | Removed {count} songs from playlist. | lib/features/playlists/playlist_detail_screen.dart:704 |
| `playlistsNewPlaylist` | New playlist | lib/features/playlists/playlists_screen.dart:71 |
| `playlistsSmartMixes` | Smart mixes | lib/features/playlists/playlists_screen.dart:104 |
| `playlistsMadeLinthra` | Made by Linthra | lib/features/playlists/playlists_screen.dart:105 |
| `playlistsLoadingPlaylists` | Loading playlists | lib/features/playlists/playlists_screen.dart:113 |
| `playlistsSyncFailed` | {count} · Sync failed | lib/features/playlists/playlists_screen.dart:258 |
| `playlistsCreateNewPlaylistServerPlaylistsAppear` | Create one with “New playlist”. Your server playlists appear here after you sync your library. | lib/features/playlists/playlists_screen.dart:338 |
| `playlistsCreateNewPlaylistSignJellyfinNavidrome` | Create one with “New playlist”, or sign in to Jellyfin or Navidrome in Settings to import your server playlists. | lib/features/playlists/playlists_screen.dart:340 |
| `playlistsCouldnLoadPlaylists` | Couldn't load your playlists | lib/features/playlists/playlists_screen.dart:353 |
| `playlistsAddSongsPlaylist` | Add {count} songs to playlist | lib/features/playlists/widgets/add_to_playlist_sheet.dart:59 |
| `playlistsCreateStartAddingSongs` | Create one to start adding songs. | lib/features/playlists/widgets/add_to_playlist_sheet.dart:81 |
| `playlistsCreate` | Create | lib/features/playlists/widgets/create_playlist_dialog.dart:30 |
| `playlistsRenamePlaylist` | Rename playlist | lib/features/playlists/widgets/create_playlist_dialog.dart:46 |
| `playlistsSave` | Save | lib/features/playlists/widgets/create_playlist_dialog.dart:47 |
| `playlistsPlaylist` | My playlist | lib/features/playlists/widgets/create_playlist_dialog.dart:134 |
| `playlistsDescriptionOptional` | Description (optional) | lib/features/playlists/widgets/create_playlist_dialog.dart:143 |
| `playlistsSync` | Sync with {label} | lib/features/playlists/widgets/create_playlist_dialog.dart:179 |
| `playlistsCreatePlaylistServer` | Create this playlist on your server too. | lib/features/playlists/widgets/create_playlist_dialog.dart:180 |
| `playlistsSync2` | Sync to | lib/features/playlists/widgets/create_playlist_dialog.dart:190 |
| `playlistsDevice` | On this device only | lib/features/playlists/widgets/create_playlist_dialog.dart:205 |
| `settingsLinthraAppInfo` | Linthra app info | lib/features/settings/about/app_info_report.dart:20 |
| `settingsLocalJellyfinNavidromeSubsonic` | Local / Jellyfin / Navidrome / Subsonic | lib/features/settings/about/app_info_report.dart:26 |
| `settingsLinthraVersion` | Linthra version | lib/features/settings/about/app_info_report.dart:39 |
| `settingsBuildNumber` | Build number | lib/features/settings/about/app_info_report.dart:40 |
| `settingsAndroidVersion` | Android version | lib/features/settings/about/app_info_report.dart:41 |
| `settingsDeviceModel` | Device model | lib/features/settings/about/app_info_report.dart:42 |
| `settingsInstallSource` | Install source | lib/features/settings/about/app_info_report.dart:43 |
| `settingsMusicSourceUsed` | Music source used | lib/features/settings/about/app_info_report.dart:44 |
| `settingsIssueSummary` | Issue summary | lib/features/settings/about/app_info_report.dart:45 |
| `settingsString` | {label}: | lib/features/settings/about/app_info_report.dart:54 |
| `settingsBugReportSummaryHeading` | ## Summary | lib/features/settings/about/bug_report.dart:39 |
| `settingsBugReportDiagnosticsHeading` | ## Diagnostics | lib/features/settings/about/bug_report.dart:51 |
| `settingsLinthraBugReport` | Linthra bug report | lib/features/settings/about/bug_report_email.dart:16 |
| `settingsHiLinthraTeamNNiFound` | Hi Linthra team,  I found an issue while testing Linthra.  What happened:   What I expected:   Steps to reproduce: 1. 2. 3.  Device: Android version: Linthra version: Music source: Local / Jellyfin / Navidrome / Subsonic Additional notes:  | lib/features/settings/about/bug_report_email.dart:21 |
| `settingsOpenSourceMusicPlayerLocalSelf` | Open-source music player for local and self-hosted libraries. | lib/features/settings/about/support_section.dart:34 |
| `settingsSupport` | Support | lib/features/settings/about/support_section.dart:69 |
| `settingsReportBug` | Report a bug | lib/features/settings/about/support_section.dart:83 |
| `settingsEmailPrefilledReport` | Email us a prefilled report | lib/features/settings/about/support_section.dart:84 |
| `settingsCopyAppInfo` | Copy app info | lib/features/settings/about/support_section.dart:90 |
| `settingsVersionDeviceDetailsBugReport` | Version & device details for a bug report | lib/features/settings/about/support_section.dart:91 |
| `settingsEmailSupport` | Email support | lib/features/settings/about/support_section.dart:98 |
| `settingsPrivacyPolicy` | Privacy policy | lib/features/settings/about/support_section.dart:109 |
| `settingsCouldnOpenLink` | Couldn't open the link. | lib/features/settings/about/support_section.dart:127 |
| `settingsAppInfoCopiedClipboard` | App info copied to the clipboard. | lib/features/settings/about/support_section.dart:148 |
| `settingsMajorStabilityReliabilityImprovementsAcrossPlayback` | Major stability and reliability improvements across playback, downloads, syncing, local libraries, Android, and Linux. | lib/features/settings/about/whats_new_section.dart:23 |
| `settingsPlaybackPredictableThroughLoadingStoppingReconnecting` | Playback is more predictable through loading, stopping, reconnecting, repeat, queue changes, and failed tracks, without an older song leaking into the one you picked. | lib/features/settings/about/whats_new_section.dart:24 |
| `settingsDownloadsSmartPreCacheNowHandle` | Downloads and smart pre-cache now handle cancellation, network changes, and account or server switches more safely. | lib/features/settings/about/whats_new_section.dart:25 |
| `settingsPlaylistFavoritesLibraryRefreshesResilientOverlapping` | Playlist, favorites, and library refreshes are more resilient to overlapping edits, sign-outs, unavailable folders, and storage failures. | lib/features/settings/about/whats_new_section.dart:26 |
| `settingsFDroidReproducibleBuildsHardenedNative` | F-Droid reproducible builds are hardened for the native FLAC fallback introduced in 0.2.8. | lib/features/settings/about/whats_new_section.dart:27 |
| `settingsWhatNew` | What's new | lib/features/settings/about/whats_new_section.dart:48 |
| `settingsVersionLabel` | Version {version} | lib/features/settings/about/whats_new_section.dart:52 |
| `settingsSignBrowseSelfHostedAudiobooks` | Sign in to browse your self-hosted audiobooks. | lib/features/settings/audiobookshelf/audiobookshelf_provider_card.dart:36 |
| `settingsLoadingLibraries` | Loading your libraries… | lib/features/settings/audiobookshelf/audiobookshelf_provider_card.dart:41 |
| `settingsSigned` | Signed in as {username} | lib/features/settings/audiobookshelf/audiobookshelf_provider_card.dart:47 |
| `settingsAudiobookshelf` | Audiobookshelf | lib/features/settings/audiobookshelf/audiobookshelf_provider_card.dart:54 |
| `settingsConnected` | Not connected | lib/features/settings/audiobookshelf/audiobookshelf_provider_card.dart:55 |
| `settingsBrowse` | Browse | lib/features/settings/audiobookshelf/audiobookshelf_provider_card.dart:71 |
| `settingsConnect` | Connect | lib/features/settings/audiobookshelf/audiobookshelf_provider_card.dart:75 |
| `settingsManage` | Manage | lib/features/settings/audiobookshelf/audiobookshelf_provider_card.dart:91 |
| `settingsCouldnRestoreSavedAudiobookshelfSignDevice` | Couldn't restore your saved Audiobookshelf sign-in from this device. {remedy} | lib/features/settings/audiobookshelf/audiobookshelf_settings_controller.dart:113 |
| `settingsCouldnSaveAudiobookshelfSignDevice` | Couldn't save your Audiobookshelf sign-in on this device. {remedy} | lib/features/settings/audiobookshelf/audiobookshelf_settings_controller.dart:202 |
| `settingsCouldnSaveRenewedAudiobookshelfSignDevice` | Couldn't save your renewed Audiobookshelf sign-in on this device, so you may have to sign in again after restarting Linthra. {remedy} | lib/features/settings/audiobookshelf/audiobookshelf_settings_controller.dart:380 |
| `settingsCouldnRemoveAudiobookshelfSignDevice` | Couldn't remove your Audiobookshelf sign-in from this device. {remedy} | lib/features/settings/audiobookshelf/audiobookshelf_settings_controller.dart:524 |
| `settingsSignedAudiobookshelfSettingsCleared` | Signed out. Your Audiobookshelf settings were cleared. | lib/features/settings/audiobookshelf/audiobookshelf_settings_controller.dart:537 |
| `settingsSignedAudiobookshelf` | Signed in to Audiobookshelf. | lib/features/settings/audiobookshelf/audiobookshelf_settings_controller.dart:576 |
| `settingsSigned2` | Signed in as {userName}. | lib/features/settings/audiobookshelf/audiobookshelf_settings_controller.dart:578 |
| `settingsReachedAudiobookshelfServerSignContinue` | Reached an Audiobookshelf server. Sign in to continue. | lib/features/settings/audiobookshelf/audiobookshelf_settings_controller.dart:584 |
| `settingsReachedAudiobookshelfSignContinue` | Reached Audiobookshelf {version}. Sign in to continue. | lib/features/settings/audiobookshelf/audiobookshelf_settings_controller.dart:586 |
| `settingsConnectSelfHostedAudiobookshelfServerBrowse` | Connect your self-hosted Audiobookshelf server to browse your audiobooks. Your password is never stored — only the sign-in token the server returns is kept, in encrypted storage. This connection is separate from your music sources. | lib/features/settings/audiobookshelf/audiobookshelf_settings_section.dart:146 |
| `settingsPassword` | Password | lib/features/settings/audiobookshelf/audiobookshelf_settings_section.dart:219 |
| `settingsHidePassword` | Hide password | lib/features/settings/audiobookshelf/audiobookshelf_settings_section.dart:227 |
| `settingsShowPassword` | Show password | lib/features/settings/audiobookshelf/audiobookshelf_settings_section.dart:227 |
| `settingsTestConnection` | Test connection | lib/features/settings/audiobookshelf/audiobookshelf_settings_section.dart:240 |
| `settingsSign` | Sign in | lib/features/settings/audiobookshelf/audiobookshelf_settings_section.dart:250 |
| `audiobookshelfServerVersion` | Server {version} | lib/features/settings/audiobookshelf/audiobookshelf_settings_section.dart:306 |
| `settingsLoadingLibraries2` | Loading libraries… | lib/features/settings/audiobookshelf/audiobookshelf_settings_section.dart:327 |
| `settingsRefreshLibraries` | Refresh libraries | lib/features/settings/audiobookshelf/audiobookshelf_settings_section.dart:328 |
| `settingsSignClear` | Sign out & clear | lib/features/settings/audiobookshelf/audiobookshelf_settings_section.dart:335 |
| `settingsLibrariesYetAddAudiobookshelfServerRefresh` | No libraries yet. Add one on your Audiobookshelf server, then refresh. | lib/features/settings/audiobookshelf/audiobookshelf_settings_section.dart:358 |
| `settingsBugReportCopiedReviewBeforeSharing` | Bug report copied. Review it before sharing. | lib/features/settings/bug_report/bug_report_screen.dart:69 |
| `settingsBugReportCopiedPasteEmailChat` | Bug report copied — paste it into an email, chat, or issue. | lib/features/settings/bug_report/bug_report_screen.dart:76 |
| `settingsOpeningPrefilledIssueReviewSubmitYourself` | Opening a prefilled issue — review and submit it yourself. | lib/features/settings/bug_report/bug_report_screen.dart:91 |
| `settingsCouldnOpenBrowserIssueLinkCopied` | Couldn't open the browser — issue link copied instead. | lib/features/settings/bug_report/bug_report_screen.dart:94 |
| `settingsSaveBugReport` | Save bug report | lib/features/settings/bug_report/bug_report_screen.dart:109 |
| `settingsSaved` | Saved to {path}. | lib/features/settings/bug_report/bug_report_screen.dart:114 |
| `settingsCouldnSaveReportTryCopyInstead` | Couldn't save the report. Try Copy instead. | lib/features/settings/bug_report/bug_report_screen.dart:119 |
| `settingsBuildingReport` | Building report | lib/features/settings/bug_report/bug_report_screen.dart:141 |
| `settingsCouldnGatherDiagnosticsRightNowStill` | Couldn't gather diagnostics right now. You can still open an issue from the project README. | lib/features/settings/bug_report/bug_report_screen.dart:146 |
| `settingsLinthraGenerateSafeDiagnosticReportHelp` | Linthra can generate a safe diagnostic report to help fix bugs. | lib/features/settings/bug_report/bug_report_screen.dart:166 |
| `settingsSummary` | Summary | lib/features/settings/bug_report/bug_report_screen.dart:174 |
| `settingsLineSummaryProblem` | A one-line summary of the problem | lib/features/settings/bug_report/bug_report_screen.dart:175 |
| `settingsWhatHappened` | What happened | lib/features/settings/bug_report/bug_report_screen.dart:180 |
| `settingsWhatWhatWentWrong` | What did you do, and what went wrong? | lib/features/settings/bug_report/bug_report_screen.dart:181 |
| `settingsStepsReproduce` | Steps to reproduce | lib/features/settings/bug_report/bug_report_screen.dart:187 |
| `settingsExpectedBehavior` | Expected behavior | lib/features/settings/bug_report/bug_report_screen.dart:194 |
| `settingsWhatExpectHappen` | What did you expect to happen? | lib/features/settings/bug_report/bug_report_screen.dart:195 |
| `settingsOpenGithubIssue` | Open GitHub issue | lib/features/settings/bug_report/bug_report_screen.dart:244 |
| `settingsCopyBugReport` | Copy bug report | lib/features/settings/bug_report/bug_report_screen.dart:253 |
| `settingsShareBugReport` | Share bug report | lib/features/settings/bug_report/bug_report_screen.dart:261 |
| `settingsSaveReportFile` | Save report file | lib/features/settings/bug_report/bug_report_screen.dart:270 |
| `settingsReportGeneratedDeviceReviewBeforeSharing` | The report is generated on your device. Review it before sharing — nothing is sent anywhere automatically. | lib/features/settings/bug_report/bug_report_screen.dart:293 |
| `settingsIncludePlaybackState` | Include playback state | lib/features/settings/bug_report/bug_report_screen.dart:333 |
| `settingsOutputStatusHashedTrackTag` | Output, status, and a hashed track tag. | lib/features/settings/bug_report/bug_report_screen.dart:334 |
| `settingsIncludeCacheState` | Include cache state | lib/features/settings/bug_report/bug_report_screen.dart:339 |
| `settingsHowMuchOfflineCacheUsedLimit` | How much offline cache is used of the limit. | lib/features/settings/bug_report/bug_report_screen.dart:341 |
| `settingsIncludeRecentAppEvents` | Include recent app events | lib/features/settings/bug_report/bug_report_screen.dart:346 |
| `settingsLastFewSecretFreeAppEvents` | The last few secret-free app events (lifecycle, playback). | lib/features/settings/bug_report/bug_report_screen.dart:349 |
| `settingsRecentEventsRecordedYet` | No recent events recorded yet. | lib/features/settings/bug_report/bug_report_screen.dart:351 |
| `settingsPreview` | Preview | lib/features/settings/bug_report/bug_report_screen.dart:384 |
| `settingsExactlyWhatCopiedSavedPrefilled` | This is exactly what will be copied, saved, or prefilled. | lib/features/settings/bug_report/bug_report_screen.dart:389 |
| `settingsLinthraBuildSafeDiagnosticReportHelp` | Linthra can build a safe diagnostic report to help fix bugs. It is generated on your device — review it before sharing, then copy it or open a prefilled GitHub issue. | lib/features/settings/bug_report/report_bug_settings_section.dart:36 |
| `settingsOfflineDownloadsCache` | Offline downloads & cache | lib/features/settings/cache/cache_settings_section.dart:47 |
| `settingsOfflineDownloadsSongsDownloadPlayOffline` | Offline downloads are songs you download to play offline. Cache is storage Linthra manages automatically to make playback faster and available offline. Both share this space and stay under your limit; when it fills, cached then least-recently-played tracks go first — your offline downloads and the track playing now are kept. (Local music lives on the device and is not stored here.) | lib/features/settings/cache/cache_settings_section.dart:53 |
| `diagnosticsCacheUsedOfMax` | {used} of {max} used | lib/features/settings/cache/cache_settings_section.dart:77 |
| `diagnosticsCacheAvailableFree` | {available} free | lib/features/settings/cache/cache_settings_section.dart:82 |
| `settingsChangeLimit` | Change limit | lib/features/settings/cache/cache_settings_section.dart:96 |
| `settingsFreeStorage` | Free up storage | lib/features/settings/cache/cache_settings_section.dart:109 |
| `settingsMaximumCacheSize` | Maximum cache size | lib/features/settings/cache/cache_settings_section.dart:219 |
| `settingsSize` | Size | lib/features/settings/cache/cache_settings_section.dart:249 |
| `settingsClearCache` | Clear cache | lib/features/settings/cache/cache_settings_section.dart:290 |
| `settingsFreeCachedTracksDownloadsExceptSongs` | Free cached tracks and downloads, except songs set to "Keep offline". | lib/features/settings/cache/cache_settings_section.dart:292 |
| `settingsClearOfflineDownloads` | Clear offline downloads | lib/features/settings/cache/cache_settings_section.dart:300 |
| `settingsRemoveEveryDownloadedCachedTrack` | Remove every downloaded and cached track. | lib/features/settings/cache/cache_settings_section.dart:302 |
| `settingsDesktopNotifications` | Desktop notifications | lib/features/settings/desktop/desktop_notifications_section.dart:53 |
| `settingsShowShortNotificationSongChangesTitle` | Show a short notification when the song changes, with its title, artist and cover. Nothing is shown for pausing, resuming or moving through a track, and skipping quickly only announces the song you land on. | lib/features/settings/desktop/desktop_notifications_section.dart:60 |
| `settingsNotifyTrackChanges` | Notify me when the track changes | lib/features/settings/desktop/desktop_notifications_section.dart:77 |
| `settingsOffDefaultDesktopShowsWhatPlaying` | Off by default. Your desktop already shows what is playing through Linthra’s media controls. | lib/features/settings/desktop/desktop_notifications_section.dart:79 |
| `settingsDesktopWindow` | Desktop window | lib/features/settings/desktop/desktop_window_section.dart:59 |
| `settingsChooseWhatClosingWindowKeepingPlayback` | Choose what closing the window does. Keeping playback running hides the window and leaves your desktop media controls working, but only while something is playing: with nothing to play, closing the window still quits. | lib/features/settings/desktop/desktop_window_section.dart:64 |
| `settingsDesktopIsnLettingLinthraRunWindow` | Your desktop isn't letting Linthra run with its window closed, so closing the window quits instead. Allow Linthra to run in the background in your system settings, then check again. | lib/features/settings/desktop/desktop_window_section.dart:90 |
| `settingsQuitLinthraNow` | Quit Linthra now | lib/features/settings/desktop/desktop_window_section.dart:134 |
| `settingsStopsPlaybackClosesAppBackgroundPlayback` | Stops playback and closes the app, background playback included. | lib/features/settings/desktop/desktop_window_section.dart:136 |
| `settingsResetNowCouldWrittenOldShortcuts` | Reset for now, but it could not be written. Your old shortcuts will come back when you restart. | lib/features/settings/desktop/keyboard_shortcuts_section.dart:60 |
| `settingsResetNowCouldWrittenOldShortcut` | Reset {shortcut} for now, but it could not be written. Your old shortcut will come back when you restart. | lib/features/settings/desktop/keyboard_shortcuts_section.dart:80 |
| `settingsCouldReset` | Could not reset {shortcut}. {message} | lib/features/settings/desktop/keyboard_shortcuts_section.dart:94 |
| `settingsResetDefaults` | Reset all to defaults | lib/features/settings/desktop/keyboard_shortcuts_section.dart:152 |
| `settingsShowShortcuts` | show all shortcuts | lib/features/settings/desktop/keyboard_shortcuts_section.dart:179 |
| `settingsShowShortcuts2` | Show all shortcuts | lib/features/settings/desktop/keyboard_shortcuts_section.dart:195 |
| `settingsChangeShortcut` | Change the {shortcut} shortcut | lib/features/settings/desktop/keyboard_shortcuts_section.dart:249 |
| `settingsResetDefault` | Reset {shortcut} to its default | lib/features/settings/desktop/keyboard_shortcuts_section.dart:256 |
| `settingsRecordShortcut` | record shortcut | lib/features/settings/desktop/keyboard_shortcuts_section.dart:280 |
| `settingsCouldSaveWorkUntilRestart` | Could not save this. It will work until you restart. | lib/features/settings/desktop/keyboard_shortcuts_section.dart:384 |
| `settingsPressKeysWantUse` | Press the keys you want to use | lib/features/settings/desktop/keyboard_shortcuts_section.dart:440 |
| `settingsRecorded` | Recorded {label} | lib/features/settings/desktop/keyboard_shortcuts_section.dart:441 |
| `settingsTestedSigned` | tested (not signed in) | lib/features/settings/diagnostics/diagnostics_collector.dart:187 |
| `settingsTesting` | testing | lib/features/settings/diagnostics/diagnostics_collector.dart:189 |
| `settingsSigning` | signing in | lib/features/settings/diagnostics/diagnostics_collector.dart:191 |
| `settingsDisconnected` | disconnected | lib/features/settings/diagnostics/diagnostics_collector.dart:193 |
| `settingsDiagnosticsCopiedPasswordsTokensUrls` | Diagnostics copied (no passwords, tokens, or URLs). | lib/features/settings/diagnostics/diagnostics_settings_section.dart:35 |
| `settingsSaveDiagnostics` | Save diagnostics | lib/features/settings/diagnostics/diagnostics_settings_section.dart:50 |
| `settingsCouldnSaveDiagnosticsTryCopyInstead` | Couldn't save diagnostics. Try Copy instead. | lib/features/settings/diagnostics/diagnostics_settings_section.dart:60 |
| `settingsDiagnostics` | Diagnostics | lib/features/settings/diagnostics/diagnostics_settings_section.dart:91 |
| `settingsCopySafeSnapshotAppPasteBug` | Copy a safe snapshot of the app to paste into a bug report. It never includes your password, tokens, or full server URLs — just versions, connection state, server host, counts, and feature status. | lib/features/settings/diagnostics/diagnostics_settings_section.dart:96 |
| `settingsCouldnReadPlaybackBackendNow` | Couldn't read the playback backend just now. | lib/features/settings/diagnostics/linux_playback_diagnostics_section.dart:52 |
| `settingsPlaybackDiagnosticsCopiedUrlsTokensDevice` | Playback diagnostics copied (no URLs, tokens or device names). | lib/features/settings/diagnostics/linux_playback_diagnostics_section.dart:65 |
| `settingsLinuxPlayback` | Linux playback | lib/features/settings/diagnostics/linux_playback_diagnostics_section.dart:97 |
| `settingsWhatLinthraPlayingThroughMachineBackend` | What Linthra is playing through on this machine: the backend, libmpv, the selected output and anything that has been failing. It carries no stream URLs, tokens, headers or device names — only the audio subsystem and the kind of output. | lib/features/settings/diagnostics/linux_playback_diagnostics_section.dart:105 |
| `settingsCopyPlaybackReport` | Copy playback report | lib/features/settings/diagnostics/linux_playback_diagnostics_section.dart:120 |
| `settingsShowReport` | Show report | lib/features/settings/diagnostics/linux_playback_diagnostics_section.dart:125 |
| `settingsAbout` | About | lib/features/settings/hub/about_screen.dart:53 |
| `settingsWelcomeTour` | Welcome tour | lib/features/settings/hub/about_screen.dart:64 |
| `settingsReplayLinthraIntroduction` | Replay the Linthra introduction | lib/features/settings/hub/about_screen.dart:65 |
| `settingsCouldnOpenShareSheet` | Couldn't open the share sheet. | lib/features/settings/hub/about_screen.dart:99 |
| `settingsVersion` | Version | lib/features/settings/hub/about_screen.dart:174 |
| `settingsReleaseChannel` | Release channel | lib/features/settings/hub/about_screen.dart:183 |
| `settingsJoinCommunity` | Join the community | lib/features/settings/hub/about_screen.dart:247 |
| `settingsShareLinthra` | Share Linthra | lib/features/settings/hub/about_screen.dart:254 |
| `settingsGithub` | GitHub | lib/features/settings/hub/about_screen.dart:262 |
| `settingsLatestRelease` | Latest release | lib/features/settings/hub/about_screen.dart:268 |
| `settingsSourceCode` | Source code | lib/features/settings/hub/about_screen.dart:296 |
| `settingsReleases` | Releases | lib/features/settings/hub/about_screen.dart:302 |
| `settingsLicenseAgpl30Later` | License (AGPL-3.0-or-later) | lib/features/settings/hub/about_screen.dart:308 |
| `settingsConnections` | Connections | lib/features/settings/hub/connections_settings_screen.dart:22 |
| `settingsMusic` | Music | lib/features/settings/hub/connections_settings_screen.dart:27 |
| `settingsDiagnosticsSupport` | Diagnostics & support | lib/features/settings/hub/diagnostics_support_screen.dart:25 |
| `settingsDownloadsStorage` | Downloads & storage | lib/features/settings/hub/downloads_storage_screen.dart:24 |
| `settingsManageDownloads` | Manage downloads | lib/features/settings/hub/downloads_storage_screen.dart:55 |
| `settingsSeeRemoveTracksKeptOfflinePlay` | See and remove the tracks you kept for offline play. | lib/features/settings/hub/downloads_storage_screen.dart:57 |
| `settingsMusicPlayback` | Music & playback | lib/features/settings/hub/music_and_playback_screen.dart:44 |
| `settingsMusicLibrary` | Music & library | lib/features/settings/hub/settings_categories.dart:8 |
| `settingsStorageOffline` | Storage & offline | lib/features/settings/hub/settings_categories.dart:9 |
| `settingsPersonalization` | Personalization | lib/features/settings/hub/settings_categories.dart:10 |
| `settingsAboutHelp` | About & help | lib/features/settings/hub/settings_categories.dart:11 |
| `settingsJellyfinPlexNavidromeSubsonicLocalFiles` | Jellyfin, Plex, Navidrome/Subsonic, local files, Audiobookshelf | lib/features/settings/hub/settings_categories.dart:57 |
| `settingsDefaultSourcePlaybackBehaviour` | Default source and playback behaviour | lib/features/settings/hub/settings_categories.dart:66 |
| `settingsAppIconAppBranding` | App icon and in-app branding | lib/features/settings/hub/settings_categories.dart:80 |
| `settingsReportBugCopyDiagnostics` | Report a bug, copy diagnostics | lib/features/settings/hub/settings_categories.dart:87 |
| `settingsVersionHelpProjectLinks` | Version, help, and project links | lib/features/settings/hub/settings_categories.dart:95 |
| `settingsSupportLinthra` | Support Linthra | lib/features/settings/hub/settings_categories.dart:102 |
| `settingsHelpKeepLinthraFreeOpenSource` | Help keep Linthra free and open source | lib/features/settings/hub/settings_categories.dart:103 |
| `settingsCouldnRestoreSavedJellyfinSignDevice` | Couldn't restore your saved Jellyfin sign-in from this device. {remedy} | lib/features/settings/jellyfin/jellyfin_settings_controller.dart:87 |
| `settingsConnectedJellyfin` | Connected to {serverName} (Jellyfin {version}). | lib/features/settings/jellyfin/jellyfin_settings_controller.dart:131 |
| `settingsCouldnSaveJellyfinSignDevice` | Couldn't save your Jellyfin sign-in on this device. {remedy} | lib/features/settings/jellyfin/jellyfin_settings_controller.dart:181 |
| `settingsCouldnRemoveJellyfinSignDevice` | Couldn't remove your Jellyfin sign-in from this device. {remedy} | lib/features/settings/jellyfin/jellyfin_settings_controller.dart:254 |
| `settingsSignedJellyfinSettingsCleared` | Signed out. Your Jellyfin settings were cleared. | lib/features/settings/jellyfin/jellyfin_settings_controller.dart:283 |
| `settingsSigned3` | Signed in as {who}{where}. | lib/features/settings/jellyfin/jellyfin_settings_controller.dart:394 |
| `settingsSigned4` | Signed in as {username}{where}. | lib/features/settings/jellyfin/jellyfin_settings_controller.dart:394 |
| `settingsJellyfinDiagnosticsCopiedPasswordToken` | Jellyfin diagnostics copied (no password or token). | lib/features/settings/jellyfin/jellyfin_settings_section.dart:113 |
| `settingsJellyfinServerReachedRightNowTracks` | Your Jellyfin server can't be reached right now, so its tracks are hidden from your library. Nothing was deleted — they come back automatically when the server is reachable again. Downloaded tracks stay playable. | lib/features/settings/jellyfin/jellyfin_settings_section.dart:128 |
| `settingsJellyfinServerRejectedSignTracksHidden` | Your Jellyfin server rejected this sign-in, so its tracks are hidden from your library. Nothing was deleted — sign in again to restore them. Downloaded tracks stay playable. | lib/features/settings/jellyfin/jellyfin_settings_section.dart:133 |
| `settingsStreamJellyfinMusicServerIncludingBehind` | Stream from your own Jellyfin music server, including one behind an HTTPS Cloudflare domain. | lib/features/settings/jellyfin/jellyfin_settings_section.dart:177 |
| `settingsCopyJellyfinDiagnostics` | Copy Jellyfin diagnostics | lib/features/settings/jellyfin/jellyfin_settings_section.dart:212 |
| `settingsJellyfinVersionOlderLinthraTestedAgainst` | This Jellyfin version is older than Linthra is tested against. Streaming should still work, but is untested. | lib/features/settings/jellyfin/jellyfin_settings_section.dart:373 |
| `settingsNewerMajorVersionJellyfinLinthraBeen` | This is a newer major version of Jellyfin than Linthra has been tested against. Streaming should still work — please report any issues. | lib/features/settings/jellyfin/jellyfin_settings_section.dart:383 |
| `settingsSyncLibrary` | Sync library | lib/features/settings/jellyfin/jellyfin_settings_section.dart:402 |
| `sharedSyncing` | Syncing… | lib/features/settings/jellyfin/jellyfin_settings_section.dart:402 |
| `settingsReStillSignedJellyfinSessionNeeds` | You're still signed in, but your Jellyfin session needs refreshing. | lib/features/settings/jellyfin/jellyfin_settings_section.dart:414 |
| `jellyfinConnectedSyncDidntFinish` | Connected — the library sync didn't finish, but your existing music is still available. | lib/features/settings/jellyfin/jellyfin_settings_section.dart:417 |
| `settingsConnectedLibrarySyncDidnFinishExisting` | Connected — the library sync didn't finish, but your existing music is still available. | lib/features/settings/jellyfin/jellyfin_settings_section.dart:417 |
| `settingsConnectedLibrarySyncDidnFinish` | Connected, but the library sync didn't finish. | lib/features/settings/jellyfin/jellyfin_settings_section.dart:419 |
| `settingsRetrySync` | Retry sync | lib/features/settings/jellyfin/jellyfin_settings_section.dart:436 |
| `jellyfinVersionLine` | Jellyfin {version} | lib/features/settings/jellyfin/jellyfin_settings_section.dart:459 |
| `settingsJellyfinServer` | Jellyfin Server | lib/features/settings/jellyfin/jellyfin_settings_section.dart:461 |
| `settingsConnectJellyfinServerSettingsBeforeSyncing` | Connect to your Jellyfin server in Settings before syncing. | lib/features/settings/jellyfin/jellyfin_sync_controller.dart:362 |
| `settingsSomethingWentWrongSavingJellyfinLibrary` | Something went wrong saving your Jellyfin library. Please try again. | lib/features/settings/jellyfin/jellyfin_sync_controller.dart:484 |
| `settingsPlaylistsCouldLoaded` | playlists could not be loaded | lib/features/settings/jellyfin/jellyfin_sync_controller.dart:541 |
| `settingsFavoritesCouldSynced` | favorites could not be synced | lib/features/settings/jellyfin/jellyfin_sync_controller.dart:542 |
| `settingsJellyfinLibraryLooksEmptyNothingSync` | Your Jellyfin library looks empty — nothing to sync yet. | lib/features/settings/jellyfin/jellyfin_sync_controller.dart:547 |
| `settingsSyncedJellyfinLibrary` | Synced {synced} from your Jellyfin library. | lib/features/settings/jellyfin/jellyfin_sync_controller.dart:552 |
| `settingsItemsJellyfinLibraryCouldSynced` | Some items in your Jellyfin library could not be synced. | lib/features/settings/jellyfin/jellyfin_sync_controller.dart:561 |
| `settingsItemsCouldSynced` | Some items could not be synced. | lib/features/settings/jellyfin/jellyfin_sync_controller.dart:562 |
| `settingsString3` | {failures}. | lib/features/settings/jellyfin/jellyfin_sync_controller.dart:568 |
| `settingsAnd` | {head} and {last} | lib/features/settings/jellyfin/jellyfin_sync_controller.dart:667 |
| `settingsCouldnReachJellyfinServerCheckConnection` | Couldn't reach your Jellyfin server. Check your connection and that the server is online. | lib/features/settings/jellyfin/jellyfin_sync_controller.dart:685 |
| `settingsJellyfinSessionExpiredSignSignRefresh` | Your Jellyfin session has expired. Sign out and sign in again to refresh it. | lib/features/settings/jellyfin/jellyfin_sync_controller.dart:688 |
| `settingsServerConnectedLibraryCouldFullySynced` | Your server is connected, but the library could not be fully synced just now. Your existing music is still here — try again in a moment. | lib/features/settings/jellyfin/jellyfin_sync_controller.dart:691 |
| `settingsJellyfinServerReportedErrorTryMoment` | Your Jellyfin server reported an error. Try again in a moment. | lib/features/settings/jellyfin/jellyfin_sync_controller.dart:695 |
| `settingsSyncingJellyfinLibrary` | Syncing your Jellyfin library… | lib/features/settings/jellyfin/jellyfin_sync_state.dart:59 |
| `settingsLocalNetworkAccess` | Local network access | lib/features/settings/local_network/local_network_access_card.dart:88 |
| `settingsServersLocalNetworkAndroidLocalNetwork` | One of your servers is on your local network, and Android has local network access turned off for Linthra. Turn it on under Permissions > Nearby devices to reach that server again. Music on this device keeps playing either way. | lib/features/settings/local_network/local_network_access_card.dart:97 |
| `settingsServersLocalNetworkAndroidNeedsOk` | One of your servers is on your local network. Android needs your OK before Linthra can reach it. Linthra only uses this to talk to the servers you set up. Music on this device keeps playing either way. | lib/features/settings/local_network/local_network_access_card.dart:102 |
| `settingsAllow` | Allow | lib/features/settings/local_network/local_network_access_card.dart:113 |
| `settingsOpenAndroidSettings` | Open Android settings | lib/features/settings/local_network/local_network_access_card.dart:113 |
| `settingsMeteredConnections` | Metered connections | lib/features/settings/network/metered_network_wording.dart:26 |
| `settingsWiFiMobileData` | Wi-Fi & mobile data | lib/features/settings/network/metered_network_wording.dart:26 |
| `settingsChooseHowLinthraUsesConnectionsSystem` | Choose how Linthra uses connections your system marks as metered, such as a phone hotspot. Offline and unknown connections remain protected. | lib/features/settings/network/metered_network_wording.dart:30 |
| `settingsChooseHowLinthraUsesMeteredNetworks` | Choose how Linthra uses metered networks such as LTE, 5G, or a metered Wi-Fi hotspot. Offline and unknown connections remain protected. | lib/features/settings/network/metered_network_wording.dart:33 |
| `settingsDownloadsMeteredConnections` | Downloads on metered connections | lib/features/settings/network/metered_network_wording.dart:39 |
| `settingsMobileDataUsage` | Mobile data usage | lib/features/settings/network/metered_network_wording.dart:39 |
| `settingsOfflineDownloadsCacheMeteredConnections` | Offline downloads, cache and metered connections | lib/features/settings/network/metered_network_wording.dart:43 |
| `settingsOfflineDownloadsCacheMobileData` | Offline downloads, cache and mobile data | lib/features/settings/network/metered_network_wording.dart:44 |
| `settingsUnmetered` | Unmetered only | lib/features/settings/network/metered_network_wording.dart:49 |
| `settingsWiFi` | Wi-Fi only | lib/features/settings/network/metered_network_wording.dart:49 |
| `settingsSaveData` | Save data | lib/features/settings/network/metered_network_wording.dart:50 |
| `settingsUnlimited` | Unlimited | lib/features/settings/network/metered_network_wording.dart:52 |
| `settingsUnlimitedPlan` | Unlimited plan | lib/features/settings/network/metered_network_wording.dart:52 |
| `settingsDownloadsSmartPreCacheWaitUnmetered` | Downloads and smart pre-cache wait for an unmetered connection. | lib/features/settings/network/metered_network_wording.dart:58 |
| `settingsDownloadsSmartPreCacheWaitUnmetered2` | Downloads and smart pre-cache wait for an unmetered network. | lib/features/settings/network/metered_network_wording.dart:59 |
| `settingsManualDownloadsMayUseMeteredConnection` | Manual downloads may use a metered connection. Smart pre-cache is paused. | lib/features/settings/network/metered_network_wording.dart:61 |
| `settingsManualDownloadsMayUseMobileData` | Manual downloads may use mobile data. Smart pre-cache is paused. | lib/features/settings/network/metered_network_wording.dart:63 |
| `settingsDownloadsSmartPreCacheMayUse` | Downloads and smart pre-cache may use a metered connection. | lib/features/settings/network/metered_network_wording.dart:65 |
| `settingsDownloadsSmartPreCacheMayUse2` | Downloads and smart pre-cache may use mobile data. | lib/features/settings/network/metered_network_wording.dart:66 |
| `settingsAudioOutput` | Audio output | lib/features/settings/playback/audio_output_settings_section.dart:75 |
| `settingsRefreshOutputs` | Refresh outputs | lib/features/settings/playback/audio_output_settings_section.dart:80 |
| `settingsChooseWhichSpeakersHeadsetDacLinthra` | Choose which speakers, headset or DAC Linthra plays through. "System default" follows whatever your desktop is using. | lib/features/settings/playback/audio_output_settings_section.dart:92 |
| `settingsAudioOutputWentAwayLinthraCould` | The audio output went away and Linthra could not fall back to the system default, so playback may be silent. Try again once your device is back. | lib/features/settings/playback/audio_output_settings_section.dart:105 |
| `settingsSavedOutputAvailableRightNowPlayback` | Your saved output is not available right now, so playback is using the system default. It will be used again as soon as it is back. | lib/features/settings/playback/audio_output_settings_section.dart:122 |
| `settingsOutputCouldUsedPlaybackStayedRefresh` | That output could not be used, so playback stayed on {label}. Refresh the list and try again. | lib/features/settings/playback/audio_output_settings_section.dart:132 |
| `settingsOutputNamedHandleChangePlugSomething` | This output is named by a handle that can change when you plug something in, so it is used for this session only. | lib/features/settings/playback/audio_output_settings_section.dart:141 |
| `settingsOutputsReportedAudioBackendPlaybackUses` | No outputs were reported by the audio backend. Playback uses the system default. | lib/features/settings/playback/audio_output_settings_section.dart:171 |
| `settingsLookingAudioOutputs` | Looking for audio outputs… | lib/features/settings/playback/audio_output_settings_section.dart:173 |
| `settingsOutputDevice` | Output device | lib/features/settings/playback/audio_output_settings_section.dart:189 |
| `settingsNormalizeVolumeEvensLoudnessBetweenTracks` | Normalize volume evens out loudness between tracks using ReplayGain tags when a track has them. It only turns loud tracks down (never up) and never changes the files themselves. | lib/features/settings/playback/playback_settings_section.dart:47 |
| `settingsNormalizeVolume` | Normalize volume | lib/features/settings/playback/playback_settings_section.dart:79 |
| `settingsPlayTracksEvenLoudnessUsingTheir` | Play tracks at a more even loudness using their ReplayGain tags. Off by default. | lib/features/settings/playback/playback_settings_section.dart:81 |
| `settingsAutomaticallySkipTracksPlay` | Automatically skip tracks that can't play | lib/features/settings/playback/playback_settings_section.dart:110 |
| `settingsAfterLinthraFinishesRecoveryAttemptsContinue` | After Linthra finishes its recovery attempts, continue with the next playable track instead of stopping. It shows why and counts down first, so you can stay on the track. | lib/features/settings/playback/playback_settings_section.dart:112 |
| `settingsShowAudioQuality` | Show audio quality | lib/features/settings/playback/playback_settings_section.dart:142 |
| `settingsShowFormatSampleRateBitrateWhat` | Show the format, sample rate and bitrate of what is playing on Now Playing, as the audio engine reports them. Anything it does not report stays hidden. | lib/features/settings/playback/playback_settings_section.dart:144 |
| `settingsCouldnRestoreSavedPlexConnectionDevice` | Couldn't restore your saved Plex connection from this device. {remedy} If you use Plex, connect again below. | lib/features/settings/plex/plex_settings_controller.dart:187 |
| `settingsFoundPlexMediaServerIdentityVersion` | Found your Plex Media Server{version} | lib/features/settings/plex/plex_settings_controller.dart:255 |
| `settingsContactingPlexTv` | Contacting plex.tv… | lib/features/settings/plex/plex_settings_controller.dart:328 |
| `settingsApproveLinthraPlexSignPageOpened` | Approve Linthra on the Plex sign-in page that just opened, then come back here. | lib/features/settings/plex/plex_settings_controller.dart:354 |
| `settingsSignedFindingPlexUsers` | Signed in. Finding your Plex users… | lib/features/settings/plex/plex_settings_controller.dart:384 |
| `settingsFindingPlexMediaServers` | Finding your Plex Media Servers… | lib/features/settings/plex/plex_settings_controller.dart:419 |
| `settingsPlexUser` | your Plex user | lib/features/settings/plex/plex_settings_controller.dart:492 |
| `settingsSwitching` | Switching to {who}… | lib/features/settings/plex/plex_settings_controller.dart:495 |
| `settingsPinWasnAcceptedCheckTry` | That PIN wasn't accepted. Check it and try again. | lib/features/settings/plex/plex_settings_controller.dart:522 |
| `settingsConnectingServerNameIsnotemptyServerName` | Connecting to {name} | lib/features/settings/plex/plex_settings_controller.dart:568 |
| `settingsCouldnSavePlexSessionDevice` | Couldn't save your Plex session on this device. {remedy} | lib/features/settings/plex/plex_settings_controller.dart:682 |
| `settingsPlexUser2` | Plex user | lib/features/settings/plex/plex_settings_controller.dart:783 |
| `settingsPlexMediaServer` | Plex Media Server | lib/features/settings/plex/plex_settings_controller.dart:798 |
| `settingsCouldnSaveLibrarySelection` | Couldn't save your library selection. {remedy} | lib/features/settings/plex/plex_settings_controller.dart:969 |
| `settingsCouldnRemovePlexSessionDevice` | Couldn't remove your Plex session from this device. {remedy} | lib/features/settings/plex/plex_settings_controller.dart:1010 |
| `settingsDisconnectedPlexSessionSyncedPlexTracks` | Disconnected. Your Plex session and synced Plex tracks were removed from this device. | lib/features/settings/plex/plex_settings_controller.dart:1034 |
| `settingsDisconnectedPlexSessionRemovedDevice` | Disconnected. Your Plex session was removed from this device. | lib/features/settings/plex/plex_settings_controller.dart:1036 |
| `plexYourServer` | your Plex server | lib/features/settings/plex/plex_settings_controller.dart:1141 |
| `settingsPlexServer` | your Plex server | lib/features/settings/plex/plex_settings_controller.dart:1141 |
| `settingsConnectedInfoServerversionNull` | Connected to {product}{serverVersion} | lib/features/settings/plex/plex_settings_controller.dart:1142 |
| `settingsConnectedVersionNullVersionIsnotempty` | Connected to {where}{isNotEmpty} | lib/features/settings/plex/plex_settings_controller.dart:1142 |
| `plexPlatformAndroid` | Android | lib/features/settings/plex/plex_settings_providers.dart:77 |
| `plexPlatformLinux` | Linux | lib/features/settings/plex/plex_settings_providers.dart:81 |
| `plexPlatformWindows` | Windows | lib/features/settings/plex/plex_settings_providers.dart:85 |
| `plexPlatformFuchsia` | Fuchsia | lib/features/settings/plex/plex_settings_providers.dart:87 |
| `settingsStreamPlexMediaServerConnectPlex` | Stream from your own Plex Media Server. Connect with your Plex account, pick your server, and choose which music libraries to play. | lib/features/settings/plex/plex_settings_section.dart:178 |
| `settingsReconnectPlex` | Reconnect with Plex | lib/features/settings/plex/plex_settings_section.dart:200 |
| `settingsFindingPlexUsers` | Finding your Plex users… | lib/features/settings/plex/plex_settings_section.dart:245 |
| `settingsConnectingPlexServer` | Connecting to your Plex server… | lib/features/settings/plex/plex_settings_section.dart:277 |
| `settingsConnectPlex` | Connect with Plex | lib/features/settings/plex/plex_settings_section.dart:298 |
| `settingsSignPlexAccountBrowserTokenNeeded` | Sign in with your Plex account in the browser — no token needed. Linthra never sees your password and stores only the access token Plex grants, encrypted on this device. | lib/features/settings/plex/plex_settings_section.dart:302 |
| `settingsManualSetupAdvanced` | Manual setup (advanced) | lib/features/settings/plex/plex_settings_section.dart:320 |
| `settingsPlexToken` | Plex token | lib/features/settings/plex/plex_settings_section.dart:368 |
| `settingsHideToken` | Hide token | lib/features/settings/plex/plex_settings_section.dart:376 |
| `settingsShowToken` | Show token | lib/features/settings/plex/plex_settings_section.dart:376 |
| `settingsStreaming` | Streaming | lib/features/settings/plex/plex_settings_section.dart:420 |
| `settingsWaitingPlexSign` | Waiting for your Plex sign-in… | lib/features/settings/plex/plex_settings_section.dart:473 |
| `settingsApproveLinthraPlexSignPageBrowser` | Approve Linthra on the Plex sign-in page in your browser, then come back here. | lib/features/settings/plex/plex_settings_section.dart:481 |
| `settingsOpenSignPage` | Open the sign-in page again | lib/features/settings/plex/plex_settings_section.dart:491 |
| `settingsChoosePlexUser` | Choose your Plex user | lib/features/settings/plex/plex_settings_section.dart:611 |
| `settingsPickProfileUseDeviceLibrarySynced` | Pick the profile to use on this device — only its library is synced, so onboarding stays fast. | lib/features/settings/plex/plex_settings_section.dart:614 |
| `settingsAccountOwner` | Account owner | lib/features/settings/plex/plex_settings_section.dart:646 |
| `settingsManagedProfile` | Managed profile | lib/features/settings/plex/plex_settings_section.dart:646 |
| `settingsPinProtected` | PIN protected | lib/features/settings/plex/plex_settings_section.dart:647 |
| `settingsEnterPin` | Enter the PIN for {title} | lib/features/settings/plex/plex_settings_section.dart:675 |
| `settingsPlexProfileProtectedEnterPinSwitch` | This Plex profile is protected — enter its PIN to switch into it. | lib/features/settings/plex/plex_settings_section.dart:678 |
| `settingsProfilePin` | Profile PIN | lib/features/settings/plex/plex_settings_section.dart:694 |
| `settingsContinue` | Continue | lib/features/settings/plex/plex_settings_section.dart:711 |
| `settingsPlexMediaServerFound` | No Plex Media Server found | lib/features/settings/plex/plex_settings_section.dart:743 |
| `settingsReSignedPlexAccountPlexMedia` | You're signed in, but this Plex account has no Plex Media Server linked to it yet. Set up your server (or ask its owner to share it with you), then connect again. | lib/features/settings/plex/plex_settings_section.dart:746 |
| `settingsChoosePlexServer` | Choose your Plex server | lib/features/settings/plex/plex_settings_section.dart:762 |
| `settingsAccountReachServerPickMusic` | Your account can reach more than one server — pick the one with your music. | lib/features/settings/plex/plex_settings_section.dart:765 |
| `settingsPlexMediaServer2` | Plex Media Server {version} | lib/features/settings/plex/plex_settings_section.dart:794 |
| `settingsPlexMediaServer3` | Plex Media Server {version} | lib/features/settings/plex/plex_settings_section.dart:794 |
| `settingsShared` | Shared with you | lib/features/settings/plex/plex_settings_section.dart:797 |
| `settingsMusicLibraries` | Music libraries | lib/features/settings/plex/plex_settings_section.dart:862 |
| `settingsChooseWhichPlexMusicLibrariesLinthra` | Choose which Plex music libraries Linthra plays from. | lib/features/settings/plex/plex_settings_section.dart:872 |
| `settingsLoadingMusicLibraries` | Loading music libraries… | lib/features/settings/plex/plex_settings_section.dart:888 |
| `settingsMusicLibrariesHavenLoadedYet` | Your music libraries haven't loaded yet. | lib/features/settings/plex/plex_settings_section.dart:899 |
| `settingsMusicLibrariesFoundServerCreateMusic` | No music libraries found on this server. Create a music library in Plex, then refresh. | lib/features/settings/plex/plex_settings_section.dart:905 |
| `settingsLibrariesSelectedYetSelectLeastPlay` | No libraries selected yet — select at least one to play its music. | lib/features/settings/plex/plex_settings_section.dart:927 |
| `settingsSyncPlexLibrary` | Sync Plex library | lib/features/settings/plex/plex_settings_section.dart:947 |
| `settingsDisconnectPlex` | Disconnect Plex | lib/features/settings/plex/plex_settings_section.dart:958 |
| `settingsConnectPlexServerSettingsBeforeSyncing` | Connect to your Plex server in Settings before syncing. | lib/features/settings/plex/plex_sync_controller.dart:180 |
| `settingsSomethingWentWrongSavingPlexLibrary` | Something went wrong saving your Plex library. Please try again. | lib/features/settings/plex/plex_sync_controller.dart:504 |
| `settingsMusicLibrariesSelectedChooseLeastAbove` | No music libraries are selected — choose at least one above to sync its music. | lib/features/settings/plex/plex_sync_controller.dart:517 |
| `plexNoTracksToSync` | Your selected libraries have no tracks yet — nothing to sync. | lib/features/settings/plex/plex_sync_controller.dart:521 |
| `settingsPlexLibraryDate` | Your Plex library is already up to date ({count}). | lib/features/settings/plex/plex_sync_controller.dart:524 |
| `settingsSyncedPlexLibraries` | Synced {count} from your Plex libraries. | lib/features/settings/plex/plex_sync_controller.dart:527 |
| `settingsCouldnReachPlexServerCheckConnection` | Couldn't reach your Plex server. Check your connection and that the server is online. | lib/features/settings/plex/plex_sync_controller.dart:536 |
| `settingsPlexSessionRejectedServerDisconnectConnect` | Your Plex session was rejected by the server. Disconnect and connect again with a new token. | lib/features/settings/plex/plex_sync_controller.dart:539 |
| `settingsServerDidnRespondLikePlexMedia` | That server didn't respond like a Plex Media Server. Double-check the server address in Settings. | lib/features/settings/plex/plex_sync_controller.dart:542 |
| `settingsPlexServerReportedErrorTryMoment` | Your Plex server reported an error. Try again in a moment. | lib/features/settings/plex/plex_sync_controller.dart:545 |
| `settingsSelectedLibraryWasnFoundPlexServer` | A selected library wasn't found on your Plex server. Refresh your music libraries in Settings, then sync again. | lib/features/settings/plex/plex_sync_controller.dart:547 |
| `settingsScanningPlexLibraries` | Scanning your Plex libraries… | lib/features/settings/plex/plex_sync_state.dart:30 |
| `settingsSavingPlexLibraries` | Saving your Plex libraries… | lib/features/settings/plex/plex_sync_state.dart:39 |
| `settingsSmartPreCache` | Smart pre-cache | lib/features/settings/precache/precache_settings_section.dart:47 |
| `settingsLinthraQuietlyCachesNextFewTracks` | Linthra quietly caches the next few tracks in your queue so they play instantly — even offline. Pre-cached tracks are automatic and may be removed automatically to stay under your cache limit. | lib/features/settings/precache/precache_settings_section.dart:52 |
| `settingsLinthraAutomaticSongCacheTurnOff` | This is Linthra's automatic song cache. Turn it off to stop Linthra fetching song data on its own — streaming still works, and any song you explicitly download stays available offline. | lib/features/settings/precache/precache_settings_section.dart:59 |
| `settingsKeepSongGoodUseKeepOffline` | To keep a song for good, use "Keep offline" on a download — pinned tracks are protected and never removed automatically. | lib/features/settings/precache/precache_settings_section.dart:66 |
| `settingsPreCacheUpcomingTracks` | Pre-cache upcoming tracks | lib/features/settings/precache/precache_settings_section.dart:74 |
| `settingsFollowsMobileDataSettingCacheLimit` | Follows your mobile-data setting and cache limit | lib/features/settings/precache/precache_settings_section.dart:76 |
| `settingsSongsPreCache` | Songs to pre-cache | lib/features/settings/precache/precache_settings_section.dart:140 |
| `settingsChange` | Change | lib/features/settings/precache/precache_settings_section.dart:152 |
| `settingsBetween` | Between {min} and {max} | lib/features/settings/precache/precache_settings_section.dart:255 |
| `settingsSettingsSidebar` | settings sidebar {category} | lib/features/settings/settings_panes.dart:188 |
| `navigationSettings` | Settings | lib/features/settings/settings_screen.dart:26 |
| `settingsPickCategorySeeSettings` | Pick a category to see its settings. | lib/features/settings/settings_screen.dart:29 |
| `settingsHelpKeepLinthraFreeOpenSource2` | Help keep Linthra free and open source. Support is always optional. | lib/features/settings/settings_screen.dart:164 |
| `settingsAutomatic` | Automatic | lib/features/settings/source/default_provider_section.dart:34 |
| `settingsUseServerRecentlySigned` | Use the server you most recently signed into. | lib/features/settings/source/default_provider_section.dart:35 |
| `settingsPreferCopyDeviceExists` | Prefer a copy on this device when one exists. | lib/features/settings/source/default_provider_section.dart:55 |
| `settingsDefaultSource` | Default source | lib/features/settings/source/default_provider_section.dart:81 |
| `settingsSongAvailablePlacePlaySourceSource` | When the same song is available from more than one place, play it from this source. If that source does not have the song, Linthra uses another available copy. | lib/features/settings/source/default_provider_section.dart:86 |
| `settingsMusicDeviceLibraryUseChangePick` | All music on this device is already in your library. Use Change to pick folders instead. | lib/features/settings/source/local_music_controller.dart:112 |
| `settingsFolderPartLibrary` | That folder is already part of your library. | lib/features/settings/source/local_music_controller.dart:129 |
| `settingsFolderRemovedFilesDeleted` | Folder removed. Your files were not deleted. | lib/features/settings/source/local_music_controller.dart:153 |
| `settingsDeviceMusicAccessGrantedKeepUsing` | Device music access was not granted. You can keep using a selected folder instead. | lib/features/settings/source/local_music_controller.dart:339 |
| `settingsLocalMusicForgottenFilesDeleted` | Local music forgotten. Your files were not deleted. | lib/features/settings/source/local_music_controller.dart:392 |
| `settingsCouldnUpdateLibraryNothingChangedTry` | Couldn't update your library, so nothing was changed. Try again. | lib/features/settings/source/local_music_controller.dart:418 |
| `settingsCouldScanDeviceMusicLibraryCheck` | Could not scan the device music library. Check device music access in Android settings, or choose a folder instead. | lib/features/settings/source/local_music_controller.dart:454 |
| `settingsCouldnReadMusicFoldersCheckDrives` | Couldn't read any of your music folders. Check that the drives are connected, or select them again. | lib/features/settings/source/local_music_controller.dart:459 |
| `settingsCouldnScanFolderTrySelecting` | Couldn't scan that folder. Try selecting it again. | lib/features/settings/source/local_music_controller.dart:462 |
| `settingsDevice` | this device | lib/features/settings/source/local_music_controller.dart:469 |
| `settingsFolder` | this folder | lib/features/settings/source/local_music_controller.dart:473 |
| `settingsAdded` | Added {tracks} from {source}. {suffix} | lib/features/settings/source/local_music_controller.dart:478 |
| `settingsAdded2` | Added {tracks} from {source}. | lib/features/settings/source/local_music_controller.dart:480 |
| `settingsMusicFoundAndroidMediastore` | No music was found in Android MediaStore. | lib/features/settings/source/local_music_controller.dart:492 |
| `settingsMusicFoundFoldersLinthraCouldRead` | No music found in the folders Linthra could read. {suffix} | lib/features/settings/source/local_music_controller.dart:494 |
| `settingsMusicFoundLinthraMayAccessFolder` | No music found. Linthra may not have access to that folder — try selecting it again. | lib/features/settings/source/local_music_controller.dart:497 |
| `settingsPlayableAudioFoundThoseFolders` | No playable audio found in those folders. | lib/features/settings/source/local_music_controller.dart:500 |
| `settingsPlayableAudioFoundFolder` | No playable audio found in that folder. | lib/features/settings/source/local_music_controller.dart:501 |
| `settingsLinthraStillIsnAllowedReadDevice` | Linthra still isn't allowed to read this device's music library. Re-enable music access in Android settings, or use a folder instead. | lib/features/settings/source/local_music_controller.dart:518 |
| `settingsLinthraStillCouldnReadDeviceMusic` | Linthra still couldn't read this device's music library. Try again, or use a folder instead. | lib/features/settings/source/local_music_controller.dart:521 |
| `settingsFolderStillIsnReconnectDriveSelect` | That folder still isn't there. Reconnect the drive, or select the folder again if the music moved. | lib/features/settings/source/local_music_controller.dart:526 |
| `settingsLinthraStillIsnAllowedReadFolder` | Linthra still isn't allowed to read that folder. Check its permissions, or select the folder again. | lib/features/settings/source/local_music_controller.dart:529 |
| `settingsStorageStillRespondingReconnectTry` | That storage still is not responding. Reconnect it and try again. | lib/features/settings/source/local_music_controller.dart:532 |
| `settingsLinthraStillCouldnReadFolderTry` | Linthra still couldn't read that folder. Try selecting it again. | lib/features/settings/source/local_music_controller.dart:535 |
| `settingsFolderStillEmptyMountDriveShare` | That folder is still empty. Mount the drive or share it's on, or tell Linthra it is empty on purpose. | lib/features/settings/source/local_music_controller.dart:538 |
| `settingsLinthraFindFolderLibraryLeftReconnect` | Linthra can't find that folder, so your library was left as it was. Reconnect the drive, or pick another folder. | lib/features/settings/source/local_music_controller.dart:548 |
| `settingsLinthraIsnAllowedReadFolderLibrary` | Linthra isn't allowed to read that folder, so your library was left as it was. Check its permissions, or pick another folder. | lib/features/settings/source/local_music_controller.dart:551 |
| `settingsFolderStorageIsnRespondingLibraryLeft` | That folder's storage isn't responding, so your library was left as it was. Reconnect it, or pick another folder. | lib/features/settings/source/local_music_controller.dart:554 |
| `settingsLinthraCouldnReadFolderLibraryLeft` | Linthra couldn't read that folder, so your library was left as it was. Try again, or pick another folder. | lib/features/settings/source/local_music_controller.dart:557 |
| `settingsFolderEmptyLibraryLeftMountDrive` | That folder is empty, so your library was left as it was. Mount the drive or share it is on, or pick another folder. | lib/features/settings/source/local_music_controller.dart:560 |
| `settingsCouldReadTheirMusicKept` | {unavailable} {folders} could not be read, so their music was kept as it was. | lib/features/settings/source/local_music_controller.dart:567 |
| `settingsLocalMusicSourceSelectedYet` | No local music source selected yet. | lib/features/settings/source/local_music_settings_section.dart:108 |
| `settingsChooseMusicDeviceDeviceWideMediastore` | Choose all music on this device for device-wide MediaStore access, or select folders for narrower Android folder access. Android 13+ uses the Music and audio permission; Android 12 and older use the legacy shared-storage read permission. Linthra never requests All files access. | lib/features/settings/source/local_music_settings_section.dart:173 |
| `settingsPlayMusicFoldersComputerExternalDrives` | Play music from folders on this computer or on external drives. Add as many as you like — they are scanned together as one library. Linthra reads only the folders you choose in the system file chooser: it needs no broad filesystem permission, and your files are never moved or copied. | lib/features/settings/source/local_music_settings_section.dart:179 |
| `settingsPrivacyPermissions` | Privacy & permissions | lib/features/settings/source/local_music_settings_section.dart:213 |
| `settingsDeviceMusicAccess` | Device music access: {permission} | lib/features/settings/source/local_music_settings_section.dart:216 |
| `settingsAndroidSettings` | Android settings | lib/features/settings/source/local_music_settings_section.dart:230 |
| `settingsRefreshStatus` | Refresh status | lib/features/settings/source/local_music_settings_section.dart:234 |
| `sourceAllowed` | Allowed | lib/features/settings/source/local_music_settings_section.dart:247 |
| `sourceDenied` | Denied | lib/features/settings/source/local_music_settings_section.dart:249 |
| `settingsRequested` | Not requested | lib/features/settings/source/local_music_settings_section.dart:251 |
| `sourceUnavailable` | Unavailable | lib/features/settings/source/local_music_settings_section.dart:253 |
| `settingsLocalLibraryModeDeviceMusicThrough` | Local library mode: all device music through Android MediaStore. Android 13+ exposes Music and audio; older Android versions use the legacy shared-storage read permission for this device-wide mode. Revoking that access stops this scan. | lib/features/settings/source/local_music_settings_section.dart:261 |
| `settingsSelectedFolderTargetedStorageAccessFramework` | Selected folder: targeted Storage Access Framework grant. This folder grant may not appear as a normal Android runtime permission. | lib/features/settings/source/local_music_settings_section.dart:267 |
| `settingsDeviceWideAccessRequestedChooseMusic` | Device-wide access is requested only if you choose All music on this device. Folder access stays targeted and separate. | lib/features/settings/source/local_music_settings_section.dart:270 |
| `settingsRemoveFolder` | Remove this folder | lib/features/settings/source/local_music_settings_section.dart:402 |
| `settingsLastScanCouldnFinish` | Last scan couldn't finish | lib/features/settings/source/local_music_settings_section.dart:469 |
| `settingsLastScanAdded` | Last scan: {importedTracks} {word} added | lib/features/settings/source/local_music_settings_section.dart:472 |
| `settingsLastScanMusicDevice` | Last scan: no music on this device | lib/features/settings/source/local_music_settings_section.dart:475 |
| `sourceLastScanNoTracksFound` | Last scan: no tracks found | lib/features/settings/source/local_music_settings_section.dart:476 |
| `settingsDeviceMusicAccessOffReEnable` | Device music access is off. Re-enable it in Android settings or select a folder instead. | lib/features/settings/source/local_music_settings_section.dart:531 |
| `settingsLinthraCouldnReadAndroidSharedMusic` | Linthra couldn't read Android's shared music library. Try scanning this device again. Your indexed music stays as it is. | lib/features/settings/source/local_music_settings_section.dart:538 |
| `settingsAndroidMusicLibraryReportedAudioDevice` | Android's music library reported no audio on this device. Music added since the last scan shows up after another scan. | lib/features/settings/source/local_music_settings_section.dart:541 |
| `settingsCommonSdCards` |  — common with SD cards | lib/features/settings/source/local_music_settings_section.dart:549 |
| `settingsLinthraCouldnReadFolderSelectRestore` | Linthra couldn't read this folder{sdNote}. Select it again with {chooser} to restore access. | lib/features/settings/source/local_music_settings_section.dart:550 |
| `settingsFolderDoesnSeemContainAudioLinthra` | This folder doesn't seem to contain audio Linthra recognizes. Check that it has supported audio files (like MP3, M4A, FLAC, or OGG), or select the folder again with {chooser}. | lib/features/settings/source/local_music_settings_section.dart:553 |
| `settingsAndroidFolderChooser` | Android's folder chooser | lib/features/settings/source/local_music_settings_section.dart:559 |
| `settingsSystemFolderChooser` | the system folder chooser | lib/features/settings/source/local_music_settings_section.dart:559 |
| `settingsRescan` | Rescan | lib/features/settings/source/local_music_settings_section.dart:626 |
| `settingsUseFolder` | Use a folder | lib/features/settings/source/local_music_settings_section.dart:642 |
| `settingsForgetLocalMusic` | Forget local music | lib/features/settings/source/local_music_settings_section.dart:666 |
| `settingsPlaybackSourceStrategy` | Playback source strategy | lib/features/settings/source/playback_source_strategy_section.dart:45 |
| `settingsSongAvailablePlaceChooseWhichCopy` | When the same song is available from more than one place, choose which copy Linthra plays first. If that copy fails, Linthra still falls back to another one. | lib/features/settings/source/playback_source_strategy_section.dart:51 |
| `settingsSignStreamJellyfinLibrary` | Sign in to stream your Jellyfin library. | lib/features/settings/source/provider_summary_cards.dart:385 |
| `settingsSyncingLibrary` | Syncing your library… | lib/features/settings/source/provider_summary_cards.dart:387 |
| `settingsSyncNow` | Sync now | lib/features/settings/source/provider_summary_cards.dart:412 |
| `settingsSignStreamNavidromeSubsonicLibrary` | Sign in to stream your Navidrome / Subsonic library. | lib/features/settings/source/provider_summary_cards.dart:449 |
| `settingsConnectPlexAccountStreamMusic` | Connect your Plex account to stream your music. | lib/features/settings/source/provider_summary_cards.dart:514 |
| `settingsScanningLibraries` | Scanning your libraries… | lib/features/settings/source/provider_summary_cards.dart:519 |
| `settingsSavingLibraries` | Saving your libraries… | lib/features/settings/source/provider_summary_cards.dart:521 |
| `settingsFolderSelected` | No folder selected | lib/features/settings/source/provider_summary_cards.dart:594 |
| `settingsPickFolderDevicePlayMusic` | Pick a folder on this device to play your own music. | lib/features/settings/source/provider_summary_cards.dart:596 |
| `settingsDeviceMusicAccessOff` | Device music access off | lib/features/settings/source/provider_summary_cards.dart:599 |
| `settingsFolderAccessLost` | Folder access lost | lib/features/settings/source/provider_summary_cards.dart:602 |
| `settingsFolderOffline` | A folder is offline | lib/features/settings/source/provider_summary_cards.dart:602 |
| `settingsDeviceMusicSelected` | Device music selected | lib/features/settings/source/provider_summary_cards.dart:611 |
| `settingsFoldersSelected` | Folders selected | lib/features/settings/source/provider_summary_cards.dart:613 |
| `settingsFolderSelected2` | Folder selected | lib/features/settings/source/provider_summary_cards.dart:614 |
| `settingsCouldnRestoreSavedNavidromeSubsonicSign` | Couldn't restore your saved Navidrome/Subsonic sign-in from this device. {remedy} | lib/features/settings/subsonic/subsonic_settings_controller.dart:84 |
| `settingsCouldnSaveNavidromeSubsonicSignDevice` | Couldn't save your Navidrome/Subsonic sign-in on this device. {remedy} | lib/features/settings/subsonic/subsonic_settings_controller.dart:179 |
| `settingsCouldnRemoveNavidromeSubsonicSignDevice` | Couldn't remove your Navidrome/Subsonic sign-in from this device. {remedy} | lib/features/settings/subsonic/subsonic_settings_controller.dart:255 |
| `settingsSignedSubsonicSettingsCleared` | Signed out. Your Subsonic settings were cleared. | lib/features/settings/subsonic/subsonic_settings_controller.dart:290 |
| `settingsLegacySignPasswordKeptEncryptedDevice` | With legacy sign-in, your password is kept encrypted on this device and sent with every request. | lib/features/settings/subsonic/subsonic_settings_section.dart:128 |
| `settingsPasswordNeverStoredDerivedTokenKept` | Your password is never stored — only a derived token is kept. | lib/features/settings/subsonic/subsonic_settings_section.dart:130 |
| `settingsStreamNavidromeSubsonicCompatibleServerIncluding` | Stream from your own Navidrome or other Subsonic-compatible server, including one behind an HTTPS reverse proxy. {passwordNote} | lib/features/settings/subsonic/subsonic_settings_section.dart:148 |
| `settingsLegacySignHttps` | Legacy sign-in (https only) | lib/features/settings/subsonic/subsonic_settings_section.dart:238 |
| `settingsServersRefuseTokenSignLikeNextcloud` | For servers that refuse token sign-in, like Nextcloud Music. Sends your password with every request, so use an app password or API key if your server has one. | lib/features/settings/subsonic/subsonic_settings_section.dart:240 |
| `settingsSignedLegacySign` | Signed in with legacy sign-in | lib/features/settings/subsonic/subsonic_settings_section.dart:357 |
| `settingsSyncNavidromeLibrary` | Sync Navidrome library | lib/features/settings/subsonic/subsonic_settings_section.dart:396 |
| `settingsConnectSubsonicNavidromeServerSettingsBefore` | Connect to your Subsonic/Navidrome server in Settings before syncing. | lib/features/settings/subsonic/subsonic_sync_controller.dart:429 |
| `settingsSomethingWentWrongSavingLibraryPlease` | Something went wrong saving your library. Please try again. | lib/features/settings/subsonic/subsonic_sync_controller.dart:570 |
| `settingsSavedLinthraTryComeBackApp` | {message} {kept} saved; Linthra will try again when you come back to the app. | lib/features/settings/subsonic/subsonic_sync_controller.dart:599 |
| `settingsSaved2` | {message} {kept} saved. | lib/features/settings/subsonic/subsonic_sync_controller.dart:601 |
| `settingsLibraryLooksEmptyNothingSyncYet` | Your library looks empty — nothing to sync yet. | lib/features/settings/subsonic/subsonic_sync_controller.dart:731 |
| `settingsSyncedLibrary` | Synced your library. | lib/features/settings/subsonic/subsonic_sync_controller.dart:732 |
| `settingsSynced` | Synced {synced}. | lib/features/settings/subsonic/subsonic_sync_controller.dart:734 |
| `settings1AlbumCouldnReadNothingRemoved` |  1 album couldn't be read, so nothing was removed this time. Sync again to retry it. | lib/features/settings/subsonic/subsonic_sync_controller.dart:738 |
| `settingsAlbumsCouldnReadNothingRemovedTime` |  {count} albums couldn't be read, so nothing was removed this time. Sync again to retry them. | lib/features/settings/subsonic/subsonic_sync_controller.dart:740 |
| `settingsLinthraCouldnConfirmReadWholeLibrary` |  Linthra couldn't confirm it read your whole library, so nothing was removed this time. | lib/features/settings/subsonic/subsonic_sync_controller.dart:743 |
| `settingsItemsCouldSynced2` |  Some items could not be synced ({failures}). | lib/features/settings/subsonic/subsonic_sync_controller.dart:747 |
| `settingsCouldnReachMusicServerCheckConnection` | Couldn't reach your music server. Check your connection and that the server is online. | lib/features/settings/subsonic/subsonic_sync_controller.dart:765 |
| `settingsSessionRejectedSignSignRefresh` | Your session was rejected. Sign out and sign in again to refresh it. | lib/features/settings/subsonic/subsonic_sync_controller.dart:768 |
| `settingsServerDidnRespondLikeSubsonicDouble` | That server didn't respond like Subsonic. Double-check the server address in Settings. | lib/features/settings/subsonic/subsonic_sync_controller.dart:771 |
| `settingsMusicServerReportedErrorTryMoment` | Your music server reported an error. Try again in a moment. | lib/features/settings/subsonic/subsonic_sync_controller.dart:774 |
| `settingsRetry` | , will retry | lib/features/settings/subsonic/subsonic_sync_state.dart:118 |
| `settingsInterruptedRetry` | interrupted, will retry | lib/features/settings/subsonic/subsonic_sync_state.dart:121 |
| `settingsSyncingSaved` | syncing ({savedTrackCount} saved) | lib/features/settings/subsonic/subsonic_sync_state.dart:123 |
| `settingsOkTracks` | ok ({count} tracks) | lib/features/settings/subsonic/subsonic_sync_state.dart:125 |
| `settingsIncompleteTracksStaleTracksKept` | incomplete ({count} tracks, {unread}stale tracks kept{retry}) | lib/features/settings/subsonic/subsonic_sync_state.dart:132 |
| `settingsFailedSaved` | failed: {unexpectedErrorKind} ({savedTrackCount} saved{retry}) | lib/features/settings/subsonic/subsonic_sync_state.dart:135 |
| `shellQueuePanelToggle` | queue panel toggle | lib/features/shell/home_shell.dart:114 |
| `shellOpensConnectionSettings` | Opens connection settings | lib/features/shell/sidebar_source_status.dart:94 |
| `shellConnected` | {sourceName} connected | lib/features/shell/source_status.dart:111 |
| `shellChecking` | Checking | lib/features/shell/source_status.dart:118 |
| `shellUnreachable` | Unreachable | lib/features/shell/source_status.dart:126 |
| `smartMixesMixFound` | Mix not found | lib/features/smart_mixes/smart_mix_detail_screen.dart:35 |
| `smartMixesSmartMixLongerAvailable` | This smart mix is no longer available. | lib/features/smart_mixes/smart_mix_detail_screen.dart:36 |
| `smartMixesLoadingTracks` | Loading tracks | lib/features/smart_mixes/smart_mix_detail_screen.dart:54 |
| `smartMixesCouldnBuildMix` | Couldn't build this mix | lib/features/smart_mixes/smart_mix_detail_screen.dart:57 |
| `smartMixesNothingYet` | Nothing here yet | lib/features/smart_mixes/smart_mix_detail_screen.dart:74 |
| `smartMixesAddMusicFolderSyncServerFill` | Add a music folder or sync a server to fill your library. | lib/features/smart_mixes/smart_mix_detail_screen.dart:125 |
| `smartMixesPlayMusicLlShow` | Play some music and it’ll show up here. | lib/features/smart_mixes/smart_mix_detail_screen.dart:127 |
| `smartMixesPlayedTracksAppearListen` | Your most-played tracks appear here as you listen. | lib/features/smart_mixes/smart_mix_detail_screen.dart:129 |
| `smartMixesDownloadTracksOfflineLlAppear` | Download tracks for offline and they’ll appear here. | lib/features/smart_mixes/smart_mix_detail_screen.dart:133 |
| `smartMixesAddMusicLinthraShuffleMix` | Add some music and Linthra will shuffle up a mix. | lib/features/smart_mixes/smart_mix_detail_screen.dart:135 |
| `smartMixesOnceVeHeardEverythingMixEmpty` | Once you’ve heard everything, this mix will be empty. | lib/features/smart_mixes/smart_mix_detail_screen.dart:137 |
| `smartMixesLoadingSmartMixes` | Loading smart mixes | lib/features/smart_mixes/smart_mixes_screen.dart:27 |
| `smartMixesCouldnBuildMixes` | Couldn't build your mixes | lib/features/smart_mixes/smart_mixes_screen.dart:30 |
| `supportGithubAuthorizationCancelled` | GitHub authorization was cancelled. | lib/features/support/github_sponsor_controller.dart:111 |
| `supportCouldRemoveGithubAuthorizationDeviceTry` | Could not remove the GitHub authorization from this device. Try again. | lib/features/support/github_sponsor_controller.dart:291 |
| `supportGithubAccountActiveMonthlySponsorship` | This GitHub account does not have an active monthly sponsorship. | lib/features/support/github_sponsor_controller.dart:335 |
| `supportGithubAuthorizationChangedCheckingTry` | GitHub authorization changed while checking. Try again. | lib/features/support/github_sponsor_controller.dart:376 |
| `supportGithubSponsorVerificationFailedTry` | GitHub sponsor verification failed. Try again. | lib/features/support/github_sponsor_controller.dart:420 |
| `supportOpenGithubEnterCodeApproveLinthra` | Open GitHub, enter this code, and approve Linthra. The app will then verify your active monthly sponsorship. | lib/features/support/github_sponsor_unlock_dialog.dart:39 |
| `supportWaitingGithubAuthorization` | Waiting for GitHub authorization… | lib/features/support/github_sponsor_unlock_dialog.dart:57 |
| `supportOpenGithubVerify` | Open GitHub and verify | lib/features/support/github_sponsor_unlock_dialog.dart:79 |
| `supportCouldOpenGithubOpenGithubCom` | Could not open GitHub. Open github.com/login/device manually. | lib/features/support/github_sponsor_unlock_dialog.dart:99 |
| `supportActiveMonthlyGithubSponsorshipFoundAccount` | No active monthly GitHub sponsorship was found for this account. | lib/features/support/github_sponsor_unlock_dialog.dart:116 |
| `supportExternallinkActionMustCarryUrlOpen` | An externalLink action must carry the URL to open. | lib/features/support/support_action.dart:45 |
| `supportGithubSponsors` | GitHub Sponsors | lib/features/support/support_actions_provider.dart:93 |
| `supportSponsorLinthraGithubOffMonthly` | Sponsor Linthra on GitHub — one-off or monthly. | lib/features/support/support_actions_provider.dart:94 |
| `supportFundingSupporterModel` | Funding & supporter model | lib/features/support/support_actions_provider.dart:101 |
| `supportHowSupportUsedWhatPlanned` | How support is used and what is planned. | lib/features/support/support_actions_provider.dart:102 |
| `supportViewSourceCode` | View source code | lib/features/support/support_actions_provider.dart:109 |
| `supportLinthraOpenSourceReadBuildContribute` | Linthra is open source — read, build, and contribute. | lib/features/support/support_actions_provider.dart:110 |
| `supportBecomeSupporter` | Become a supporter | lib/features/support/support_actions_provider.dart:125 |
| `supportTimeSupporterPurchasesComingPlayStore` | One-time supporter purchases are coming to the Play Store edition. | lib/features/support/support_actions_provider.dart:126 |
| `supportLinthraFreeOpenSource` | Linthra is free and open source | lib/features/support/support_screen.dart:100 |
| `supportSupportingLinthraCompletelyOptionalNeverRequired` | Supporting Linthra is completely optional and never required. Every core music feature is free, with no ads and no tracking — support simply helps the project keep going. | lib/features/support/support_screen.dart:110 |
| `supportAdsTrackingLockedCoreFeatures` | No ads. No tracking. No locked core features. | lib/features/support/support_screen.dart:117 |
| `supportActiveMonthlyGithubSponsorshipUnlocksCustom` | An active monthly GitHub sponsorship unlocks the custom color palette. Classic, Neon, Gold, and Black & White icon themes stay free, alongside playback, offline listening, server connections, and Android Auto. Every music feature works without a GitHub account. | lib/features/support/support_screen.dart:124 |
| `supportWhereSupportGoes` | Where your support goes | lib/features/support/support_screen.dart:133 |
| `supportDevelopmentNewFeatures` | Development and new features | lib/features/support/support_screen.dart:141 |
| `supportTestingDevices` | Testing devices | lib/features/support/support_screen.dart:145 |
| `supportAppStoreDistributionCosts` | App store and distribution costs | lib/features/support/support_screen.dart:149 |
| `supportLongTermMaintenance` | Long-term maintenance | lib/features/support/support_screen.dart:153 |
| `supportComingSoon` | Coming soon | lib/features/support/support_screen.dart:241 |
| `supportCoreFeaturesBuiltIconThemesStay` | All core features and built-in icon themes stay free and unlocked. GitHub sponsorship may unlock the custom palette — never change how the app plays, syncs, caches, or connects to your music. | lib/features/support/support_screen.dart:264 |
| `supportGithubSponsorAccount` | GitHub Sponsor account | lib/features/support/support_screen.dart:290 |
| `supportGithubSponsorConnectAccountVerifySponsorship` | Already a GitHub Sponsor? Connect your account to verify your sponsorship. | lib/features/support/support_screen.dart:295 |
| `supportMonthlySponsorshipVerified` | Monthly sponsorship verified. | lib/features/support/support_screen.dart:299 |
| `sharedListKeyboardNavigation` | list keyboard navigation | lib/shared/focus/list_keyboard_navigation.dart:63 |
| `sharedLossless` | Lossless | lib/shared/format/audio_quality_label.dart:13 |
| `sharedSampleRateKhz` | {khz} kHz | lib/shared/format/audio_quality_label.dart:15 |
| `sharedBitDepthBits` | {bitDepth}-bit | lib/shared/format/audio_quality_label.dart:16 |
| `sharedBitrateKbps` | {kbps} kbps | lib/shared/format/audio_quality_label.dart:17 |
| `sharedLosslessSemantic` | lossless | lib/shared/format/audio_quality_label.dart:26 |
| `sharedSampleRateKilohertz` | {khz} kilohertz | lib/shared/format/audio_quality_label.dart:28 |
| `sharedBitrateKilobits` | {kbps} kilobits per second | lib/shared/format/audio_quality_label.dart:31 |
| `sharedAudioQualityPartsJoin` | Audio quality: {join} | lib/shared/format/audio_quality_label.dart:33 |
| `sharedPcmFloat` | PCM float | lib/shared/format/audio_quality_label.dart:40 |
| `sharedPcm` | PCM | lib/shared/format/audio_quality_label.dart:41 |
| `sharedFlac` | FLAC | lib/shared/format/audio_quality_label.dart:43 |
| `sharedAlac` | ALAC | lib/shared/format/audio_quality_label.dart:44 |
| `sharedMp3` | MP3 | lib/shared/format/audio_quality_label.dart:45 |
| `sharedMp2` | MP2 | lib/shared/format/audio_quality_label.dart:46 |
| `sharedAac` | AAC | lib/shared/format/audio_quality_label.dart:47 |
| `sharedOpus` | Opus | lib/shared/format/audio_quality_label.dart:48 |
| `sharedVorbis` | Vorbis | lib/shared/format/audio_quality_label.dart:49 |
| `sharedApe` | APE | lib/shared/format/audio_quality_label.dart:50 |
| `sharedWavpack` | WavPack | lib/shared/format/audio_quality_label.dart:51 |
| `sharedTta` | TTA | lib/shared/format/audio_quality_label.dart:52 |
| `sharedWma` | WMA | lib/shared/format/audio_quality_label.dart:53 |
| `sharedWmaPro` | WMA Pro | lib/shared/format/audio_quality_label.dart:54 |
| `sharedWmaLossless` | WMA Lossless | lib/shared/format/audio_quality_label.dart:55 |
| `sharedAc3` | AC-3 | lib/shared/format/audio_quality_label.dart:56 |
| `sharedEac3` | E-AC-3 | lib/shared/format/audio_quality_label.dart:57 |
| `sharedDts` | DTS | lib/shared/format/audio_quality_label.dart:58 |
| `sharedTruehd` | TrueHD | lib/shared/format/audio_quality_label.dart:59 |
| `sharedListBesideDetailPane` | list beside detail pane | lib/shared/layout/pane_layout.dart:94 |
| `sharedCoverresizeimageCannotComposedAnotherImageproviderApplies` | CoverResizeImage cannot be composed with another ImageProvider that applies getTargetSize. | lib/shared/widgets/artwork_image.dart:222 |
| `sharedLoading` | Loading | lib/shared/widgets/loading_indicator.dart:21 |
| `sharedNowPlayingPaused` | Now playing, paused | lib/shared/widgets/now_playing_indicator.dart:117 |
| `appCmd` | Cmd | lib/shared/widgets/reorder_handle.dart:15 |
| `sharedMove` | Move up | lib/shared/widgets/reorder_handle.dart:127 |
| `sharedMoveDown` | Move down | lib/shared/widgets/reorder_handle.dart:129 |
| `sharedReorderDrag` | Reorder (drag, or {platform} + ↑ / ↓) | lib/shared/widgets/reorder_handle.dart:146 |
| `sharedReorderTooltip` | Reorder (drag, or {modifier} + ↑ / ↓) | lib/shared/widgets/reorder_handle.dart:146 |
| `sharedReorder` | Reorder | lib/shared/widgets/reorder_handle.dart:159 |
| `sharedNow` | just now | lib/shared/widgets/sync_status_view.dart:97 |
| `sharedYesterday` | yesterday | lib/shared/widgets/sync_status_view.dart:106 |
| `sharedDaysAgo` | {count} days ago | lib/shared/widgets/sync_status_view.dart:107 |
| `sharedSynced` | Synced | lib/shared/widgets/sync_status_view.dart:259 |
| `sharedSyncedWhen` | Synced {when} | lib/shared/widgets/sync_status_view.dart:259 |
| `sharedLastSyncFailed` | Last sync failed | lib/shared/widgets/sync_status_view.dart:261 |
| `sharedNeverSynced` | Never synced | lib/shared/widgets/sync_status_view.dart:263 |
| `sharedLastSynced` | Last synced {now} | lib/shared/widgets/sync_status_view.dart:276 |
| `sharedCouldnLoadCover` | Couldn't load the cover. | lib/shared/widgets/unredirected_network_image.dart:94 |
| `sharedCouldnLoadCoverHttp` | Couldn't load the cover (HTTP {statusCode}). | lib/shared/widgets/unredirected_network_image.dart:95 |
| `sharedFavorite` | that favorite | lib/shared/widgets/unsaved_change_notice.dart:33 |
| `sharedPlaylistChange` | that playlist change | lib/shared/widgets/unsaved_change_notice.dart:34 |
| `sharedListeningHistory` | your listening history | lib/shared/widgets/unsaved_change_notice.dart:35 |
| `sharedSongsAdded` | when your songs were added | lib/shared/widgets/unsaved_change_notice.dart:36 |
| `sharedWhereMovedSongsWent` | where your moved songs went | lib/shared/widgets/unsaved_change_notice.dart:37 |
| `sharedCouldnSaveCheckDeviceFreeStorage` | Couldn't save {unsaved}. Check that your device has free storage, then try again. | lib/shared/widgets/unsaved_change_notice.dart:39 |
