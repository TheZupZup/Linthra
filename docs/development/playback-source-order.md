# Playback source order

When the same song exists on more than one provider, Linthra decides *which copy
to play* in layers (see [unified-library.md](unified-library.md)):

1. **Default source** - the user's chosen/most-recently-signed-in provider is
   preferred (PR1).
2. **Runtime fallback** - if the preferred copy fails to resolve or start,
   playback tries the next candidate of the same song (PR2).
3. **Capability metadata** - an honest, derive-only snapshot of *what each
   candidate is* (PR3a).
4. **Automatic ordering**: a downloaded or on-device copy goes before the
   server copies (below).

Ordering only changes the **order** candidates are tried. It never invents a
candidate, never changes de-duplication, and never overrides runtime fallback or
the now-playing source indicator.

## The model: `PlaybackSourceCapability`

`core/catalog/source_capability.dart` defines a small, immutable
`PlaybackSourceCapability` - an honest snapshot of what Linthra knows about one
source candidate. It is derived from existing data only and **decides nothing**.

| Field | Meaning | Source today |
| ----- | ------- | ------------ |
| `sourceId` / `providerType` | Owning provider (`jellyfin` / `subsonic` / `local` / unknown) | the track URI scheme |
| `delivery` | How bytes arrive: `localFile` / `cache` / `remoteStream` / unknown | URI scheme, or the resolver's `PlaybackSource` |
| `isLocalFile` / `isCachedOffline` | Convenience flags over `delivery` | derived |
| `duration` | Track length when known | `Track.duration` |
| `codec`, `bitrateKbps`, `fileSizeBytes` | Audio quality / data cost | **not captured yet → `null` (unknown)** |
| `transcoded` | Whether the server would transcode | **unknown (`null`)** |
| `isLikelyLan` | LAN vs. public internet | **unknown (`null`)** - never guessed from a URL/IP |

It is built two ways, both pure (no network, no disk, no background work):

- `PlaybackSourceCapability.fromTrack(track)` - owning provider, inherent
  delivery (local file vs. remote stream), and duration.
- `PlaybackSourceCapability.fromResolvedSource(track, playbackSource)` - refines
  delivery with what the resolver actually chose, so a downloaded copy is marked
  `cache` using the existing, safe `PlaybackSource.offlineCache` signal.

> Not to be confused with `MusicProviderCapabilities` (in
> `core/sources/music_provider.dart`), which describes a *provider's abilities*
> (can stream, can cache, can cast …). `PlaybackSourceCapability` describes a
> *single candidate* for *one* song.

## Principles (kept deliberately strict)

- **Unknown stays unknown.** Anything not safely derivable is `null` / `unknown`,
  never a fabricated value.
- **No new I/O.** No network calls, no probing, no background polling, no extra
  battery use - only existing in-memory `Track` / resolver data is read.
- **No private data.** The model stores only a non-identifying `sourceId` plus
  enums and numbers. The track URI, file path, server host, username, and tokens
  are never stored or printed; `toString()` is safe to log.
- **No decisions.** PR3a never ranks or selects a candidate.

## Automatic ordering

`core/catalog/source_order.dart` has one pure function,
`orderPlaybackCandidates(candidates, profileOf)`, which `playbackCandidatesProvider`
runs on each multi-source song before the runtime-fallback controller tries the
copies:

- A copy that needs no network (downloaded/offline, or an on-device file) goes
  first.
- Server copies keep the default-source order. They are never reordered among
  themselves on a guess, so the chosen source stays stable between songs.
- The sort is stable: the original order breaks every tie.

There is no setting for it. Earlier builds had a "Playback source strategy"
choice (prefer default, local/cache, highest quality, lower data, automatic).
Bitrate and size were never captured, so the quality and data options behaved
like the automatic one anyway; the choice was removed and automatic is the only
behaviour. The old `playback_source_strategy_v1` preference is deleted at
startup (`forgetRetiredPreferences`), and a backup that still carries
`playbackSourceStrategy` reports it as an ignored key.

Cache/local preference uses the in-memory offline-available set
(`offlineAvailableTrackKeysProvider`): no network call, no disk scan, no path or
URL.

### What stays for later

- Plumb real `codec` / `bitrateKbps` / `fileSizeBytes` from the Subsonic/Jellyfin
  wire data onto `Track` (and thus into the profile). Ordering could then use
  real numbers between server copies, but only once they are known.
