/// A connected WebDAV server: where it is, how to sign in, and which of its
/// folders holds the music.
///
/// Security: WebDAV has no token to trade the password for, so the password
/// itself is kept and sent with every request, in a header. That is why
/// sign-in asks for an app password. It is saved only through the
/// `WebDavSessionStore` (encrypted on the device), and never goes into an
/// address, a log or the catalog. [toString] leaves it out.
class WebDavSession {
  const WebDavSession({
    required this.address,
    this.username = '',
    this.password = '',
    this.allowCleartext = false,
    this.pinnedCertificate,
    this.musicFolder = '',
    this.musicFolderLabel = '',
  });

  /// Scheme, host, port and path, without a trailing slash.
  final String address;

  /// Empty for a server that lets anyone in.
  final String username;

  /// Never log this.
  final String password;

  /// Whether the user accepted that the password crosses the network
  /// unencrypted, for an `http://` address.
  final bool allowCleartext;

  /// The SHA-256 of the self-signed certificate the user chose to trust, in
  /// lowercase hex. The server is refused if it shows any other.
  final String? pinnedCertificate;

  /// The folder with the music, below [address] and percent-encoded, as the
  /// Rust core gives it. Empty for everything there.
  final String musicFolder;

  /// [musicFolder] as a person reads it.
  final String musicFolderLabel;

  WebDavSession withMusicFolder(String folder, {required String label}) =>
      WebDavSession(
        address: address,
        username: username,
        password: password,
        allowCleartext: allowCleartext,
        pinnedCertificate: pinnedCertificate,
        musicFolder: folder,
        musicFolderLabel: label,
      );

  /// For the encrypted store, and nothing else: the password is in it.
  Map<String, dynamic> toJson() => <String, dynamic>{
        'address': address,
        'username': username,
        'password': password,
        'allowCleartext': allowCleartext,
        if (pinnedCertificate != null) 'pinnedCertificate': pinnedCertificate,
        'musicFolder': musicFolder,
        'musicFolderLabel': musicFolderLabel,
      };

  /// The session [toJson] wrote, or null when the record isn't one.
  static WebDavSession? fromJson(Map<String, dynamic> json) {
    if (json
        case {
          'address': final String address,
          'username': final String username,
          'password': final String password,
          'allowCleartext': final bool allowCleartext,
          'musicFolder': final String musicFolder,
          'musicFolderLabel': final String musicFolderLabel,
        } when address.isNotEmpty) {
      final Object? pin = json['pinnedCertificate'];
      // A pin that can't be read must not become "trust as usual".
      if (pin is! String?) return null;
      return WebDavSession(
        address: address,
        username: username,
        password: password,
        allowCleartext: allowCleartext,
        pinnedCertificate: pin,
        musicFolder: musicFolder,
        musicFolderLabel: musicFolderLabel,
      );
    }
    return null;
  }

  @override
  String toString() => 'WebDavSession(password: <redacted>, '
      'cleartext: $allowCleartext, pinned: ${pinnedCertificate != null})';
}
