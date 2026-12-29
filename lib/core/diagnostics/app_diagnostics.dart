import '../native/api/diagnostics.dart' as rust;

/// An immutable, display-safe snapshot of everything the diagnostics report can
/// show. Built by the collector from live app state and rendered by
/// [AppDiagnostics.report].
///
/// Security: by construction this object can only ever hold non-secret,
/// report-safe values. There is no field for a password, token, `Authorization`
/// header, salt, or a full authenticated URL. The server addresses never
/// appear (only a fixed-word description of each, by
/// [AppDiagnostics.describeServer]), the last error is
/// a stable enum *name* (never a raw error string that could carry a path or
/// server response), and any device-supplied free text is omitted rather than
/// risk leaking a private path. This mirrors the "diagnostic, never secret" rule
/// the per-source `JellyfinDiagnostics`/`PlaybackDiagnostics` already hold.
class AppDiagnosticsData {
  const AppDiagnosticsData({
    required this.appVersion,
    this.androidVersion,
    this.androidSdkInt,
    this.androidAbis,
    this.flacDecoding,
    this.platformAudioFormats,
    this.deviceModel,
    this.jellyfinState,
    this.jellyfinHost,
    this.subsonicState,
    this.subsonicHost,
    this.subsonicSyncState,
    this.subsonicTrackCount,
    this.webDavState,
    this.webDavHost,
    this.webDavSyncState,
    this.webDavTrackCount,
    this.libraryTrackCount,
    this.unavailableTrackCount,
    this.localFolderSelected,
    this.localPersistedPermission,
    this.localScanFilesVisited,
    this.localScanFoldersVisited,
    this.localScanAudioCandidates,
    this.localScanImportedTracks,
    this.localScanSkippedUnsupported,
    this.localScanReadFailures,
    this.localScanUnopenableNames,
    this.localScanRecursive,
    this.localSupportedExtensions,
    this.localScanError,
    this.cacheUsedBytes,
    this.cacheLimitBytes,
    this.playbackOutput,
    this.playbackStatus,
    this.currentTrackIdHash,
    this.lastErrorKind,
    this.notificationPermission,
    this.lastLifecycleState,
    this.playbackStateAtBackground,
    this.lastInterruptionKind,
    this.castAvailable = false,
    this.castConnected = false,
    this.androidAutoSupported = false,
    this.offlineCacheEnabled = false,
    this.smartPrecacheEnabled,
  });

  /// The app `versionName` (e.g. `0.1.0-alpha.30`). Always present.
  final String appVersion;

  /// The Android OS version string, when running on Android. Null elsewhere.
  final String? androidVersion;

  /// `Build.VERSION.SDK_INT`, when known. Fire OS puts a build id (e.g.
  /// `NS6574`) where [androidVersion] normally has the release, so this is the
  /// only reliable API level in a report.
  final int? androidSdkInt;

  /// The device's supported ABIs, most preferred first (e.g. `armeabi-v7a`).
  final List<String>? androidAbis;

  /// Which FLAC decoders this device has: the platform decoder (named, tried
  /// first) and whether the built-in libFLAC fallback loaded. Availability,
  /// not the decoder a given track used. Codec names only.
  final String? flacDecoding;

  /// Short names of the formats the platform itself can decode (e.g. `mp3`,
  /// `aac`), when known.
  final List<String>? platformAudioFormats;

  /// The device model, when a platform source for it is available. Null
  /// otherwise - never a guess.
  final String? deviceModel;

  /// The Jellyfin **availability** label - what the last probe actually found
  /// (`connected`, `configured (unreachable)`, `configured (auth error)`,
  /// `checking`, `disconnected`) - when Jellyfin has been touched at all. Null
  /// when there is nothing to report.
  ///
  /// This is deliberately not "is a session saved?". A saved session for a
  /// LAN-only address still reads `configured (unreachable)` from a coffee shop,
  /// because reporting `connected` there is what sent bug reports chasing a
  /// playback bug that was really a network one.
  final String? jellyfinState;

  /// The Jellyfin server address. Rendered by [AppDiagnostics.describeServer],
  /// so the address itself never reaches the report.
  final String? jellyfinHost;

  /// The Subsonic/Navidrome connection state label, when present. Null when the
  /// user has never used Subsonic.
  final String? subsonicState;

  /// The Subsonic/Navidrome server address. Rendered by
  /// [AppDiagnostics.describeServer], like [jellyfinHost].
  final String? subsonicHost;

  /// The Subsonic/Navidrome library sync's state, as rendered by
  /// `SubsonicSyncState.diagnosticsLabel` (e.g. `failed: notReachable (23990
  /// saved, will retry)`). Null when there is nothing to report.
  final String? subsonicSyncState;

