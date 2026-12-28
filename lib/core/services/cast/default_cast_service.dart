import 'dart:async';
import 'dart:collection';

import '../../models/cast_media.dart';
import '../../models/cast_playback_status.dart';
import '../../models/cast_state.dart';
import '../../models/playback_state.dart';
import '../../models/track.dart';
import '../../native/api/cast.dart';
import '../../native/linthra_bridge.dart';
import 'cast_discovery.dart';
import 'cast_media_resolver.dart';
import 'cast_receiver_pinning.dart';
import 'cast_service.dart';

/// The real [CastService]. What happens when is decided in the Rust core
/// (native/linthra_core/src/cast/): it has the connection to the device, checks
/// that it is a genuine one, picks what to play on it and fetches the music for
/// it.
///
/// This carries out the steps that need the platform or a server's source:
/// looking for devices, remembering them, and finding a track's address. Each
/// answer goes back with the number of the step it is for, and the core drops
/// the ones that come too late.
class DefaultCastService implements CastService {
  DefaultCastService({
    required CastDiscovery discovery,
    required CastMediaResolver mediaResolver,
    required CastReceiverPinStore pins,
    required PlaybackState Function() phone,
    required Stream<PlaybackState> phoneChanges,
    Future<bool> Function()? mayUseNetwork,
    Future<bool> Function()? mayShowDetails,
    Duration searchTime = const Duration(seconds: 15),
    CastDesk Function() openDesk = _openDesk,
  })  : _discovery = discovery,
        _mediaResolver = mediaResolver,
        _pins = pins,
        _phone = phone,
        _phoneChanges = phoneChanges,
        _mayUseNetwork = mayUseNetwork,
        _mayShowDetails = mayShowDetails,
        _searchTime = searchTime,
        _open = openDesk;

  final CastDiscovery _discovery;
  final CastMediaResolver _mediaResolver;
  final CastReceiverPinStore _pins;

  /// The phone's own playback, which owns the queue whatever is playing it.
  final PlaybackState Function() _phone;
  final Stream<PlaybackState> _phoneChanges;

  /// Asks for access to the local network where the system wants that asked.
  final Future<bool> Function()? _mayUseNetwork;

  /// Whether the device may show what is playing.
  final Future<bool> Function()? _mayShowDetails;
  final Duration _searchTime;
  final CastDesk Function() _open;

  final StreamController<CastState> _states =
      StreamController<CastState>.broadcast();
  final StreamController<CastPlaybackStatus> _playback =
      StreamController<CastPlaybackStatus>.broadcast();

  CastState _state = const CastState(availability: CastAvailability.idle);
  CastPlaybackStatus _playbackStatus = CastPlaybackStatus.idle;

  CastDesk? _desk;

  /// What is still to be done.
  final Queue<CastStep> _steps = Queue<CastStep>();
  bool _isDoing = false;
  StreamSubscription<bool>? _nudges;
  StreamSubscription<CastAnswer>? _search;
  Timer? _searchEnd;

  /// Listened to while connected.
  StreamSubscription<PlaybackState>? _phoneSub;
  Track? _track;
  bool _isDisposed = false;

  @override
  CastState get state => _state;

  @override
  Stream<CastState> get stateStream => _states.stream;

  @override
  CastPlaybackStatus get playbackStatus => _playbackStatus;

  @override
  Stream<CastPlaybackStatus> get playbackStream => _playback.stream;

  static CastDesk _openDesk() {
    LinthraBridgeLoader.requireUp();
    return CastDesk();
  }

  /// Asks the desk something and does what it answers. Before the first
  /// search there is no desk, and nothing to ask.
  void _ask(List<CastStep> Function(CastDesk desk) question) {
    final CastDesk? desk = _desk;
    if (desk == null || _isDisposed) return;
    _steps.addAll(question(desk));
    // A step can lead to another question: what that answers comes after what
    // was there already.
    if (_isDoing) return;
    _isDoing = true;
    try {
      while (_steps.isNotEmpty) {
        _do(_steps.removeFirst());
      }
    } finally {
      _isDoing = false;
    }
  }

