import 'dart:async';

import 'package:bonsoir/bonsoir.dart';

import '../../native/api/cast.dart';
import 'cast_discovery.dart';

/// [CastDiscovery] over mDNS, through the platform's own service (Android's
/// NsdManager, Bonjour on iOS). No Google Play Services involved.
class BonsoirCastDiscovery implements CastDiscovery {
  const BonsoirCastDiscovery();

  static const String _type = '_googlecast._tcp';

  @override
  Stream<CastAnswer> search() {
    final BonsoirDiscovery discovery =
        BonsoirDiscovery(type: _type, printLogs: false);
    StreamSubscription<BonsoirDiscoveryEvent>? events;
    late final StreamController<CastAnswer> out;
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
          final CastAnswer? answer = answerOf(service);
          if (answer != null) out.add(answer);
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

    out = StreamController<CastAnswer>(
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

  /// What a resolved service says, or null when it doesn't say where it is.
  static CastAnswer? answerOf(BonsoirService service) {
    if (service is! ResolvedBonsoirService) return null;
    final String? host = service.host;
    if (host == null) return null;
    return CastAnswer(
      service: service.name,
      host: host,
      port: service.port,
      id: service.attributes['id'],
      name: service.attributes['fn'],
      model: service.attributes['md'],
    );
  }
}
