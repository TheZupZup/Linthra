import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linthra/core/models/webdav_session.dart';
import 'package:linthra/core/repositories/secure_storage_exception.dart';
import 'package:linthra/data/repositories/secure_webdav_session_store.dart';

// The WebDAV session holds the password itself, and the production store keeps
// it in the platform keyring through SecureSessionStorage. As in
// secure_audiobookshelf_session_store_test.dart, the keyring's own channel is
// what is driven here.

/// The real plugin channel (see secure_session_storage_test.dart for why the
/// channel, and not the plugin class, is what these tests drive).
const MethodChannel _channel =
    MethodChannel('plugins.it_nomads.com/flutter_secure_storage');

/// Channels a plaintext fallback would have to go through. Nothing in the
/// credential path may touch them.
const MethodChannel _sharedPreferences =
    MethodChannel('plugins.flutter.io/shared_preferences');
const MethodChannel _pathProvider =
    MethodChannel('plugins.flutter.io/path_provider');

const String _key = 'webdav_session_v1';

const WebDavSession _session = WebDavSession(
  address: 'https://nas.example.com/music',
  username: 'alice',
  password: 'webdav-password-do-not-leak',
  allowCleartext: true,
  pinnedCertificate: 'ab12',
  musicFolder: 'Caf%C3%A9',
  musicFolderLabel: 'Café',
);

/// The plugin's keyring warm-up failing: a locked keyring, or an unlock
/// prompt the user dismissed. Verbatim from the Linux plugin.
final PlatformException _lockedKeyring = PlatformException(
  code: 'Libsecret error',
  message: 'Failed to unlock the keyring',
);

/// A Secret Service that is not there at all.
final PlatformException _noSecretService = PlatformException(
  code: 'Libsecret error',
  message: 'The name org.freedesktop.secrets was not provided by any '
      '.service files (org.freedesktop.DBus.Error.ServiceUnknown)',
);

/// A stand-in for the Secret Service behind the plugin channel: one keyring
/// item per key, `read` of an absent key returns null, and a libsecret failure
/// surfaces as a `PlatformException` from every method.
class _FakeKeyring {
  final Map<String, String> items = <String, String>{};
  final List<String> methods = <String>[];

  PlatformException? failure;

  Future<Object?> handle(MethodCall call) async {
    methods.add(call.method);
    final PlatformException? error = failure;
    if (error != null) {
      throw error;
    }
    final Map<Object?, Object?> arguments =
        (call.arguments as Map<Object?, Object?>?) ?? <Object?, Object?>{};
    final String? key = arguments['key'] as String?;
    switch (call.method) {
      case 'read':
        return items[key];
      case 'write':
        items[key!] = arguments['value']! as String;
        return null;
      case 'delete':
        items.remove(key);
        return null;
      case 'containsKey':
        return items.containsKey(key);
      default:
        throw MissingPluginException('unexpected method ${call.method}');
    }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _FakeKeyring keyring;
  late List<String> fallbackChannelCalls;

  setUp(() {
    keyring = _FakeKeyring();
    fallbackChannelCalls = <String>[];
    final TestDefaultBinaryMessenger messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(_channel, keyring.handle);
    for (final MethodChannel channel in <MethodChannel>[
      _sharedPreferences,
      _pathProvider,
    ]) {
      messenger.setMockMethodCallHandler(channel, (MethodCall call) async {
        fallbackChannelCalls.add('${channel.name}#${call.method}');
        return null;
      });
    }
  });

  tearDown(() {
    final TestDefaultBinaryMessenger messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    for (final MethodChannel channel in <MethodChannel>[
      _channel,
      _sharedPreferences,
      _pathProvider,
    ]) {
      messenger.setMockMethodCallHandler(channel, null);
    }
  });

  test('the session never says its password', () {
    expect('$_session', isNot(contains(_session.password)));
    expect('$_session', isNot(contains(_session.address)));
  });

  group('SecureWebDavSessionStore through the keyring channel', () {
    test('the password reaches the keyring under the provider key, and only it',
        () async {
      const SecureWebDavSessionStore store = SecureWebDavSessionStore();
      await store.write(_session);

      expect(keyring.items.keys, <String>[_key]);
      expect(fallbackChannelCalls, isEmpty);

      final Map<String, dynamic> stored =
          jsonDecode(keyring.items[_key]!) as Map<String, dynamic>;
      expect(stored['password'], _session.password);
    });

    test('a fresh instance restores the whole session', () async {
      const SecureWebDavSessionStore store = SecureWebDavSessionStore();
      await store.write(_session);

      // A restart is a fresh store instance reading the same keyring.
      const SecureWebDavSessionStore afterRestart = SecureWebDavSessionStore();
      final WebDavSession? restored = await afterRestart.read();

      expect(restored!.toJson(), _session.toJson());
      expect(fallbackChannelCalls, isEmpty);
    });

    test('clear() signs out clean', () async {
      const SecureWebDavSessionStore store = SecureWebDavSessionStore();
      await store.write(_session);

      await store.clear();

      expect(keyring.items, isEmpty);
      expect(await store.read(), isNull);
      // Only its own key: no readAll/deleteAll over the user's keyring.
      expect(keyring.methods, <String>['write', 'delete', 'read']);
    });

    test('a locked keyring is reported, not mistaken for a signed-out user',
        () async {
      const SecureWebDavSessionStore store = SecureWebDavSessionStore();
      await store.write(_session);
      keyring.failure = _lockedKeyring;

      await expectLater(
        store.read(),
        throwsA(
          isA<SecureStorageException>().having(
            (SecureStorageException error) => error.failure,
            'failure',
            SecureStorageFailure.locked,
          ),
        ),
      );
    });

    test('an unavailable Secret Service fails every operation, storing nothing',
        () async {
      keyring.failure = _noSecretService;
      const SecureWebDavSessionStore store = SecureWebDavSessionStore();

      await expectLater(
          store.write(_session), throwsA(isA<SecureStorageException>()));
      await expectLater(store.read(), throwsA(isA<SecureStorageException>()));
      await expectLater(store.clear(), throwsA(isA<SecureStorageException>()));

      expect(keyring.items, isEmpty);
      expect(fallbackChannelCalls, isEmpty);
    });

    test("a write failure doesn't carry the password onward", () async {
      keyring.failure = PlatformException(
        code: 'Libsecret error',
        message: 'could not store ${_session.password}',
        details: _session.password,
      );
      const SecureWebDavSessionStore store = SecureWebDavSessionStore();

      Object? thrown;
      try {
        await store.write(_session);
      } catch (error) {
        thrown = error;
      }

      expect(thrown, isA<SecureStorageException>());
      expect('$thrown', isNot(contains(_session.password)));
    });

    test('a corrupt record reads as signed out', () async {
      const SecureWebDavSessionStore store = SecureWebDavSessionStore();
      final String whole = jsonEncode(_session.toJson());
      for (final String corrupt in <String>[
        'not json',
        '[]',
        whole.replaceFirst('"password":"', '"passwd":"'),
        whole.replaceFirst('"allowCleartext":true', '"allowCleartext":"yes"'),
        whole.replaceFirst('"https://nas.example.com/music"', '""'),
        // Read without its pin, it would trust the usual authorities.
        whole.replaceFirst('"ab12"', '7'),
      ]) {
        keyring.items[_key] = corrupt;

        expect(await store.read(), isNull, reason: corrupt);
      }
    });
  });
}
