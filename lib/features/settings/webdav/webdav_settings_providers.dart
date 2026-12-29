import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../../core/models/webdav_session.dart';
import '../../../core/services/local_network/local_network_access.dart';
import '../../../core/services/local_network/local_network_permission.dart';
import '../../../core/sources/webdav/webdav_client.dart';
import '../local_network/local_network_providers.dart';

/// Makes the client for a WebDAV session. Tests hand in a fake.
///
/// Before each request it asks whether Android lets Linthra reach the local
/// network, as `guardedServerHttpClient` does for the other servers. It never
/// prompts: that belongs to the user pressing Connect.
final webDavClientFactoryProvider =
    Provider<WebDavClient Function(WebDavSession session)>((ref) {
  final LocalNetworkAccess access = ref.watch(localNetworkAccessProvider);
  return (WebDavSession session) => RustWebDavClient(
        session,
        beforeAsking: () async {
          final LocalNetworkPermissionStatus? blocker =
              await access.blockerFor(Uri.parse(session.address));
          if (blocker != null) throw LocalNetworkBlockedException(blocker);
        },
        // The app's own cache folder rather than `/tmp`, which is in memory on
        // many desktops.
        playingFolder: () async =>
            p.join((await getApplicationCacheDirectory()).path, 'webdav'),
      );
});
