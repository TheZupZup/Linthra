import 'dart:async';

import '../../models/cast_media.dart';
import '../../models/cast_playback_status.dart';
import '../../models/cast_state.dart';
import '../../models/cast_volume.dart';
import '../../models/playback_state.dart';
import '../../models/track.dart';
import 'cast_discovery.dart';
import 'cast_media_resolver.dart';
import 'cast_receiver_pinning.dart';
import 'cast_service.dart';
import 'cast_transport.dart';

/// The real [CastService]: finds devices, opens a session with the one that was
/// picked, and keeps it playing the phone's current track.
///
/// How a session works is the agent's business ([CastTransport], in the Rust
/// core): it checks that the device is a genuine one before telling it
/// anything, and gives it an address on this phone in place of a server's.
/// What is decided here is what to play:
///
///  - on connecting, the current track, from where the phone was, playing or
///    paused as the phone was;
///  - from then on, each new current track, resolved at that moment through
///    [CastMediaResolver].
///
/// [CastState.isCasting] turns true once the device has taken a track, which
/// is when the `ActivePlaybackController` silences the phone. Until then, and
/// when a track can't be cast, the phone's own playback is left alone.
///
/// Every wait can be overtaken: by a disconnect, another device, the next
/// track. Whatever comes back late finds [_connection] or [_handoff] changed
/// and does nothing.
class DefaultCastService implements CastService {
  DefaultCastService({
    required CastDiscovery discovery,
    required CastTransport transport,
    required CastMediaResolver mediaResolver,
    required CastReceiverPinStore pins,
    required PlaybackState Function() phone,
    required Stream<PlaybackState> phoneChanges,
    Future<bool> Function()? mayUseNetwork,
    Duration searchTime = const Duration(seconds: 15),
  })  : _discovery = discovery,
        _transport = transport,
        _mediaResolver = mediaResolver,
        _pins = pins,
        _phone = phone,
        _phoneChanges = phoneChanges,
        _mayUseNetwork = mayUseNetwork,
        _searchTime = searchTime;

  /// How far one volume nudge moves the device level (10%).
  static const double _volumeStep = 0.1;

  final CastDiscovery _discovery;
  final CastTransport _transport;
  final CastMediaResolver _mediaResolver;
  final CastReceiverPinStore _pins;

  /// The phone's own playback, which owns the queue whatever is playing it.
  final PlaybackState Function() _phone;
  final Stream<PlaybackState> _phoneChanges;

  /// Asks for access to the local network where the system wants that asked.
  final Future<bool> Function()? _mayUseNetwork;
  final Duration _searchTime;

  final StreamController<CastState> _states =
      StreamController<CastState>.broadcast();
  final StreamController<CastPlaybackStatus> _playback =
      StreamController<CastPlaybackStatus>.broadcast();

  CastState _state = const CastState(availability: CastAvailability.idle);
  CastPlaybackStatus _playbackStatus = CastPlaybackStatus.idle;

  /// Goes up whenever a search starts or ends.
  int _searching = 0;
  StreamSubscription<List<CastReceiver>>? _search;
  Timer? _searchEnd;

  /// Where each listed device answers, by id.
  Map<String, CastReceiver> _receivers = <String, CastReceiver>{};

  /// Goes up with every [connect], [disconnect] and [dispose].
  int _connection = 0;
  CastSession? _session;
  StreamSubscription<CastEvent>? _eventsSub;
  StreamSubscription<PlaybackState>? _phoneSub;
  CastVolume? _volume;

  /// The track being handed over, or on the device. Compared by uri: another
  /// provider's copy of the same song is another track.
  String? _trackUri;

  /// Goes up with every handoff, and names it to the agent.
  int _handoff = 0;

  /// How the current track is to start, until the device has taken it.
  _Start? _start;

  @override
  CastState get state => _state;

  @override
  Stream<CastState> get stateStream => _states.stream;

  @override
  CastPlaybackStatus get playbackStatus => _playbackStatus;

  @override
  Stream<CastPlaybackStatus> get playbackStream => _playback.stream;

