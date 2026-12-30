# Crossfade

On Linux, each song can fade into the next one. It is **off by default** and
lives in **Settings → Music & playback → Audio → Crossfade**, from 1 to 12
seconds. The choice is saved on the device.

## When songs fade

Only when a song plays its way to its end and another one follows. These play as
they do without it:

- songs that follow each other on the same album, so a live or a mixed album
  stays whole. Shuffled, its songs fade like any others;
- two songs from an audio CD, since a drive can only read one place at a time;
- a skip, a seek (also one into the last seconds), a song picked by hand;
- repeat one, and the last song of the queue unless repeat all is on.

A fade never takes more than half of either song. For the queue, the history and
the server, the song is over when the fade begins.

## What can go wrong

- **The next song is slow to open.** The song before plays on at its own level.
  The fade starts once the next one is heard, and is shorter for it.
- **The next song fails.** The song before plays to its end, and the failure is
  handled as always.
- **Pause, stop, skip, seek or cast during a fade.** The song that was ending
  stops at once.
- **The sound output takes one song at a time.** That can be so for ALSA without
  a sound server, so songs only fade over PipeWire, PulseAudio and JACK.

## How it plays

libmpv plays one file at a time, so the song that ends stays in the player it was
in and the next one opens in a second player. That player is there for the length
of the fade only: from then on the new one is the only one. The sound server adds
the two together. Their levels always add up to one song's at most, so loud songs
don't distort.

Each song keeps its own [ReplayGain](volume-normalization.md), and the
[equalizer](equalizer.md) and the volume apply to both.

The next song isn't read ahead by the first player when it is going to fade in,
as the second would fetch it again.

Android isn't covered: this needs a second ExoPlayer, with its own battery cost.

## In the code

- `native/linthra_core/src/crossfade.rs`: which songs fade, for how long, when it
  begins, and the levels.
- `native/linthra_core/src/player_desk.rs` (`fades_out`): whether the player is in
  a state to do it.
- `lib/core/services/crossfade.dart`: the song that is ending.
- `lib/core/services/just_audio_playback_controller.dart`: the change of player.
