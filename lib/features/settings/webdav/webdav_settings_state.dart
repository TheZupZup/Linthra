/// What the WebDAV card shows. It holds no password.
class WebDavSettingsState {
  const WebDavSettingsState({
    this.address,
    this.username = '',
    this.musicFolder = '',
    this.trustsOwnCertificate = false,
    this.isBusy = false,
    this.errorMessage,
    this.errorKind,
    this.statusMessage,
  });

  /// The connected server's address, null when there is none.
  final String? address;

  /// Empty when the server lets anyone in.
  final String username;

  /// The folder music is taken from, as a person reads it. Empty for
  /// everything at [address].
  final String musicFolder;

  /// Whether the server's certificate is one the user chose to trust.
  final bool trustsOwnCertificate;

  /// Whether an attempt to connect is waiting on the server or the keyring.
  final bool isBusy;

  final String? errorMessage;

  /// What [errorMessage] is about, for the diagnostics report (see
  /// `webDavErrorKind`).
  final String? errorKind;

  final String? statusMessage;

  bool get isConnected => address != null;

  /// The diagnostics report's "WebDAV" line, null when there is nothing to
  /// say.
  String? get diagnosticsLabel {
    if (isBusy) return 'connecting';
    if (isConnected) {
      return trustsOwnCertificate
          ? 'connected (certificate trusted by hand)'
          : 'connected';
    }
    return errorKind == null ? null : 'failed: $errorKind';
  }

  /// Whether there is an attempt to let go of.
  bool get canDisconnect => isConnected || isBusy || errorMessage != null;
}

/// How an attempt to connect ended.
enum WebDavConnectResult {
  connected,

  /// It failed, or was let go of. The card says why.
  failed,

  /// The server wants the password over plain `http`: ask the user, then try
  /// again with their yes.
  needsCleartextConsent,

  /// Nobody vouches for the server's certificate: show it to the user, then
  /// try again with the one they trust.
  needsCertificateTrust,
}