  void _do(CastStep step) {
    switch (step.kind) {
      case CastStepKind.showState:
        _show(step.view!);
      case CastStepKind.showPlayback:
        _playbackStatus = _playbackOf(step);
        _playback.add(_playbackStatus);
      case CastStepKind.askNetwork:
        unawaited(_askNetwork(step.number));
      case CastStepKind.search:
        _startSearch();
      case CastStepKind.stopSearch:
        _stopSearch();
      case CastStepKind.readPin:
        unawaited(_readPin(step.number, step.device));
      case CastStepKind.remember:
        unawaited(_remember(step.number, step.device, step.fingerprint));
      case CastStepKind.resolve:
        unawaited(_resolve(step.number, _track!));
    }
  }

  void _show(CastView view) {
    CastDevice device(CastFound found) =>
        CastDevice(id: found.id, name: found.name);
    _state = CastState(
      availability: switch (view.stage) {
        CastStage.idle => CastAvailability.idle,
        CastStage.discovering => CastAvailability.discovering,
        CastStage.connecting => CastAvailability.connecting,
        CastStage.connected => CastAvailability.connected,
        CastStage.error => CastAvailability.error,
      },
      devices: view.devices.map(device).toList(growable: false),
      connectedDevice: view.device == null ? null : device(view.device!),
      notice: view.notice,
      isCasting: view.isCasting,
      volume: view.volume,
      muted: view.muted,
      supportsVolumeControl: view.hasVolumeControl,
    );
    _states.add(_state);
    if (!_state.isConnected) {
      unawaited(_phoneSub?.cancel());
      _phoneSub = null;
    } else if (_phoneSub == null) {
      _phoneSub = _phoneChanges.listen(_follow);
      _follow(_phone());
    }
  }

  static CastPlaybackStatus _playbackOf(CastStep step) => CastPlaybackStatus(
        status: switch (step.doing) {
          CastDoing.nothing => PlaybackStatus.idle,
          CastDoing.loading => PlaybackStatus.loading,
          CastDoing.playing => PlaybackStatus.playing,
          CastDoing.paused => PlaybackStatus.paused,
          CastDoing.finished => PlaybackStatus.completed,
        },
        position: Duration(milliseconds: step.positionMs),
        duration: Duration(milliseconds: step.durationMs),
      );

  void _follow(PlaybackState phone) {
    final Track? track = _track = phone.currentTrack;
    _ask(
      (CastDesk desk) => desk.phone(
        phone: CastPhone(
          uri: track?.uri,
          isCastable: track != null && _mediaResolver.canCast(track),
          isPlaying: phone.isPlaying || (phone.isBusy && phone.playWhenReady),
          isCompleted: phone.status == PlaybackStatus.completed,
          positionMs: phone.position.inMilliseconds,
        ),
      ),
    );
  }

  // The steps that take a while.

  Future<void> _askNetwork(int number) async {
    bool isAllowed;
    try {
      isAllowed = await _mayUseNetwork?.call() ?? true;
    } catch (_) {
      isAllowed = true; // Can't tell: the search will.
    }
    _ask((CastDesk desk) => desk.network(number: number, isAllowed: isAllowed));
  }

  void _startSearch() {
    _search = _discovery.search().listen(
          (CastAnswer answer) =>
              _ask((CastDesk desk) => desk.found(answer: answer)),
          onError: (Object _) => _ask((CastDesk desk) => desk.searchFailed()),
        );
    _searchEnd = Timer(_searchTime, stopDiscovery);
  }

  void _stopSearch() {
    _searchEnd?.cancel();
    unawaited(_search?.cancel().then<void>((_) {}, onError: (Object _) {}));
    _search = null;
  }

