import '../models/webdav_session.dart';

/// Keeps the one [WebDavSession] across restarts.
///
/// The session holds the password, so the production binding encrypts it on
/// the device and nothing else may store one.
abstract interface class WebDavSessionStore {
  /// The saved session, or null when there is none or the record is damaged.
  Future<WebDavSession?> read();

  Future<void> write(WebDavSession session);

  Future<void> clear();
}
