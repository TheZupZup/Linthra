import 'dart:convert';

import '../../core/models/webdav_session.dart';
import '../../core/repositories/webdav_session_store.dart';
import 'secure_session_storage.dart';

/// The production [WebDavSessionStore]: one record in the platform's secure
/// storage (Android Keystore, libsecret on Linux).
///
/// A damaged record reads as null, "not connected". A store that is locked,
/// missing or denied throws a `SecureStorageException` instead, so the user
/// can be told.
class SecureWebDavSessionStore implements WebDavSessionStore {
  const SecureWebDavSessionStore({
    SecureSessionStorage storage = const SecureSessionStorage(),
  }) : _storage = storage;

  final SecureSessionStorage _storage;

  static const String _key = 'webdav_session_v1';

  @override
  Future<WebDavSession?> read() async {
    final String? raw = await _storage.read(key: _key);
    if (raw == null || raw.isEmpty) return null;
    try {
      final Object? decoded = jsonDecode(raw);
      return decoded is Map<String, dynamic>
          ? WebDavSession.fromJson(decoded)
          : null;
    } on FormatException {
      return null;
    }
  }

  @override
  Future<void> write(WebDavSession session) =>
      _storage.write(key: _key, value: jsonEncode(session.toJson()));

  @override
  Future<void> clear() => _storage.delete(key: _key);
}
