import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:linthra/core/models/active_playback_output.dart';
import 'package:linthra/core/models/cast_media.dart';
import 'package:linthra/core/models/cast_playback_status.dart';
import 'package:linthra/core/models/cast_state.dart';
import 'package:linthra/core/models/playback_state.dart';
import 'package:linthra/core/models/track.dart';
import 'package:linthra/core/native/api/cast.dart';
import 'package:linthra/core/services/active_playback_controller.dart';
import 'package:linthra/core/services/cast/cast_discovery.dart';
import 'package:linthra/core/services/cast/cast_media_resolver.dart';
import 'package:linthra/core/services/cast/cast_receiver_pinning.dart';
import 'package:linthra/core/services/cast/default_cast_service.dart';

import '../../../features/player/fake_playback_controller.dart';

/// What happens when is decided, and tested, in Rust
/// (native/linthra_core/src/cast/desk_test.rs). Here: that its steps are
/// carried out, with the real desk as far as that goes without a device, and
/// with a made-up one that is connected.
class _Discovery implements CastDiscovery {
  StreamController<CastAnswer>? network;
  int searches = 0;

  @override
  Stream<CastAnswer> search() {
    searches++;
    return (network = StreamController<CastAnswer>()).stream;
  }
}

class _Resolver implements CastMediaResolver {
  final List<Track> asked = <Track>[];
  Object? error;

  @override
  bool canCast(Track track) => !track.uri.startsWith('/');

  @override
  Future<CastMedia> resolve(Track track) async {
    asked.add(track);
    if (error != null) throw error!;
    return CastMedia(
      url: Uri.parse('https://music.example.com/${track.id}?api_key=TOKEN'),
      contentType: 'audio/mpeg',
      title: track.title,
      duration: const Duration(minutes: 3),
    );
  }
}

class _Pins extends InMemoryCastReceiverPinStore {
  Object? readError;
  Object? writeError;

  @override
  Future<String?> pinFor(String deviceId) async {
    if (readError != null) throw readError!;
    return super.pinFor(deviceId);
  }

  @override
  Future<void> remember(String deviceId, String fingerprint) async {
    if (writeError != null) throw writeError!;
    return super.remember(deviceId, fingerprint);
  }
}

/// A desk that answers what the test says, and notes what it is told.
class _Desk extends Fake implements CastDesk {
  final StreamController<bool> nudge = StreamController<bool>();
  final List<String> told = <String>[];
  final List<CastPhone> phones = <CastPhone>[];
  final List<CastOffer> offers = <CastOffer>[];

  /// What happened that Dart hasn't picked up yet.
  List<CastStep> waiting = <CastStep>[];

  /// What it answers when it is told what the phone is doing.
  List<CastStep> onPhone = <CastStep>[];
  @override
  bool isDisposed = false;

  void happens(List<CastStep> steps) {
    waiting.addAll(steps);
    nudge.add(true);
  }

  List<CastStep> _tell(String what) {
    told.add(what);
    return news();
  }

  @override
  Stream<bool> nudges() => nudge.stream;

  @override
  List<CastStep> news() {
    final List<CastStep> steps = waiting;
    waiting = <CastStep>[];
    return steps;
  }

  @override
  List<CastStep> phone({required CastPhone phone}) {
    phones.add(phone);
    final List<CastStep> steps = onPhone;
    onPhone = <CastStep>[];
    return steps;
  }

  @override
  List<CastStep> resolved({
    required int number,
    required CastOffer offer,
  }) {
    offers.add(offer);
    return _tell('resolved $number');
  }

  @override
  List<CastStep> unresolved({
    required int number,
    required bool isSignedOut,
  }) =>
      _tell('unresolved $number $isSignedOut');

  @override
  List<CastStep> pin({required int number, String? known}) =>
      _tell('pin $number $known');

  @override
  List<CastStep> pinUnreadable({required int number}) =>
      _tell('pinUnreadable $number');

