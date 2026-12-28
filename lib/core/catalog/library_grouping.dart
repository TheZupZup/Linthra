import 'dart:typed_data';

import '../models/album.dart';
import '../models/artist.dart';
import '../models/track.dart';
import '../native/api/library.dart';
import '../native/linthra_core_ffi.dart' show LinthraGrouping;
import '../native/native_library_grouping.dart';
import 'library_rules.dart';

/// Derives [Album] and [Artist] groupings from the flat track catalog.
///
/// Why derive instead of persist: the only stable, offline catalog Linthra
/// keeps is the track table. Artist grouping still has no stable ID to key
/// off, so it stays name-based. Album grouping, however, prefers a track's own
/// [Track.albumId] when the source reported one (see [albumIdForTrack]), so
/// tracks belonging to the same source album stay grouped together even when
/// their per-track [Track.artistName] differs - e.g. one track is a
/// collaboration/feature and another isn't. Sources with no stable album id
/// (local files, or a source that didn't report one for a given track) fall
/// back to name-based grouping, same as before.
///
/// Lives in `core` so both the Library UI and the Android Auto browse tree share
/// one grouping implementation (the browse tree must not reach into the library
/// feature). Grouping keys fold case and common accents, so they never
/// split one album/artist into two. Album identity, from most to least
/// specific:
///  1. [Track.albumId] - a source-reported, provider-namespaced stable id
///     (e.g. `jellyfin:al-1`), when present. This is the only tier that can
///     group tracks with different [Track.artistName] values into one album.
///  2. `albumName + albumArtistName` - when the source has no stable id but
///     does report a distinct album-artist, e.g. Subsonic without ID3
///     browsing.
///  3. `albumName + artistName` - the original fallback, so two different
///     artists' "Greatest Hits" still stay distinct without either signal.
/// Tracks with no album title (and no [Track.albumId]) fold into one "Unknown
/// Album" *per artist*, keyed exactly like [artistIdForTrack], so an artist
/// page's Unknown Album only ever holds that artist's tracks. Each
/// tier's key is prefixed so ids from different tiers can never collide with
/// one another. All ordering uses total comparators (every tie
/// broken down to the stable id), so a given catalog always produces the exact
/// same order - sorting is predictable and stable.

/// Display label for tracks with no album metadata.
const String kUnknownAlbum = 'Unknown Album';

/// Display label for tracks with no artist metadata.
const String kUnknownArtist = 'Unknown Artist';

/// The one artist id every track without an artist shares.
const String kUnknownArtistId = 'unknown-artist';

/// `value` trimmed to `null` when it is null or blank, so a source's
/// empty-string field reads the same as an absent one.
String? _nonBlank(String? value) {
  final String? trimmed = value?.trim();
  return (trimmed == null || trimmed.isEmpty) ? null : trimmed;
}

/// The stable album id [track] belongs to, tried in order:
///
///  1. [Track.albumId], when the source reported one - encoded behind an
///     `id:` tier prefix so it can never collide with a name-derived key from
///     tier 2/3 even if the raw strings happened to match.
///  2. `albumName + albumArtistName`, behind an `aa:` tier prefix, when the
///     source has no stable id but does report a distinct album artist.
///  3. `albumName + artistName`, behind an `ar:` tier prefix - the original
///     name-only fallback.
///
/// A track with no album title (and no [Track.albumId]) has no album to name,
/// so it lands in its artist's Unknown Album: the folded [Track.artistName]
/// behind an `un:` tier prefix. That is the same key [artistIdForTrack] uses,
/// so the bucket always sits inside one artist page, and an artist-less track
/// joins the one Unknown Album of the Unknown Artist. "Unknown Album" is only
/// the display label; a track literally tagged "Unknown Album" still keys
/// through tier 2/3 like any other title, so it never merges with this
/// bucket. Every produced id is `al-` + a base64url encoding of the tiered
/// key: every character is URL-safe, so the id can ride in a route path, or
/// an Android Auto media id, untouched.
String albumIdForTrack(Track track) =>
    LibraryRules.ids(<Track>[track]).first.albumId;

/// The stable artist id [track] belongs to. Tracks with no artist share the
/// single [kUnknownArtistId]; otherwise the id is `ar-` + a base64url
/// encoding of the folded name. See [albumIdForTrack] for the URL-safety
/// guarantees.
String artistIdForTrack(Track track) =>
    LibraryRules.ids(<Track>[track]).first.artistId;

/// The id of the artist named [name], as [artistIdForTrack] gives it to a
/// track by them, or null for a blank name.
String? artistIdForName(String name) {
  if (name.trim().isEmpty) return null;
  final String id = LibraryRules.run(
    () => libraryTrackIds(tracks: <PageTrackInput>[
      PageTrackInput(
        id: '',
        titleLower: '',
        albumId: '',
        albumLower: '',
        artistLower: name.toLowerCase(),
        albumArtistLower: '',
      ),
    ]).first.artistId,
    () => '',
  );
  return id.isEmpty ? null : id;
}

/// [albumIdForTrack] and [artistIdForTrack] of every one of [tracks], index
/// for index, in one call to the core: what a loop over a catalog uses.
List<({String albumId, String artistId})> trackGroupIds(List<Track> tracks) =>
    <({String albumId, String artistId})>[
      for (final TrackGroupIds ids in LibraryRules.ids(tracks))
        (albumId: ids.albumId, artistId: ids.artistId),
    ];

