import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linthra/core/models/webdav_session.dart';
import 'package:linthra/core/native/api/webdav.dart';
import 'package:linthra/core/native/linthra_bridge.dart';
import 'package:linthra/core/sources/webdav/webdav_exception.dart';
import 'package:linthra/data/repositories/in_memory_webdav_session_store.dart';
import 'package:linthra/data/repositories/webdav_scan_records.dart';
import 'package:linthra/data/repositories/webdav_session_store_provider.dart';
import 'package:linthra/features/settings/webdav/webdav_settings_providers.dart';
import 'package:linthra/features/settings/webdav/webdav_settings_section.dart';
import 'package:linthra/l10n/app_localizations.dart';

import '../../../core/sources/webdav/fake_webdav_client.dart';

const String _password = 'hunter2-not-for-showing';

void main() {
  late FakeWebDavServer server;
  late InMemoryWebDavSessionStore store;
  late ProviderContainer app;

  setUp(() {
    server = FakeWebDavServer();
    store = InMemoryWebDavSessionStore();
  });

  Future<void> show(
    WidgetTester tester, {
    Size? size,
    String language = 'en',
  }) async {
    // Loading it takes real time, which the tester's clock doesn't give.
    await tester.runAsync(LinthraBridgeLoader.ensureReady);
    if (size != null) {
      tester.view
        ..physicalSize = size
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
    }
    app = ProviderContainer(
      overrides: <Override>[
        webDavClientFactoryProvider.overrideWithValue(server.connect),
        webDavSessionStoreProvider.overrideWithValue(store),
        webDavIndexFileProvider.overrideWithValue(
          () async => '/nowhere/webdav_index.sqlite',
        ),
      ],
    );
    addTearDown(app.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: app,
        child: MaterialApp(
          locale: Locale(language),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const Scaffold(
            body: SingleChildScrollView(child: WebDavSettingsSection()),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> signIn(
    WidgetTester tester, {
    String connect = 'Connect',
  }) async {
    final Finder fields = find.byType(TextField);
    await tester.enterText(fields.at(0), 'https://nas.example.com/dav');
    await tester.enterText(fields.at(1), 'alice');
    await tester.enterText(fields.at(2), _password);
    await tester.pump();
    await tester.ensureVisible(find.text(connect));
    await tester.tap(find.text(connect));
    await tester.pumpAndSettle();
  }

  Finder button(String label) => find.ancestor(
        of: find.text(label),
        matching: find.bySubtype<ButtonStyleButton>(),
      );
  bool enabled(WidgetTester tester, String label) =>
      tester.widget<ButtonStyleButton>(button(label)).onPressed != null;

  testWidgets('from the address to the music folder',
      (WidgetTester tester) async {
    await show(tester);
    expect(enabled(tester, 'Connect'), isFalse);
    await signIn(tester);

    // Straight to the folders, from the top.
    await tester.tap(find.text('Music'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Jazz'));
    await tester.pumpAndSettle();
    expect(find.text('12 songs directly in this folder'), findsOneWidget);
    await tester.tap(find.text('Use this folder'));
    await tester.pumpAndSettle();

    expect(find.text('Music folder: Music/Jazz'), findsOneWidget);
    expect(find.text('Signed in as alice'), findsOneWidget);
    expect((await store.read())!.musicFolder, 'Music/Jazz');
    expect(find.textContaining(_password), findsNothing);
  });

  testWidgets('the songs found show, and a sync can be asked for again',
      (WidgetTester tester) async {
    await show(tester);
    server.scans.add(<Object>[
      songBatch(<String>['a', 'b']),
    ]);
    await signIn(tester);
    // Nothing is looked for before a folder is chosen.
    expect(server.started, isEmpty);
    await tester.tap(find.text('Use this folder'));
    await tester.pumpAndSettle();
    expect(find.textContaining('2 tracks'), findsOneWidget);

    server.gate = Completer<void>();
    server.scans.add(<Object>[
      songBatch(<String>['a'], unread: 1),
    ]);
    await tester.ensureVisible(find.text('Sync library'));
    await tester.tap(find.text('Sync library'));
    await tester.pump();
    expect(find.text('Syncing…'), findsOneWidget);
    expect(find.text('Looking for songs…'), findsOneWidget);
    server.gate!.complete();
    await tester.pumpAndSettle();
    expect(find.textContaining("1 folder couldn't be read"), findsOneWidget);
    expect(enabled(tester, 'Sync library'), isTrue);
  });

  testWidgets('leaving the folders alone takes everything there',
      (WidgetTester tester) async {
    await show(tester);
    await signIn(tester);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(
      find.text('Music folder: Everything at this address'),
      findsOneWidget,
    );
  });

  testWidgets('a server open to anyone needs only its address',
      (WidgetTester tester) async {
    await show(tester);
    await tester.enterText(
      find.byType(TextField).first,
      'https://nas.example.com',
    );
    await tester.pump();
    await tester.ensureVisible(find.text('Connect'));
    await tester.tap(find.text('Connect'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.text('Connected without an account'), findsOneWidget);
  });

  testWidgets('a no to unencrypted http sends nothing more',
      (WidgetTester tester) async {
    server.refuse = (WebDavSession session) => session.allowCleartext
        ? null
        : const WebDavException(WebdavProblem.cleartext);
    await show(tester);
    await signIn(tester);
    expect(find.text('Send your password unencrypted?'), findsOneWidget);
    // Enter lands on the safe half.
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(server.sessions, hasLength(1));
    expect(await store.read(), isNull);
    // What was typed is still there, to try the https address.
    expect(find.text('https://nas.example.com/dav'), findsOneWidget);

    await tester.tap(find.text('Connect'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Connect anyway'));
    await tester.pumpAndSettle();
    expect((await store.read())!.allowCleartext, isTrue);
  });

  testWidgets('a certificate is shown before it is trusted',
      (WidgetTester tester) async {
    server.refuse = (WebDavSession session) => session.pinnedCertificate == null
        ? const WebDavException(
            WebdavProblem.insecure,
            certificate: nasCertificate,
          )
        : null;
    await show(tester);
    await signIn(tester);
    expect(find.textContaining('AB:12:CD:34:'), findsOneWidget);
    expect(find.text('Issued to: nas.example.com'), findsOneWidget);
    expect(find.text('Issued by: NAS maker'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(server.sessions, hasLength(1));
    expect(await store.read(), isNull);

    await tester.tap(find.text('Connect'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Trust it'));
    await tester.pumpAndSettle();
    expect((await store.read())!.pinnedCertificate, nasCertificate.sha256);
  });

  testWidgets('http and an own certificate on one server are asked in turn',
      (WidgetTester tester) async {
    server.refuse = (WebDavSession session) => session.pinnedCertificate == null
        ? const WebDavException(
            WebdavProblem.insecure,
            certificate: nasCertificate,
          )
        : session.allowCleartext
            ? null
            : const WebDavException(WebdavProblem.cleartext);
    await show(tester);
    await signIn(tester);
    await tester.tap(find.text('Trust it'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Connect anyway'));
    await tester.pumpAndSettle();
    final WebDavSession? saved = await store.read();
    expect(saved!.pinnedCertificate, nasCertificate.sha256);
    expect(saved.allowCleartext, isTrue);
  });

  testWidgets('a slow folder never lands on the one opened after it',
      (WidgetTester tester) async {
    await show(tester);
    await signIn(tester);
    final Completer<void> slow = Completer<void>();
    server.before = (String folder) async {
      if (folder == 'Photos') await slow.future;
    };
    await tester.tap(find.text('Photos'));
    await tester.pump();
    expect(enabled(tester, 'Use this folder'), isFalse);
    await tester.tap(find.byTooltip('Up one folder'));
    await tester.pumpAndSettle();
    slow.complete();
    await tester.pumpAndSettle();
    expect(find.text('Music'), findsOneWidget);
    await tester.tap(find.text('Use this folder'));
    await tester.pumpAndSettle();
    expect((await store.read())!.musicFolder, '');
  });

  testWidgets('a folder that fails can be tried again, or left',
      (WidgetTester tester) async {
    await show(tester);
    await signIn(tester);
    server.refuse = (_) => const WebDavException(WebdavProblem.timedOut);
    await tester.tap(find.text('Music'));
    await tester.pumpAndSettle();
    expect(find.textContaining('took too long'), findsOneWidget);
    expect(enabled(tester, 'Use this folder'), isFalse);

    server.refuse = null;
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(find.text('Jazz'), findsOneWidget);
  });

  testWidgets('closing the page while connecting breaks nothing',
      (WidgetTester tester) async {
    final Completer<void> slow = Completer<void>();
    server.before = (_) => slow.future;
    await show(tester);
    await tester.enterText(
      find.byType(TextField).first,
      'https://nas.example.com',
    );
    await tester.pump();
    await tester.ensureVisible(find.text('Connect'));
    await tester.tap(find.text('Connect'));
    await tester.pump();
    await tester.pumpWidget(
      UncontrolledProviderScope(container: app, child: const SizedBox()),
    );
    slow.complete();
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets('signing out empties the card', (WidgetTester tester) async {
    await show(tester);
    await signIn(tester);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Sign out & clear'));
    await tester.tap(find.text('Sign out & clear'));
    await tester.pumpAndSettle();
    expect(await store.read(), isNull);
    expect(find.text('https://nas.example.com/dav'), findsNothing);
    expect(find.text('alice'), findsNothing);
    // The Rust core still empties the scan's index.
    await tester.runAsync(() => Future<void>.delayed(
          const Duration(milliseconds: 100),
        ));
    await tester.pumpAndSettle();
  });

  testWidgets('the folders and the certificate fit a small phone in French',
      (WidgetTester tester) async {
    server
      ..folders = <String, List<String>>{
        '': <String>[for (int i = 0; i < 400; i++) 'Un dossier au nom long $i'],
      }
      ..refuse = (WebDavSession session) => session.pinnedCertificate == null
          ? const WebDavException(
              WebdavProblem.insecure,
              certificate: nasCertificate,
            )
          : null;
    await show(tester, size: const Size(320, 480), language: 'fr');
    await signIn(tester, connect: 'Connecter');
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('Faire confiance'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byType(ListTile).evaluate().length, inInclusiveRange(2, 40));
    await tester.tap(find.byTooltip('Fermer'));
    await tester.pumpAndSettle();
    expect((await store.read())!.musicFolder, '');
  });
}