  @override
  List<CastStep> remembered({
    required int number,
    required String fingerprint,
    String? stored,
  }) =>
      _tell('remembered $number $fingerprint $stored');

  @override
  List<CastStep> startDiscovery() => _tell('start');
  @override
  List<CastStep> stopDiscovery() => _tell('stop');
  @override
  List<CastStep> connect({required String id}) => _tell('connect $id');
  @override
  List<CastStep> disconnect() => _tell('disconnect');
  @override
  List<CastStep> setPaused({required bool paused}) => _tell('paused $paused');
  @override
  List<CastStep> seek({required int positionMs}) => _tell('seek $positionMs');
  @override
  List<CastStep> setVolume({required double level}) => _tell('volume $level');
  @override
  List<CastStep> nudgeVolume({required bool up}) => _tell('nudge $up');
  @override
  List<CastStep> setMuted({required bool muted}) => _tell('muted $muted');
  @override
  List<CastStep> refresh() => _tell('refresh');
  @override
  void dispose() => isDisposed = true;
}

CastStep _step(
  CastStepKind kind, {
  int number = 0,
  CastView? view,
  CastDoing doing = CastDoing.nothing,
  int positionMs = 0,
  String device = '',
  String fingerprint = '',
}) =>
    CastStep(
      kind: kind,
      number: number,
      view: view,
      doing: doing,
      positionMs: positionMs,
      durationMs: 180000,
      device: device,
      fingerprint: fingerprint,
    );

CastStep _show(
  CastStage stage, {
  CastNotice? notice,
  bool isCasting = false,
}) =>
    _step(
      CastStepKind.showState,
      view: CastView(
        stage: stage,
        devices: const <CastFound>[CastFound(id: 'tv', name: 'TV')],
        device: stage == CastStage.connected
            ? const CastFound(id: 'tv', name: 'TV')
            : null,
        notice: notice,
        isCasting: isCasting,
        volume: 0.4,
        muted: true,
        hasVolumeControl: true,
      ),
    );

const CastDevice _tv = CastDevice(id: 'tv', name: 'TV');
const Track _a = Track(id: 'a', title: 'A', uri: 'jellyfin:a');
const Track _b = Track(id: 'b', title: 'B', uri: 'jellyfin:b');
const Track _file = Track(id: 'f', title: 'F', uri: '/music/f.mp3');

Future<void> _settle() => Future<void>.delayed(const Duration(milliseconds: 5));

