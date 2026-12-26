import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:linthra/core/models/active_playback_output.dart';
import 'package:linthra/core/models/cast_media.dart';
import 'package:linthra/core/models/cast_playback_status.dart';
import 'package:linthra/core/models/cast_state.dart';
import 'package:linthra/core/models/cast_volume.dart';
import 'package:linthra/core/models/playback_state.dart';
import 'package:linthra/core/models/track.dart';
import 'package:linthra/core/services/active_playback_controller.dart';
import 'package:linthra/core/services/cast/cast_discovery.dart';
import 'package:linthra/core/services/cast/cast_media_resolver.dart';
import 'package:linthra/core/services/cast/cast_receiver_pinning.dart';
import 'package:linthra/core/services/cast/cast_transport.dart';
import 'package:linthra/core/services/cast/default_cast_service.dart';

import '../../../features/player/fake_playback_controller.dart';

class _Load {
  _Load(this.id, this.media, this.position, this.paused);

  final int id;
  final CastMedia media;
  final Duration position;
  final bool paused;
}

/// A session the test plays the device in.
class _Session implements CastSession {
  final StreamController<CastEvent> device = StreamController<CastEvent>();
  final List<_Load> loads = <_Load>[];

  /// Everything it was told, in order.
  final List<String> said = <String>[];

  @override
  Stream<CastEvent> get events => device.stream;

  @override
  void load(
    int id,
    CastMedia media, {
    Duration position = Duration.zero,
    bool paused = false,
  }) {
    loads.add(_Load(id, media, position, paused));
    said.add('load ${media.title}');
  }

  @override
  void clear() => said.add('clear');
  @override
  void play() => said.add('play');
  @override
  void pause() => said.add('pause');
  @override
  void seek(Duration position) => said.add('seek ${position.inSeconds}');
  @override
  void setVolume(double level) => said.add('volume $level');
  @override
  void setMuted(bool muted) => said.add('muted $muted');
  @override
  void refresh() => said.add('refresh');
  @override
  void leave() => said.add('leave');
}

class _Transport implements CastTransport {
  final List<_Session> sessions = <_Session>[];
  final List<({CastReceiver receiver, String? known})> opened =
      <({CastReceiver receiver, String? known})>[];
  Object? error;

  @override
  CastSession open(CastReceiver receiver, {String? known}) {
    opened.add((receiver: receiver, known: known));
    if (error != null) throw error!;
    final _Session session = _Session();
    sessions.add(session);
    return session;
  }
}

class _Discovery implements CastDiscovery {
  StreamController<List<CastReceiver>>? network;
  int searches = 0;

  @override
  Stream<List<CastReceiver>> search() {
    searches++;
    return (network = StreamController<List<CastReceiver>>()).stream;
  }
}

/// Resolves at once, or when the test says so.
class _Resolver implements CastMediaResolver {
  final List<Track> asked = <Track>[];
  final Map<String, Completer<void>> gates = <String, Completer<void>>{};
  Object? error;

  @override
  bool canCast(Track track) => !track.uri.startsWith('/');

  @override
  Future<CastMedia> resolve(Track track) async {
    asked.add(track);
    await gates[track.id]?.future;
    if (error != null) throw error!;
    return CastMedia(
      url: Uri.parse('https://music.example.com/${track.id}?api_key=TOKEN'),
      contentType: 'audio/mpeg',
      title: track.id,
    );
  }
}

class _Pins extends InMemoryCastReceiverPinStore {
  Object? readError;
  Object? writeError;
  Completer<void>? readGate;

  @override
  Future<String?> pinFor(String deviceId) async {
    await readGate?.future;
    if (readError != null) throw readError!;
    return super.pinFor(deviceId);
  }

  @override
  Future<void> remember(String deviceId, String fingerprint) {
    if (writeError != null) throw writeError!;
    return super.remember(deviceId, fingerprint);
  }
}

const CastDevice _tv = CastDevice(id: 'tv', name: 'TV');
const CastDevice _kitchen = CastDevice(id: 'kitchen', name: 'Kitchen');
const Track _a = Track(id: 'a', title: 'A', uri: 'jellyfin:a');
const Track _b = Track(id: 'b', title: 'B', uri: 'jellyfin:b');
const Track _c = Track(id: 'c', title: 'C', uri: 'subsonic:c');
const Track _file = Track(id: 'f', title: 'F', uri: '/music/f.mp3');

