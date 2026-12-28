import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:intl/intl.dart' as intl;

import 'app_localizations_en.dart';
import 'app_localizations_fr.dart';
import 'app_localizations_pt.dart';

// ignore_for_file: type=lint

/// Callers can lookup localized strings with an instance of AppLocalizations
/// returned by `AppLocalizations.of(context)`.
///
/// Applications need to include `AppLocalizations.delegate()` in their app's
/// `localizationDelegates` list, and the locales they support in the app's
/// `supportedLocales` list. For example:
///
/// ```dart
/// import 'l10n/app_localizations.dart';
///
/// return MaterialApp(
///   localizationsDelegates: AppLocalizations.localizationsDelegates,
///   supportedLocales: AppLocalizations.supportedLocales,
///   home: MyApplicationHome(),
/// );
/// ```
///
/// ## Update pubspec.yaml
///
/// Please make sure to update your pubspec.yaml to include the following
/// packages:
///
/// ```yaml
/// dependencies:
///   # Internationalization support.
///   flutter_localizations:
///     sdk: flutter
///   intl: any # Use the pinned version from flutter_localizations
///
///   # Rest of dependencies
/// ```
///
/// ## iOS Applications
///
/// iOS applications define key application metadata, including supported
/// locales, in an Info.plist file that is built into the application bundle.
/// To configure the locales supported by your app, you’ll need to edit this
/// file.
///
/// First, open your project’s ios/Runner.xcworkspace Xcode workspace file.
/// Then, in the Project Navigator, open the Info.plist file under the Runner
/// project’s Runner folder.
///
/// Next, select the Information Property List item, select Add Item from the
/// Editor menu, then select Localizations from the pop-up menu.
///
/// Select and expand the newly-created Localizations item then, for each
/// locale your application supports, add a new item and select the locale
/// you wish to add from the pop-up menu in the Value field. This list should
/// be consistent with the languages listed in the AppLocalizations.supportedLocales
/// property.
abstract class AppLocalizations {
  AppLocalizations(String locale)
      : localeName = intl.Intl.canonicalizedLocale(locale.toString());

  final String localeName;

  static AppLocalizations? of(BuildContext context) {
    return Localizations.of<AppLocalizations>(context, AppLocalizations);
  }

  static const LocalizationsDelegate<AppLocalizations> delegate =
      _AppLocalizationsDelegate();

  /// A list of this localizations delegate along with the default localizations
  /// delegates.
  ///
  /// Returns a list of localizations delegates containing this delegate along with
  /// GlobalMaterialLocalizations.delegate, GlobalCupertinoLocalizations.delegate,
  /// and GlobalWidgetsLocalizations.delegate.
  ///
  /// Additional delegates can be added by appending to this list in
  /// MaterialApp. This list does not have to be used at all if a custom list
  /// of delegates is preferred or required.
  static const List<LocalizationsDelegate<dynamic>> localizationsDelegates =
      <LocalizationsDelegate<dynamic>>[
    delegate,
    GlobalMaterialLocalizations.delegate,
    GlobalCupertinoLocalizations.delegate,
    GlobalWidgetsLocalizations.delegate,
  ];

  /// A list of this localizations delegate's supported locales.
  static const List<Locale> supportedLocales = <Locale>[
    Locale('en'),
    Locale('fr'),
    Locale('pt'),
    Locale('pt', 'BR')
  ];

  /// No description provided for @navigationLibrary.
  ///
  /// In en, this message translates to:
  /// **'Library'**
  String get navigationLibrary;

  /// No description provided for @navigationFolders.
  ///
  /// In en, this message translates to:
  /// **'Folders'**
  String get navigationFolders;

  /// No description provided for @downloadsDownloadAll.
  ///
  /// In en, this message translates to:
  /// **'Download all'**
  String get downloadsDownloadAll;

  /// No description provided for @downloadsStatusQueued.
  ///
  /// In en, this message translates to:
  /// **'Queued'**
  String get downloadsStatusQueued;

  /// No description provided for @downloadsStatusFailed.
  ///
  /// In en, this message translates to:
  /// **'Download failed'**
  String get downloadsStatusFailed;

  /// No description provided for @downloadsUnpin.
  ///
  /// In en, this message translates to:
  /// **'Unpin'**
  String get downloadsUnpin;

  /// No description provided for @downloadsKeepOffline.
  ///
  /// In en, this message translates to:
  /// **'Keep offline'**
  String get downloadsKeepOffline;

  /// No description provided for @downloadsDownload.
  ///
  /// In en, this message translates to:
  /// **'Download'**
  String get downloadsDownload;

  /// No description provided for @downloadsStarted.
  ///
  /// In en, this message translates to:
  /// **'Downloading “{label}”.'**
  String downloadsStarted(String label);

  /// No description provided for @downloadsView.
  ///
  /// In en, this message translates to:
  /// **'View'**
  String get downloadsView;

  /// No description provided for @downloadsStop.
  ///
  /// In en, this message translates to:
  /// **'Stop'**
  String get downloadsStop;

  /// No description provided for @downloadsLoading.
  ///
  /// In en, this message translates to:
  /// **'Loading downloads'**
  String get downloadsLoading;

  /// No description provided for @downloadsLoadFailed.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t load downloads'**
  String get downloadsLoadFailed;

  /// No description provided for @downloadsLoadFailedHint.
  ///
  /// In en, this message translates to:
  /// **'Something went wrong reading your downloads. Try again later.'**
  String get downloadsLoadFailedHint;

  /// No description provided for @downloadsNone.
  ///
  /// In en, this message translates to:
  /// **'Nothing downloaded'**
  String get downloadsNone;

  /// No description provided for @downloadsNoneHint.
  ///
  /// In en, this message translates to:
  /// **'Downloads you start will appear here.'**
  String get downloadsNoneHint;

  /// No description provided for @downloadsInProgress.
  ///
  /// In en, this message translates to:
  /// **'In progress'**
  String get downloadsInProgress;

  /// No description provided for @downloadsDownloaded.
  ///
  /// In en, this message translates to:
  /// **'Downloaded'**
  String get downloadsDownloaded;

  /// No description provided for @downloadsRetry.
  ///
  /// In en, this message translates to:
  /// **'Retry download'**
  String get downloadsRetry;

  /// No description provided for @downloadsCancel.
  ///
  /// In en, this message translates to:
  /// **'Cancel download'**
  String get downloadsCancel;

  /// No description provided for @downloadsRemove.
  ///
  /// In en, this message translates to:
  /// **'Remove download'**
  String get downloadsRemove;

  /// No description provided for @downloadsWifiOnly.
  ///
  /// In en, this message translates to:
  /// **'Downloads are limited to Wi-Fi. Turn on \"Allow mobile data\" in Settings to download over mobile data.'**
  String get downloadsWifiOnly;

  /// No description provided for @downloadsOfflineQueued.
  ///
  /// In en, this message translates to:
  /// **'You\'re offline. This download will start automatically when you\'re back online.'**
  String get downloadsOfflineQueued;

  /// No description provided for @downloadsOfflineQueuedMany.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{You\'re offline. It will start automatically when you\'re back online.} other{You\'re offline. They will start automatically when you\'re back online.}}'**
  String downloadsOfflineQueuedMany(int count);

  /// No description provided for @downloadsCacheFull.
  ///
  /// In en, this message translates to:
  /// **'Not enough cache space. Free up space or raise the cache limit in Settings, then try again.'**
  String get downloadsCacheFull;

  /// No description provided for @downloadsRecordNotSaved.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t save the download. Your device may be out of storage space. Free up some space, then try again.'**
  String get downloadsRecordNotSaved;

  /// No description provided for @downloadsNothingToDownload.
  ///
  /// In en, this message translates to:
  /// **'Nothing to download.'**
  String get downloadsNothingToDownload;

  /// No description provided for @downloadsAllAlreadyOffline.
  ///
  /// In en, this message translates to:
  /// **'Every song in “{label}” is already available offline.'**
  String downloadsAllAlreadyOffline(String label);

  /// No description provided for @downloadsQueued.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 song from “{label}” is queued.} other{{count} songs from “{label}” are queued.}}'**
  String downloadsQueued(int count, String label);

  /// No description provided for @downloadsNotEnoughSpace.
  ///
  /// In en, this message translates to:
  /// **'{progress} There is not enough cache space for the rest. Free up space or raise the cache limit in Settings.{note}'**
  String downloadsNotEnoughSpace(String progress, String note);

  /// No description provided for @downloadsStopped.
  ///
  /// In en, this message translates to:
  /// **'Stopped. {progress}{note}'**
  String downloadsStopped(String progress, String note);

  /// No description provided for @downloadsAllAvailable.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{“{label}” is available offline.} other{All {count} songs from “{label}” are available offline.}}'**
  String downloadsAllAvailable(int count, String label);

  /// No description provided for @downloadsProgressSentence.
  ///
  /// In en, this message translates to:
  /// **'Downloaded {done} of {total} songs from “{label}”.'**
  String downloadsProgressSentence(int done, int total, String label);

  /// No description provided for @downloadsQueuedForLater.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{ 1 is queued for later.} other{ {count} are queued for later.}}'**
  String downloadsQueuedForLater(int count);

  /// No description provided for @downloadsFailedRetry.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{ 1 failed. Retry it from Downloads.} other{ {count} failed. Retry them from Downloads.}}'**
  String downloadsFailedRetry(int count);

  /// No description provided for @downloadsTooLarge.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{ 1 was too large for the cache limit.} other{ {count} were too large for the cache limit.}}'**
  String downloadsTooLarge(int count);

  /// No description provided for @downloadsEvicted.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{ 1 earlier download was removed to stay under the cache limit.} other{ {count} earlier downloads were removed to stay under the cache limit.}}'**
  String downloadsEvicted(int count);

  /// No description provided for @downloadsStartFailed.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t start that download. Try again in a moment.'**
  String get downloadsStartFailed;

  /// No description provided for @downloadsBusy.
  ///
  /// In en, this message translates to:
  /// **'Another download is still running. Wait for it to finish, or stop it on the Downloads screen.'**
  String get downloadsBusy;

  /// No description provided for @downloadsConfirmOne.
  ///
  /// In en, this message translates to:
  /// **'Make 1 song from “{label}” available offline?'**
  String downloadsConfirmOne(String label);

  /// No description provided for @downloadsConfirmMany.
  ///
  /// In en, this message translates to:
  /// **'Make all {count} songs from “{label}” available offline?'**
  String downloadsConfirmMany(int count, String label);

  /// No description provided for @downloadsConfirmPolicy.
  ///
  /// In en, this message translates to:
  /// **' Anything not already downloaded is fetched over Wi-Fi (or mobile data if you have allowed it) and counts towards your cache limit.'**
  String get downloadsConfirmPolicy;

  /// No description provided for @downloadsConfirmLarge.
  ///
  /// In en, this message translates to:
  /// **' That is a lot of songs, so it may take a while and use a lot of storage.'**
  String get downloadsConfirmLarge;

  /// No description provided for @downloadsProgressBatch.
  ///
  /// In en, this message translates to:
  /// **'Downloading “{label}”: {done} of {total}'**
  String downloadsProgressBatch(String label, int done, int total);

  /// No description provided for @downloadsCacheUsed.
  ///
  /// In en, this message translates to:
  /// **'{used} of {max} cache used'**
  String downloadsCacheUsed(String used, String max);

  /// No description provided for @downloadsLine.
  ///
  /// In en, this message translates to:
  /// **'Downloading… {percent}%  •  {received} of {total}'**
  String downloadsLine(int percent, String received, String total);

  /// No description provided for @downloadsLineBytes.
  ///
  /// In en, this message translates to:
  /// **'Downloading… {received}'**
  String downloadsLineBytes(String received);

  /// No description provided for @downloadsLinePlain.
  ///
  /// In en, this message translates to:
  /// **'Downloading…'**
  String get downloadsLinePlain;

  /// No description provided for @navigationPlaylists.
  ///
  /// In en, this message translates to:
  /// **'Playlists'**
  String get navigationPlaylists;

  /// No description provided for @navigationDownloads.
  ///
  /// In en, this message translates to:
  /// **'Downloads'**
  String get navigationDownloads;

  /// No description provided for @navigationSettings.
  ///
  /// In en, this message translates to:
  /// **'Settings'**
  String get navigationSettings;

  /// App bar title of the Settings hub.
  ///
  /// In en, this message translates to:
  /// **'Settings'**
  String get settingsTitle;

  /// Placeholder in the empty detail pane on wide layouts.
  ///
  /// In en, this message translates to:
  /// **'Pick a category to see its settings.'**
  String get settingsPickCategory;

  /// Settings group heading, shown upper-cased.
  ///
  /// In en, this message translates to:
  /// **'Music & library'**
  String get settingsSectionMusicLibrary;

  /// Settings group heading, shown upper-cased.
  ///
  /// In en, this message translates to:
  /// **'Storage & offline'**
  String get settingsSectionStorageOffline;

  /// Settings group heading, shown upper-cased.
  ///
  /// In en, this message translates to:
  /// **'Personalization'**
  String get settingsSectionPersonalization;

  /// Settings group heading, shown upper-cased.
  ///
  /// In en, this message translates to:
  /// **'About & help'**
  String get settingsSectionAboutHelp;

  /// No description provided for @settingsConnectionsTitle.
  ///
  /// In en, this message translates to:
  /// **'Connections'**
  String get settingsConnectionsTitle;

  /// Product names stay as they are.
  ///
  /// In en, this message translates to:
  /// **'Jellyfin, Plex, Navidrome/Subsonic, local files, Audiobookshelf'**
  String get settingsConnectionsSubtitle;

  /// No description provided for @settingsPlaybackTitle.
  ///
  /// In en, this message translates to:
  /// **'Music & playback'**
  String get settingsPlaybackTitle;

  /// No description provided for @settingsPlaybackSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Default source and playback behaviour'**
  String get settingsPlaybackSubtitle;

  /// No description provided for @settingsStorageTitle.
  ///
  /// In en, this message translates to:
  /// **'Downloads & storage'**
  String get settingsStorageTitle;

  /// Phones and tablets.
  ///
  /// In en, this message translates to:
  /// **'Offline downloads, cache and mobile data'**
  String get settingsStorageSubtitleMobile;

  /// Desktop, where there is no mobile data, only connections the system marks as metered.
  ///
  /// In en, this message translates to:
  /// **'Offline downloads, cache and metered connections'**
  String get settingsStorageSubtitleDesktop;

  /// No description provided for @settingsLanguageTitle.
  ///
  /// In en, this message translates to:
  /// **'Language'**
  String get settingsLanguageTitle;

  /// No description provided for @settingsLanguageSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Choose the app language'**
  String get settingsLanguageSubtitle;

  /// No description provided for @settingsAppearanceTitle.
  ///
  /// In en, this message translates to:
  /// **'Appearance'**
  String get settingsAppearanceTitle;

  /// No description provided for @settingsAppearanceSubtitle.
  ///
  /// In en, this message translates to:
  /// **'App icon and in-app branding'**
  String get settingsAppearanceSubtitle;

  /// No description provided for @settingsDiagnosticsTitle.
  ///
  /// In en, this message translates to:
  /// **'Diagnostics & support'**
  String get settingsDiagnosticsTitle;

  /// No description provided for @settingsDiagnosticsSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Report a bug, copy diagnostics'**
  String get settingsDiagnosticsSubtitle;

  /// No description provided for @settingsAboutTitle.
  ///
  /// In en, this message translates to:
  /// **'About'**
  String get settingsAboutTitle;

  /// No description provided for @onboardingWelcomeBack.
  ///
  /// In en, this message translates to:
  /// **'Welcome back to Linthra'**
  String get onboardingWelcomeBack;

  /// No description provided for @onboardingWelcome.
  ///
  /// In en, this message translates to:
  /// **'Welcome to Linthra'**
  String get onboardingWelcome;

  /// No description provided for @onboardingTagline.
  ///
  /// In en, this message translates to:
  /// **'Your music. Your servers. Your choice.'**
  String get onboardingTagline;

  /// No description provided for @onboardingIntro.
  ///
  /// In en, this message translates to:
  /// **'Linthra brings local music, Jellyfin, Navidrome / Subsonic and Plex into one private, open-source library.'**
  String get onboardingIntro;

  /// No description provided for @onboardingExploreSources.
  ///
  /// In en, this message translates to:
  /// **'Explore music sources'**
  String get onboardingExploreSources;

  /// No description provided for @onboardingGetStarted.
  ///
  /// In en, this message translates to:
  /// **'Get started'**
  String get onboardingGetStarted;

  /// No description provided for @onboardingDone.
  ///
  /// In en, this message translates to:
  /// **'Done'**
  String get onboardingDone;

  /// No description provided for @onboardingSkip.
  ///
  /// In en, this message translates to:
  /// **'Skip for now'**
  String get onboardingSkip;

  /// No description provided for @onboardingLocalTitle.
  ///
  /// In en, this message translates to:
  /// **'Local music'**
  String get onboardingLocalTitle;

  /// No description provided for @onboardingLocalSubtitle.
  ///
  /// In en, this message translates to:
  /// **'A folder on this phone or an SD card'**
  String get onboardingLocalSubtitle;

  /// No description provided for @onboardingJellyfinSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Stream your personal Jellyfin music library'**
  String get onboardingJellyfinSubtitle;

  /// No description provided for @onboardingSubsonicSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Connect to a Subsonic-compatible server'**
  String get onboardingSubsonicSubtitle;

  /// No description provided for @onboardingPlexSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Use music from your Plex server'**
  String get onboardingPlexSubtitle;

  /// No description provided for @onboardingBack.
  ///
  /// In en, this message translates to:
  /// **'Back'**
  String get onboardingBack;

  /// No description provided for @onboardingWhere.
  ///
  /// In en, this message translates to:
  /// **'Where is your music?'**
  String get onboardingWhere;

  /// No description provided for @onboardingPickSource.
  ///
  /// In en, this message translates to:
  /// **'Pick one source to start. You can add the others later from Settings → Connections.'**
  String get onboardingPickSource;

  /// No description provided for @onboardingBackToLinthra.
  ///
  /// In en, this message translates to:
  /// **'Back to Linthra'**
  String get onboardingBackToLinthra;

  /// No description provided for @onboardingCardSettingUp.
  ///
  /// In en, this message translates to:
  /// **'{title}. {subtitle}. Setting up'**
  String onboardingCardSettingUp(String title, String subtitle);

  /// No description provided for @settingsAboutSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Version, help, and project links'**
  String get settingsAboutSubtitle;

  /// No description provided for @settingsSupportTitle.
  ///
  /// In en, this message translates to:
  /// **'Support Linthra'**
  String get settingsSupportTitle;

  /// No description provided for @settingsSupportSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Help keep Linthra free and open source'**
  String get settingsSupportSubtitle;

  /// No description provided for @settingsSupportCardBody.
  ///
  /// In en, this message translates to:
  /// **'Help keep Linthra free and open source. Support is always optional.'**
  String get settingsSupportCardBody;

  /// No description provided for @libraryLoadingArtist.
  ///
  /// In en, this message translates to:
  /// **'Loading artist'**
  String get libraryLoadingArtist;

  /// No description provided for @libraryArtistNotFound.
  ///
  /// In en, this message translates to:
  /// **'Artist not found'**
  String get libraryArtistNotFound;

  /// No description provided for @libraryArtistRemoved.
  ///
  /// In en, this message translates to:
  /// **'They may have been removed from your library.'**
  String get libraryArtistRemoved;

  /// No description provided for @libraryAddAllToPlaylist.
  ///
  /// In en, this message translates to:
  /// **'Add all songs to playlist'**
  String get libraryAddAllToPlaylist;

  /// No description provided for @libraryAlbums.
  ///
  /// In en, this message translates to:
  /// **'Albums'**
  String get libraryAlbums;

  /// No description provided for @librarySongs.
  ///
  /// In en, this message translates to:
  /// **'Songs'**
  String get librarySongs;

  /// No description provided for @libraryCancelSelection.
  ///
  /// In en, this message translates to:
  /// **'Cancel selection'**
  String get libraryCancelSelection;

  /// No description provided for @libraryPlayAll.
  ///
  /// In en, this message translates to:
  /// **'Play all'**
  String get libraryPlayAll;

  /// No description provided for @settingsSectionMusic.
  ///
  /// In en, this message translates to:
  /// **'Music'**
  String get settingsSectionMusic;

  /// No description provided for @settingsSectionAudiobooks.
  ///
  /// In en, this message translates to:
  /// **'Audiobooks'**
  String get settingsSectionAudiobooks;

  /// No description provided for @settingsDiagnosticsSupportTitle.
  ///
  /// In en, this message translates to:
  /// **'Diagnostics & support'**
  String get settingsDiagnosticsSupportTitle;

  /// No description provided for @settingsMusicPlaybackTitle.
  ///
  /// In en, this message translates to:
  /// **'Music & playback'**
  String get settingsMusicPlaybackTitle;

  /// No description provided for @settingsDownloadsStorageTitle.
  ///
  /// In en, this message translates to:
  /// **'Downloads & storage'**
  String get settingsDownloadsStorageTitle;

  /// No description provided for @settingsManageDownloads.
  ///
  /// In en, this message translates to:
  /// **'Manage downloads'**
  String get settingsManageDownloads;

  /// No description provided for @settingsManageDownloadsHint.
  ///
  /// In en, this message translates to:
  /// **'See and remove the tracks you kept for offline play.'**
  String get settingsManageDownloadsHint;

  /// No description provided for @settingsWelcomeTour.
  ///
  /// In en, this message translates to:
  /// **'Welcome tour'**
  String get settingsWelcomeTour;

  /// No description provided for @settingsWelcomeTourHint.
  ///
  /// In en, this message translates to:
  /// **'Replay the Linthra introduction'**
  String get settingsWelcomeTourHint;

  /// No description provided for @settingsShareFailed.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t open the share sheet.'**
  String get settingsShareFailed;

  /// No description provided for @settingsLinkFailed.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t open the link.'**
  String get settingsLinkFailed;

  /// No description provided for @settingsVersion.
  ///
  /// In en, this message translates to:
  /// **'Version'**
  String get settingsVersion;

  /// No description provided for @settingsReleaseChannel.
  ///
  /// In en, this message translates to:
  /// **'Release channel'**
  String get settingsReleaseChannel;

  /// No description provided for @settingsJoinCommunity.
  ///
  /// In en, this message translates to:
  /// **'Join the community'**
  String get settingsJoinCommunity;

  /// No description provided for @settingsShareLinthra.
  ///
  /// In en, this message translates to:
  /// **'Share Linthra'**
  String get settingsShareLinthra;

  /// No description provided for @settingsGitHub.
  ///
  /// In en, this message translates to:
  /// **'GitHub'**
  String get settingsGitHub;

  /// No description provided for @settingsSourceCode.
  ///
  /// In en, this message translates to:
  /// **'Source code'**
  String get settingsSourceCode;

  /// No description provided for @settingsReleases.
  ///
  /// In en, this message translates to:
  /// **'Releases'**
  String get settingsReleases;

  /// No description provided for @settingsLicense.
  ///
  /// In en, this message translates to:
  /// **'License (AGPL-3.0-or-later)'**
  String get settingsLicense;

  /// No description provided for @settingsSupportDescription.
  ///
  /// In en, this message translates to:
  /// **'Open-source music player for local and self-hosted libraries.'**
  String get settingsSupportDescription;

  /// No description provided for @settingsSupportSectionTitle.
  ///
  /// In en, this message translates to:
  /// **'Support'**
  String get settingsSupportSectionTitle;

  /// No description provided for @settingsReportBug.
  ///
  /// In en, this message translates to:
  /// **'Report a bug'**
  String get settingsReportBug;

  /// No description provided for @settingsReportBugHint.
  ///
  /// In en, this message translates to:
  /// **'Email us a prefilled report'**
  String get settingsReportBugHint;

  /// No description provided for @settingsCopyAppInfo.
  ///
  /// In en, this message translates to:
  /// **'Copy app info'**
  String get settingsCopyAppInfo;

  /// No description provided for @settingsCopyAppInfoHint.
  ///
  /// In en, this message translates to:
  /// **'Version & device details for a bug report'**
  String get settingsCopyAppInfoHint;

  /// No description provided for @settingsEmailSupport.
  ///
  /// In en, this message translates to:
  /// **'Email support'**
  String get settingsEmailSupport;

  /// No description provided for @settingsPrivacyPolicy.
  ///
  /// In en, this message translates to:
  /// **'Privacy policy'**
  String get settingsPrivacyPolicy;

  /// No description provided for @settingsAppInfoCopied.
  ///
  /// In en, this message translates to:
  /// **'App info copied to the clipboard.'**
  String get settingsAppInfoCopied;

  /// No description provided for @settingsWhatsNew.
  ///
  /// In en, this message translates to:
  /// **'What\'s new'**
  String get settingsWhatsNew;

  /// No description provided for @settingsAudio.
  ///
  /// In en, this message translates to:
  /// **'Audio'**
  String get settingsAudio;

  /// No description provided for @settingsAudioOutput.
  ///
  /// In en, this message translates to:
  /// **'Audio output'**
  String get settingsAudioOutput;

  /// No description provided for @settingsAudioRefresh.
  ///
  /// In en, this message translates to:
  /// **'Refresh outputs'**
  String get settingsAudioRefresh;

  /// No description provided for @settingsAudioIntro.
  ///
  /// In en, this message translates to:
  /// **'Choose which speakers, headset or DAC Linthra plays through. \"System default\" follows whatever your desktop is using.'**
  String get settingsAudioIntro;

  /// No description provided for @settingsAudioGone.
  ///
  /// In en, this message translates to:
  /// **'The audio output went away and Linthra could not fall back to the system default, so playback may be silent. Try again once your device is back.'**
  String get settingsAudioGone;

  /// No description provided for @settingsTryAgain.
  ///
  /// In en, this message translates to:
  /// **'Try again'**
  String get settingsTryAgain;

  /// No description provided for @settingsAudioSavedMissing.
  ///
  /// In en, this message translates to:
  /// **'Your saved output is not available right now, so playback is using the system default. It will be used again as soon as it is back.'**
  String get settingsAudioSavedMissing;

  /// No description provided for @settingsAudioFailed.
  ///
  /// In en, this message translates to:
  /// **'That output could not be used, so playback stayed on {name}. Refresh the list and try again.'**
  String settingsAudioFailed(String name);

  /// No description provided for @settingsAudioHandle.
  ///
  /// In en, this message translates to:
  /// **'This output is named by a handle that can change when you plug something in, so it is used for this session only.'**
  String get settingsAudioHandle;

  /// No description provided for @settingsAudioNone.
  ///
  /// In en, this message translates to:
  /// **'No outputs were reported by the audio backend. Playback uses the system default.'**
  String get settingsAudioNone;

  /// No description provided for @settingsAudioLooking.
  ///
  /// In en, this message translates to:
  /// **'Looking for audio outputs…'**
  String get settingsAudioLooking;

  /// No description provided for @settingsAudioDevice.
  ///
  /// In en, this message translates to:
  /// **'Output device'**
  String get settingsAudioDevice;

  /// No description provided for @settingsNormalizeIntro.
  ///
  /// In en, this message translates to:
  /// **'Normalize volume evens out loudness between tracks using ReplayGain tags when a track has them. It only turns loud tracks down (never up) and never changes the files themselves.'**
  String get settingsNormalizeIntro;

