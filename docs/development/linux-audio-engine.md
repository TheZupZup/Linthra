# A Rust playback engine for Linux (proposal)

Status: proposal only. Nothing here is built yet, and nothing should be until
the open questions at the end have an answer.

## Where Linux playback is today

On Linux, `JustAudioPlaybackController` drives just_audio, whose Linux
implementation is our fork of `just_audio_media_kit` (`third_party/`), which
drives libmpv through media_kit. Linthra configures it in
`linux_playback_controller.dart` (`resolveLinuxMpvProperties`, cache off,
ytdl off, gapless through `linux_next_song.dart`), picks the output device in
`linux_audio_output_device_service.dart`, and reads mpv's version and
properties for diagnostics (`linux_mpv_probe.dart`,
`linux_playback_diagnostics_collector.dart`).

That stack works, but it means:

- a system libmpv the user has to have, in a version we don't control, and a
  Flatpak that has to ship it;
- three layers (just_audio, the media_kit fork, mpv) between the queue rules,
  which are already in Rust, and the samples;
- gapless only between songs of the same rate and channels, and not for CUE
  tracks: mpv restarts the output for the others;
- no way to say for sure what reached the device (resampled or not, ReplayGain
  applied or not), which matters for the people asking for bit-exact output.

## What the engine would be

A `playback_engine` module in `linthra_core`, Linux only, behind a cargo
feature so Android builds don't link it.

- **Decode**: symphonia for FLAC, MP3, AAC/ALAC in MP4, Vorbis, WAV and AIFF.
  Opus is not decoded by symphonia itself; it needs libopus through an adapter
  crate (`symphonia-adapter-libopus` or our own small binding). WavPack and
  Monkey's Audio have no symphonia decoder; those files would keep playing
  through mpv (see the rail below) until that changes.
- **Output**: cpal on ALSA. PipeWire and PulseAudio both expose an ALSA device,
  so this covers the usual desktop. A `hw:` device gives the bit-exact path
  when the user picks one.
- **Between them**: one decode thread per track, a lock-free ring buffer
  (`rtrb`) to the cpal callback, a resampler (`rubato`) only when the device
  can't take the file's rate, and ReplayGain applied from the gains
  `replay_gain.rs` already computes. The callback never allocates or locks.
- **Gapless**: the next track's decoder is opened and primed while the current
  one plays, and its samples follow in the same buffer. Encoder delay and
  padding come from the container (LAME/iTunSMPB headers, Opus pre-skip),
  which the tag readers in `src/tags` already parse in part.
- **Streams**: remote tracks are read through the existing `http` module, with
  the same headers and tokens Dart passes today, into a `MediaSource` that
  symphonia can seek. Seeking past what has arrived waits on a range request.

The engine owns transport only: open, play, pause, seek, set the next track,
volume, device. The queue, track end, stream recovery and the saved session
stay where they are (`queue_edits.rs`, `track_end.rs`, `stream_recovery.rs`,
`playback_session.rs`); the engine reports position, buffering, end of track
and errors as events on a flutter_rust_bridge stream.

## How it plugs in

A `RustLinuxPlaybackEngine` in Dart implements the same surface
`JustAudioPlaybackController` uses from just_audio on Linux, so the controller
doesn't learn a second engine. It goes through `RustRail` like every other
entry point: a panic, a bridge failure or a decoder that refuses a file trips
the rail, the current track is handed to the mpv path at its position, and the
rest of the session stays there. That keeps libmpv as the second track until
the Rust engine has earned removing it, and it covers WavPack and APE in the
meantime.

MPRIS, the D-Bus media keys and the notification don't change: they already
talk to the controller, not to mpv.

## Testing

- Rust: decode recorded fixtures (the `real_*` files in `test/fixtures/tags`
  plus a few longer ones) to sample hashes, and compare them with a decode of
  the same file by ffmpeg. Gapless is a hash over the joined output of two
  tracks cut from one recording.
- The output side gets a fake cpal device that records what it was handed, so
  tests can check rates, gain and silence at track boundaries without a sound
  card.
- Fault injection on the rail, the same way the tag reader does it: a decoder
  that panics on a chosen file, and a stream that stops answering.
- A manual pass from `manual-test-checklist.md` on PipeWire, plain ALSA and
  the Flatpak.

## Stages

1. Local files only, one output device, no gapless, behind a setting that is
   off by default.
2. Gapless and ReplayGain.
3. Remote streams through the `http` module.
4. Device selection and the bit-exact `hw:` path, replacing what
   `linux_audio_output_device_service.dart` does through mpv.
5. On by default; libmpv stays as the rail's second track.
6. Only once the rail hasn't tripped in real use for a while: drop libmpv,
   media_kit and the fork.

## Open questions

- Do we want the Flatpak to stop shipping libmpv at stage 6, or keep it for
  formats symphonia doesn't decode?
- Opus through libopus is a C dependency again. Acceptable, or wait for a pure
  Rust decoder?
- Is the C++ DSP in `native/linthra_audio` meant to sit in this path? If so it
  should be written in Rust inside this engine (see the proposals in
  `rust-backend.md`) rather than wired up first.