Future<void> _settle() async {
  for (int i = 0; i < 10; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  late _Transport transport;
  late _Discovery discovery;
  late _Resolver resolver;
  late _Pins pins;
  late StreamController<PlaybackState> phoneChanges;
  late PlaybackState phone;
  late DefaultCastService service;
  Future<bool> Function()? mayUseNetwork;

  void phoneIs(PlaybackState next) {
    phone = next;
    phoneChanges.add(next);
  }

  void playing(Track track, {Duration at = Duration.zero}) => phoneIs(
        PlaybackState(
          status: PlaybackStatus.playing,
          currentTrack: track,
          position: at,
        ),
      );

  setUp(() {
    transport = _Transport();
    discovery = _Discovery();
    resolver = _Resolver();
    pins = _Pins();
    phoneChanges = StreamController<PlaybackState>.broadcast();
    phone = const PlaybackState();
    mayUseNetwork = null;
    service = DefaultCastService(
      discovery: discovery,
      transport: transport,
      mediaResolver: resolver,
      pins: pins,
      phone: () => phone,
      phoneChanges: phoneChanges.stream,
      mayUseNetwork: () async => await mayUseNetwork?.call() ?? true,
    );
  });

  tearDown(() async {
    await service.dispose();
    await phoneChanges.close();
  });

  /// The devices are found and one is picked, which hasn't answered yet.
  Future<_Session> pick([CastDevice device = _tv]) async {
    if (discovery.searches == 0) {
      await service.startDiscovery();
      discovery.network!.add(const <CastReceiver>[
        CastReceiver(device: _tv, host: '192.168.1.2', port: 8009),
        CastReceiver(device: _kitchen, host: '192.168.1.3', port: 8009),
      ]);
      await _settle();
    }
    await service.connect(device);
    await _settle();
    return transport.sessions.last;
  }

  Future<void> hear(_Session session, CastEvent event) async {
    session.device.add(event);
    await _settle();
  }

  Future<_Session> connect([CastDevice device = _tv]) async {
    final _Session session = await pick(device);
    await hear(session, CastReady('f-${device.id}'));
    return session;
  }

  /// Connected, and the device plays [track].
  Future<_Session> casting([Track track = _a]) async {
    playing(track);
    final _Session session = await connect();
    await hear(session, CastAccepted(session.loads.last.id));
    await hear(
      session,
      const CastPlaybackChanged(
        CastPlaybackStatus(
          status: PlaybackStatus.playing,
          position: Duration(seconds: 40),
        ),
      ),
    );
    expect(service.state.isCasting, isTrue);
    session.said.clear();
    return session;
  }

  group('finding devices', () {
    test('they are listed as they answer', () async {
      expect(service.state.availability, CastAvailability.idle);
      await service.startDiscovery();
      expect(service.state.isDiscovering, isTrue);
      discovery.network!.add(const <CastReceiver>[
        CastReceiver(device: _tv, host: '192.168.1.2', port: 8009),
      ]);
      await _settle();

      expect(service.state.isDiscovering, isTrue);
      expect(service.state.devices, <CastDevice>[_tv]);

      await service.stopDiscovery();
      expect(service.state.availability, CastAvailability.idle);
      expect(service.state.devices, <CastDevice>[_tv]);
      expect(discovery.network!.hasListener, isFalse);
    });

    test('one search runs at a time', () async {
      await service.startDiscovery();
      await service.startDiscovery();

      expect(discovery.searches, 1);
    });

    test('a search that fails says so, and can be tried again', () async {
      await service.startDiscovery();
      discovery.network!.addError(StateError('no wifi'));
      await _settle();
      expect(service.state.hasError, isTrue);
      expect(service.state.notice, CastNotice.searchFailed);

      await service.startDiscovery();
      expect(service.state.isDiscovering, isTrue);
      expect(service.state.notice, isNull);
      expect(discovery.searches, 2);
    });

    test('nothing is searched without access to the network', () async {
      mayUseNetwork = () async => false;
      await service.startDiscovery();

      expect(discovery.searches, 0);
      expect(service.state.notice, CastNotice.localNetworkOff);
    });

    test('a sheet closed while access is asked for starts no search', () async {
      final Completer<bool> answer = Completer<bool>();
      mayUseNetwork = () => answer.future;
      unawaited(service.startDiscovery());
      await _settle();
      await service.stopDiscovery();
      answer.complete(true);
      await _settle();

      expect(discovery.searches, 0);
      expect(service.state.availability, CastAvailability.idle);
    });

    test('a search ends by itself', () async {
      final DefaultCastService short = DefaultCastService(
        discovery: discovery,
        transport: transport,
        mediaResolver: resolver,
        pins: pins,
        phone: () => phone,
        phoneChanges: phoneChanges.stream,
        searchTime: const Duration(milliseconds: 1),
      );
      addTearDown(short.dispose);
      await short.startDiscovery();
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(short.state.availability, CastAvailability.idle);
      expect(discovery.network!.hasListener, isFalse);
    });
  });

  group('connecting', () {
    test('a device is given nothing before it proved itself', () async {
      playing(_a);
      final _Session session = await pick();

      expect(service.state.isConnecting, isTrue);
      expect(session.said, isEmpty);
      expect(resolver.asked, isEmpty);
    });

    test('it is remembered the first time, and recognised after', () async {
      await connect();
      expect(transport.opened.last.known, isNull);
      expect(service.state.isConnected, isTrue);
      expect(service.state.connectedDevice, _tv);
      expect(pins.pins, <String, String>{'tv': 'f-tv'});

      await service.disconnect();
      await connect();
      expect(transport.opened.last.known, 'f-tv');
    });

    test('a store that cannot be read or written refuses the device', () async {
      playing(_a);
      pins.readError = StateError('broken');
      await service.startDiscovery();
      discovery.network!.add(const <CastReceiver>[
        CastReceiver(device: _tv, host: '192.168.1.2', port: 8009),
      ]);
      await _settle();
      await service.connect(_tv);
      expect(service.state.notice, CastNotice.cannotRemember);
      expect(transport.opened, isEmpty);

      pins
        ..readError = null
        ..writeError = StateError('full');
      final _Session session = await connect();
      expect(service.state.notice, CastNotice.cannotRemember);
      expect(session.said, <String>['leave']);
    });

    test('why it did not work is said', () async {
      const Map<CastEnd, CastNotice?> reasons = <CastEnd, CastNotice?>{
        CastEnd.unreachable: CastNotice.unreachable,
        CastEnd.lost: CastNotice.unreachable,
        CastEnd.notGenuine: CastNotice.notGenuine,
        CastEnd.changed: CastNotice.changedDevice,
        CastEnd.noPlayer: CastNotice.noPlayer,
      };
      for (final MapEntry<CastEnd, CastNotice?> reason in reasons.entries) {
        final _Session session = await pick();
        await hear(session, CastEnded(reason.key));

        expect(service.state.hasError, isTrue);
        expect(service.state.notice, reason.value);
        // The list stays: that is where to try again.
        expect(service.state.devices, <CastDevice>[_tv, _kitchen]);
      }
    });

    test('the reason is still there when the list is opened again', () async {
      final _Session session = await casting();
      await hear(session, const CastEnded(CastEnd.takenOver));
      await service.startDiscovery();

      expect(service.state.isDiscovering, isTrue);
      expect(service.state.notice, CastNotice.stoppedElsewhere);
    });

    test('a device that was never found cannot be connected to', () async {
      await service.connect(const CastDevice(id: 'x', name: 'X'));

      expect(service.state.notice, CastNotice.unreachable);
      expect(transport.opened, isEmpty);
    });

    test('an agent that cannot start is an error like another', () async {
      await pick();
      transport.error = StateError('no core');
      await service.connect(_tv);

      expect(service.state.notice, CastNotice.unreachable);
    });
  });

  group('changing one\'s mind', () {
    test('cancelling while connecting leaves the device', () async {
      final _Session session = await pick();
      await service.disconnect();
      expect(session.said, <String>['leave']);
      expect(service.state.availability, CastAvailability.idle);

      // What it still says is nobody's business.
      await hear(session, const CastReady('f'));
      await hear(session, const CastEnded(CastEnd.lost));
      expect(service.state.availability, CastAvailability.idle);
      expect(service.state.notice, isNull);
    });

    test('cancelling before the session opened opens none', () async {
      await pick();
      pins.readGate = Completer<void>();
      final int opened = transport.opened.length;
      final Future<void> connecting = service.connect(_kitchen);
      await _settle();
      await service.disconnect();
      pins.readGate!.complete();
      await connecting;

      expect(transport.opened, hasLength(opened));
      expect(service.state.availability, CastAvailability.idle);
    });

    test('picking another device drops the first one', () async {
      playing(_a);
      final _Session first = await pick();
      final _Session second = await connect(_kitchen);
      await hear(first, const CastReady('f-tv'));

      expect(first.said, <String>['leave']);
      expect(first.loads, isEmpty);
      expect(second.loads, hasLength(1));
      expect(service.state.connectedDevice, _kitchen);
    });

    test('disposing while connecting leaves quietly', () async {
      final _Session session = await pick();
      await service.dispose();
      await hear(session, const CastReady('f'));

      expect(session.said, <String>['leave']);
    });
  });

  group('taking over from the phone', () {
    test('goes on where the phone was', () async {
      playing(_a, at: const Duration(minutes: 2));
      final _Session session = await connect();

      expect(session.loads.single.position, const Duration(minutes: 2));
      expect(session.loads.single.paused, isFalse);
      // The phone keeps playing until the device does.
      expect(service.state.isCasting, isFalse);

      await hear(session, CastAccepted(session.loads.single.id));
      expect(service.state.isCasting, isTrue);
      expect(service.playbackStatus.position, const Duration(minutes: 2));
    });

    test('a paused phone hands over a paused track', () async {
      phoneIs(const PlaybackState(
        status: PlaybackStatus.paused,
        currentTrack: _a,
        position: Duration(seconds: 30),
      ));
      final _Session session = await connect();

      expect(session.loads.single.paused, isTrue);
      expect(session.loads.single.position, const Duration(seconds: 30));
    });

    test('pausing the phone meanwhile holds on the device', () async {
      playing(_a);
      resolver.gates['a'] = Completer<void>();
      final _Session session = await connect();
      phoneIs(const PlaybackState(
        status: PlaybackStatus.paused,
        currentTrack: _a,
      ));
      await _settle();
      resolver.gates['a']!.complete();
      await _settle();
      expect(session.loads.single.paused, isTrue);

      // And once it is on its way.
      playing(_a);
      await _settle();
      expect(session.said.last, 'play');
    });

    test('a device that will not play leaves the phone alone', () async {
      playing(_a);
      final _Session session = await connect();
      await hear(session, CastRejected(session.loads.single.id));

      expect(service.state.isConnected, isTrue);
      expect(service.state.isCasting, isFalse);
      expect(service.state.notice, CastNotice.trackNotPlayed);
    });

    test('a file on the phone is not cast, and that is said', () async {
      playing(_file);
      final _Session session = await connect();

      expect(service.state.isConnected, isTrue);
      expect(service.state.isCasting, isFalse);
      expect(service.state.notice, CastNotice.localTrack);
      expect(session.loads, isEmpty);

      // The next one can be.
      playing(_a);
      await _settle();
      expect(session.loads.single.media.title, 'a');
      expect(service.state.notice, isNull);
    });

    test('a server that will not give the track is said', () async {
      playing(_a);
      resolver.error = const CastMediaException(CastMediaErrorKind.notSignedIn);
      final _Session session = await connect();
      expect(service.state.notice, CastNotice.signInNeeded);

      resolver.error = StateError('with a https://secret?api_key=TOKEN');
      playing(_b);
      await _settle();
      expect(service.state.notice, CastNotice.trackUnavailable);
      expect(session.loads, isEmpty);
    });
  });

  group('following the queue', () {
    test('a new track is loaded from its start', () async {
      final _Session session = await casting();
      playing(_b, at: const Duration(seconds: 40));
      await _settle();

      expect(session.said, <String>['pause', 'load b']);
      expect(session.loads.last.position, Duration.zero);
      expect(service.state.isCasting, isTrue);
      expect(service.playbackStatus.status, PlaybackStatus.loading);
      expect(service.playbackStatus.position, Duration.zero);

      // Until it is there, the device still talks about the one before.
      await hear(
        session,
        const CastPlaybackChanged(
          CastPlaybackStatus(status: PlaybackStatus.completed),
        ),
      );
      expect(service.playbackStatus.status, PlaybackStatus.loading);
    });

    test('the same track said again is not loaded again', () async {
      final _Session session = await casting();
      playing(_a);
      playing(_a.copyWith(title: 'Renamed'));
      await _settle();

      expect(session.said, isEmpty);
    });

    test('the same song from another server is another track', () async {
      final _Session session = await casting();
      playing(const Track(id: 'a', title: 'A', uri: 'subsonic:a'));
      await _settle();

      expect(session.said, <String>['pause', 'load a']);
    });

    test('skipping fast loads only where it stopped', () async {
      final _Session session = await casting();
      resolver.gates['b'] = Completer<void>();
      playing(_b);
      playing(_c);
      await _settle();
      resolver.gates['b']!.complete();
      await _settle();

      expect(
          session.loads.skip(1).map((_Load l) => l.media.title), <String>['c']);
      // And a late word about an older one changes nothing.
      await hear(session, CastRejected(session.loads.last.id - 1));
      expect(service.state.isCasting, isTrue);
    });

    test('a pause or a seek while a track is fetched is not lost', () async {
      final _Session session = await casting();
      resolver.gates['b'] = Completer<void>();
      playing(_b);
      await _settle();
      await service.pause();
      await service.seek(const Duration(seconds: 9));
      resolver.gates['b']!.complete();
      await _settle();

      expect(session.loads.last.paused, isTrue);
      expect(session.loads.last.position, const Duration(seconds: 9));
      // From here the agent sees to it.
      await service.play();
      expect(session.said.last, 'play');
    });

    test('a file in the queue stops the device and is said', () async {
      final _Session session = await casting();
      final List<CastPlaybackStatus> statuses = <CastPlaybackStatus>[];
      service.playbackStream.listen(statuses.add);
      playing(_file);
      await _settle();

      expect(session.said, <String>['clear']);
      expect(service.state.isCasting, isFalse);
      expect(service.state.notice, CastNotice.localTrack);
      // The other track's position isn't where this one goes on.
      expect(statuses.single, CastPlaybackStatus.idle);
    });

    test('an emptied queue stops the device', () async {
      final _Session session = await casting();
      phoneIs(const PlaybackState());
      await _settle();

      expect(session.said, <String>['clear']);
      expect(service.state.isConnected, isTrue);
      expect(service.state.isCasting, isFalse);
      expect(service.state.notice, isNull);

      playing(_a);
      await _settle();
      expect(session.said.last, 'load a');
    });
  });

  group('what the device says', () {
    test('its playback is passed on', () async {
      final _Session session = await casting();
      const CastPlaybackStatus status = CastPlaybackStatus(
        status: PlaybackStatus.paused,
        position: Duration(seconds: 41),
        duration: Duration(minutes: 3),
      );
      await hear(session, const CastPlaybackChanged(status));

      expect(service.playbackStatus, status);
    });

    test('commands go to it, and nowhere without a session', () async {
      await service.play();
      await service.seek(Duration.zero);
      await service.refresh();
      final _Session session = await casting();
      await service.pause();
      await service.play();
      await service.seek(const Duration(seconds: 5));
      await service.refresh();

      expect(session.said, <String>['pause', 'play', 'seek 5', 'refresh']);
    });

    test('a track that breaks half way goes on on the phone from there',
        () async {
      final _Session session = await casting();
      final List<Object> order = <Object>[];
      service.stateStream.listen((CastState s) => order.add(s.isCasting));
      service.playbackStream.listen((CastPlaybackStatus s) => order.add(s));
      await hear(session, CastRejected(session.loads.last.id));

      expect(order, <Object>[false, CastPlaybackStatus.idle]);
      expect(service.state.notice, CastNotice.trackNotPlayed);
    });

    test('a lost session is told before its position is forgotten', () async {
      final _Session session = await casting();
      final List<Object> order = <Object>[];
      service.stateStream.listen((CastState s) => order.add(s.notice!));
      service.playbackStream.listen((CastPlaybackStatus s) => order.add(s));
      await hear(session, const CastEnded(CastEnd.lost));

      expect(order, <Object>[
        CastNotice.connectionLost,
        CastPlaybackStatus.idle,
      ]);
      expect(service.state.connectedDevice, isNull);
    });
  });

  group('volume', () {
    test('is the device\'s, from the first word about it', () async {
      final _Session session = await pick();
      await hear(
        session,
        const CastVolumeChanged(CastVolume(level: 0.4, muted: false)),
      );
      await hear(session, const CastReady('f'));
      expect(service.state.volume, 0.4);
      expect(service.state.supportsVolumeControl, isTrue);

      session.said.clear();
      await service.volumeUp();
      await service.setVolume(3);
      await service.setMuted(true);
      expect(session.said, <String>['volume 0.5', 'volume 1.0', 'muted true']);

      await service.disconnect();
      expect(service.state.volume, isNull);
    });

    test('a fixed one is left alone', () async {
      final _Session session = await casting();
      await hear(
        session,
        const CastVolumeChanged(
          CastVolume(level: 1, muted: false, controllable: false),
        ),
      );
      await service.setVolume(0.2);
      await service.volumeDown();
      await service.setMuted(true);

      expect(session.said, isEmpty);
      expect(service.state.supportsVolumeControl, isFalse);
      expect(service.state.isCasting, isTrue);
    });
  });

  // With the controller the app plays through, instead of a phone the test
  // moves by hand.
  group('coming back to the phone', () {
    late FakePlaybackController local;
    late DefaultCastService cast;
    late ActivePlaybackController player;

    setUp(() async {
      local = FakePlaybackController();
      cast = DefaultCastService(
        discovery: discovery,
        transport: transport,
        mediaResolver: resolver,
        pins: pins,
        phone: () => local.state,
        phoneChanges: local.stateStream,
      );
      player = ActivePlaybackController(local: local, cast: cast);
      addTearDown(() async {
        await player.dispose();
        await cast.dispose();
      });
    });

    Future<_Session> play() async {
      await player.playTracks(const <Track>[_a, _b]);
      await cast.startDiscovery();
      discovery.network!.add(const <CastReceiver>[
        CastReceiver(device: _tv, host: '192.168.1.2', port: 8009),
      ]);
      await _settle();
      await cast.connect(_tv);
      await _settle();
      final _Session session = transport.sessions.last;
      await hear(session, const CastReady('f'));
      await hear(session, CastAccepted(session.loads.last.id));
      await hear(
        session,
        const CastPlaybackChanged(
          CastPlaybackStatus(
            status: PlaybackStatus.paused,
            position: Duration(seconds: 40),
          ),
        ),
      );
      expect(player.activeOutput, ActivePlaybackOutput.cast);
      expect(local.isSuspended, isTrue);
      return session;
    }

    void expectHandedBack(Duration at) {
      expect(player.activeOutput, ActivePlaybackOutput.local);
      expect(local.isSuspended, isFalse);
      expect(local.lastResumeAt, at);
      expect(local.lastResumePlay, isFalse);
    }

    test('a lost device leaves off where it was, without starting', () async {
      final _Session session = await play();
      await hear(session, const CastEnded(CastEnd.lost));

      expectHandedBack(const Duration(seconds: 40));
      expect(player.state.currentTrack, _a);
    });

    test('so does disconnecting', () async {
      await play();
      await cast.disconnect();
      await _settle();

      expectHandedBack(const Duration(seconds: 40));
    });

    test('a track the device never played starts over', () async {
      final _Session session = await play();
      await player.skipToNext();
      await _settle();
      expect(session.loads.last.media.title, 'b');
      await hear(session, const CastEnded(CastEnd.lost));

      expectHandedBack(Duration.zero);
      expect(player.state.currentTrack, _b);
    });
  });
}