  /// No description provided for @settingsNormalize.
  ///
  /// In en, this message translates to:
  /// **'Normalize volume'**
  String get settingsNormalize;

  /// No description provided for @settingsNormalizeHint.
  ///
  /// In en, this message translates to:
  /// **'Play tracks at a more even loudness using their ReplayGain tags. Off by default.'**
  String get settingsNormalizeHint;

  /// No description provided for @settingsShowQuality.
  ///
  /// In en, this message translates to:
  /// **'Show audio quality'**
  String get settingsShowQuality;

  /// No description provided for @settingsShowQualityHint.
  ///
  /// In en, this message translates to:
  /// **'Show the format, sample rate and bitrate of what is playing on Now Playing, as the audio engine reports them. Anything it does not report stays hidden.'**
  String get settingsShowQualityHint;

  /// No description provided for @settingsPrecache.
  ///
  /// In en, this message translates to:
  /// **'Smart pre-cache'**
  String get settingsPrecache;

  /// No description provided for @settingsPrecacheIntro.
  ///
  /// In en, this message translates to:
  /// **'Linthra quietly caches the next few tracks in your queue so they play instantly - even offline. Pre-cached tracks are automatic and may be removed automatically to stay under your cache limit.'**
  String get settingsPrecacheIntro;

  /// No description provided for @settingsPrecacheOff.
  ///
  /// In en, this message translates to:
  /// **'This is Linthra\'s automatic song cache. Turn it off to stop Linthra fetching song data on its own - streaming still works, and any song you explicitly download stays available offline.'**
  String get settingsPrecacheOff;

  /// No description provided for @settingsPrecacheKeep.
  ///
  /// In en, this message translates to:
  /// **'To keep a song for good, use \"Keep offline\" on a download - pinned tracks are protected and never removed automatically.'**
  String get settingsPrecacheKeep;

  /// No description provided for @settingsPrecacheToggle.
  ///
  /// In en, this message translates to:
  /// **'Pre-cache upcoming tracks'**
  String get settingsPrecacheToggle;

  /// No description provided for @settingsPrecacheToggleHint.
  ///
  /// In en, this message translates to:
  /// **'Follows your mobile-data setting and cache limit'**
  String get settingsPrecacheToggleHint;

  /// No description provided for @settingsChange.
  ///
  /// In en, this message translates to:
  /// **'Change'**
  String get settingsChange;

  /// No description provided for @settingsSave.
  ///
  /// In en, this message translates to:
  /// **'Save'**
  String get settingsSave;

  /// No description provided for @settingsCacheTitle.
  ///
  /// In en, this message translates to:
  /// **'Offline downloads & cache'**
  String get settingsCacheTitle;

  /// No description provided for @settingsCacheIntro.
  ///
  /// In en, this message translates to:
  /// **'Offline downloads are songs you download to play offline. Cache is storage Linthra manages automatically to make playback faster and available offline. Both share this space and stay under your limit; when it fills, cached then least-recently-played tracks go first - your offline downloads and the track playing now are kept. (Local music lives on the device and is not stored here.)'**
  String get settingsCacheIntro;

  /// No description provided for @settingsCacheChangeLimit.
  ///
  /// In en, this message translates to:
  /// **'Change limit'**
  String get settingsCacheChangeLimit;

  /// No description provided for @settingsCacheFreeUp.
  ///
  /// In en, this message translates to:
  /// **'Free up storage'**
  String get settingsCacheFreeUp;

  /// No description provided for @settingsCacheMax.
  ///
  /// In en, this message translates to:
  /// **'Maximum cache size'**
  String get settingsCacheMax;

  /// No description provided for @settingsCacheClear.
  ///
  /// In en, this message translates to:
  /// **'Clear cache'**
  String get settingsCacheClear;

  /// No description provided for @settingsCacheClearHint.
  ///
  /// In en, this message translates to:
  /// **'Free cached tracks and downloads, except songs set to \"Keep offline\".'**
  String get settingsCacheClearHint;

  /// No description provided for @settingsCacheClearAll.
  ///
  /// In en, this message translates to:
  /// **'Clear offline downloads'**
  String get settingsCacheClearAll;

  /// No description provided for @settingsCacheClearAllHint.
  ///
  /// In en, this message translates to:
  /// **'Remove every downloaded and cached track.'**
  String get settingsCacheClearAllHint;

  /// No description provided for @settingsDesktopWindow.
  ///
  /// In en, this message translates to:
  /// **'Desktop window'**
  String get settingsDesktopWindow;

  /// No description provided for @settingsDesktopWindowIntro.
  ///
  /// In en, this message translates to:
  /// **'Choose what closing the window does. Keeping playback running hides the window and leaves your desktop media controls working, but only while something is playing: with nothing to play, closing the window still quits.'**
  String get settingsDesktopWindowIntro;

  /// No description provided for @settingsDesktopWindowBlocked.
  ///
  /// In en, this message translates to:
  /// **'Your desktop isn\'t letting Linthra run with its window closed, so closing the window quits instead. Allow Linthra to run in the background in your system settings, then check again.'**
  String get settingsDesktopWindowBlocked;

  /// No description provided for @settingsCheckAgain.
  ///
  /// In en, this message translates to:
  /// **'Check again'**
  String get settingsCheckAgain;

  /// No description provided for @settingsQuitNow.
  ///
  /// In en, this message translates to:
  /// **'Quit Linthra now'**
  String get settingsQuitNow;

  /// No description provided for @settingsQuitNowHint.
  ///
  /// In en, this message translates to:
  /// **'Stops playback and closes the app, background playback included.'**
  String get settingsQuitNowHint;

  /// No description provided for @settingsLocalNetwork.
  ///
  /// In en, this message translates to:
  /// **'Local network access'**
  String get settingsLocalNetwork;

  /// No description provided for @settingsLocalNetworkOff.
  ///
  /// In en, this message translates to:
  /// **'One of your servers is on your local network, and Android has local network access turned off for Linthra. Turn it on under Permissions > Nearby devices to reach that server again. Music on this device keeps playing either way.'**
  String get settingsLocalNetworkOff;

  /// No description provided for @settingsLocalNetworkAsk.
  ///
  /// In en, this message translates to:
  /// **'One of your servers is on your local network. Android needs your OK before Linthra can reach it. Linthra only uses this to talk to the servers you set up and the cast devices you choose. Music on this device keeps playing either way.'**
  String get settingsLocalNetworkAsk;

  /// No description provided for @settingsOpenAndroidSettings.
  ///
  /// In en, this message translates to:
  /// **'Open Android settings'**
  String get settingsOpenAndroidSettings;

  /// No description provided for @settingsAllow.
  ///
  /// In en, this message translates to:
  /// **'Allow'**
  String get settingsAllow;

  /// No description provided for @settingsKeyboardShortcuts.
  ///
  /// In en, this message translates to:
  /// **'Keyboard shortcuts'**
  String get settingsKeyboardShortcuts;

  /// No description provided for @settingsClose.
  ///
  /// In en, this message translates to:
  /// **'Close'**
  String get settingsClose;

  /// No description provided for @settingsMediaKeysNote.
  ///
  /// In en, this message translates to:
  /// **'Media keys are handled by your desktop, so they are not listed here.'**
  String get settingsMediaKeysNote;

  /// No description provided for @appearanceTitle.
  ///
  /// In en, this message translates to:
  /// **'App icon & branding'**
  String get appearanceTitle;

  /// No description provided for @appearanceIconUpdated.
  ///
  /// In en, this message translates to:
  /// **'Launcher icon updated. Some launchers take a few seconds - or a refresh - to show the new icon.'**
  String get appearanceIconUpdated;

  /// No description provided for @appearanceIdea.
  ///
  /// In en, this message translates to:
  /// **'Have an idea for another color theme? I\'m open to suggestions.'**
  String get appearanceIdea;

  /// No description provided for @appearanceMakeYours.
  ///
  /// In en, this message translates to:
  /// **'Make Linthra yours'**
  String get appearanceMakeYours;

  /// No description provided for @appearanceIntroCustom.
  ///
  /// In en, this message translates to:
  /// **'Choose how the Linthra mark looks across the app and, on Android, on your home screen. Classic, Neon, Gold, and Black & White are free for everyone. The optional custom palette below changes colors only - never how Linthra plays, syncs, or stores your music.'**
  String get appearanceIntroCustom;

  /// No description provided for @appearanceIntro.
  ///
  /// In en, this message translates to:
  /// **'Choose how the Linthra mark looks across the app and, on Android, on your home screen. Classic, Neon, Gold, and Black & White are free for everyone.'**
  String get appearanceIntro;

  /// No description provided for @appearanceCardTitle.
  ///
  /// In en, this message translates to:
  /// **'Appearance'**
  String get appearanceCardTitle;

  /// No description provided for @appearanceFollowsSystem.
  ///
  /// In en, this message translates to:
  /// **'Linthra follows your device’s light/dark setting.'**
  String get appearanceFollowsSystem;

  /// No description provided for @appearanceAlwaysTheme.
  ///
  /// In en, this message translates to:
  /// **'Linthra always uses the {mode} theme, whatever your device is set to.'**
  String appearanceAlwaysTheme(String mode);

  /// No description provided for @supportTitle.
  ///
  /// In en, this message translates to:
  /// **'Support Linthra'**
  String get supportTitle;

  /// No description provided for @supportFree.
  ///
  /// In en, this message translates to:
  /// **'Linthra is free and open source'**
  String get supportFree;

  /// No description provided for @supportOptional.
  ///
  /// In en, this message translates to:
  /// **'Supporting Linthra is completely optional and never required. Every core music feature is free, with no ads and no tracking - support simply helps the project keep going.'**
  String get supportOptional;

  /// No description provided for @supportNoAds.
  ///
  /// In en, this message translates to:
  /// **'No ads. No tracking. No locked core features.'**
  String get supportNoAds;

  /// No description provided for @supportSponsorUnlocks.
  ///
  /// In en, this message translates to:
  /// **'An active monthly GitHub sponsorship unlocks the custom color palette. Classic, Neon, Gold, and Black & White icon themes stay free, alongside playback, offline listening, server connections, and Android Auto. Every music feature works without a GitHub account.'**
  String get supportSponsorUnlocks;

  /// No description provided for @supportWhere.
  ///
  /// In en, this message translates to:
  /// **'Where your support goes'**
  String get supportWhere;

  /// No description provided for @supportWhereDev.
  ///
  /// In en, this message translates to:
  /// **'Development and new features'**
  String get supportWhereDev;

  /// No description provided for @supportWhereDevices.
  ///
  /// In en, this message translates to:
  /// **'Testing devices'**
  String get supportWhereDevices;

  /// No description provided for @supportWhereStores.
  ///
  /// In en, this message translates to:
  /// **'App store and distribution costs'**
  String get supportWhereStores;

  /// No description provided for @supportWhereMaintenance.
  ///
  /// In en, this message translates to:
  /// **'Long-term maintenance'**
  String get supportWhereMaintenance;

  /// No description provided for @supportComingSoon.
  ///
  /// In en, this message translates to:
  /// **'Coming soon'**
  String get supportComingSoon;

  /// No description provided for @supportAllFree.
  ///
  /// In en, this message translates to:
  /// **'All core features and built-in icon themes stay free and unlocked. GitHub sponsorship may unlock the custom palette - never change how the app plays, syncs, caches, or connects to your music.'**
  String get supportAllFree;

  /// No description provided for @supportSponsorAccount.
  ///
  /// In en, this message translates to:
  /// **'GitHub Sponsor account'**
  String get supportSponsorAccount;

  /// No description provided for @supportSponsorConnectHint.
  ///
  /// In en, this message translates to:
  /// **'Already a GitHub Sponsor? Connect your account to verify your sponsorship.'**
  String get supportSponsorConnectHint;

  /// No description provided for @supportSponsorVerified.
  ///
  /// In en, this message translates to:
  /// **'Monthly sponsorship verified.'**
  String get supportSponsorVerified;

  /// No description provided for @supportConnectGitHub.
  ///
  /// In en, this message translates to:
  /// **'Connect GitHub'**
  String get supportConnectGitHub;

  /// No description provided for @supportDisconnectGitHub.
  ///
  /// In en, this message translates to:
  /// **'Disconnect GitHub'**
  String get supportDisconnectGitHub;

  /// No description provided for @supportAuthStartFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not start GitHub authorization.'**
  String get supportAuthStartFailed;

  /// No description provided for @supportDialogBody.
  ///
  /// In en, this message translates to:
  /// **'Open GitHub, enter this code, and approve Linthra. The app will then verify your active monthly sponsorship.'**
  String get supportDialogBody;

  /// No description provided for @supportDialogWaiting.
  ///
  /// In en, this message translates to:
  /// **'Waiting for GitHub authorization…'**
  String get supportDialogWaiting;

  /// No description provided for @supportDialogOpen.
  ///
  /// In en, this message translates to:
  /// **'Open GitHub and verify'**
  String get supportDialogOpen;

  /// No description provided for @supportDialogOpenFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not open GitHub. Open github.com/login/device manually.'**
  String get supportDialogOpenFailed;

  /// No description provided for @supportDialogNoSponsorship.
  ///
  /// In en, this message translates to:
  /// **'No active monthly GitHub sponsorship was found for this account.'**
  String get supportDialogNoSponsorship;

  /// No description provided for @libraryShuffleAll.
  ///
  /// In en, this message translates to:
  /// **'Shuffle all'**
  String get libraryShuffleAll;

  /// No description provided for @libraryArtists.
  ///
  /// In en, this message translates to:
  /// **'Artists'**
  String get libraryArtists;

  /// No description provided for @libraryAll.
  ///
  /// In en, this message translates to:
  /// **'All'**
  String get libraryAll;

  /// No description provided for @libraryNoSyncedSongs.
  ///
  /// In en, this message translates to:
  /// **'No songs in the synced catalog'**
  String get libraryNoSyncedSongs;

  /// No description provided for @libraryBrowseFromFolders.
  ///
  /// In en, this message translates to:
  /// **'You can still browse the connected server from Folders.'**
  String get libraryBrowseFromFolders;

  /// No description provided for @libraryNoSyncedAlbums.
  ///
  /// In en, this message translates to:
  /// **'No albums in the synced catalog'**
  String get libraryNoSyncedAlbums;

  /// No description provided for @librarySortingAlbums.
  ///
  /// In en, this message translates to:
  /// **'Sorting your albums'**
  String get librarySortingAlbums;

  /// No description provided for @libraryPickAlbum.
  ///
  /// In en, this message translates to:
  /// **'Pick an album to see its songs here.'**
  String get libraryPickAlbum;

  /// No description provided for @libraryNoSyncedArtists.
  ///
  /// In en, this message translates to:
  /// **'No artists in the synced catalog'**
  String get libraryNoSyncedArtists;

  /// No description provided for @libraryPickArtist.
  ///
  /// In en, this message translates to:
  /// **'Pick an artist to see their albums here.'**
  String get libraryPickArtist;

  /// No description provided for @librarySortingSongs.
  ///
  /// In en, this message translates to:
  /// **'Sorting your songs'**
  String get librarySortingSongs;

  /// No description provided for @libraryRemoveOfflineCopies.
  ///
  /// In en, this message translates to:
  /// **'Remove offline copies'**
  String get libraryRemoveOfflineCopies;

  /// No description provided for @libraryRemoveFromLinthra.
  ///
  /// In en, this message translates to:
  /// **'Remove from Linthra'**
  String get libraryRemoveFromLinthra;

  /// No description provided for @librarySyncingMessage.
  ///
  /// In en, this message translates to:
  /// **'Your songs will appear here as soon as they’re in. You can browse the connected server from Folders meanwhile.'**
  String get librarySyncingMessage;

  /// No description provided for @libraryNoResults.
  ///
  /// In en, this message translates to:
  /// **'No results found.'**
  String get libraryNoResults;

  /// No description provided for @libraryTryDifferentSearch.
  ///
  /// In en, this message translates to:
  /// **'Try a different search.'**
  String get libraryTryDifferentSearch;

  /// No description provided for @libraryScanningMessage.
  ///
  /// In en, this message translates to:
  /// **'This may take a moment. Your songs will appear here as soon as they\'re in.'**
  String get libraryScanningMessage;

  /// No description provided for @libraryFoldersUnavailable.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{Your music folder isn\'t available} other{{count} of your music folders aren\'t available}}'**
  String libraryFoldersUnavailable(int count);

  /// No description provided for @libraryNoMusicFound.
  ///
  /// In en, this message translates to:
  /// **'No music found'**
  String get libraryNoMusicFound;

  /// No description provided for @libraryNoFolderSelected.
  ///
  /// In en, this message translates to:
  /// **'No music folder selected'**
  String get libraryNoFolderSelected;

  /// No description provided for @libraryDeviceNoAudio.
  ///
  /// In en, this message translates to:
  /// **'Android\'s music library reported no audio on this device.'**
  String get libraryDeviceNoAudio;

  /// No description provided for @libraryNothingInFolders.
  ///
  /// In en, this message translates to:
  /// **'Nothing playable turned up in your {count} music folders.'**
  String libraryNothingInFolders(int count);

  /// No description provided for @libraryNothingInFolder.
  ///
  /// In en, this message translates to:
  /// **'Nothing playable turned up in:\n{folder}'**
  String libraryNothingInFolder(String folder);

  /// No description provided for @libraryChooseFolderHint.
  ///
  /// In en, this message translates to:
  /// **'Choose a folder on your device to scan for music.'**
  String get libraryChooseFolderHint;

  /// No description provided for @libraryChooseFolderAgain.
  ///
  /// In en, this message translates to:
  /// **'Choose the folder again so Linthra can read it.'**
  String get libraryChooseFolderAgain;

  /// No description provided for @libraryRescanDevice.
  ///
  /// In en, this message translates to:
  /// **'Rescan this device'**
  String get libraryRescanDevice;

  /// No description provided for @libraryRescanFolders.
  ///
  /// In en, this message translates to:
  /// **'Rescan folders'**
  String get libraryRescanFolders;

  /// No description provided for @libraryRescanFolder.
  ///
  /// In en, this message translates to:
  /// **'Rescan folder'**
  String get libraryRescanFolder;

  /// No description provided for @libraryUseFolderInstead.
  ///
  /// In en, this message translates to:
  /// **'Use a folder instead'**
  String get libraryUseFolderInstead;

  /// No description provided for @libraryAddAFolder.
  ///
  /// In en, this message translates to:
  /// **'Add a folder'**
  String get libraryAddAFolder;

  /// No description provided for @libraryChangeFolder.
  ///
  /// In en, this message translates to:
  /// **'Change folder'**
  String get libraryChangeFolder;

  /// No description provided for @librarySelectFolder.
  ///
  /// In en, this message translates to:
  /// **'Select a folder'**
  String get librarySelectFolder;

  /// No description provided for @libraryLoadFailed.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t load your library'**
  String get libraryLoadFailed;

  /// No description provided for @commonRetry.
  ///
  /// In en, this message translates to:
  /// **'Retry'**
  String get commonRetry;

  /// No description provided for @libraryLoadingAlbum.
  ///
  /// In en, this message translates to:
  /// **'Loading album'**
  String get libraryLoadingAlbum;

  /// No description provided for @libraryAlbumNotFound.
  ///
  /// In en, this message translates to:
  /// **'Album not found'**
  String get libraryAlbumNotFound;

  /// No description provided for @libraryAlbumRemoved.
  ///
  /// In en, this message translates to:
  /// **'It may have been removed from your library.'**
  String get libraryAlbumRemoved;

  /// No description provided for @libraryDownloadAll.
  ///
  /// In en, this message translates to:
  /// **'Download all songs'**
  String get libraryDownloadAll;

  /// No description provided for @libraryMoreAlbumActions.
  ///
  /// In en, this message translates to:
  /// **'More album actions'**
  String get libraryMoreAlbumActions;

  /// No description provided for @libraryMoreArtistActions.
  ///
  /// In en, this message translates to:
  /// **'More artist actions'**
  String get libraryMoreArtistActions;

  /// No description provided for @foldersAddMusicFolder.
  ///
  /// In en, this message translates to:
  /// **'Add music folder'**
  String get foldersAddMusicFolder;

  /// No description provided for @foldersLoading.
  ///
  /// In en, this message translates to:
  /// **'Loading folders'**
  String get foldersLoading;

  /// No description provided for @foldersNone.
  ///
  /// In en, this message translates to:
  /// **'No music folders yet'**
  String get foldersNone;

  /// No description provided for @foldersNoneHint.
  ///
  /// In en, this message translates to:
  /// **'Add a folder from this device, or connect Jellyfin or Navidrome / Subsonic to browse its folder hierarchy.'**
  String get foldersNoneHint;

  /// No description provided for @foldersAddFolder.
  ///
  /// In en, this message translates to:
  /// **'Add folder'**
  String get foldersAddFolder;

  /// No description provided for @foldersOnThisDevice.
  ///
  /// In en, this message translates to:
  /// **'On this device'**
  String get foldersOnThisDevice;

  /// No description provided for @foldersManageHint.
  ///
  /// In en, this message translates to:
  /// **'Rescan, remove or forget these in Settings ▸ Connections ▸ Local music.'**
  String get foldersManageHint;

  /// No description provided for @foldersLoadFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not load folders from {source}.'**
  String foldersLoadFailed(String source);

  /// No description provided for @foldersNoneReported.
  ///
  /// In en, this message translates to:
  /// **'No music folders reported'**
  String get foldersNoneReported;

  /// No description provided for @audiobooksTitle.
  ///
  /// In en, this message translates to:
  /// **'Audiobooks'**
  String get audiobooksTitle;

  /// No description provided for @audiobooksLoading.
  ///
  /// In en, this message translates to:
  /// **'Loading audiobooks'**
  String get audiobooksLoading;

  /// No description provided for @audiobooksNoLibraries.
  ///
  /// In en, this message translates to:
  /// **'No audiobook libraries'**
  String get audiobooksNoLibraries;

  /// No description provided for @audiobooksNoLibrariesHint.
  ///
  /// In en, this message translates to:
  /// **'This account can\'t see a book library on your Audiobookshelf server yet. Add one there, then refresh.'**
  String get audiobooksNoLibrariesHint;

  /// No description provided for @audiobooksNoServer.
  ///
  /// In en, this message translates to:
  /// **'No Audiobookshelf server'**
  String get audiobooksNoServer;

  /// No description provided for @audiobooksNoServerHint.
  ///
  /// In en, this message translates to:
  /// **'Connect your self-hosted Audiobookshelf server to browse your audiobooks here.'**
  String get audiobooksNoServerHint;

  /// No description provided for @audiobooksSetUp.
  ///
  /// In en, this message translates to:
  /// **'Set up the connection'**
  String get audiobooksSetUp;

  /// No description provided for @audiobooksNone.
  ///
  /// In en, this message translates to:
  /// **'No audiobooks yet'**
  String get audiobooksNone;

  /// No description provided for @audiobooksNoneHint.
  ///
  /// In en, this message translates to:
  /// **'This library is empty. Add books on your Audiobookshelf server and scan it, then refresh.'**
  String get audiobooksNoneHint;

  /// No description provided for @audiobooksReadBy.
  ///
  /// In en, this message translates to:
  /// **'Read by {name}'**
  String audiobooksReadBy(String name);

  /// No description provided for @audiobooksPageUnreadable.
  ///
  /// In en, this message translates to:
  /// **'Nothing on this page could be read. There\'s more in this library, though.'**
  String get audiobooksPageUnreadable;

  /// No description provided for @audiobooksLoadNext.
  ///
  /// In en, this message translates to:
  /// **'Load the next page'**
  String get audiobooksLoadNext;

  /// No description provided for @audiobooksLoadMore.
  ///
  /// In en, this message translates to:
  /// **'Load more ({loaded} of {total})'**
  String audiobooksLoadMore(int loaded, int total);

  /// No description provided for @providerPlexPinProtected.
  ///
  /// In en, this message translates to:
  /// **'PIN protected'**
  String get providerPlexPinProtected;

  /// No description provided for @providerJellyfinDiagCopied.
  ///
  /// In en, this message translates to:
  /// **'Jellyfin diagnostics copied (no password or token).'**
  String get providerJellyfinDiagCopied;

  /// No description provided for @providerJellyfinUnreachable.
  ///
  /// In en, this message translates to:
  /// **'Your Jellyfin server can\'t be reached right now, so its tracks are hidden from your library. Nothing was deleted - they come back automatically when the server is reachable again. Downloaded tracks stay playable.'**
  String get providerJellyfinUnreachable;

  /// No description provided for @providerJellyfinRejected.
  ///
  /// In en, this message translates to:
  /// **'Your Jellyfin server rejected this sign-in, so its tracks are hidden from your library. Nothing was deleted - sign in again to restore them. Downloaded tracks stay playable.'**
  String get providerJellyfinRejected;

  /// No description provided for @providerJellyfinName.
  ///
  /// In en, this message translates to:
  /// **'Jellyfin'**
  String get providerJellyfinName;

  /// No description provided for @providerJellyfinIntro.
  ///
  /// In en, this message translates to:
  /// **'Stream from your own Jellyfin music server, including one behind an HTTPS Cloudflare domain.'**
  String get providerJellyfinIntro;

  /// No description provided for @providerJellyfinCopyDiag.
  ///
  /// In en, this message translates to:
  /// **'Copy Jellyfin diagnostics'**
  String get providerJellyfinCopyDiag;

  /// No description provided for @providerServerUrl.
  ///
  /// In en, this message translates to:
  /// **'Server URL'**
  String get providerServerUrl;

  /// No description provided for @providerServerUrlHint.
  ///
  /// In en, this message translates to:
  /// **'https://music.example.com'**
  String get providerServerUrlHint;

  /// No description provided for @providerUsername.
  ///
  /// In en, this message translates to:
  /// **'Username'**
  String get providerUsername;

  /// No description provided for @providerPassword.
  ///
  /// In en, this message translates to:
  /// **'Password'**
  String get providerPassword;

  /// No description provided for @providerShowPassword.
  ///
  /// In en, this message translates to:
  /// **'Show password'**
  String get providerShowPassword;

  /// No description provided for @providerHidePassword.
  ///
  /// In en, this message translates to:
  /// **'Hide password'**
  String get providerHidePassword;

  /// No description provided for @providerTestConnection.
  ///
  /// In en, this message translates to:
  /// **'Test connection'**
  String get providerTestConnection;

  /// No description provided for @providerSignIn.
  ///
  /// In en, this message translates to:
  /// **'Sign in'**
  String get providerSignIn;

  /// No description provided for @providerConnected.
  ///
  /// In en, this message translates to:
  /// **'Connected'**
  String get providerConnected;

  /// No description provided for @providerServerChecking.
  ///
  /// In en, this message translates to:
  /// **'Checking the server…'**
  String get providerServerChecking;

  /// No description provided for @providerServerReachable.
  ///
  /// In en, this message translates to:
  /// **'The server is answering'**
  String get providerServerReachable;

  /// No description provided for @providerServerUnreachable.
  ///
  /// In en, this message translates to:
  /// **'Server unreachable'**
  String get providerServerUnreachable;

  /// No description provided for @providerServerUnreachableHint.
  ///
  /// In en, this message translates to:
  /// **'Is the server turned on, and can this device reach it?'**
  String get providerServerUnreachableHint;