  /// How many Subsonic/Navidrome tracks the catalog holds right now, including
  /// what an interrupted sync already saved.
  final int? subsonicTrackCount;

  /// The WebDAV connection, as `WebDavSettingsState.diagnosticsLabel` has it.
  /// Null when WebDAV isn't used.
  final String? webDavState;

  /// The WebDAV server address. Rendered by [AppDiagnostics.describeServer],
  /// like [jellyfinHost].
  final String? webDavHost;

  /// The WebDAV library sync, as `WebDavSyncState.diagnosticsLabel` has it.
  final String? webDavSyncState;

  /// How many songs of the WebDAV server the catalog holds right now.
  final int? webDavTrackCount;

  /// How many tracks are in the local catalog, when known. Counts every stored
  /// row, including those a currently-unreachable source has temporarily hidden -
  /// nothing is deleted when a server goes away, so the stored count doesn't
  /// change either.
  final int? libraryTrackCount;

  /// How many of those stored tracks the active library is currently holding
  /// back because their source is unreachable, when known. `0` in the ordinary
  /// case. Reported so a "half my library vanished" report shows at a glance
  /// that the tracks are hidden, not lost.
  final int? unavailableTrackCount;

  /// Whether a local music folder is currently selected, when known. The folder
  /// path/URI itself is never carried - only its presence.
  final bool? localFolderSelected;

  /// For a `content://` (SAF) selection: whether the app still holds a persisted
  /// read grant for it. Null when not applicable (no selection, a plain path) or
  /// not determinable (off Android). The removable-SD-card "no access" signal.
  final bool? localPersistedPermission;

  /// How many non-directory entries the last local scan walked, when a scan has
  /// run. Counts only - never a path or file name.
  final int? localScanFilesVisited;

  /// How many directories the last scan successfully listed (root + readable
  /// subfolders), when known. Confirms nested folders were searched.
  final int? localScanFoldersVisited;

  /// How many of those entries the last scan flagged as audio candidates.
  final int? localScanAudioCandidates;

  /// How many candidates actually became catalog tracks, when known.
  final int? localScanImportedTracks;

  /// How many entries the last scan skipped as unsupported (e.g. artwork/notes).
  final int? localScanSkippedUnsupported;

  /// How many entries/subfolders the last scan could not read and skipped - the
  /// scoped-storage / removable-storage signal.
  final int? localScanReadFailures;

  /// Files and folders the last scan left out because their names can't be
  /// opened (not valid UTF-8). A count only.
  final int? localScanUnopenableNames;

  /// Whether the last scan descended into subfolders, when known. Always true in
  /// practice; surfaced so a report can confirm the scan was recursive.
  final bool? localScanRecursive;

  /// The audio file extensions the scanner recognizes (e.g. `mp3`, `m4a`,
  /// `flac`), when collected. Static capability, useful for a "my format isn't
  /// picked up" report. Never a path or file name.
  final List<String>? localSupportedExtensions;

  /// The last local-scan failure kind (a stable enum name like `safTraversal`),
  /// when the last scan threw. Null when it completed (even with zero audio).
  final String? localScanError;

  /// App-managed cache bytes in use, when known.
  final int? cacheUsedBytes;

  /// The configured cache limit in bytes, when known.
  final int? cacheLimitBytes;

  /// Which output is producing sound now: `local`, `cast`, or `android auto`.
  /// Null when nothing is playing / not known.
  final String? playbackOutput;

  /// The current playback status (a stable enum name like `playing`/`buffering`/
  /// `error`), when a controller is available. Null otherwise.
  final String? playbackStatus;

  /// A non-reversible hash tag of the currently playing track's id (e.g.
  /// `id#1a2b3c`) - never the raw id, title, or URI - so a report can correlate
  /// "which track was playing when it froze" without revealing anything.
  final String? currentTrackIdHash;

  /// The stable name of the last safe error kind (an enum name), when one
  /// occurred. Never a raw error message.
  final String? lastErrorKind;

  /// Whether the notification permission is `granted`/`denied`/`unknown`, so a
  /// "lock-screen controls don't work" report can show whether the Android 13+
  /// `POST_NOTIFICATIONS` grant - required for the media notification and its
  /// transport controls - is in place. Null when not collected.
  final String? notificationPermission;

  /// The most recent app lifecycle state (`resumed`/`paused`/…), when known -
  /// the background/foreground boundary screen-off playback bugs cluster around.
  final String? lastLifecycleState;

