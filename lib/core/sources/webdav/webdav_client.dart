import '../../models/webdav_session.dart';
import '../../native/api/webdav.dart';
import '../../native/linthra_bridge.dart';
import 'webdav_exception.dart';

/// One WebDAV server, asked about its folders and songs. It is only ever read.
///
/// Every call throws a [WebDavException] when the server can't answer it.
abstract interface class WebDavClient {
  /// What is in [folder], a path another listing gave, or empty for the
  /// server's address itself. The folders below [musicFolder] name the artist
  /// and album of the songs.
  Future<WebdavAnswer> openFolder(String folder, {String musicFolder = ''});

  /// Checks that [folder] is still there and this account may see it.
  Future<void> checkFolder(String folder);

  /// Looks for songs in [folder] and all that is below it. What was found
  /// stays in [indexFile], so a scan that was cut off goes on where it
  /// stopped. [accountKey] stands for the server and the account.
  Future<WebDavScan> scan({
    required String folder,
    required String accountKey,
    required String indexFile,
  });

  /// Opens the song at [path], and gives an address on this device where the
  /// player finds it until [close]. It has no password in it, and nothing of
  /// the server.
  /// The songs opened [toKeep] are the ones being downloaded. They have
  /// addresses of their own, so many of them never end the one that plays.
  /// [duration] is how long the song plays: with it, a connection slower than
  /// that is made the best of.
  Future<Uri> openSong(
    String path, {
    bool toKeep = false,
    Duration? duration,
  });

  /// Tells whether the player waits for sound.
  void playback({required bool waitsForSound});

  /// Where on this device the cover at [path] is loaded from until [close],
  /// an image or a song with one in it. Null when it can't be. Asks the server
  /// nothing: that happens when the cover is loaded.
  Uri? coverUrl(String path);

  /// What the file next to the song at [path], called like it but for its
  /// [extension], says. Null when there is none.
  Future<String?> readLyrics(String path, {required String extension});

  /// Which songs of [library], uris of this server, the playlist at [path]
  /// lists. [musicFolder] is where the music starts.
  Future<WebdavPlaylist> readPlaylist(
    String path, {
    required String musicFolder,
    required List<String> library,
  });

  /// Ends the songs that play, and opens no more: the server was left.
  void close();
}

/// A scan of a WebDAV server, which gives its songs a batch at a time.
abstract interface class WebDavScan {
  /// Reads on until there is enough to show for it. Asked again only once the
  /// last batch was saved, until one is `finished` or `stopped`.
  ///
  /// Throws a [WebDavException] when the server stops answering, and a
  /// [WebDavIndexException] when this device can't keep what was found.
  Future<WebdavBatch> next();

  /// Ends it. What it found so far stays for the next one.
  void stop();

  /// Tells it what the player does, so it makes room for a song that streams.
  void playback({required bool streaming, required bool waitsForSound});
}

/// The [WebDavClient] whose requests, sign-in and listings are the Rust
/// core's (native/linthra_core/src/webdav/).
class RustWebDavClient implements WebDavClient {
  /// [beforeAsking] runs before every request and stops it by throwing: how
  /// Android's local network permission is respected.
  ///
  /// The songs that play are kept in the folder of [playingFolder] as they
  /// come, for connections slower than the file. They have no name there and
  /// end with the app. Without that folder they are only passed on.
  RustWebDavClient(
    this._session, {
    Future<void> Function()? beforeAsking,
    Future<String> Function()? playingFolder,
  })  : _beforeAsking = beforeAsking,
        _playingFolder = playingFolder;

  final WebDavSession _session;
  final Future<void> Function()? _beforeAsking;
  final Future<String> Function()? _playingFolder;
  WebdavServer? _server;
  bool _waitsForSound = false;
  bool _closed = false;

  @override
  Future<WebdavAnswer> openFolder(String folder, {String musicFolder = ''}) =>
      _ask(
        (WebdavServer server) =>
            server.openFolder(folder: folder, root: musicFolder),
      );

  @override
  Future<void> checkFolder(String folder) =>
      _ask((WebdavServer server) => server.checkFolder(folder: folder));

  @override
  Future<WebDavScan> scan({
    required String folder,
    required String accountKey,
    required String indexFile,
  }) async {
    final WebdavServer server = await _connected();
    return _RustWebDavScan(
      server.scan(folder: folder, accountKey: accountKey, indexFile: indexFile),
      _beforeAsking,
    );
  }