  void _emit(CastState next) {
    if (next == _state) return;
    _state = next;
    if (!_states.isClosed) _states.add(next);
  }

  void _emitPlayback(CastPlaybackStatus next) {
    _playbackStatus = next;
    if (!_playback.isClosed) _playback.add(next);
  }

  void _emitConnected({
    CastDevice? device,
    CastNotice? notice,
    required bool isCasting,
  }) {
    _emit(CastState(
      availability: CastAvailability.connected,
      devices: _state.devices,
      connectedDevice: device ?? _state.connectedDevice,
      notice: notice,
      isCasting: isCasting,
      volume: _volume?.level,
      muted: _volume?.muted ?? false,
      supportsVolumeControl: _volume?.controllable ?? false,
    ));
  }

  // Finding devices.

  @override
  Future<void> startDiscovery() async {
    if (_state.isConnecting || _state.isConnected || _state.isDiscovering) {
      return;
    }
    final int searching = ++_searching;
    // Why the last session ended is still worth reading while this searches.
    final CastNotice? notice = switch (_state.notice) {
      CastNotice.searchFailed || CastNotice.localNetworkOff => null,
      final CastNotice? other => other,
    };
    _emit(CastState(
      availability: CastAvailability.discovering,
      notice: notice,
    ));
    if (!await _isNetworkAllowed()) {
      if (searching != _searching) return;
      _emit(const CastState(
        availability: CastAvailability.error,
        notice: CastNotice.localNetworkOff,
      ));
      return;
    }
    if (searching != _searching) return;
    _search = _discovery.search().listen(
      (List<CastReceiver> found) {
        _receivers = <String, CastReceiver>{
          for (final CastReceiver receiver in found)
            receiver.device.id: receiver,
        };
        _emit(CastState(
          availability: CastAvailability.discovering,
          devices: <CastDevice>[
            for (final CastReceiver receiver in found) receiver.device,
          ],
          notice: notice,
        ));
      },
      onError: (Object _) {
        _endSearch();
        if (!_state.isDiscovering) return;
        _emit(CastState(
          availability: CastAvailability.error,
          devices: _state.devices,
          notice: CastNotice.searchFailed,
        ));
      },
    );
    _searchEnd = Timer(_searchTime, stopDiscovery);
  }

  @override
  Future<void> stopDiscovery() async {
    _endSearch();
    if (_state.isDiscovering) {
      _emit(CastState(
        availability: CastAvailability.idle,
        devices: _state.devices,
        notice: _state.notice,
      ));
    }
  }

  Future<bool> _isNetworkAllowed() async {
    try {
      return await _mayUseNetwork?.call() ?? true;
    } catch (_) {
      return true; // Can't tell: the search will.
    }
  }

  void _endSearch() {
    _searching++;
    _searchEnd?.cancel();
    _searchEnd = null;
    final StreamSubscription<List<CastReceiver>>? search = _search;
    _search = null;
    unawaited(search?.cancel().then<void>((_) {}, onError: (Object _) {}));
  }

  // The session.

  @override
  Future<void> connect(CastDevice device) async {
    final int connection = ++_connection;
    _endSearch();
    _dropSession();
    _emit(CastState(
      availability: CastAvailability.connecting,
      devices: _state.devices,
      connectedDevice: device,
    ));
    _emitPlayback(CastPlaybackStatus.idle);

    final CastReceiver? receiver = _receivers[device.id];
    if (receiver == null) return _fail(CastNotice.unreachable);

    final String? known;
    try {
      known = await _pins.pinFor(device.id);
    } catch (_) {
      // "Can't tell" isn't "never used": this could be another device.
      if (connection == _connection) _fail(CastNotice.cannotRemember);
      return;
    }
    if (connection != _connection) return;

    try {
      final CastSession session = _transport.open(receiver, known: known);
      _session = session;
      _eventsSub = session.events.listen(
        (CastEvent event) => _onEvent(connection, device, known, event),
        onError: (Object _) => _onEnded(CastEnd.lost),
        onDone: () => _onEnded(CastEnd.lost),
      );
    } catch (_) {
      _fail(CastNotice.unreachable);
    }
  }