  Future<void> _readPin(int number, String device) async {
    final String? known;
    try {
      known = await _pins.pinFor(device);
    } catch (_) {
      _ask((CastDesk desk) => desk.pinUnreadable(number: number));
      return;
    }
    _ask((CastDesk desk) => desk.pin(number: number, known: known));
  }

  Future<void> _remember(int number, String device, String fingerprint) async {
    String? stored;
    try {
      await _pins.remember(device, fingerprint);
      stored = await _pins.pinFor(device);
    } catch (_) {
      stored = null;
    }
    _ask(
      (CastDesk desk) => desk.remembered(
        number: number,
        fingerprint: fingerprint,
        stored: stored,
      ),
    );
  }

  Future<void> _resolve(int number, Track track) async {
    final CastMedia media;
    try {
      media = await _mediaResolver.resolve(track);
    } catch (error) {
      final bool isSignedOut = error is CastMediaException &&
          error.kind == CastMediaErrorKind.notSignedIn;
      _ask(
        (CastDesk desk) =>
            desk.unresolved(number: number, isSignedOut: isSignedOut),
      );
      return;
    }
    bool mayShow = false;
    try {
      mayShow = await _mayShowDetails?.call() ?? false;
    } catch (_) {
      // Unreadable is no permission.
    }
    _ask(
      (CastDesk desk) => desk.resolved(
        number: number,
        offer: CastOffer(
          url: media.url.toString(),
          contentType: media.contentType,
          title: media.title,
          artist: media.artist,
          album: media.album,
          artwork: media.artworkUrl?.toString(),
          durationMs: media.duration?.inMilliseconds,
          mayShow: mayShow,
        ),
      ),
    );
  }

  // The user's.

  @override
  Future<void> startDiscovery() async {
    if (_isDisposed) return;
    if (_desk == null) {
      try {
        final CastDesk desk = _open();
        _nudges =
            desk.nudges().listen((_) => _ask((CastDesk desk) => desk.news()));
        _desk = desk;
      } catch (_) {
        _states.add(
          _state = const CastState(
            availability: CastAvailability.error,
            notice: CastNotice.searchFailed,
          ),
        );
        return;
      }
    }
    _ask((CastDesk desk) => desk.startDiscovery());
  }

  @override
  Future<void> stopDiscovery() async =>
      _ask((CastDesk desk) => desk.stopDiscovery());

  @override
  Future<void> connect(CastDevice device) async =>
      _ask((CastDesk desk) => desk.connect(id: device.id));

  @override
  Future<void> disconnect() async => _ask((CastDesk desk) => desk.disconnect());

  @override
  Future<void> play() async =>
      _ask((CastDesk desk) => desk.setPaused(paused: false));

  @override
  Future<void> pause() async =>
      _ask((CastDesk desk) => desk.setPaused(paused: true));

  @override
  Future<void> seek(Duration position) async =>
      _ask((CastDesk desk) => desk.seek(positionMs: position.inMilliseconds));

  @override
  Future<void> setVolume(double volume) async =>
      _ask((CastDesk desk) => desk.setVolume(level: volume));

  @override
  Future<void> volumeUp() async =>
      _ask((CastDesk desk) => desk.nudgeVolume(up: true));

  @override
  Future<void> volumeDown() async =>
      _ask((CastDesk desk) => desk.nudgeVolume(up: false));

  @override
  Future<void> setMuted(bool muted) async =>
      _ask((CastDesk desk) => desk.setMuted(muted: muted));

  @override
  Future<void> refresh() async => _ask((CastDesk desk) => desk.refresh());

  @override
  Future<void> dispose() async {
    if (_isDisposed) return;
    _desk?.disconnect();
    _isDisposed = true;
    _stopSearch();
    unawaited(_phoneSub?.cancel());
    unawaited(_nudges?.cancel());
    _desk?.dispose();
    await _states.close();
    await _playback.close();
  }
}