  /// The playback status captured the last time the app was backgrounded
  /// (`playing`/`buffering`/`paused`/…), when known - so a "music stopped when I
  /// locked the phone" report shows what state playback was in at that boundary.
  final String? playbackStateAtBackground;

  /// The last safe playback/stream interruption kind (an enum name or fixed
  /// label like `load`), when one occurred. Never a raw error.
  final String? lastInterruptionKind;

  final bool castAvailable;
  final bool castConnected;
  final bool androidAutoSupported;
  final bool offlineCacheEnabled;

  /// Whether smart pre-cache is on, when the preference is known. Null when not
  /// loaded.
  final bool? smartPrecacheEnabled;

  rust.DiagnosticsData _toRust() => rust.DiagnosticsData(
        appVersion: appVersion,
        androidVersion: androidVersion,
        androidSdkInt: androidSdkInt,
        androidAbis: androidAbis,
        flacDecoding: flacDecoding,
        platformAudioFormats: platformAudioFormats,
        deviceModel: deviceModel,
        jellyfinState: jellyfinState,
        jellyfinHost: jellyfinHost,
        subsonicState: subsonicState,
        subsonicHost: subsonicHost,
        subsonicSyncState: subsonicSyncState,
        subsonicTrackCount: subsonicTrackCount,
        webdavState: webDavState,
        webdavHost: webDavHost,
        webdavSyncState: webDavSyncState,
        webdavTrackCount: webDavTrackCount,
        libraryTrackCount: libraryTrackCount,
        unavailableTrackCount: unavailableTrackCount,
        localFolderSelected: localFolderSelected,
        localPersistedPermission: localPersistedPermission,
        localScanFilesVisited: localScanFilesVisited,
        localScanFoldersVisited: localScanFoldersVisited,
        localScanAudioCandidates: localScanAudioCandidates,
        localScanImportedTracks: localScanImportedTracks,
        localScanSkippedUnsupported: localScanSkippedUnsupported,
        localScanReadFailures: localScanReadFailures,
        localScanUnopenableNames: localScanUnopenableNames,
        localScanRecursive: localScanRecursive,
        localSupportedExtensions: localSupportedExtensions,
        localScanError: localScanError,
        cacheUsedBytes: cacheUsedBytes,
        cacheLimitBytes: cacheLimitBytes,
        playbackOutput: playbackOutput,
        playbackStatus: playbackStatus,
        currentTrackIdHash: currentTrackIdHash,
        lastErrorKind: lastErrorKind,
        notificationPermission: notificationPermission,
        lastLifecycleState: lastLifecycleState,
        playbackStateAtBackground: playbackStateAtBackground,
        lastInterruptionKind: lastInterruptionKind,
        castAvailable: castAvailable,
        castConnected: castConnected,
        androidAutoSupported: androidAutoSupported,
        offlineCacheEnabled: offlineCacheEnabled,
        smartPrecacheEnabled: smartPrecacheEnabled,
      );
}

/// Builds the secret-free text the Settings ▸ Diagnostics "Copy"/"Save" actions
/// produce, so a user can paste it into a bug report without leaking anything
/// sensitive. The text is written in the Rust core
/// (native/linthra_core/src/diagnostics.rs, where the rules are explained).
///
/// Security invariant: every field is rendered from the display-safe
/// [AppDiagnosticsData], and the two server-address fields are only ever
/// described ([describeServer]), never copied. The report usually ends up in
/// a public issue, so not even the host of an address can reach the output.
abstract final class AppDiagnostics {
  /// Assembles the multi-line report. Only [AppDiagnosticsData.appVersion] is
  /// guaranteed present; every other line is emitted only when its value is
  /// known.
  ///
  /// [includePlayback] and [includeCache] let the "Report a bug" flow drop the
  /// playback (output/state/current-track) and cache lines when the user turns
  /// those toggles off.
  static String report(
    AppDiagnosticsData data, {
    bool includePlayback = true,
    bool includeCache = true,
  }) =>
      rust.diagnosticsReport(
        data: data._toRust(),
        includePlayback: includePlayback,
        includeCache: includeCache,
      );

  /// Describes a server address in fixed words: its scheme, the kind of
  /// network it is on, and whether it uses the scheme's default port, e.g.
  /// `https, public network, default port`. Null when [value] is empty or
  /// has no host. Nothing from the address itself is copied out.
  static String? describeServer(String? value) =>
      rust.describeDiagnosticsServer(value: value);

  /// Redacts a local filesystem path to just its basename behind a `…/`
  /// marker, so a diagnostic that must mention a file never reveals the
  /// directory tree leading to it. Null for null/empty.
  static String? redactPath(String? path) =>
      rust.redactDiagnosticsPath(path: path);
}
