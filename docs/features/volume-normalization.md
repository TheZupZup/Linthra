# Volume normalization (ReplayGain)

Linthra can even out the loudness of tracks during playback so a quiet ballad
and a loud single sit closer together, instead of you reaching for the volume
between songs. It does this with **ReplayGain** metadata and is **off by
default** - audio is never altered unless you turn it on in
**Settings → Music & playback → Audio → Normalize volume**.

## What it does

- Keeps a track's ReplayGain loudness metadata (gain in dB, plus an optional
  peak) in the `ReplayGain` model (`lib/core/models/replay_gain.dart`).
- At play time the engine applies a **safe linear volume multiplier** derived
  from that gain (`ReplayGain.linearVolume`).
- It is applied **per track** as each track loads, and re-applied immediately
  when you flip the setting - no track change needed.

## Safety guarantees

These are enforced in `ReplayGain.linearVolume` and covered by tests
(`test/core/models/replay_gain_test.dart`):

1. **Files are never modified.** Normalization only sets the player's runtime
   volume. Nothing is re-encoded, no tags are written, and nothing is uploaded.
2. **No clipping.** When a peak is known, the gain is capped so the loudest
   sample can't exceed full scale. And because the engine can only attenuate
   (see the limitation below), applying a gain can never push audio into
   clipping.
3. **Safe default.** When a track carries no ReplayGain data, or the setting is
   off, playback uses full volume (`1.0`) - i.e. the original, untouched audio.

## just_audio limitation: attenuation only

The playback engine is [`just_audio`], whose `setVolume` accepts a value in the
range **`0.0`–`1.0`**. It can turn a track **down** but **cannot amplify above
the source level**.

ReplayGain gains are usually **negative** (most masters are louder than the
reference level), so the common case - turning loud tracks **down** to match -
works as intended. But a **positive** gain (a quiet track that ReplayGain wants
to turn **up**) cannot be fully applied: it is clamped to full volume and plays
at its original level rather than being boosted.

In practice this means tracks converge **down toward the quieter ones**, not up.
This is a deliberate, clip-safe trade-off, not a bug. A future engine with
pre-amp/gain headroom (or an explicit pre-amp setting) could lift the ceiling;
until then the ceiling is `1.0`.

The [equalizer](equalizer.md) is separate: what it turns down for its boosts is
multiplied with this gain, and neither changes the other.

There is no album/track mode switch in the UI yet - the model supports both `ReplayGainMode.track` and `.album` (album
mode falls back to track gain and vice-versa), but the playback path uses track
mode.

## Supported sources and formats

A song is evened out when its source says how loud it is. One without that
plays untouched.

| Source | Where the gain comes from |
| ------ | ------------------------- |
| Local music on Linux | The file's own tags: `REPLAYGAIN_*` in FLAC, Ogg, MP3 (ID3v2 or APE), M4A, WAV, AIFF, Monkey's Audio, WavPack and Matroska, or Opus's `R128_*_GAIN` |
| Navidrome / Subsonic | The song's `replayGain`, an OpenSubsonic addition |
| Jellyfin | The song's `NormalizationGain`: its ReplayGain tag, or what the server measured |
| Local music on Android, WebDAV, Plex | Not read yet |

`R128` gains are measured from a reference 5 dB lower than ReplayGain's, so
they are brought to the same one. A number no real song has (a gain past 60 dB,
a peak on a 0 to 32768 scale) is a broken tag and counts as none: played by it,
the song would be next to silent. The reading is in
`native/linthra_core/src/replay_gain.rs` and `native/linthra_core/src/tags/`.

The gain is stored with the song in the catalog and in the saved queue. A
library from before it was stored gets it the next time it is read: the next
scan reads every local file once more, and the next sync asks the server for
every song.

## Local vs. remote playback

The gain is applied the same way regardless of where audio comes from - local
files, Android SAF documents, the offline cache, or a remote stream - because it
acts on the single engine volume after the source URI is resolved. Casting is
unaffected: while a cast receiver owns playback the local engine is suspended,
so Linthra does not touch the receiver's volume.

[`just_audio`]: https://pub.dev/packages/just_audio
