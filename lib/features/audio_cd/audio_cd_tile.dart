import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/routes.dart';
import '../../core/models/optical_media.dart';
import '../../l10n/l10n_context.dart';
import 'audio_cd_providers.dart';

/// The way into the audio CD in the drive, above the library. Nothing at all
/// while there is none.
class AudioCdTile extends ConsumerWidget {
  const AudioCdTile({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final List<OpticalDrive> drives = ref.watch(audioCdDrivesProvider);
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        for (final OpticalDrive drive in drives)
          ListTile(
            leading: const Icon(Icons.album_outlined),
            title: Text(context.l10n.audioCdTitle),
            subtitle: Text(
              drives.length == 1
                  ? context.l10n.audioCdInDrive
                  // Two alike, told apart by what the system calls them.
                  : context.l10n.audioCdInNamedDrive(drive.id.split('/').last),
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => context.push(AppRoutes.audioCdPath(drive.id)),
          ),
      ],
    );
  }
}
