import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/catalog/library_grouping.dart';
import '../../core/lifecycle/app_visibility.dart';
import '../../core/models/playback_failure.dart';
import '../../core/models/track.dart';
import '../../core/repositories/download_repository.dart';
import '../../core/services/car_session.dart';
import '../../core/services/connectivity_service.dart';
import '../../data/repositories/download_repository_provider.dart';
import '../../data/repositories/favorites_repository_provider.dart';
import '../../data/repositories/music_library_repository_provider.dart';
import '../../data/repositories/playlist_repository_provider.dart';
import '../../l10n/app_localizations.dart';
import '../library/library_controller.dart';
import '../library/library_search.dart';
import '../library/library_state.dart';
import '../library/remote_library_refresher.dart';
import '../player/playback_failure_message.dart';
import '../settings/jellyfin/jellyfin_settings_controller.dart';
import '../settings/plex/plex_settings_controller.dart';
import '../settings/source/resume_library_syncs.dart';
import '../settings/subsonic/subsonic_settings_controller.dart';
import '../settings/webdav/webdav_settings_controller.dart';

/// The words the car shows, in the app's language.
CarLabels carLabelsFor(AppLocalizations l10n) => CarLabels(
      library: l10n.navigationLibrary,
      signIn: l10n.carSignIn,
      nothingFound: l10n.carNothingFound,
      playbackFailure: (PlaybackFailure failure) =>
          playbackFailureMessage(l10n, failure),
    );

/// [CarSession] over the app's own accounts, library and lists.
///
/// It also does what coming back to the app does on a phone. In a car Linthra's
/// screen may never open, and the ignition often starts it before the car is
/// online, so the lists are refreshed when the car opens Linthra and when the
/// connection comes back.
class AppCarSession with WidgetsBindingObserver implements CarSession {
  AppCarSession(
    this._container, {
    required this.labels,
    this.settle = const Duration(seconds: 2),
  }) {
    _watchVisibility();
    void changed(Object? _, Object? __) => _changed();
    _subscriptions
      ..add(_container.listen<List<Track>>(
        libraryControllerProvider.select((LibraryState s) => s.tracks),
        changed,
      ))
      ..add(_container.listen<bool>(_signedInProvider, changed));
    _streams
      ..add(_container
          .read(playlistRepositoryProvider)
          .playlistsStream
          .listen((_) => _changed(), onError: _ignore))
      ..add(_container
          .read(favoritesRepositoryProvider)
          .favoritesStream
          .listen((_) => _changed(), onError: _ignore))
      ..add(_container
          .read(downloadRepositoryProvider)
          .statusStream
          .listen(_onDownloads, onError: _ignore))
      ..add(_container
          .read(connectivityServiceProvider)
          .statusStream
          .listen(_onNetwork, onError: _ignore));
  }

  final ProviderContainer _container;

  @override
  final CarLabels labels;

  /// How long changes are gathered before the car is told: a sync makes many,
  /// and each one has the car read its lists again.
  final Duration settle;

  final StreamController<void> _changes = StreamController<void>.broadcast();
  final List<ProviderSubscription<Object?>> _subscriptions =
      <ProviderSubscription<Object?>>[];
  final List<StreamSubscription<Object?>> _streams =
      <StreamSubscription<Object?>>[];
  Timer? _settling;
  int _downloaded = 0;
  NetworkStatus? _network;

  @override
  Stream<void> get changes => _changes.stream;

  @override
  Future<bool> needsSignIn() async {
    for (final Future<void> Function() loaded in <Future<void> Function()>[
      _container.read(jellyfinSettingsControllerProvider.notifier).ensureLoaded,
      _container.read(subsonicSettingsControllerProvider.notifier).ensureLoaded,
      _container.read(plexSettingsControllerProvider.notifier).ensureLoaded,
      _container.read(webDavSettingsControllerProvider.notifier).ensureLoaded,
    ]) {
      await loaded();
    }
    if (_container.read(_signedInProvider)) return false;
    // Signed out, but with songs still there to play.
    return (await _container
            .read(musicLibraryRepositoryProvider)
            .getAllTracks())
        .isEmpty;
  }

  @override
  void onOpened() =>
      unawaited(_container.read(remoteLibraryRefresherProvider).refresh());

  @override
  CarSearchResults search(List<Track> tracks, String query) => (
        artists: filterArtists(groupArtists(tracks), query),
        albums: filterAlbums(groupAlbums(tracks), query),
        songs: filterTracks(tracks, query),
      );

  /// Nothing is on screen until the settings open, which is what keeps work
  /// that only serves a screen from running all along the drive.
  void _watchVisibility() {
    WidgetsBinding.instance.addObserver(this);
    didChangeAppLifecycleState(
        WidgetsBinding.instance.lifecycleState ?? AppLifecycleState.detached);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final AppVisibility visibility =
        _container.read(appVisibilityProvider.notifier);
    switch (state) {
      case AppLifecycleState.resumed:
        visibility.onShown();
      case AppLifecycleState.inactive:
        break;
      case AppLifecycleState.hidden:
      case AppLifecycleState.paused:
      case AppLifecycleState.detached:
        visibility.onHidden();
    }
  }

  /// Only a song that finished downloading, or was removed, changes a list.
  void _onDownloads(Map<String, DownloadStatus> statuses) {
    final int downloaded = statuses.values
        .where((DownloadStatus status) => status == DownloadStatus.downloaded)
        .length;
    if (downloaded == _downloaded) return;
    _downloaded = downloaded;
    _changed();
  }

  void _onNetwork(NetworkStatus status) {
    final NetworkStatus? before = _network;
    _network = status;
    if (status == NetworkStatus.offline) return;
    if (before != null && before != NetworkStatus.offline) return;
    unawaited(
      _container.read(remoteLibraryRefresherProvider).refresh(force: true),
    );
    _container.read(resumeLibrarySyncsProvider)();
  }

  void _changed() {
    _settling ??= Timer(settle, () {
      _settling = null;
      _changes.add(null);
    });
  }

  static void _ignore(Object _, StackTrace __) {}

  Future<void> dispose() async {
    WidgetsBinding.instance.removeObserver(this);
    _settling?.cancel();
    for (final ProviderSubscription<Object?> subscription in _subscriptions) {
      subscription.close();
    }
    for (final StreamSubscription<Object?> stream in _streams) {
      await stream.cancel();
    }
    await _changes.close();
  }
}

/// Whether any music server is signed in to.
final _signedInProvider = Provider<bool>((ref) {
  final List<bool> connected = <bool>[
    ref.watch(jellyfinSettingsControllerProvider.select((s) => s.isConnected)),
    ref.watch(subsonicSettingsControllerProvider.select((s) => s.isConnected)),
    ref.watch(plexSettingsControllerProvider.select((s) => s.isConnected)),
    ref.watch(webDavSettingsControllerProvider.select((s) => s.isConnected)),
  ];
  return connected.contains(true);
});
