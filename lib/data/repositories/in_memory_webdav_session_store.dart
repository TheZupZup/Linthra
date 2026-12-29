import '../../core/models/webdav_session.dart';
import '../../core/repositories/webdav_session_store.dart';

/// A [WebDavSessionStore] that forgets with the app, for tests and
/// development.
class InMemoryWebDavSessionStore implements WebDavSessionStore {
  InMemoryWebDavSessionStore({WebDavSession? initialSession})
      : _session = initialSession;

  WebDavSession? _session;

  @override
  Future<WebDavSession?> read() async => _session;

  @override
  Future<void> write(WebDavSession session) async => _session = session;

  @override
  Future<void> clear() async => _session = null;
}
