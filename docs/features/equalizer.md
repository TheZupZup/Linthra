# Equalizer

Five bands, for making the bass, the voices or the treble come out more or
less. It is **off by default** and lives in **Settings → Music & playback →
Equalizer**. The choice is saved on the device and never leaves it.

| Preset | 60 Hz | 230 Hz | 910 Hz | 3.6 kHz | 14 kHz |
| --- | --- | --- | --- | --- | --- |
| Flat | 0 | 0 | 0 | 0 | 0 |
| Bass boost | +6 | +4 | 0 | 0 | 0 |
| Treble boost | 0 | 0 | 0 | +4 | +6 |
| Vocal | -3 | 0 | +3 | +4 | +1 |
| Custom | yours, from -12 to +12 dB per band | | | | |

Moving a band makes the curve Custom, starting from the preset that was
playing. Choosing another preset keeps the custom curve for later.

## Clipping

A boost can push a loud song past full scale, which distorts. So Linthra first
turns the whole song down by the most the curve adds at any frequency, which is
a bit more than the highest band when two neighbours overlap. A boosted song is
quieter overall because of it. A curve that only cuts turns nothing down.

This comes on top of [ReplayGain](volume-normalization.md) and your own volume,
and changes neither.

## How each platform plays it

| Where | What plays it |
| --- | --- |
| Linux | ffmpeg's `equalizer` filters inside libmpv, which already plays the music |
| Android | The device's own equalizer (`android.media.audiofx.Equalizer`), on Linthra's audio only |
| Chromecast | Nothing. The device plays the song itself, unchanged, and the settings say so. The equalizer is back when playback returns |

Android devices choose their own bands. Most have five at the frequencies
above. On others, the curve is read at the bands the device has and kept within
the range it allows. A device without an equalizer says so and the switch can't
be turned on. A device that refuses it, for example because another equalizer
app holds it, plays the music without it and says that too.

On Linux, a band above what the file can hold (14 kHz in a 22 kHz file) does
nothing. Once turned off, a player that was already running keeps the filters,
flat, until Linthra closes: taking them out while a song plays made libmpv
reopen its output.

No library or permission was added for this.

## In the code

- `native/linthra_core/src/equalizer.rs`: the presets, the saved record, how
  far to turn down, the libmpv filters and the levels for a device's bands.
- `lib/core/services/equalizer/`: the two platforms, and the service that
  applies the newest choice to whichever player is there.
- `third_party/just_audio/PATCHES.md`: the Android side, and why upstream's own
  equalizer isn't used.
