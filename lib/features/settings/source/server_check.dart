import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/dimens.dart';
import '../../../core/lifecycle/app_visibility.dart';
import '../../../core/models/audiobookshelf_session.dart';
import '../../../core/models/plex_session.dart';
import '../../../core/models/subsonic_session.dart';
import '../../../core/models/webdav_session.dart';
import '../../../core/sources/plex/plex_exception.dart';
import '../../../core/sources/source_availability.dart';
import '../../../core/sources/subsonic/subsonic_exception.dart';
import '../../../core/sources/webdav/webdav_exception.dart';
import '../../../l10n/l10n_context.dart';
import '../../../shared/widgets/neutral_button_style.dart';
import '../audiobookshelf/audiobookshelf_settings_controller.dart';
import '../audiobookshelf/audiobookshelf_settings_providers.dart';
import '../jellyfin/jellyfin_availability_controller.dart';
import '../plex/plex_settings_controller.dart';
import '../plex/plex_settings_providers.dart';
import '../plex/plex_sync_controller.dart';
import '../subsonic/subsonic_settings_controller.dart';
import '../subsonic/subsonic_settings_providers.dart';
import '../subsonic/subsonic_sync_controller.dart';
import '../webdav/webdav_settings_controller.dart';
import '../webdav/webdav_settings_providers.dart';
import '../webdav/webdav_sync_controller.dart';
import 'resume_library_syncs.dart';

/// The servers whose connection card says whether they answer.
enum CheckedServer { jellyfin, subsonic, plex, audiobookshelf, webdav }