  void _onEvent(
    int connection,
    CastDevice device,
    String? known,
    CastEvent event,
  ) {
    switch (event) {
      case CastReady(:final String fingerprint):
        unawaited(_onReady(connection, device, known, fingerprint));
      case CastVolumeChanged(:final CastVolume volume):
        _volume = volume;
        if (_state.isConnected) {
          _emitConnected(notice: _state.notice, isCasting: _state.isCasting);
        }
      case CastPlaybackChanged(:final CastPlaybackStatus status):
        // Until the device took the current track, it is still talking about
        // the one before.
        if (_state.isCasting && _start == null) _emitPlayback(status);
      case CastAccepted(:final int id):
        if (id == _handoff) _onAccepted();
      case CastRejected(:final int id):
        if (id != _handoff) return;
        // One that was playing already goes on from there on the phone.
        _notPlaying(CastNotice.trackNotPlayed, keepPosition: _start == null);
      case CastEnded(:final CastEnd end):
        _onEnded(end);
    }
  }

  void _onAccepted() {
    final _Start? start = _start;
    _start = null;
    if (start != null) {
      _emitPlayback(CastPlaybackStatus(
        status: PlaybackStatus.loading,
        position: start.position,
      ));
    }
    _emitConnected(isCasting: true);
  }

  Future<void> _onReady(
    int connection,
    CastDevice device,
    String? known,
    String fingerprint,
  ) async {
    if (known == null && !await _remember(device.id, fingerprint)) {
      if (connection == _connection) _fail(CastNotice.cannotRemember);
      return;
    }
    if (connection != _connection || _session == null) return;
    _emitConnected(device: device, isCasting: false);
    _phoneSub = _phoneChanges.listen(_follow);
    _follow(_phone());
  }

  /// Notes what device this is, for next time. False when that can't be relied
  /// on: then the next device to answer to this name would be trusted blindly.
  Future<bool> _remember(String deviceId, String fingerprint) async {
    try {
      await _pins.remember(deviceId, fingerprint);
      final String? stored = await _pins.pinFor(deviceId);
      return stored != null &&
          normalizeCastFingerprint(stored) ==
              normalizeCastFingerprint(fingerprint);
    } catch (_) {
      return false;
    }
  }

  void _onEnded(CastEnd end) {
    if (_session == null) return;
    _fail(
      switch (end) {
        CastEnd.left => null,
        CastEnd.unreachable => CastNotice.unreachable,
        CastEnd.notGenuine => CastNotice.notGenuine,
        CastEnd.changed => CastNotice.changedDevice,
        CastEnd.noPlayer => CastNotice.noPlayer,
        CastEnd.lost => _state.isConnected
            ? CastNotice.connectionLost
            : CastNotice.unreachable,
        CastEnd.takenOver => CastNotice.stoppedElsewhere,
      },
    );
  }

  /// The session is over, or never came to be.
  void _fail(CastNotice? notice) {
    _connection++;
    _dropSession();
    // The state goes first: the ActivePlaybackController takes the position to
    // go on from out of the playback status it last had.
    _emit(CastState(
      availability:
          notice == null ? CastAvailability.idle : CastAvailability.error,
      devices: _state.devices,
      notice: notice,
    ));
    _emitPlayback(CastPlaybackStatus.idle);
  }

  void _dropSession() {
    unawaited(_phoneSub?.cancel());
    _phoneSub = null;
    unawaited(_eventsSub?.cancel());
    _eventsSub = null;
    _session?.leave();
    _session = null;
    _volume = null;
    _trackUri = null;
    _start = null;
    _handoff++;
  }

  @override
  Future<void> disconnect() async => _fail(null);

  // What to play.

