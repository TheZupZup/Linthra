import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import '../../../core/lifecycle/app_visibility.dart';
import '../../../core/native/rust_http_client.dart';
import '../../../core/platform/host_platform.dart';
import '../../../core/services/local_network/local_network_access.dart';
import '../../../core/services/local_network/local_network_address.dart';
import '../../../core/services/local_network/local_network_permission.dart';
import '../../../data/repositories/host_platform_provider.dart';
import '../audiobookshelf/audiobookshelf_settings_controller.dart';
import '../jellyfin/jellyfin_settings_controller.dart';
import '../plex/plex_settings_controller.dart';
import '../subsonic/subsonic_settings_controller.dart';
import '../webdav/webdav_settings_controller.dart';

/// Android 17's local network permission on Android; a no-op that always
/// answers "not required" everywhere else.
final localNetworkPermissionProvider = Provider<LocalNetworkPermission>((ref) {
  return ref.watch(hostPlatformProvider).isAndroid
      ? const MethodChannelLocalNetworkPermission()
      : const UnsupportedLocalNetworkPermission();
});

/// Counts the times the user granted local network access in this session.
/// Whatever was held back while it was missing (the Jellyfin availability
/// probe, the Connections card) listens to this and tries again.
class LocalNetworkGrants extends Notifier<int> {
  @override
  int build() => 0;

  void granted() => state++;
}

final localNetworkGrantsProvider =
    NotifierProvider<LocalNetworkGrants, int>(LocalNetworkGrants.new);

/// Whether a VPN tunnel is up, which [LocalNetworkAccess] reads before it
/// refuses a local address. A provider so tests don't depend on the machine's
/// own interfaces.
final localNetworkVpnProbeProvider =
    Provider<Future<bool> Function()>((ref) => vpnInterfaceUp);

/// The one gate every server connection goes through. See [LocalNetworkAccess]
/// for when it asks and when it only reports.
final localNetworkAccessProvider = Provider<LocalNetworkAccess>((ref) {
  final LocalNetworkAccess access = LocalNetworkAccess(
    permission: ref.watch(localNetworkPermissionProvider),
    isVpnUp: ref.watch(localNetworkVpnProbeProvider),
    isAppVisible: () => ref.read(appVisibilityProvider),
    onGranted: () => ref.read(localNetworkGrantsProvider.notifier).granted(),
  );
  ref.listen<bool>(appVisibilityProvider, (bool? previous, bool visible) {
    if (visible && previous == false) access.onAppShown();
  });
  return access;
});

/// How Navidrome/Subsonic, Jellyfin, Plex (server and plex.tv) and
/// Audiobookshelf requests and the covers the artwork caches fetch travel, as
/// a new client for each user (the folder browsers and the caches close
/// their own).
///
/// On Linux and Android they go out through the Rust core ([RustHttpClient]),
/// with TLS checked by the platform's own trust store: the system's CA bundle
/// on Linux (native/linthra_core/tests/tls_*.rs), Android's trust manager on
/// Android, which follows network_security_config.xml and so trusts the CAs
/// the user installed. That config also allows cleartext app-wide, which the
/// Rust core matches: it sends plain `http://` to whatever address it is
/// given, as the platform's HTTP stack did here. Elsewhere through
/// `package:http`.
final serverTransportProvider = Provider<http.Client Function()>((ref) {
  return switch (ref.watch(hostPlatformProvider)) {
    HostPlatform.linux || HostPlatform.android => RustHttpClient.new,
    _ => http.Client.new,
  };
});

/// How tracks saved for offline use are downloaded from Jellyfin,
/// Navidrome/Subsonic and Plex: through the Rust core on Linux and Android,
/// as [serverTransportProvider], but with no overall time or size limit,
/// since a lossless track can take minutes and be hundreds of megabytes. The
/// downloaders stop a body that stalls.
final serverDownloadTransportProvider = Provider<http.Client Function()>((ref) {
  return switch (ref.watch(hostPlatformProvider)) {
    HostPlatform.linux || HostPlatform.android => RustHttpClient.downloads,
    _ => http.Client.new,
  };
});

/// The [http.Client] a server client (Jellyfin, Navidrome/Subsonic, Plex,
/// Audiobookshelf) talks through: a plain client behind the local network
/// gate, so a request Android 17 would block fails at once with the reason
/// instead of timing out. It never prompts; the prompts belong to the user's
/// own actions.
///
/// [transport] is how the requests travel: a plain `package:http` client
/// unless the caller hands another (see [serverTransportProvider]).
http.Client guardedServerHttpClient(Ref ref, {http.Client? transport}) =>
    LocalNetworkGuardedClient(
        transport ?? http.Client(), ref.watch(localNetworkAccessProvider));

/// For a connection the user just asked for (Test connection, Sign in,
/// Connect): asks for local network access when [rawUrl] is on the local
/// network and Android can still show the dialog, then throws
/// [LocalNetworkBlockedException] if access stays off. Returns quietly for an
/// internet server, an address that doesn't resolve, or a device where the
/// permission doesn't apply.
Future<void> requireLocalNetworkFor(Ref ref, String rawUrl) async {
  final Uri? server = serverUriForLocalNetworkCheck(rawUrl);
  if (server == null) return;
  final LocalNetworkPermissionStatus? blocker = await ref
      .read(localNetworkAccessProvider)
      .blockerFor(server, prompt: LocalNetworkPrompt.userAction);
  if (blocker != null) throw LocalNetworkBlockedException(blocker);
}

/// [rawUrl] as typed into a server field, read leniently enough to find its
/// host even when it was typed as a bare address and port, with no scheme yet.
/// `null` when there's no host.
Uri? serverUriForLocalNetworkCheck(String rawUrl) {
  final String trimmed = rawUrl.trim();
  if (trimmed.isEmpty) return null;
  final Uri? uri =
      Uri.tryParse(trimmed.contains('://') ? trimmed : 'http://$trimmed');
  if (uri == null || uri.host.isEmpty) return null;
  return uri;
}

/// Whether the Connections screen should offer local network access: the
/// permission is enforced and not granted, and at least one configured server
/// resolves to a local address. `null` when there is nothing to offer.
///
/// Auto-disposed, so leaving and reopening Connections asks Android again.
final localNetworkAccessNeededProvider =
    FutureProvider.autoDispose<LocalNetworkPermissionStatus?>((ref) async {
  ref.watch(localNetworkGrantsProvider);
  final LocalNetworkAccess access = ref.watch(localNetworkAccessProvider);
  // Every watch before the first await, so a sign-in or sign-out reruns this.
  final List<String?> servers = <String?>[
    ref.watch(jellyfinSettingsControllerProvider
        .select((s) => s.isConnected ? s.baseUrl : null)),
    ref.watch(subsonicSettingsControllerProvider
        .select((s) => s.isConnected ? s.baseUrl : null)),
    ref.watch(plexSettingsControllerProvider
        .select((s) => s.isConnected ? s.baseUrl : null)),
    ref.watch(audiobookshelfSettingsControllerProvider
        .select((s) => s.isConnected ? s.baseUrl : null)),
    ref.watch(webDavSettingsControllerProvider.select((s) => s.address)),
  ];
  final LocalNetworkPermissionStatus status = await access.status();
  if (status.allowsLocalNetwork ||
      status == LocalNetworkPermissionStatus.unknown) {
    return null;
  }
  for (final String? url in servers) {
    final String? host = url == null ? null : Uri.tryParse(url)?.host;
    if (host == null || host.isEmpty) continue;
    if (await access.localityOf(host) == HostLocality.local) return status;
  }
  return null;
});
