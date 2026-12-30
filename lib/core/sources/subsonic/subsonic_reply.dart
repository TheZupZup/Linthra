import '../../models/replay_gain.dart';
import '../../native/api/subsonic.dart' as rust;
import '../../native/linthra_bridge.dart';
import 'subsonic_api.dart';
import 'subsonic_exception.dart';

export '../../native/api/subsonic.dart'
    show
        SubsonicCall,
        SubsonicLyricLine,
        SubsonicOutcome,
        SubsonicRead,
        SubsonicReply;

/// Reads a Subsonic server's answer in the Rust core
/// (native/linthra_core/src/subsonic/): what its [status] and the
/// `subsonic-response` envelope in [body] mean for a [call], and whatever
/// [what] asks for. [carriesPassword] is whether the request carried the
/// legacy password. The requests themselves go out from Dart.
Future<rust.SubsonicReply> readSubsonicAnswer(
  List<int> body,
  rust.SubsonicRead what, {
  int status = 200,
  bool carriesPassword = false,
  rust.SubsonicCall call = rust.SubsonicCall.plain,
}) async {
  await LinthraBridgeLoader.ensureReady();
  return rust.readSubsonic(
    status: status,
    carriesPassword: carriesPassword,
    call: call,
    body: body,
    what: what,
  );
}

/// [reply], or the friendly error its problem stands for.
rust.SubsonicReply usableOrThrow(rust.SubsonicReply reply) {
  final rust.SubsonicProblem? problem = reply.problem;
  if (problem == null) return reply;
  throw subsonicExceptionFor(problem, reply.problemStatus);
}

/// The friendly error the Rust core's [problem] stands for, with the HTTP
/// [status] behind it when the status was the reason.
SubsonicException subsonicExceptionFor(
  rust.SubsonicProblem problem,
  int? status,
) =>
    switch (problem) {
      rust.SubsonicProblem.unauthorized => SubsonicException.unauthorized(),
      rust.SubsonicProblem.notSubsonic => SubsonicException.notSubsonic(),
      rust.SubsonicProblem.serverError => SubsonicException.serverError(status),
      rust.SubsonicProblem.streamUnavailable =>
        SubsonicException.streamUnavailable(),
      rust.SubsonicProblem.unsupportedResponse =>
        SubsonicException.unsupportedResponse(status),
      rust.SubsonicProblem.passwordRedirectRefused =>
        SubsonicException.passwordRedirectRefused(),
      rust.SubsonicProblem.playlistTooLong =>
        SubsonicException.playlistTooLong(status!),
    };

SubsonicServerInfo serverInfoOf(rust.SubsonicReply reply) => SubsonicServerInfo(
      apiVersion: reply.version,
      type: reply.serverType,
      serverVersion: reply.serverVersion,
    );

SubsonicArtistDto artistDto(rust.SubsonicArtist a) => SubsonicArtistDto(
      id: a.id,
      name: a.name,
      albumCount: a.albumCount,
      coverArt: a.coverArt,
    );

SubsonicAlbumDto albumDto(rust.SubsonicAlbum a) => SubsonicAlbumDto(
      id: a.id,
      name: a.name,
      artist: a.artist,
      songCount: a.songCount,
      year: a.year,
      dateCreated: DateTime.tryParse(a.created ?? ''),
      coverArt: a.coverArt,
    );

SubsonicSongDto songDto(rust.SubsonicSong s) => SubsonicSongDto(
      id: s.id,
      title: s.title,
      album: s.album,
      albumId: s.albumId,
      artist: s.artist,
      track: s.track,
      durationSeconds: s.durationSeconds,
      dateCreated: DateTime.tryParse(s.created ?? ''),
      coverArt: s.coverArt,
      replayGain: ReplayGain.fromNative(s.gain),
    );

SubsonicPlaylistDto playlistDto(rust.SubsonicNamed p) =>
    SubsonicPlaylistDto(id: p.id, name: p.name);
