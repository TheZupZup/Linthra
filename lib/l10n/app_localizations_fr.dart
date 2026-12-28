// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for French (`fr`).
class AppLocalizationsFr extends AppLocalizations {
  AppLocalizationsFr([String locale = 'fr']) : super(locale);

  @override
  String get navigationLibrary => 'Bibliothèque';

  @override
  String get navigationFolders => 'Dossiers';

  @override
  String get downloadsDownloadAll => 'Tout télécharger';

  @override
  String get downloadsStatusQueued => 'En attente';

  @override
  String get downloadsStatusFailed => 'Échec du téléchargement';

  @override
  String get downloadsUnpin => 'Désépingler';

  @override
  String get downloadsKeepOffline => 'Garder hors ligne';

  @override
  String get downloadsDownload => 'Télécharger';

  @override
  String downloadsStarted(String label) {
    return 'Téléchargement de « $label ».';
  }

  @override
  String get downloadsView => 'Voir';

  @override
  String get downloadsStop => 'Arrêter';

  @override
  String get downloadsLoading => 'Chargement des téléchargements';

  @override
  String get downloadsLoadFailed => 'Impossible de charger les téléchargements';

  @override
  String get downloadsLoadFailedHint =>
      'Un problème est survenu à la lecture de vos téléchargements. Réessayez plus tard.';

  @override
  String get downloadsNone => 'Rien de téléchargé';

  @override
  String get downloadsNoneHint =>
      'Les téléchargements que vous lancez apparaîtront ici.';

  @override
  String get downloadsInProgress => 'En cours';

  @override
  String get downloadsDownloaded => 'Téléchargés';

  @override
  String get downloadsRetry => 'Réessayer le téléchargement';

  @override
  String get downloadsCancel => 'Annuler le téléchargement';

  @override
  String get downloadsRemove => 'Supprimer le téléchargement';

  @override
  String get downloadsWifiOnly =>
      'Les téléchargements sont limités au Wi-Fi. Activez « Autoriser les données mobiles » dans les Réglages pour télécharger en données mobiles.';

  @override
  String get downloadsOfflineQueued =>
      'Vous êtes hors ligne. Ce téléchargement démarrera automatiquement au retour de la connexion.';