  /// No description provided for @providerServerRefused.
  ///
  /// In en, this message translates to:
  /// **'Sign-in refused'**
  String get providerServerRefused;

  /// No description provided for @providerServerRefusedHint.
  ///
  /// In en, this message translates to:
  /// **'The server answered but didn\'t accept your sign-in. Sign out and sign in again under Manage.'**
  String get providerServerRefusedHint;

  /// No description provided for @providerServerCheckAgain.
  ///
  /// In en, this message translates to:
  /// **'Check again'**
  String get providerServerCheckAgain;

  /// No description provided for @providerSignedInAs.
  ///
  /// In en, this message translates to:
  /// **'Signed in as {name}'**
  String providerSignedInAs(String name);

  /// No description provided for @providerJellyfinOld.
  ///
  /// In en, this message translates to:
  /// **'This Jellyfin version is older than Linthra is tested against. Streaming should still work, but is untested.'**
  String get providerJellyfinOld;

  /// No description provided for @providerJellyfinNew.
  ///
  /// In en, this message translates to:
  /// **'This is a newer major version of Jellyfin than Linthra has been tested against. Streaming should still work - please report any issues.'**
  String get providerJellyfinNew;

  /// No description provided for @providerSyncing.
  ///
  /// In en, this message translates to:
  /// **'Syncing…'**
  String get providerSyncing;

  /// No description provided for @providerSyncLibrary.
  ///
  /// In en, this message translates to:
  /// **'Sync library'**
  String get providerSyncLibrary;

  /// No description provided for @providerJellyfinRefresh.
  ///
  /// In en, this message translates to:
  /// **'You\'re still signed in, but your Jellyfin session needs refreshing.'**
  String get providerJellyfinRefresh;

  /// No description provided for @providerSyncUnfinishedKept.
  ///
  /// In en, this message translates to:
  /// **'Connected - the library sync didn\'t finish, but your existing music is still available.'**
  String get providerSyncUnfinishedKept;

  /// No description provided for @providerSyncUnfinished.
  ///
  /// In en, this message translates to:
  /// **'Connected, but the library sync didn\'t finish.'**
  String get providerSyncUnfinished;

  /// No description provided for @providerRetrySync.
  ///
  /// In en, this message translates to:
  /// **'Retry sync'**
  String get providerRetrySync;

  /// No description provided for @providerDisconnect.
  ///
  /// In en, this message translates to:
  /// **'Disconnect'**
  String get providerDisconnect;

  /// No description provided for @providerSignOutClear.
  ///
  /// In en, this message translates to:
  /// **'Sign out & clear'**
  String get providerSignOutClear;

  /// No description provided for @providerJellyfinVersion.
  ///
  /// In en, this message translates to:
  /// **'Jellyfin {version}'**
  String providerJellyfinVersion(String version);

  /// No description provided for @providerSubsonicLegacyNote.
  ///
  /// In en, this message translates to:
  /// **'With legacy sign-in, your password is kept encrypted on this device and sent with every request.'**
  String get providerSubsonicLegacyNote;

  /// No description provided for @providerSubsonicTokenNote.
  ///
  /// In en, this message translates to:
  /// **'Your password is never stored - only a derived token is kept.'**
  String get providerSubsonicTokenNote;

  /// No description provided for @providerSubsonicName.
  ///
  /// In en, this message translates to:
  /// **'Navidrome / Subsonic'**
  String get providerSubsonicName;

  /// No description provided for @providerSubsonicIntro.
  ///
  /// In en, this message translates to:
  /// **'Stream from your own Navidrome or other Subsonic-compatible server, including one behind an HTTPS reverse proxy. {note}'**
  String providerSubsonicIntro(String note);

  /// No description provided for @providerSubsonicLegacy.
  ///
  /// In en, this message translates to:
  /// **'Legacy sign-in (https only)'**
  String get providerSubsonicLegacy;

  /// No description provided for @providerSubsonicLegacyHint.
  ///
  /// In en, this message translates to:
  /// **'For servers that refuse token sign-in, like Nextcloud Music. Sends your password with every request, so use an app password or API key if your server has one.'**
  String get providerSubsonicLegacyHint;

  /// No description provided for @providerCapStreaming.
  ///
  /// In en, this message translates to:
  /// **'Streaming'**
  String get providerCapStreaming;

  /// No description provided for @providerCapOffline.
  ///
  /// In en, this message translates to:
  /// **'Offline'**
  String get providerCapOffline;

  /// No description provided for @providerCapCast.
  ///
  /// In en, this message translates to:
  /// **'Cast'**
  String get providerCapCast;

  /// No description provided for @providerCapFavorites.
  ///
  /// In en, this message translates to:
  /// **'Favorites'**
  String get providerCapFavorites;

  /// No description provided for @providerCapPlaylists.
  ///
  /// In en, this message translates to:
  /// **'Playlists'**
  String get providerCapPlaylists;

  /// No description provided for @providerCapLyrics.
  ///
  /// In en, this message translates to:
  /// **'Lyrics'**
  String get providerCapLyrics;

  /// No description provided for @providerSignedInLegacy.
  ///
  /// In en, this message translates to:
  /// **'Signed in with legacy sign-in'**
  String get providerSignedInLegacy;

  /// No description provided for @providerSyncNavidrome.
  ///
  /// In en, this message translates to:
  /// **'Sync Navidrome library'**
  String get providerSyncNavidrome;

  /// No description provided for @providerPlexName.
  ///
  /// In en, this message translates to:
  /// **'Plex'**
  String get providerPlexName;

  /// No description provided for @providerPlexIntro.
  ///
  /// In en, this message translates to:
  /// **'Stream from your own Plex Media Server. Connect with your Plex account, pick your server, and choose which music libraries to play.'**
  String get providerPlexIntro;

  /// No description provided for @providerPlexReconnect.
  ///
  /// In en, this message translates to:
  /// **'Reconnect with Plex'**
  String get providerPlexReconnect;

  /// No description provided for @providerPlexFindingUsers.
  ///
  /// In en, this message translates to:
  /// **'Finding your Plex users…'**
  String get providerPlexFindingUsers;

  /// No description provided for @providerPlexFindingServers.
  ///
  /// In en, this message translates to:
  /// **'Finding your Plex Media Servers…'**
  String get providerPlexFindingServers;

  /// No description provided for @providerPlexConnecting.
  ///
  /// In en, this message translates to:
  /// **'Connecting to your Plex server…'**
  String get providerPlexConnecting;

  /// No description provided for @providerPlexConnect.
  ///
  /// In en, this message translates to:
  /// **'Connect with Plex'**
  String get providerPlexConnect;

  /// No description provided for @providerPlexBrowserHint.
  ///
  /// In en, this message translates to:
  /// **'Sign in with your Plex account in the browser - no token needed. Linthra never sees your password and stores only the access token Plex grants, encrypted on this device.'**
  String get providerPlexBrowserHint;

  /// No description provided for @providerPlexManual.
  ///
  /// In en, this message translates to:
  /// **'Manual setup (advanced)'**
  String get providerPlexManual;

  /// No description provided for @providerPlexManualHint.
  ///
  /// In en, this message translates to:
  /// **'Already have an X-Plex-Token? Paste the server address and the token - it is stored encrypted on this device and never shown again.'**
  String get providerPlexManualHint;

  /// No description provided for @providerPlexToken.
  ///
  /// In en, this message translates to:
  /// **'Plex token'**
  String get providerPlexToken;

  /// No description provided for @providerShowToken.
  ///
  /// In en, this message translates to:
  /// **'Show token'**
  String get providerShowToken;

  /// No description provided for @providerHideToken.
  ///
  /// In en, this message translates to:
  /// **'Hide token'**
  String get providerHideToken;

  /// No description provided for @providerConnect.
  ///
  /// In en, this message translates to:
  /// **'Connect'**
  String get providerConnect;

  /// No description provided for @providerPlexWaiting.
  ///
  /// In en, this message translates to:
  /// **'Waiting for your Plex sign-in…'**
  String get providerPlexWaiting;

  /// No description provided for @providerPlexApprove.
  ///
  /// In en, this message translates to:
  /// **'Approve Linthra on the Plex sign-in page in your browser, then come back here.'**
  String get providerPlexApprove;

  /// No description provided for @providerPlexOpenAgain.
  ///
  /// In en, this message translates to:
  /// **'Open the sign-in page again'**
  String get providerPlexOpenAgain;

  /// No description provided for @providerPlexUser.
  ///
  /// In en, this message translates to:
  /// **'Plex user'**
  String get providerPlexUser;

  /// No description provided for @providerPlexChooseUser.
  ///
  /// In en, this message translates to:
  /// **'Choose your Plex user'**
  String get providerPlexChooseUser;

  /// No description provided for @providerPlexChooseUserHint.
  ///
  /// In en, this message translates to:
  /// **'Pick the profile to use on this device - only its library is synced, so onboarding stays fast.'**
  String get providerPlexChooseUserHint;

  /// No description provided for @providerPlexOwner.
  ///
  /// In en, this message translates to:
  /// **'Account owner'**
  String get providerPlexOwner;

  /// No description provided for @providerPlexManaged.
  ///
  /// In en, this message translates to:
  /// **'Managed profile'**
  String get providerPlexManaged;

  /// No description provided for @providerPlexPinTitle.
  ///
  /// In en, this message translates to:
  /// **'Enter the PIN for {title}'**
  String providerPlexPinTitle(String title);

  /// No description provided for @providerPlexPinHint.
  ///
  /// In en, this message translates to:
  /// **'This Plex profile is protected - enter its PIN to switch into it.'**
  String get providerPlexPinHint;

  /// No description provided for @providerPlexPin.
  ///
  /// In en, this message translates to:
  /// **'Profile PIN'**
  String get providerPlexPin;

  /// No description provided for @providerBack.
  ///
  /// In en, this message translates to:
  /// **'Back'**
  String get providerBack;

  /// No description provided for @providerContinue.
  ///
  /// In en, this message translates to:
  /// **'Continue'**
  String get providerContinue;

  /// No description provided for @providerPlexNoServer.
  ///
  /// In en, this message translates to:
  /// **'No Plex Media Server found'**
  String get providerPlexNoServer;

  /// No description provided for @providerPlexNoServerHint.
  ///
  /// In en, this message translates to:
  /// **'You\'re signed in, but this Plex account has no Plex Media Server linked to it yet. Set up your server (or ask its owner to share it with you), then connect again.'**
  String get providerPlexNoServerHint;

  /// No description provided for @providerPlexChooseServer.
  ///
  /// In en, this message translates to:
  /// **'Choose your Plex server'**
  String get providerPlexChooseServer;

  /// No description provided for @providerPlexChooseServerHint.
  ///
  /// In en, this message translates to:
  /// **'Your account can reach more than one server - pick the one with your music.'**
  String get providerPlexChooseServerHint;

  /// No description provided for @providerPlexServerVersion.
  ///
  /// In en, this message translates to:
  /// **'Plex Media Server {version}'**
  String providerPlexServerVersion(String version);

  /// No description provided for @providerPlexServerName.
  ///
  /// In en, this message translates to:
  /// **'Plex Media Server'**
  String get providerPlexServerName;

  /// No description provided for @providerPlexShared.
  ///
  /// In en, this message translates to:
  /// **'Shared with you'**
  String get providerPlexShared;

  /// No description provided for @providerPlexLibraries.
  ///
  /// In en, this message translates to:
  /// **'Music libraries'**
  String get providerPlexLibraries;

  /// No description provided for @providerRefreshLibraries.
  ///
  /// In en, this message translates to:
  /// **'Refresh libraries'**
  String get providerRefreshLibraries;

  /// No description provided for @providerPlexLibrariesHint.
  ///
  /// In en, this message translates to:
  /// **'Choose which Plex music libraries Linthra plays from.'**
  String get providerPlexLibrariesHint;

  /// No description provided for @providerPlexLoadingLibraries.
  ///
  /// In en, this message translates to:
  /// **'Loading music libraries…'**
  String get providerPlexLoadingLibraries;

  /// No description provided for @providerPlexLibrariesNotLoaded.
  ///
  /// In en, this message translates to:
  /// **'Your music libraries haven\'t loaded yet.'**
  String get providerPlexLibrariesNotLoaded;

  /// No description provided for @providerTryAgain.
  ///
  /// In en, this message translates to:
  /// **'Try again'**
  String get providerTryAgain;

  /// No description provided for @providerPlexNoLibraries.
  ///
  /// In en, this message translates to:
  /// **'No music libraries found on this server. Create a music library in Plex, then refresh.'**
  String get providerPlexNoLibraries;

  /// No description provided for @providerRefresh.
  ///
  /// In en, this message translates to:
  /// **'Refresh'**
  String get providerRefresh;

  /// No description provided for @providerPlexNoneSelected.
  ///
  /// In en, this message translates to:
  /// **'No libraries selected yet - select at least one to play its music.'**
  String get providerPlexNoneSelected;

  /// No description provided for @providerScanning.
  ///
  /// In en, this message translates to:
  /// **'Scanning…'**
  String get providerScanning;

  /// No description provided for @providerSaving.
  ///
  /// In en, this message translates to:
  /// **'Saving…'**
  String get providerSaving;

  /// No description provided for @providerSyncPlex.
  ///
  /// In en, this message translates to:
  /// **'Sync Plex library'**
  String get providerSyncPlex;

  /// No description provided for @providerPlexDisconnect.
  ///
  /// In en, this message translates to:
  /// **'Disconnect Plex'**
  String get providerPlexDisconnect;

  /// No description provided for @providerAbsName.
  ///
  /// In en, this message translates to:
  /// **'Audiobookshelf'**
  String get providerAbsName;

  /// No description provided for @providerAbsIntro.
  ///
  /// In en, this message translates to:
  /// **'Connect your self-hosted Audiobookshelf server to browse your audiobooks. Your password is never stored - only the sign-in token the server returns is kept, in encrypted storage. This connection is separate from your music sources.'**
  String get providerAbsIntro;

  /// No description provided for @providerAbsUrlHint.
  ///
  /// In en, this message translates to:
  /// **'https://audiobooks.example.com'**
  String get providerAbsUrlHint;

  /// No description provided for @providerAbsServerVersion.
  ///
  /// In en, this message translates to:
  /// **'Server {version}'**
  String providerAbsServerVersion(String version);

  /// No description provided for @providerLoadingLibraries.
  ///
  /// In en, this message translates to:
  /// **'Loading libraries…'**
  String get providerLoadingLibraries;

  /// No description provided for @providerLoadingYourLibraries.
  ///
  /// In en, this message translates to:
  /// **'Loading your libraries…'**
  String get providerLoadingYourLibraries;

  /// No description provided for @providerAbsNoLibraries.
  ///
  /// In en, this message translates to:
  /// **'No libraries yet. Add one on your Audiobookshelf server, then refresh.'**
  String get providerAbsNoLibraries;

  /// No description provided for @providerAbsSignInHint.
  ///
  /// In en, this message translates to:
  /// **'Sign in to browse your self-hosted audiobooks.'**
  String get providerAbsSignInHint;

  /// No description provided for @providerNotConnected.
  ///
  /// In en, this message translates to:
  /// **'Not connected'**
  String get providerNotConnected;

  /// No description provided for @providerBrowse.
  ///
  /// In en, this message translates to:
  /// **'Browse'**
  String get providerBrowse;

  /// No description provided for @providerManage.
  ///
  /// In en, this message translates to:
  /// **'Manage'**
  String get providerManage;

  /// No description provided for @providerJellyfinSignInHint.
  ///
  /// In en, this message translates to:
  /// **'Sign in to stream your Jellyfin library.'**
  String get providerJellyfinSignInHint;

  /// No description provided for @providerSyncingYourLibrary.
  ///
  /// In en, this message translates to:
  /// **'Syncing your library…'**
  String get providerSyncingYourLibrary;

  /// No description provided for @providerSyncNow.
  ///
  /// In en, this message translates to:
  /// **'Sync now'**
  String get providerSyncNow;

  /// No description provided for @providerSubsonicSignInHint.
  ///
  /// In en, this message translates to:
  /// **'Sign in to stream your Navidrome / Subsonic library.'**
  String get providerSubsonicSignInHint;

  /// No description provided for @providerPlexSignInHint.
  ///
  /// In en, this message translates to:
  /// **'Connect your Plex account to stream your music.'**
  String get providerPlexSignInHint;

  /// No description provided for @providerScanningLibraries.
  ///
  /// In en, this message translates to:
  /// **'Scanning your libraries…'**
  String get providerScanningLibraries;

  /// No description provided for @providerSavingLibraries.
  ///
  /// In en, this message translates to:
  /// **'Saving your libraries…'**
  String get providerSavingLibraries;

  /// No description provided for @providerLocalAll.
  ///
  /// In en, this message translates to:
  /// **'All music on this device'**
  String get providerLocalAll;

  /// No description provided for @providerLocalNoFolder.
  ///
  /// In en, this message translates to:
  /// **'No folder selected'**
  String get providerLocalNoFolder;

  /// No description provided for @providerLocalPick.
  ///
  /// In en, this message translates to:
  /// **'Pick a folder on this device to play your own music.'**
  String get providerLocalPick;

  /// No description provided for @providerLocalAccessOff.
  ///
  /// In en, this message translates to:
  /// **'Device music access off'**
  String get providerLocalAccessOff;

  /// No description provided for @providerLocalFolderOffline.
  ///
  /// In en, this message translates to:
  /// **'A folder is offline'**
  String get providerLocalFolderOffline;

  /// No description provided for @providerLocalAccessLost.
  ///
  /// In en, this message translates to:
  /// **'Folder access lost'**
  String get providerLocalAccessLost;

  /// No description provided for @providerLocalSelected.
  ///
  /// In en, this message translates to:
  /// **'Device music selected'**
  String get providerLocalSelected;

  /// No description provided for @providerLocalFoldersSelected.
  ///
  /// In en, this message translates to:
  /// **'Folders selected'**
  String get providerLocalFoldersSelected;

  /// No description provided for @providerLocalFolderSelected.
  ///
  /// In en, this message translates to:
  /// **'Folder selected'**
  String get providerLocalFolderSelected;

  /// No description provided for @providerLocalName.
  ///
  /// In en, this message translates to:
  /// **'Local music'**
  String get providerLocalName;

  /// No description provided for @providerRescan.
  ///
  /// In en, this message translates to:
  /// **'Rescan'**
  String get providerRescan;

  /// No description provided for @providerRescanning.
  ///
  /// In en, this message translates to:
  /// **'Rescanning…'**
  String get providerRescanning;

  /// No description provided for @providerSelectFolder.
  ///
  /// In en, this message translates to:
  /// **'Select a folder'**
  String get providerSelectFolder;

  /// No description provided for @providerAutomatic.
  ///
  /// In en, this message translates to:
  /// **'Automatic'**
  String get providerAutomatic;

  /// No description provided for @providerAutomaticHint.
  ///
  /// In en, this message translates to:
  /// **'Use the server you most recently signed into.'**
  String get providerAutomaticHint;

  /// No description provided for @providerPreferLocal.
  ///
  /// In en, this message translates to:
  /// **'Prefer a copy on this device when one exists.'**
  String get providerPreferLocal;

  /// No description provided for @providerDefaultSource.
  ///
  /// In en, this message translates to:
  /// **'Default source'**
  String get providerDefaultSource;

  /// No description provided for @providerDefaultSourceHint.
  ///
  /// In en, this message translates to:
  /// **'When the same song is available from more than one place, play it from this source. If that source does not have the song, Linthra uses another available copy.'**
  String get providerDefaultSourceHint;

  /// No description provided for @foldersBack.
  ///
  /// In en, this message translates to:
  /// **'Back to previous folder'**
  String get foldersBack;

  /// No description provided for @foldersOpenFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not open this folder.'**
  String get foldersOpenFailed;

  /// No description provided for @foldersEmpty.
  ///
  /// In en, this message translates to:
  /// **'This folder is empty'**
  String get foldersEmpty;

  /// No description provided for @foldersEmptyHint.
  ///
  /// In en, this message translates to:
  /// **'No child folders or playable songs were found.'**
  String get foldersEmptyHint;

  /// No description provided for @commonTryAgain.
  ///
  /// In en, this message translates to:
  /// **'Try again'**
  String get commonTryAgain;

  /// No description provided for @libraryRemoveOneQuestion.
  ///
  /// In en, this message translates to:
  /// **'Remove “{title}” from Linthra? This will not delete the original file or server item.'**
  String libraryRemoveOneQuestion(String title);

  /// No description provided for @libraryRemoveManyQuestion.
  ///
  /// In en, this message translates to:
  /// **'Remove {count} songs from Linthra? This will not delete the original files or server items.'**
  String libraryRemoveManyQuestion(int count);

  /// No description provided for @commonRemove.
  ///
  /// In en, this message translates to:
  /// **'Remove'**
  String get commonRemove;

  /// No description provided for @libraryRemovedOne.
  ///
  /// In en, this message translates to:
  /// **'Removed “{title}” from Linthra.'**
  String libraryRemovedOne(String title);

  /// No description provided for @libraryRemovedMany.
  ///
  /// In en, this message translates to:
  /// **'Removed {count} songs from Linthra.'**
  String libraryRemovedMany(int count);

  /// No description provided for @libraryRemoveOfflineCopy.
  ///
  /// In en, this message translates to:
  /// **'Remove offline copy'**
  String get libraryRemoveOfflineCopy;

  /// No description provided for @libraryRemoveOfflineOneQuestion.
  ///
  /// In en, this message translates to:
  /// **'Remove offline copy of “{title}”? You can still stream it if your server is available.'**
  String libraryRemoveOfflineOneQuestion(String title);

  /// No description provided for @libraryRemoveOfflineManyQuestion.
  ///
  /// In en, this message translates to:
  /// **'Remove offline copies for {count} songs?'**
  String libraryRemoveOfflineManyQuestion(int count);

  /// No description provided for @libraryRemovedOffline.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{Removed offline copy for 1 song.} other{Removed offline copies for {count} songs.}}'**
  String libraryRemovedOffline(int count);

  /// No description provided for @libraryRemovedOfflineFailed.
  ///
  /// In en, this message translates to:
  /// **' {count} failed.'**
  String libraryRemovedOfflineFailed(int count);

  /// No description provided for @libraryRemovedOfflineSkipped.
  ///
  /// In en, this message translates to:
  /// **' {count} skipped (currently playing).'**
  String libraryRemovedOfflineSkipped(int count);

  /// No description provided for @alphabetJumpSymbol.
  ///
  /// In en, this message translates to:
  /// **'{kind, select, artists{Jump to artists starting with a number or symbol} albums{Jump to albums starting with a number or symbol} other{Jump to songs starting with a number or symbol}}'**
  String alphabetJumpSymbol(String kind);

  /// No description provided for @alphabetJumpNoAlbum.
  ///
  /// In en, this message translates to:
  /// **'Jump to songs with no album'**
  String get alphabetJumpNoAlbum;

  /// No description provided for @alphabetJumpNoArtist.
  ///
  /// In en, this message translates to:
  /// **'Jump to songs with no artist'**
  String get alphabetJumpNoArtist;

  /// No description provided for @alphabetJumpTo.
  ///
  /// In en, this message translates to:
  /// **'Jump to {letter}'**
  String alphabetJumpTo(String letter);

  /// No description provided for @libraryPlayNext.
  ///
  /// In en, this message translates to:
  /// **'Play next'**
  String get libraryPlayNext;

  /// No description provided for @libraryAddToQueue.
  ///
  /// In en, this message translates to:
  /// **'Add to queue'**
  String get libraryAddToQueue;

  /// No description provided for @libraryMoreActions.
  ///
  /// In en, this message translates to:
  /// **'More actions'**
  String get libraryMoreActions;

  /// No description provided for @libraryAddToFavorites.
  ///
  /// In en, this message translates to:
  /// **'Add to favorites'**
  String get libraryAddToFavorites;

  /// No description provided for @libraryDownloadOffline.
  ///
  /// In en, this message translates to:
  /// **'Download for offline'**
  String get libraryDownloadOffline;

  /// No description provided for @libraryCancelDownload.
  ///
  /// In en, this message translates to:
  /// **'Cancel download'**
  String get libraryCancelDownload;

  /// No description provided for @libraryRetryDownload.
  ///
  /// In en, this message translates to:
  /// **'Retry download'**
  String get libraryRetryDownload;

  /// No description provided for @libraryShowAlbum.
  ///
  /// In en, this message translates to:
  /// **'Show album'**
  String get libraryShowAlbum;

  /// No description provided for @libraryShowArtist.
  ///
  /// In en, this message translates to:
  /// **'Show artist'**
  String get libraryShowArtist;

  /// No description provided for @localRootSelectAgain.
  ///
  /// In en, this message translates to:
  /// **'Select folder again'**
  String get localRootSelectAgain;

  /// No description provided for @localRootEmptyOnPurpose.
  ///
  /// In en, this message translates to:
  /// **'It\'s empty on purpose'**
  String get localRootEmptyOnPurpose;

  /// No description provided for @localRootRemoveFolder.
  ///
  /// In en, this message translates to:
  /// **'Remove folder'**
  String get localRootRemoveFolder;

  /// No description provided for @localRootRemoveHint.
  ///
  /// In en, this message translates to:
  /// **'Removing a folder only takes it out of Linthra. Your files are never deleted.'**
  String get localRootRemoveHint;

  /// No description provided for @trackStatusQueued.
  ///
  /// In en, this message translates to:
  /// **'Queued'**
  String get trackStatusQueued;

  /// No description provided for @trackStatusDownloading.
  ///
  /// In en, this message translates to:
  /// **'Downloading'**
  String get trackStatusDownloading;

  /// No description provided for @trackStatusDownloadFailed.
  ///
  /// In en, this message translates to:
  /// **'Download failed'**
  String get trackStatusDownloadFailed;

  /// No description provided for @trackStatusDownloaded.
  ///
  /// In en, this message translates to:
  /// **'Downloaded'**
  String get trackStatusDownloaded;

  /// No description provided for @trackStatusCached.
  ///
  /// In en, this message translates to:
  /// **'Cached for offline play'**
  String get trackStatusCached;

  /// No description provided for @trackStatusOfflineCopy.
  ///
  /// In en, this message translates to:
  /// **'Playing from offline copy'**
  String get trackStatusOfflineCopy;

  /// No description provided for @sortTitleAsc.
  ///
  /// In en, this message translates to:
  /// **'Title (A to Z)'**
  String get sortTitleAsc;

  /// No description provided for @sortTitleDesc.
  ///
  /// In en, this message translates to:
  /// **'Title (Z to A)'**
  String get sortTitleDesc;

  /// No description provided for @sortArtistAsc.
  ///
  /// In en, this message translates to:
  /// **'Artist (A to Z)'**
  String get sortArtistAsc;

  /// No description provided for @sortArtistDesc.
  ///
  /// In en, this message translates to:
  /// **'Artist (Z to A)'**
  String get sortArtistDesc;

  /// No description provided for @sortAlbumAsc.
  ///
  /// In en, this message translates to:
  /// **'Album (A to Z)'**
  String get sortAlbumAsc;

  /// No description provided for @sortAlbumDesc.
  ///
  /// In en, this message translates to:
  /// **'Album (Z to A)'**
  String get sortAlbumDesc;