  /// Keeps the device on the phone's current track.
  void _follow(PlaybackState phone) {
    final Track? track = phone.currentTrack;
    if (track == null) {
      if (_trackUri == null) return;
      _trackUri = null;
      _handoff++;
      _notPlaying(null);
      return;
    }
    if (track.uri != _trackUri) {
      _trackUri = track.uri;
      unawaited(_handOver(track, phone));
      return;
    }
    // On its way to the device while the phone still plays: a pause on the
    // phone has to hold on the device too.
    final _Start? start = _start;
    if (start == null || _state.isCasting) return;
    final bool paused = !_isPlaying(phone);
    if (paused != start.paused) _setPaused(paused);
  }

  Future<void> _handOver(Track track, PlaybackState phone) async {
    final CastSession? session = _session;
    if (session == null) return;
    final int handoff = ++_handoff;
    if (!_mediaResolver.canCast(track)) {
      _notPlaying(CastNotice.localTrack);
      return;
    }

    // Taking over from the phone goes on where it was; a new track while the
    // device is playing starts from its beginning.
    final _Start start = _state.isCasting
        ? _Start(position: Duration.zero, paused: false)
        : _Start(
            position: phone.status == PlaybackStatus.completed
                ? Duration.zero
                : phone.position,
            paused: !_isPlaying(phone),
          );
    _start = start;
    if (_state.isCasting) {
      session.pause();
      _emitPlayback(const CastPlaybackStatus(status: PlaybackStatus.loading));
    }

    final CastMedia media;
    try {
      media = await _mediaResolver.resolve(track);
    } catch (error) {
      if (handoff != _handoff) return;
      _notPlaying(
        error is CastMediaException &&
                error.kind == CastMediaErrorKind.notSignedIn
            ? CastNotice.signInNeeded
            : CastNotice.trackUnavailable,
      );
      return;
    }
    if (handoff != _handoff) return;
    start.sent = true;
    session.load(
      handoff,
      media,
      position: start.position,
      paused: start.paused,
    );
    if (!_state.isCasting) _emitConnected(isCasting: false);
  }

  /// The current track isn't playing on the device, for this reason. Playback
  /// goes back to the phone; the session stays for the next track.
  void _notPlaying(CastNotice? notice, {bool keepPosition = false}) {
    _start = null;
    _session?.clear();
    // The ActivePlaybackController takes the position the phone goes on from
    // out of the last playback status. That of another track is no use to it.
    if (!keepPosition) _emitPlayback(CastPlaybackStatus.idle);
    _emitConnected(notice: notice, isCasting: false);
    if (keepPosition) _emitPlayback(CastPlaybackStatus.idle);
  }

  static bool _isPlaying(PlaybackState phone) =>
      phone.isPlaying || (phone.isBusy && phone.playWhenReady);

  void _setPaused(bool paused) {
    final _Start? start = _start;
    start?.paused = paused;
    if (start != null && !start.sent) return;
    paused ? _session?.pause() : _session?.play();
  }

  // The user's controls.

  @override
  Future<void> play() async => _setPaused(false);

  @override
  Future<void> pause() async => _setPaused(true);

  @override
  Future<void> seek(Duration position) async {
    final _Start? start = _start;
    start?.position = position;
    if (start != null && !start.sent) return;
    _session?.seek(position);
  }

  @override
  Future<void> setVolume(double volume) async {
    if (_state.supportsVolumeControl) {
      _session?.setVolume(volume.clamp(0.0, 1.0));
    }
  }

  @override
  Future<void> volumeUp() => _nudgeVolume(_volumeStep);

  @override
  Future<void> volumeDown() => _nudgeVolume(-_volumeStep);

  Future<void> _nudgeVolume(double delta) =>
      setVolume((_volume?.level ?? 0.0) + delta);

  @override
  Future<void> setMuted(bool muted) async {
    if (_state.supportsVolumeControl) _session?.setMuted(muted);
  }

  @override
  Future<void> refresh() async => _session?.refresh();

  @override
  Future<void> dispose() async {
    _connection++;
    _endSearch();
    _dropSession();
    await _states.close();
    await _playback.close();
  }
}

/// How a track on its way to the device is to start.
class _Start {
  _Start({required this.position, required this.paused});

  Duration position;
  bool paused;

  /// Handed to the agent, which takes changes from there.
  bool sent = false;
}
