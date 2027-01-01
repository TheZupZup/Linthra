# Audio output on Android

Android picks where music plays, and by default Linthra leaves that alone.
Two settings are there for when that isn't what you want. Both are kept on the
device, and "Reset audio settings" puts them back.

## Output device

**Settings → Music & playback → Audio → Output device** lists the speaker,
wired headphones, Bluetooth, USB, HDMI and the like as they are plugged in.
The music moves at once. Calls, ringtones and other apps stay where they were.

- It is a preference, not a lock. Unplug the output and Android moves the
  music to its own choice; plug it back in and Linthra asks for it again.
  Android still pauses the music when headphones are pulled out.
- This device's speaker is the exception: the choice ends when another output
  is plugged in or Linthra closes. Otherwise headphones put in days later
  would stay silent while the music plays out loud.
- One that isn't there when Linthra starts is used once it is plugged in
  before Linthra closes. If it never is, the choice goes back to the system
  default.
- There is no such setting in a car with Android Automotive, where the car
  decides. With Android Auto, "System default" is the one to keep: an
  output chosen on the phone may keep the music there (not tried in a car yet).

## Decoders

**Settings → Music & playback → Advanced audio → Decoders** sets which of the
phone's own decoders are tried first for a format. Very few phones have a
hardware decoder for music at all, and where there is only one kind nothing
changes. The others are still tried after it, and the FLAC decoder Linthra
brings is still the last resort. It counts from the next song you start.

## USB DACs and high resolution

Android's mixer sits between Linthra and the output. It converts every song to
the rate the output runs at, and Linthra can't tell what the DAC receives. The
"out" part of the "Show audio quality" line is what Android was asked to
play, not what left the phone. So nothing here is bit-perfect.

Android 14 has a way around the mixer for USB
(`AudioManager.setPreferredMixerAttributes` with `MIXER_BEHAVIOR_BIT_PERFECT`).
Linthra doesn't use it: it needs a DAC that announces it, it takes away the
equalizer and ReplayGain, and it can't be checked without the hardware.

## In the code

- `native/linthra_core/src/android_outputs.rs`: which outputs are offered, and
  the name a choice is kept by.
- `lib/core/services/android_audio_output_device_service.dart` and
  `audio_decoder_service.dart`: the two settings.
- `third_party/just_audio/PATCHES.md`: how they reach ExoPlayer.