  /// No description provided for @sortNewest.
  ///
  /// In en, this message translates to:
  /// **'Date added (newest first)'**
  String get sortNewest;

  /// No description provided for @sortOldest.
  ///
  /// In en, this message translates to:
  /// **'Date added (oldest first)'**
  String get sortOldest;

  /// No description provided for @sortSongs.
  ///
  /// In en, this message translates to:
  /// **'Sort songs'**
  String get sortSongs;

  /// No description provided for @localScanFailed.
  ///
  /// In en, this message translates to:
  /// **'Last scan couldn\'t finish'**
  String get localScanFailed;

  /// No description provided for @localScanAdded.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{Last scan: 1 track added} other{Last scan: {count} tracks added}}'**
  String localScanAdded(int count);

  /// No description provided for @localScanNoMusic.
  ///
  /// In en, this message translates to:
  /// **'Last scan: no music on this device'**
  String get localScanNoMusic;

  /// No description provided for @localScanNoTracks.
  ///
  /// In en, this message translates to:
  /// **'Last scan: no tracks found'**
  String get localScanNoTracks;

  /// No description provided for @localCountFoldersRead.
  ///
  /// In en, this message translates to:
  /// **'{read}/{scanned} folders read'**
  String localCountFoldersRead(int read, int scanned);

  /// No description provided for @localCountFolders.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 folder} other{{count} folders}}'**
  String localCountFolders(int count);

  /// No description provided for @localCountFiles.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 file} other{{count} files}}'**
  String localCountFiles(int count);

  /// No description provided for @localCountAudio.
  ///
  /// In en, this message translates to:
  /// **'{count} audio'**
  String localCountAudio(int count);

  /// No description provided for @localCountSkipped.
  ///
  /// In en, this message translates to:
  /// **'{count} skipped'**
  String localCountSkipped(int count);

  /// No description provided for @localCountUnreadable.
  ///
  /// In en, this message translates to:
  /// **'{count} unreadable'**
  String localCountUnreadable(int count);

  /// No description provided for @localCountBadNames.
  ///
  /// In en, this message translates to:
  /// **'{count} with unreadable names'**
  String localCountBadNames(int count);

  /// No description provided for @localHintPartial.
  ///
  /// In en, this message translates to:
  /// **'{down, plural, =1{1 of {total} folders couldn\'t be read.} other{{down} of {total} folders couldn\'t be read.}} Their music stays in your library - reconnect the drive or select the folder again, then rescan.'**
  String localHintPartial(int down, int total);

  /// No description provided for @localHintBadNames.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 file or folder has a name that isn\'t valid UTF-8, often from an old Windows copy or a share mounted without UTF-8, so Linthra can\'t open it. Renaming it makes the music show up.} other{{count} files or folders have names that aren\'t valid UTF-8, often from an old Windows copy or a share mounted without UTF-8, so Linthra can\'t open them. Renaming them makes the music show up.}}'**
  String localHintBadNames(int count);

  /// No description provided for @localHintPermissionOff.
  ///
  /// In en, this message translates to:
  /// **'Device music access is off. Re-enable it in Android settings or select a folder instead.'**
  String get localHintPermissionOff;

  /// No description provided for @localHintMediaStoreFailed.
  ///
  /// In en, this message translates to:
  /// **'Linthra couldn\'t read Android\'s shared music library. Try scanning this device again. Your indexed music stays as it is.'**
  String get localHintMediaStoreFailed;

  /// No description provided for @localHintMediaStoreEmpty.
  ///
  /// In en, this message translates to:
  /// **'Android\'s music library reported no audio on this device. Music added since the last scan shows up after another scan.'**
  String get localHintMediaStoreEmpty;

  /// No description provided for @localHintUnreadable.
  ///
  /// In en, this message translates to:
  /// **'Linthra couldn\'t read this folder{note}. Select it again with {chooser} to restore access.'**
  String localHintUnreadable(String note, String chooser);

  /// No description provided for @localHintSdCards.
  ///
  /// In en, this message translates to:
  /// **' - common with SD cards'**
  String get localHintSdCards;

  /// No description provided for @localHintNoAudio.
  ///
  /// In en, this message translates to:
  /// **'This folder doesn\'t seem to contain audio Linthra recognizes. Check that it has supported audio files (like MP3, M4A, FLAC, or OGG), or select the folder again with {chooser}.'**
  String localHintNoAudio(String chooser);

  /// No description provided for @localChooserAndroid.
  ///
  /// In en, this message translates to:
  /// **'Android\'s folder chooser'**
  String get localChooserAndroid;

  /// No description provided for @localChooserSystem.
  ///
  /// In en, this message translates to:
  /// **'the system folder chooser'**
  String get localChooserSystem;

  /// No description provided for @localNoSource.
  ///
  /// In en, this message translates to:
  /// **'No local music source selected yet.'**
  String get localNoSource;

  /// No description provided for @localBlurbAndroid.
  ///
  /// In en, this message translates to:
  /// **'Choose all music on this device for device-wide MediaStore access, or select folders for narrower Android folder access. Android 13+ uses the Music and audio permission; Android 12 and older use the legacy shared-storage read permission. Linthra never requests All files access.'**
  String get localBlurbAndroid;

  /// No description provided for @localBlurbDesktop.
  ///
  /// In en, this message translates to:
  /// **'Play music from folders on this computer or on external drives. Add as many as you like - they are scanned together as one library. Linthra reads only the folders you choose in the system file chooser: it needs no broad filesystem permission, and your files are never moved or copied.'**
  String get localBlurbDesktop;

  /// No description provided for @localPrivacy.
  ///
  /// In en, this message translates to:
  /// **'Privacy & permissions'**
  String get localPrivacy;

  /// No description provided for @localAccessLine.
  ///
  /// In en, this message translates to:
  /// **'Device music access: {status}'**
  String localAccessLine(String status);

  /// No description provided for @localAndroidSettings.
  ///
  /// In en, this message translates to:
  /// **'Android settings'**
  String get localAndroidSettings;

  /// No description provided for @localRefreshStatus.
  ///
  /// In en, this message translates to:
  /// **'Refresh status'**
  String get localRefreshStatus;

  /// No description provided for @localPermAllowed.
  ///
  /// In en, this message translates to:
  /// **'Allowed'**
  String get localPermAllowed;

  /// No description provided for @localPermDenied.
  ///
  /// In en, this message translates to:
  /// **'Denied'**
  String get localPermDenied;

  /// No description provided for @localPermNotRequested.
  ///
  /// In en, this message translates to:
  /// **'Not requested'**
  String get localPermNotRequested;

  /// No description provided for @localPermUnavailable.
  ///
  /// In en, this message translates to:
  /// **'Unavailable'**
  String get localPermUnavailable;

  /// No description provided for @localPermChecking.
  ///
  /// In en, this message translates to:
  /// **'Checking…'**
  String get localPermChecking;

  /// No description provided for @localAccessMediaStore.
  ///
  /// In en, this message translates to:
  /// **'Local library mode: all device music through Android MediaStore. Android 13+ exposes Music and audio; older Android versions use the legacy shared-storage read permission for this device-wide mode. Revoking that access stops this scan.'**
  String get localAccessMediaStore;

  /// No description provided for @localAccessSaf.
  ///
  /// In en, this message translates to:
  /// **'Selected folder: targeted Storage Access Framework grant. This folder grant may not appear as a normal Android runtime permission.'**
  String get localAccessSaf;

  /// No description provided for @localAccessNote.
  ///
  /// In en, this message translates to:
  /// **'Device-wide access is requested only if you choose All music on this device. Folder access stays targeted and separate.'**
  String get localAccessNote;

  /// No description provided for @localRemoveFolder.
  ///
  /// In en, this message translates to:
  /// **'Remove this folder'**
  String get localRemoveFolder;

  /// No description provided for @localAddFolder.
  ///
  /// In en, this message translates to:
  /// **'Add a folder'**
  String get localAddFolder;

  /// No description provided for @localUseFolder.
  ///
  /// In en, this message translates to:
  /// **'Use a folder'**
  String get localUseFolder;

  /// No description provided for @localChangeFolder.
  ///
  /// In en, this message translates to:
  /// **'Change folder'**
  String get localChangeFolder;

  /// No description provided for @localForget.
  ///
  /// In en, this message translates to:
  /// **'Forget local music'**
  String get localForget;

  /// No description provided for @bugIntro.
  ///
  /// In en, this message translates to:
  /// **'Linthra can build a safe diagnostic report to help fix bugs. It is generated on your device - review it before sharing, then copy it or open a prefilled GitHub issue.'**
  String get bugIntro;

  /// No description provided for @bugCopiedReview.
  ///
  /// In en, this message translates to:
  /// **'Bug report copied. Review it before sharing.'**
  String get bugCopiedReview;

  /// No description provided for @bugCopiedPaste.
  ///
  /// In en, this message translates to:
  /// **'Bug report copied - paste it into an email, chat, or issue.'**
  String get bugCopiedPaste;

  /// No description provided for @bugOpeningIssue.
  ///
  /// In en, this message translates to:
  /// **'Opening a prefilled issue - review and submit it yourself.'**
  String get bugOpeningIssue;

  /// No description provided for @bugBrowserFailed.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t open the browser - issue link copied instead.'**
  String get bugBrowserFailed;

  /// No description provided for @bugSaveDialog.
  ///
  /// In en, this message translates to:
  /// **'Save bug report'**
  String get bugSaveDialog;

  /// No description provided for @diagSavedTo.
  ///
  /// In en, this message translates to:
  /// **'Saved to {path}.'**
  String diagSavedTo(String path);

  /// No description provided for @bugSaveFailed.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t save the report. Try Copy instead.'**
  String get bugSaveFailed;

  /// No description provided for @bugBuilding.
  ///
  /// In en, this message translates to:
  /// **'Building report'**
  String get bugBuilding;

  /// No description provided for @bugGatherFailed.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t gather diagnostics right now. You can still open an issue from the project README.'**
  String get bugGatherFailed;

  /// No description provided for @bugSafeReport.
  ///
  /// In en, this message translates to:
  /// **'Linthra can generate a safe diagnostic report to help fix bugs.'**
  String get bugSafeReport;

  /// No description provided for @bugSummary.
  ///
  /// In en, this message translates to:
  /// **'Summary'**
  String get bugSummary;

  /// No description provided for @bugSummaryHint.
  ///
  /// In en, this message translates to:
  /// **'A one-line summary of the problem'**
  String get bugSummaryHint;

  /// No description provided for @bugWhatHappened.
  ///
  /// In en, this message translates to:
  /// **'What happened'**
  String get bugWhatHappened;

  /// No description provided for @bugWhatHappenedHint.
  ///
  /// In en, this message translates to:
  /// **'What did you do, and what went wrong?'**
  String get bugWhatHappenedHint;

  /// No description provided for @bugSteps.
  ///
  /// In en, this message translates to:
  /// **'Steps to reproduce'**
  String get bugSteps;

  /// No description provided for @bugExpected.
  ///
  /// In en, this message translates to:
  /// **'Expected behavior'**
  String get bugExpected;

  /// No description provided for @bugExpectedHint.
  ///
  /// In en, this message translates to:
  /// **'What did you expect to happen?'**
  String get bugExpectedHint;

  /// No description provided for @bugOpenIssue.
  ///
  /// In en, this message translates to:
  /// **'Open GitHub issue'**
  String get bugOpenIssue;

  /// No description provided for @bugCopy.
  ///
  /// In en, this message translates to:
  /// **'Copy bug report'**
  String get bugCopy;

  /// No description provided for @bugShare.
  ///
  /// In en, this message translates to:
  /// **'Share bug report'**
  String get bugShare;

  /// No description provided for @bugSaveFile.
  ///
  /// In en, this message translates to:
  /// **'Save report file'**
  String get bugSaveFile;

  /// No description provided for @bugOnDevice.
  ///
  /// In en, this message translates to:
  /// **'The report is generated on your device. Review it before sharing - nothing is sent anywhere automatically.'**
  String get bugOnDevice;

  /// No description provided for @bugIncludePlayback.
  ///
  /// In en, this message translates to:
  /// **'Include playback state'**
  String get bugIncludePlayback;

  /// No description provided for @bugIncludePlaybackHint.
  ///
  /// In en, this message translates to:
  /// **'Output, status, and a hashed track tag.'**
  String get bugIncludePlaybackHint;

  /// No description provided for @bugIncludeCache.
  ///
  /// In en, this message translates to:
  /// **'Include cache state'**
  String get bugIncludeCache;

  /// No description provided for @bugIncludeCacheHint.
  ///
  /// In en, this message translates to:
  /// **'How much offline cache is used of the limit.'**
  String get bugIncludeCacheHint;

  /// No description provided for @bugIncludeEvents.
  ///
  /// In en, this message translates to:
  /// **'Include recent app events'**
  String get bugIncludeEvents;

  /// No description provided for @bugIncludeEventsHint.
  ///
  /// In en, this message translates to:
  /// **'The last few secret-free app events (lifecycle, playback).'**
  String get bugIncludeEventsHint;

  /// No description provided for @bugNoEvents.
  ///
  /// In en, this message translates to:
  /// **'No recent events recorded yet.'**
  String get bugNoEvents;

  /// No description provided for @bugPreview.
  ///
  /// In en, this message translates to:
  /// **'Preview'**
  String get bugPreview;

  /// No description provided for @bugPreviewHint.
  ///
  /// In en, this message translates to:
  /// **'This is exactly what will be copied, saved, or prefilled.'**
  String get bugPreviewHint;

  /// No description provided for @diagCopied.
  ///
  /// In en, this message translates to:
  /// **'Diagnostics copied (no passwords, tokens, or URLs).'**
  String get diagCopied;

  /// No description provided for @diagSaveDialog.
  ///
  /// In en, this message translates to:
  /// **'Save diagnostics'**
  String get diagSaveDialog;

  /// No description provided for @diagSaveFailed.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t save diagnostics. Try Copy instead.'**
  String get diagSaveFailed;

  /// No description provided for @diagTitle.
  ///
  /// In en, this message translates to:
  /// **'Diagnostics'**
  String get diagTitle;

  /// No description provided for @diagIntro.
  ///
  /// In en, this message translates to:
  /// **'Copy a safe snapshot of the app to paste into a bug report. It never includes your password, tokens, or full server URLs - just versions, connection state, server host, counts, and feature status.'**
  String get diagIntro;

  /// No description provided for @diagCopy.
  ///
  /// In en, this message translates to:
  /// **'Copy diagnostics'**
  String get diagCopy;

  /// No description provided for @linuxDiagReadFailed.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t read the playback backend just now.'**
  String get linuxDiagReadFailed;

  /// No description provided for @linuxDiagCopied.
  ///
  /// In en, this message translates to:
  /// **'Playback diagnostics copied (no URLs, tokens or device names).'**
  String get linuxDiagCopied;

  /// No description provided for @linuxDiagTitle.
  ///
  /// In en, this message translates to:
  /// **'Linux playback'**
  String get linuxDiagTitle;

  /// No description provided for @linuxDiagIntro.
  ///
  /// In en, this message translates to:
  /// **'What Linthra is playing through on this machine: the backend, libmpv, the selected output and anything that has been failing. It carries no stream URLs, tokens, headers or device names - only the audio subsystem and the kind of output.'**
  String get linuxDiagIntro;

  /// No description provided for @linuxDiagCopy.
  ///
  /// In en, this message translates to:
  /// **'Copy playback report'**
  String get linuxDiagCopy;

  /// No description provided for @linuxDiagShow.
  ///
  /// In en, this message translates to:
  /// **'Show report'**
  String get linuxDiagShow;

  /// No description provided for @sortAlbums.
  ///
  /// In en, this message translates to:
  /// **'Sort albums'**
  String get sortAlbums;

  /// No description provided for @searchKindArtist.
  ///
  /// In en, this message translates to:
  /// **'Artist'**
  String get searchKindArtist;

  /// No description provided for @searchKindAlbum.
  ///
  /// In en, this message translates to:
  /// **'Album'**
  String get searchKindAlbum;

  /// No description provided for @searchQuick.
  ///
  /// In en, this message translates to:
  /// **'Quick search'**
  String get searchQuick;

  /// No description provided for @searchHintAll.
  ///
  /// In en, this message translates to:
  /// **'Search songs, albums, artists, playlists'**
  String get searchHintAll;

  /// No description provided for @searchClear.
  ///
  /// In en, this message translates to:
  /// **'Clear search'**
  String get searchClear;

  /// No description provided for @searchLoadingLibrary.
  ///
  /// In en, this message translates to:
  /// **'Loading your library…'**
  String get searchLoadingLibrary;

  /// No description provided for @searchReadySoon.
  ///
  /// In en, this message translates to:
  /// **'Search will be ready in a moment.'**
  String get searchReadySoon;

  /// No description provided for @searchYourLibrary.
  ///
  /// In en, this message translates to:
  /// **'Search your library'**
  String get searchYourLibrary;

  /// No description provided for @searchScope.
  ///
  /// In en, this message translates to:
  /// **'Songs, albums, artists and playlists.'**
  String get searchScope;

  /// No description provided for @searchSearching.
  ///
  /// In en, this message translates to:
  /// **'Searching…'**
  String get searchSearching;

  /// No description provided for @searchPartialTitle.
  ///
  /// In en, this message translates to:
  /// **'Some of your library could not be loaded'**
  String get searchPartialTitle;

  /// No description provided for @searchPartialMessage.
  ///
  /// In en, this message translates to:
  /// **'Search results are incomplete until it loads again.'**
  String get searchPartialMessage;

  /// No description provided for @searchNoResultsFor.
  ///
  /// In en, this message translates to:
  /// **'No results for “{query}”'**
  String searchNoResultsFor(String query);

  /// No description provided for @searchTryFewer.
  ///
  /// In en, this message translates to:
  /// **'Try fewer words, or part of a name.'**
  String get searchTryFewer;

  /// No description provided for @searchKeyboardHint.
  ///
  /// In en, this message translates to:
  /// **'↑ ↓ to move · Enter to open · Esc to close'**
  String get searchKeyboardHint;

  /// No description provided for @searchHintLibrary.
  ///
  /// In en, this message translates to:
  /// **'Search songs, albums, artists'**
  String get searchHintLibrary;

  /// No description provided for @librarySyncingOne.
  ///
  /// In en, this message translates to:
  /// **'Your {source} library is syncing'**
  String librarySyncingOne(String source);

  /// No description provided for @librarySyncingMany.
  ///
  /// In en, this message translates to:
  /// **'Your libraries are syncing'**
  String get librarySyncingMany;

  /// No description provided for @localRootMediaOffTitle.
  ///
  /// In en, this message translates to:
  /// **'Device music access is off'**
  String get localRootMediaOffTitle;

  /// No description provided for @localRootMediaOffExplanation.
  ///
  /// In en, this message translates to:
  /// **'Linthra can no longer read this device\'s music library. The music it already indexed stays in your library.'**
  String get localRootMediaOffExplanation;

  /// No description provided for @localRootMediaOffGuidance.
  ///
  /// In en, this message translates to:
  /// **'Re-enable music access in Android settings, then retry. You can use a folder instead at any time.'**
  String get localRootMediaOffGuidance;

  /// No description provided for @localRootMediaErrorTitle.
  ///
  /// In en, this message translates to:
  /// **'Device music can\'t be read'**
  String get localRootMediaErrorTitle;

  /// No description provided for @localRootMediaErrorExplanation.
  ///
  /// In en, this message translates to:
  /// **'Linthra couldn\'t read this device\'s music library, and Android didn\'t say why. The music it already indexed stays in your library.'**
  String get localRootMediaErrorExplanation;

  /// No description provided for @localRootMediaErrorGuidance.
  ///
  /// In en, this message translates to:
  /// **'Retry. You can select a folder instead at any time.'**
  String get localRootMediaErrorGuidance;

  /// No description provided for @localRootRevokedTitle.
  ///
  /// In en, this message translates to:
  /// **'Folder access was revoked'**
  String get localRootRevokedTitle;

  /// No description provided for @localRootRevokedExplanation.
  ///
  /// In en, this message translates to:
  /// **'Linthra no longer has permission to read this folder. Its music stays in your library.'**
  String get localRootRevokedExplanation;

  /// No description provided for @localRootRevokedGuidance.
  ///
  /// In en, this message translates to:
  /// **'Select the folder again with the system folder chooser to restore access.'**
  String get localRootRevokedGuidance;

  /// No description provided for @localRootMissingTitle.
  ///
  /// In en, this message translates to:
  /// **'Folder not found'**
  String get localRootMissingTitle;

  /// No description provided for @localRootMissingExplanation.
  ///
  /// In en, this message translates to:
  /// **'Linthra can\'t find this folder any more. The drive may be disconnected, or the folder may have been moved, renamed or deleted. Its music stays in your library either way.'**
  String get localRootMissingExplanation;

  /// No description provided for @localRootMissingGuidance.
  ///
  /// In en, this message translates to:
  /// **'Reconnect the drive and retry, or select the folder again if the music moved.'**
  String get localRootMissingGuidance;

  /// No description provided for @localRootDeniedTitle.
  ///
  /// In en, this message translates to:
  /// **'Permission denied'**
  String get localRootDeniedTitle;

  /// No description provided for @localRootDeniedExplanation.
  ///
  /// In en, this message translates to:
  /// **'This folder is still there, but Linthra isn\'t allowed to read it. Its permissions may have changed, or the access Linthra was given was withdrawn. Its music stays in your library.'**
  String get localRootDeniedExplanation;

  /// No description provided for @localRootDeniedGuidance.
  ///
  /// In en, this message translates to:
  /// **'Check the folder\'s permissions and retry, or select the folder again to grant access.'**
  String get localRootDeniedGuidance;

  /// No description provided for @localRootUnavailableTitle.
  ///
  /// In en, this message translates to:
  /// **'Storage isn\'t responding'**
  String get localRootUnavailableTitle;

  /// No description provided for @localRootUnavailableExplanation.
  ///
  /// In en, this message translates to:
  /// **'The drive or network share this folder lives on isn\'t responding right now. Nothing about your setup changed, and its music stays in your library.'**
  String get localRootUnavailableExplanation;

  /// No description provided for @localRootUnavailableGuidance.
  ///
  /// In en, this message translates to:
  /// **'Reconnect it, or wait for it to come back: Linthra retries on its own and picks the folder up as soon as it answers.'**
  String get localRootUnavailableGuidance;

  /// No description provided for @localRootUnknownTitle.
  ///
  /// In en, this message translates to:
  /// **'Folder can\'t be read'**
  String get localRootUnknownTitle;

  /// No description provided for @localRootUnknownExplanation.
  ///
  /// In en, this message translates to:
  /// **'Linthra couldn\'t read this folder, and the system didn\'t say why. Its music stays in your library.'**
  String get localRootUnknownExplanation;

  /// No description provided for @localRootUnknownGuidance.
  ///
  /// In en, this message translates to:
  /// **'Retry, or select the folder again to restore access.'**
  String get localRootUnknownGuidance;

  /// No description provided for @localRootEmptyTitle.
  ///
  /// In en, this message translates to:
  /// **'Folder is empty'**
  String get localRootEmptyTitle;

  /// No description provided for @localRootEmptyExplanation.
  ///
  /// In en, this message translates to:
  /// **'This folder is there but empty, though your library has music from it. If it\'s a drive or network share, it may not be mounted. Its music stays in your library.'**
  String get localRootEmptyExplanation;

  /// No description provided for @localRootEmptyGuidance.
  ///
  /// In en, this message translates to:
  /// **'Mount the drive or share and Linthra picks the folder up on its own. If you emptied it on purpose, say so to take its music out of your library.'**
  String get localRootEmptyGuidance;

  /// No description provided for @libraryScanFailed.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t scan that folder. Try selecting it again, or pick a different folder.'**
  String get libraryScanFailed;

  /// No description provided for @libraryOpenFailed.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t open your music library. Try again, or rescan your music folder.'**
  String get libraryOpenFailed;

  /// Language option that follows the device language.
  ///
  /// In en, this message translates to:
  /// **'System default'**
  String get languageSystemDefault;

  /// No description provided for @languageSystemDefaultDescription.
  ///
  /// In en, this message translates to:
  /// **'Uses your device language when Linthra has it, English otherwise.'**
  String get languageSystemDefaultDescription;

  /// No description provided for @languageTranslationNote.
  ///
  /// In en, this message translates to:
  /// **'Translations are still in progress. Anything not translated yet is shown in English.'**
  String get languageTranslationNote;

  /// Shown on the Language page after picking a language other than the one on screen. The choice applies at the next launch.
  ///
  /// In en, this message translates to:
  /// **'Close Linthra completely and open it again to apply the new language.'**
  String get languageRestartNotice;

  /// No description provided for @sourceStatusConnected.
  ///
  /// In en, this message translates to:
  /// **'Connected'**
  String get sourceStatusConnected;

  /// No description provided for @sourceStatusChecking.
  ///
  /// In en, this message translates to:
  /// **'Checking'**
  String get sourceStatusChecking;

  /// No description provided for @sourceStatusUnreachable.
  ///
  /// In en, this message translates to:
  /// **'Unreachable'**
  String get sourceStatusUnreachable;

  /// No description provided for @sourceStatusSignInNeeded.
  ///
  /// In en, this message translates to:
  /// **'Sign-in needed'**
  String get sourceStatusSignInNeeded;

  /// Sidebar tooltip and screen reader label. {source} is a server type like Jellyfin or Plex.
  ///
  /// In en, this message translates to:
  /// **'{source} connected'**
  String sourceStatusConnectedDescription(String source);

  /// No description provided for @sourceStatusCheckingDescription.
  ///
  /// In en, this message translates to:
  /// **'Checking {source}'**
  String sourceStatusCheckingDescription(String source);

  /// No description provided for @sourceStatusUnreachableDescription.
  ///
  /// In en, this message translates to:
  /// **'{source} unavailable'**
  String sourceStatusUnreachableDescription(String source);

  /// No description provided for @sourceStatusSignInNeededDescription.
  ///
  /// In en, this message translates to:
  /// **'{source} sign-in needed'**
  String sourceStatusSignInNeededDescription(String source);

  /// Screen reader hint on a sidebar server row.
  ///
  /// In en, this message translates to:
  /// **'Opens connection settings'**
  String get sourceStatusOpenConnectionsHint;

  /// Title above the artwork on the full player.
  ///
  /// In en, this message translates to:
  /// **'Now Playing'**
  String get playerNowPlaying;

  /// No description provided for @playerClose.
  ///
  /// In en, this message translates to:
  /// **'Close'**
  String get playerClose;

  /// No description provided for @shortcutPlayPause.
  ///
  /// In en, this message translates to:
  /// **'Play / pause'**
  String get shortcutPlayPause;

  /// No description provided for @shortcutPlayPauseHint.
  ///
  /// In en, this message translates to:
  /// **'Start or pause whatever is loaded.'**
  String get shortcutPlayPauseHint;

  /// No description provided for @shortcutNext.
  ///
  /// In en, this message translates to:
  /// **'Next track'**
  String get shortcutNext;

  /// No description provided for @shortcutNextHint.
  ///
  /// In en, this message translates to:
  /// **'Skip to the next track in the queue.'**
  String get shortcutNextHint;

