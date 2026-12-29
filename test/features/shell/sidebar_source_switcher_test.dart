import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linthra/core/sources/source_availability.dart';
import 'package:linthra/data/repositories/default_provider_store_provider.dart';
import 'package:linthra/data/repositories/in_memory_default_provider_store.dart';
import 'package:linthra/features/library/source_preference_controller.dart';
import 'package:linthra/features/settings/source/default_provider_section.dart';
import 'package:linthra/features/shell/sidebar_source_switcher.dart';
import 'package:linthra/features/shell/source_status.dart';
import 'package:linthra/features/shell/source_status_providers.dart';

/// The default source from the desktop sidebar (#426).
void main() {
  late InMemoryDefaultProviderStore store;

  ConfiguredSourceStatus status(
    String id,
    String name,
    SourceAvailability availability,
  ) =>
      ConfiguredSourceStatus(
        sourceId: id,
        name: name,
        presentation: sourceStatusPresentation(availability, sourceName: name)!,
      );

  Future<ProviderContainer> pump(
    WidgetTester tester, {
    String? initial,
    Set<String> connected = const <String>{'jellyfin', 'subsonic', 'local'},
    SourceAvailability jellyfin = SourceAvailability.available,
    bool withCard = false,
  }) async {
    store = InMemoryDefaultProviderStore(initial);
    final ProviderContainer container = ProviderContainer(
      overrides: <Override>[
        defaultProviderStoreProvider.overrideWithValue(store),
        connectedMusicSourceIdsProvider.overrideWithValue(connected),
        configuredSourceStatusesProvider.overrideWithValue(
          <ConfiguredSourceStatus>[
            status('jellyfin', 'Jellyfin', jellyfin),
            status('subsonic', 'Navidrome', SourceAvailability.available),
          ],
        ),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: Scaffold(
            body: Column(
              children: <Widget>[
                const SidebarSourceSwitcher(),
                if (withCard) const DefaultProviderSettingsSection(),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return container;
  }

  Future<void> open(WidgetTester tester) async {
    await tester.tap(find.byKey(const Key('sidebar_source_switcher')));
    await tester.pumpAndSettle();
  }

  testWidgets('is not there with a single source', (tester) async {
    await pump(tester, connected: const <String>{'jellyfin'});

    expect(find.byKey(const Key('sidebar_source_switcher')), findsNothing);
  });

  testWidgets('names the default source and offers those set up',
      (tester) async {
    await pump(tester, initial: 'subsonic');
    expect(find.text('Navidrome'), findsOneWidget);

    await open(tester);

    expect(find.text('Automatic'), findsOneWidget);
    expect(find.text('Jellyfin'), findsOneWidget);
    expect(find.text('Navidrome / Subsonic'), findsOneWidget);
    expect(find.text('Local music'), findsOneWidget);
    expect(find.text('Plex'), findsNothing);
  });

  testWidgets('a choice is saved, and Settings shows the same one',
      (tester) async {
    final ProviderContainer container = await pump(tester, withCard: true);

    await open(tester);
    await tester.tap(find.text('Jellyfin').last);
    await tester.pumpAndSettle();

    expect(container.read(defaultProviderControllerProvider), 'jellyfin');
    expect(await store.read(), 'jellyfin');
    expect(
      tester
          .widget<RadioGroup<String?>>(find.byType(RadioGroup<String?>))
          .groupValue,
      'jellyfin',
    );

    await container
        .read(defaultProviderControllerProvider.notifier)
        .setDefaultProvider('subsonic');
    await tester.pumpAndSettle();
    expect(find.text('Navidrome'), findsOneWidget);
  });

  testWidgets('goes back to Automatic', (tester) async {
    final ProviderContainer container = await pump(tester, initial: 'jellyfin');

    await open(tester);
    await tester.tap(find.text('Automatic'));
    await tester.pumpAndSettle();

    expect(container.read(defaultProviderControllerProvider), isNull);
    expect(await store.read(), isNull);
  });

  testWidgets('a server that is away says so and cannot be picked',
      (tester) async {
    final ProviderContainer container =
        await pump(tester, jellyfin: SourceAvailability.unreachable);

    await open(tester);
    await tester.tap(find.text('Jellyfin unavailable'));
    await tester.pumpAndSettle();

    expect(container.read(defaultProviderControllerProvider), isNull);
  });

  testWidgets('stands out when the chosen server is away', (tester) async {
    await pump(
      tester,
      initial: 'jellyfin',
      jellyfin: SourceAvailability.unreachable,
    );

    final BuildContext context =
        tester.element(find.byType(SidebarSourceSwitcher));
    expect(
      tester.widget<Text>(find.text('Jellyfin')).style?.color,
      Theme.of(context).colorScheme.error,
    );
  });

  testWidgets('is one button to a screen reader', (tester) async {
    final SemanticsHandle handle = tester.ensureSemantics();
    await pump(tester, initial: 'jellyfin');

    expect(
      tester.getSemantics(find.text('Jellyfin')),
      matchesSemantics(
        label: 'Jellyfin',
        tooltip: 'Default source',
        isButton: true,
        isFocusable: true,
        hasTapAction: true,
        hasFocusAction: true,
        hasExpandedState: true,
      ),
    );
    handle.dispose();
  });
}