/// Whether a connected server answers right now, for its card in Settings.
///
/// A saved session only says that someone signed in once. This asks the
/// server while its card is on screen: when it shows, after a sync, when the
/// app is back in view, and on the same poll as Jellyfin's own check, so a
/// server that comes back is seen without touching anything. Nothing runs
/// once the card is gone.
///
/// Jellyfin already has a check of its own, which the library follows too
/// ([jellyfinAvailabilityProvider]): its card shows that one.
class ServerCheckController
    extends AutoDisposeFamilyNotifier<SourceAvailability, CheckedServer> {
  /// Which question to the server is the latest. Only its answer counts, and
  /// none does once the connection changed or the card is gone.
  int _asked = 0;

  @override
  SourceAvailability build(CheckedServer arg) {
    ref.onDispose(() => _asked++);
    if (arg == CheckedServer.jellyfin) {
      ref.listen(
        jellyfinAvailabilityProvider.select((s) => s.status),
        _resumeWhenBack,
      );
      return ref.watch(jellyfinAvailabilityProvider).status;
    }
    if (_watchAddress() == null) return SourceAvailability.notConfigured;
    _askAgainAfterSyncs();
    _askWhileVisible();
    scheduleMicrotask(_askUnlessGone(_asked));
    return SourceAvailability.checking;
  }

  /// Asks the server now. What the card shows stays until the answer is in.
  /// Never throws.
  Future<void> check() async {
    if (arg == CheckedServer.jellyfin) {
      return ref.read(jellyfinAvailabilityProvider.notifier).refresh();
    }
    final int asked = ++_asked;
    final SourceAvailability answer = await _ask();
    if (asked != _asked) return;
    final SourceAvailability before = state;
    state = answer;
    _resumeWhenBack(before, answer);
  }

  /// A server that was off may have cut a library sync short.
  void _resumeWhenBack(SourceAvailability? before, SourceAvailability now) {
    if (before != SourceAvailability.unreachable ||
        now != SourceAvailability.available) {
      return;
    }
    ref.read(resumeLibrarySyncsProvider)();
  }

  /// The connected server's address, null when signed out. Watched, so that
  /// another server starts over.
  String? _watchAddress() => switch (arg) {
        CheckedServer.jellyfin => null,
        CheckedServer.subsonic => ref.watch(
            subsonicSettingsControllerProvider
                .select((s) => s.isConnected ? s.baseUrl : null),
          ),
        CheckedServer.plex => ref.watch(
            plexSettingsControllerProvider
                .select((s) => s.isConnected ? s.baseUrl : null),
          ),
        CheckedServer.audiobookshelf => ref.watch(
            audiobookshelfSettingsControllerProvider
                .select((s) => s.isConnected ? s.baseUrl : null),
          ),
        CheckedServer.webdav => ref.watch(
            webDavSettingsControllerProvider.select((s) => s.address),
          ),
      };

  void Function() _askUnlessGone(int asked) => () {
        if (asked == _asked) unawaited(check());
      };

  void _askAgainAfterSyncs() {
    void onSyncing(bool? was, bool isSyncing) {
      if (was == true && !isSyncing) unawaited(check());
    }

    if (arg == CheckedServer.subsonic) {
      ref.listen(
        subsonicSyncControllerProvider.select((s) => s.isSyncing),
        onSyncing,
      );
    } else if (arg == CheckedServer.plex) {
      ref.listen(
        plexSyncControllerProvider.select((s) => s.isSyncing),
        onSyncing,
      );
    } else if (arg == CheckedServer.webdav) {
      ref.listen(
        webDavSyncControllerProvider.select((s) => s.isSyncing),
        onSyncing,
      );
    }
  }

  void _askWhileVisible() {
    final Duration? interval =
        ref.read(jellyfinAvailabilityPollIntervalProvider);
    Timer? poll;
    // Cancelled off screen rather than skipped: playback keeps the app
    // running there, and a timer would keep waking it (docs/features/battery.md).
    void follow(bool visible) {
      poll?.cancel();
      poll = visible && interval != null
          ? Timer.periodic(interval, (_) => unawaited(check()))
          : null;
    }

    follow(ref.read(appVisibilityProvider));
    ref.listen<bool>(appVisibilityProvider, (bool? was, bool visible) {
      follow(visible);
      if (visible) unawaited(check());
    });
    ref.onDispose(() => poll?.cancel());
  }

  Future<SourceAvailability> _ask() async {
    try {
      switch (arg) {
        case CheckedServer.jellyfin:
          break;
        case CheckedServer.subsonic:
          final SubsonicSession? session =
              ref.read(subsonicSettingsControllerProvider.notifier).session;
          if (session == null) return SourceAvailability.notConfigured;
          await ref.read(subsonicClientProvider).verifySession(session);
        case CheckedServer.plex:
          final PlexSession? session =
              ref.read(plexSettingsControllerProvider.notifier).session;
          if (session == null) return SourceAvailability.notConfigured;
          await ref
              .read(plexClientProvider)
              .fetchIdentity(baseUrl: session.baseUrl, token: session.token);
        case CheckedServer.audiobookshelf:
          final AudiobookshelfSession? session = ref
              .read(audiobookshelfSettingsControllerProvider.notifier)
              .session;
          if (session == null) return SourceAvailability.notConfigured;
          await ref
              .read(audiobookshelfClientProvider)
              .fetchServerStatus(session.baseUrl);
        case CheckedServer.webdav:
          final WebDavSession? session =
              ref.read(webDavSettingsControllerProvider.notifier).session;
          if (session == null) return SourceAvailability.notConfigured;
          await ref
              .read(webDavClientFactoryProvider)(session)
              .checkFolder(session.musicFolder);
      }
      return SourceAvailability.available;
    } on SubsonicException catch (error) {
      return _failed(refused: error.kind == SubsonicErrorKind.unauthorized);
    } on PlexException catch (error) {
      return _failed(refused: error.kind == PlexErrorKind.unauthorized);
    } on WebDavException catch (error) {
      return _failed(refused: error.needsSignIn);
    } catch (_) {
      return SourceAvailability.unreachable;
    }
  }

  static SourceAvailability _failed({required bool refused}) => refused
      ? SourceAvailability.authenticationError
      : SourceAvailability.unreachable;
}

