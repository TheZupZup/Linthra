import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/repositories/webdav_session_store.dart';
import 'in_memory_webdav_session_store.dart';
import 'secure_webdav_session_store.dart';

/// Where the WebDAV session is kept. In memory unless the app overrides it
/// with [secureWebDavSessionStoreOverride], so tests need no plugin.
final webDavSessionStoreProvider = Provider<WebDavSessionStore>((ref) {
  return InMemoryWebDavSessionStore();
});

final secureWebDavSessionStoreOverride =
    webDavSessionStoreProvider.overrideWithValue(
  const SecureWebDavSessionStore(),
);
