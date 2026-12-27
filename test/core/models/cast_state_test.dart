import 'package:flutter_test/flutter_test.dart';
import 'package:linthra/core/models/cast_state.dart';

void main() {
  group('CastState', () {
    test('the default is the honest unavailable state', () {
      const state = CastState.unavailable;
      expect(state.availability, CastAvailability.unavailable);
      expect(state.isAvailable, isFalse);
      expect(state.isConnected, isFalse);
      expect(state.isConnecting, isFalse);
      expect(state.isDiscovering, isFalse);
      expect(state.hasError, isFalse);
      expect(state.devices, isEmpty);
      expect(state.message, isNull);
      expect(state.notice, isNull);
      expect(state.isCasting, isFalse);
    });

    test('isCasting marks an active handoff and rides copyWith/equality', () {
      const idle = CastState(availability: CastAvailability.connected);
      final casting = idle.copyWith(isCasting: true);
      expect(idle.isCasting, isFalse);
      expect(casting.isCasting, isTrue);
      // Differing only by isCasting must break equality, so the controller
      // sees the handoff transition.
      expect(casting, isNot(equals(idle)));
    });

    test('copyWith keeps the notice when it is not replaced', () {
      const connected = CastState(
        availability: CastAvailability.connected,
        notice: CastNotice.localTrack,
        isCasting: false,
      );
      // A volume/casting update must not silently drop the limitation notice.
      final updated = connected.copyWith(isCasting: true);
      expect(updated.notice, CastNotice.localTrack);
      expect(updated.isCasting, isTrue);
    });

    test('copyWith can replace the notice', () {
      const connected = CastState(
        availability: CastAvailability.connected,
        notice: CastNotice.localTrack,
      );
      final updated = connected.copyWith(notice: CastNotice.signInNeeded);
      expect(updated.notice, CastNotice.signInNeeded);
    });

    test('availability helpers map to the right value', () {
      expect(
        const CastState(availability: CastAvailability.idle).isAvailable,
        isTrue,
      );
      expect(
        const CastState(availability: CastAvailability.discovering)
            .isDiscovering,
        isTrue,
      );
      expect(
        const CastState(availability: CastAvailability.connecting).isConnecting,
        isTrue,
      );
      expect(
        const CastState(availability: CastAvailability.connected).isConnected,
        isTrue,
      );
      expect(
        const CastState(availability: CastAvailability.error).hasError,
        isTrue,
      );
    });

    test('an error state says why', () {
      const state = CastState(
        availability: CastAvailability.error,
        notice: CastNotice.searchFailed,
      );
      expect(state.hasError, isTrue);
      expect(state.notice, CastNotice.searchFailed);
    });

    test('equality compares availability, devices, connected device, notice',
        () {
      const a = CastDevice(id: 'a', name: 'Living Room');
      const s1 = CastState(
        availability: CastAvailability.connected,
        devices: <CastDevice>[a],
        connectedDevice: a,
        notice: CastNotice.localTrack,
      );
      const s2 = CastState(
        availability: CastAvailability.connected,
        devices: <CastDevice>[a],
        connectedDevice: a,
        notice: CastNotice.localTrack,
      );
      const different = CastState(
        availability: CastAvailability.connected,
        devices: <CastDevice>[a],
        connectedDevice: a,
        notice: CastNotice.signInNeeded,
      );

      expect(s1, equals(s2));
      expect(s1.hashCode, s2.hashCode);
      expect(s1, isNot(equals(different)));
    });

    test('CastDevice identity is its id, so list reordering is stable', () {
      const a1 = CastDevice(id: 'x', name: 'Kitchen');
      const a2 = CastDevice(id: 'x', name: 'Kitchen (renamed)');
      const b = CastDevice(id: 'y', name: 'Kitchen');
      expect(a1, equals(a2));
      expect(a1, isNot(equals(b)));
    });
  });
}
