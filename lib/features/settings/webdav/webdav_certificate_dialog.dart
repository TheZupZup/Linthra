import 'package:flutter/material.dart';

import '../../../app/dimens.dart';
import '../../../core/native/api/webdav.dart';
import '../../../l10n/l10n_context.dart';

/// Shows a certificate nobody vouches for, and asks whether to trust it.
/// Resolves to `true` only when the user says so.
///
/// Like a destructive confirmation, it opens on Cancel: a stray Enter must
/// not be what trusts a stranger.
Future<bool> showWebDavCertificateDialog(
  BuildContext context,
  WebdavCertificate certificate,
) async =>
    await showDialog<bool>(
      context: context,
      builder: (_) => _WebDavCertificateDialog(certificate),
    ) ??
    false;

class _WebDavCertificateDialog extends StatelessWidget {
  const _WebDavCertificateDialog(this.certificate);

  final WebdavCertificate certificate;

  /// `ab12…` as `AB:12:…`, the way a NAS and a browser show it.
  static String _readable(String sha256) => <String>[
        for (int i = 0; i + 2 <= sha256.length; i += 2)
          sha256.substring(i, i + 2).toUpperCase(),
      ].join(':');

  static String _date(BuildContext context, int seconds) =>
      MaterialLocalizations.of(context).formatShortDate(
        DateTime.fromMillisecondsSinceEpoch(seconds * 1000),
      );

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final TextStyle? small = theme.textTheme.bodySmall;
    final String? subject = certificate.subject;
    final String? issuer = certificate.issuer;
    final int? from = certificate.notBefore;
    final int? until = certificate.notAfter;
    return AlertDialog(
      title: Text(context.l10n.providerWebDavCertificateTitle),
      // The title scrolls too: in a long language on a small phone there is
      // no room for both it and the buttons.
      scrollable: true,
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Text(context.l10n.providerWebDavCertificateMessage),
          const SizedBox(height: AppSpacing.md),
          Text(
            context.l10n.providerWebDavCertificateFingerprint,
            style: theme.textTheme.labelMedium,
          ),
          SelectableText(
            _readable(certificate.sha256),
            style: small?.copyWith(fontFamily: 'monospace'),
          ),
          const SizedBox(height: AppSpacing.sm),
          if (subject != null)
            Text(
              context.l10n.providerWebDavCertificateSubject(subject),
              style: small,
            ),
          if (issuer != null)
            Text(
              context.l10n.providerWebDavCertificateIssuer(issuer),
              style: small,
            ),
          if (from != null && until != null)
            Text(
              context.l10n.providerWebDavCertificateDates(
                _date(context, from),
                _date(context, until),
              ),
              style: small,
            ),
        ],
      ),
      actions: <Widget>[
        TextButton(
          autofocus: true,
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(context.l10n.commonCancel),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(true),
          child: Text(context.l10n.providerWebDavCertificateConfirm),
        ),
      ],
    );
  }
}