  /// No description provided for @shortcutPrevious.
  ///
  /// In en, this message translates to:
  /// **'Previous track'**
  String get shortcutPrevious;

  /// No description provided for @shortcutPreviousHint.
  ///
  /// In en, this message translates to:
  /// **'Go back to the previous track.'**
  String get shortcutPreviousHint;

  /// No description provided for @shortcutSearch.
  ///
  /// In en, this message translates to:
  /// **'Search'**
  String get shortcutSearch;

  /// No description provided for @shortcutSearchHint.
  ///
  /// In en, this message translates to:
  /// **'Open quick search.'**
  String get shortcutSearchHint;

  /// No description provided for @shortcutLibrary.
  ///
  /// In en, this message translates to:
  /// **'Library'**
  String get shortcutLibrary;

  /// No description provided for @shortcutLibraryHint.
  ///
  /// In en, this message translates to:
  /// **'Go to the Library tab.'**
  String get shortcutLibraryHint;

  /// No description provided for @shortcutQueue.
  ///
  /// In en, this message translates to:
  /// **'Queue'**
  String get shortcutQueue;

  /// No description provided for @shortcutQueueHint.
  ///
  /// In en, this message translates to:
  /// **'Show or hide what is up next.'**
  String get shortcutQueueHint;

  /// No description provided for @shortcutNowPlaying.
  ///
  /// In en, this message translates to:
  /// **'Now Playing'**
  String get shortcutNowPlaying;

  /// No description provided for @shortcutNowPlayingHint.
  ///
  /// In en, this message translates to:
  /// **'Open the full-screen player.'**
  String get shortcutNowPlayingHint;

  /// No description provided for @shortcutHelp.
  ///
  /// In en, this message translates to:
  /// **'Shortcut help'**
  String get shortcutHelp;

  /// No description provided for @shortcutHelpHint.
  ///
  /// In en, this message translates to:
  /// **'Show every shortcut and what it is bound to.'**
  String get shortcutHelpHint;

  /// No description provided for @shortcutGroupPlayback.
  ///
  /// In en, this message translates to:
  /// **'Playback'**
  String get shortcutGroupPlayback;

  /// No description provided for @shortcutGroupNavigation.
  ///
  /// In en, this message translates to:
  /// **'Navigation'**
  String get shortcutGroupNavigation;

  /// No description provided for @shortcutGroupLibrary.
  ///
  /// In en, this message translates to:
  /// **'Library'**
  String get shortcutGroupLibrary;

  /// No description provided for @shortcutGroupHelp.
  ///
  /// In en, this message translates to:
  /// **'Help'**
  String get shortcutGroupHelp;

  /// No description provided for @shortcutsTitle.
  ///
  /// In en, this message translates to:
  /// **'Keyboard shortcuts'**
  String get shortcutsTitle;

  /// No description provided for @shortcutsMediaKeys.
  ///
  /// In en, this message translates to:
  /// **'Media keys are handled by your desktop, so they are not listed here.'**
  String get shortcutsMediaKeys;

  /// No description provided for @shortcutsShowAll.
  ///
  /// In en, this message translates to:
  /// **'Show all shortcuts'**
  String get shortcutsShowAll;

  /// No description provided for @meteredTitleDesktop.
  ///
  /// In en, this message translates to:
  /// **'Metered connections'**
  String get meteredTitleDesktop;

  /// No description provided for @meteredTitleMobile.
  ///
  /// In en, this message translates to:
  /// **'Wi-Fi & mobile data'**
  String get meteredTitleMobile;

  /// No description provided for @meteredIntroDesktop.
  ///
  /// In en, this message translates to:
  /// **'Choose how Linthra uses connections your system marks as metered, such as a phone hotspot. Offline and unknown connections remain protected.'**
  String get meteredIntroDesktop;

  /// No description provided for @meteredIntroMobile.
  ///
  /// In en, this message translates to:
  /// **'Choose how Linthra uses metered networks such as LTE, 5G, or a metered Wi-Fi hotspot. Offline and unknown connections remain protected.'**
  String get meteredIntroMobile;

  /// No description provided for @meteredSettingDesktop.
  ///
  /// In en, this message translates to:
  /// **'Downloads on metered connections'**
  String get meteredSettingDesktop;

  /// No description provided for @meteredSettingMobile.
  ///
  /// In en, this message translates to:
  /// **'Mobile data usage'**
  String get meteredSettingMobile;

  /// No description provided for @meteredWifiOnlyDesktop.
  ///
  /// In en, this message translates to:
  /// **'Unmetered only'**
  String get meteredWifiOnlyDesktop;

  /// No description provided for @meteredWifiOnlyMobile.
  ///
  /// In en, this message translates to:
  /// **'Wi-Fi only'**
  String get meteredWifiOnlyMobile;

  /// No description provided for @meteredSaveData.
  ///
  /// In en, this message translates to:
  /// **'Save data'**
  String get meteredSaveData;

  /// No description provided for @meteredUnlimitedDesktop.
  ///
  /// In en, this message translates to:
  /// **'Unlimited'**
  String get meteredUnlimitedDesktop;

  /// No description provided for @meteredUnlimitedMobile.
  ///
  /// In en, this message translates to:
  /// **'Unlimited plan'**
  String get meteredUnlimitedMobile;

  /// No description provided for @meteredWifiOnlyHintDesktop.
  ///
  /// In en, this message translates to:
  /// **'Downloads and smart pre-cache wait for an unmetered connection.'**
  String get meteredWifiOnlyHintDesktop;

  /// No description provided for @meteredWifiOnlyHintMobile.
  ///
  /// In en, this message translates to:
  /// **'Downloads and smart pre-cache wait for an unmetered network.'**
  String get meteredWifiOnlyHintMobile;

  /// No description provided for @meteredSaveDataHintDesktop.
  ///
  /// In en, this message translates to:
  /// **'Manual downloads may use a metered connection. Smart pre-cache is paused.'**
  String get meteredSaveDataHintDesktop;

  /// No description provided for @meteredSaveDataHintMobile.
  ///
  /// In en, this message translates to:
  /// **'Manual downloads may use mobile data. Smart pre-cache is paused.'**
  String get meteredSaveDataHintMobile;

  /// No description provided for @meteredUnlimitedHintDesktop.
  ///
  /// In en, this message translates to:
  /// **'Downloads and smart pre-cache may use a metered connection.'**
  String get meteredUnlimitedHintDesktop;

  /// No description provided for @meteredUnlimitedHintMobile.
  ///
  /// In en, this message translates to:
  /// **'Downloads and smart pre-cache may use mobile data.'**
  String get meteredUnlimitedHintMobile;

  /// No description provided for @colorViolet.
  ///
  /// In en, this message translates to:
  /// **'Violet'**
  String get colorViolet;

  /// No description provided for @colorOrange.
  ///
  /// In en, this message translates to:
  /// **'Orange'**
  String get colorOrange;

  /// No description provided for @colorCyan.
  ///
  /// In en, this message translates to:
  /// **'Cyan'**
  String get colorCyan;

  /// No description provided for @colorBlue.
  ///
  /// In en, this message translates to:
  /// **'Blue'**
  String get colorBlue;

  /// No description provided for @colorTeal.
  ///
  /// In en, this message translates to:
  /// **'Teal'**
  String get colorTeal;

  /// No description provided for @colorGreen.
  ///
  /// In en, this message translates to:
  /// **'Green'**
  String get colorGreen;

  /// No description provided for @colorGold.
  ///
  /// In en, this message translates to:
  /// **'Gold'**
  String get colorGold;

  /// No description provided for @colorPink.
  ///
  /// In en, this message translates to:
  /// **'Pink'**
  String get colorPink;

  /// No description provided for @colorRed.
  ///
  /// In en, this message translates to:
  /// **'Red'**
  String get colorRed;

  /// No description provided for @colorWhite.
  ///
  /// In en, this message translates to:
  /// **'White'**
  String get colorWhite;

  /// No description provided for @themeModeSystem.
  ///
  /// In en, this message translates to:
  /// **'System'**
  String get themeModeSystem;

  /// No description provided for @themeModeLight.
  ///
  /// In en, this message translates to:
  /// **'Light'**
  String get themeModeLight;

  /// No description provided for @themeModeDark.
  ///
  /// In en, this message translates to:
  /// **'Dark'**
  String get themeModeDark;

  /// No description provided for @iconClassic.
  ///
  /// In en, this message translates to:
  /// **'Classic'**
  String get iconClassic;

  /// No description provided for @iconClassicHint.
  ///
  /// In en, this message translates to:
  /// **'Linthra\'s signature violet-to-orange equalizer.'**
  String get iconClassicHint;

  /// No description provided for @iconNeon.
  ///
  /// In en, this message translates to:
  /// **'Neon'**
  String get iconNeon;

  /// No description provided for @iconNeonHint.
  ///
  /// In en, this message translates to:
  /// **'High-energy violet into electric cyan.'**
  String get iconNeonHint;

  /// No description provided for @iconGold.
  ///
  /// In en, this message translates to:
  /// **'Gold'**
  String get iconGold;

  /// No description provided for @iconGoldHint.
  ///
  /// In en, this message translates to:
  /// **'A black-and-gold treatment of the mark.'**
  String get iconGoldHint;

  /// No description provided for @iconBlackWhite.
  ///
  /// In en, this message translates to:
  /// **'Black & White'**
  String get iconBlackWhite;

  /// No description provided for @iconBlackWhiteHint.
  ///
  /// In en, this message translates to:
  /// **'Strictly black and white - pure, high-contrast, minimal.'**
  String get iconBlackWhiteHint;

  /// No description provided for @customThemeIntro.
  ///
  /// In en, this message translates to:
  /// **'Choose separate colors for Linthra’s identity and playback accent. This changes appearance only - never music features.'**
  String get customThemeIntro;

  /// No description provided for @customThemeUse.
  ///
  /// In en, this message translates to:
  /// **'Use custom palette'**
  String get customThemeUse;

  /// No description provided for @customThemeUseHint.
  ///
  /// In en, this message translates to:
  /// **'Override the colors selected by the app icon theme.'**
  String get customThemeUseHint;

  /// No description provided for @customThemeIdentity.
  ///
  /// In en, this message translates to:
  /// **'Identity color'**
  String get customThemeIdentity;

  /// No description provided for @customThemeAccent.
  ///
  /// In en, this message translates to:
  /// **'Playback accent'**
  String get customThemeAccent;

  /// No description provided for @customThemeReset.
  ///
  /// In en, this message translates to:
  /// **'Reset colors'**
  String get customThemeReset;

  /// No description provided for @customThemeBadgeIncluded.
  ///
  /// In en, this message translates to:
  /// **'Included'**
  String get customThemeBadgeIncluded;

  /// No description provided for @customThemeBadgeSponsor.
  ///
  /// In en, this message translates to:
  /// **'GitHub Sponsor'**
  String get customThemeBadgeSponsor;

  /// No description provided for @customThemeBadgeMonthly.
  ///
  /// In en, this message translates to:
  /// **'Monthly sponsor'**
  String get customThemeBadgeMonthly;

  /// No description provided for @customThemeTitle.
  ///
  /// In en, this message translates to:
  /// **'Custom color palette'**
  String get customThemeTitle;

  /// No description provided for @customThemeLocked.
  ///
  /// In en, this message translates to:
  /// **'Custom colors unlock for active monthly GitHub Sponsors. Every built-in icon theme and every core music feature remain free.'**
  String get customThemeLocked;

  /// No description provided for @customThemeSponsor.
  ///
  /// In en, this message translates to:
  /// **'Sponsor monthly on GitHub'**
  String get customThemeSponsor;

  /// No description provided for @customThemeChecking.
  ///
  /// In en, this message translates to:
  /// **'Checking GitHub…'**
  String get customThemeChecking;

  /// No description provided for @customThemeUnlocked.
  ///
  /// In en, this message translates to:
  /// **'GitHub Sponsor verified. Custom colors unlocked.'**
  String get customThemeUnlocked;

  /// No description provided for @customThemeVerified.
  ///
  /// In en, this message translates to:
  /// **'GitHub Sponsor verified'**
  String get customThemeVerified;

  /// No description provided for @customThemeActive.
  ///
  /// In en, this message translates to:
  /// **'Monthly sponsorship is active.'**
  String get customThemeActive;

  /// No description provided for @customThemeConnectedAs.
  ///
  /// In en, this message translates to:
  /// **'Connected as @{login}.'**
  String customThemeConnectedAs(String login);

  /// No description provided for @customThemeDisconnect.
  ///
  /// In en, this message translates to:
  /// **'Disconnect'**
  String get customThemeDisconnect;

  /// No description provided for @playerNothingPlayingTitle.
  ///
  /// In en, this message translates to:
  /// **'Nothing playing'**
  String get playerNothingPlayingTitle;

  /// No description provided for @playerNothingPlayingMessage.
  ///
  /// In en, this message translates to:
  /// **'Pick a track to start listening.'**
  String get playerNothingPlayingMessage;

  /// No description provided for @playerPlay.
  ///
  /// In en, this message translates to:
  /// **'Play'**
  String get playerPlay;

  /// No description provided for @playerPause.
  ///
  /// In en, this message translates to:
  /// **'Pause'**
  String get playerPause;

  /// No description provided for @playerPrevious.
  ///
  /// In en, this message translates to:
  /// **'Previous'**
  String get playerPrevious;

  /// No description provided for @playerNext.
  ///
  /// In en, this message translates to:
  /// **'Next'**
  String get playerNext;

  /// Screen reader label for the spinner that replaces play/pause.
  ///
  /// In en, this message translates to:
  /// **'Buffering'**
  String get playerBuffering;

  /// Small status line on the full player during a re-buffer.
  ///
  /// In en, this message translates to:
  /// **'Buffering…'**
  String get playerBufferingHint;

  /// No description provided for @playerReconnecting.
  ///
  /// In en, this message translates to:
  /// **'Reconnecting…'**
  String get playerReconnecting;

  /// No description provided for @playerShuffle.
  ///
  /// In en, this message translates to:
  /// **'Shuffle'**
  String get playerShuffle;

  /// No description provided for @playerShuffleOn.
  ///
  /// In en, this message translates to:
  /// **'Shuffle on'**
  String get playerShuffleOn;

  /// Repeat button when repeat is off.
  ///
  /// In en, this message translates to:
  /// **'Repeat'**
  String get playerRepeatOff;

  /// No description provided for @playerRepeatAll.
  ///
  /// In en, this message translates to:
  /// **'Repeat all'**
  String get playerRepeatAll;

  /// No description provided for @playerRepeatOne.
  ///
  /// In en, this message translates to:
  /// **'Repeat one'**
  String get playerRepeatOne;

  /// No description provided for @playerFavorite.
  ///
  /// In en, this message translates to:
  /// **'Favorite'**
  String get playerFavorite;

  /// No description provided for @playerRemoveFavorite.
  ///
  /// In en, this message translates to:
  /// **'Remove from favorites'**
  String get playerRemoveFavorite;

  /// No description provided for @playerAddToPlaylist.
  ///
  /// In en, this message translates to:
  /// **'Add to playlist'**
  String get playerAddToPlaylist;

  /// No description provided for @playerQueue.
  ///
  /// In en, this message translates to:
  /// **'Queue'**
  String get playerQueue;

  /// No description provided for @playerShowQueue.
  ///
  /// In en, this message translates to:
  /// **'Show queue'**
  String get playerShowQueue;

  /// No description provided for @playerHideQueue.
  ///
  /// In en, this message translates to:
  /// **'Hide queue'**
  String get playerHideQueue;

  /// No description provided for @playerLyrics.
  ///
  /// In en, this message translates to:
  /// **'Lyrics'**
  String get playerLyrics;

  /// No description provided for @playerHideLyrics.
  ///
  /// In en, this message translates to:
  /// **'Hide lyrics'**
  String get playerHideLyrics;

  /// No description provided for @playerSleepTimer.
  ///
  /// In en, this message translates to:
  /// **'Sleep timer'**
  String get playerSleepTimer;

  /// No description provided for @playerSleepTimerOn.
  ///
  /// In en, this message translates to:
  /// **'Sleep timer (on)'**
  String get playerSleepTimerOn;

  /// No description provided for @playerMute.
  ///
  /// In en, this message translates to:
  /// **'Mute'**
  String get playerMute;

  /// No description provided for @playerUnmute.
  ///
  /// In en, this message translates to:
  /// **'Unmute'**
  String get playerUnmute;

  /// No description provided for @playerVolume.
  ///
  /// In en, this message translates to:
  /// **'Volume'**
  String get playerVolume;

  /// Volume level read by screen readers.
  ///
  /// In en, this message translates to:
  /// **'{percent}%'**
  String playerVolumePercent(int percent);

  /// No description provided for @playerCasting.
  ///
  /// In en, this message translates to:
  /// **'Casting'**
  String get playerCasting;

  /// {device} is the name the cast device reports.
  ///
  /// In en, this message translates to:
  /// **'Casting to {device}'**
  String playerCastingTo(String device);

  /// No description provided for @playerPosition.
  ///
  /// In en, this message translates to:
  /// **'Playback position'**
  String get playerPosition;

  /// Screen reader value of the seek bar, e.g. 1:05 of 3:40.
  ///
  /// In en, this message translates to:
  /// **'{position} of {duration}'**
  String playerPositionOf(String position, String duration);

  /// Seek bar value when the track length isn't known yet.
  ///
  /// In en, this message translates to:
  /// **'Unknown'**
  String get playerPositionUnknown;

  /// No description provided for @castTitle.
  ///
  /// In en, this message translates to:
  /// **'Cast'**
  String get castTitle;

  /// No description provided for @castNotAvailableHere.
  ///
  /// In en, this message translates to:
  /// **'Casting isn\'t available here'**
  String get castNotAvailableHere;

  /// No description provided for @castNeedsMobile.
  ///
  /// In en, this message translates to:
  /// **'Streaming to Chromecast needs Android or iOS. The control is here; pick a device on a supported platform to cast.'**
  String get castNeedsMobile;

  /// No description provided for @castSameWifi.
  ///
  /// In en, this message translates to:
  /// **'Make sure a cast device is on the same Wi-Fi network.'**
  String get castSameWifi;

  /// No description provided for @castSearchAgain.
  ///
  /// In en, this message translates to:
  /// **'Search again'**
  String get castSearchAgain;

  /// No description provided for @castConnectingTo.
  ///
  /// In en, this message translates to:
  /// **'Connecting to {device}…'**
  String castConnectingTo(String device);

  /// No description provided for @castSearching.
  ///
  /// In en, this message translates to:
  /// **'Searching for devices…'**
  String get castSearching;

  /// No description provided for @castNoDevicesFound.
  ///
  /// In en, this message translates to:
  /// **'No devices found'**
  String get castNoDevicesFound;

  /// No description provided for @castForgetDeviceQuestion.
  ///
  /// In en, this message translates to:
  /// **'Forget this device?'**
  String get castForgetDeviceQuestion;

  /// No description provided for @castForgetDeviceBody.
  ///
  /// In en, this message translates to:
  /// **'Linthra will stop checking that {device} is the same device it cast to before, and will trust whichever device answers to that name next time. Do this if you replaced it.'**
  String castForgetDeviceBody(String device);

  /// No description provided for @commonCancel.
  ///
  /// In en, this message translates to:
  /// **'Cancel'**
  String get commonCancel;

  /// No description provided for @playlistNotFound.
  ///
  /// In en, this message translates to:
  /// **'Playlist not found'**
  String get playlistNotFound;

  /// No description provided for @playlistMaybeDeleted.
  ///
  /// In en, this message translates to:
  /// **'It may have been deleted.'**
  String get playlistMaybeDeleted;

  /// No description provided for @playlistActions.
  ///
  /// In en, this message translates to:
  /// **'Playlist actions'**
  String get playlistActions;

  /// No description provided for @playlistRename.
  ///
  /// In en, this message translates to:
  /// **'Rename'**
  String get playlistRename;

  /// No description provided for @playlistDownloadAll.
  ///
  /// In en, this message translates to:
  /// **'Download all'**
  String get playlistDownloadAll;

  /// No description provided for @playlistDelete.
  ///
  /// In en, this message translates to:
  /// **'Delete playlist'**
  String get playlistDelete;

  /// No description provided for @playlistLoading.
  ///
  /// In en, this message translates to:
  /// **'Loading playlist'**
  String get playlistLoading;

  /// No description provided for @playlistLoadFailed.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t load this playlist'**
  String get playlistLoadFailed;

  /// No description provided for @commonTryAgainInAMoment.
  ///
  /// In en, this message translates to:
  /// **'Try again in a moment.'**
  String get commonTryAgainInAMoment;

  /// No description provided for @playlistNoSongs.
  ///
  /// In en, this message translates to:
  /// **'No songs yet'**
  String get playlistNoSongs;

  /// No description provided for @playlistMissingSongs.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 song is no longer in your library.} other{{count} songs are no longer in your library.}}'**
  String playlistMissingSongs(int count);

  /// No description provided for @playlistAddSongsHint.
  ///
  /// In en, this message translates to:
  /// **'Add songs from your library or the Now Playing screen.'**
  String get playlistAddSongsHint;

  /// No description provided for @playlistTrackActions.
  ///
  /// In en, this message translates to:
  /// **'Track actions'**
  String get playlistTrackActions;

  /// No description provided for @playlistAddToFavorites.
  ///
  /// In en, this message translates to:
  /// **'Add to favorites'**
  String get playlistAddToFavorites;

  /// No description provided for @playlistPlayNext.
  ///
  /// In en, this message translates to:
  /// **'Play next'**
  String get playlistPlayNext;

  /// No description provided for @playlistAddToQueue.
  ///
  /// In en, this message translates to:
  /// **'Add to queue'**
  String get playlistAddToQueue;

  /// No description provided for @playlistRemoveFrom.
  ///
  /// In en, this message translates to:
  /// **'Remove from playlist'**
  String get playlistRemoveFrom;

  /// No description provided for @playlistCancelSelection.
  ///
  /// In en, this message translates to:
  /// **'Cancel selection'**
  String get playlistCancelSelection;

  /// No description provided for @playlistRemoveOfflineCopies.
  ///
  /// In en, this message translates to:
  /// **'Remove offline copies'**
  String get playlistRemoveOfflineCopies;

  /// No description provided for @playlistRemoveFromLinthra.
  ///
  /// In en, this message translates to:
  /// **'Remove from Linthra'**
  String get playlistRemoveFromLinthra;

  /// No description provided for @playlistDeleteQuestion.
  ///
  /// In en, this message translates to:
  /// **'Delete playlist “{name}”? This removes the playlist from Linthra. Synced playlists may also be removed from the server if sync is enabled.'**
  String playlistDeleteQuestion(String name);

  /// No description provided for @playlistDeleteConfirm.
  ///
  /// In en, this message translates to:
  /// **'Delete'**
  String get playlistDeleteConfirm;

  /// No description provided for @playlistRemovedOne.
  ///
  /// In en, this message translates to:
  /// **'Removed “{title}” from playlist.'**
  String playlistRemovedOne(String title);

  /// No description provided for @playlistUndo.
  ///
  /// In en, this message translates to:
  /// **'Undo'**
  String get playlistUndo;

  /// No description provided for @playlistRemoveOneQuestion.
  ///
  /// In en, this message translates to:
  /// **'Remove “{title}” from this playlist?'**
  String playlistRemoveOneQuestion(String title);

  /// No description provided for @playlistRemoveManyQuestion.
  ///
  /// In en, this message translates to:
  /// **'Remove {count} songs from this playlist?'**
  String playlistRemoveManyQuestion(int count);

  /// No description provided for @playlistRemoveConfirm.
  ///
  /// In en, this message translates to:
  /// **'Remove'**
  String get playlistRemoveConfirm;

  /// No description provided for @playlistRemovedSingle.
  ///
  /// In en, this message translates to:
  /// **'Removed 1 song from playlist.'**
  String get playlistRemovedSingle;

  /// No description provided for @playlistRemovedMany.
  ///
  /// In en, this message translates to:
  /// **'Removed {count} songs from playlist.'**
  String playlistRemovedMany(int count);

  /// No description provided for @playlistNew.
  ///
  /// In en, this message translates to:
  /// **'New playlist'**
  String get playlistNew;

  /// No description provided for @favoritesTitle.
  ///
  /// In en, this message translates to:
  /// **'Favorites'**
  String get favoritesTitle;

  /// No description provided for @mixFavoritesDescription.
  ///
  /// In en, this message translates to:
  /// **'Tracks you’ve liked'**
  String get mixFavoritesDescription;

  /// No description provided for @mixesTitle.
  ///
  /// In en, this message translates to:
  /// **'Smart mixes'**
  String get mixesTitle;

  /// No description provided for @mixesMadeByLinthra.
  ///
  /// In en, this message translates to:
  /// **'Made by Linthra'**
  String get mixesMadeByLinthra;

  /// No description provided for @playlistsLoading.
  ///
  /// In en, this message translates to:
  /// **'Loading playlists'**
  String get playlistsLoading;

  /// No description provided for @playlistsNone.
  ///
  /// In en, this message translates to:
  /// **'No playlists yet'**
  String get playlistsNone;

  /// No description provided for @playlistsNoneSynced.
  ///
  /// In en, this message translates to:
  /// **'Create one with “New playlist”. Your server playlists appear here after you sync your library.'**
  String get playlistsNoneSynced;

  /// No description provided for @playlistsNoneLocal.
  ///
  /// In en, this message translates to:
  /// **'Create one with “New playlist”, or sign in to Jellyfin or Navidrome in Settings to import your server playlists.'**
  String get playlistsNoneLocal;

  /// No description provided for @playlistsLoadFailed.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t load your playlists'**
  String get playlistsLoadFailed;

  /// No description provided for @playlistAddManyTitle.
  ///
  /// In en, this message translates to:
  /// **'Add {count} songs to playlist'**
  String playlistAddManyTitle(int count);

  /// No description provided for @playlistsCreateToAdd.
  ///
  /// In en, this message translates to:
  /// **'Create one to start adding songs.'**
  String get playlistsCreateToAdd;

  /// No description provided for @playlistCreate.
  ///
  /// In en, this message translates to:
  /// **'Create'**
  String get playlistCreate;

  /// No description provided for @playlistRenameTitle.
  ///
  /// In en, this message translates to:
  /// **'Rename playlist'**
  String get playlistRenameTitle;

  /// No description provided for @playlistSave.
  ///
  /// In en, this message translates to:
  /// **'Save'**
  String get playlistSave;

  /// No description provided for @playlistName.
  ///
  /// In en, this message translates to:
  /// **'Name'**
  String get playlistName;

  /// No description provided for @playlistNameHint.
  ///
  /// In en, this message translates to:
  /// **'My playlist'**
  String get playlistNameHint;

  /// No description provided for @playlistDescription.
  ///
  /// In en, this message translates to:
  /// **'Description (optional)'**
  String get playlistDescription;

  /// No description provided for @playlistSyncWith.
  ///
  /// In en, this message translates to:
  /// **'Sync with {server}'**
  String playlistSyncWith(String server);

  /// No description provided for @playlistSyncWithHint.
  ///
  /// In en, this message translates to:
  /// **'Create this playlist on your server too.'**
  String get playlistSyncWithHint;

  /// No description provided for @playlistSyncTo.
  ///
  /// In en, this message translates to:
  /// **'Sync to'**
  String get playlistSyncTo;

