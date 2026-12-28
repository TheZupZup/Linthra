import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linthra/core/models/webdav_session.dart';
import 'package:linthra/core/native/api/webdav.dart';
import 'package:linthra/core/repositories/secure_storage_exception.dart';
import 'package:linthra/core/sources/source_availability.dart';
import 'package:linthra/core/sources/webdav/webdav_exception.dart';
import 'package:linthra/data/repositories/in_memory_webdav_session_store.dart';
import 'package:linthra/data/repositories/webdav_session_store_provider.dart';
import 'package:linthra/features/settings/source/server_check.dart';
import 'package:linthra/features/settings/webdav/webdav_settings_controller.dart';
import 'package:linthra/features/settings/webdav/webdav_settings_providers.dart';
import 'package:linthra/features/settings/webdav/webdav_settings_state.dart';

import '../../../core/sources/webdav/fake_webdav_client.dart';

// Dropping an attempt at every step is covered for all the providers together
// in disconnect_stuck_server_test.dart.

const String _address = 'https://nas.example.com/dav';
const String _password = 'hunter2';

const WebDavSession _saved = WebDavSession(
  address: _address,
  username: 'alice',
  password: _password,
  musicFolder: 'Music',
  musicFolderLabel: 'Music',
);

/// A keyring a test can break.
class _Keyring extends InMemoryWebDavSessionStore {
  _Keyring({super.initialSession});

  Object? failure;
  Completer<void>? held;

  Future<void> _pass() async {
    await held?.future;
    if (failure case final Object failure) throw failure;
  }

  @override
  Future<WebDavSession?> read() async {
    await _pass();
    return super.read();
  }

  @override
  Future<void> write(WebDavSession session) async {
    await _pass();
    return super.write(session);
  }

  @override
  Future<void> clear() async {
    await _pass();
    return super.clear();
  }
}

const SecureStorageException _locked = SecureStorageException(
  operation: SecureStorageOperation.write,
  failure: SecureStorageFailure.locked,
);

