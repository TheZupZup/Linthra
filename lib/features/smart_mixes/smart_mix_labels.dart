import '../../core/native/api/smart_mixes.dart';
import '../../l10n/app_localizations.dart';

/// The name a smart mix is shown under, in the app's language.
String smartMixTitle(AppLocalizations l10n, MixKind kind) => switch (kind) {
      MixKind.recentlyAdded => l10n.mixRecentlyAddedTitle,
      MixKind.recentlyPlayed => l10n.mixRecentlyPlayedTitle,
      MixKind.mostPlayed => l10n.mixMostPlayedTitle,
      MixKind.favorites => l10n.mixFavoritesTitle,
      MixKind.downloaded => l10n.mixDownloadedTitle,
      MixKind.random => l10n.mixRandomTitle,
      MixKind.neverPlayed => l10n.mixNeverPlayedTitle,
    };

/// The one-line description under a smart mix's name.
String smartMixDescription(AppLocalizations l10n, MixKind kind) =>
    switch (kind) {
      MixKind.recentlyAdded => l10n.mixRecentlyAddedDescription,
      MixKind.recentlyPlayed => l10n.mixRecentlyPlayedDescription,
      MixKind.mostPlayed => l10n.mixMostPlayedDescription,
      MixKind.favorites => l10n.mixFavoritesDescription,
      MixKind.downloaded => l10n.mixDownloadedDescription,
      MixKind.random => l10n.mixRandomDescription,
      MixKind.neverPlayed => l10n.mixNeverPlayedDescription,
    };

/// Why a mix is empty, so the screen explains itself instead of looking broken.
String smartMixEmptyHint(AppLocalizations l10n, MixKind kind) => switch (kind) {
      MixKind.recentlyAdded => l10n.mixRecentlyAddedEmptyHint,
      MixKind.recentlyPlayed => l10n.mixRecentlyPlayedEmptyHint,
      MixKind.mostPlayed => l10n.mixMostPlayedEmptyHint,
      MixKind.favorites => l10n.mixFavoritesEmptyHint,
      MixKind.downloaded => l10n.mixDownloadedEmptyHint,
      MixKind.random => l10n.mixRandomEmptyHint,
      MixKind.neverPlayed => l10n.mixNeverPlayedEmptyHint,
    };