  /// No description provided for @playlistDeviceOnly.
  ///
  /// In en, this message translates to:
  /// **'On this device only'**
  String get playlistDeviceOnly;

  /// No description provided for @favoritesLoading.
  ///
  /// In en, this message translates to:
  /// **'Loading favorites'**
  String get favoritesLoading;

  /// No description provided for @favoritesNone.
  ///
  /// In en, this message translates to:
  /// **'No favorites yet'**
  String get favoritesNone;

  /// No description provided for @favoritesNoneHint.
  ///
  /// In en, this message translates to:
  /// **'Use the heart on a track to add it here.'**
  String get favoritesNoneHint;

  /// No description provided for @favoritesLoadFailed.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t load your favorites'**
  String get favoritesLoadFailed;

  /// No description provided for @mixNotFound.
  ///
  /// In en, this message translates to:
  /// **'Mix not found'**
  String get mixNotFound;

  /// No description provided for @mixNoLongerAvailable.
  ///
  /// In en, this message translates to:
  /// **'This smart mix is no longer available.'**
  String get mixNoLongerAvailable;

  /// No description provided for @mixLoadingTracks.
  ///
  /// In en, this message translates to:
  /// **'Loading tracks'**
  String get mixLoadingTracks;

  /// No description provided for @mixBuildFailed.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t build this mix'**
  String get mixBuildFailed;

  /// No description provided for @mixEmpty.
  ///
  /// In en, this message translates to:
  /// **'Nothing here yet'**
  String get mixEmpty;

  /// No description provided for @mixesLoading.
  ///
  /// In en, this message translates to:
  /// **'Loading smart mixes'**
  String get mixesLoading;

  /// No description provided for @mixesBuildFailed.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t build your mixes'**
  String get mixesBuildFailed;

  /// No description provided for @playlistOnlyServerTracks.
  ///
  /// In en, this message translates to:
  /// **'Only {server} tracks can be added to {name}.'**
  String playlistOnlyServerTracks(String server, String name);

  /// No description provided for @playlistAlreadyHasOne.
  ///
  /// In en, this message translates to:
  /// **'That song\'s already in {name}.'**
  String playlistAlreadyHasOne(String name);

  /// No description provided for @playlistAlreadyHasMany.
  ///
  /// In en, this message translates to:
  /// **'Those songs are already in {name}.'**
  String playlistAlreadyHasMany(String name);

  /// No description provided for @playlistAddedOne.
  ///
  /// In en, this message translates to:
  /// **'Added to {name}.'**
  String playlistAddedOne(String name);

  /// No description provided for @playlistAddedMany.
  ///
  /// In en, this message translates to:
  /// **'Added {count} songs to {name}.'**
  String playlistAddedMany(int count, String name);

  /// No description provided for @playlistAddedWithSkipped.
  ///
  /// In en, this message translates to:
  /// **'{base} {count} skipped (already added or not supported).'**
  String playlistAddedWithSkipped(String base, int count);

  /// No description provided for @playlistSongCount.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 song} other{{count} songs}}'**
  String playlistSongCount(int count);

  /// No description provided for @playlistSyncFailed.
  ///
  /// In en, this message translates to:
  /// **'Sync failed'**
  String get playlistSyncFailed;

  /// No description provided for @mixRecentlyAddedTitle.
  ///
  /// In en, this message translates to:
  /// **'Recently added'**
  String get mixRecentlyAddedTitle;

  /// No description provided for @mixRecentlyAddedDescription.
  ///
  /// In en, this message translates to:
  /// **'New in your library'**
  String get mixRecentlyAddedDescription;

  /// No description provided for @mixRecentlyAddedEmptyHint.
  ///
  /// In en, this message translates to:
  /// **'Add a music folder or sync a server to fill your library.'**
  String get mixRecentlyAddedEmptyHint;

  /// No description provided for @mixRecentlyPlayedTitle.
  ///
  /// In en, this message translates to:
  /// **'Recently played'**
  String get mixRecentlyPlayedTitle;

  /// No description provided for @mixRecentlyPlayedDescription.
  ///
  /// In en, this message translates to:
  /// **'Jump back in'**
  String get mixRecentlyPlayedDescription;

  /// No description provided for @mixRecentlyPlayedEmptyHint.
  ///
  /// In en, this message translates to:
  /// **'Play some music and it’ll show up here.'**
  String get mixRecentlyPlayedEmptyHint;

  /// No description provided for @mixMostPlayedTitle.
  ///
  /// In en, this message translates to:
  /// **'Most played'**
  String get mixMostPlayedTitle;

  /// No description provided for @mixMostPlayedDescription.
  ///
  /// In en, this message translates to:
  /// **'The songs you reach for'**
  String get mixMostPlayedDescription;

  /// No description provided for @mixMostPlayedEmptyHint.
  ///
  /// In en, this message translates to:
  /// **'Your most-played tracks appear here as you listen.'**
  String get mixMostPlayedEmptyHint;

  /// No description provided for @mixFavoritesTitle.
  ///
  /// In en, this message translates to:
  /// **'Favorites'**
  String get mixFavoritesTitle;

  /// No description provided for @mixFavoritesEmptyHint.
  ///
  /// In en, this message translates to:
  /// **'Use the heart on a track to add it here.'**
  String get mixFavoritesEmptyHint;

  /// No description provided for @mixDownloadedTitle.
  ///
  /// In en, this message translates to:
  /// **'Downloaded'**
  String get mixDownloadedTitle;

  /// No description provided for @mixDownloadedDescription.
  ///
  /// In en, this message translates to:
  /// **'Available offline'**
  String get mixDownloadedDescription;

  /// No description provided for @mixDownloadedEmptyHint.
  ///
  /// In en, this message translates to:
  /// **'Download tracks for offline and they’ll appear here.'**
  String get mixDownloadedEmptyHint;

  /// No description provided for @mixRandomTitle.
  ///
  /// In en, this message translates to:
  /// **'Random mix'**
  String get mixRandomTitle;

  /// No description provided for @mixRandomDescription.
  ///
  /// In en, this message translates to:
  /// **'A fresh shuffle every time'**
  String get mixRandomDescription;

  /// No description provided for @mixRandomEmptyHint.
  ///
  /// In en, this message translates to:
  /// **'Add some music and Linthra will shuffle up a mix.'**
  String get mixRandomEmptyHint;

  /// No description provided for @mixNeverPlayedTitle.
  ///
  /// In en, this message translates to:
  /// **'Never played'**
  String get mixNeverPlayedTitle;

  /// No description provided for @mixNeverPlayedDescription.
  ///
  /// In en, this message translates to:
  /// **'Hidden gems you haven’t heard yet'**
  String get mixNeverPlayedDescription;

  /// No description provided for @mixNeverPlayedEmptyHint.
  ///
  /// In en, this message translates to:
  /// **'Once you’ve heard everything, this mix will be empty.'**
  String get mixNeverPlayedEmptyHint;

  /// No description provided for @castForget.
  ///
  /// In en, this message translates to:
  /// **'Forget'**
  String get castForget;

  /// No description provided for @castForgetFailed.
  ///
  /// In en, this message translates to:
  /// **'Linthra couldn\'t forget {device}.'**
  String castForgetFailed(String device);

  /// No description provided for @castForgotten.
  ///
  /// In en, this message translates to:
  /// **'Linthra will check {device} again when it connects.'**
  String castForgotten(String device);

  /// No description provided for @castConnected.
  ///
  /// In en, this message translates to:
  /// **'Connected'**
  String get castConnected;

  /// No description provided for @castDisconnect.
  ///
  /// In en, this message translates to:
  /// **'Disconnect'**
  String get castDisconnect;

  /// No description provided for @castMoreOptions.
  ///
  /// In en, this message translates to:
  /// **'More options for {device}'**
  String castMoreOptions(String device);

  /// No description provided for @castForgetDevice.
  ///
  /// In en, this message translates to:
  /// **'Forget this device'**
  String get castForgetDevice;

  /// No description provided for @castVolume.
  ///
  /// In en, this message translates to:
  /// **'Cast volume'**
  String get castVolume;

  /// No description provided for @castNoVolumeControl.
  ///
  /// In en, this message translates to:
  /// **'This device doesn\'t support volume control from Linthra.'**
  String get castNoVolumeControl;

  /// No description provided for @castNotAvailable.
  ///
  /// In en, this message translates to:
  /// **'Cast (not available here)'**
  String get castNotAvailable;

  /// No description provided for @castNoticeSearchFailed.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t search for cast devices. Check your Wi-Fi and try again.'**
  String get castNoticeSearchFailed;

  /// No description provided for @castNoticeLocalNetworkOff.
  ///
  /// In en, this message translates to:
  /// **'Linthra needs local network access to find cast devices. Allow it when Android asks, or in Android settings under Permissions > Nearby devices.'**
  String get castNoticeLocalNetworkOff;

  /// No description provided for @castNoticeUnreachable.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t connect to this device. Make sure it\'s on and on the same Wi-Fi network.'**
  String get castNoticeUnreachable;

  /// No description provided for @castNoticeNotGenuine.
  ///
  /// In en, this message translates to:
  /// **'This device couldn\'t prove it\'s a genuine Cast device, so nothing was sent to it.'**
  String get castNoticeNotGenuine;

  /// No description provided for @castNoticeChangedDevice.
  ///
  /// In en, this message translates to:
  /// **'This isn\'t the device you cast to before under this name, so nothing was sent to it. If you replaced it, forget the device below and connect again.'**
  String get castNoticeChangedDevice;

  /// No description provided for @castNoticeCannotRemember.
  ///
  /// In en, this message translates to:
  /// **'Linthra couldn\'t check which device this is, so it didn\'t connect. Try again.'**
  String get castNoticeCannotRemember;

  /// No description provided for @castNoticeNoPlayer.
  ///
  /// In en, this message translates to:
  /// **'This device answered but couldn\'t start playing. Try again, or restart the device.'**
  String get castNoticeNoPlayer;

  /// No description provided for @castNoticeConnectionLost.
  ///
  /// In en, this message translates to:
  /// **'The connection to the cast device was lost.'**
  String get castNoticeConnectionLost;

  /// No description provided for @castNoticeStoppedElsewhere.
  ///
  /// In en, this message translates to:
  /// **'Casting was stopped from the device or another app.'**
  String get castNoticeStoppedElsewhere;

  /// No description provided for @castNoticeLocalTrack.
  ///
  /// In en, this message translates to:
  /// **'This track is a file on this device. Only tracks from Jellyfin, Navidrome or Subsonic can be cast for now.'**
  String get castNoticeLocalTrack;

  /// No description provided for @castNoticeSignInNeeded.
  ///
  /// In en, this message translates to:
  /// **'Sign in to this track\'s server again to cast it.'**
  String get castNoticeSignInNeeded;

  /// No description provided for @castNoticeTrackUnavailable.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t get this track from your server.'**
  String get castNoticeTrackUnavailable;

  /// No description provided for @castNoticeTrackNotPlayed.
  ///
  /// In en, this message translates to:
  /// **'The cast device couldn\'t play this track.'**
  String get castNoticeTrackNotPlayed;

  /// No description provided for @castPrivacy.
  ///
  /// In en, this message translates to:
  /// **'The device gets the music from Linthra, never your server\'s address or sign-in.'**
  String get castPrivacy;

  /// No description provided for @castShowDetails.
  ///
  /// In en, this message translates to:
  /// **'Show the song on the device'**
  String get castShowDetails;

  /// No description provided for @castShowDetailsHelp.
  ///
  /// In en, this message translates to:
  /// **'Sends its title, artist, album and cover, from the next song on. Google\'s player on the device can read them.'**
  String get castShowDetailsHelp;

  /// No description provided for @playerFailureSkipping.
  ///
  /// In en, this message translates to:
  /// **'{reason}, skipping to the next song'**
  String playerFailureSkipping(String reason);

  /// No description provided for @failureKindPlaybackProblem.
  ///
  /// In en, this message translates to:
  /// **'Playback problem'**
  String get failureKindPlaybackProblem;

  /// No description provided for @failureKindFileUnavailable.
  ///
  /// In en, this message translates to:
  /// **'File unavailable'**
  String get failureKindFileUnavailable;

  /// No description provided for @failureKindSignInNeeded.
  ///
  /// In en, this message translates to:
  /// **'Sign-in needed'**
  String get failureKindSignInNeeded;

  /// No description provided for @failureKindCantPlay.
  ///
  /// In en, this message translates to:
  /// **'Can\'t play this track'**
  String get failureKindCantPlay;

  /// No description provided for @failureKindEngineUnavailable.
  ///
  /// In en, this message translates to:
  /// **'Audio engine unavailable'**
  String get failureKindEngineUnavailable;

  /// No description provided for @ctrlStorageUnavailable.
  ///
  /// In en, this message translates to:
  /// **'This device has no keyring available to store it securely.'**
  String get ctrlStorageUnavailable;

  /// No description provided for @ctrlStorageLocked.
  ///
  /// In en, this message translates to:
  /// **'Unlock your keyring and try again.'**
  String get ctrlStorageLocked;

  /// No description provided for @ctrlStorageDenied.
  ///
  /// In en, this message translates to:
  /// **'Your keyring refused access to Linthra.'**
  String get ctrlStorageDenied;

  /// No description provided for @ctrlStorageUnknown.
  ///
  /// In en, this message translates to:
  /// **'Try again.'**
  String get ctrlStorageUnknown;

  /// No description provided for @ctrlLocalNetworkPermanent.
  ///
  /// In en, this message translates to:
  /// **'Local network access is off for Linthra, so it can\'t reach a server on your network. Turn it on in Android settings: Apps > Linthra > Permissions > Nearby devices.'**
  String get ctrlLocalNetworkPermanent;

  /// No description provided for @ctrlLocalNetworkNeeded.
  ///
  /// In en, this message translates to:
  /// **'Linthra needs local network access to reach a server on your network. Allow it when Android asks, or under Settings > Connections > Local network access.'**
  String get ctrlLocalNetworkNeeded;

  /// No description provided for @ctrlUrlUnparseable.
  ///
  /// In en, this message translates to:
  /// **'That doesn\'t look like a valid web address.'**
  String get ctrlUrlUnparseable;

  /// No description provided for @ctrlUrlScheme.
  ///
  /// In en, this message translates to:
  /// **'The address must start with https:// (or http:// on a local network).'**
  String get ctrlUrlScheme;

  /// No description provided for @ctrlUrlEmpty.
  ///
  /// In en, this message translates to:
  /// **'Enter your {provider} server address, e.g. {example}'**
  String ctrlUrlEmpty(String provider, String example);

  /// No description provided for @ctrlUrlEmptyGeneric.
  ///
  /// In en, this message translates to:
  /// **'Enter your server address, e.g. {example}'**
  String ctrlUrlEmptyGeneric(String example);

  /// No description provided for @ctrlUrlEmptyHost.
  ///
  /// In en, this message translates to:
  /// **'The address is missing a server name, e.g. {example}'**
  String ctrlUrlEmptyHost(String example);

  /// No description provided for @ctrlUrlInvalidPort.
  ///
  /// In en, this message translates to:
  /// **'The port must be a number from 1 to 65535, e.g. {example}'**
  String ctrlUrlInvalidPort(String example);

  /// No description provided for @ctrlListAnd.
  ///
  /// In en, this message translates to:
  /// **'{head} and {last}'**
  String ctrlListAnd(String head, String last);

  /// No description provided for @ctrlSyncTracks.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 track} other{{count} tracks}}'**
  String ctrlSyncTracks(int count);

  /// No description provided for @ctrlSyncPlaylists.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 playlist} other{{count} playlists}}'**
  String ctrlSyncPlaylists(int count);

  /// No description provided for @ctrlSyncFavorites.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 favorite} other{{count} favorites}}'**
  String ctrlSyncFavorites(int count);

  /// No description provided for @ctrlSyncPlaylistsFailed.
  ///
  /// In en, this message translates to:
  /// **'Playlists could not be loaded.'**
  String get ctrlSyncPlaylistsFailed;

  /// No description provided for @ctrlSyncFavoritesFailed.
  ///
  /// In en, this message translates to:
  /// **'Favorites could not be synced.'**
  String get ctrlSyncFavoritesFailed;

  /// No description provided for @ctrlSyncBothFailed.
  ///
  /// In en, this message translates to:
  /// **'Playlists could not be loaded and favorites could not be synced.'**
  String get ctrlSyncBothFailed;

  /// No description provided for @ctrlSyncSomeSkipped.
  ///
  /// In en, this message translates to:
  /// **'Some items could not be synced.'**
  String get ctrlSyncSomeSkipped;

  /// No description provided for @ctrlJellyfinRestoreFailed.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t restore your saved Jellyfin sign-in from this device. {remedy}'**
  String ctrlJellyfinRestoreFailed(String remedy);

  /// No description provided for @ctrlJellyfinSaveFailed.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t save your Jellyfin sign-in on this device. {remedy}'**
  String ctrlJellyfinSaveFailed(String remedy);

  /// No description provided for @ctrlJellyfinRemoveFailed.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t remove your Jellyfin sign-in from this device. {remedy}'**
  String ctrlJellyfinRemoveFailed(String remedy);

  /// No description provided for @ctrlJellyfinTested.
  ///
  /// In en, this message translates to:
  /// **'Connected to {server} (Jellyfin {version}).'**
  String ctrlJellyfinTested(String server, String version);

  /// No description provided for @ctrlConnectionStopped.
  ///
  /// In en, this message translates to:
  /// **'Disconnected. You can try again.'**
  String get ctrlConnectionStopped;

  /// No description provided for @ctrlJellyfinSignedOut.
  ///
  /// In en, this message translates to:
  /// **'Signed out. Your Jellyfin settings were cleared.'**
  String get ctrlJellyfinSignedOut;

  /// No description provided for @ctrlJellyfinSignedIn.
  ///
  /// In en, this message translates to:
  /// **'Signed in as {who}.'**
  String ctrlJellyfinSignedIn(String who);

  /// No description provided for @ctrlJellyfinSignedInOn.
  ///
  /// In en, this message translates to:
  /// **'Signed in as {who} on {server}.'**
  String ctrlJellyfinSignedInOn(String who, String server);

  /// No description provided for @ctrlSignedInYou.
  ///
  /// In en, this message translates to:
  /// **'you'**
  String get ctrlSignedInYou;

  /// No description provided for @ctrlJellyfinNotReachable.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t reach the server. Check the address and that you\'re online. If your server is behind Cloudflare, make sure the tunnel is running.'**
  String get ctrlJellyfinNotReachable;

  /// No description provided for @ctrlJellyfinUnauthorized.
  ///
  /// In en, this message translates to:
  /// **'Your username or password was not accepted by the server.'**
  String get ctrlJellyfinUnauthorized;

  /// No description provided for @ctrlJellyfinUsernameMissing.
  ///
  /// In en, this message translates to:
  /// **'Enter your Jellyfin username.'**
  String get ctrlJellyfinUsernameMissing;

  /// No description provided for @ctrlJellyfinNotJellyfin.
  ///
  /// In en, this message translates to:
  /// **'That address responded, but it doesn\'t look like a Jellyfin server. Double-check the URL - if you use Cloudflare, confirm the domain points to your Jellyfin instance.'**
  String get ctrlJellyfinNotJellyfin;

  /// No description provided for @ctrlJellyfinServerError.
  ///
  /// In en, this message translates to:
  /// **'The Jellyfin server reported an error (HTTP {status}). Try again in a moment.'**
  String ctrlJellyfinServerError(int status);

  /// No description provided for @ctrlJellyfinWebPage.
  ///
  /// In en, this message translates to:
  /// **'Your server returned a web page instead of audio. Check your Cloudflare/Jellyfin access.'**
  String get ctrlJellyfinWebPage;

  /// No description provided for @ctrlJellyfinNotAudio.
  ///
  /// In en, this message translates to:
  /// **'Jellyfin didn\'t return an audio stream for this track.'**
  String get ctrlJellyfinNotAudio;

  /// No description provided for @ctrlJellyfinStreamUnavailable.
  ///
  /// In en, this message translates to:
  /// **'This track isn\'t available to stream from your server right now. It may have been moved or removed.'**
  String get ctrlJellyfinStreamUnavailable;

  /// No description provided for @ctrlJellyfinUnsupported.
  ///
  /// In en, this message translates to:
  /// **'Your Jellyfin server returned a response Linthra could not use. It may be running an unsupported version.'**
  String get ctrlJellyfinUnsupported;

  /// No description provided for @ctrlJellyfinUnsupportedStatus.
  ///
  /// In en, this message translates to:
  /// **'Your Jellyfin server returned a response Linthra could not use (HTTP {status}). It may be running an unsupported version.'**
  String ctrlJellyfinUnsupportedStatus(int status);

  /// No description provided for @ctrlJellyfinUnexpected.
  ///
  /// In en, this message translates to:
  /// **'Unexpected response from the server (HTTP {status}).'**
  String ctrlJellyfinUnexpected(int status);

  /// No description provided for @ctrlJellyfinSyncConnectFirst.
  ///
  /// In en, this message translates to:
  /// **'Connect to your Jellyfin server in Settings before syncing.'**
  String get ctrlJellyfinSyncConnectFirst;

  /// No description provided for @ctrlJellyfinSyncSaveFailed.
  ///
  /// In en, this message translates to:
  /// **'Something went wrong saving your Jellyfin library. Please try again.'**
  String get ctrlJellyfinSyncSaveFailed;

  /// No description provided for @ctrlJellyfinSyncing.
  ///
  /// In en, this message translates to:
  /// **'Syncing your Jellyfin library…'**
  String get ctrlJellyfinSyncing;

  /// No description provided for @ctrlJellyfinSyncEmpty.
  ///
  /// In en, this message translates to:
  /// **'Your Jellyfin library looks empty - nothing to sync yet.'**
  String get ctrlJellyfinSyncEmpty;

  /// No description provided for @ctrlJellyfinSynced.
  ///
  /// In en, this message translates to:
  /// **'Synced {parts} from your Jellyfin library.'**
  String ctrlJellyfinSynced(String parts);

  /// No description provided for @ctrlJellyfinSkippedAll.
  ///
  /// In en, this message translates to:
  /// **'Some items in your Jellyfin library could not be synced.'**
  String get ctrlJellyfinSkippedAll;

  /// No description provided for @ctrlJellyfinSyncUnreachable.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t reach your Jellyfin server. Check your connection and that the server is online.'**
  String get ctrlJellyfinSyncUnreachable;

  /// No description provided for @ctrlJellyfinSyncSignIn.
  ///
  /// In en, this message translates to:
  /// **'Your Jellyfin session has expired. Sign out and sign in again to refresh it.'**
  String get ctrlJellyfinSyncSignIn;

  /// No description provided for @ctrlJellyfinSyncPartial.
  ///
  /// In en, this message translates to:
  /// **'Your server is connected, but the library could not be fully synced just now. Your existing music is still here - try again in a moment.'**
  String get ctrlJellyfinSyncPartial;

  /// No description provided for @ctrlJellyfinSyncRetry.
  ///
  /// In en, this message translates to:
  /// **'Your Jellyfin server reported an error. Try again in a moment.'**
  String get ctrlJellyfinSyncRetry;

  /// No description provided for @ctrlSubsonicRestoreFailed.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t restore your saved Navidrome/Subsonic sign-in from this device. {remedy}'**
  String ctrlSubsonicRestoreFailed(String remedy);

  /// No description provided for @ctrlSubsonicSaveFailed.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t save your Navidrome/Subsonic sign-in on this device. {remedy}'**
  String ctrlSubsonicSaveFailed(String remedy);

  /// No description provided for @ctrlSubsonicRemoveFailed.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t remove your Navidrome/Subsonic sign-in from this device. {remedy}'**
  String ctrlSubsonicRemoveFailed(String remedy);

  /// No description provided for @ctrlSubsonicTested.
  ///
  /// In en, this message translates to:
  /// **'Connected to {product}.'**
  String ctrlSubsonicTested(String product);

  /// No description provided for @ctrlSubsonicTestedVersion.
  ///
  /// In en, this message translates to:
  /// **'Connected to {product} {version}.'**
  String ctrlSubsonicTestedVersion(String product, String version);

  /// No description provided for @ctrlSubsonicSignedOut.
  ///
  /// In en, this message translates to:
  /// **'Signed out. Your Subsonic settings were cleared.'**
  String get ctrlSubsonicSignedOut;

  /// No description provided for @ctrlSubsonicSignedIn.
  ///
  /// In en, this message translates to:
  /// **'Signed in as {who}.'**
  String ctrlSubsonicSignedIn(String who);

  /// No description provided for @ctrlSubsonicSignedInOn.
  ///
  /// In en, this message translates to:
  /// **'Signed in as {who} on {server}.'**
  String ctrlSubsonicSignedInOn(String who, String server);

  /// No description provided for @ctrlSubsonicNotReachable.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t reach the server. Check the address and that you\'re online. If your server is behind a reverse proxy or Cloudflare, make sure it is running.'**
  String get ctrlSubsonicNotReachable;

  /// No description provided for @ctrlSubsonicCleartext.
  ///
  /// In en, this message translates to:
  /// **'The insecure http:// connection to your server was blocked. Use an https:// address, or allow cleartext (http) access for a server on your local network.'**
  String get ctrlSubsonicCleartext;

  /// No description provided for @ctrlSubsonicLegacyHttps.
  ///
  /// In en, this message translates to:
  /// **'Legacy sign-in sends your password with every request, so it only works with an https:// address.'**
  String get ctrlSubsonicLegacyHttps;

  /// No description provided for @ctrlSubsonicRedirect.
  ///
  /// In en, this message translates to:
  /// **'Your server redirected the request. With legacy sign-in, Linthra only sends your password to the exact address you entered, so sign in with the address your server redirects to.'**
  String get ctrlSubsonicRedirect;

  /// No description provided for @ctrlSubsonicInsecure.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t verify your server\'s security certificate. If it uses a self-signed certificate, put it behind a reverse proxy with a trusted certificate, or use http:// on a trusted local network.'**
  String get ctrlSubsonicInsecure;

  /// No description provided for @ctrlSubsonicUnauthorized.
  ///
  /// In en, this message translates to:
  /// **'Your username or password was not accepted by the server.'**
  String get ctrlSubsonicUnauthorized;

  /// No description provided for @ctrlSubsonicUsernameMissing.
  ///
  /// In en, this message translates to:
  /// **'Enter your username.'**
  String get ctrlSubsonicUsernameMissing;

  /// No description provided for @ctrlSubsonicPasswordMissing.
  ///
  /// In en, this message translates to:
  /// **'Enter your password.'**
  String get ctrlSubsonicPasswordMissing;

  /// No description provided for @ctrlSubsonicNotSubsonic.
  ///
  /// In en, this message translates to:
  /// **'That address responded, but it doesn\'t look like a Subsonic-compatible server (such as Navidrome). Double-check the URL - point it at the server root, not a sub-page.'**
  String get ctrlSubsonicNotSubsonic;

  /// No description provided for @ctrlSubsonicServerError.
  ///
  /// In en, this message translates to:
  /// **'Your music server reported an error. Try again in a moment.'**
  String get ctrlSubsonicServerError;

  /// No description provided for @ctrlSubsonicServerErrorStatus.
  ///
  /// In en, this message translates to:
  /// **'Your music server reported an error (HTTP {status}). Try again in a moment.'**
  String ctrlSubsonicServerErrorStatus(int status);

