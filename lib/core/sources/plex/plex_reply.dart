import 'dart:typed_data';

import '../../models/lyrics.dart';
import '../../native/api/plex.dart' as rust;
import '../../native/linthra_bridge.dart';
import '../../services/lyrics_text_parser.dart';
import 'plex_api.dart';
import 'plex_exception.dart';
import 'plex_tv_api.dart';

export '../../native/api/plex.dart' show PlexCall, PlexRead, PlexReply;

// Reading Plex and plex.tv answers in the Rust core
// (native/linthra_core/src/plex/). Text crosses as UTF-16 code units, kept
// exactly as the server sent it.

String _text(Uint16List units) => String.fromCharCodes(units);

String? _optText(Uint16List? units) =>
    units == null ? null : String.fromCharCodes(units);

/// [body] read as a `MediaContainer`, or `null` when it isn't one (not JSON,
/// not an object, no envelope): not a Plex answer.
Future<PlexMediaContainer?> readPlexContainerBody(List<int> body) async {
  await LinthraBridgeLoader.ensureReady();
  return _container(rust.readPlexContainer(body: body));
}

/// [readPlexContainerBody] on one of the Rust core's threads, for a large
/// page that would hold up the UI.
Future<PlexMediaContainer?> readPlexContainerInBackground(
  List<int> body,
) async {
  await LinthraBridgeLoader.ensureReady();
  return _container(await rust.readPlexContainerInBackground(body: body));
}

PlexMediaContainer? _container(rust.PlexContainerRead? c) {
  if (c == null) return null;
  return PlexMediaContainer(
    size: c.size,
    totalSize: c.totalSize,
    offset: c.offset,
    directories: <PlexDirectory>[
      for (final rust.PlexDirectoryRead d in c.directories)
        PlexDirectory(
          key: _text(d.key),
          title: _text(d.title),
          type: _optText(d.kind),
          uuid: _optText(d.uuid),
          changedAt: d.changedAt,
        ),
    ],
    metadata: <PlexMetadata>[
      for (final rust.PlexMetadataRead m in c.metadata) _metadata(m),
    ],
  );
}

PlexMetadata _metadata(rust.PlexMetadataRead m) => PlexMetadata(
      ratingKey: _text(m.ratingKey),
      type: _optText(m.kind),
      title: _optText(m.title),
      parentRatingKey: _optText(m.parentRatingKey),
      grandparentRatingKey: _optText(m.grandparentRatingKey),
      parentTitle: _optText(m.parentTitle),
      grandparentTitle: _optText(m.grandparentTitle),
      originalTitle: _optText(m.originalTitle),
      thumb: _optText(m.thumb),
      parentThumb: _optText(m.parentThumb),
      duration: m.duration,
      index: m.index,
      year: m.year,
      leafCount: m.leafCount,
      media: <PlexMedia>[
        for (final rust.PlexMediaRead media in m.media)
          PlexMedia(
            container: _optText(media.container),
            parts: <PlexPart>[
              for (final rust.PlexPartRead p in media.parts)
                PlexPart(
                  key: _text(p.key),
                  container: _optText(p.container),
                  duration: p.duration,
                  size: p.size,
                ),
            ],
          ),
      ],
    );

/// What [what] asks for out of [body].
Future<rust.PlexReply> readPlexAnswer(
    List<int> body, rust.PlexRead what) async {
  await LinthraBridgeLoader.ensureReady();
  return rust.readPlex(body: body, what: what);
}

/// The server identity in a `GET /identity` reply, or `null` without a
/// machine identifier.
PlexServerIdentity? identityOf(rust.PlexReply reply) {
  final Uint16List? id = reply.machineIdentifier;
  if (id == null) return null;
  return PlexServerIdentity(
    machineIdentifier: _text(id),
    version: _optText(reply.version),
  );
}

/// The first lyric stream in a track's metadata reply.
({String key, String? format})? lyricStreamOf(rust.PlexReply reply) {
  final Uint16List? key = reply.streamKey;
  if (key == null) return null;
  return (key: _text(key), format: _optText(reply.streamFormat));
}

