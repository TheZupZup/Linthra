import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linthra/core/native/api/webdav.dart';
import 'package:linthra/core/native/linthra_bridge.dart';
import 'package:linthra/core/sources/webdav/webdav_exception.dart';
import 'package:linthra/data/repositories/in_memory_webdav_session_store.dart';
import 'package:linthra/data/repositories/webdav_scan_records.dart';
import 'package:linthra/data/repositories/webdav_session_store_provider.dart';
import 'package:linthra/features/settings/hub/connections_settings_screen.dart';
import 'package:linthra/features/settings/source/provider_summary_cards.dart';
import 'package:linthra/features/settings/webdav/webdav_settings_controller.dart';
import 'package:linthra/features/settings/webdav/webdav_settings_providers.dart';
import 'package:linthra/features/settings/webdav/webdav_settings_section.dart';
import 'package:linthra/l10n/app_localizations.dart';

import '../../../core/sources/webdav/fake_webdav_client.dart';

// The WebDAV card among the other connections.

void main() {
  late FakeWebDavServer server;
  late ProviderContainer app;

  Future<void> show(WidgetTester tester) async {
    await tester.runAsync(LinthraBridgeLoader.ensureReady);
    tester.view
      ..physicalSize = const Size(500, 3000)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    server = FakeWebDavServer();
    app = ProviderContainer(overrides: <Override>[
      webDavClientFactoryProvider.overrideWithValue(server.connect),
      webDavSessionStoreProvider
          .overrideWithValue(InMemoryWebDavSessionStore()),
      webDavIndexFileProvider.overrideWithValue(
        () async => '/nowhere/webdav_index.sqlite',
      ),
    ]);
    addTearDown(app.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: app,
        child: const MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: ConnectionsSettingsScreen(),
        ),
      ),
    );
    await tester.pump();
  }

  Finder onCard(String text) => find.descendant(
        of: find.byType(WebDavProviderCard),
        matching: find.text(text),
      );

  Future<void> connect(WidgetTester tester, {String username = 'alice'}) async {
    await app.read(webDavSettingsControllerProvider.notifier).connect(
          url: 'https://nas.example.com/dav',
          username: username,
          password: 'hunter2',
        );
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
  }

  testWidgets('it leads to the sign-in', (WidgetTester tester) async {
    await show(tester);
    expect(onCard('WebDAV / NAS'), findsOneWidget);
    expect(onCard('Not connected'), findsOneWidget);
    await tester.tap(onCard('Connect'));
    await tester.pumpAndSettle();
    expect(find.byType(WebDavSettingsSection), findsOneWidget);
  });

  testWidgets('connected, it says as whom and syncs',
      (WidgetTester tester) async {
    await show(tester);
    await connect(tester);
    expect(onCard('Connected'), findsOneWidget);
    expect(onCard('Signed in as alice'), findsOneWidget);
    expect(find.textContaining('hunter2'), findsNothing);

    await tester.tap(onCard('Sync now'));
    await tester.pump();
    expect(server.started, hasLength(1));
    await tester.pumpAndSettle();
  });

  testWidgets('a server open to anyone needs no name',
      (WidgetTester tester) async {
    await show(tester);
    await connect(tester, username: '');
    expect(onCard('Connected without an account'), findsOneWidget);
  });

  testWidgets('a server that went away can be asked again',
      (WidgetTester tester) async {
    await show(tester);
    server.before = (_) async {
      // Lets the sign-in through, and nothing after it.
      if (server.asked.length > 1) {
        throw const WebDavException(WebdavProblem.unreachable);
      }
    };
    await connect(tester);
    await tester.pumpAndSettle();
    expect(onCard('Connected'), findsNothing);
    expect(onCard('Sync now'), findsNothing);
    expect(onCard('Check again'), findsOneWidget);
  });
}