  /// No description provided for @ctrlSubsonicStreamUnavailable.
  ///
  /// In en, this message translates to:
  /// **'This track isn\'t available from your server right now. It may have been moved or removed.'**
  String get ctrlSubsonicStreamUnavailable;

  /// No description provided for @ctrlSubsonicUnsupported.
  ///
  /// In en, this message translates to:
  /// **'Your music server returned a response Linthra could not use. It may be running an unsupported version.'**
  String get ctrlSubsonicUnsupported;

  /// No description provided for @ctrlSubsonicUnsupportedStatus.
  ///
  /// In en, this message translates to:
  /// **'Your music server returned a response Linthra could not use (HTTP {status}). It may be running an unsupported version.'**
  String ctrlSubsonicUnsupportedStatus(int status);

  /// No description provided for @ctrlSubsonicPlaylistTooLarge.
  ///
  /// In en, this message translates to:
  /// **'This playlist has too many songs to send to your server in one request: the server, or a proxy in front of it, turned it down as too large (HTTP 413). Raise the proxy\'s request size limit.'**
  String get ctrlSubsonicPlaylistTooLarge;

  /// No description provided for @ctrlSubsonicPlaylistTooLong.
  ///
  /// In en, this message translates to:
  /// **'This playlist has too many songs to send to your server in one request: the server, or a proxy in front of it, turned it down as too long (HTTP {status}). Raise the proxy\'s URL length limit, or use a server version that supports OpenSubsonic form posts.'**
  String ctrlSubsonicPlaylistTooLong(int status);

  /// No description provided for @ctrlSubsonicSyncConnectFirst.
  ///
  /// In en, this message translates to:
  /// **'Connect to your Subsonic/Navidrome server in Settings before syncing.'**
  String get ctrlSubsonicSyncConnectFirst;

  /// No description provided for @ctrlSubsonicSyncSaveFailed.
  ///
  /// In en, this message translates to:
  /// **'Something went wrong saving your library. Please try again.'**
  String get ctrlSubsonicSyncSaveFailed;

  /// No description provided for @ctrlSubsonicSavedKept.
  ///
  /// In en, this message translates to:
  /// **'{message} {saved, plural, =1{1 track was} other{{saved} tracks were}} saved.'**
  String ctrlSubsonicSavedKept(String message, int saved);

  /// No description provided for @ctrlSubsonicSavedRetry.
  ///
  /// In en, this message translates to:
  /// **'{message} {saved, plural, =1{1 track was} other{{saved} tracks were}} saved; Linthra will try again when you come back to the app.'**
  String ctrlSubsonicSavedRetry(String message, int saved);

  /// No description provided for @ctrlSubsonicSyncing.
  ///
  /// In en, this message translates to:
  /// **'Syncing your library…'**
  String get ctrlSubsonicSyncing;

  /// No description provided for @ctrlSubsonicSyncEmpty.
  ///
  /// In en, this message translates to:
  /// **'Your library looks empty - nothing to sync yet.'**
  String get ctrlSubsonicSyncEmpty;

  /// No description provided for @ctrlSubsonicSyncedLibrary.
  ///
  /// In en, this message translates to:
  /// **'Synced your library.'**
  String get ctrlSubsonicSyncedLibrary;

  /// No description provided for @ctrlSubsonicSynced.
  ///
  /// In en, this message translates to:
  /// **'Synced {parts}.'**
  String ctrlSubsonicSynced(String parts);

  /// No description provided for @ctrlSubsonicUnreadAlbums.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 album couldn\'t be read, so nothing was removed this time. Sync again to retry it.} other{{count} albums couldn\'t be read, so nothing was removed this time. Sync again to retry them.}}'**
  String ctrlSubsonicUnreadAlbums(int count);

  /// No description provided for @ctrlSubsonicIncomplete.
  ///
  /// In en, this message translates to:
  /// **'Linthra couldn\'t confirm it read your whole library, so nothing was removed this time.'**
  String get ctrlSubsonicIncomplete;

  /// No description provided for @ctrlSubsonicSomeFailed.
  ///
  /// In en, this message translates to:
  /// **'Some items could not be synced ({failures}).'**
  String ctrlSubsonicSomeFailed(String failures);

  /// No description provided for @ctrlSubsonicPlaylistsPart.
  ///
  /// In en, this message translates to:
  /// **'playlists could not be loaded'**
  String get ctrlSubsonicPlaylistsPart;

  /// No description provided for @ctrlSubsonicFavoritesPart.
  ///
  /// In en, this message translates to:
  /// **'favorites could not be synced'**
  String get ctrlSubsonicFavoritesPart;

  /// No description provided for @ctrlSubsonicSyncUnreachable.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t reach your music server. Check your connection and that the server is online.'**
  String get ctrlSubsonicSyncUnreachable;

  /// No description provided for @ctrlSubsonicSyncRejected.
  ///
  /// In en, this message translates to:
  /// **'Your session was rejected. Sign out and sign in again to refresh it.'**
  String get ctrlSubsonicSyncRejected;

  /// No description provided for @ctrlSubsonicSyncNotSubsonic.
  ///
  /// In en, this message translates to:
  /// **'That server didn\'t respond like Subsonic. Double-check the server address in Settings.'**
  String get ctrlSubsonicSyncNotSubsonic;

  /// No description provided for @ctrlPlexRestoreFailed.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t restore your saved Plex connection from this device. {remedy} If you use Plex, connect again below.'**
  String ctrlPlexRestoreFailed(String remedy);

  /// No description provided for @ctrlPlexTested.
  ///
  /// In en, this message translates to:
  /// **'Found your Plex Media Server and it accepted the token.'**
  String get ctrlPlexTested;

  /// No description provided for @ctrlPlexTestedVersion.
  ///
  /// In en, this message translates to:
  /// **'Found your Plex Media Server ({version}) and it accepted the token.'**
  String ctrlPlexTestedVersion(String version);

  /// No description provided for @ctrlPlexContacting.
  ///
  /// In en, this message translates to:
  /// **'Contacting plex.tv…'**
  String get ctrlPlexContacting;

  /// No description provided for @ctrlPlexApprove.
  ///
  /// In en, this message translates to:
  /// **'Approve Linthra on the Plex sign-in page that just opened, then come back here.'**
  String get ctrlPlexApprove;

  /// No description provided for @ctrlPlexFindingUsers.
  ///
  /// In en, this message translates to:
  /// **'Signed in. Finding your Plex users…'**
  String get ctrlPlexFindingUsers;

  /// No description provided for @ctrlPlexFindingServers.
  ///
  /// In en, this message translates to:
  /// **'Finding your Plex Media Servers…'**
  String get ctrlPlexFindingServers;

  /// No description provided for @ctrlPlexSwitching.
  ///
  /// In en, this message translates to:
  /// **'Switching to {who}…'**
  String ctrlPlexSwitching(String who);

  /// No description provided for @ctrlPlexYourUser.
  ///
  /// In en, this message translates to:
  /// **'your Plex user'**
  String get ctrlPlexYourUser;

  /// No description provided for @ctrlPlexUserFallback.
  ///
  /// In en, this message translates to:
  /// **'Plex user'**
  String get ctrlPlexUserFallback;

  /// No description provided for @ctrlPlexPinRejected.
  ///
  /// In en, this message translates to:
  /// **'That PIN wasn\'t accepted. Check it and try again.'**
  String get ctrlPlexPinRejected;

  /// No description provided for @ctrlPlexConnectingTo.
  ///
  /// In en, this message translates to:
  /// **'Connecting to {server}…'**
  String ctrlPlexConnectingTo(String server);

  /// No description provided for @ctrlPlexYourServer.
  ///
  /// In en, this message translates to:
  /// **'your Plex server'**
  String get ctrlPlexYourServer;

  /// No description provided for @ctrlPlexSessionSaveFailed.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t save your Plex session on this device. {remedy}'**
  String ctrlPlexSessionSaveFailed(String remedy);

  /// No description provided for @ctrlPlexSelectionSaveFailed.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t save your library selection. {remedy}'**
  String ctrlPlexSelectionSaveFailed(String remedy);

  /// No description provided for @ctrlPlexRemoveFailed.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t remove your Plex session from this device. {remedy}'**
  String ctrlPlexRemoveFailed(String remedy);

  /// No description provided for @ctrlPlexDisconnectedAll.
  ///
  /// In en, this message translates to:
  /// **'Disconnected. Your Plex session and synced Plex tracks were removed from this device.'**
  String get ctrlPlexDisconnectedAll;

  /// No description provided for @ctrlPlexDisconnected.
  ///
  /// In en, this message translates to:
  /// **'Disconnected. Your Plex session was removed from this device.'**
  String get ctrlPlexDisconnected;

  /// No description provided for @ctrlPlexConnected.
  ///
  /// In en, this message translates to:
  /// **'Connected to {where}.'**
  String ctrlPlexConnected(String where);

  /// No description provided for @ctrlPlexConnectedVersion.
  ///
  /// In en, this message translates to:
  /// **'Connected to {where} (Plex Media Server {version}).'**
  String ctrlPlexConnectedVersion(String where, String version);

  /// No description provided for @ctrlPlexNotReachable.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t reach your Plex server. Check the address and that you\'re online. If your server is behind a reverse proxy or tunnel, make sure it is running.'**
  String get ctrlPlexNotReachable;

  /// No description provided for @ctrlPlexUnauthorized.
  ///
  /// In en, this message translates to:
  /// **'Your Plex token was not accepted by the server. Check that the token is correct and still valid.'**
  String get ctrlPlexUnauthorized;

  /// No description provided for @ctrlPlexNotPlex.
  ///
  /// In en, this message translates to:
  /// **'That address responded, but it doesn\'t look like a Plex Media Server. Double-check the URL - point it at the server root (Plex normally listens on port 32400).'**
  String get ctrlPlexNotPlex;

  /// No description provided for @ctrlPlexServerError.
  ///
  /// In en, this message translates to:
  /// **'Your Plex server reported an error (HTTP {status}). Try again in a moment.'**
  String ctrlPlexServerError(int status);

  /// No description provided for @ctrlPlexNotFound.
  ///
  /// In en, this message translates to:
  /// **'This item isn\'t available from your Plex server right now. It may have been moved or removed.'**
  String get ctrlPlexNotFound;

  /// No description provided for @ctrlPlexUnsupported.
  ///
  /// In en, this message translates to:
  /// **'Your Plex server returned a response Linthra could not use. It may be running an unsupported version.'**
  String get ctrlPlexUnsupported;

  /// No description provided for @ctrlPlexUnsupportedStatus.
  ///
  /// In en, this message translates to:
  /// **'Your Plex server returned a response Linthra could not use (HTTP {status}). It may be running an unsupported version.'**
  String ctrlPlexUnsupportedStatus(int status);

  /// No description provided for @ctrlPlexUnexpected.
  ///
  /// In en, this message translates to:
  /// **'Unexpected response from your Plex server (HTTP {status}).'**
  String ctrlPlexUnexpected(int status);

  /// No description provided for @ctrlPlexTvUnreachable.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t reach plex.tv to sign you in. Check that you\'re online, then try again.'**
  String get ctrlPlexTvUnreachable;

  /// No description provided for @ctrlPlexTvError.
  ///
  /// In en, this message translates to:
  /// **'plex.tv reported an error (HTTP {status}). Try again in a moment.'**
  String ctrlPlexTvError(int status);

  /// No description provided for @ctrlPlexTvUnexpected.
  ///
  /// In en, this message translates to:
  /// **'plex.tv returned a response Linthra could not use. Try again in a moment.'**
  String get ctrlPlexTvUnexpected;

  /// No description provided for @ctrlPlexTvUnexpectedStatus.
  ///
  /// In en, this message translates to:
  /// **'plex.tv returned a response Linthra could not use (HTTP {status}). Try again in a moment.'**
  String ctrlPlexTvUnexpectedStatus(int status);

  /// No description provided for @ctrlPlexSignInExpired.
  ///
  /// In en, this message translates to:
  /// **'Your Plex sign-in expired before it finished. Choose \"Connect with Plex\" to try again.'**
  String get ctrlPlexSignInExpired;

  /// No description provided for @ctrlPlexSignInRejected.
  ///
  /// In en, this message translates to:
  /// **'plex.tv didn\'t accept the sign-in request. Try connecting again.'**
  String get ctrlPlexSignInRejected;

  /// No description provided for @ctrlPlexServerUnreachable.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t reach your Plex server at any of its addresses. Make sure it\'s online and reachable from this device, then try again.'**
  String get ctrlPlexServerUnreachable;

  /// No description provided for @ctrlPlexBrowserUnavailable.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t open the Plex sign-in page in a browser on this device. Try again, or use manual setup below.'**
  String get ctrlPlexBrowserUnavailable;

  /// No description provided for @ctrlPlexTokenMissing.
  ///
  /// In en, this message translates to:
  /// **'Enter your Plex token.'**
  String get ctrlPlexTokenMissing;

  /// No description provided for @ctrlPlexSyncConnectFirst.
  ///
  /// In en, this message translates to:
  /// **'Connect to your Plex server in Settings before syncing.'**
  String get ctrlPlexSyncConnectFirst;

  /// No description provided for @ctrlPlexSyncSaveFailed.
  ///
  /// In en, this message translates to:
  /// **'Something went wrong saving your Plex library. Please try again.'**
  String get ctrlPlexSyncSaveFailed;

  /// No description provided for @ctrlPlexSyncNoLibraries.
  ///
  /// In en, this message translates to:
  /// **'No music libraries are selected - choose at least one above to sync its music.'**
  String get ctrlPlexSyncNoLibraries;

  /// No description provided for @ctrlPlexSyncNoTracks.
  ///
  /// In en, this message translates to:
  /// **'Your selected libraries have no tracks yet - nothing to sync.'**
  String get ctrlPlexSyncNoTracks;

  /// No description provided for @ctrlPlexSyncUpToDate.
  ///
  /// In en, this message translates to:
  /// **'Your Plex library is already up to date ({tracks}).'**
  String ctrlPlexSyncUpToDate(String tracks);

  /// No description provided for @ctrlPlexSynced.
  ///
  /// In en, this message translates to:
  /// **'Synced {tracks} from your Plex libraries.'**
  String ctrlPlexSynced(String tracks);

  /// No description provided for @ctrlPlexSyncUnreachable.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t reach your Plex server. Check your connection and that the server is online.'**
  String get ctrlPlexSyncUnreachable;

  /// No description provided for @ctrlPlexSyncRejected.
  ///
  /// In en, this message translates to:
  /// **'Your Plex session was rejected by the server. Disconnect and connect again with a new token.'**
  String get ctrlPlexSyncRejected;

  /// No description provided for @ctrlPlexSyncNotPlex.
  ///
  /// In en, this message translates to:
  /// **'That server didn\'t respond like a Plex Media Server. Double-check the server address in Settings.'**
  String get ctrlPlexSyncNotPlex;

  /// No description provided for @ctrlPlexSyncServerError.
  ///
  /// In en, this message translates to:
  /// **'Your Plex server reported an error. Try again in a moment.'**
  String get ctrlPlexSyncServerError;

  /// No description provided for @ctrlPlexSyncSectionMissing.
  ///
  /// In en, this message translates to:
  /// **'A selected library wasn\'t found on your Plex server. Refresh your music libraries in Settings, then sync again.'**
  String get ctrlPlexSyncSectionMissing;

  /// No description provided for @ctrlPlexScanning.
  ///
  /// In en, this message translates to:
  /// **'Scanning your Plex libraries…'**
  String get ctrlPlexScanning;

  /// No description provided for @ctrlPlexSaving.
  ///
  /// In en, this message translates to:
  /// **'Saving your Plex libraries…'**
  String get ctrlPlexSaving;

  /// No description provided for @ctrlAbsRestoreFailed.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t restore your saved Audiobookshelf sign-in from this device. {remedy}'**
  String ctrlAbsRestoreFailed(String remedy);

  /// No description provided for @ctrlAbsSaveFailed.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t save your Audiobookshelf sign-in on this device. {remedy}'**
  String ctrlAbsSaveFailed(String remedy);

  /// No description provided for @ctrlAbsRenewSaveFailed.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t save your renewed Audiobookshelf sign-in on this device, so you may have to sign in again after restarting Linthra. {remedy}'**
  String ctrlAbsRenewSaveFailed(String remedy);

  /// No description provided for @ctrlAbsRemoveFailed.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t remove your Audiobookshelf sign-in from this device. {remedy}'**
  String ctrlAbsRemoveFailed(String remedy);

  /// No description provided for @ctrlAbsSignedOut.
  ///
  /// In en, this message translates to:
  /// **'Signed out. Your Audiobookshelf settings were cleared.'**
  String get ctrlAbsSignedOut;

  /// No description provided for @ctrlAbsSignedIn.
  ///
  /// In en, this message translates to:
  /// **'Signed in to Audiobookshelf.'**
  String get ctrlAbsSignedIn;

  /// No description provided for @ctrlAbsSignedInAs.
  ///
  /// In en, this message translates to:
  /// **'Signed in as {who}.'**
  String ctrlAbsSignedInAs(String who);

  /// No description provided for @ctrlAbsReached.
  ///
  /// In en, this message translates to:
  /// **'Reached an Audiobookshelf server. Sign in to continue.'**
  String get ctrlAbsReached;

  /// No description provided for @ctrlAbsReachedVersion.
  ///
  /// In en, this message translates to:
  /// **'Reached Audiobookshelf {version}. Sign in to continue.'**
  String ctrlAbsReachedVersion(String version);

  /// No description provided for @ctrlAbsNotReachable.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t reach the server. Check the address and that you\'re online.'**
  String get ctrlAbsNotReachable;

  /// No description provided for @ctrlAbsUnauthorized.
  ///
  /// In en, this message translates to:
  /// **'Your username or password was not accepted by the server.'**
  String get ctrlAbsUnauthorized;

  /// No description provided for @ctrlAbsUsernameMissing.
  ///
  /// In en, this message translates to:
  /// **'Enter your Audiobookshelf username.'**
  String get ctrlAbsUsernameMissing;

  /// No description provided for @ctrlAbsSessionExpired.
  ///
  /// In en, this message translates to:
  /// **'Your Audiobookshelf sign-in is no longer valid. Sign out in Settings, then sign in again to keep browsing.'**
  String get ctrlAbsSessionExpired;

  /// No description provided for @ctrlAbsNotAbs.
  ///
  /// In en, this message translates to:
  /// **'That address responded, but it doesn\'t look like an Audiobookshelf server. Double-check the URL.'**
  String get ctrlAbsNotAbs;

  /// No description provided for @ctrlAbsServerError.
  ///
  /// In en, this message translates to:
  /// **'The Audiobookshelf server reported an error (HTTP {status}). Try again in a moment.'**
  String ctrlAbsServerError(int status);

  /// No description provided for @ctrlAbsUnsupported.
  ///
  /// In en, this message translates to:
  /// **'Your Audiobookshelf server returned a response Linthra could not use. It may be running an unsupported version.'**
  String get ctrlAbsUnsupported;

  /// No description provided for @commonDetails.
  ///
  /// In en, this message translates to:
  /// **'Details'**
  String get commonDetails;

  /// No description provided for @lyricsPlayFromLine.
  ///
  /// In en, this message translates to:
  /// **'Play from this line'**
  String get lyricsPlayFromLine;

  /// No description provided for @queueSaveAsPlaylist.
  ///
  /// In en, this message translates to:
  /// **'Save queue as playlist'**
  String get queueSaveAsPlaylist;

  /// No description provided for @queueClear.
  ///
  /// In en, this message translates to:
  /// **'Clear'**
  String get queueClear;

  /// No description provided for @queueClose.
  ///
  /// In en, this message translates to:
  /// **'Close queue'**
  String get queueClose;

  /// No description provided for @queuePreviouslyPlayed.
  ///
  /// In en, this message translates to:
  /// **'Previously played'**
  String get queuePreviouslyPlayed;

  /// No description provided for @queueNowPlaying.
  ///
  /// In en, this message translates to:
  /// **'Now playing'**
  String get queueNowPlaying;

  /// No description provided for @queueUpNext.
  ///
  /// In en, this message translates to:
  /// **'Up next'**
  String get queueUpNext;

  /// No description provided for @mediaSongs.
  ///
  /// In en, this message translates to:
  /// **'Songs'**
  String get mediaSongs;

  /// No description provided for @mediaAlbums.
  ///
  /// In en, this message translates to:
  /// **'Albums'**
  String get mediaAlbums;

  /// No description provided for @mediaArtists.
  ///
  /// In en, this message translates to:
  /// **'Artists'**
  String get mediaArtists;

  /// No description provided for @mediaPlaylists.
  ///
  /// In en, this message translates to:
  /// **'Playlists'**
  String get mediaPlaylists;

  /// No description provided for @mediaFavorites.
  ///
  /// In en, this message translates to:
  /// **'Favorites'**
  String get mediaFavorites;

  /// No description provided for @mediaOffline.
  ///
  /// In en, this message translates to:
  /// **'Offline'**
  String get mediaOffline;

  /// No description provided for @mediaQueue.
  ///
  /// In en, this message translates to:
  /// **'Queue'**
  String get mediaQueue;

  /// No description provided for @mediaSyncFirst.
  ///
  /// In en, this message translates to:
  /// **'Sync your library first'**
  String get mediaSyncFirst;

  /// No description provided for @mediaNoAlbums.
  ///
  /// In en, this message translates to:
  /// **'No albums yet'**
  String get mediaNoAlbums;

  /// No description provided for @mediaNoArtists.
  ///
  /// In en, this message translates to:
  /// **'No artists yet'**
  String get mediaNoArtists;

  /// No description provided for @mediaNoPlaylists.
  ///
  /// In en, this message translates to:
  /// **'No playlists yet'**
  String get mediaNoPlaylists;

  /// No description provided for @mediaNoFavorites.
  ///
  /// In en, this message translates to:
  /// **'No favorites yet'**
  String get mediaNoFavorites;

  /// No description provided for @mediaNoOffline.
  ///
  /// In en, this message translates to:
  /// **'No offline tracks yet'**
  String get mediaNoOffline;

  /// No description provided for @mediaTrackCount.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 track} other{{count} tracks}}'**
  String mediaTrackCount(int count);

  /// No description provided for @mediaSongCount.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 song} other{{count} songs}}'**
  String mediaSongCount(int count);

  /// No description provided for @mediaAlbumCount.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 album} other{{count} albums}}'**
  String mediaAlbumCount(int count);

  /// No description provided for @mediaShuffleAction.
  ///
  /// In en, this message translates to:
  /// **'Shuffle'**
  String get mediaShuffleAction;

  /// No description provided for @mediaFavoriteAction.
  ///
  /// In en, this message translates to:
  /// **'Favorite'**
  String get mediaFavoriteAction;

  /// No description provided for @mediaPlaybackChannel.
  ///
  /// In en, this message translates to:
  /// **'Linthra playback'**
  String get mediaPlaybackChannel;

  /// No description provided for @queueRecentlyPlayed.
  ///
  /// In en, this message translates to:
  /// **'Recently played'**
  String get queueRecentlyPlayed;

  /// No description provided for @playlistSavedSongs.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{Saved 1 song to “{playlist}”.} other{Saved {count} songs to “{playlist}”.}}'**
  String playlistSavedSongs(int count, String playlist);

  /// No description provided for @queuePlayedToEnd.
  ///
  /// In en, this message translates to:
  /// **'Played to the end'**
  String get queuePlayedToEnd;

  /// No description provided for @queueSkipped.
  ///
  /// In en, this message translates to:
  /// **'Skipped'**
  String get queueSkipped;

  /// No description provided for @queueHistoryNote.
  ///
  /// In en, this message translates to:
  /// **'The last {count} tracks of this session. Nothing is saved to disk.'**
  String queueHistoryNote(int count);

  /// No description provided for @queueRemove.
  ///
  /// In en, this message translates to:
  /// **'Remove from queue'**
  String get queueRemove;

  /// No description provided for @queueEmptyUpNext.
  ///
  /// In en, this message translates to:
  /// **'Nothing up next. Use “Play next” or “Add to queue” from any song.'**
  String get queueEmptyUpNext;

  /// No description provided for @queueEmptyMessage.
  ///
  /// In en, this message translates to:
  /// **'Pick a track to start a queue.'**
  String get queueEmptyMessage;

  /// No description provided for @unsavedPlaylistSongs.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t save the songs for “{playlist}”. Check that your device has free storage, then try again.'**
  String unsavedPlaylistSongs(String playlist);

  /// No description provided for @unsavedFavorite.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t save that favorite. Check that your device has free storage, then try again.'**
  String get unsavedFavorite;

  /// No description provided for @unsavedPlaylistChange.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t save that playlist change. Check that your device has free storage, then try again.'**
  String get unsavedPlaylistChange;

  /// No description provided for @unsavedPlayHistory.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t save your listening history. Check that your device has free storage, then try again.'**
  String get unsavedPlayHistory;

  /// No description provided for @unsavedLibraryAdded.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t save when your songs were added. Check that your device has free storage, then try again.'**
  String get unsavedLibraryAdded;

  /// No description provided for @unsavedTrackMoves.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t save where your moved songs went. Check that your device has free storage, then try again.'**
  String get unsavedTrackMoves;

  /// No description provided for @unsavedOtherRemovals.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{Couldn\'t save the other removal. Check that your device has free storage, then try again.} other{Couldn\'t save the other {count} removals. Check that your device has free storage, then try again.}}'**
  String unsavedOtherRemovals(int count);

  /// No description provided for @lyricsLoading.
  ///
  /// In en, this message translates to:
  /// **'Loading lyrics'**
  String get lyricsLoading;

  /// No description provided for @lyricsLoadFailed.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t load lyrics'**
  String get lyricsLoadFailed;

  /// No description provided for @commonCheckConnection.
  ///
  /// In en, this message translates to:
  /// **'Check your connection and try again.'**
  String get commonCheckConnection;

  /// No description provided for @lyricsNone.
  ///
  /// In en, this message translates to:
  /// **'No lyrics available yet.'**
  String get lyricsNone;

  /// No description provided for @lyricsNoneHint.
  ///
  /// In en, this message translates to:
  /// **'They\'ll appear here when your server has them.'**
  String get lyricsNoneHint;

  /// No description provided for @failureSource.
  ///
  /// In en, this message translates to:
  /// **'Source: {source}'**
  String failureSource(String source);

  /// No description provided for @failureWhatYouCanDo.
  ///
  /// In en, this message translates to:
  /// **'What you can do'**
  String get failureWhatYouCanDo;

  /// No description provided for @commonCopyDiagnostics.
  ///
  /// In en, this message translates to:
  /// **'Copy diagnostics'**
  String get commonCopyDiagnostics;

  /// No description provided for @failureDiagnosticsCopied.
  ///
  /// In en, this message translates to:
  /// **'Copied. Paste it into a bug report.'**
  String get failureDiagnosticsCopied;

  /// No description provided for @failureDiagnosticsCopyFailed.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t copy the diagnostics.'**
  String get failureDiagnosticsCopyFailed;

  /// No description provided for @failureDiagnosticsHint.
  ///
  /// In en, this message translates to:
  /// **'For a bug report: versions, what failed and the source\'s state. Never passwords, tokens, server addresses or file paths.'**
  String get failureDiagnosticsHint;

