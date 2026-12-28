import 'package:flutter/foundation.dart';

/// How far along the cast subsystem is, independent of any cast SDK.
///
/// [unavailable] is the honest state when no cast backend is wired (the shipped
/// default on platforms without Chromecast support, and in tests). The
/// remaining values are driven by the real backend
/// ([DefaultCastService] over a [CastTransport]) once it is active.
enum CastAvailability {
  /// No cast backend is present, so casting cannot be started at all.
  unavailable,

  /// A backend exists and is ready, but no discovery/connection is in progress.
  idle,

  /// Actively scanning for nearby cast devices.
  discovering,

  /// A device was picked and a session is being established.
  connecting,

  /// Connected to a device; playback should be handed off to it.
  connected,

  /// Discovery or connection failed. [CastState.notice] says why.
  error,
}

/// Something the cast sheet has to say. Worded by the UI (`castNoticeText`), in
/// the user's language.
enum CastNotice {
  /// The network couldn't be searched.
  searchFailed,

  /// Android doesn't let Linthra on the local network (Android 17 asks).
  localNetworkOff,

  /// The device can't be reached.
  unreachable,

  /// The device couldn't prove it is a genuine Cast device.
  notGenuine,

  /// It isn't the device that was used under this name before.
  changedDevice,

  /// What device this was before can't be read or written, so it can't be
  /// checked.
  cannotRemember,

  /// The device is there, and wouldn't start its player.
  noPlayer,

  /// The connection to the device was lost.
  connectionLost,

  /// Casting was stopped, or taken over, from somewhere else.
  stoppedElsewhere,

  /// The current track is a file on this device.
  localTrack,

  /// The track's server needs a new sign-in.
  signInNeeded,

  /// The track's server can't provide it right now.
  trackUnavailable,

  /// The device wouldn't play the track.
  trackNotPlayed,
}

/// A discoverable cast target (e.g. a Chromecast). Identity is its [id] so the
/// UI can highlight the connected device regardless of list reordering.
@immutable
class CastDevice {
  const CastDevice({required this.id, required this.name});

  final String id;
  final String name;

  @override
  bool operator ==(Object other) =>
      identical(this, other) || (other is CastDevice && other.id == id);

  @override
  int get hashCode => id.hashCode;
}

/// An immutable snapshot of the cast subsystem the UI renders from, mirroring
/// the shape of [PlaybackState]: the UI reads this and drives a [CastService],
/// never a cast SDK directly. That keeps the now-playing screen identical
/// whether casting is a stubbed foundation (today) or a live backend (later).
@immutable
class CastState {
  const CastState({
    this.availability = CastAvailability.unavailable,
    this.devices = const <CastDevice>[],
    this.connectedDevice,
    this.message,
    this.notice,
    this.isCasting = false,
    this.volume,
    this.muted = false,
    this.supportsVolumeControl = false,
  });

  /// The honest default: no cast backend wired, nothing reachable.
  static const CastState unavailable = CastState();

  final CastAvailability availability;

  /// Devices found so far while discovering. Empty until a backend reports any.
  final List<CastDevice> devices;

  /// The device a session is being established with or is established with
  /// ([CastAvailability.connecting] / [CastAvailability.connected]); null
  /// otherwise.
  final CastDevice? connectedDevice;

  /// Why casting is off in this build although the platform could cast (the
  /// security containment), or null. Only with [CastAvailability.unavailable].
  final String? message;

  /// What the sheet should tell the user: why it went wrong
  /// ([CastAvailability.error]), why the last session ended, or, while
  /// connected, why the current track isn't playing on the device.
  final CastNotice? notice;

  /// Whether a real handoff is in effect: connected *and* the current track's
  /// media has been loaded onto the receiver, so the receiver is the active
  /// output. False while merely connected with nothing castable loaded (e.g.
  /// the current track is a local file), so local playback is left alone in
  /// that case. The `ActivePlaybackController` watches this to decide when to
  /// silence the local engine and follow the cast session.
  final bool isCasting;

  /// The connected receiver's volume on the `0.0–1.0` scale, or null when not
  /// connected or the device hasn't reported one yet. This is the *device*
  /// volume (a Chromecast's own level), not the phone's media volume.
  final double? volume;

  /// Whether the connected receiver is muted. Only meaningful while connected.
  final bool muted;

  /// Whether the connected receiver allows volume control. False when not
  /// connected, when the device reports a fixed volume, or before its first
  /// status arrives - the volume UI shows an honest disabled state in that case.
  final bool supportsVolumeControl;

  /// Whether a device volume level is known (connected and reported), so the UI
  /// can render the current level.
  bool get hasVolume => volume != null;

  /// Whether the platform can cast at all. False when no backend is wired,
  /// which is what the UI uses to show an honest unavailable state rather than
  /// an empty device picker.
  bool get isAvailable => availability != CastAvailability.unavailable;

  bool get isConnected => availability == CastAvailability.connected;

  bool get isConnecting => availability == CastAvailability.connecting;

  bool get isDiscovering => availability == CastAvailability.discovering;

  bool get hasError => availability == CastAvailability.error;

  CastState copyWith({
    CastAvailability? availability,
    List<CastDevice>? devices,
    CastDevice? connectedDevice,
    CastNotice? notice,
    bool? isCasting,
    double? volume,
    bool? muted,
    bool? supportsVolumeControl,
  }) {
    return CastState(
      availability: availability ?? this.availability,
      devices: devices ?? this.devices,
      connectedDevice: connectedDevice ?? this.connectedDevice,
      message: message,
      notice: notice ?? this.notice,
      isCasting: isCasting ?? this.isCasting,
      volume: volume ?? this.volume,
      muted: muted ?? this.muted,
      supportsVolumeControl:
          supportsVolumeControl ?? this.supportsVolumeControl,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is CastState &&
          other.availability == availability &&
          listEquals(other.devices, devices) &&
          other.connectedDevice == connectedDevice &&
          other.message == message &&
          other.notice == notice &&
          other.isCasting == isCasting &&
          other.volume == volume &&
          other.muted == muted &&
          other.supportsVolumeControl == supportsVolumeControl);

  @override
  int get hashCode => Object.hash(
        availability,
        Object.hashAll(devices),
        connectedDevice,
        message,
        notice,
        isCasting,
        volume,
        muted,
        supportsVolumeControl,
      );
}
