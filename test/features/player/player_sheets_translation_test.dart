import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:linthra/core/models/playback_failure.dart';
import 'package:linthra/features/player/playback_failure_label.dart';
import 'package:linthra/features/player/player_providers.dart';
import 'package:linthra/features/player/widgets/queue_sheet.dart';
import 'package:linthra/l10n/app_localizations.dart';
import 'package:linthra/l10n/app_localizations_en.dart';
import 'package:linthra/l10n/app_localizations_fr.dart';

import 'fake_playback_controller.dart';

void main() {
  group('playbackFailureLabel', () {
    for (final AppLocalizations l10n in <AppLocalizations>[
      AppLocalizationsEn(),
      AppLocalizationsFr(),
    ]) {
      test('every kind has its own label in ${l10n.localeName}', () {
        final Set<String> labels = <String>{
          for (final PlaybackFailureKind kind in PlaybackFailureKind.values)
            playbackFailureLabel(
              l10n,
              PlaybackFailure(kind: kind, message: ''),
            ),
          playbackFailureLabel(
            l10n,
            const PlaybackFailure(
              kind: PlaybackFailureKind.playbackEngineUnavailable,
              cause: PlaybackFailureCause.audioOutputUnavailable,
              message: '',
            ),
          ),
        };
        expect(labels, hasLength(PlaybackFailureKind.values.length + 1));
      });
    }
  });

  testWidgets('the empty queue sheet is in French', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: <Override>[
          playbackControllerProvider
              .overrideWithValue(FakePlaybackController()),
        ],
        child: const MaterialApp(
          locale: Locale('fr'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(body: QueueSheet()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('File d’attente'), findsOneWidget);
    expect(find.text('Aucune lecture'), findsOneWidget);
    expect(find.text('Choisissez un titre pour lancer une file d’attente.'),
        findsOneWidget);
    expect(find.text('Queue'), findsNothing);
  });
}