  @override
  String downloadsOfflineQueuedMany(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'Vous êtes hors ligne. Ils démarreront automatiquement au retour de la connexion.',
      one:
          'Vous êtes hors ligne. Il démarrera automatiquement au retour de la connexion.',
    );
    return '$_temp0';
  }

  @override
  String get downloadsCacheFull =>
      'Pas assez d’espace de cache. Libérez de l’espace ou augmentez la limite du cache dans les Réglages, puis réessayez.';

  @override
  String get downloadsRecordNotSaved =>
      'Impossible d’enregistrer le téléchargement. L’espace de stockage de votre appareil est peut-être plein. Libérez de l’espace, puis réessayez.';

  @override
  String get downloadsNothingToDownload => 'Rien à télécharger.';

  @override
  String downloadsAllAlreadyOffline(String label) {
    return 'Tous les titres de « $label » sont déjà disponibles hors ligne.';
  }

  @override
  String downloadsQueued(int count, String label) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count titres de « $label » sont en file d’attente.',
      one: '1 titre de « $label » est en file d’attente.',
    );
    return '$_temp0';
  }

  @override
  String downloadsNotEnoughSpace(String progress, String note) {
    return '$progress Il n’y a pas assez d’espace de cache pour le reste. Libérez de l’espace ou augmentez la limite du cache dans les Réglages.$note';
  }

  @override
  String downloadsStopped(String progress, String note) {
    return 'Arrêté. $progress$note';
  }

  @override
  String downloadsAllAvailable(int count, String label) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Les $count titres de « $label » sont disponibles hors ligne.',
      one: '« $label » est disponible hors ligne.',
    );
    return '$_temp0';
  }

  @override
  String downloadsProgressSentence(int done, int total, String label) {
    return '$done titres sur $total téléchargés depuis « $label ».';
  }

  @override
  String downloadsQueuedForLater(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: ' $count sont en file d’attente.',
      one: ' 1 est en file d’attente.',
    );
    return '$_temp0';
  }

  @override
  String downloadsFailedRetry(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: ' $count ont échoué. Réessayez-les depuis Téléchargements.',
      one: ' 1 a échoué. Réessayez-le depuis Téléchargements.',
    );
    return '$_temp0';
  }

  @override
  String downloadsTooLarge(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: ' $count étaient trop volumineux pour la limite du cache.',
      one: ' 1 était trop volumineux pour la limite du cache.',
    );
    return '$_temp0';
  }

  @override
  String downloadsEvicted(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          ' $count téléchargements précédents ont été supprimés pour rester sous la limite du cache.',
      one:
          ' 1 téléchargement précédent a été supprimé pour rester sous la limite du cache.',
    );
    return '$_temp0';
  }

  @override
  String get downloadsStartFailed =>
      'Impossible de démarrer ce téléchargement. Réessayez dans un instant.';

  @override
  String get downloadsBusy =>
      'Un autre téléchargement est encore en cours. Attendez qu’il se termine, ou arrêtez-le depuis l’écran Téléchargements.';

  @override
  String downloadsConfirmOne(String label) {
    return 'Rendre 1 titre de « $label » disponible hors ligne ?';
  }

  @override
  String downloadsConfirmMany(int count, String label) {
    return 'Rendre les $count titres de « $label » disponibles hors ligne ?';
  }

  @override
  String get downloadsConfirmPolicy =>
      ' Ce qui n’est pas déjà téléchargé est récupéré en Wi-Fi (ou en données mobiles si vous l’avez autorisé) et compte dans votre limite de cache.';

  @override
  String get downloadsConfirmLarge =>
      ' Cela fait beaucoup de titres : cela peut prendre du temps et utiliser beaucoup d’espace.';

  @override
  String downloadsProgressBatch(String label, int done, int total) {
    return 'Téléchargement de « $label » : $done sur $total';
  }

  @override
  String downloadsCacheUsed(String used, String max) {
    return '$used sur $max de cache utilisés';
  }

  @override
  String downloadsLine(int percent, String received, String total) {
    return 'Téléchargement… $percent %  •  $received sur $total';
  }

  @override
  String downloadsLineBytes(String received) {
    return 'Téléchargement… $received';
  }

  @override
  String get downloadsLinePlain => 'Téléchargement…';

  @override
  String get navigationPlaylists => 'Playlists';

  @override
  String get navigationDownloads => 'Téléchargements';

  @override
  String get navigationSettings => 'Paramètres';

  @override
  String get settingsTitle => 'Paramètres';

  @override
  String get settingsPickCategory =>
      'Choisissez une catégorie pour voir ses paramètres.';

  @override
  String get settingsSectionMusicLibrary => 'Musique et bibliothèque';

  @override
  String get settingsSectionStorageOffline => 'Stockage et hors ligne';

  @override
  String get settingsSectionPersonalization => 'Personnalisation';

  @override
  String get settingsSectionAboutHelp => 'À propos et aide';

  @override
  String get settingsConnectionsTitle => 'Connexions';

  @override
  String get settingsConnectionsSubtitle =>
      'Jellyfin, Plex, Navidrome/Subsonic, fichiers locaux, Audiobookshelf';

  @override
  String get settingsPlaybackTitle => 'Musique et lecture';

  @override
  String get settingsPlaybackSubtitle =>
      'Source par défaut et comportement de lecture';

  @override
  String get settingsStorageTitle => 'Téléchargements et stockage';

  @override
  String get settingsStorageSubtitleMobile =>
      'Téléchargements hors ligne, cache et données mobiles';

  @override
  String get settingsStorageSubtitleDesktop =>
      'Téléchargements hors ligne, cache et connexions limitées';

  @override
  String get settingsLanguageTitle => 'Langue';

  @override
  String get settingsLanguageSubtitle => 'Choisir la langue de l’application';

  @override
  String get settingsAppearanceTitle => 'Apparence';

  @override
  String get settingsAppearanceSubtitle =>
      'Icône de l’application et thème visuel';

  @override
  String get settingsDiagnosticsTitle => 'Diagnostics et assistance';

  @override
  String get settingsDiagnosticsSubtitle =>
      'Signaler un bug, copier les diagnostics';

  @override
  String get settingsAboutTitle => 'À propos';

  @override
  String get onboardingWelcomeBack => 'Bon retour dans Linthra';

  @override
  String get onboardingWelcome => 'Bienvenue dans Linthra';

  @override
  String get onboardingTagline => 'Votre musique. Vos serveurs. Votre choix.';

  @override
  String get onboardingIntro =>
      'Linthra réunit la musique locale, Jellyfin, Navidrome / Subsonic et Plex dans une seule bibliothèque privée et open source.';

  @override
  String get onboardingExploreSources => 'Explorer les sources de musique';

  @override
  String get onboardingGetStarted => 'Commencer';

  @override
  String get onboardingDone => 'Terminé';

  @override
  String get onboardingSkip => 'Passer pour l’instant';

  @override
  String get onboardingLocalTitle => 'Musique locale';

  @override
  String get onboardingLocalSubtitle =>
      'Un dossier sur ce téléphone ou une carte SD';

  @override
  String get onboardingJellyfinSubtitle =>
      'Écoutez votre bibliothèque musicale Jellyfin en streaming';

  @override
  String get onboardingSubsonicSubtitle =>
      'Connectez-vous à un serveur compatible Subsonic';

  @override
  String get onboardingPlexSubtitle =>
      'Utilisez la musique de votre serveur Plex';

  @override
  String get onboardingBack => 'Retour';

  @override
  String get onboardingWhere => 'Où est votre musique ?';

  @override
  String get onboardingPickSource =>
      'Choisissez une source pour commencer. Vous pourrez ajouter les autres plus tard dans Réglages → Connexions.';

  @override
  String get onboardingBackToLinthra => 'Retour à Linthra';

  @override
  String onboardingCardSettingUp(String title, String subtitle) {
    return '$title. $subtitle. Configuration en cours';
  }

  @override
  String get settingsAboutSubtitle => 'Version, aide et liens du projet';

  @override
  String get settingsSupportTitle => 'Soutenir Linthra';

  @override
  String get settingsSupportSubtitle =>
      'Aidez Linthra à rester libre et open source';

  @override
  String get settingsSupportCardBody =>
      'Aidez Linthra à rester libre et open source. Le soutien reste toujours facultatif.';

  @override
  String get libraryLoadingArtist => 'Chargement de l’artiste';

  @override
  String get libraryArtistNotFound => 'Artiste introuvable';

  @override
  String get libraryArtistRemoved =>
      'Il a peut-être été retiré de votre bibliothèque.';

  @override
  String get libraryAddAllToPlaylist =>
      'Ajouter tous les titres à une playlist';

  @override
  String get libraryAlbums => 'Albums';

  @override
  String get librarySongs => 'Titres';

  @override
  String get libraryCancelSelection => 'Annuler la sélection';

  @override
  String get libraryPlayAll => 'Tout lire';

  @override
  String get settingsSectionMusic => 'Musique';

  @override
  String get settingsSectionAudiobooks => 'Livres audio';

  @override
  String get settingsDiagnosticsSupportTitle => 'Diagnostic et assistance';

  @override
  String get settingsMusicPlaybackTitle => 'Musique et lecture';

  @override
  String get settingsDownloadsStorageTitle => 'Téléchargements et stockage';

  @override
  String get settingsManageDownloads => 'Gérer les téléchargements';

  @override
  String get settingsManageDownloadsHint =>
      'Voir et supprimer les titres conservés pour l’écoute hors ligne.';

  @override
  String get settingsWelcomeTour => 'Visite de bienvenue';

  @override
  String get settingsWelcomeTourHint => 'Revoir la présentation de Linthra';

  @override
  String get settingsShareFailed => 'Impossible d’ouvrir le menu de partage.';

  @override
  String get settingsLinkFailed => 'Impossible d’ouvrir le lien.';

  @override
  String get settingsVersion => 'Version';

  @override
  String get settingsReleaseChannel => 'Canal de version';

  @override
  String get settingsJoinCommunity => 'Rejoindre la communauté';

  @override
  String get settingsShareLinthra => 'Partager Linthra';

  @override
  String get settingsGitHub => 'GitHub';

  @override
  String get settingsSourceCode => 'Code source';

  @override
  String get settingsReleases => 'Versions publiées';

  @override
  String get settingsLicense => 'Licence (AGPL-3.0-or-later)';

  @override
  String get settingsSupportDescription =>
      'Lecteur de musique open source pour les bibliothèques locales et auto-hébergées.';

  @override
  String get settingsSupportSectionTitle => 'Assistance';

  @override
  String get settingsReportBug => 'Signaler un bug';

  @override
  String get settingsReportBugHint =>
      'Envoyez-nous un rapport prérempli par e-mail';

  @override
  String get settingsCopyAppInfo => 'Copier les infos de l’app';

  @override
  String get settingsCopyAppInfoHint =>
      'Version et détails de l’appareil pour un rapport de bug';

  @override
  String get settingsEmailSupport => 'Écrire à l’assistance';

  @override
  String get settingsPrivacyPolicy => 'Politique de confidentialité';

  @override
  String get settingsAppInfoCopied =>
      'Infos de l’app copiées dans le presse-papiers.';

  @override
  String get settingsWhatsNew => 'Nouveautés';

  @override
  String get settingsAudio => 'Audio';

  @override
  String get settingsAudioOutput => 'Sortie audio';

  @override
  String get settingsAudioRefresh => 'Actualiser les sorties';

  @override
  String get settingsAudioIntro =>
      'Choisissez les haut-parleurs, le casque ou le DAC utilisés par Linthra. « Par défaut du système » suit ce que votre bureau utilise.';

  @override
  String get settingsAudioGone =>
      'La sortie audio a disparu et Linthra n’a pas pu revenir à la sortie par défaut du système, la lecture peut donc être silencieuse. Réessayez quand votre appareil sera de retour.';

  @override
  String get settingsTryAgain => 'Réessayer';

  @override
  String get settingsAudioSavedMissing =>
      'Votre sortie enregistrée n’est pas disponible pour le moment, la lecture utilise donc la sortie par défaut du système. Elle sera réutilisée dès son retour.';

  @override
  String settingsAudioFailed(String name) {
    return 'Cette sortie n’a pas pu être utilisée, la lecture reste donc sur $name. Actualisez la liste et réessayez.';
  }

  @override
  String get settingsAudioHandle =>
      'Cette sortie est désignée par un identifiant qui peut changer quand vous branchez quelque chose, elle n’est donc utilisée que pour cette session.';

  @override
  String get settingsAudioNone =>
      'Aucune sortie n’a été signalée par le moteur audio. La lecture utilise la sortie par défaut du système.';

  @override
  String get settingsAudioLooking => 'Recherche des sorties audio…';

  @override
  String get settingsAudioDevice => 'Périphérique de sortie';

  @override
  String get settingsNormalizeIntro =>
      'La normalisation du volume uniformise le niveau sonore entre les titres grâce aux balises ReplayGain, quand un titre en a. Elle baisse seulement les titres trop forts (jamais l’inverse) et ne modifie jamais les fichiers.';

  @override
  String get settingsNormalize => 'Normaliser le volume';

  @override
  String get settingsNormalizeHint =>
      'Lit les titres à un volume plus homogène grâce à leurs balises ReplayGain. Désactivé par défaut.';

  @override
  String get settingsShowQuality => 'Afficher la qualité audio';

  @override
  String get settingsShowQualityHint =>
      'Affiche dans Lecture en cours le format, la fréquence d’échantillonnage et le débit de ce qui est lu, tels que le moteur audio les signale. Ce qu’il ne signale pas reste masqué.';

  @override
  String get settingsPrecache => 'Pré-cache intelligent';

  @override
  String get settingsPrecacheIntro =>
      'Linthra met discrètement en cache les prochains titres de votre file pour qu’ils démarrent instantanément, même hors ligne. Les titres pré-cachés sont automatiques et peuvent être supprimés automatiquement pour rester sous votre limite de cache.';

  @override
  String get settingsPrecacheOff =>
      'C’est le cache automatique de titres de Linthra. Désactivez-le pour que Linthra ne récupère plus de données de titres de lui-même : le streaming fonctionne toujours, et tout titre que vous téléchargez explicitement reste disponible hors ligne.';

  @override
  String get settingsPrecacheKeep =>
      'Pour garder un titre définitivement, utilisez « Garder hors ligne » sur un téléchargement : les titres épinglés sont protégés et jamais supprimés automatiquement.';

  @override
  String get settingsPrecacheToggle => 'Pré-cacher les prochains titres';

  @override
  String get settingsPrecacheToggleHint =>
      'Suit votre réglage de données mobiles et votre limite de cache';

  @override
  String get settingsChange => 'Modifier';

  @override
  String get settingsSave => 'Enregistrer';

  @override
  String get settingsCacheTitle => 'Téléchargements hors ligne et cache';

  @override
  String get settingsCacheIntro =>
      'Les téléchargements hors ligne sont les titres que vous téléchargez pour les écouter sans connexion. Le cache est un espace que Linthra gère automatiquement pour accélérer la lecture et la rendre disponible hors ligne. Les deux partagent cet espace et restent sous votre limite ; quand il se remplit, le cache puis les titres écoutés le moins récemment partent en premier. Vos téléchargements hors ligne et le titre en cours sont conservés. (La musique locale reste sur l’appareil et n’est pas stockée ici.)';

  @override
  String get settingsCacheChangeLimit => 'Modifier la limite';

  @override
  String get settingsCacheFreeUp => 'Libérer de l’espace';

  @override
  String get settingsCacheMax => 'Taille maximale du cache';

  @override
  String get settingsCacheClear => 'Vider le cache';

  @override
  String get settingsCacheClearHint =>
      'Libère les titres en cache et les téléchargements, sauf les titres réglés sur « Garder hors ligne ».';

  @override
  String get settingsCacheClearAll =>
      'Supprimer les téléchargements hors ligne';

  @override
  String get settingsCacheClearAllHint =>
      'Supprime tous les titres téléchargés et en cache.';

  @override
  String get settingsDesktopWindow => 'Fenêtre du bureau';

  @override
  String get settingsDesktopWindowIntro =>
      'Choisissez ce que fait la fermeture de la fenêtre. Garder la lecture en cours masque la fenêtre et laisse fonctionner les commandes multimédias de votre bureau, mais seulement pendant qu’un titre est lu : sans rien à lire, fermer la fenêtre quitte quand même l’app.';

  @override
  String get settingsDesktopWindowBlocked =>
      'Votre bureau ne laisse pas Linthra tourner fenêtre fermée, donc fermer la fenêtre quitte l’app. Autorisez Linthra à s’exécuter en arrière-plan dans les paramètres système, puis vérifiez à nouveau.';

  @override
  String get settingsCheckAgain => 'Vérifier à nouveau';

  @override
  String get settingsQuitNow => 'Quitter Linthra maintenant';

  @override
  String get settingsQuitNowHint =>
      'Arrête la lecture et ferme l’app, y compris la lecture en arrière-plan.';

  @override
  String get settingsLocalNetwork => 'Accès au réseau local';

  @override
  String get settingsLocalNetworkOff =>
      'L’un de vos serveurs est sur votre réseau local, et Android a désactivé l’accès au réseau local pour Linthra. Activez-le dans Autorisations > Appareils à proximité pour joindre à nouveau ce serveur. La musique de cet appareil continue de jouer dans tous les cas.';

  @override
  String get settingsLocalNetworkAsk =>
      'L’un de vos serveurs est sur votre réseau local. Android doit d’abord obtenir votre accord pour que Linthra puisse le joindre. Linthra ne s’en sert que pour parler aux serveurs que vous avez configurés et aux appareils de diffusion que vous choisissez. La musique de cet appareil continue de jouer dans tous les cas.';

  @override
  String get settingsOpenAndroidSettings => 'Ouvrir les paramètres Android';

  @override
  String get settingsAllow => 'Autoriser';

  @override
  String get settingsKeyboardShortcuts => 'Raccourcis clavier';

  @override
  String get settingsClose => 'Fermer';

  @override
  String get settingsMediaKeysNote =>
      'Les touches multimédias sont gérées par votre bureau, elles ne sont donc pas listées ici.';

  @override
  String get appearanceTitle => 'Icône et identité';

  @override
  String get appearanceIconUpdated =>
      'Icône du lanceur mise à jour. Certains lanceurs mettent quelques secondes, ou une actualisation, à afficher la nouvelle icône.';

  @override
  String get appearanceIdea =>
      'Une idée d’un autre thème de couleurs ? Je suis ouvert aux suggestions.';

  @override
  String get appearanceMakeYours => 'Faites de Linthra le vôtre';

  @override
  String get appearanceIntroCustom =>
      'Choisissez l’apparence du logo Linthra dans l’app et, sur Android, sur votre écran d’accueil. Classique, Néon, Or et Noir et blanc sont gratuits pour tout le monde. La palette personnalisée ci-dessous, facultative, ne change que les couleurs, jamais la façon dont Linthra lit, synchronise ou stocke votre musique.';

  @override
  String get appearanceIntro =>
      'Choisissez l’apparence du logo Linthra dans l’app et, sur Android, sur votre écran d’accueil. Classique, Néon, Or et Noir et blanc sont gratuits pour tout le monde.';

  @override
  String get appearanceCardTitle => 'Apparence';

  @override
  String get appearanceFollowsSystem =>
      'Linthra suit le réglage clair/sombre de votre appareil.';

  @override
  String appearanceAlwaysTheme(String mode) {
    return 'Linthra utilise toujours le thème $mode, quel que soit le réglage de votre appareil.';
  }

  @override
  String get supportTitle => 'Soutenir Linthra';

  @override
  String get supportFree => 'Linthra est gratuit et open source';

  @override
  String get supportOptional =>
      'Soutenir Linthra est entièrement facultatif et jamais obligatoire. Toutes les fonctions musicales de base sont gratuites, sans publicité et sans pistage : le soutien aide simplement le projet à continuer.';

  @override
  String get supportNoAds =>
      'Pas de publicité. Pas de pistage. Aucune fonction de base verrouillée.';

  @override
  String get supportSponsorUnlocks =>
      'Un parrainage mensuel actif sur GitHub débloque la palette de couleurs personnalisée. Les thèmes d’icône Classique, Néon, Or et Noir et blanc restent gratuits, tout comme la lecture, l’écoute hors ligne, les connexions aux serveurs et Android Auto. Toutes les fonctions musicales marchent sans compte GitHub.';

  @override
  String get supportWhere => 'À quoi sert votre soutien';

  @override
  String get supportWhereDev => 'Développement et nouvelles fonctions';

  @override
  String get supportWhereDevices => 'Appareils de test';

  @override
  String get supportWhereStores =>
      'Frais de boutiques d’applications et de distribution';

  @override
  String get supportWhereMaintenance => 'Maintenance à long terme';

  @override
  String get supportComingSoon => 'Bientôt disponible';

  @override
  String get supportAllFree =>
      'Toutes les fonctions de base et les thèmes d’icône intégrés restent gratuits et débloqués. Le parrainage GitHub peut débloquer la palette personnalisée, mais ne change jamais la façon dont l’app lit, synchronise, met en cache ou se connecte à votre musique.';

  @override
  String get supportSponsorAccount => 'Compte GitHub Sponsor';

  @override
  String get supportSponsorConnectHint =>
      'Déjà parrain sur GitHub ? Connectez votre compte pour vérifier votre parrainage.';

  @override
  String get supportSponsorVerified => 'Parrainage mensuel vérifié.';

  @override
  String get supportConnectGitHub => 'Connecter GitHub';

  @override
  String get supportDisconnectGitHub => 'Déconnecter GitHub';

  @override
  String get supportAuthStartFailed =>
      'Impossible de démarrer l’autorisation GitHub.';

  @override
  String get supportDialogBody =>
      'Ouvrez GitHub, saisissez ce code et approuvez Linthra. L’app vérifiera ensuite votre parrainage mensuel actif.';

  @override
  String get supportDialogWaiting => 'En attente de l’autorisation GitHub…';

  @override
  String get supportDialogOpen => 'Ouvrir GitHub et vérifier';

  @override
  String get supportDialogOpenFailed =>
      'Impossible d’ouvrir GitHub. Ouvrez github.com/login/device manuellement.';

  @override
  String get supportDialogNoSponsorship =>
      'Aucun parrainage mensuel actif sur GitHub n’a été trouvé pour ce compte.';

  @override
  String get libraryShuffleAll => 'Tout lire en aléatoire';

  @override
  String get libraryArtists => 'Artistes';

  @override
  String get libraryAll => 'Tout';

  @override
  String get libraryNoSyncedSongs =>
      'Aucun titre dans le catalogue synchronisé';

  @override
  String get libraryBrowseFromFolders =>
      'Vous pouvez toujours parcourir le serveur connecté depuis Dossiers.';

  @override
  String get libraryNoSyncedAlbums =>
      'Aucun album dans le catalogue synchronisé';

  @override
  String get librarySortingAlbums => 'Tri de vos albums';

  @override
  String get libraryPickAlbum =>
      'Choisissez un album pour voir ses titres ici.';

  @override
  String get libraryNoSyncedArtists =>
      'Aucun artiste dans le catalogue synchronisé';

  @override
  String get libraryPickArtist =>
      'Choisissez un artiste pour voir ses albums ici.';

  @override
  String get librarySortingSongs => 'Tri de vos titres';

  @override
  String get libraryRemoveOfflineCopies => 'Supprimer les copies hors ligne';

  @override
  String get libraryRemoveFromLinthra => 'Retirer de Linthra';

  @override
  String get librarySyncingMessage =>
      'Vos titres apparaîtront ici dès qu’ils seront arrivés. En attendant, vous pouvez parcourir le serveur connecté depuis Dossiers.';

  @override
  String get libraryNoResults => 'Aucun résultat.';

  @override
  String get libraryTryDifferentSearch => 'Essayez une autre recherche.';

  @override
  String get libraryScanningMessage =>
      'Cela peut prendre un moment. Vos titres apparaîtront ici dès qu’ils seront arrivés.';

  @override
  String libraryFoldersUnavailable(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count de vos dossiers de musique ne sont pas disponibles',
      one: 'Votre dossier de musique n’est pas disponible',
    );
    return '$_temp0';
  }

  @override
  String get libraryNoMusicFound => 'Aucune musique trouvée';

  @override
  String get libraryNoFolderSelected => 'Aucun dossier de musique sélectionné';

  @override
  String get libraryDeviceNoAudio =>
      'La bibliothèque musicale d’Android n’a trouvé aucun fichier audio sur cet appareil.';

  @override
  String libraryNothingInFolders(int count) {
    return 'Rien de lisible n’a été trouvé dans vos $count dossiers de musique.';
  }

  @override
  String libraryNothingInFolder(String folder) {
    return 'Rien de lisible n’a été trouvé dans :\n$folder';
  }

  @override
  String get libraryChooseFolderHint =>
      'Choisissez un dossier de votre appareil où chercher de la musique.';

  @override
  String get libraryChooseFolderAgain =>
      'Choisissez de nouveau le dossier pour que Linthra puisse le lire.';

  @override
  String get libraryRescanDevice => 'Réanalyser cet appareil';

  @override
  String get libraryRescanFolders => 'Réanalyser les dossiers';

  @override
  String get libraryRescanFolder => 'Réanalyser le dossier';

  @override
  String get libraryUseFolderInstead => 'Utiliser plutôt un dossier';

  @override
  String get libraryAddAFolder => 'Ajouter un dossier';

  @override
  String get libraryChangeFolder => 'Changer de dossier';

  @override
  String get librarySelectFolder => 'Choisir un dossier';

  @override
  String get libraryLoadFailed => 'Impossible de charger votre bibliothèque';

  @override
  String get commonRetry => 'Réessayer';

  @override
  String get libraryLoadingAlbum => 'Chargement de l’album';

  @override
  String get libraryAlbumNotFound => 'Album introuvable';

  @override
  String get libraryAlbumRemoved =>
      'Il a peut-être été retiré de votre bibliothèque.';

  @override
  String get libraryDownloadAll => 'Télécharger tous les titres';

  @override
  String get libraryMoreAlbumActions => 'Autres actions sur l’album';

  @override
  String get libraryMoreArtistActions => 'Autres actions sur l’artiste';

  @override
  String get foldersAddMusicFolder => 'Ajouter un dossier de musique';

  @override
  String get foldersLoading => 'Chargement des dossiers';

  @override
  String get foldersNone => 'Pas encore de dossier de musique';

  @override
  String get foldersNoneHint =>
      'Ajoutez un dossier de cet appareil, ou connectez Jellyfin ou Navidrome / Subsonic pour parcourir ses dossiers.';

  @override
  String get foldersAddFolder => 'Ajouter un dossier';

  @override
  String get foldersOnThisDevice => 'Sur cet appareil';

  @override
  String get foldersManageHint =>
      'Réanalysez, retirez ou oubliez-les dans Paramètres ▸ Connexions ▸ Musique locale.';

  @override
  String foldersLoadFailed(String source) {
    return 'Impossible de charger les dossiers de $source.';
  }

  @override
  String get foldersNoneReported => 'Aucun dossier de musique signalé';

  @override
  String get audiobooksTitle => 'Livres audio';

  @override
  String get audiobooksLoading => 'Chargement des livres audio';

  @override
  String get audiobooksNoLibraries => 'Aucune bibliothèque de livres audio';

  @override
  String get audiobooksNoLibrariesHint =>
      'Ce compte ne voit encore aucune bibliothèque de livres sur votre serveur Audiobookshelf. Ajoutez-en une là-bas, puis actualisez.';

  @override
  String get audiobooksNoServer => 'Aucun serveur Audiobookshelf';

  @override
  String get audiobooksNoServerHint =>
      'Connectez votre serveur Audiobookshelf auto-hébergé pour parcourir vos livres audio ici.';

  @override
  String get audiobooksSetUp => 'Configurer la connexion';

  @override
  String get audiobooksNone => 'Aucun livre audio pour l’instant';

  @override
  String get audiobooksNoneHint =>
      'Cette bibliothèque est vide. Ajoutez des livres sur votre serveur Audiobookshelf et lancez une analyse, puis actualisez.';

  @override
  String audiobooksReadBy(String name) {
    return 'Lu par $name';
  }

  @override
  String get audiobooksPageUnreadable =>
      'Rien sur cette page n’a pu être lu. Il y a pourtant d’autres livres dans cette bibliothèque.';

  @override
  String get audiobooksLoadNext => 'Charger la page suivante';

  @override
  String audiobooksLoadMore(int loaded, int total) {
    return 'Charger plus ($loaded sur $total)';
  }

  @override
  String get providerPlexPinProtected => 'Protégé par PIN';

  @override
  String get providerJellyfinDiagCopied =>
      'Diagnostic Jellyfin copié (sans mot de passe ni jeton).';

  @override
  String get providerJellyfinUnreachable =>
      'Votre serveur Jellyfin est injoignable pour le moment, ses titres sont donc masqués dans votre bibliothèque. Rien n’a été supprimé : ils reviennent automatiquement quand le serveur est de nouveau joignable. Les titres téléchargés restent lisibles.';

  @override
  String get providerJellyfinRejected =>
      'Votre serveur Jellyfin a refusé cette connexion, ses titres sont donc masqués dans votre bibliothèque. Rien n’a été supprimé : reconnectez-vous pour les restaurer. Les titres téléchargés restent lisibles.';

  @override
  String get providerJellyfinName => 'Jellyfin';

  @override
  String get providerJellyfinIntro =>
      'Écoutez votre propre serveur de musique Jellyfin en streaming, y compris derrière un domaine Cloudflare en HTTPS.';

  @override
  String get providerJellyfinCopyDiag => 'Copier le diagnostic Jellyfin';

  @override
  String get providerServerUrl => 'Adresse du serveur';

  @override
  String get providerServerUrlHint => 'https://music.example.com';

  @override
  String get providerUsername => 'Nom d’utilisateur';

  @override
  String get providerPassword => 'Mot de passe';

  @override
  String get providerShowPassword => 'Afficher le mot de passe';

  @override
  String get providerHidePassword => 'Masquer le mot de passe';

  @override
  String get providerTestConnection => 'Tester la connexion';

  @override
  String get providerSignIn => 'Se connecter';

  @override
  String get providerConnected => 'Connecté';

  @override
  String get providerServerChecking => 'Vérification du serveur…';

  @override
  String get providerServerReachable => 'Le serveur répond';

  @override
  String get providerServerUnreachable => 'Serveur injoignable';

  @override
  String get providerServerUnreachableHint =>
      'Le serveur est-il bien allumé et joignable depuis cet appareil ?';

  @override
  String get providerServerRefused => 'Connexion refusée';

  @override
  String get providerServerRefusedHint =>
      'Le serveur répond, mais refuse votre connexion. Déconnectez-vous, puis reconnectez-vous dans Gérer.';

  @override
  String get providerServerCheckAgain => 'Vérifier de nouveau';

  @override
  String providerSignedInAs(String name) {
    return 'Connecté en tant que $name';
  }

  @override
  String get providerJellyfinOld =>
      'Cette version de Jellyfin est plus ancienne que celles avec lesquelles Linthra est testé. Le streaming devrait fonctionner, mais n’est pas testé.';

  @override
  String get providerJellyfinNew =>
      'Cette version majeure de Jellyfin est plus récente que celles avec lesquelles Linthra est testé. Le streaming devrait fonctionner : signalez tout problème.';

  @override
  String get providerSyncing => 'Synchronisation…';

  @override
  String get providerSyncLibrary => 'Synchroniser la bibliothèque';

  @override
  String get providerJellyfinRefresh =>
      'Vous êtes toujours connecté, mais votre session Jellyfin doit être renouvelée.';

  @override
  String get providerSyncUnfinishedKept =>
      'Connecté : la synchronisation de la bibliothèque ne s’est pas terminée, mais votre musique existante reste disponible.';

  @override
  String get providerSyncUnfinished =>
      'Connecté, mais la synchronisation de la bibliothèque ne s’est pas terminée.';

  @override
  String get providerRetrySync => 'Réessayer la synchronisation';

  @override
  String get providerDisconnect => 'Déconnecter';

  @override
  String get providerSignOutClear => 'Se déconnecter et effacer';

  @override
  String providerJellyfinVersion(String version) {
    return 'Jellyfin $version';
  }

  @override
  String get providerSubsonicLegacyNote =>
      'Avec la connexion héritée, votre mot de passe est conservé chiffré sur cet appareil et envoyé avec chaque requête.';

  @override
  String get providerSubsonicTokenNote =>
      'Votre mot de passe n’est jamais stocké : seul un jeton dérivé est conservé.';

  @override
  String get providerSubsonicName => 'Navidrome / Subsonic';

  @override
  String providerSubsonicIntro(String note) {
    return 'Écoutez votre propre serveur Navidrome ou autre serveur compatible Subsonic en streaming, y compris derrière un reverse proxy HTTPS. $note';
  }

  @override
  String get providerSubsonicLegacy => 'Connexion héritée (https uniquement)';

  @override
  String get providerSubsonicLegacyHint =>
      'Pour les serveurs qui refusent la connexion par jeton, comme Nextcloud Music. Envoie votre mot de passe avec chaque requête : utilisez un mot de passe d’application ou une clé d’API si votre serveur en propose.';

  @override
  String get providerCapStreaming => 'Streaming';

  @override
  String get providerCapOffline => 'Hors ligne';

  @override
  String get providerCapCast => 'Cast';

  @override
  String get providerCapFavorites => 'Favoris';

  @override
  String get providerCapPlaylists => 'Playlists';

  @override
  String get providerCapLyrics => 'Paroles';

  @override
  String get providerSignedInLegacy => 'Connecté avec la connexion héritée';

  @override
  String get providerSyncNavidrome => 'Synchroniser la bibliothèque Navidrome';

  @override
  String get providerPlexName => 'Plex';

  @override
  String get providerPlexIntro =>
      'Écoutez votre propre Plex Media Server en streaming. Connectez-vous avec votre compte Plex, choisissez votre serveur et les bibliothèques musicales à lire.';

  @override
  String get providerPlexReconnect => 'Se reconnecter avec Plex';

  @override
  String get providerPlexFindingUsers => 'Recherche de vos utilisateurs Plex…';

  @override
  String get providerPlexFindingServers =>
      'Recherche de vos Plex Media Servers…';

  @override
  String get providerPlexConnecting => 'Connexion à votre serveur Plex…';

  @override
  String get providerPlexConnect => 'Se connecter avec Plex';

  @override
  String get providerPlexBrowserHint =>
      'Connectez-vous avec votre compte Plex dans le navigateur, sans jeton à saisir. Linthra ne voit jamais votre mot de passe et ne conserve que le jeton d’accès accordé par Plex, chiffré sur cet appareil.';

  @override
  String get providerPlexManual => 'Configuration manuelle (avancé)';

  @override
  String get providerPlexManualHint =>
      'Vous avez déjà un X-Plex-Token ? Collez l’adresse du serveur et le jeton : il est stocké chiffré sur cet appareil et plus jamais affiché.';

  @override
  String get providerPlexToken => 'Jeton Plex';

  @override
  String get providerShowToken => 'Afficher le jeton';

  @override
  String get providerHideToken => 'Masquer le jeton';

  @override
  String get providerConnect => 'Connecter';

  @override
  String get providerPlexWaiting => 'En attente de votre connexion Plex…';

  @override
  String get providerPlexApprove =>
      'Approuvez Linthra sur la page de connexion Plex dans votre navigateur, puis revenez ici.';

  @override
  String get providerPlexOpenAgain => 'Rouvrir la page de connexion';

  @override
  String get providerPlexUser => 'Utilisateur Plex';

  @override
  String get providerPlexChooseUser => 'Choisissez votre utilisateur Plex';

  @override
  String get providerPlexChooseUserHint =>
      'Choisissez le profil à utiliser sur cet appareil : seule sa bibliothèque est synchronisée, pour que la prise en main reste rapide.';

  @override
  String get providerPlexOwner => 'Propriétaire du compte';

  @override
  String get providerPlexManaged => 'Profil géré';

  @override
  String providerPlexPinTitle(String title) {
    return 'Saisissez le code PIN de $title';
  }

  @override
  String get providerPlexPinHint =>
      'Ce profil Plex est protégé : saisissez son code PIN pour y accéder.';

  @override
  String get providerPlexPin => 'Code PIN du profil';

  @override
  String get providerBack => 'Retour';

  @override
  String get providerContinue => 'Continuer';

  @override
  String get providerPlexNoServer => 'Aucun Plex Media Server trouvé';

  @override
  String get providerPlexNoServerHint =>
      'Vous êtes connecté, mais aucun Plex Media Server n’est encore lié à ce compte Plex. Configurez votre serveur (ou demandez à son propriétaire de le partager avec vous), puis reconnectez-vous.';

  @override
  String get providerPlexChooseServer => 'Choisissez votre serveur Plex';

  @override
  String get providerPlexChooseServerHint =>
      'Votre compte peut accéder à plusieurs serveurs : choisissez celui qui contient votre musique.';

  @override
  String providerPlexServerVersion(String version) {
    return 'Plex Media Server $version';
  }

  @override
  String get providerPlexServerName => 'Plex Media Server';

  @override
  String get providerPlexShared => 'Partagé avec vous';

  @override
  String get providerPlexLibraries => 'Bibliothèques musicales';

  @override
  String get providerRefreshLibraries => 'Actualiser les bibliothèques';

  @override
  String get providerPlexLibrariesHint =>
      'Choisissez les bibliothèques musicales Plex que Linthra lit.';

  @override
  String get providerPlexLoadingLibraries =>
      'Chargement des bibliothèques musicales…';

  @override
  String get providerPlexLibrariesNotLoaded =>
      'Vos bibliothèques musicales ne sont pas encore chargées.';

  @override
  String get providerTryAgain => 'Réessayer';

  @override
  String get providerPlexNoLibraries =>
      'Aucune bibliothèque musicale trouvée sur ce serveur. Créez une bibliothèque musicale dans Plex, puis actualisez.';

  @override
  String get providerRefresh => 'Actualiser';

  @override
  String get providerPlexNoneSelected =>
      'Aucune bibliothèque sélectionnée : choisissez-en au moins une pour lire sa musique.';

  @override
  String get providerScanning => 'Analyse…';

  @override
  String get providerSaving => 'Enregistrement…';

  @override
  String get providerSyncPlex => 'Synchroniser la bibliothèque Plex';

  @override
  String get providerPlexDisconnect => 'Déconnecter Plex';

  @override
  String get providerAbsName => 'Audiobookshelf';

  @override
  String get providerAbsIntro =>
      'Connectez votre serveur Audiobookshelf auto-hébergé pour parcourir vos livres audio. Votre mot de passe n’est jamais stocké : seul le jeton de connexion renvoyé par le serveur est conservé, dans un stockage chiffré. Cette connexion est distincte de vos sources de musique.';

  @override
  String get providerAbsUrlHint => 'https://audiobooks.example.com';

  @override
  String providerAbsServerVersion(String version) {
    return 'Serveur $version';
  }

  @override
  String get providerLoadingLibraries => 'Chargement des bibliothèques…';

  @override
  String get providerLoadingYourLibraries => 'Chargement de vos bibliothèques…';

  @override
  String get providerAbsNoLibraries =>
      'Aucune bibliothèque pour l’instant. Ajoutez-en une sur votre serveur Audiobookshelf, puis actualisez.';

  @override
  String get providerAbsSignInHint =>
      'Connectez-vous pour parcourir vos livres audio auto-hébergés.';

  @override
  String get providerNotConnected => 'Non connecté';

  @override
  String get providerBrowse => 'Parcourir';

  @override
  String get providerManage => 'Gérer';

  @override
  String get providerJellyfinSignInHint =>
      'Connectez-vous pour écouter votre bibliothèque Jellyfin en streaming.';

  @override
  String get providerSyncingYourLibrary =>
      'Synchronisation de votre bibliothèque…';

  @override
  String get providerSyncNow => 'Synchroniser maintenant';

  @override
  String get providerSubsonicSignInHint =>
      'Connectez-vous pour écouter votre bibliothèque Navidrome / Subsonic en streaming.';

  @override
  String get providerPlexSignInHint =>
      'Connectez votre compte Plex pour écouter votre musique en streaming.';

  @override
  String get providerScanningLibraries => 'Analyse de vos bibliothèques…';

  @override
  String get providerSavingLibraries => 'Enregistrement de vos bibliothèques…';

  @override
  String get providerLocalAll => 'Toute la musique de cet appareil';

  @override
  String get providerLocalNoFolder => 'Aucun dossier sélectionné';

  @override
  String get providerLocalPick =>
      'Choisissez un dossier de cet appareil pour écouter votre propre musique.';

  @override
  String get providerLocalAccessOff =>
      'Accès à la musique de l’appareil désactivé';

  @override
  String get providerLocalFolderOffline => 'Un dossier est hors ligne';

  @override
  String get providerLocalAccessLost => 'Accès au dossier perdu';

  @override
  String get providerLocalSelected => 'Musique de l’appareil sélectionnée';

  @override
  String get providerLocalFoldersSelected => 'Dossiers sélectionnés';

  @override
  String get providerLocalFolderSelected => 'Dossier sélectionné';

  @override
  String get providerLocalName => 'Musique locale';

  @override
  String get providerRescan => 'Réanalyser';

  @override
  String get providerRescanning => 'Réanalyse…';

  @override
  String get providerSelectFolder => 'Choisir un dossier';

  @override
  String get providerAutomatic => 'Automatique';

  @override
  String get providerAutomaticHint =>
      'Utilise le serveur auquel vous vous êtes connecté le plus récemment.';

  @override
  String get providerPreferLocal =>
      'Préfère une copie sur cet appareil quand elle existe.';

  @override
  String get providerDefaultSource => 'Source par défaut';

  @override
  String get providerDefaultSourceHint =>
      'Quand le même titre est disponible à plusieurs endroits, il est lu depuis cette source. Si elle n’a pas le titre, Linthra utilise une autre copie disponible.';

  @override
  String get foldersBack => 'Retour au dossier précédent';

  @override
  String get foldersOpenFailed => 'Impossible d’ouvrir ce dossier.';

  @override
  String get foldersEmpty => 'Ce dossier est vide';

  @override
  String get foldersEmptyHint => 'Aucun sous-dossier ni titre lisible trouvé.';

  @override
  String get commonTryAgain => 'Réessayer';

  @override
  String libraryRemoveOneQuestion(String title) {
    return 'Retirer « $title » de Linthra ? Le fichier d’origine ou l’élément du serveur ne sera pas supprimé.';
  }

  @override
  String libraryRemoveManyQuestion(int count) {
    return 'Retirer $count titres de Linthra ? Les fichiers d’origine ou les éléments du serveur ne seront pas supprimés.';
  }

  @override
  String get commonRemove => 'Retirer';

  @override
  String libraryRemovedOne(String title) {
    return '« $title » a été retiré de Linthra.';
  }

  @override
  String libraryRemovedMany(int count) {
    return '$count titres retirés de Linthra.';
  }

  @override
  String get libraryRemoveOfflineCopy => 'Supprimer la copie hors ligne';

  @override
  String libraryRemoveOfflineOneQuestion(String title) {
    return 'Supprimer la copie hors ligne de « $title » ? Vous pourrez toujours l’écouter en streaming si votre serveur est disponible.';
  }

  @override
  String libraryRemoveOfflineManyQuestion(int count) {
    return 'Supprimer les copies hors ligne de $count titres ?';
  }

  @override
  String libraryRemovedOffline(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Copies hors ligne supprimées pour $count titres.',
      one: 'Copie hors ligne supprimée pour 1 titre.',
    );
    return '$_temp0';
  }

  @override
  String libraryRemovedOfflineFailed(int count) {
    return ' $count en échec.';
  }

  @override
  String libraryRemovedOfflineSkipped(int count) {
    return ' $count ignorés (en cours de lecture).';
  }

  @override
  String alphabetJumpSymbol(String kind) {
    String _temp0 = intl.Intl.selectLogic(
      kind,
      {
        'artists': 'Aller aux artistes commençant par un chiffre ou un symbole',
        'albums': 'Aller aux albums commençant par un chiffre ou un symbole',
        'other': 'Aller aux titres commençant par un chiffre ou un symbole',
      },
    );
    return '$_temp0';
  }

  @override
  String get alphabetJumpNoAlbum => 'Aller aux titres sans album';

  @override
  String get alphabetJumpNoArtist => 'Aller aux titres sans artiste';

  @override
  String alphabetJumpTo(String letter) {
    return 'Aller à $letter';
  }

  @override
  String get libraryPlayNext => 'Lire ensuite';

  @override
  String get libraryAddToQueue => 'Ajouter à la file';

  @override
  String get libraryMoreActions => 'Autres actions';

  @override
  String get libraryAddToFavorites => 'Ajouter aux favoris';

  @override
  String get libraryDownloadOffline => 'Télécharger pour l’écoute hors ligne';

  @override
  String get libraryCancelDownload => 'Annuler le téléchargement';

  @override
  String get libraryRetryDownload => 'Relancer le téléchargement';

  @override
  String get libraryShowAlbum => 'Voir l’album';

  @override
  String get libraryShowArtist => 'Voir l’artiste';

  @override
  String get localRootSelectAgain => 'Choisir à nouveau le dossier';

  @override
  String get localRootEmptyOnPurpose => 'Il est vide volontairement';

  @override
  String get localRootRemoveFolder => 'Retirer le dossier';

  @override
  String get localRootRemoveHint =>
      'Retirer un dossier le retire seulement de Linthra. Vos fichiers ne sont jamais supprimés.';

  @override
  String get trackStatusQueued => 'En attente';

  @override
  String get trackStatusDownloading => 'Téléchargement';

  @override
  String get trackStatusDownloadFailed => 'Échec du téléchargement';

  @override
  String get trackStatusDownloaded => 'Téléchargé';

  @override
  String get trackStatusCached => 'En cache pour l’écoute hors ligne';

  @override
  String get trackStatusOfflineCopy => 'Lecture depuis la copie hors ligne';

  @override
  String get sortTitleAsc => 'Titre (A à Z)';

  @override
  String get sortTitleDesc => 'Titre (Z à A)';

  @override
  String get sortArtistAsc => 'Artiste (A à Z)';

  @override
  String get sortArtistDesc => 'Artiste (Z à A)';

  @override
  String get sortAlbumAsc => 'Album (A à Z)';

  @override
  String get sortAlbumDesc => 'Album (Z à A)';

  @override
  String get sortNewest => 'Date d’ajout (récents d’abord)';

  @override
  String get sortOldest => 'Date d’ajout (anciens d’abord)';

  @override
  String get sortSongs => 'Trier les titres';

  @override
  String get localScanFailed => 'La dernière analyse n’a pas pu se terminer';

  @override
  String localScanAdded(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Dernière analyse : $count titres ajoutés',
      one: 'Dernière analyse : 1 titre ajouté',
    );
    return '$_temp0';
  }

  @override
  String get localScanNoMusic =>
      'Dernière analyse : aucune musique sur cet appareil';

  @override
  String get localScanNoTracks => 'Dernière analyse : aucun titre trouvé';

  @override
  String localCountFoldersRead(int read, int scanned) {
    return '$read/$scanned dossiers lus';
  }

  @override
  String localCountFolders(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count dossiers',
      one: '1 dossier',
    );
    return '$_temp0';
  }

  @override
  String localCountFiles(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count fichiers',
      one: '1 fichier',
    );
    return '$_temp0';
  }

  @override
  String localCountAudio(int count) {
    return '$count audio';
  }

  @override
  String localCountSkipped(int count) {
    return '$count ignorés';
  }

  @override
  String localCountUnreadable(int count) {
    return '$count illisibles';
  }

  @override
  String localCountBadNames(int count) {
    return '$count avec des noms illisibles';
  }

  @override
  String localHintPartial(int down, int total) {
    String _temp0 = intl.Intl.pluralLogic(
      down,
      locale: localeName,
      other: '$down dossiers sur $total n’ont pas pu être lus.',
      one: '1 dossier sur $total n’a pas pu être lu.',
    );
    return '$_temp0 Leur musique reste dans votre bibliothèque : reconnectez le disque ou sélectionnez à nouveau le dossier, puis relancez l’analyse.';
  }

  @override
  String localHintBadNames(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          '$count fichiers ou dossiers ont des noms qui ne sont pas de l’UTF-8 valide, souvent à cause d’une ancienne copie Windows ou d’un partage monté sans UTF-8, donc Linthra ne peut pas les ouvrir. Les renommer fait apparaître la musique.',
      one:
          '1 fichier ou dossier a un nom qui n’est pas de l’UTF-8 valide, souvent à cause d’une ancienne copie Windows ou d’un partage monté sans UTF-8, donc Linthra ne peut pas l’ouvrir. Le renommer fait apparaître la musique.',
    );
    return '$_temp0';
  }

  @override
  String get localHintPermissionOff =>
      'L’accès à la musique de l’appareil est désactivé. Réactivez-le dans les paramètres Android ou sélectionnez plutôt un dossier.';

  @override
  String get localHintMediaStoreFailed =>
      'Linthra n’a pas pu lire la bibliothèque musicale partagée d’Android. Relancez l’analyse de cet appareil. Votre musique déjà indexée reste telle quelle.';

  @override
  String get localHintMediaStoreEmpty =>
      'La bibliothèque musicale d’Android ne signale aucun audio sur cet appareil. La musique ajoutée depuis la dernière analyse apparaîtra après une nouvelle analyse.';

  @override
  String localHintUnreadable(String note, String chooser) {
    return 'Linthra n’a pas pu lire ce dossier$note. Sélectionnez-le à nouveau avec $chooser pour rétablir l’accès.';
  }

  @override
  String get localHintSdCards => ' : fréquent avec les cartes SD';

  @override
  String localHintNoAudio(String chooser) {
    return 'Ce dossier ne semble contenir aucun audio reconnu par Linthra. Vérifiez qu’il contient des fichiers audio pris en charge (comme MP3, M4A, FLAC ou OGG), ou sélectionnez à nouveau le dossier avec $chooser.';
  }

  @override
  String get localChooserAndroid => 'le sélecteur de dossiers d’Android';

  @override
  String get localChooserSystem => 'le sélecteur de dossiers du système';

  @override
  String get localNoSource =>
      'Aucune source de musique locale sélectionnée pour l’instant.';

  @override
  String get localBlurbAndroid =>
      'Choisissez toute la musique de cet appareil pour un accès global via MediaStore, ou sélectionnez des dossiers pour un accès Android plus ciblé. Android 13+ utilise l’autorisation Musique et audio ; Android 12 et antérieur utilisent l’ancienne autorisation de lecture du stockage partagé. Linthra ne demande jamais l’accès à tous les fichiers.';

  @override
  String get localBlurbDesktop =>
      'Écoutez la musique de dossiers de cet ordinateur ou de disques externes. Ajoutez-en autant que vous voulez : ils sont analysés ensemble comme une seule bibliothèque. Linthra ne lit que les dossiers que vous choisissez dans le sélecteur de fichiers du système : aucune autorisation large sur le système de fichiers n’est nécessaire, et vos fichiers ne sont jamais déplacés ni copiés.';

  @override
  String get localPrivacy => 'Confidentialité et autorisations';

  @override
  String localAccessLine(String status) {
    return 'Accès à la musique de l’appareil : $status';
  }

  @override
  String get localAndroidSettings => 'Paramètres Android';

  @override
  String get localRefreshStatus => 'Actualiser l’état';

  @override
  String get localPermAllowed => 'Autorisé';

  @override
  String get localPermDenied => 'Refusé';

  @override
  String get localPermNotRequested => 'Non demandé';

  @override
  String get localPermUnavailable => 'Indisponible';

  @override
  String get localPermChecking => 'Vérification…';

  @override
  String get localAccessMediaStore =>
      'Mode bibliothèque locale : toute la musique de l’appareil via Android MediaStore. Android 13+ expose Musique et audio ; les versions plus anciennes d’Android utilisent l’ancienne autorisation de lecture du stockage partagé pour ce mode global. Révoquer cet accès arrête cette analyse.';

  @override
  String get localAccessSaf =>
      'Dossier sélectionné : autorisation ciblée du Storage Access Framework. Cette autorisation de dossier peut ne pas apparaître comme une autorisation Android classique.';

  @override
  String get localAccessNote =>
      'L’accès global n’est demandé que si vous choisissez Toute la musique de cet appareil. L’accès par dossier reste ciblé et séparé.';

  @override
  String get localRemoveFolder => 'Retirer ce dossier';

  @override
  String get localAddFolder => 'Ajouter un dossier';

  @override
  String get localUseFolder => 'Utiliser un dossier';

  @override
  String get localChangeFolder => 'Changer de dossier';

  @override
  String get localForget => 'Oublier la musique locale';

  @override
  String get bugIntro =>
      'Linthra peut générer un rapport de diagnostic sûr pour aider à corriger les bugs. Il est créé sur votre appareil : relisez-le avant de le partager, puis copiez-le ou ouvrez un ticket GitHub prérempli.';

  @override
  String get bugCopiedReview =>
      'Rapport de bug copié. Relisez-le avant de le partager.';

  @override
  String get bugCopiedPaste =>
      'Rapport de bug copié : collez-le dans un e-mail, un message ou un ticket.';

  @override
  String get bugOpeningIssue =>
      'Ouverture d’un ticket prérempli : relisez-le et envoyez-le vous-même.';

  @override
  String get bugBrowserFailed =>
      'Impossible d’ouvrir le navigateur : le lien du ticket a été copié à la place.';

  @override
  String get bugSaveDialog => 'Enregistrer le rapport de bug';

  @override
  String diagSavedTo(String path) {
    return 'Enregistré dans $path.';
  }

  @override
  String get bugSaveFailed =>
      'Impossible d’enregistrer le rapport. Essayez plutôt Copier.';

  @override
  String get bugBuilding => 'Création du rapport';

  @override
  String get bugGatherFailed =>
      'Impossible de rassembler le diagnostic pour le moment. Vous pouvez toujours ouvrir un ticket depuis le README du projet.';

  @override
  String get bugSafeReport =>
      'Linthra peut générer un rapport de diagnostic sûr pour aider à corriger les bugs.';

  @override
  String get bugSummary => 'Résumé';

  @override
  String get bugSummaryHint => 'Un résumé du problème en une ligne';

  @override
  String get bugWhatHappened => 'Ce qui s’est passé';

  @override
  String get bugWhatHappenedHint =>
      'Qu’avez-vous fait, et qu’est-ce qui a mal tourné ?';

  @override
  String get bugSteps => 'Étapes pour reproduire';

  @override
  String get bugExpected => 'Comportement attendu';

  @override
  String get bugExpectedHint => 'Qu’attendiez-vous ?';

  @override
  String get bugOpenIssue => 'Ouvrir un ticket GitHub';

  @override
  String get bugCopy => 'Copier le rapport de bug';

  @override
  String get bugShare => 'Partager le rapport de bug';

  @override
  String get bugSaveFile => 'Enregistrer le fichier du rapport';

  @override
  String get bugOnDevice =>
      'Le rapport est généré sur votre appareil. Relisez-le avant de le partager : rien n’est envoyé automatiquement.';

  @override
  String get bugIncludePlayback => 'Inclure l’état de lecture';

  @override
  String get bugIncludePlaybackHint =>
      'Sortie, état et une étiquette de titre hachée.';

  @override
  String get bugIncludeCache => 'Inclure l’état du cache';

  @override
  String get bugIncludeCacheHint =>
      'Quelle part de la limite du cache hors ligne est utilisée.';

  @override
  String get bugIncludeEvents => 'Inclure les événements récents de l’app';

  @override
  String get bugIncludeEventsHint =>
      'Les derniers événements de l’app sans secret (cycle de vie, lecture).';

  @override
  String get bugNoEvents => 'Aucun événement récent enregistré pour l’instant.';

  @override
  String get bugPreview => 'Aperçu';

  @override
  String get bugPreviewHint =>
      'Voici exactement ce qui sera copié, enregistré ou prérempli.';

  @override
  String get diagCopied =>
      'Diagnostic copié (sans mots de passe, jetons ni URL).';

  @override
  String get diagSaveDialog => 'Enregistrer le diagnostic';

  @override
  String get diagSaveFailed =>
      'Impossible d’enregistrer le diagnostic. Essayez plutôt Copier.';

  @override
  String get diagTitle => 'Diagnostic';

  @override
  String get diagIntro =>
      'Copiez un instantané sûr de l’app à coller dans un rapport de bug. Il n’inclut jamais votre mot de passe, vos jetons ni les URL complètes de vos serveurs : seulement les versions, l’état des connexions, l’hôte du serveur, des compteurs et l’état des fonctions.';

  @override
  String get diagCopy => 'Copier le diagnostic';

  @override
  String get linuxDiagReadFailed =>
      'Impossible de lire le moteur de lecture pour le moment.';

  @override
  String get linuxDiagCopied =>
      'Diagnostic de lecture copié (sans URL, jetons ni noms d’appareils).';

  @override
  String get linuxDiagTitle => 'Lecture sous Linux';

  @override
  String get linuxDiagIntro =>
      'Ce par quoi Linthra lit sur cette machine : le moteur, libmpv, la sortie sélectionnée et tout ce qui échoue. Il ne contient ni URL de flux, ni jetons, ni en-têtes, ni noms d’appareils, seulement le sous-système audio et le type de sortie.';

  @override
  String get linuxDiagCopy => 'Copier le rapport de lecture';

  @override
  String get linuxDiagShow => 'Afficher le rapport';

  @override
  String get sortAlbums => 'Trier les albums';

  @override
  String get searchKindArtist => 'Artiste';

  @override
  String get searchKindAlbum => 'Album';

  @override
  String get searchQuick => 'Recherche rapide';

  @override
  String get searchHintAll => 'Rechercher titres, albums, artistes, playlists';

  @override
  String get searchClear => 'Effacer la recherche';

  @override
  String get searchLoadingLibrary => 'Chargement de votre bibliothèque…';

  @override
  String get searchReadySoon => 'La recherche sera prête dans un instant.';

  @override
  String get searchYourLibrary => 'Rechercher dans votre bibliothèque';

  @override
  String get searchScope => 'Titres, albums, artistes et playlists.';

  @override
  String get searchSearching => 'Recherche…';

  @override
  String get searchPartialTitle =>
      'Une partie de votre bibliothèque n’a pas pu être chargée';

  @override
  String get searchPartialMessage =>
      'Les résultats restent incomplets jusqu’au prochain chargement.';

  @override
  String searchNoResultsFor(String query) {
    return 'Aucun résultat pour « $query »';
  }

  @override
  String get searchTryFewer =>
      'Essayez avec moins de mots, ou une partie d’un nom.';

  @override
  String get searchKeyboardHint =>
      '↑ ↓ pour naviguer · Entrée pour ouvrir · Échap pour fermer';

  @override
  String get searchHintLibrary => 'Rechercher titres, albums, artistes';

  @override
  String librarySyncingOne(String source) {
    return 'Votre bibliothèque $source se synchronise';
  }

  @override
  String get librarySyncingMany => 'Vos bibliothèques se synchronisent';

  @override
  String get localRootMediaOffTitle =>
      'L’accès à la musique de l’appareil est désactivé';

  @override
  String get localRootMediaOffExplanation =>
      'Linthra ne peut plus lire la bibliothèque musicale de cet appareil. La musique déjà indexée reste dans votre bibliothèque.';

  @override
  String get localRootMediaOffGuidance =>
      'Réactivez l’accès à la musique dans les paramètres Android, puis réessayez. Vous pouvez utiliser un dossier à la place à tout moment.';

  @override
  String get localRootMediaErrorTitle =>
      'Impossible de lire la musique de l’appareil';

  @override
  String get localRootMediaErrorExplanation =>
      'Linthra n’a pas pu lire la bibliothèque musicale de cet appareil, et Android n’a pas indiqué pourquoi. La musique déjà indexée reste dans votre bibliothèque.';

  @override
  String get localRootMediaErrorGuidance =>
      'Réessayez. Vous pouvez choisir un dossier à la place à tout moment.';

  @override
  String get localRootRevokedTitle => 'L’accès au dossier a été retiré';

  @override
  String get localRootRevokedExplanation =>
      'Linthra n’a plus l’autorisation de lire ce dossier. Sa musique reste dans votre bibliothèque.';

  @override
  String get localRootRevokedGuidance =>
      'Choisissez de nouveau le dossier avec le sélecteur du système pour rétablir l’accès.';

  @override
  String get localRootMissingTitle => 'Dossier introuvable';

  @override
  String get localRootMissingExplanation =>
      'Linthra ne trouve plus ce dossier. Le disque est peut-être déconnecté, ou le dossier a été déplacé, renommé ou supprimé. Sa musique reste dans votre bibliothèque dans tous les cas.';

  @override
  String get localRootMissingGuidance =>
      'Reconnectez le disque et réessayez, ou choisissez de nouveau le dossier si la musique a été déplacée.';

  @override
  String get localRootDeniedTitle => 'Autorisation refusée';

  @override
  String get localRootDeniedExplanation =>
      'Ce dossier existe toujours, mais Linthra n’a pas le droit de le lire. Ses autorisations ont peut-être changé, ou l’accès donné à Linthra a été retiré. Sa musique reste dans votre bibliothèque.';

  @override
  String get localRootDeniedGuidance =>
      'Vérifiez les autorisations du dossier et réessayez, ou choisissez-le de nouveau pour donner l’accès.';

  @override
  String get localRootUnavailableTitle => 'Le stockage ne répond pas';

  @override
  String get localRootUnavailableExplanation =>
      'Le disque ou le partage réseau de ce dossier ne répond pas pour le moment. Rien n’a changé dans votre configuration, et sa musique reste dans votre bibliothèque.';

  @override
  String get localRootUnavailableGuidance =>
      'Reconnectez-le, ou attendez qu’il revienne : Linthra réessaie tout seul et reprend le dossier dès qu’il répond.';

  @override
  String get localRootUnknownTitle => 'Impossible de lire le dossier';

  @override
  String get localRootUnknownExplanation =>
      'Linthra n’a pas pu lire ce dossier, et le système n’a pas indiqué pourquoi. Sa musique reste dans votre bibliothèque.';

  @override
  String get localRootUnknownGuidance =>
      'Réessayez, ou choisissez de nouveau le dossier pour rétablir l’accès.';

  @override
  String get localRootEmptyTitle => 'Le dossier est vide';

  @override
  String get localRootEmptyExplanation =>
      'Ce dossier existe mais il est vide, alors que votre bibliothèque contient de la musique qui en vient. S’il s’agit d’un disque ou d’un partage réseau, il n’est peut-être pas monté. Sa musique reste dans votre bibliothèque.';

  @override
  String get localRootEmptyGuidance =>
      'Montez le disque ou le partage et Linthra reprendra le dossier tout seul. Si vous l’avez vidé volontairement, indiquez-le pour retirer sa musique de votre bibliothèque.';

  @override
  String get libraryScanFailed =>
      'Impossible d’analyser ce dossier. Essayez de le choisir à nouveau, ou choisissez un autre dossier.';

  @override
  String get libraryOpenFailed =>
      'Impossible d’ouvrir votre bibliothèque musicale. Réessayez, ou réanalysez votre dossier de musique.';

  @override
  String get languageSystemDefault => 'Langue du système';

  @override
  String get languageSystemDefaultDescription =>
      'Utilise la langue de votre appareil si Linthra la propose, sinon l’anglais.';

  @override
  String get languageTranslationNote =>
      'La traduction est encore en cours. Ce qui n’est pas encore traduit s’affiche en anglais.';

  @override
  String get languageRestartNotice =>
      'Fermez complètement Linthra puis rouvrez-le pour appliquer la nouvelle langue.';

  @override
  String get sourceStatusConnected => 'Connecté';

  @override
  String get sourceStatusChecking => 'Vérification';

  @override
  String get sourceStatusUnreachable => 'Injoignable';

  @override
  String get sourceStatusSignInNeeded => 'Connexion requise';

  @override
  String sourceStatusConnectedDescription(String source) {
    return '$source connecté';
  }

  @override
  String sourceStatusCheckingDescription(String source) {
    return 'Vérification de $source';
  }

  @override
  String sourceStatusUnreachableDescription(String source) {
    return '$source indisponible';
  }

  @override
  String sourceStatusSignInNeededDescription(String source) {
    return '$source : connexion requise';
  }

  @override
  String get sourceStatusOpenConnectionsHint =>
      'Ouvre les paramètres de connexion';

  @override
  String get playerNowPlaying => 'Lecture en cours';

  @override
  String get playerClose => 'Fermer';

  @override
  String get shortcutPlayPause => 'Lecture / pause';

  @override
  String get shortcutPlayPauseHint =>
      'Lance ou met en pause ce qui est chargé.';

  @override
  String get shortcutNext => 'Titre suivant';

  @override
  String get shortcutNextHint => 'Passe au titre suivant de la file.';

  @override
  String get shortcutPrevious => 'Titre précédent';

  @override
  String get shortcutPreviousHint => 'Revient au titre précédent.';

  @override
  String get shortcutSearch => 'Rechercher';

  @override
  String get shortcutSearchHint => 'Ouvre la recherche rapide.';

  @override
  String get shortcutLibrary => 'Bibliothèque';

  @override
  String get shortcutLibraryHint => 'Va à l’onglet Bibliothèque.';

  @override
  String get shortcutQueue => 'File d’attente';

  @override
  String get shortcutQueueHint => 'Affiche ou masque la suite.';

  @override
  String get shortcutNowPlaying => 'Lecture en cours';

  @override
  String get shortcutNowPlayingHint => 'Ouvre le lecteur plein écran.';

  @override
  String get shortcutHelp => 'Aide des raccourcis';

  @override
  String get shortcutHelpHint => 'Affiche chaque raccourci et sa touche.';

  @override
  String get shortcutGroupPlayback => 'Lecture';

  @override
  String get shortcutGroupNavigation => 'Navigation';

  @override
  String get shortcutGroupLibrary => 'Bibliothèque';

  @override
  String get shortcutGroupHelp => 'Aide';

  @override
  String get shortcutsTitle => 'Raccourcis clavier';

  @override
  String get shortcutsMediaKeys =>
      'Les touches multimédias sont gérées par votre bureau, elles ne sont donc pas listées ici.';

  @override
  String get shortcutsShowAll => 'Afficher tous les raccourcis';

  @override
  String get meteredTitleDesktop => 'Connexions limitées';

  @override
  String get meteredTitleMobile => 'Wi-Fi et données mobiles';

  @override
  String get meteredIntroDesktop =>
      'Choisissez comment Linthra utilise les connexions que votre système marque comme limitées, comme le partage de connexion d’un téléphone. Les connexions hors ligne et inconnues restent protégées.';

  @override
  String get meteredIntroMobile =>
      'Choisissez comment Linthra utilise les réseaux limités comme la 4G, la 5G ou un point d’accès Wi-Fi limité. Les connexions hors ligne et inconnues restent protégées.';

  @override
  String get meteredSettingDesktop => 'Téléchargements sur connexions limitées';

  @override
  String get meteredSettingMobile => 'Utilisation des données mobiles';

  @override
  String get meteredWifiOnlyDesktop => 'Connexions illimitées seulement';

  @override
  String get meteredWifiOnlyMobile => 'Wi-Fi uniquement';

  @override
  String get meteredSaveData => 'Économiser les données';

  @override
  String get meteredUnlimitedDesktop => 'Illimité';

  @override
  String get meteredUnlimitedMobile => 'Forfait illimité';

  @override
  String get meteredWifiOnlyHintDesktop =>
      'Les téléchargements et le pré-cache intelligent attendent une connexion illimitée.';

  @override
  String get meteredWifiOnlyHintMobile =>
      'Les téléchargements et le pré-cache intelligent attendent un réseau illimité.';

  @override
  String get meteredSaveDataHintDesktop =>
      'Les téléchargements manuels peuvent utiliser une connexion limitée. Le pré-cache intelligent est en pause.';

  @override
  String get meteredSaveDataHintMobile =>
      'Les téléchargements manuels peuvent utiliser les données mobiles. Le pré-cache intelligent est en pause.';

  @override
  String get meteredUnlimitedHintDesktop =>
      'Les téléchargements et le pré-cache intelligent peuvent utiliser une connexion limitée.';

  @override
  String get meteredUnlimitedHintMobile =>
      'Les téléchargements et le pré-cache intelligent peuvent utiliser les données mobiles.';

  @override
  String get colorViolet => 'Violet';

  @override
  String get colorOrange => 'Orange';

  @override
  String get colorCyan => 'Cyan';

  @override
  String get colorBlue => 'Bleu';

  @override
  String get colorTeal => 'Sarcelle';

  @override
  String get colorGreen => 'Vert';

  @override
  String get colorGold => 'Or';

  @override
  String get colorPink => 'Rose';

  @override
  String get colorRed => 'Rouge';

  @override
  String get colorWhite => 'Blanc';

  @override
  String get themeModeSystem => 'Système';

  @override
  String get themeModeLight => 'Clair';

  @override
  String get themeModeDark => 'Sombre';

  @override
  String get iconClassic => 'Classique';

  @override
  String get iconClassicHint =>
      'L’égaliseur signature de Linthra, du violet à l’orange.';

  @override
  String get iconNeon => 'Néon';

  @override
  String get iconNeonHint => 'Du violet plein d’énergie au cyan électrique.';

  @override
  String get iconGold => 'Or';

  @override
  String get iconGoldHint => 'Le logo en noir et or.';

  @override
  String get iconBlackWhite => 'Noir et blanc';

  @override
  String get iconBlackWhiteHint =>
      'Strictement noir et blanc : pur, très contrasté, minimal.';

  @override
  String get customThemeIntro =>
      'Choisissez des couleurs séparées pour l’identité de Linthra et l’accent de lecture. Cela ne change que l’apparence, jamais les fonctions musicales.';

  @override
  String get customThemeUse => 'Utiliser la palette personnalisée';

  @override
  String get customThemeUseHint =>
      'Remplace les couleurs choisies par le thème d’icône de l’app.';

  @override
  String get customThemeIdentity => 'Couleur d’identité';

  @override
  String get customThemeAccent => 'Accent de lecture';

  @override
  String get customThemeReset => 'Réinitialiser les couleurs';

  @override
  String get customThemeBadgeIncluded => 'Inclus';

  @override
  String get customThemeBadgeSponsor => 'GitHub Sponsor';

  @override
  String get customThemeBadgeMonthly => 'Parrain mensuel';

  @override
  String get customThemeTitle => 'Palette de couleurs personnalisée';

  @override
  String get customThemeLocked =>
      'Les couleurs personnalisées se débloquent pour les parrains GitHub mensuels actifs. Tous les thèmes d’icône intégrés et toutes les fonctions musicales de base restent gratuits.';

  @override
  String get customThemeSponsor => 'Parrainer chaque mois sur GitHub';

  @override
  String get customThemeChecking => 'Vérification de GitHub…';

  @override
  String get customThemeUnlocked =>
      'Parrainage GitHub vérifié. Couleurs personnalisées débloquées.';

  @override
  String get customThemeVerified => 'Parrainage GitHub vérifié';

  @override
  String get customThemeActive => 'Le parrainage mensuel est actif.';

  @override
  String customThemeConnectedAs(String login) {
    return 'Connecté en tant que @$login.';
  }

  @override
  String get customThemeDisconnect => 'Déconnecter';

  @override
  String get playerNothingPlayingTitle => 'Aucune lecture';

  @override
  String get playerNothingPlayingMessage =>
      'Choisissez un titre pour lancer l’écoute.';

  @override
  String get playerPlay => 'Lecture';

  @override
  String get playerPause => 'Pause';

  @override
  String get playerPrevious => 'Précédent';

  @override
  String get playerNext => 'Suivant';

  @override
  String get playerBuffering => 'Chargement';

  @override
  String get playerBufferingHint => 'Chargement…';

  @override
  String get playerReconnecting => 'Reconnexion…';

  @override
  String get playerShuffle => 'Lecture aléatoire';

  @override
  String get playerShuffleOn => 'Lecture aléatoire activée';

  @override
  String get playerRepeatOff => 'Répéter';

  @override
  String get playerRepeatAll => 'Tout répéter';

  @override
  String get playerRepeatOne => 'Répéter le titre';

  @override
  String get playerFavorite => 'Ajouter aux favoris';

  @override
  String get playerRemoveFavorite => 'Retirer des favoris';

  @override
  String get playerAddToPlaylist => 'Ajouter à une playlist';

  @override
  String get playerQueue => 'File d’attente';

  @override
  String get playerShowQueue => 'Afficher la file d’attente';

  @override
  String get playerHideQueue => 'Masquer la file d’attente';

  @override
  String get playerLyrics => 'Paroles';

  @override
  String get playerHideLyrics => 'Masquer les paroles';

  @override
  String get playerSleepTimer => 'Minuteur de mise en veille';

  @override
  String get playerSleepTimerOn => 'Minuteur de mise en veille (actif)';

  @override
  String get playerMute => 'Couper le son';

  @override
  String get playerUnmute => 'Réactiver le son';

  @override
  String get playerVolume => 'Volume';

  @override
  String playerVolumePercent(int percent) {
    return '$percent %';
  }

  @override
  String get playerCasting => 'Diffusion en cours';

  @override
  String playerCastingTo(String device) {
    return 'Diffusion sur $device';
  }

  @override
  String get playerPosition => 'Position de lecture';

  @override
  String playerPositionOf(String position, String duration) {
    return '$position sur $duration';
  }

  @override
  String get playerPositionUnknown => 'Inconnue';

  @override
  String get castTitle => 'Diffuser';

  @override
  String get castNotAvailableHere => 'La diffusion n’est pas disponible ici';

  @override
  String get castNeedsMobile =>
      'La diffusion vers un Chromecast nécessite Android ou iOS. Le bouton est ici ; choisissez un appareil depuis une plateforme compatible.';

  @override
  String get castSameWifi =>
      'Vérifiez qu’un appareil de diffusion est sur le même réseau Wi-Fi.';

  @override
  String get castSearchAgain => 'Rechercher à nouveau';

  @override
  String castConnectingTo(String device) {
    return 'Connexion à $device…';
  }

  @override
  String get castSearching => 'Recherche d’appareils…';

  @override
  String get castNoDevicesFound => 'Aucun appareil trouvé';

  @override
  String get castForgetDeviceQuestion => 'Oublier cet appareil ?';

  @override
  String castForgetDeviceBody(String device) {
    return 'Linthra ne vérifiera plus que $device est bien l’appareil utilisé auparavant, et fera confiance au prochain appareil qui répond à ce nom. Faites-le si vous l’avez remplacé.';
  }

  @override
  String get commonCancel => 'Annuler';

  @override
  String get playlistNotFound => 'Playlist introuvable';

  @override
  String get playlistMaybeDeleted => 'Elle a peut-être été supprimée.';

  @override
  String get playlistActions => 'Actions de la playlist';

  @override
  String get playlistRename => 'Renommer';

  @override
  String get playlistDownloadAll => 'Tout télécharger';

  @override
  String get playlistDelete => 'Supprimer la playlist';

  @override
  String get playlistLoading => 'Chargement de la playlist';

  @override
  String get playlistLoadFailed => 'Impossible de charger cette playlist';

  @override
  String get commonTryAgainInAMoment => 'Réessayez dans un instant.';

  @override
  String get playlistNoSongs => 'Aucun titre pour l’instant';

  @override
  String playlistMissingSongs(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count titres ne sont plus dans votre bibliothèque.',
      one: '1 titre n’est plus dans votre bibliothèque.',
    );
    return '$_temp0';
  }

  @override
  String get playlistAddSongsHint =>
      'Ajoutez des titres depuis votre bibliothèque ou l’écran En lecture.';

  @override
  String get playlistTrackActions => 'Actions du titre';

  @override
  String get playlistAddToFavorites => 'Ajouter aux favoris';

  @override
  String get playlistPlayNext => 'Lire ensuite';

  @override
  String get playlistAddToQueue => 'Ajouter à la file d’attente';

  @override
  String get playlistRemoveFrom => 'Retirer de la playlist';

  @override
  String get playlistCancelSelection => 'Annuler la sélection';

  @override
  String get playlistRemoveOfflineCopies => 'Supprimer les copies hors ligne';

  @override
  String get playlistRemoveFromLinthra => 'Retirer de Linthra';

  @override
  String playlistDeleteQuestion(String name) {
    return 'Supprimer la playlist « $name » ? Elle sera retirée de Linthra. Une playlist synchronisée peut aussi être supprimée du serveur si la synchro est activée.';
  }

  @override
  String get playlistDeleteConfirm => 'Supprimer';

  @override
  String playlistRemovedOne(String title) {
    return '« $title » retiré de la playlist.';
  }

  @override
  String get playlistUndo => 'Annuler';

  @override
  String playlistRemoveOneQuestion(String title) {
    return 'Retirer « $title » de cette playlist ?';
  }

  @override
  String playlistRemoveManyQuestion(int count) {
    return 'Retirer $count titres de cette playlist ?';
  }

  @override
  String get playlistRemoveConfirm => 'Retirer';

  @override
  String get playlistRemovedSingle => '1 titre retiré de la playlist.';

  @override
  String playlistRemovedMany(int count) {
    return '$count titres retirés de la playlist.';
  }

  @override
  String get playlistNew => 'Nouvelle playlist';

  @override
  String get favoritesTitle => 'Favoris';

  @override
  String get mixFavoritesDescription => 'Les titres que vous avez aimés';

  @override
  String get mixesTitle => 'Mix intelligents';

  @override
  String get mixesMadeByLinthra => 'Créés par Linthra';

  @override
  String get playlistsLoading => 'Chargement des playlists';

  @override
  String get playlistsNone => 'Aucune playlist pour l’instant';

  @override
  String get playlistsNoneSynced =>
      'Créez-en une avec « Nouvelle playlist ». Les playlists de votre serveur apparaissent ici après la synchronisation de votre bibliothèque.';

  @override
  String get playlistsNoneLocal =>
      'Créez-en une avec « Nouvelle playlist », ou connectez-vous à Jellyfin ou Navidrome dans les Réglages pour importer les playlists de votre serveur.';

  @override
  String get playlistsLoadFailed => 'Impossible de charger vos playlists';

  @override
  String playlistAddManyTitle(int count) {
    return 'Ajouter $count titres à une playlist';
  }

  @override
  String get playlistsCreateToAdd =>
      'Créez-en une pour commencer à ajouter des titres.';

  @override
  String get playlistCreate => 'Créer';

  @override
  String get playlistRenameTitle => 'Renommer la playlist';

  @override
  String get playlistSave => 'Enregistrer';

  @override
  String get playlistName => 'Nom';

  @override
  String get playlistNameHint => 'Ma playlist';

  @override
  String get playlistDescription => 'Description (facultative)';

  @override
  String playlistSyncWith(String server) {
    return 'Synchroniser avec $server';
  }

  @override
  String get playlistSyncWithHint =>
      'Créer aussi cette playlist sur votre serveur.';

  @override
  String get playlistSyncTo => 'Synchroniser vers';

  @override
  String get playlistDeviceOnly => 'Sur cet appareil uniquement';

  @override
  String get favoritesLoading => 'Chargement des favoris';

  @override
  String get favoritesNone => 'Aucun favori pour l’instant';

  @override
  String get favoritesNoneHint =>
      'Touchez le cœur d’un titre pour l’ajouter ici.';

  @override
  String get favoritesLoadFailed => 'Impossible de charger vos favoris';

  @override
  String get mixNotFound => 'Mix introuvable';

  @override
  String get mixNoLongerAvailable =>
      'Ce mix intelligent n’est plus disponible.';

  @override
  String get mixLoadingTracks => 'Chargement des titres';

  @override
  String get mixBuildFailed => 'Impossible de créer ce mix';

  @override
  String get mixEmpty => 'Rien ici pour l’instant';

  @override
  String get mixesLoading => 'Chargement des mix intelligents';

  @override
  String get mixesBuildFailed => 'Impossible de créer vos mix';

  @override
  String playlistOnlyServerTracks(String server, String name) {
    return 'Seuls les titres $server peuvent être ajoutés à $name.';
  }

  @override
  String playlistAlreadyHasOne(String name) {
    return 'Ce titre est déjà dans $name.';
  }

  @override
  String playlistAlreadyHasMany(String name) {
    return 'Ces titres sont déjà dans $name.';
  }

  @override
  String playlistAddedOne(String name) {
    return 'Ajouté à $name.';
  }

  @override
  String playlistAddedMany(int count, String name) {
    return '$count titres ajoutés à $name.';
  }

  @override
  String playlistAddedWithSkipped(String base, int count) {
    return '$base $count ignoré(s) (déjà ajouté(s) ou non pris en charge).';
  }

  @override
  String playlistSongCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count titres',
      one: '1 titre',
      zero: '0 titre',
    );
    return '$_temp0';
  }

  @override
  String get playlistSyncFailed => 'Échec de la synchro';

  @override
  String get mixRecentlyAddedTitle => 'Ajoutés récemment';

  @override
  String get mixRecentlyAddedDescription => 'Nouveautés de votre bibliothèque';

  @override
  String get mixRecentlyAddedEmptyHint =>
      'Ajoutez un dossier de musique ou synchronisez un serveur pour remplir votre bibliothèque.';

  @override
  String get mixRecentlyPlayedTitle => 'Écoutés récemment';

  @override
  String get mixRecentlyPlayedDescription => 'Reprenez où vous en étiez';

  @override
  String get mixRecentlyPlayedEmptyHint =>
      'Écoutez de la musique et elle apparaîtra ici.';

  @override
  String get mixMostPlayedTitle => 'Les plus écoutés';

  @override
  String get mixMostPlayedDescription => 'Les titres que vous écoutez le plus';

  @override
  String get mixMostPlayedEmptyHint =>
      'Vos titres les plus écoutés apparaissent ici au fil de vos écoutes.';

  @override
  String get mixFavoritesTitle => 'Favoris';

  @override
  String get mixFavoritesEmptyHint =>
      'Touchez le cœur d’un titre pour l’ajouter ici.';

  @override
  String get mixDownloadedTitle => 'Téléchargés';

  @override
  String get mixDownloadedDescription => 'Disponibles hors ligne';

  @override
  String get mixDownloadedEmptyHint =>
      'Téléchargez des titres pour le hors ligne et ils apparaîtront ici.';

  @override
  String get mixRandomTitle => 'Mix aléatoire';

  @override
  String get mixRandomDescription => 'Un nouveau mélange à chaque fois';

  @override
  String get mixRandomEmptyHint =>
      'Ajoutez de la musique et Linthra vous préparera un mix.';

  @override
  String get mixNeverPlayedTitle => 'Jamais écoutés';

  @override
  String get mixNeverPlayedDescription =>
      'Des pépites que vous n’avez pas encore écoutées';

  @override
  String get mixNeverPlayedEmptyHint =>
      'Une fois que vous aurez tout écouté, ce mix sera vide.';

  @override
  String get castForget => 'Oublier';

  @override
  String castForgetFailed(String device) {
    return 'Linthra n’a pas pu oublier $device.';
  }

  @override
  String castForgotten(String device) {
    return 'Linthra vérifiera de nouveau $device à la prochaine connexion.';
  }

  @override
  String get castConnected => 'Connecté';

  @override
  String get castDisconnect => 'Déconnecter';

  @override
  String castMoreOptions(String device) {
    return 'Plus d’options pour $device';
  }

  @override
  String get castForgetDevice => 'Oublier cet appareil';

  @override
  String get castVolume => 'Volume de diffusion';

  @override
  String get castNoVolumeControl =>
      'Cet appareil ne permet pas de régler le volume depuis Linthra.';

  @override
  String get castNotAvailable => 'Diffuser (non disponible ici)';

  @override
  String get castNoticeSearchFailed =>
      'La recherche d’appareils a échoué. Vérifiez votre Wi-Fi et réessayez.';

  @override
  String get castNoticeLocalNetworkOff =>
      'Linthra a besoin de l’accès au réseau local pour trouver les appareils. Autorisez-le quand Android le demande, ou dans les réglages d’Android, sous Autorisations > Appareils à proximité.';

  @override
  String get castNoticeUnreachable =>
      'Impossible de se connecter à cet appareil. Vérifiez qu’il est allumé et sur le même réseau Wi-Fi.';

  @override
  String get castNoticeNotGenuine =>
      'Cet appareil n’a pas pu prouver qu’il est un véritable appareil Cast. Rien ne lui a été envoyé.';

  @override
  String get castNoticeChangedDevice =>
      'Ce n’est pas l’appareil que vous utilisiez sous ce nom. Rien ne lui a été envoyé. Si vous l’avez remplacé, oubliez l’appareil ci-dessous puis reconnectez-vous.';

  @override
  String get castNoticeCannotRemember =>
      'Linthra n’a pas pu vérifier de quel appareil il s’agit et ne s’est pas connecté. Réessayez.';

  @override
  String get castNoticeNoPlayer =>
      'Cet appareil a répondu, mais n’a pas pu démarrer la lecture. Réessayez ou redémarrez l’appareil.';

  @override
  String get castNoticeConnectionLost =>
      'La connexion à l’appareil de diffusion a été perdue.';

  @override
  String get castNoticeStoppedElsewhere =>
      'La diffusion a été arrêtée depuis l’appareil ou une autre application.';

  @override
  String get castNoticeLocalTrack =>
      'Ce morceau est un fichier sur cet appareil. Pour l’instant, seuls les morceaux de Jellyfin, Navidrome ou Subsonic peuvent être diffusés.';

  @override
  String get castNoticeSignInNeeded =>
      'Reconnectez-vous au serveur de ce morceau pour le diffuser.';

  @override
  String get castNoticeTrackUnavailable =>
      'Impossible d’obtenir ce morceau depuis votre serveur.';

  @override
  String get castNoticeTrackNotPlayed =>
      'L’appareil de diffusion n’a pas pu lire ce morceau.';

  @override
  String get castPrivacy =>
      'L’appareil reçoit la musique de Linthra, jamais l’adresse ni l’identifiant de votre serveur.';

  @override
  String get castShowDetails => 'Afficher le morceau sur l’appareil';

  @override
  String get castShowDetailsHelp =>
      'Envoie son titre, son artiste, son album et sa pochette, à partir du prochain morceau. Le lecteur de Google, sur l’appareil, peut les lire.';

  @override
  String playerFailureSkipping(String reason) {
    return '$reason, passage au titre suivant';
  }

  @override
  String get failureKindPlaybackProblem => 'Problème de lecture';

  @override
  String get failureKindFileUnavailable => 'Fichier indisponible';

  @override
  String get failureKindSignInNeeded => 'Connexion requise';

  @override
  String get failureKindCantPlay => 'Impossible de lire ce titre';

  @override
  String get failureKindEngineUnavailable => 'Moteur audio indisponible';

  @override
  String get ctrlStorageUnavailable =>
      'Cet appareil n’a pas de trousseau de clés pour le stocker de façon sécurisée.';

  @override
  String get ctrlStorageLocked =>
      'Déverrouillez votre trousseau de clés et réessayez.';

  @override
  String get ctrlStorageDenied =>
      'Votre trousseau de clés a refusé l’accès à Linthra.';

  @override
  String get ctrlStorageUnknown => 'Réessayez.';

  @override
  String get ctrlLocalNetworkPermanent =>
      'L’accès au réseau local est désactivé pour Linthra, qui ne peut donc pas joindre un serveur de votre réseau. Activez-le dans les paramètres Android : Applications > Linthra > Autorisations > Appareils à proximité.';

  @override
  String get ctrlLocalNetworkNeeded =>
      'Linthra a besoin de l’accès au réseau local pour joindre un serveur de votre réseau. Autorisez-le quand Android le demande, ou dans Paramètres > Connexions > Accès au réseau local.';

  @override
  String get ctrlUrlUnparseable =>
      'Cela ne ressemble pas à une adresse web valide.';

  @override
  String get ctrlUrlScheme =>
      'L’adresse doit commencer par https:// (ou http:// sur un réseau local).';

  @override
  String ctrlUrlEmpty(String provider, String example) {
    return 'Saisissez l’adresse de votre serveur $provider, par exemple $example';
  }

  @override
  String ctrlUrlEmptyGeneric(String example) {
    return 'Saisissez l’adresse de votre serveur, par exemple $example';
  }

  @override
  String ctrlUrlEmptyHost(String example) {
    return 'Il manque le nom du serveur dans l’adresse, par exemple $example';
  }

  @override
  String ctrlUrlInvalidPort(String example) {
    return 'Le port doit être un nombre de 1 à 65535, par exemple $example';
  }

  @override
  String ctrlListAnd(String head, String last) {
    return '$head et $last';
  }

  @override
  String ctrlSyncTracks(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count titres',
      one: '1 titre',
      zero: '0 titre',
    );
    return '$_temp0';
  }

  @override
  String ctrlSyncPlaylists(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count playlists',
      one: '1 playlist',
      zero: '0 playlist',
    );
    return '$_temp0';
  }

  @override
  String ctrlSyncFavorites(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count favoris',
      one: '1 favori',
      zero: '0 favori',
    );
    return '$_temp0';
  }

  @override
  String get ctrlSyncPlaylistsFailed =>
      'Les playlists n’ont pas pu être chargées.';

  @override
  String get ctrlSyncFavoritesFailed =>
      'Les favoris n’ont pas pu être synchronisés.';

  @override
  String get ctrlSyncBothFailed =>
      'Les playlists n’ont pas pu être chargées et les favoris n’ont pas pu être synchronisés.';

  @override
  String get ctrlSyncSomeSkipped =>
      'Certains éléments n’ont pas pu être synchronisés.';

  @override
  String ctrlJellyfinRestoreFailed(String remedy) {
    return 'Impossible de restaurer votre connexion Jellyfin enregistrée depuis cet appareil. $remedy';
  }

  @override
  String ctrlJellyfinSaveFailed(String remedy) {
    return 'Impossible d’enregistrer votre connexion Jellyfin sur cet appareil. $remedy';
  }

  @override
  String ctrlJellyfinRemoveFailed(String remedy) {
    return 'Impossible de supprimer votre connexion Jellyfin de cet appareil. $remedy';
  }

  @override
  String ctrlJellyfinTested(String server, String version) {
    return 'Connecté à $server (Jellyfin $version).';
  }

  @override
  String get ctrlConnectionStopped => 'Déconnecté. Vous pouvez réessayer.';

  @override
  String get ctrlJellyfinSignedOut =>
      'Déconnecté. Vos réglages Jellyfin ont été effacés.';

  @override
  String ctrlJellyfinSignedIn(String who) {
    return 'Connecté en tant que $who.';
  }

  @override
  String ctrlJellyfinSignedInOn(String who, String server) {
    return 'Connecté en tant que $who sur $server.';
  }

  @override
  String get ctrlSignedInYou => 'vous';

  @override
  String get ctrlJellyfinNotReachable =>
      'Impossible de joindre le serveur. Vérifiez l’adresse et que vous êtes en ligne. Si votre serveur est derrière Cloudflare, vérifiez que le tunnel fonctionne.';

  @override
  String get ctrlJellyfinUnauthorized =>
      'Le serveur n’a pas accepté votre nom d’utilisateur ou votre mot de passe.';

  @override
  String get ctrlJellyfinUsernameMissing =>
      'Saisissez votre nom d’utilisateur Jellyfin.';

  @override
  String get ctrlJellyfinNotJellyfin =>
      'Cette adresse a répondu, mais ce n’est pas un serveur Jellyfin. Vérifiez l’URL. Si vous utilisez Cloudflare, vérifiez que le domaine pointe vers votre instance Jellyfin.';

  @override
  String ctrlJellyfinServerError(int status) {
    return 'Le serveur Jellyfin a signalé une erreur (HTTP $status). Réessayez dans un instant.';
  }

  @override
  String get ctrlJellyfinWebPage =>
      'Votre serveur a renvoyé une page web au lieu de l’audio. Vérifiez votre accès Cloudflare/Jellyfin.';

  @override
  String get ctrlJellyfinNotAudio =>
      'Jellyfin n’a pas renvoyé de flux audio pour ce titre.';

  @override
  String get ctrlJellyfinStreamUnavailable =>
      'Ce titre n’est pas disponible en streaming depuis votre serveur pour le moment. Il a peut-être été déplacé ou supprimé.';

  @override
  String get ctrlJellyfinUnsupported =>
      'Votre serveur Jellyfin a renvoyé une réponse que Linthra ne peut pas utiliser. Il utilise peut-être une version non prise en charge.';

  @override
  String ctrlJellyfinUnsupportedStatus(int status) {
    return 'Votre serveur Jellyfin a renvoyé une réponse que Linthra ne peut pas utiliser (HTTP $status). Il utilise peut-être une version non prise en charge.';
  }

  @override
  String ctrlJellyfinUnexpected(int status) {
    return 'Réponse inattendue du serveur (HTTP $status).';
  }

  @override
  String get ctrlJellyfinSyncConnectFirst =>
      'Connectez-vous à votre serveur Jellyfin dans les Paramètres avant de synchroniser.';

  @override
  String get ctrlJellyfinSyncSaveFailed =>
      'Un problème est survenu lors de l’enregistrement de votre bibliothèque Jellyfin. Réessayez.';

  @override
  String get ctrlJellyfinSyncing =>
      'Synchronisation de votre bibliothèque Jellyfin…';

  @override
  String get ctrlJellyfinSyncEmpty =>
      'Votre bibliothèque Jellyfin semble vide. Rien à synchroniser pour l’instant.';

  @override
  String ctrlJellyfinSynced(String parts) {
    return 'Synchronisé depuis votre bibliothèque Jellyfin : $parts.';
  }

  @override
  String get ctrlJellyfinSkippedAll =>
      'Certains éléments de votre bibliothèque Jellyfin n’ont pas pu être synchronisés.';

  @override
  String get ctrlJellyfinSyncUnreachable =>
      'Impossible de joindre votre serveur Jellyfin. Vérifiez votre connexion et que le serveur est en ligne.';

  @override
  String get ctrlJellyfinSyncSignIn =>
      'Votre session Jellyfin a expiré. Déconnectez-vous puis reconnectez-vous pour la renouveler.';

  @override
  String get ctrlJellyfinSyncPartial =>
      'Votre serveur est connecté, mais la bibliothèque n’a pas pu être entièrement synchronisée pour le moment. Votre musique existante est toujours là. Réessayez dans un instant.';

  @override
  String get ctrlJellyfinSyncRetry =>
      'Votre serveur Jellyfin a signalé une erreur. Réessayez dans un instant.';

  @override
  String ctrlSubsonicRestoreFailed(String remedy) {
    return 'Impossible de restaurer votre connexion Navidrome/Subsonic enregistrée depuis cet appareil. $remedy';
  }

  @override
  String ctrlSubsonicSaveFailed(String remedy) {
    return 'Impossible d’enregistrer votre connexion Navidrome/Subsonic sur cet appareil. $remedy';
  }

  @override
  String ctrlSubsonicRemoveFailed(String remedy) {
    return 'Impossible de supprimer votre connexion Navidrome/Subsonic de cet appareil. $remedy';
  }

  @override
  String ctrlSubsonicTested(String product) {
    return 'Connecté à $product.';
  }

  @override
  String ctrlSubsonicTestedVersion(String product, String version) {
    return 'Connecté à $product $version.';
  }

  @override
  String get ctrlSubsonicSignedOut =>
      'Déconnecté. Vos réglages Subsonic ont été effacés.';

  @override
  String ctrlSubsonicSignedIn(String who) {
    return 'Connecté en tant que $who.';
  }

  @override
  String ctrlSubsonicSignedInOn(String who, String server) {
    return 'Connecté en tant que $who sur $server.';
  }

  @override
  String get ctrlSubsonicNotReachable =>
      'Impossible de joindre le serveur. Vérifiez l’adresse et que vous êtes en ligne. Si votre serveur est derrière un proxy inverse ou Cloudflare, vérifiez qu’il fonctionne.';

  @override
  String get ctrlSubsonicCleartext =>
      'La connexion http:// non sécurisée vers votre serveur a été bloquée. Utilisez une adresse https://, ou autorisez l’accès en clair (http) pour un serveur de votre réseau local.';

  @override
  String get ctrlSubsonicLegacyHttps =>
      'La connexion héritée envoie votre mot de passe à chaque requête : elle ne fonctionne donc qu’avec une adresse https://.';

  @override
  String get ctrlSubsonicRedirect =>
      'Votre serveur a redirigé la requête. Avec la connexion héritée, Linthra n’envoie votre mot de passe qu’à l’adresse exacte que vous avez saisie : connectez-vous avec l’adresse vers laquelle votre serveur redirige.';

  @override
  String get ctrlSubsonicInsecure =>
      'Impossible de vérifier le certificat de sécurité de votre serveur. S’il utilise un certificat auto-signé, placez-le derrière un proxy inverse avec un certificat de confiance, ou utilisez http:// sur un réseau local de confiance.';

  @override
  String get ctrlSubsonicUnauthorized =>
      'Le serveur n’a pas accepté votre nom d’utilisateur ou votre mot de passe.';

  @override
  String get ctrlSubsonicUsernameMissing =>
      'Saisissez votre nom d’utilisateur.';

  @override
  String get ctrlSubsonicPasswordMissing => 'Saisissez votre mot de passe.';

  @override
  String get ctrlSubsonicNotSubsonic =>
      'Cette adresse a répondu, mais ce n’est pas un serveur compatible Subsonic (comme Navidrome). Vérifiez l’URL : elle doit pointer vers la racine du serveur, pas vers une sous-page.';

  @override
  String get ctrlSubsonicServerError =>
      'Votre serveur de musique a signalé une erreur. Réessayez dans un instant.';

  @override
  String ctrlSubsonicServerErrorStatus(int status) {
    return 'Votre serveur de musique a signalé une erreur (HTTP $status). Réessayez dans un instant.';
  }

  @override
  String get ctrlSubsonicStreamUnavailable =>
      'Ce titre n’est pas disponible sur votre serveur pour le moment. Il a peut-être été déplacé ou supprimé.';

  @override
  String get ctrlSubsonicUnsupported =>
      'Votre serveur de musique a renvoyé une réponse que Linthra ne peut pas utiliser. Il utilise peut-être une version non prise en charge.';

  @override
  String ctrlSubsonicUnsupportedStatus(int status) {
    return 'Votre serveur de musique a renvoyé une réponse que Linthra ne peut pas utiliser (HTTP $status). Il utilise peut-être une version non prise en charge.';
  }

  @override
  String get ctrlSubsonicPlaylistTooLarge =>
      'Cette playlist contient trop de titres pour être envoyée à votre serveur en une seule requête : le serveur, ou un proxy placé devant, l’a refusée comme trop volumineuse (HTTP 413). Augmentez la limite de taille des requêtes du proxy.';

  @override
  String ctrlSubsonicPlaylistTooLong(int status) {
    return 'Cette playlist contient trop de titres pour être envoyée à votre serveur en une seule requête : le serveur, ou un proxy placé devant, l’a refusée comme trop longue (HTTP $status). Augmentez la limite de longueur d’URL du proxy, ou utilisez une version du serveur qui prend en charge les envois de formulaires OpenSubsonic.';
  }

  @override
  String get ctrlSubsonicSyncConnectFirst =>
      'Connectez-vous à votre serveur Subsonic/Navidrome dans les Paramètres avant de synchroniser.';

  @override
  String get ctrlSubsonicSyncSaveFailed =>
      'Un problème est survenu lors de l’enregistrement de votre bibliothèque. Réessayez.';

  @override
  String ctrlSubsonicSavedKept(String message, int saved) {
    String _temp0 = intl.Intl.pluralLogic(
      saved,
      locale: localeName,
      other: '$saved titres ont été enregistrés',
      one: '1 titre a été enregistré',
    );
    return '$message $_temp0.';
  }

  @override
  String ctrlSubsonicSavedRetry(String message, int saved) {
    String _temp0 = intl.Intl.pluralLogic(
      saved,
      locale: localeName,
      other: '$saved titres ont été enregistrés',
      one: '1 titre a été enregistré',
    );
    return '$message $_temp0 ; Linthra réessaiera à votre retour dans l’app.';
  }

  @override
  String get ctrlSubsonicSyncing => 'Synchronisation de votre bibliothèque…';

  @override
  String get ctrlSubsonicSyncEmpty =>
      'Votre bibliothèque semble vide. Rien à synchroniser pour l’instant.';

  @override
  String get ctrlSubsonicSyncedLibrary => 'Bibliothèque synchronisée.';

  @override
  String ctrlSubsonicSynced(String parts) {
    return 'Synchronisé : $parts.';
  }

  @override
  String ctrlSubsonicUnreadAlbums(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          '$count albums n’ont pas pu être lus, donc rien n’a été supprimé cette fois. Synchronisez à nouveau pour les réessayer.',
      one:
          '1 album n’a pas pu être lu, donc rien n’a été supprimé cette fois. Synchronisez à nouveau pour le réessayer.',
    );
    return '$_temp0';
  }

  @override
  String get ctrlSubsonicIncomplete =>
      'Linthra n’a pas pu confirmer qu’elle avait lu toute votre bibliothèque, donc rien n’a été supprimé cette fois.';

  @override
  String ctrlSubsonicSomeFailed(String failures) {
    return 'Certains éléments n’ont pas pu être synchronisés ($failures).';
  }

  @override
  String get ctrlSubsonicPlaylistsPart =>
      'les playlists n’ont pas pu être chargées';

  @override
  String get ctrlSubsonicFavoritesPart =>
      'les favoris n’ont pas pu être synchronisés';

  @override
  String get ctrlSubsonicSyncUnreachable =>
      'Impossible de joindre votre serveur de musique. Vérifiez votre connexion et que le serveur est en ligne.';

  @override
  String get ctrlSubsonicSyncRejected =>
      'Votre session a été refusée. Déconnectez-vous puis reconnectez-vous pour la renouveler.';

  @override
  String get ctrlSubsonicSyncNotSubsonic =>
      'Ce serveur n’a pas répondu comme Subsonic. Vérifiez l’adresse du serveur dans les Paramètres.';

  @override
  String ctrlPlexRestoreFailed(String remedy) {
    return 'Impossible de restaurer votre connexion Plex enregistrée depuis cet appareil. $remedy Si vous utilisez Plex, reconnectez-vous ci-dessous.';
  }

  @override
  String get ctrlPlexTested =>
      'Votre serveur Plex Media Server a été trouvé et il a accepté le jeton.';

  @override
  String ctrlPlexTestedVersion(String version) {
    return 'Votre serveur Plex Media Server ($version) a été trouvé et il a accepté le jeton.';
  }

  @override
  String get ctrlPlexContacting => 'Connexion à plex.tv…';

  @override
  String get ctrlPlexApprove =>
      'Autorisez Linthra sur la page de connexion Plex qui vient de s’ouvrir, puis revenez ici.';

  @override
  String get ctrlPlexFindingUsers =>
      'Connecté. Recherche de vos utilisateurs Plex…';

  @override
  String get ctrlPlexFindingServers =>
      'Recherche de vos serveurs Plex Media Server…';

  @override
  String ctrlPlexSwitching(String who) {
    return 'Passage à $who…';
  }

  @override
  String get ctrlPlexYourUser => 'votre utilisateur Plex';

  @override
  String get ctrlPlexUserFallback => 'Utilisateur Plex';

  @override
  String get ctrlPlexPinRejected =>
      'Ce code PIN n’a pas été accepté. Vérifiez-le et réessayez.';

  @override
  String ctrlPlexConnectingTo(String server) {
    return 'Connexion à $server…';
  }

  @override
  String get ctrlPlexYourServer => 'votre serveur Plex';

  @override
  String ctrlPlexSessionSaveFailed(String remedy) {
    return 'Impossible d’enregistrer votre session Plex sur cet appareil. $remedy';
  }

  @override
  String ctrlPlexSelectionSaveFailed(String remedy) {
    return 'Impossible d’enregistrer votre sélection de bibliothèques. $remedy';
  }

  @override
  String ctrlPlexRemoveFailed(String remedy) {
    return 'Impossible de supprimer votre session Plex de cet appareil. $remedy';
  }

  @override
  String get ctrlPlexDisconnectedAll =>
      'Déconnecté. Votre session Plex et les titres Plex synchronisés ont été supprimés de cet appareil.';

  @override
  String get ctrlPlexDisconnected =>
      'Déconnecté. Votre session Plex a été supprimée de cet appareil.';

  @override
  String ctrlPlexConnected(String where) {
    return 'Connecté à $where.';
  }

  @override
  String ctrlPlexConnectedVersion(String where, String version) {
    return 'Connecté à $where (Plex Media Server $version).';
  }

  @override
  String get ctrlPlexNotReachable =>
      'Impossible de joindre votre serveur Plex. Vérifiez l’adresse et que vous êtes en ligne. Si votre serveur est derrière un proxy inverse ou un tunnel, vérifiez qu’il fonctionne.';

  @override
  String get ctrlPlexUnauthorized =>
      'Le serveur n’a pas accepté votre jeton Plex. Vérifiez que le jeton est correct et toujours valide.';

  @override
  String get ctrlPlexNotPlex =>
      'Cette adresse a répondu, mais ce n’est pas un Plex Media Server. Vérifiez l’URL : elle doit pointer vers la racine du serveur (Plex écoute normalement sur le port 32400).';

  @override
  String ctrlPlexServerError(int status) {
    return 'Votre serveur Plex a signalé une erreur (HTTP $status). Réessayez dans un instant.';
  }

  @override
  String get ctrlPlexNotFound =>
      'Cet élément n’est pas disponible sur votre serveur Plex pour le moment. Il a peut-être été déplacé ou supprimé.';

  @override
  String get ctrlPlexUnsupported =>
      'Votre serveur Plex a renvoyé une réponse que Linthra ne peut pas utiliser. Il utilise peut-être une version non prise en charge.';

  @override
  String ctrlPlexUnsupportedStatus(int status) {
    return 'Votre serveur Plex a renvoyé une réponse que Linthra ne peut pas utiliser (HTTP $status). Il utilise peut-être une version non prise en charge.';
  }

  @override
  String ctrlPlexUnexpected(int status) {
    return 'Réponse inattendue de votre serveur Plex (HTTP $status).';
  }

  @override
  String get ctrlPlexTvUnreachable =>
      'Impossible de joindre plex.tv pour vous connecter. Vérifiez que vous êtes en ligne, puis réessayez.';

  @override
  String ctrlPlexTvError(int status) {
    return 'plex.tv a signalé une erreur (HTTP $status). Réessayez dans un instant.';
  }

  @override
  String get ctrlPlexTvUnexpected =>
      'plex.tv a renvoyé une réponse que Linthra ne peut pas utiliser. Réessayez dans un instant.';

  @override
  String ctrlPlexTvUnexpectedStatus(int status) {
    return 'plex.tv a renvoyé une réponse que Linthra ne peut pas utiliser (HTTP $status). Réessayez dans un instant.';
  }

  @override
  String get ctrlPlexSignInExpired =>
      'Votre connexion Plex a expiré avant d’aboutir. Choisissez « Se connecter avec Plex » pour réessayer.';

  @override
  String get ctrlPlexSignInRejected =>
      'plex.tv n’a pas accepté la demande de connexion. Essayez de vous reconnecter.';

  @override
  String get ctrlPlexServerUnreachable =>
      'Impossible de joindre votre serveur Plex à aucune de ses adresses. Vérifiez qu’il est en ligne et joignable depuis cet appareil, puis réessayez.';

  @override
  String get ctrlPlexBrowserUnavailable =>
      'Impossible d’ouvrir la page de connexion Plex dans un navigateur sur cet appareil. Réessayez, ou utilisez la configuration manuelle ci-dessous.';

  @override
  String get ctrlPlexTokenMissing => 'Saisissez votre jeton Plex.';

  @override
  String get ctrlPlexSyncConnectFirst =>
      'Connectez-vous à votre serveur Plex dans les Paramètres avant de synchroniser.';

  @override
  String get ctrlPlexSyncSaveFailed =>
      'Un problème est survenu lors de l’enregistrement de votre bibliothèque Plex. Réessayez.';

  @override
  String get ctrlPlexSyncNoLibraries =>
      'Aucune bibliothèque musicale n’est sélectionnée. Choisissez-en au moins une ci-dessus pour synchroniser sa musique.';

  @override
  String get ctrlPlexSyncNoTracks =>
      'Vos bibliothèques sélectionnées ne contiennent encore aucun titre. Rien à synchroniser.';

  @override
  String ctrlPlexSyncUpToDate(String tracks) {
    return 'Votre bibliothèque Plex est déjà à jour ($tracks).';
  }

  @override
  String ctrlPlexSynced(String tracks) {
    return 'Synchronisé depuis vos bibliothèques Plex : $tracks.';
  }

  @override
  String get ctrlPlexSyncUnreachable =>
      'Impossible de joindre votre serveur Plex. Vérifiez votre connexion et que le serveur est en ligne.';

  @override
  String get ctrlPlexSyncRejected =>
      'Votre session Plex a été refusée par le serveur. Déconnectez-vous puis reconnectez-vous avec un nouveau jeton.';

  @override
  String get ctrlPlexSyncNotPlex =>
      'Ce serveur n’a pas répondu comme un Plex Media Server. Vérifiez l’adresse du serveur dans les Paramètres.';

  @override
  String get ctrlPlexSyncServerError =>
      'Votre serveur Plex a signalé une erreur. Réessayez dans un instant.';

  @override
  String get ctrlPlexSyncSectionMissing =>
      'Une bibliothèque sélectionnée est introuvable sur votre serveur Plex. Actualisez vos bibliothèques musicales dans les Paramètres, puis synchronisez à nouveau.';

  @override
  String get ctrlPlexScanning => 'Analyse de vos bibliothèques Plex…';

  @override
  String get ctrlPlexSaving => 'Enregistrement de vos bibliothèques Plex…';

  @override
  String ctrlAbsRestoreFailed(String remedy) {
    return 'Impossible de restaurer votre connexion Audiobookshelf enregistrée depuis cet appareil. $remedy';
  }

  @override
  String ctrlAbsSaveFailed(String remedy) {
    return 'Impossible d’enregistrer votre connexion Audiobookshelf sur cet appareil. $remedy';
  }

  @override
  String ctrlAbsRenewSaveFailed(String remedy) {
    return 'Impossible d’enregistrer votre connexion Audiobookshelf renouvelée sur cet appareil : vous devrez peut-être vous reconnecter après un redémarrage de Linthra. $remedy';
  }

  @override
  String ctrlAbsRemoveFailed(String remedy) {
    return 'Impossible de supprimer votre connexion Audiobookshelf de cet appareil. $remedy';
  }

  @override
  String get ctrlAbsSignedOut =>
      'Déconnecté. Vos réglages Audiobookshelf ont été effacés.';

  @override
  String get ctrlAbsSignedIn => 'Connecté à Audiobookshelf.';

  @override
  String ctrlAbsSignedInAs(String who) {
    return 'Connecté en tant que $who.';
  }

  @override
  String get ctrlAbsReached =>
      'Serveur Audiobookshelf joint. Connectez-vous pour continuer.';

  @override
  String ctrlAbsReachedVersion(String version) {
    return 'Audiobookshelf $version joint. Connectez-vous pour continuer.';
  }

  @override
  String get ctrlAbsNotReachable =>
      'Impossible de joindre le serveur. Vérifiez l’adresse et que vous êtes en ligne.';

  @override
  String get ctrlAbsUnauthorized =>
      'Le serveur n’a pas accepté votre nom d’utilisateur ou votre mot de passe.';

  @override
  String get ctrlAbsUsernameMissing =>
      'Saisissez votre nom d’utilisateur Audiobookshelf.';

  @override
  String get ctrlAbsSessionExpired =>
      'Votre connexion Audiobookshelf n’est plus valide. Déconnectez-vous dans les Paramètres, puis reconnectez-vous pour continuer à parcourir.';

  @override
  String get ctrlAbsNotAbs =>
      'Cette adresse a répondu, mais ce n’est pas un serveur Audiobookshelf. Vérifiez l’URL.';

  @override
  String ctrlAbsServerError(int status) {
    return 'Le serveur Audiobookshelf a signalé une erreur (HTTP $status). Réessayez dans un instant.';
  }

  @override
  String get ctrlAbsUnsupported =>
      'Votre serveur Audiobookshelf a renvoyé une réponse que Linthra ne peut pas utiliser. Il utilise peut-être une version non prise en charge.';

  @override
  String get commonDetails => 'Détails';

  @override
  String get lyricsPlayFromLine => 'Lire à partir de cette ligne';

  @override
  String get queueSaveAsPlaylist => 'Enregistrer la file comme playlist';

  @override
  String get queueClear => 'Vider';

  @override
  String get queueClose => 'Fermer la file d’attente';

  @override
  String get queuePreviouslyPlayed => 'Déjà joués';

  @override
  String get queueNowPlaying => 'En cours';

  @override
  String get queueUpNext => 'À suivre';

  @override
  String get mediaSongs => 'Titres';

  @override
  String get mediaAlbums => 'Albums';

  @override
  String get mediaArtists => 'Artistes';

  @override
  String get mediaPlaylists => 'Playlists';

  @override
  String get mediaFavorites => 'Favoris';

  @override
  String get mediaOffline => 'Hors ligne';

  @override
  String get mediaQueue => 'File d’attente';

  @override
  String get mediaSyncFirst => 'Synchronisez d’abord votre bibliothèque';

  @override
  String get mediaNoAlbums => 'Aucun album pour l’instant';

  @override
  String get mediaNoArtists => 'Aucun artiste pour l’instant';

  @override
  String get mediaNoPlaylists => 'Aucune playlist pour l’instant';

  @override
  String get mediaNoFavorites => 'Aucun favori pour l’instant';

  @override
  String get mediaNoOffline => 'Aucun titre hors ligne pour l’instant';

  @override
  String mediaTrackCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count titres',
      one: '1 titre',
      zero: '0 titre',
    );
    return '$_temp0';
  }

  @override
  String mediaSongCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count titres',
      one: '1 titre',
      zero: '0 titre',
    );
    return '$_temp0';
  }

  @override
  String mediaAlbumCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count albums',
      one: '1 album',
      zero: '0 album',
    );
    return '$_temp0';
  }

  @override
  String get mediaShuffleAction => 'Aléatoire';

  @override
  String get mediaFavoriteAction => 'Favori';

  @override
  String get mediaPlaybackChannel => 'Lecture Linthra';

  @override
  String get queueRecentlyPlayed => 'Écoutés récemment';

  @override
  String playlistSavedSongs(int count, String playlist) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count titres enregistrés dans « $playlist ».',
      one: '1 titre enregistré dans « $playlist ».',
    );
    return '$_temp0';
  }

  @override
  String get queuePlayedToEnd => 'Écouté jusqu’au bout';

  @override
  String get queueSkipped => 'Passé';

  @override
  String queueHistoryNote(int count) {
    return 'Les $count derniers titres de cette session. Rien n’est enregistré sur l’appareil.';
  }

  @override
  String get queueRemove => 'Retirer de la file';

  @override
  String get queueEmptyUpNext =>
      'Rien à suivre. Utilisez « Lire ensuite » ou « Ajouter à la file » sur n’importe quel titre.';

  @override
  String get queueEmptyMessage =>
      'Choisissez un titre pour lancer une file d’attente.';

  @override
  String unsavedPlaylistSongs(String playlist) {
    return 'Impossible d’enregistrer les titres de « $playlist ». Vérifiez qu’il reste de l’espace sur l’appareil, puis réessayez.';
  }

  @override
  String get unsavedFavorite =>
      'Impossible d’enregistrer ce favori. Vérifiez qu’il reste de l’espace sur l’appareil, puis réessayez.';

  @override
  String get unsavedPlaylistChange =>
      'Impossible d’enregistrer cette modification de playlist. Vérifiez qu’il reste de l’espace sur l’appareil, puis réessayez.';

  @override
  String get unsavedPlayHistory =>
      'Impossible d’enregistrer votre historique d’écoute. Vérifiez qu’il reste de l’espace sur l’appareil, puis réessayez.';

  @override
  String get unsavedLibraryAdded =>
      'Impossible d’enregistrer la date d’ajout de vos titres. Vérifiez qu’il reste de l’espace sur l’appareil, puis réessayez.';

  @override
  String get unsavedTrackMoves =>
      'Impossible d’enregistrer le nouvel emplacement de vos titres déplacés. Vérifiez qu’il reste de l’espace sur l’appareil, puis réessayez.';

  @override
  String unsavedOtherRemovals(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'Impossible d’enregistrer les $count autres suppressions. Vérifiez qu’il reste de l’espace sur l’appareil, puis réessayez.',
      one:
          'Impossible d’enregistrer l’autre suppression. Vérifiez qu’il reste de l’espace sur l’appareil, puis réessayez.',
    );
    return '$_temp0';
  }

  @override
  String get lyricsLoading => 'Chargement des paroles';

  @override
  String get lyricsLoadFailed => 'Impossible de charger les paroles';

  @override
  String get commonCheckConnection => 'Vérifiez votre connexion et réessayez.';

  @override
  String get lyricsNone => 'Pas encore de paroles disponibles.';

  @override
  String get lyricsNoneHint =>
      'Elles apparaîtront ici quand votre serveur les aura.';

  @override
  String failureSource(String source) {
    return 'Source : $source';
  }

  @override
  String get failureWhatYouCanDo => 'Ce que vous pouvez faire';

  @override
  String get commonCopyDiagnostics => 'Copier les diagnostics';

  @override
  String get failureDiagnosticsCopied =>
      'Copié. Collez-le dans un rapport de bug.';

  @override
  String get failureDiagnosticsCopyFailed =>
      'Impossible de copier les diagnostics.';

  @override
  String get failureDiagnosticsHint =>
      'Pour un rapport de bug : versions, ce qui a échoué et l’état de la source. Jamais de mots de passe, de jetons, d’adresses de serveur ni de chemins de fichiers.';

  @override
  String get sleepTimerPauseAfter => 'Mettre en pause après';

  @override
  String get sleepTimerCustom => 'Personnalisé';

  @override
  String get sleepTimerPausingIn => 'Pause dans';

  @override
  String get sleepTimerCancel => 'Annuler le minuteur';

  @override
  String get sleepTimerInvalidMinutes => 'Entrez un nombre entier de minutes.';

  @override
  String get sleepTimerCustomTitle => 'Minuteur personnalisé';

  @override
  String get sleepTimerMinutes => 'Minutes';

  @override
  String get sleepTimerStart => 'Démarrer';

  @override
  String get failureDetailsSemantics => 'Détails sur ce problème';

  @override
  String failurePlayingFrom(String source) {
    return 'Lecture depuis $source.';
  }

  @override
  String get failureTryAnotherSource => 'Essayer une autre source';

  @override
  String get failureSkip => 'Passer';

  @override
  String get failureTryingAgain => 'Nouvelle tentative…';

  @override
  String get failureTryingAnotherSource => 'Essai d’une autre source…';

  @override
  String get failureSkipping => 'Passage au suivant…';

  @override
  String autoSkipCountdown(int seconds) {
    String _temp0 = intl.Intl.pluralLogic(
      seconds,
      locale: localeName,
      other: 'Passage au titre suivant dans $seconds secondes.',
      one: 'Passage au titre suivant dans 1 seconde.',
      zero: 'Passage au titre suivant…',
    );
    return '$_temp0';
  }

  @override
  String autoSkipAnnouncement(String reason) {
    return 'Impossible de lire ce titre. $reason Linthra va passer au titre suivant.';
  }

  @override
  String get autoSkipStay => 'Rester sur ce titre';

  @override
  String get localMusicDeviceAlreadyAdded =>
      'Toute la musique de cet appareil est déjà dans votre bibliothèque. Utilisez Modifier pour choisir des dossiers à la place.';

  @override
  String get localMusicFolderAlreadyAdded =>
      'Ce dossier fait déjà partie de votre bibliothèque.';

  @override
  String get localMusicFolderRemoved =>
      'Dossier retiré. Vos fichiers n’ont pas été supprimés.';

  @override
  String get localMusicDevicePermissionDenied =>
      'L’accès à la musique de l’appareil n’a pas été accordé. Vous pouvez continuer avec un dossier sélectionné.';

  @override
  String get localMusicForgotten =>
      'Musique locale oubliée. Vos fichiers n’ont pas été supprimés.';

  @override
  String get localMusicLibraryUpdateFailed =>
      'Impossible de mettre à jour votre bibliothèque, rien n’a été modifié. Réessayez.';

  @override
  String get localMusicScanDevicePermission =>
      'Impossible d’analyser la musique de l’appareil. Vérifiez l’accès à la musique dans les réglages d’Android, ou choisissez un dossier à la place.';

  @override
  String get localMusicScanDeviceFailed =>
      'Impossible de lire la bibliothèque musicale partagée d’Android. Réessayez, ou choisissez un dossier à la place.';

  @override
  String get localMusicScanAllFoldersFailed =>
      'Impossible de lire vos dossiers de musique. Vérifiez que les disques sont connectés, ou sélectionnez-les de nouveau.';

  @override
  String get localMusicScanFolderFailed =>
      'Impossible d’analyser ce dossier. Essayez de le sélectionner de nouveau.';

  @override
  String get localMusicSourceDevice => 'cet appareil';

  @override
  String get localMusicSourceThisFolder => 'ce dossier';

  @override
  String localMusicSourceFolders(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count dossiers',
      one: '1 dossier',
    );
    return '$_temp0';
  }

  @override
  String localMusicTracksCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count titres',
      one: '1 titre',
    );
    return '$_temp0';
  }

  @override
  String localMusicAdded(String tracks, String source) {
    return 'Ajout de $tracks depuis $source.';
  }

  @override
  String localMusicAddedPartial(String tracks, String source, String note) {
    return 'Ajout de $tracks depuis $source. $note';
  }

  @override
  String localMusicUnavailableNote(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          '$count dossiers n’ont pas pu être lus, leur musique a donc été conservée telle quelle.',
      one:
          '1 dossier n’a pas pu être lu, sa musique a donc été conservée telle quelle.',
    );
    return '$_temp0';
  }

  @override
  String get localMusicNoneInMediaStore =>
      'Aucune musique trouvée dans la médiathèque d’Android.';

  @override
  String localMusicNonePartial(String note) {
    return 'Aucune musique trouvée dans les dossiers que Linthra a pu lire. $note';
  }

  @override
  String get localMusicNoneMaybeBlocked =>
      'Aucune musique trouvée. Linthra n’a peut-être pas accès à ce dossier : essayez de le sélectionner de nouveau.';

  @override
  String get localMusicNoneInFolders =>
      'Aucun audio lisible trouvé dans ces dossiers.';

  @override
  String get localMusicNoneInFolder =>
      'Aucun audio lisible trouvé dans ce dossier.';

  @override
  String get localMusicStillDevicePermission =>
      'Linthra n’est toujours pas autorisé à lire la musique de cet appareil. Réactivez l’accès à la musique dans les réglages d’Android, ou utilisez un dossier à la place.';

  @override
  String get localMusicStillDeviceFailed =>
      'Linthra n’a toujours pas pu lire la musique de cet appareil. Réessayez, ou utilisez un dossier à la place.';

  @override
  String get localMusicStillMissing =>
      'Ce dossier est toujours introuvable. Reconnectez le disque, ou sélectionnez de nouveau le dossier si la musique a été déplacée.';

  @override
  String get localMusicStillPermission =>
      'Linthra n’est toujours pas autorisé à lire ce dossier. Vérifiez ses autorisations, ou sélectionnez de nouveau le dossier.';

  @override
  String get localMusicStillUnavailable =>
      'Ce stockage ne répond toujours pas. Reconnectez-le et réessayez.';

  @override
  String get localMusicStillUnknown =>
      'Linthra n’a toujours pas pu lire ce dossier. Essayez de le sélectionner de nouveau.';

  @override
  String get localMusicStillEmpty =>
      'Ce dossier est toujours vide. Montez le disque ou le partage sur lequel il se trouve, ou indiquez à Linthra qu’il est vide volontairement.';

  @override
  String get localMusicReplaceMissing =>
      'Linthra ne trouve pas ce dossier, votre bibliothèque est donc restée telle quelle. Reconnectez le disque, ou choisissez un autre dossier.';

  @override
  String get localMusicReplacePermission =>
      'Linthra n’est pas autorisé à lire ce dossier, votre bibliothèque est donc restée telle quelle. Vérifiez ses autorisations, ou choisissez un autre dossier.';

  @override
  String get localMusicReplaceUnavailable =>
      'Le stockage de ce dossier ne répond pas, votre bibliothèque est donc restée telle quelle. Reconnectez-le, ou choisissez un autre dossier.';

  @override
  String get localMusicReplaceUnknown =>
      'Linthra n’a pas pu lire ce dossier, votre bibliothèque est donc restée telle quelle. Réessayez, ou choisissez un autre dossier.';

  @override
  String get localMusicReplaceEmpty =>
      'Ce dossier est vide, votre bibliothèque est donc restée telle quelle. Montez le disque ou le partage sur lequel il se trouve, ou choisissez un autre dossier.';

  @override
  String get commonLoading => 'Chargement';

  @override
  String get libraryLoadingLibrary => 'Chargement de votre bibliothèque';

  @override
  String get nowPlayingIndicator => 'En cours de lecture';

  @override
  String get nowPlayingIndicatorPaused => 'En cours de lecture, en pause';

  @override
  String get reorderMoveUp => 'Monter';

  @override
  String get reorderMoveDown => 'Descendre';

  @override
  String get reorderHandleLabel => 'Réorganiser';

  @override
  String reorderHandleTooltip(String modifier) {
    return 'Réorganiser (glisser, ou $modifier + ↑ / ↓)';
  }

  @override
  String get audioQualityLossless => 'Sans perte';

  @override
  String get audioQualityLosslessSpoken => 'sans perte';

  @override
  String audioQualityKilohertzSpoken(String value) {
    return '$value kilohertz';
  }

  @override
  String audioQualityBitrateSpoken(int value) {
    return '$value kilobits par seconde';
  }

  @override
  String audioQualitySpoken(String parts) {
    return 'Qualité audio : $parts';
  }

  @override
  String get supportActionSponsorsTitle => 'GitHub Sponsors';

  @override
  String get supportActionSponsorsHint =>
      'Parrainez Linthra sur GitHub, une fois ou chaque mois.';

  @override
  String get supportActionModelTitle => 'Financement et modèle de soutien';

  @override
  String get supportActionModelHint =>
      'Comment le soutien est utilisé et ce qui est prévu.';

  @override
  String get supportActionSourceTitle => 'Voir le code source';

  @override
  String get supportActionSourceHint =>
      'Linthra est open source : lisez le code, compilez-le et contribuez.';

  @override
  String get supportActionPlayTitle => 'Devenir supporter';

  @override
  String get supportActionPlayHint =>
      'Les achats de soutien ponctuels arrivent dans l’édition Play Store.';

  @override
  String get sponsorNotConfigured =>
      'La vérification du parrainage GitHub n’est pas configurée dans cette version.';

  @override
  String get sponsorRemoveFailed =>
      'Impossible de retirer l’autorisation GitHub de cet appareil. Réessayez.';

  @override
  String get sponsorNoActive =>
      'Ce compte GitHub n’a pas de parrainage mensuel actif.';

  @override
  String get sponsorAuthChanged =>
      'L’autorisation GitHub a changé pendant la vérification. Réessayez.';

  @override
  String get sponsorVerifyFailed =>
      'La vérification du parrainage GitHub a échoué. Réessayez.';

  @override
  String get sponsorSignInCancelled => 'La connexion à GitHub a été annulée.';

  @override
  String get sponsorAuthorizationCancelled =>
      'L’autorisation GitHub a été annulée.';

  @override
  String get sponsorCodeExpired =>
      'Le code de connexion GitHub a expiré. Recommencez.';

  @override
  String get playbackMsgCantPlay => 'Impossible de lire ce titre.';

  @override
  String get playbackMsgCantStream => 'Impossible de diffuser ce titre.';

  @override
  String get playbackMsgCantPlayAnySource =>
      'Impossible de lire ce titre depuis une source disponible.';

  @override
  String get playbackMsgNotPlayableNow =>
      'Ce titre ne peut pas être lu pour le moment.';

  @override
  String get playbackMsgFormatUnsupported =>
      'Le format de ce titre n’est pas pris en charge sur cet appareil.';

  @override
  String get playbackMsgOffline =>
      'Vous semblez hors ligne. Connectez-vous à un réseau pour diffuser ce titre, ou lisez une copie téléchargée.';

  @override
  String get playbackMsgServerNotResponding =>
      'Votre serveur de musique ne répond pas pour le moment.';

  @override
  String get playbackMsgServerMaybeOffline =>
      'Impossible de joindre votre serveur de musique. Il est peut-être hors ligne.';

  @override
  String get playbackMsgCouldntReachServer =>
      'Impossible de joindre votre serveur de musique.';

  @override
  String get playbackMsgServerCheckConnection =>
      'Impossible de joindre votre serveur de musique. Vérifiez votre connexion et réessayez.';

  @override
  String get playbackMsgSecureConnection =>
      'Impossible d’établir une connexion sécurisée avec votre serveur de musique.';

  @override
  String get playbackMsgConnectionDropped =>
      'La connexion a été coupée pendant la diffusion. Vérifiez votre connexion et réessayez.';

  @override
  String get playbackMsgInterrupted =>
      'La lecture a été interrompue. Nouvelle tentative…';

  @override
  String get playbackMsgSessionExpired =>
      'Votre session a expiré. Reconnectez-vous pour continuer la diffusion.';

  @override
  String get playbackMsgLocalNetworkOff =>
      'L’accès au réseau local est désactivé pour Linthra, qui ne peut donc pas joindre un serveur de votre réseau. Activez-le dans les réglages d’Android : Applications > Linthra > Autorisations > Appareils à proximité.';

  @override
  String get playbackMsgLocalNetworkNeeded =>
      'Linthra a besoin de l’accès au réseau local pour joindre un serveur de votre réseau. Autorisez-le quand Android le demande, ou dans Réglages > Connexions > Accès au réseau local.';

  @override
  String get playbackMsgFileMissing =>
      'Ce fichier n’est plus là où Linthra l’a vu pour la dernière fois. Il a peut-être été déplacé ou supprimé, ou le disque sur lequel il se trouve n’est pas connecté. Réanalysez vos dossiers de musique pour mettre la bibliothèque à jour.';

  @override
  String get playbackMsgFileUnreadable =>
      'Ce fichier est toujours là, mais Linthra n’a pas pu le lire. Il est peut-être endommagé, ou le disque ou ses autorisations posent problème.';

  @override
  String get playbackMsgDocumentUnreadable =>
      'Linthra n’a pas pu lire ce fichier. Il a peut-être été déplacé ou supprimé, le disque sur lequel il se trouve n’est peut-être pas connecté, ou le fichier est endommagé. S’il a été déplacé, réanalysez vos dossiers de musique.';

  @override
  String get playbackMsgPlatformUnsupported =>
      'La lecture audio n’est pas encore disponible sur cette plateforme.';

  @override
  String get playbackMsgSubsonicSignIn =>
      'Connectez-vous à votre serveur Subsonic/Navidrome avant de diffuser ce titre.';

  @override
  String get playbackMsgSubsonicSessionRejected =>
      'Votre session Subsonic a été refusée. Reconnectez-vous.';

  @override
  String get playbackMsgSubsonicWebPage =>
      'Votre serveur a renvoyé une page web au lieu de l’audio. Vérifiez votre proxy inverse et l’accès Cloudflare.';

  @override
  String get playbackMsgSubsonicUnavailable =>
      'Ce titre n’est pas disponible sur votre serveur pour le moment.';

  @override
  String get playbackMsgSubsonicUnsupported =>
      'Votre serveur de musique a renvoyé une réponse que Linthra ne peut pas utiliser. Il utilise peut-être une version non prise en charge.';

  @override
  String get playbackMsgJellyfinSignIn =>
      'Connectez-vous à Jellyfin avant de diffuser ce titre.';

  @override
  String get playbackMsgJellyfinSessionExpired =>
      'Votre session Jellyfin a expiré. Reconnectez-vous.';

  @override
  String get playbackMsgJellyfinWebPage =>
      'Votre serveur a renvoyé une page web au lieu de l’audio. Vérifiez l’accès Cloudflare/Jellyfin.';

  @override
  String get playbackMsgJellyfinNoStream =>
      'Jellyfin n’a pas renvoyé de flux audio.';

  @override
  String get playbackMsgJellyfinUnsupported =>
      'Votre serveur Jellyfin a renvoyé une réponse que Linthra ne peut pas utiliser. Il utilise peut-être une version non prise en charge.';

  @override
  String get playbackMsgJellyfinUnavailable =>
      'Ce titre n’est pas disponible en diffusion sur votre serveur pour le moment.';

  @override
  String get playbackMsgJellyfinUnreachable =>
      'Impossible de joindre votre serveur Jellyfin.';

  @override
  String get playbackMsgPlexSignIn =>
      'Connectez-vous à votre serveur Plex dans les réglages avant de diffuser ce titre.';

  @override
  String get playbackMsgPlexNoFile =>
      'Ce titre n’a aucun fichier lisible sur votre serveur Plex.';

  @override
  String get playbackMsgPlexSessionRejected =>
      'Votre session Plex a été refusée par le serveur. Reconnectez-vous dans les réglages avec un nouveau jeton.';

  @override
  String get playbackMsgPlexWebPage =>
      'Votre serveur a renvoyé une page web au lieu de l’audio. Vérifiez votre proxy inverse et l’adresse du serveur.';

  @override
  String get playbackMsgPlexUnavailable =>
      'Ce titre n’est pas disponible sur votre serveur Plex pour le moment.';

  @override
  String get playbackMsgPlexUnsupported =>
      'Votre serveur Plex a renvoyé une réponse que Linthra ne peut pas utiliser. Il utilise peut-être une version non prise en charge.';

  @override
  String get playbackMsgPlexUnreachable =>
      'Impossible de joindre votre serveur Plex.';

  @override
  String get settingsLyricsTitle => 'Paroles';

  @override
  String get settingsOnlineLyrics =>
      'Chercher les paroles synchronisées en ligne';

  @override
  String get settingsOnlineLyricsHint =>
      'Quand une chanson n’a pas de paroles, Linthra les demande à LRCLIB (lrclib.net). Il envoie le titre, l’artiste, l’album et la durée de la chanson, ainsi que votre adresse IP comme toute requête web. Rien d’autre n’est envoyé. LRCLIB est un service communautaire gratuit qui n’est pas géré par Linthra et qui ne publie aucune politique de confidentialité.';

  @override
  String get settingsOnlineLyricsClear => 'Effacer les paroles enregistrées';

  @override
  String get settingsOnlineLyricsClearHint =>
      'Oublie les paroles trouvées sur LRCLIB, y compris celles que vous avez signalées comme fausses.';

  @override
  String get settingsOnlineLyricsCleared => 'Paroles enregistrées effacées';

  @override
  String get settingsOnlineLyricsClearFailed =>
      'Impossible d’effacer les paroles enregistrées';

  @override
  String get settingsOnlineLyricsCredit => 'À propos de LRCLIB';

  @override
  String get settingsOnlineLyricsCreditHint =>
      'Les paroles sont partagées par la communauté LRCLIB. Les paroles fausses ou manquantes peuvent être corrigées sur lrclib.net.';

  @override
  String get lyricsFromLrclib => 'Paroles de LRCLIB';

  @override
  String get lyricsWrongMatch => 'Mauvaises paroles ?';

  @override
  String get lyricsWrongMatchHidden =>
      'Masquées. Linthra ne les cherchera plus pour cette chanson.';
}
