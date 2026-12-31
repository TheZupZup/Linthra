# Vendored `just_audio_media_kit`

Linthra vendors this package for one reason: upstream keeps libmpv entirely to
itself. It has no public hook for setting extra options at player creation, and
no way at all to reach the `Player` it built — and Linthra needs both, on three
paths: production playback, the headless audio smoke test, and Linux audio
output device selection. Everything here is upstream source except the hunks in
[`upstream.patch`](upstream.patch).

## Provenance

| | |
| --- | --- |
| Package | [`just_audio_media_kit`](https://pub.dev/packages/just_audio_media_kit) |
| Version | 2.1.0 |
| Upstream archive | `https://pub.dev/api/archives/just_audio_media_kit-2.1.0.tar.gz` |
| Archive SHA-256 | `f3cf04c3a50339709e87e90b4e841eef4364ab4be2bdbac0c54cc48679f84d23` |
| Upstream repository | <https://github.com/Pato05/just_audio_media_kit> |
| License | MIT (`LICENSE`, unmodified) |

The archive digest is the same `sha256` `pubspec.lock` recorded for the hosted
dependency before it was vendored, so the swap is verifiable against the
lockfile history rather than on trust.

### What is vendored

Every file pub ships in the package archive **except `example/`** (a full
sample Flutter app: not compiled, not analyzed, and not part of the dependency).
`upstream.sha256` lists each vendored file with its **pristine upstream**
digest; `pubspec.lock` is Linthra's own addition, so the standalone analysis of
this package resolves deterministically.

## The patch

Nine changes, in two files.

**1. `mpvProperties` — extra libmpv options at player creation.**

- `lib/just_audio_media_kit.dart` adds `JustAudioMediaKit.mpvProperties`, an
  optional `Map<String, String>` that defaults to empty.
- `lib/mediakit_player.dart` applies each entry with the package's existing
  `setProperty` helper right after `Player()` construction, next to the
  identical `prefetch-playlist` call upstream already makes.

**2. `livePlayers` — a registry of the players that currently exist.**

- `lib/just_audio_media_kit.dart` adds `JustAudioMediaKit.livePlayers`, a
  `Map<String, Player>` keyed by the just_audio player id.
- `lib/mediakit_player.dart` adds its player to that map right after
  construction and removes it in `release()`, so the map only ever holds
  players that are alive.

**3. `livePlayersChanged` — a signal that the registry changed.**

- `lib/just_audio_media_kit.dart` adds
  `JustAudioMediaKit.livePlayersChanged`, a broadcast `StreamController<void>`
  (and the `dart:async` import it needs).
- `lib/mediakit_player.dart` adds one event beside each of the two writes
  above — one after the insert, one after the removal.

**4. A load libmpv cannot open fails instead of waiting forever.**

- `lib/mediakit_player.dart` records the uris each `load` opens
  (`_loadingUris`), and the error listener calls a new `_failPendingLoad`
  before upstream's own handling, which is unchanged.
- `_failPendingLoad` completes the pending load with a `PlatformException`
  (code `kErrorCode`) when libmpv reports `Failed to open <uri>.` for a uri
  this load opened, or `Failed to recognize file format.` once this load's
  `open` has returned. Its message is fixed text (`Source error`, or
  `Unsupported audio: the file format was not recognized`), never libmpv's,
  which names the file or the full stream URL with its credentials.
- `load` marks its completer's future as handled when it creates it, since a
  failure can arrive while `open` is still running, before anything awaits it.
- `package:flutter/services.dart` is imported for `PlatformException`, as
  `just_audio_media_kit.dart` already does.

**5. No URL in a printed libmpv log line.**

- `lib/mediakit_player.dart` adds `MediaKitPlayer.redactLogText`, which
  replaces every `scheme://…` in a line with `<url>`, and upstream's log
  listener prints the line through it. The listener and its format are
  otherwise unchanged.

**6. A load settled by a report that landed during `open`.**

- `lib/mediakit_player.dart` adds `_settleAfterOpen`, called by `load` right
  after `open` returns, which completes the pending load from the player's
  state when it is ready already (`MediaKitPlayer.readyAfterOpen`: not
  buffering, a duration, and for a clipped source a buffer past its start),
  or fails it as an unrecognized format (`MediaKitPlayer.failsAfterOpen`).
- `_failPendingLoad` no longer drops `Failed to recognize file format.` while
  `open` is running: it records it (`_formatErrorDuringOpen`) when the file
  that failed started after `open`'s stop, for `_settleAfterOpen` to apply.

**7. A clipped source that ended stays ended.**

- `lib/mediakit_player.dart` moves the `buffer` listener's ready check into
  `MediaKitPlayer.readyOnBuffer` and adds one condition to it: the player has
  not completed.

**8. The song playing keeps its duration when the playlist changes around it.**

- `lib/mediakit_player.dart` remembers the entry the `playlist` listener last
  saw playing (`_lastMedia`), and the listener resets position, buffer and
  duration only when another one plays.

**9. A next file that can't be opened doesn't stop the song playing.**

- The error listener in `lib/mediakit_player.dart` skips `Cannot open file
  '<path>': …`. libmpv's `Failed to open <uri>.` always follows it, and
  upstream already checks that one against the entry playing.

Nothing else changes: no new dependency, no new I/O, no new process or library
loading, and no call into libmpv that upstream does not already make. With the
map left empty and neither the registry nor the signal read, the generated
libmpv calls are byte-for-byte what upstream makes; Linthra does not leave them
unused (see below), so the difference from upstream is exactly what it does
with them.

### Why

**`mpvProperties`.** Headless Linux CI has no PipeWire/Pulse device, and
libmpv autoselects PipeWire on Ubuntu, so the native audio lifecycle smoke test
needs its own `ao` set on each libmpv instance before playback starts (it uses
libmpv's `null` output, which discards the samples but still paces them against
the system clock). Production needs the same hook for `cache-on-disk=no`.
Upstream exposes `setProperty` internally but has no public hook for extra mpv
options at player creation (unlike `prefetchPlaylist`).

**`livePlayers`.** just_audio's platform interface has no concept of an audio
*output device*: nothing in `AudioPlayerPlatform` lists the sinks the host
offers or moves playback onto one. libmpv models both (`audio-device-list` and
`audio-device`), and media_kit exposes both on `Player` — but that `Player` is
private to `MediaKitPlayer`, so there is no way to reach it from the app. The
registry is the smallest thing that fixes that: the app looks up the live
player, reads the device list from it, and calls media_kit's own
`setAudioDevice` on it, so audio that is *already playing* moves to the chosen
output ([#402](https://github.com/thezupzup/linthra/issues/402)).

**`livePlayersChanged`.** Hotplug recovery
([#403](https://github.com/thezupzup/linthra/issues/403)) needs to *watch*
libmpv's `audio-device-list`, which means holding a listener on a live player's
device-list stream. The engine tears a player down and builds a new one on a
stop, on suspend/resume and on some source switches, so that listener has to be
re-attached — and without a signal the only way to notice would be to poll
`livePlayers` on a timer for the whole life of the app, which is exactly the
kind of idle wake-up the battery work removed. One event on each map write
costs nothing and replaces the timer.

**A load that fails.** Upstream completes a load only when libmpv's
`buffering` goes back to false after the open. When libmpv can't open the
source at all (a missing or unreadable file, a file it can't recognize, an
HTTP error, a refused connection) it logs the error and goes idle, `buffering`
never changes, and `load` never returns. just_audio's `setUrl` waits on it, so
the player sat on "Loading" for good with no error, no Retry and no automatic
recovery. Failing the load hands Linthra a normal engine load failure, which it
already classifies (a missing or unreadable on-device file, a stream that
couldn't start, a format it can't play) and recovers from. The fixed messages
are what keep that classification from ever reading a URL.

**A report that landed during `open`.** The listeners only settle a load
once its `open` has returned, since before that a report can still be about
the source being replaced. But for a small local file libmpv can be ready, or
fail to recognize it, before `open` returns, and that report is the only one
(media_kit's streams are `distinct`), so the load never settled: playback sat
on "Loading" until Linthra's 30 second open timeout called a perfectly good
file unreadable, and the Linux audio smoke hung on it in CI. The player's state
still says how the load went once `open` returns: its stop reset the duration
and `buffering`, so a duration there is this load's file loaded, and a file
that started after the stop and failed is this load's failure.

**A buffer report after the end.** A clipped source (a CUE track) becomes
ready from the `buffer` listener, which upstream lets run at any time. libmpv
can report its buffer once more after the clip's end (about 150 ms later with
libmpv 0.37), which turned `completed` back into `ready`: the last CUE track
stayed on "playing" at its end
([#1151](https://github.com/thezupzup/linthra/issues/1151)).

**A playlist that changes around the song.** Linthra gives libmpv the next song
behind the one playing, to go on to without a gap
([#420](https://github.com/thezupzup/linthra/issues/420)), and removes it again
when the queue changes. Upstream cleared the duration on every playlist event,
and libmpv doesn't report again one it already gave, so the song playing lost
its length.

**A missing next file.** libmpv opens the next song while the current one still
plays. For a local file it logs two errors, and upstream took the first one,
which has no uri it recognizes, for a failure of the song playing and stopped
it.

**Redacted log lines.** Upstream prints every libmpv log line at the
configured level (`error` by default) to stdout, and libmpv names the source in
its errors: `Failed to open <url>.` A Jellyfin, Subsonic or Plex stream URL
carries the account's credentials in its query, and a desktop session writes
an app's stdout to the system journal, so every stream that failed to open
left its token there. The redaction keeps the line useful (what failed, and
why) without the address or the credentials.

### Who sets `mpvProperties`

**Three callers, and two of them are production.** This hook is *not* CI-only —
removing it breaks shipped playback behaviour, not just a test.

| Caller | Sets | Why |
| --- | --- | --- |
| `lib/core/services/linux_playback_controller.dart` (`linuxMpvProperties`) | `cache-on-disk=no`, `ytdl=no` | media_kit turns mpv's on-disk demuxer cache on for every player; Linthra streams audio and manages its own offline cache, and mpv logs `[lavf] Failed to create file cache.` on every stream where it cannot write the temporary file ([#405](https://github.com/thezupzup/linthra/issues/405)). `ytdl=no` keeps mpv from handing a stream URL it failed to open, token and all, to `yt-dlp` on the command line. |
| `tool/linux_audio_backend_smoke.dart` | `ao=null` (overridable) | The headless CI case described above. |
| `lib/core/services/linux_audio_output_device_service.dart` | `audio-device=<chosen device>` | The user's chosen audio output, so a player created *after* the choice starts on it. Only set once the listener picks a device; never written on a default install. |

The smoke target layers its value on top of the production defaults rather than
replacing them (`resolveLinuxMpvProperties` merges), so CI exercises the same
cache configuration production uses, with only the output device swapped. The
output-device service merges too, for the same reason: an output change must not
drop `cache-on-disk=no`.

### Who reads `livePlayers` and `livePlayersChanged`

Three callers:

- `lib/core/services/linux_audio_output_device_service.dart`, described below.
  It is the caller the signal exists for.
- `lib/core/services/linux_mpv_probe.dart` reads `mpv-version` from the live
  player for the playback diagnostics card, and only when one exists.
- `lib/core/services/media_kit_audio_quality_probe.dart` reads the live
  player's state (`track-list`, `audio-params`) for "Show audio quality", and
  follows `livePlayersChanged` the same way the device service does, only
  while Now Playing shows the line. It makes no libmpv call of its own.

The output device service reads a live player to enumerate
`audio-device-list` and calls `setAudioDevice` on every entry when the listener
picks an output. When the map is empty (nothing is playing) it builds its own
short-lived `Player` for enumeration instead and disposes it, so the registry
is never a requirement for listing outputs — only for moving audio that is
already playing.

It listens to `livePlayersChanged` to keep exactly one device-list subscription
per live player: on each event it attaches to players it is not watching and
drops the ones that are gone. That is the whole reason the signal exists —
without it the service would either miss hotplug events after the engine
rebuilt its player, or poll the map forever. The subscription is only held
while something is listening to `deviceChanges`, so an app nobody has asked to
watch outputs holds none.

## Auditing this directory

`./scripts/check_vendored_packages.sh` verifies the whole claim above **offline**
(no downloads): it reverse-applies `upstream.patch` onto a copy of the vendored
tree and checks the result against `upstream.sha256`. If the recorded hunks are
the only local change, the restored files hash to upstream's; any other edit —
or a patch that no longer describes the tree — fails the check.

The same script analyzes the package from its own directory with the
repository's pinned Flutter toolchain, because the root `analysis_options.yaml`
excludes `third_party/**` (upstream code is not held to Linthra's stricter lint
set). CI runs it on every PR.

### Refreshing against a new upstream version

1. Download the new archive and verify its `sha256` against pub.dev.
2. Replace every file listed in `upstream.sha256` with the new upstream copy and
   regenerate that manifest from the pristine tree.
3. Re-apply the hunks (`git apply upstream.patch`, or by hand if they moved) and
   regenerate `upstream.patch` from the pristine-vs-vendored diff. **Do not drop
   them because upstream gained something similar** without checking every
   caller in *Who sets `mpvProperties`* and *Who reads `livePlayers` and
   `livePlayersChanged`* first: shipped playback, output-device selection and
   hotplug recovery all depend on these, so losing one is a silent behaviour
   change, not a test-only regression.
4. Update the tables above, refresh `pubspec.lock`, and run
   `./scripts/check_vendored_packages.sh`.
5. If upstream ever adds its own public hooks — player-creation properties, or
   any access to the underlying `Player` — move the callers onto them and drop
   the matching hunk. That is the outcome this vendoring exists to make
   unnecessary.