  /// No description provided for @sleepTimerPauseAfter.
  ///
  /// In en, this message translates to:
  /// **'Pause playback after'**
  String get sleepTimerPauseAfter;

  /// No description provided for @sleepTimerCustom.
  ///
  /// In en, this message translates to:
  /// **'Custom'**
  String get sleepTimerCustom;

  /// No description provided for @sleepTimerPausingIn.
  ///
  /// In en, this message translates to:
  /// **'Pausing playback in'**
  String get sleepTimerPausingIn;

  /// No description provided for @sleepTimerCancel.
  ///
  /// In en, this message translates to:
  /// **'Cancel timer'**
  String get sleepTimerCancel;

  /// No description provided for @sleepTimerInvalidMinutes.
  ///
  /// In en, this message translates to:
  /// **'Enter a whole number of minutes.'**
  String get sleepTimerInvalidMinutes;

  /// No description provided for @sleepTimerCustomTitle.
  ///
  /// In en, this message translates to:
  /// **'Custom sleep timer'**
  String get sleepTimerCustomTitle;

  /// No description provided for @sleepTimerMinutes.
  ///
  /// In en, this message translates to:
  /// **'Minutes'**
  String get sleepTimerMinutes;

  /// No description provided for @sleepTimerStart.
  ///
  /// In en, this message translates to:
  /// **'Start'**
  String get sleepTimerStart;

  /// No description provided for @failureDetailsSemantics.
  ///
  /// In en, this message translates to:
  /// **'Details about this problem'**
  String get failureDetailsSemantics;

  /// No description provided for @failurePlayingFrom.
  ///
  /// In en, this message translates to:
  /// **'Playing from {source}.'**
  String failurePlayingFrom(String source);

  /// No description provided for @failureTryAnotherSource.
  ///
  /// In en, this message translates to:
  /// **'Try another source'**
  String get failureTryAnotherSource;

  /// No description provided for @failureSkip.
  ///
  /// In en, this message translates to:
  /// **'Skip'**
  String get failureSkip;

  /// No description provided for @failureTryingAgain.
  ///
  /// In en, this message translates to:
  /// **'Trying again…'**
  String get failureTryingAgain;

  /// No description provided for @failureTryingAnotherSource.
  ///
  /// In en, this message translates to:
  /// **'Trying another source…'**
  String get failureTryingAnotherSource;

  /// No description provided for @failureSkipping.
  ///
  /// In en, this message translates to:
  /// **'Skipping…'**
  String get failureSkipping;

  /// No description provided for @autoSkipCountdown.
  ///
  /// In en, this message translates to:
  /// **'{seconds, plural, =0{Skipping to the next song…} =1{Skipping to the next song in 1 second.} other{Skipping to the next song in {seconds} seconds.}}'**
  String autoSkipCountdown(int seconds);

  /// No description provided for @autoSkipAnnouncement.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t play this song. {reason} Linthra will skip to the next song shortly.'**
  String autoSkipAnnouncement(String reason);

  /// No description provided for @autoSkipStay.
  ///
  /// In en, this message translates to:
  /// **'Stay on this track'**
  String get autoSkipStay;

  /// No description provided for @localMusicDeviceAlreadyAdded.
  ///
  /// In en, this message translates to:
  /// **'All music on this device is already in your library. Use Change to pick folders instead.'**
  String get localMusicDeviceAlreadyAdded;

  /// No description provided for @localMusicFolderAlreadyAdded.
  ///
  /// In en, this message translates to:
  /// **'That folder is already part of your library.'**
  String get localMusicFolderAlreadyAdded;

  /// No description provided for @localMusicFolderRemoved.
  ///
  /// In en, this message translates to:
  /// **'Folder removed. Your files were not deleted.'**
  String get localMusicFolderRemoved;

  /// No description provided for @localMusicDevicePermissionDenied.
  ///
  /// In en, this message translates to:
  /// **'Device music access was not granted. You can keep using a selected folder instead.'**
  String get localMusicDevicePermissionDenied;

  /// No description provided for @localMusicForgotten.
  ///
  /// In en, this message translates to:
  /// **'Local music forgotten. Your files were not deleted.'**
  String get localMusicForgotten;

  /// No description provided for @localMusicLibraryUpdateFailed.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t update your library, so nothing was changed. Try again.'**
  String get localMusicLibraryUpdateFailed;

  /// No description provided for @localMusicScanDevicePermission.
  ///
  /// In en, this message translates to:
  /// **'Could not scan the device music library. Check device music access in Android settings, or choose a folder instead.'**
  String get localMusicScanDevicePermission;

  /// No description provided for @localMusicScanDeviceFailed.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t read Android\'s shared music library. Try again, or choose a folder instead.'**
  String get localMusicScanDeviceFailed;

  /// No description provided for @localMusicScanAllFoldersFailed.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t read any of your music folders. Check that the drives are connected, or select them again.'**
  String get localMusicScanAllFoldersFailed;

  /// No description provided for @localMusicScanFolderFailed.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t scan that folder. Try selecting it again.'**
  String get localMusicScanFolderFailed;

  /// No description provided for @localMusicSourceDevice.
  ///
  /// In en, this message translates to:
  /// **'this device'**
  String get localMusicSourceDevice;

  /// No description provided for @localMusicSourceThisFolder.
  ///
  /// In en, this message translates to:
  /// **'this folder'**
  String get localMusicSourceThisFolder;

  /// No description provided for @localMusicSourceFolders.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 folder} other{{count} folders}}'**
  String localMusicSourceFolders(int count);

  /// No description provided for @localMusicTracksCount.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 track} other{{count} tracks}}'**
  String localMusicTracksCount(int count);

  /// No description provided for @localMusicAdded.
  ///
  /// In en, this message translates to:
  /// **'Added {tracks} from {source}.'**
  String localMusicAdded(String tracks, String source);

  /// No description provided for @localMusicAddedPartial.
  ///
  /// In en, this message translates to:
  /// **'Added {tracks} from {source}. {note}'**
  String localMusicAddedPartial(String tracks, String source, String note);

  /// No description provided for @localMusicUnavailableNote.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 folder could not be read, so their music was kept as it was.} other{{count} folders could not be read, so their music was kept as it was.}}'**
  String localMusicUnavailableNote(int count);

  /// No description provided for @localMusicNoneInMediaStore.
  ///
  /// In en, this message translates to:
  /// **'No music was found in Android MediaStore.'**
  String get localMusicNoneInMediaStore;

  /// No description provided for @localMusicNonePartial.
  ///
  /// In en, this message translates to:
  /// **'No music found in the folders Linthra could read. {note}'**
  String localMusicNonePartial(String note);

  /// No description provided for @localMusicNoneMaybeBlocked.
  ///
  /// In en, this message translates to:
  /// **'No music found. Linthra may not have access to that folder - try selecting it again.'**
  String get localMusicNoneMaybeBlocked;

  /// No description provided for @localMusicNoneInFolders.
  ///
  /// In en, this message translates to:
  /// **'No playable audio found in those folders.'**
  String get localMusicNoneInFolders;

  /// No description provided for @localMusicNoneInFolder.
  ///
  /// In en, this message translates to:
  /// **'No playable audio found in that folder.'**
  String get localMusicNoneInFolder;

  /// No description provided for @localMusicStillDevicePermission.
  ///
  /// In en, this message translates to:
  /// **'Linthra still isn\'t allowed to read this device\'s music library. Re-enable music access in Android settings, or use a folder instead.'**
  String get localMusicStillDevicePermission;

  /// No description provided for @localMusicStillDeviceFailed.
  ///
  /// In en, this message translates to:
  /// **'Linthra still couldn\'t read this device\'s music library. Try again, or use a folder instead.'**
  String get localMusicStillDeviceFailed;

  /// No description provided for @localMusicStillMissing.
  ///
  /// In en, this message translates to:
  /// **'That folder still isn\'t there. Reconnect the drive, or select the folder again if the music moved.'**
  String get localMusicStillMissing;

  /// No description provided for @localMusicStillPermission.
  ///
  /// In en, this message translates to:
  /// **'Linthra still isn\'t allowed to read that folder. Check its permissions, or select the folder again.'**
  String get localMusicStillPermission;

  /// No description provided for @localMusicStillUnavailable.
  ///
  /// In en, this message translates to:
  /// **'That storage still is not responding. Reconnect it and try again.'**
  String get localMusicStillUnavailable;

  /// No description provided for @localMusicStillUnknown.
  ///
  /// In en, this message translates to:
  /// **'Linthra still couldn\'t read that folder. Try selecting it again.'**
  String get localMusicStillUnknown;

  /// No description provided for @localMusicStillEmpty.
  ///
  /// In en, this message translates to:
  /// **'That folder is still empty. Mount the drive or share it\'s on, or tell Linthra it is empty on purpose.'**
  String get localMusicStillEmpty;

  /// No description provided for @localMusicReplaceMissing.
  ///
  /// In en, this message translates to:
  /// **'Linthra can\'t find that folder, so your library was left as it was. Reconnect the drive, or pick another folder.'**
  String get localMusicReplaceMissing;

  /// No description provided for @localMusicReplacePermission.
  ///
  /// In en, this message translates to:
  /// **'Linthra isn\'t allowed to read that folder, so your library was left as it was. Check its permissions, or pick another folder.'**
  String get localMusicReplacePermission;

  /// No description provided for @localMusicReplaceUnavailable.
  ///
  /// In en, this message translates to:
  /// **'That folder\'s storage isn\'t responding, so your library was left as it was. Reconnect it, or pick another folder.'**
  String get localMusicReplaceUnavailable;

  /// No description provided for @localMusicReplaceUnknown.
  ///
  /// In en, this message translates to:
  /// **'Linthra couldn\'t read that folder, so your library was left as it was. Try again, or pick another folder.'**
  String get localMusicReplaceUnknown;

  /// No description provided for @localMusicReplaceEmpty.
  ///
  /// In en, this message translates to:
  /// **'That folder is empty, so your library was left as it was. Mount the drive or share it is on, or pick another folder.'**
  String get localMusicReplaceEmpty;

  /// No description provided for @commonLoading.
  ///
  /// In en, this message translates to:
  /// **'Loading'**
  String get commonLoading;

  /// No description provided for @libraryLoadingLibrary.
  ///
  /// In en, this message translates to:
  /// **'Loading your library'**
  String get libraryLoadingLibrary;

  /// No description provided for @nowPlayingIndicator.
  ///
  /// In en, this message translates to:
  /// **'Now playing'**
  String get nowPlayingIndicator;

  /// No description provided for @nowPlayingIndicatorPaused.
  ///
  /// In en, this message translates to:
  /// **'Now playing, paused'**
  String get nowPlayingIndicatorPaused;

  /// No description provided for @reorderMoveUp.
  ///
  /// In en, this message translates to:
  /// **'Move up'**
  String get reorderMoveUp;

  /// No description provided for @reorderMoveDown.
  ///
  /// In en, this message translates to:
  /// **'Move down'**
  String get reorderMoveDown;

  /// No description provided for @reorderHandleLabel.
  ///
  /// In en, this message translates to:
  /// **'Reorder'**
  String get reorderHandleLabel;

  /// No description provided for @reorderHandleTooltip.
  ///
  /// In en, this message translates to:
  /// **'Reorder (drag, or {modifier} + ↑ / ↓)'**
  String reorderHandleTooltip(String modifier);

  /// No description provided for @audioQualityLossless.
  ///
  /// In en, this message translates to:
  /// **'Lossless'**
  String get audioQualityLossless;

  /// No description provided for @audioQualityLosslessSpoken.
  ///
  /// In en, this message translates to:
  /// **'lossless'**
  String get audioQualityLosslessSpoken;

  /// No description provided for @audioQualityKilohertzSpoken.
  ///
  /// In en, this message translates to:
  /// **'{value} kilohertz'**
  String audioQualityKilohertzSpoken(String value);

  /// No description provided for @audioQualityBitrateSpoken.
  ///
  /// In en, this message translates to:
  /// **'{value} kilobits per second'**
  String audioQualityBitrateSpoken(int value);

  /// No description provided for @audioQualitySpoken.
  ///
  /// In en, this message translates to:
  /// **'Audio quality: {parts}'**
  String audioQualitySpoken(String parts);

  /// No description provided for @supportActionSponsorsTitle.
  ///
  /// In en, this message translates to:
  /// **'GitHub Sponsors'**
  String get supportActionSponsorsTitle;

  /// No description provided for @supportActionSponsorsHint.
  ///
  /// In en, this message translates to:
  /// **'Sponsor Linthra on GitHub - one-off or monthly.'**
  String get supportActionSponsorsHint;

  /// No description provided for @supportActionModelTitle.
  ///
  /// In en, this message translates to:
  /// **'Funding & supporter model'**
  String get supportActionModelTitle;

  /// No description provided for @supportActionModelHint.
  ///
  /// In en, this message translates to:
  /// **'How support is used and what is planned.'**
  String get supportActionModelHint;

  /// No description provided for @supportActionSourceTitle.
  ///
  /// In en, this message translates to:
  /// **'View source code'**
  String get supportActionSourceTitle;

  /// No description provided for @supportActionSourceHint.
  ///
  /// In en, this message translates to:
  /// **'Linthra is open source - read, build, and contribute.'**
  String get supportActionSourceHint;

  /// No description provided for @supportActionPlayTitle.
  ///
  /// In en, this message translates to:
  /// **'Become a supporter'**
  String get supportActionPlayTitle;

  /// No description provided for @supportActionPlayHint.
  ///
  /// In en, this message translates to:
  /// **'One-time supporter purchases are coming to the Play Store edition.'**
  String get supportActionPlayHint;

  /// No description provided for @sponsorNotConfigured.
  ///
  /// In en, this message translates to:
  /// **'GitHub sponsor verification is not configured in this build.'**
  String get sponsorNotConfigured;

  /// No description provided for @sponsorRemoveFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not remove the GitHub authorization from this device. Try again.'**
  String get sponsorRemoveFailed;

  /// No description provided for @sponsorNoActive.
  ///
  /// In en, this message translates to:
  /// **'This GitHub account does not have an active monthly sponsorship.'**
  String get sponsorNoActive;

  /// No description provided for @sponsorAuthChanged.
  ///
  /// In en, this message translates to:
  /// **'GitHub authorization changed while checking. Try again.'**
  String get sponsorAuthChanged;

  /// No description provided for @sponsorVerifyFailed.
  ///
  /// In en, this message translates to:
  /// **'GitHub sponsor verification failed. Try again.'**
  String get sponsorVerifyFailed;

  /// No description provided for @sponsorSignInCancelled.
  ///
  /// In en, this message translates to:
  /// **'GitHub sign-in was cancelled.'**
  String get sponsorSignInCancelled;

  /// No description provided for @sponsorAuthorizationCancelled.
  ///
  /// In en, this message translates to:
  /// **'GitHub authorization was cancelled.'**
  String get sponsorAuthorizationCancelled;

  /// No description provided for @sponsorCodeExpired.
  ///
  /// In en, this message translates to:
  /// **'The GitHub sign-in code expired. Start again.'**
  String get sponsorCodeExpired;

  /// No description provided for @playbackMsgCantPlay.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t play this track.'**
  String get playbackMsgCantPlay;

  /// No description provided for @playbackMsgCantStream.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t stream this track.'**
  String get playbackMsgCantStream;

  /// No description provided for @playbackMsgCantPlayAnySource.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t play this track from any available source.'**
  String get playbackMsgCantPlayAnySource;

  /// No description provided for @playbackMsgNotPlayableNow.
  ///
  /// In en, this message translates to:
  /// **'This track can\'t be played right now.'**
  String get playbackMsgNotPlayableNow;

  /// No description provided for @playbackMsgFormatUnsupported.
  ///
  /// In en, this message translates to:
  /// **'This track\'s format isn\'t supported on this device.'**
  String get playbackMsgFormatUnsupported;

  /// No description provided for @playbackMsgOffline.
  ///
  /// In en, this message translates to:
  /// **'You appear to be offline. Connect to a network to stream this track, or play a downloaded copy.'**
  String get playbackMsgOffline;

  /// No description provided for @playbackMsgServerNotResponding.
  ///
  /// In en, this message translates to:
  /// **'Your music server isn\'t responding right now.'**
  String get playbackMsgServerNotResponding;

  /// No description provided for @playbackMsgServerMaybeOffline.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t reach your music server. It may be offline.'**
  String get playbackMsgServerMaybeOffline;

  /// No description provided for @playbackMsgCouldntReachServer.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t reach your music server.'**
  String get playbackMsgCouldntReachServer;

  /// No description provided for @playbackMsgServerCheckConnection.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t reach your music server. Check your connection and try again.'**
  String get playbackMsgServerCheckConnection;

  /// No description provided for @playbackMsgSecureConnection.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t make a secure connection to your music server.'**
  String get playbackMsgSecureConnection;

  /// No description provided for @playbackMsgConnectionDropped.
  ///
  /// In en, this message translates to:
  /// **'The connection dropped while streaming. Check your connection and try again.'**
  String get playbackMsgConnectionDropped;

  /// No description provided for @playbackMsgInterrupted.
  ///
  /// In en, this message translates to:
  /// **'Playback was interrupted. Trying again…'**
  String get playbackMsgInterrupted;

  /// No description provided for @playbackMsgSessionExpired.
  ///
  /// In en, this message translates to:
  /// **'Your session expired. Sign in again to keep streaming.'**
  String get playbackMsgSessionExpired;

  /// No description provided for @playbackMsgLocalNetworkOff.
  ///
  /// In en, this message translates to:
  /// **'Local network access is off for Linthra, so it can\'t reach a server on your network. Turn it on in Android settings: Apps > Linthra > Permissions > Nearby devices.'**
  String get playbackMsgLocalNetworkOff;

  /// No description provided for @playbackMsgLocalNetworkNeeded.
  ///
  /// In en, this message translates to:
  /// **'Linthra needs local network access to reach a server on your network. Allow it when Android asks, or under Settings > Connections > Local network access.'**
  String get playbackMsgLocalNetworkNeeded;

  /// No description provided for @playbackMsgFileMissing.
  ///
  /// In en, this message translates to:
  /// **'This file isn\'t where Linthra last saw it. It may have been moved or deleted, or the drive it lives on may not be connected. Rescan your music folders to update the library.'**
  String get playbackMsgFileMissing;

  /// No description provided for @playbackMsgFileUnreadable.
  ///
  /// In en, this message translates to:
  /// **'This file is still there, but Linthra couldn\'t read it. It may be damaged, or the drive it\'s on or its permissions may be getting in the way.'**
  String get playbackMsgFileUnreadable;

  /// No description provided for @playbackMsgDocumentUnreadable.
  ///
  /// In en, this message translates to:
  /// **'Linthra couldn\'t read this file. It may have been moved or deleted, the drive it lives on may not be connected, or the file may be damaged. If it moved, rescan your music folders.'**
  String get playbackMsgDocumentUnreadable;

  /// No description provided for @playbackMsgPlatformUnsupported.
  ///
  /// In en, this message translates to:
  /// **'Audio playback is not available on this platform yet.'**
  String get playbackMsgPlatformUnsupported;

  /// No description provided for @playbackMsgSubsonicSignIn.
  ///
  /// In en, this message translates to:
  /// **'Sign in to your Subsonic/Navidrome server before streaming this track.'**
  String get playbackMsgSubsonicSignIn;

  /// No description provided for @playbackMsgSubsonicSessionRejected.
  ///
  /// In en, this message translates to:
  /// **'Your Subsonic session was rejected. Sign in again.'**
  String get playbackMsgSubsonicSessionRejected;

  /// No description provided for @playbackMsgSubsonicWebPage.
  ///
  /// In en, this message translates to:
  /// **'Your server returned a web page instead of audio. Check your reverse proxy / Cloudflare access.'**
  String get playbackMsgSubsonicWebPage;

  /// No description provided for @playbackMsgSubsonicUnavailable.
  ///
  /// In en, this message translates to:
  /// **'This track isn\'t available from your server right now.'**
  String get playbackMsgSubsonicUnavailable;

  /// No description provided for @playbackMsgSubsonicUnsupported.
  ///
  /// In en, this message translates to:
  /// **'Your music server returned a response Linthra could not use. It may be running an unsupported version.'**
  String get playbackMsgSubsonicUnsupported;

  /// No description provided for @playbackMsgJellyfinSignIn.
  ///
  /// In en, this message translates to:
  /// **'Sign in to Jellyfin before streaming this track.'**
  String get playbackMsgJellyfinSignIn;

  /// No description provided for @playbackMsgJellyfinSessionExpired.
  ///
  /// In en, this message translates to:
  /// **'Your Jellyfin session expired. Sign in again.'**
  String get playbackMsgJellyfinSessionExpired;

  /// No description provided for @playbackMsgJellyfinWebPage.
  ///
  /// In en, this message translates to:
  /// **'Your server returned a web page instead of audio. Check Cloudflare/Jellyfin access.'**
  String get playbackMsgJellyfinWebPage;

  /// No description provided for @playbackMsgJellyfinNoStream.
  ///
  /// In en, this message translates to:
  /// **'Jellyfin did not return an audio stream.'**
  String get playbackMsgJellyfinNoStream;

  /// No description provided for @playbackMsgJellyfinUnsupported.
  ///
  /// In en, this message translates to:
  /// **'Your Jellyfin server returned a response Linthra could not use. It may be running an unsupported version.'**
  String get playbackMsgJellyfinUnsupported;

  /// No description provided for @playbackMsgJellyfinUnavailable.
  ///
  /// In en, this message translates to:
  /// **'This track isn\'t available to stream from your server right now.'**
  String get playbackMsgJellyfinUnavailable;

  /// No description provided for @playbackMsgJellyfinUnreachable.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t reach your Jellyfin server.'**
  String get playbackMsgJellyfinUnreachable;

  /// No description provided for @playbackMsgPlexSignIn.
  ///
  /// In en, this message translates to:
  /// **'Connect to your Plex server in Settings before streaming this track.'**
  String get playbackMsgPlexSignIn;

  /// No description provided for @playbackMsgPlexNoFile.
  ///
  /// In en, this message translates to:
  /// **'This track has no playable file on your Plex server.'**
  String get playbackMsgPlexNoFile;

  /// No description provided for @playbackMsgPlexSessionRejected.
  ///
  /// In en, this message translates to:
  /// **'Your Plex session was rejected by the server. Connect again in Settings with a new token.'**
  String get playbackMsgPlexSessionRejected;

  /// No description provided for @playbackMsgPlexWebPage.
  ///
  /// In en, this message translates to:
  /// **'Your server returned a web page instead of audio. Check your reverse proxy / server address.'**
  String get playbackMsgPlexWebPage;

  /// No description provided for @playbackMsgPlexUnavailable.
  ///
  /// In en, this message translates to:
  /// **'This track isn\'t available from your Plex server right now.'**
  String get playbackMsgPlexUnavailable;

  /// No description provided for @playbackMsgPlexUnsupported.
  ///
  /// In en, this message translates to:
  /// **'Your Plex server returned a response Linthra could not use. It may be running an unsupported version.'**
  String get playbackMsgPlexUnsupported;

  /// No description provided for @playbackMsgPlexUnreachable.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t reach your Plex server.'**
  String get playbackMsgPlexUnreachable;

  /// No description provided for @settingsLyricsTitle.
  ///
  /// In en, this message translates to:
  /// **'Lyrics'**
  String get settingsLyricsTitle;

  /// Switch that lets Linthra ask LRCLIB (lrclib.net) for lyrics a song doesn't have. Off by default.
  ///
  /// In en, this message translates to:
  /// **'Find synced lyrics online'**
  String get settingsOnlineLyrics;

  /// No description provided for @settingsOnlineLyricsHint.
  ///
  /// In en, this message translates to:
  /// **'When a song has no lyrics, Linthra asks LRCLIB (lrclib.net) for them. It sends the song\'s title, artist, album and length, plus your IP address like any web request. Nothing else is sent. LRCLIB is a free community service not run by Linthra and has no published privacy policy.'**
  String get settingsOnlineLyricsHint;

  /// No description provided for @settingsOnlineLyricsClear.
  ///
  /// In en, this message translates to:
  /// **'Clear saved lyrics'**
  String get settingsOnlineLyricsClear;

  /// No description provided for @settingsOnlineLyricsClearHint.
  ///
  /// In en, this message translates to:
  /// **'Forgets lyrics found on LRCLIB, including the ones you marked as wrong.'**
  String get settingsOnlineLyricsClearHint;

  /// No description provided for @settingsOnlineLyricsCleared.
  ///
  /// In en, this message translates to:
  /// **'Saved lyrics cleared'**
  String get settingsOnlineLyricsCleared;

  /// No description provided for @settingsOnlineLyricsClearFailed.
  ///
  /// In en, this message translates to:
  /// **'Couldn\'t clear saved lyrics'**
  String get settingsOnlineLyricsClearFailed;

  /// No description provided for @settingsOnlineLyricsCredit.
  ///
  /// In en, this message translates to:
  /// **'About LRCLIB'**
  String get settingsOnlineLyricsCredit;

  /// No description provided for @settingsOnlineLyricsCreditHint.
  ///
  /// In en, this message translates to:
  /// **'Lyrics are shared by the LRCLIB community. Wrong or missing lyrics can be fixed on lrclib.net.'**
  String get settingsOnlineLyricsCreditHint;

  /// No description provided for @lyricsFromLrclib.
  ///
  /// In en, this message translates to:
  /// **'Lyrics from LRCLIB'**
  String get lyricsFromLrclib;

  /// Button under lyrics found on LRCLIB that hides them for this song.
  ///
  /// In en, this message translates to:
  /// **'Wrong lyrics?'**
  String get lyricsWrongMatch;

  /// No description provided for @lyricsWrongMatchHidden.
  ///
  /// In en, this message translates to:
  /// **'Hidden. Linthra won\'t look these up again for this song.'**
  String get lyricsWrongMatchHidden;
}

class _AppLocalizationsDelegate
    extends LocalizationsDelegate<AppLocalizations> {
  const _AppLocalizationsDelegate();

  @override
  Future<AppLocalizations> load(Locale locale) {
    return SynchronousFuture<AppLocalizations>(lookupAppLocalizations(locale));
  }

  @override
  bool isSupported(Locale locale) =>
      <String>['en', 'fr', 'pt'].contains(locale.languageCode);

  @override
  bool shouldReload(_AppLocalizationsDelegate old) => false;
}

AppLocalizations lookupAppLocalizations(Locale locale) {
  // Lookup logic when language+country codes are specified.
  switch (locale.languageCode) {
    case 'pt':
      {
        switch (locale.countryCode) {
          case 'BR':
            return AppLocalizationsPtBr();
        }
        break;
      }
  }

  // Lookup logic when only language code is specified.
  switch (locale.languageCode) {
    case 'en':
      return AppLocalizationsEn();
    case 'fr':
      return AppLocalizationsFr();
    case 'pt':
      return AppLocalizationsPt();
  }

  throw FlutterError(
      'AppLocalizations.delegate failed to load unsupported locale "$locale". This is likely '
      'an issue with the localizations generation tool. Please file an issue '
      'on GitHub with a reproducible sample app and the gen-l10n configuration '
      'that was used.');
}
