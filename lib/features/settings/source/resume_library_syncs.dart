import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../jellyfin/jellyfin_sync_controller.dart';
import '../plex/plex_sync_controller.dart';
import '../subsonic/subsonic_sync_controller.dart';
import '../webdav/webdav_sync_controller.dart';

/// Picks up the library syncs that were cut off (Android froze or killed the
/// app partway, a server dropped out), on launch and on every return to the
/// app. Nothing happens for a server without one on record.
final resumeLibrarySyncsProvider = Provider<void Function()>(
  (ref) => () {
    unawaited(
      ref.read(subsonicSyncControllerProvider.notifier).resumeIncompleteSync(),
    );
    unawaited(
      ref.read(jellyfinSyncControllerProvider.notifier).resumeIncompleteSync(),
    );
    unawaited(
      ref.read(plexSyncControllerProvider.notifier).resumeIncompleteSync(),
    );
    unawaited(
      ref.read(webDavSyncControllerProvider.notifier).resumeIncompleteSync(),
    );
  },
);
