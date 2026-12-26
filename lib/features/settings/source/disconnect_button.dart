import 'package:flutter/material.dart';

import '../../../l10n/l10n_context.dart';

/// Drops a connection that isn't signed in yet: one still being tested or
/// signed in to, or one that failed. Stays enabled while the attempt runs, so
/// a server that never answers can be let go of and tried again.
class DisconnectButton extends StatelessWidget {
  const DisconnectButton({super.key, required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return OutlinedButton.icon(
      onPressed: onPressed,
      icon: const Icon(Icons.link_off_outlined),
      label: Text(context.l10n.providerDisconnect),
    );
  }
}