/// The PIN in a `POST /api/v2/pins` reply, or `null` without an id and code.
PlexPin? pinOf(rust.PlexReply reply) {
  final int? id = reply.pinId;
  final Uint16List? code = reply.pinCode;
  if (id == null || code == null) return null;
  return PlexPin(
    id: id,
    code: _text(code),
    expiresInSeconds: reply.pinExpiresIn,
  );
}

/// The granted token in a PIN poll or user switch reply, when there is one.
String? authTokenOf(rust.PlexReply reply) => _optText(reply.authToken);

/// The resources in a `GET /api/v2/resources` reply, or `null` when it has
/// no list of them.
List<PlexResource>? resourcesOf(rust.PlexReply reply) => reply.resources
    ?.map(
      (rust.PlexResourceRead r) => PlexResource(
        name: _text(r.name),
        clientIdentifier: _text(r.clientIdentifier),
        provides: _text(r.provides),
        accessToken: _optText(r.accessToken),
        owned: r.owned,
        productVersion: _optText(r.productVersion),
        connections: <PlexResourceConnection>[
          for (final rust.PlexConnectionRead c in r.connections)
            PlexResourceConnection(
              uri: _text(c.uri),
              local: c.local,
              relay: c.relay,
              protocol: _optText(c.protocol),
            ),
        ],
      ),
    )
    .toList();

/// The profiles in a `GET /api/v2/home/users` reply, or `null` when it has
/// no list of them.
List<PlexHomeUser>? homeUsersOf(rust.PlexReply reply) => reply.homeUsers
    ?.map(
      (rust.PlexHomeUserRead u) => PlexHomeUser(
        uuid: _text(u.uuid),
        id: u.id,
        title: _text(u.title),
        admin: u.admin,
        restricted: u.restricted,
        protected: u.protected,
      ),
    )
    .toList();

/// A lyric stream's [body] as lyrics, [format] as the track's metadata gave
/// it: Plex's structured lyric document, or the raw `.lrc`/`.txt` file
/// (a local sidecar), read as a local one is. `null` when nothing usable
/// remains.
Future<Lyrics?> readPlexLyricBody(
  Uint8List body,
  String text,
  String? format,
) async {
  await LinthraBridgeLoader.ensureReady();
  final rust.PlexLyrics read = rust.readPlexLyrics(body: body, format: format);
  return switch (read.kind) {
    rust.PlexLyricKind.timed => Lyrics(
        lines: <LyricLine>[
          for (final rust.PlexLyricLine line in read.lines)
            LyricLine(
              text: _text(line.text),
              start: Duration(milliseconds: line.startMs),
            ),
        ],
      ),
    rust.PlexLyricKind.plain => LyricsTextParser.parsePlain(_text(read.text)),
    rust.PlexLyricKind.empty => null,
    rust.PlexLyricKind.lrc => LyricsTextParser.parseLrc(text),
    rust.PlexLyricKind.txt => LyricsTextParser.parsePlain(text),
  };
}

/// What the HTTP status [code] of a [call] means, as the Rust core judges
/// it: `null` to read the answer (or, for a lyric stream that is gone, to
/// read it as no lyrics), else the friendly error to throw.
PlexException? plexStatusProblem(rust.PlexCall call, int code) =>
    switch (rust.plexStatus(call: call, code: code)) {
      rust.PlexStatus.ok || rust.PlexStatus.missing => null,
      rust.PlexStatus.unauthorized => PlexException.unauthorized(),
      rust.PlexStatus.notFound => PlexException.notFound(),
      rust.PlexStatus.serverError => PlexException.serverError(code),
      rust.PlexStatus.notPlex => PlexException.notPlex(),
      rust.PlexStatus.signInRejected => PlexException.signInRejected(),
      rust.PlexStatus.signInExpired => PlexException.signInExpired(),
      rust.PlexStatus.plexTvError => PlexException.plexTvError(code),
      rust.PlexStatus.plexTvUnexpected => PlexException.plexTvUnexpected(code),
    };
