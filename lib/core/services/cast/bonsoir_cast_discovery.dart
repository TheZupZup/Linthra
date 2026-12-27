import 'dart:async';

import 'package:bonsoir/bonsoir.dart';

import '../../models/cast_state.dart';
import 'cast_containment.dart';
import 'cast_discovery.dart';

/// [CastDiscovery] over mDNS, through the platform's own service (Android's
/// NsdManager, Bonjour on iOS). No Google Play Services involved.
///
/// While [CastContainment] is active it searches for nothing.
class BonsoirCastDiscovery implements CastDiscovery {
  const BonsoirCastDiscovery();

  static const String _type = '_googlecast._tcp';

  @override
  Stream<List<CastReceiver>> search() {
    if (CastContainment.isActive) {
      throw CastContainmentError('receiver discovery');
    }
    final Map<String, CastReceiver> found = <String, CastReceiver>{};
    final BonsoirDiscovery discovery =
        BonsoirDiscovery(type: _type, printLogs: false);
    StreamSubscription<BonsoirDiscoveryEvent>? events;
    late final StreamController<List<CastReceiver>> out;
    bool cancelled = false;

    void onEvent(BonsoirDiscoveryEvent event) {
      final BonsoirService? service = event.service;
      if (service == null) return;
      switch (event.type) {
        case BonsoirDiscoveryEventType.discoveryServiceFound:
          unawaited(
            service
                .resolve(discovery.serviceResolver)
                .then<void>((_) {}, onError: (Object _) {}),
          );
        case BonsoirDiscoveryEventType.discoveryServiceResolved:
          final CastReceiver? receiver = receiverOf(service);
          if (receiver == null) return;
          found[receiver.device.id] = receiver;
          out.add(found.values.toList(growable: false));
        // "Lost" isn't acted on: the plugin also sends it just before it finds
        // the same device again with more details, and a search is short.
        default:
          break;
      }
    }

    Future<void> start() async {
      try {
        await discovery.ready;
        if (cancelled) return;
        events = discovery.eventStream!.listen(onEvent, onError: out.addError);
        await discovery.start();
        // Cancelled while it was starting: the stop came too early for it.
        if (cancelled) await discovery.stop();
      } catch (error) {
        if (!cancelled) out.addError(error);
      }
    }

    out = StreamController<List<CastReceiver>>(
      onListen: () => unawaited(start()),
      onCancel: () async {
        cancelled = true;
        await events?.cancel();
        try {
          await discovery.stop();
        } catch (_) {
          // It never got going, or stopped by itself.
        }
      },
    );
    return out.stream;
  }

  /// The device behind a resolved service, or null when it can't be used: the
  /// agent speaks IPv4, as every Cast device does.
  static CastReceiver? receiverOf(BonsoirService service) {
    if (service is! ResolvedBonsoirService) return null;
    final String? host = service.host;
    if (host == null || !_ipv4.hasMatch(host)) return null;
    // `id` stays the same when the device is renamed or gets another address,
    // which is what remembering a device needs.
    final String id = _text(service.attributes['id']) ?? service.name;
    final String name = _text(service.attributes['fn']) ??
        _text(service.attributes['md']) ??
        service.name;
    return CastReceiver(
      device: CastDevice(id: id, name: name),
      host: host,
      port: service.port,
    );
  }

  static final RegExp _ipv4 = RegExp(r'^\d{1,3}(\.\d{1,3}){3}$');

  static String? _text(String? value) =>
      value == null || value.trim().isEmpty ? null : value.trim();
}