  @override
  Future<Uri> openSong(
    String path, {
    bool toKeep = false,
    Duration? duration,
  }) async {
    await _beforeAsking?.call();
    final String? folder = toKeep ? null : await _folder();
    final WebdavServer server = await _connected();
    if (_closed) throw const WebDavException(WebdavProblem.internal);
    final WebdavStream song = await server
        .openSong(
          path: path,
          toKeep: toKeep,
          durationMs: duration?.inMilliseconds,
          folder: folder,
        )
        .firstWhere(
          (_) => true,
          orElse: () => throw const WebDavException(WebdavProblem.internal),
        );
    final String? url = song.url;
    if (url == null) {
      throw WebDavException(
        song.problem ?? WebdavProblem.internal,
        status: song.status,
      );
    }
    return Uri.parse(url);
  }

  Future<String?> _folder() async {
    try {
      return await _playingFolder?.call();
    } on Exception {
      // The song plays without it.
      return null;
    }
  }

  @override
  void playback({required bool waitsForSound}) {
    // The first song waits before there is a server to tell.
    _waitsForSound = waitsForSound;
    _server?.playback(waitsForSound: waitsForSound);
  }

  @override
  Uri? coverUrl(String path) {
    if (_closed || !LinthraBridgeLoader.isUp) return null;
    final String? url = _connect().coverUrl(path: path);
    return url == null ? null : Uri.parse(url);
  }

  @override
  Future<String?> readLyrics(String path, {required String extension}) async {
    await _beforeAsking?.call();
    final WebdavServer server = await _connected();
    final WebdavLyrics lyrics =
        await server.readLyrics(path: path, suffix: extension).firstWhere(
              (_) => true,
              orElse: () => throw const WebDavException(WebdavProblem.internal),
            );
    final WebdavProblem? problem = lyrics.problem;
    if (problem != null) throw WebDavException(problem, status: lyrics.status);
    return lyrics.text;
  }

  @override
  Future<WebdavPlaylist> readPlaylist(
    String path, {
    required String musicFolder,
    required List<String> library,
  }) async {
    await _beforeAsking?.call();
    final WebdavServer server = await _connected();
    final WebdavPlaylist playlist = await server
        .readPlaylist(path: path, root: musicFolder, songs: library)
        .firstWhere(
          (_) => true,
          orElse: () => throw const WebDavException(WebdavProblem.internal),
        );
    final WebdavProblem? problem = playlist.problem;
    if (problem != null) {
      throw WebDavException(problem, status: playlist.status);
    }
    return playlist;
  }

  @override
  void close() {
    _closed = true;
    _server?.close();
  }

  Future<WebdavServer> _connected() async {
    await LinthraBridgeLoader.ensureReady();
    return _connect();
  }

  WebdavServer _connect() => _server ??= WebdavServer(
        account: WebdavAccount(
          address: _session.address,
          username: _session.username,
          password: _session.password,
          allowCleartext: _session.allowCleartext,
          pinnedCertificate: _session.pinnedCertificate,
        ),
      )..playback(waitsForSound: _waitsForSound);

  Future<WebdavAnswer> _ask(
    Stream<WebdavAnswer> Function(WebdavServer server) question,
  ) async {
    await _beforeAsking?.call();
    final WebdavServer server = await _connected();
    // No answer at all is the core breaking: every path in it sends one.
    final WebdavAnswer answer = await question(server).firstWhere(
      (_) => true,
      orElse: () => throw const WebDavException(WebdavProblem.internal),
    );
    final WebdavProblem? problem = answer.problem;
    if (problem != null) {
      throw WebDavException(
        problem,
        status: answer.status,
        certificate: answer.certificate,
      );
    }
    return answer;
  }
}

class _RustWebDavScan implements WebDavScan {
  _RustWebDavScan(this._scan, this._beforeAsking);

  final WebdavScan _scan;
  final Future<void> Function()? _beforeAsking;

  @override
  Future<WebdavBatch> next() async {
    await _beforeAsking?.call();
    final WebdavBatch batch = await _scan.next().firstWhere(
          (_) => true,
          orElse: () => throw const WebDavException(WebdavProblem.internal),
        );
    if (batch.deviceFailed) throw const WebDavIndexException();
    final WebdavProblem? problem = batch.problem;
    if (problem != null) throw WebDavException(problem, status: batch.status);
    return batch;
  }

  @override
  void stop() => _scan.stop();

  @override
  void playback({required bool streaming, required bool waitsForSound}) =>
      _scan.playback(streaming: streaming, waitsForSound: waitsForSound);
}