void main() {
  late _Discovery discovery;
  late _Resolver resolver;
  late _Pins pins;
  late StreamController<PlaybackState> phoneChanges;
  late PlaybackState phone;
  Future<bool> Function()? mayUseNetwork;
  Future<bool> Function()? mayShowDetails;

  setUp(() {
    discovery = _Discovery();
    resolver = _Resolver();
    pins = _Pins();
    phoneChanges = StreamController<PlaybackState>.broadcast();
    phone = const PlaybackState();
    mayUseNetwork = null;
    mayShowDetails = null;
  });

  tearDown(() => phoneChanges.close());

  void phoneIs(PlaybackState next) {
    phone = next;
    phoneChanges.add(next);
  }

  DefaultCastService open({CastDesk Function()? desk, Duration? searchTime}) {
    final DefaultCastService service = DefaultCastService(
      discovery: discovery,
      mediaResolver: resolver,
      pins: pins,
      phone: () => phone,
      phoneChanges: phoneChanges.stream,
      mayUseNetwork: () async => await mayUseNetwork?.call() ?? true,
      mayShowDetails: () async => await mayShowDetails?.call() ?? false,
      searchTime: searchTime ?? const Duration(seconds: 15),
      openDesk: desk ?? CastDesk.new,
    );
    addTearDown(service.dispose);
    return service;
  }

  group('with the real desk', () {
    /// One no home network has: the core refuses to go there.
    Future<DefaultCastService> found() async {
      final DefaultCastService service = open();
      await service.startDiscovery();
      await _settle();
      discovery.network!.add(
        const CastAnswer(
          service: 'Chromecast-1',
          host: '192.0.2.1',
          port: 8009,
          id: 'tv',
          name: 'TV',
        ),
      );
      await _settle();
      return service;
    }

    test('devices are listed as they answer', () async {
      final DefaultCastService service = await found();

      expect(service.state.isDiscovering, isTrue);
      expect(service.state.devices.single.id, 'tv');
      expect(service.state.devices.single.name, 'TV');

      await service.stopDiscovery();
      expect(service.state.availability, CastAvailability.idle);
      expect(service.state.devices, <CastDevice>[_tv]);
      expect(discovery.network!.hasListener, isFalse);
    });

    test('a search that fails says so, and can be tried again', () async {
      final DefaultCastService service = await found();
      discovery.network!.addError(StateError('no wifi'));
      await _settle();
      expect(service.state.notice, CastNotice.searchFailed);
      expect(discovery.network!.hasListener, isFalse);

      await service.startDiscovery();
      await _settle();
      expect(service.state.isDiscovering, isTrue);
      expect(discovery.searches, 2);
    });

    test('nothing is searched without access to the network', () async {
      mayUseNetwork = () async => false;
      final DefaultCastService service = open();
      await service.startDiscovery();
      await _settle();

      expect(discovery.searches, 0);
      expect(service.state.notice, CastNotice.localNetworkOff);
    });

    test('a system that cannot say is searched all the same', () async {
      mayUseNetwork = () async => throw StateError('no plugin');
      await open().startDiscovery();
      await _settle();

      expect(discovery.searches, 1);
    });

    test('a search ends by itself', () async {
      final DefaultCastService service =
          open(searchTime: const Duration(milliseconds: 1));
      await service.startDiscovery();
      await Future<void>.delayed(const Duration(milliseconds: 30));

      expect(service.state.availability, CastAvailability.idle);
      expect(discovery.network!.hasListener, isFalse);
    });

    test('what became of a connection is heard', () async {
      final DefaultCastService service = await found();
      final Future<CastState> failed =
          service.stateStream.firstWhere((CastState s) => s.hasError);
      await service.connect(_tv);
      expect(service.state.isConnecting, isTrue);
      expect(service.state.connectedDevice, _tv);

      expect(
        (await failed.timeout(const Duration(seconds: 5))).notice,
        CastNotice.unreachable,
      );
      expect(service.playbackStatus, CastPlaybackStatus.idle);
      expect(service.state.devices, <CastDevice>[_tv]);
    });

    test('a store that cannot be read refuses the device', () async {
      final DefaultCastService service = await found();
      pins.readError = StateError('broken');
      await service.connect(_tv);
      await _settle();

      expect(service.state.notice, CastNotice.cannotRemember);
    });

    test('changing one\'s mind while connecting is final', () async {
      final DefaultCastService service = await found();
      unawaited(service.connect(_tv));
      await service.disconnect();
      await _settle();

      expect(service.state.availability, CastAvailability.idle);
      expect(service.state.notice, isNull);
    });

    test('nothing said before the first search does anything', () async {
      final DefaultCastService service = open();
      await service.play();
      await service.seek(Duration.zero);
      await service.stopDiscovery();
      await service.disconnect();

      expect(service.state.availability, CastAvailability.idle);
    });
  });

  test('without the Rust core the search is what fails', () async {
    final DefaultCastService service =
        open(desk: () => throw StateError('no core'));
    await service.startDiscovery();

    expect(service.state.notice, CastNotice.searchFailed);
  });

  group('connected', () {
    late _Desk desk;
    late DefaultCastService service;

    setUp(() async {
      desk = _Desk();
      service = open(desk: () => desk);
      await service.startDiscovery();
    });

    Future<void> connected([List<CastStep> onPhone = const <CastStep>[]]) {
      desk
        ..onPhone = onPhone
        ..happens(<CastStep>[_show(CastStage.connected)]);
      return _settle();
    }

    test('what it says is shown', () async {
      await connected();
      final CastState state = service.state;
      expect(state.isConnected, isTrue);
      expect(state.connectedDevice, _tv);
      expect(state.devices, <CastDevice>[_tv]);
      expect(state.volume, 0.4);
      expect(state.muted, isTrue);
      expect(state.supportsVolumeControl, isTrue);
      expect(state.isCasting, isFalse);

      const Map<CastDoing, PlaybackStatus> doings = <CastDoing, PlaybackStatus>{
        CastDoing.nothing: PlaybackStatus.idle,
        CastDoing.loading: PlaybackStatus.loading,
        CastDoing.playing: PlaybackStatus.playing,
        CastDoing.paused: PlaybackStatus.paused,
        CastDoing.finished: PlaybackStatus.completed,
      };
      for (final MapEntry<CastDoing, PlaybackStatus> entry in doings.entries) {
        desk.happens(<CastStep>[
          _step(CastStepKind.showPlayback, doing: entry.key, positionMs: 1500),
        ]);
        await _settle();
        expect(
          service.playbackStatus,
          CastPlaybackStatus(
            status: entry.value,
            position: const Duration(milliseconds: 1500),
            duration: const Duration(minutes: 3),
          ),
        );
      }
    });

    test('it follows the phone, and only while connected', () async {
      phoneIs(const PlaybackState(currentTrack: _a));
      await _settle();
      expect(desk.phones, isEmpty);

      await connected();
      expect(desk.phones.single.uri, 'jellyfin:a');
      expect(desk.phones.single.isCastable, isTrue);
      expect(desk.phones.single.isPlaying, isFalse);

      phoneIs(const PlaybackState(
        currentTrack: _file,
        status: PlaybackStatus.playing,
        position: Duration(seconds: 2),
      ));
      phoneIs(const PlaybackState(
        currentTrack: _b,
        status: PlaybackStatus.completed,
      ));
      phoneIs(const PlaybackState());
      await _settle();
      final CastPhone file = desk.phones[1];
      expect(file.isCastable, isFalse);
      expect(file.isPlaying, isTrue);
      expect(file.positionMs, 2000);
      expect(desk.phones[2].isCompleted, isTrue);
      expect(desk.phones[3].uri, isNull);

      desk.happens(<CastStep>[_show(CastStage.error)]);
      await _settle();
      phoneIs(const PlaybackState(currentTrack: _a));
      await _settle();
      expect(desk.phones, hasLength(4));
    });

    test('a track is offered with its address, and nothing to show', () async {
      phone = const PlaybackState(currentTrack: _a);
      await connected(<CastStep>[_step(CastStepKind.resolve, number: 7)]);

      expect(desk.told.last, 'resolved 7');
      final CastOffer offer = desk.offers.single;
      expect(offer.url, contains('/a?'));
      expect(offer.contentType, 'audio/mpeg');
      expect(offer.durationMs, 180000);
      expect(offer.mayShow, isFalse);
    });

    test('it may be shown once the user says so', () async {
      mayShowDetails = () async => true;
      phone = const PlaybackState(currentTrack: _a);
      await connected(<CastStep>[_step(CastStepKind.resolve)]);
      expect(desk.offers.single.mayShow, isTrue);

      // What can't be read is no permission.
      mayShowDetails = () async => throw StateError('broken');
      desk.onPhone = <CastStep>[_step(CastStepKind.resolve)];
      phoneIs(const PlaybackState(currentTrack: _b));
      await _settle();
      expect(desk.offers.last.mayShow, isFalse);
    });

    test('a server that will not give the track is told', () async {
      phone = const PlaybackState(currentTrack: _a);
      resolver.error = const CastMediaException(CastMediaErrorKind.notSignedIn);
      await connected(<CastStep>[_step(CastStepKind.resolve, number: 7)]);
      expect(desk.told.last, 'unresolved 7 true');

      resolver.error = StateError('with a https://secret?api_key=TOKEN');
      desk.onPhone = <CastStep>[_step(CastStepKind.resolve, number: 8)];
      phoneIs(const PlaybackState(currentTrack: _b));
      await _settle();
      expect(desk.told.last, 'unresolved 8 false');
    });

    test('what following the phone led to comes last', () async {
      final List<CastNotice?> notices = <CastNotice?>[];
      service.stateStream.listen((CastState s) => notices.add(s.notice));
      desk
        ..onPhone = <CastStep>[
          _show(CastStage.connected, notice: CastNotice.localTrack),
        ]
        ..happens(<CastStep>[
          _show(CastStage.connected),
          _show(CastStage.connected, notice: CastNotice.trackNotPlayed),
        ]);
      await _settle();

      expect(notices, <CastNotice?>[
        null,
        CastNotice.trackNotPlayed,
        CastNotice.localTrack,
      ]);
    });

    test('a device is remembered, and that is read back', () async {
      final CastStep remember = _step(
        CastStepKind.remember,
        number: 3,
        device: 'tv',
        fingerprint: 'abc',
      );
      desk.happens(<CastStep>[remember]);
      await _settle();
      expect(desk.told.last, 'remembered 3 abc abc');
      expect(pins.pins, <String, String>{'tv': 'abc'});

      desk.happens(<CastStep>[
        _step(CastStepKind.readPin, number: 4, device: 'tv'),
      ]);
      await _settle();
      expect(desk.told.last, 'pin 4 abc');

      pins.writeError = StateError('full');
      desk.happens(<CastStep>[remember]);
      await _settle();
      expect(desk.told.last, 'remembered 3 abc null');
    });

    test('the user\'s controls reach it', () async {
      await connected();
      desk.told.clear();
      await service.pause();
      await service.play();
      await service.seek(const Duration(seconds: 5));
      await service.setVolume(0.2);
      await service.volumeUp();
      await service.volumeDown();
      await service.setMuted(true);
      await service.refresh();
      await service.disconnect();

      expect(desk.told, <String>[
        'paused true',
        'paused false',
        'seek 5000',
        'volume 0.2',
        'nudge true',
        'nudge false',
        'muted true',
        'refresh',
        'disconnect',
      ]);
    });

    test('disposing leaves the device', () async {
      await connected();
      await service.dispose();

      expect(desk.told.last, 'disconnect');
      expect(desk.isDisposed, isTrue);
      desk.happens(<CastStep>[_show(CastStage.error)]);
      phoneIs(const PlaybackState(currentTrack: _a));
      await _settle();
      expect(service.state.isConnected, isTrue);
    });

    test('the phone goes on where the device left off', () async {
      final FakePlaybackController local = FakePlaybackController();
      final ActivePlaybackController player =
          ActivePlaybackController(local: local, cast: service);
      addTearDown(player.dispose);
      await player.playTracks(const <Track>[_a, _b]);
      desk.happens(<CastStep>[
        _show(CastStage.connected, isCasting: true),
        _step(
          CastStepKind.showPlayback,
          doing: CastDoing.paused,
          positionMs: 40000,
        ),
      ]);
      await _settle();
      expect(player.activeOutput, ActivePlaybackOutput.cast);
      expect(local.isSuspended, isTrue);

      // In the order the core gives them: the state, then the playback.
      desk.happens(<CastStep>[
        _show(CastStage.error, notice: CastNotice.connectionLost),
        _step(CastStepKind.showPlayback),
      ]);
      await _settle();
      expect(player.activeOutput, ActivePlaybackOutput.local);
      expect(local.isSuspended, isFalse);
      expect(local.lastResumeAt, const Duration(seconds: 40));
      expect(local.lastResumePlay, isFalse);
    });
  });
}