void main() {
  late FakeWebDavServer server;
  late _Keyring keyring;
  late ProviderContainer app;

  Future<void> start({WebDavSession? saved}) async {
    server = FakeWebDavServer();
    keyring = _Keyring(initialSession: saved);
    app = ProviderContainer(
      overrides: <Override>[
        webDavClientFactoryProvider
            .overrideWithValue((WebDavSession s) => server.connect(s)),
        webDavSessionStoreProvider.overrideWithValue(keyring),
      ],
    );
    addTearDown(app.dispose);
    await app.read(webDavSettingsControllerProvider.notifier).ensureLoaded();
  }

  WebDavSettingsController controller() =>
      app.read(webDavSettingsControllerProvider.notifier);
  WebDavSettingsState state() => app.read(webDavSettingsControllerProvider);

  Future<WebDavConnectResult> connect({
    String url = _address,
    bool allowCleartext = false,
    String? trustedCertificate,
  }) =>
      controller().connect(
        url: url,
        username: ' alice ',
        password: _password,
        allowCleartext: allowCleartext,
        trustedCertificate: trustedCertificate,
      );

  test('a server that answers is saved, and comes back on the next start',
      () async {
    await start();
    expect(await connect(), WebDavConnectResult.connected);

    expect(state().address, _address);
    expect(state().username, 'alice');
    final WebDavSession? saved = await keyring.read();
    expect(saved!.password, _password);
    expect(saved.allowCleartext, isFalse);
    expect(saved.pinnedCertificate, isNull);

    await start(saved: saved);
    expect(state().address, _address);
  });

  test('an address with a password in it is never asked or saved', () async {
    await start();
    expect(
      await connect(url: 'https://alice:$_password@nas.example.com'),
      WebDavConnectResult.failed,
    );
    expect(server.sessions, isEmpty);
    expect(await keyring.read(), isNull);
    expect(state().errorMessage, isNot(contains(_password)));
  });

  test('the password goes over http only once the user has said so', () async {
    await start();
    server.refuse = (WebDavSession session) => session.allowCleartext
        ? null
        : const WebDavException(WebdavProblem.cleartext);

    expect(await connect(), WebDavConnectResult.needsCleartextConsent);
    expect(state().isConnected, isFalse);
    expect(state().isBusy, isFalse);
    expect(await keyring.read(), isNull);

    expect(await connect(allowCleartext: true), WebDavConnectResult.connected);
    expect((await keyring.read())!.allowCleartext, isTrue);

    // The yes was for that server: the next sign-in asks again.
    await controller().clear();
    expect(await connect(), WebDavConnectResult.needsCleartextConsent);
  });

  test('a certificate is trusted only once the user has seen it', () async {
    await start();
    server.refuse = (WebDavSession session) =>
        session.pinnedCertificate == nasCertificate.sha256
            ? null
            : const WebDavException(
                WebdavProblem.insecure,
                certificate: nasCertificate,
              );

    expect(await connect(), WebDavConnectResult.needsCertificateTrust);
    expect(controller().refusedCertificate, nasCertificate);
    expect(await keyring.read(), isNull);

    expect(
      await connect(trustedCertificate: nasCertificate.sha256),
      WebDavConnectResult.connected,
    );
    expect(state().trustsOwnCertificate, isTrue);
    expect(controller().refusedCertificate, isNull);

    await controller().clear();
    expect(await connect(), WebDavConnectResult.needsCertificateTrust);
  });

  test('an insecure connection with no certificate to show just fails',
      () async {
    await start();
    server.refuse = (_) => const WebDavException(WebdavProblem.insecure);
    expect(await connect(), WebDavConnectResult.failed);
    expect(state().errorMessage, isNotNull);
  });

  test('every way a server can fail ends the attempt with words for it',
      () async {
    await start();
    final Set<String> said = <String>{};
    final List<Object> failures = <Object>[
      for (final WebdavProblem problem in WebdavProblem.values)
        if (problem != WebdavProblem.cleartext) WebDavException(problem),
      const WebDavException(WebdavProblem.serverError, status: 507),
      ArgumentError('$_address $_password'),
    ];
    for (final Object failure in failures) {
      server.refuse = (_) => failure;
      expect(await connect(), WebDavConnectResult.failed, reason: '$failure');
      expect(state().isBusy, isFalse);
      final String message = state().errorMessage!;
      expect(message, isNot(contains(_password)));
      expect(message, isNot(contains('nas.example.com')));
      said.add(message);
    }
    // The core breaking and an error nobody foresaw share theirs.
    expect(said, hasLength(failures.length - 1));
  });

  test('a sign-in the keyring refuses is not used', () async {
    await start();
    keyring.failure = _locked;
    expect(await connect(), WebDavConnectResult.failed);
    expect(state().isConnected, isFalse);
    expect(state().errorMessage, contains('WebDAV'));
    expect(controller().session, isNull);
  });

  test('a keyring that is locked at start is said, not taken for signed out',
      () async {
    server = FakeWebDavServer();
    keyring = _Keyring(initialSession: _saved)..failure = _locked;
    app = ProviderContainer(
      overrides: <Override>[
        webDavSessionStoreProvider.overrideWithValue(keyring),
      ],
    );
    addTearDown(app.dispose);
    await controller().ensureLoaded();
    expect(state().isConnected, isFalse);
    expect(state().errorMessage, isNotNull);
  });

  test('a password that stays in the keyring is said to', () async {
    await start(saved: _saved);
    keyring.failure = _locked;
    await controller().clear();
    expect(state().isConnected, isTrue);
    expect(state().errorMessage, isNotNull);

    keyring.failure = null;
    await controller().clear();
    expect(state().isConnected, isFalse);
    expect(await keyring.read(), isNull);
  });

  group('the music folder', () {
    test('is kept with the session', () async {
      await start(saved: _saved);
      await controller().chooseMusicFolder('Caf%C3%A9', label: 'Café');
      expect(state().musicFolder, 'Café');
      final WebDavSession? saved = await keyring.read();
      expect(saved!.musicFolder, 'Caf%C3%A9');
      expect(saved.password, _password);
    });

    test('stays what it was when the new one cannot be saved', () async {
      await start(saved: _saved);
      keyring.failure = _locked;
      await controller().chooseMusicFolder('Photos', label: 'Photos');
      expect(state().musicFolder, 'Music');
      expect(state().errorMessage, isNotNull);
      expect(controller().session!.musicFolder, 'Music');
    });

    test('chosen just before signing out does not bring the server back',
        () async {
      await start(saved: _saved);
      keyring.held = Completer<void>();
      final Future<void> choosing =
          controller().chooseMusicFolder('Photos', label: 'Photos');
      await pumpEventQueue();
      final Future<void> leaving = controller().clear();
      keyring.held!.complete();
      await choosing;
      await leaving;
      expect(state().isConnected, isFalse);
      expect(controller().session, isNull);
      expect(await keyring.read(), isNull);
    });

    test('is what the server check asks for', () async {
      await start(saved: _saved);
      final provider = serverCheckProvider(CheckedServer.webdav);
      app.listen(provider, (_, __) {});
      await app.read(provider.notifier).check();
      expect(server.asked.toSet(), <String>{'Music'});
      expect(app.read(provider), SourceAvailability.available);

      for (final (WebdavProblem problem, SourceAvailability expected)
          in <(WebdavProblem, SourceAvailability)>[
        (WebdavProblem.unreachable, SourceAvailability.unreachable),
        (WebdavProblem.timedOut, SourceAvailability.unreachable),
        (WebdavProblem.loginRefused, SourceAvailability.authenticationError),
        (
          WebdavProblem.certificateChanged,
          SourceAvailability.authenticationError
        ),
      ]) {
        server.refuse = (_) => WebDavException(problem);
        await app.read(provider.notifier).check();
        expect(app.read(provider), expected, reason: problem.name);
      }
    });
  });
}