final serverCheckProvider = NotifierProvider.autoDispose
    .family<ServerCheckController, SourceAvailability, CheckedServer>(
  ServerCheckController.new,
);

/// The words for a server that isn't answering as it should, or null when
/// nothing is wrong (or nothing is known yet).
({String status, String hint})? serverProblem(
  BuildContext context,
  SourceAvailability availability,
) =>
    switch (availability) {
      SourceAvailability.unreachable => (
          status: context.l10n.providerServerUnreachable,
          hint: context.l10n.providerServerUnreachableHint,
        ),
      SourceAvailability.authenticationError => (
          status: context.l10n.providerServerRefused,
          hint: context.l10n.providerServerRefusedHint,
        ),
      SourceAvailability.available ||
      SourceAvailability.checking ||
      SourceAvailability.notConfigured =>
        null,
    };

/// A check mark in the accent colour when the server answers, an error mark
/// when it doesn't, and a muted one while that isn't known.
class ServerCheckIcon extends StatelessWidget {
  const ServerCheckIcon({required this.availability, this.size, super.key});

  final SourceAvailability availability;
  final double? size;

  @override
  Widget build(BuildContext context) {
    final ColorScheme colors = Theme.of(context).colorScheme;
    final (IconData icon, Color color, String label) = switch (availability) {
      SourceAvailability.available => (
          Icons.check_circle,
          colors.primary,
          context.l10n.providerServerReachable,
        ),
      SourceAvailability.unreachable => (
          Icons.error_outline,
          colors.error,
          context.l10n.providerServerUnreachable,
        ),
      SourceAvailability.authenticationError => (
          Icons.error_outline,
          colors.error,
          context.l10n.providerServerRefused,
        ),
      SourceAvailability.checking || SourceAvailability.notConfigured => (
          Icons.pending_outlined,
          colors.onSurfaceVariant,
          context.l10n.providerServerChecking,
        ),
    };
    return Tooltip(
      message: label,
      child: Icon(icon, size: size, color: color),
    );
  }
}

/// What is wrong with [server], with a way to ask it again. Nothing when
/// nothing is.
class ServerCheckNotice extends ConsumerWidget {
  const ServerCheckNotice({required this.server, super.key});

  final CheckedServer server;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ({String status, String hint})? problem =
        serverProblem(context, ref.watch(serverCheckProvider(server)));
    if (problem == null) return const SizedBox.shrink();
    final ThemeData theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Text(
            '${problem.status}. ${problem.hint}',
            style: theme.textTheme.bodySmall
                ?.copyWith(color: theme.colorScheme.error),
          ),
          const SizedBox(height: AppSpacing.sm),
          CheckAgainButton(server: server),
        ],
      ),
    );
  }
}

/// Asks [server] again, and spins only until it has answered.
class CheckAgainButton extends ConsumerStatefulWidget {
  const CheckAgainButton({required this.server, super.key});

  final CheckedServer server;

  @override
  ConsumerState<CheckAgainButton> createState() => _CheckAgainButtonState();
}

class _CheckAgainButtonState extends ConsumerState<CheckAgainButton> {
  bool _asking = false;

  Future<void> _ask() async {
    setState(() => _asking = true);
    await ref.read(serverCheckProvider(widget.server).notifier).check();
    if (mounted) setState(() => _asking = false);
  }

  @override
  Widget build(BuildContext context) {
    return FilledButton.tonalIcon(
      style: neutralButtonStyle(context),
      onPressed: _asking ? null : _ask,
      icon: _asking
          ? const SizedBox.square(
              dimension: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : const Icon(Icons.refresh),
      label: Text(
        _asking
            ? context.l10n.providerServerChecking
            : context.l10n.providerServerCheckAgain,
      ),
    );
  }
}