/// Every album and artist in [tracks], sorted as [groupAlbums] and
/// [groupArtists] sort them. Cheaper than calling both when a screen needs
/// both: the Rust core groups them in one pass.
({List<Album> albums, List<Artist> artists}) groupLibrary(List<Track> tracks) {
  final NativeLibraryGroups native = NativeLibraryGrouping.group(tracks);
  return (
    albums: _nativeAlbums(tracks, native),
    artists: _nativeArtists(tracks, native),
  );
}

/// All albums in [tracks], sorted by title then artist (then id), ascending.
///
/// Runs in the Rust core (native/linthra_core/src/library_grouping.rs). The
/// first non-empty title, album artist (else track artist) and artwork among
/// an album's tracks label it.
List<Album> groupAlbums(List<Track> tracks) =>
    _nativeAlbums(tracks, NativeLibraryGrouping.group(tracks));

/// All artists in [tracks], sorted by name (then id), ascending. Runs in the
/// Rust core, like [groupAlbums].
List<Artist> groupArtists(List<Track> tracks) =>
    _nativeArtists(tracks, NativeLibraryGrouping.group(tracks));

/// Builds the albums the Rust core grouped. It names which track labels each
/// album, so every display string is read from [tracks] exactly as
/// [_AlbumAgg] would read it.
List<Album> _nativeAlbums(List<Track> tracks, NativeLibraryGroups native) {
  final List<Uri?> artwork = _firstArtwork(
    tracks,
    native.trackAlbum,
    native.albumIds.length,
  );
  const int width = LinthraGrouping.albumFields;
  final Uint32List fields = native.albumFields;
  return <Album>[
    for (int i = 0; i < native.albumIds.length; i++)
      Album(
        id: native.albumIds[i],
        title: _track(tracks, fields[width * i])?.albumName ?? kUnknownAlbum,
        artistName:
            _nonBlank(_track(tracks, fields[width * i + 1])?.albumArtistName) ??
                _nonBlank(_track(tracks, fields[width * i + 2])?.artistName),
        artworkUri: artwork[i],
        trackCount: fields[width * i + 3],
      ),
  ];
}

/// Builds the artists the Rust core grouped, like [_nativeAlbums].
List<Artist> _nativeArtists(List<Track> tracks, NativeLibraryGroups native) {
  final List<Uri?> artwork = _firstArtwork(
    tracks,
    native.trackArtist,
    native.artistIds.length,
  );
  const int width = LinthraGrouping.artistFields;
  final Uint32List fields = native.artistFields;
  return <Artist>[
    for (int i = 0; i < native.artistIds.length; i++)
      Artist(
        id: native.artistIds[i],
        name: _track(tracks, fields[width * i])?.artistName ?? kUnknownArtist,
        albumCount: fields[width * i + 1],
        trackCount: fields[width * i + 2],
        artworkUri: artwork[i],
      ),
  ];
}

/// The track at [index], or null for [LinthraGrouping.noTrack].
Track? _track(List<Track> tracks, int index) =>
    index == LinthraGrouping.noTrack ? null : tracks[index];

/// The first artwork among each group's tracks, in track order, the way
/// [_AlbumAgg] and [_ArtistAgg] pick it.
List<Uri?> _firstArtwork(List<Track> tracks, Uint32List groupOf, int groups) {
  final List<Uri?> artwork = List<Uri?>.filled(groups, null);
  for (int i = 0; i < tracks.length; i++) {
    artwork[groupOf[i]] ??= tracks[i].artworkUri;
  }
  return artwork;
}

/// Tracks on the album [albumId], in playable album order: by disc number, then
/// track number (numbered first, ascending in both), then title, then id.
///
/// This is *the* album order in Linthra. The album surfaces render it and the
/// album queue actions enqueue it, so what a listener sees is what they get.
/// Disc comes before track because track numbers restart on every disc: sorted
/// by number alone, a two-disc album interleaves (d1t1, d2t1, d1t2, …) instead
/// of playing disc 1 end to end and then disc 2. [Track.discNumber] is null
/// for a single-disc album and for every source that doesn't report one
/// (local folders on Android and Linux do), which leaves their order as it
/// was.
List<Track> tracksForAlbum(List<Track> tracks, String albumId) =>
    LibraryRules.run(
      () => LibraryRules.pick(
        tracks,
        albumPageTracks(
          tracks: LibraryRules.pageTracks(tracks),
          albumId: albumId,
        ).positions,
      ),
      () => const <Track>[],
    );

/// Tracks by the artist [artistId], grouped by album (folded title, then
/// album id, so two albums sharing a title stay apart) then album order, so
/// an artist's catalog reads album-by-album.
List<Track> tracksForArtist(List<Track> tracks, String artistId) =>
    LibraryRules.run(
      () => LibraryRules.pick(
        tracks,
        artistPageTracks(
          tracks: LibraryRules.pageTracks(tracks),
          artistId: artistId,
        ).positions,
      ),
      () => const <Track>[],
    );

/// Albums by the artist [artistId], sorted like [groupAlbums].
List<Album> albumsForArtist(List<Track> tracks, String artistId) {
  final List<({String albumId, String artistId})> ids = trackGroupIds(tracks);
  return groupAlbums(<Track>[
    for (int i = 0; i < tracks.length; i++)
      if (ids[i].artistId == artistId) tracks[i],
  ]);
}
