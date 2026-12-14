# Android Auto

How Linthra integrates with Android Auto, why a sideloaded build may not appear
at first, how to test it on a real head unit or the Desktop Head Unit, and how to
troubleshoot.

> TL;DR - the most common reason Linthra "doesn't show up in Android Auto" is
> **not a bug in Linthra**: Android Auto hides media apps that were not installed
> from the Play Store until you enable **Developer mode → Add unknown sources**
> in the Android Auto settings. Linthra ships via F-Droid / GitHub Releases, so
> a sideloaded build is invisible to Android Auto until that toggle is on. See
> [Troubleshooting → "Linthra doesn't appear"](#linthra-doesnt-appear).

## Current status

| Capability | Status |
| --- | --- |
| Listed as an Android Auto **media app** | ✅ (manifest + automotive descriptor; needs "unknown sources" for sideloaded builds - see below) |
| Browsable tree (Songs / Albums / Artists / Playlists / Favorites / Offline / Queue) | ✅ |
| Album / artist grouping in the car | ✅ (derived from the synced catalog, same grouping as the phone) |
| Play a track from the car; queue the rest | ✅ |
| Transport controls (play / pause / next / previous / seek) | ✅ |
| Hardware / steering-wheel / Bluetooth Next / Previous | ✅ (same media session) |
| Lock-screen / notification Next / Previous | ✅ |
| Now-playing **queue / Up Next** on the head unit | ✅ (mirrors the app's queue) |
| Tap a row in the car's Up Next list (skip-to-queue-item) | ✅ |
| Shuffle / repeat from the car | ✅ |
| Now-playing metadata (title / artist / album / artwork) | ✅ (Jellyfin / local / Subsonic / Plex covers; the Subsonic & Plex covers are fetched + cached to a private file so no credential reaches `artUri`) |
| Offline / downloaded section | ✅ (user downloads only - smart pre-cache is not listed) |
| Cast-safe (no duplicate local playback while casting) | ✅ |
| Search from Android Auto | ❌ (not implemented - [follow-up](#known-limitations)) |
| Folder grouping in the car | ❌ (Songs is a flat list; albums/artists are grouped) |
| Recently added / smart mixes in the car | ❌ ([follow-up](#known-limitations)) |
| Custom car screens / content-style hints | ❌ (intentionally - safe browsing only) |

Linthra exposes a **standard `MediaBrowserService` + media session** via the
[`audio_service`](https://pub.dev/packages/audio_service) plugin. There is no
custom car UI and no driving-distraction surface: Android Auto renders the
browse tree and the now-playing card from the media session, which is the safe,
recommended model for a media app.

## How it works (architecture)

- `android/app/src/main/AndroidManifest.xml` declares:
  - the `com.ryanheise.audioservice.AudioService` service with
    `foregroundServiceType="mediaPlayback"`, `android:exported="true"`, and the
    `android.media.browse.MediaBrowserService` intent-filter that Android Auto
    binds to;
  - the `com.ryanheise.audioservice.MediaButtonReceiver` for hardware /
    Bluetooth / Android Auto media-button intents;
  - the `com.google.android.gms.car.application` meta-data pointing at
    `res/xml/automotive_app_desc.xml`, which declares `<uses name="media" />` -
    this is what makes Android Auto treat Linthra as a media app.
- `android/app/.../MainActivity.kt` extends `AudioServiceActivity` (not the
  plain `FlutterActivity`) so the Flutter activity binds to the session.
- `lib/main.dart` calls `connectMediaSession(...)` **before** `runApp(...)`, so
  the handler registers as the app's `main()` runs. When Android Auto starts the
  service cold (app never opened in this process), the same `main()` runs and the
  browse tree is answerable from the persisted catalog/playlists/favourites - it
  does **not** wait for any phone screen to be built.
- `lib/core/services/media_browser_tree.dart` (`MediaBrowserTree`) is **pure
  Dart**: it builds the browse tree from the `MusicLibraryRepository`, a
  `PlaybackState` snapshot, and (when wired) the `PlaylistRepository` /
  `FavoritesRepository` / `DownloadRepository`. No `audio_service` type and no
  widget dependency, so it is fully unit-tested.
- Albums and artists are **derived from the track catalog** (Linthra stores no
  album/artist ids), via the shared grouping in
  `lib/core/catalog/library_grouping.dart` - the **same** grouping the in-app
  Library tabs use, so the car and the phone show identical albums/artists.
  Browsing reads only the local synced catalog; it never calls a remote server
  or mints a stream URL.
- The **Offline** section reads `DownloadRepository.downloadedTrackIds()`, which
  reports only **user-initiated downloads** - smart pre-cached tracks are
  deliberately not marked downloaded, so they never appear here (it mirrors the
  in-app Downloads screen exactly).
- `lib/core/services/linthra_audio_handler.dart` (`LinthraAudioHandler`) is the
  only file that imports `audio_service`. It maps `MediaNode`s to media items,
  forwards transport commands to the single `PlaybackController`, and turns a
  selected item into a `PlaybackController.playTracks(...)` call. It also mirrors
  the controller's queue out as the session's **Up Next** list and maps a tapped
  queue row (`skipToQueueItem`) back onto the controller's history / up-next
  jumps - so the car's queue stays in sync and is navigable without the handler
  ever touching `just_audio` or the cast SDK.

### Transport controls & hardware buttons

The car's Next / Previous / Play / Pause - whether tapped on the head-unit
screen, pressed on the steering wheel, or sent over Bluetooth / a wired headset
- all arrive as the same media-session callbacks (`onSkipToNext`,
`onSkipToPrevious`, `onPlay`, …). audio_service forwards them to
`LinthraAudioHandler`, which calls the matching `PlaybackController` method
(`skipToNext`, `skipToPrevious`, `play`, `pause`, `seek`, `skipToQueueItem`).
There is no separate Android-Auto playback path: the car drives the **same**
controller as the in-app player, so playback, queue, history, shuffle, and
repeat stay consistent however you press a button.

- The handler advertises the transport capabilities it implements (skip,
  skip-to-queue-item, seek, shuffle, repeat) **steadily** in `systemActions`, so
  a head unit that caches the capability set when it connects keeps its
  Next / Previous and queue-row buttons live regardless of where you are in the
  queue.
- While a track change is **opening** the next track, the session reports
  `AudioProcessingState.buffering` - never `loading`. That distinction is not
  cosmetic: `loading` is the one value `audio_service` maps to
  `PlaybackStateCompat.STATE_CONNECTING`, which the platform defines as "this
  session is connecting to a new destination". Android Auto reads it that way -
  it shows its connecting placeholder, drops the progress it was drawing, and
  **stops dispatching transport presses** - so a Next pressed during the change
  was acknowledged by the car and never reached Linthra. Since Linthra enters
  the controller's `loading` state on *every* track change (it publishes it
  while resolving the next track's playable URI, a network round trip on a
  remote source), that window covered most of the time a listener actually
  presses Next, which is what made the car's Next/Previous look unreliable
  (#638). Buffering is also simply the truthful state - the item is being
  prepared - and the session keeps reporting `playing` through the change, so
  the foreground service is held exactly as before. Bluetooth/headset and
  notification buttons never regressed with it: those arrive as media-button
  intents the session dispatches whatever state it is in.
- The **visible** notification / lock-screen buttons are still gated: the
  `skipToPrevious` button only appears once a previous track exists and
  `skipToNext` only while one is queued, so no dead button is ever shown.
- At a queue boundary (Next on the last track, Previous on the first) the action
  is a safe no-op - the queue and the now-playing state are left untouched.
- Previous always steps to the previous track (it does not restart the current
  track first); there is no "double-press to go back" behaviour. The car gets
  the *shared* policy: `LinthraAudioHandler.skipToPrevious` calls
  `PlaybackController.skipToPrevious` and nothing else, so if that policy ever
  changes the car follows it without a second implementation to keep in step.
- One press is one navigation. The controller moves its queue pointer
  synchronously before it awaits anything, so two quick presses advance twice
  and one press can never advance twice.
- The session handler is attached **once per process**
  (`connectMediaSession`). A second attach reuses the live handler rather than
  initialising `audio_service` again, which would leave two handlers mirroring
  into the same session, and a handler that is detached is inert - a command
  still in flight across a reconnect can't drive a controller it no longer
  speaks for.

### Browse tree

```
root
├── Songs      → every catalog track (flat list)
├── Albums     → albums (browsable)
│   └── <album>   → that album's tracks, in track-number order
├── Artists    → artists (browsable)
│   └── <artist>  → that artist's tracks, album by album
├── Playlists  → your playlists (only shown when you have some)
│   └── <playlist> → that playlist's tracks
├── Favorites  → your liked tracks (only shown when you have some)
├── Offline    → your downloaded tracks (only shown when you have some)
└── Queue      → current track + up-next (only populated while something plays)
```

Selecting a track plays it and queues the rest of **the list it was opened
from** (the album's tracks for an album track, the artist's for an artist track,
the playlist's for a playlist track, …) - exactly like tapping a track in that
screen on the phone.
A **Queue** row is the exception: picking it moves to that song within the
current queue, like the car's Up Next list, and the song already playing stays
as it is.

Stable media IDs:

| Node | ID form |
| --- | --- |
| Songs category | `library` |
| Song / library track | `library/<trackId>` |
| Albums category | `albums` |
| An album (container) | `album/<albumId>` |
| Album track | `album/<albumId>/<index>@<uriHash>` |
| Artists category | `artists` |
| An artist (container) | `artist/<artistId>` |
| Artist track | `artist/<artistId>/<index>@<uriHash>` |
| Playlists category | `playlists` |
| A playlist (container) | `playlist/<playlistId>` |
| Playlist track | `playlist/<playlistId>/<index>@<uriHash>` |
| Favorites category | `favorites` |
| Favorite track | `favorite/<index>@<uriHash>` |
| Offline category | `offline` |
| Offline track | `offline/<index>@<uriHash>` |
| Queue category | `queue` |
| Queue item | `queue/<index>/<uriHash>` |
| Empty-state placeholder | `empty` |

`<albumId>` / `<artistId>` are URL-safe, **opaque** grouping ids (a base64url
token, or an `unknown-album` / `unknown-artist` sentinel) - never a name, path,
or token.

`<uriHash>` is the same opaque SHA-256 of the track uri that the Songs leaves
use. The car keeps showing a list after the queue or the list has moved on, so a
row carries the song it listed: picking it plays that song, or nothing once it
has left the list.

- **Songs / Albums / Artists** are always shown (they reflect the catalog). When
  the catalog is empty, opening one shows a friendly placeholder ("Sync your
  library first", "No albums yet", …) instead of a blank screen.
- **Playlists / Favorites / Offline** only appear when you actually have some, so
  the car never shows an empty dead-end. A favourite / playlist / downloaded
  track id that isn't in the on-device catalog yet is skipped (it can't be played
  until synced).

## Security / token notes

Android Auto media items are deliberately **secret-free**:

- A media item's **id** is built only from opaque catalog/track/playlist ids and
  small integer indices - never a Jellyfin/Subsonic access token or an
  authenticated stream URL.
- `Track.uri` is the opaque `jellyfin:<id>` / `subsonic:<id>` scheme (or a local
  file/SAF path), not a stream URL. The **authenticated stream URL is minted
  lazily at play time** by the resolver inside the playback engine, and is never
  stored on a track or handed to the media browser.
- `MediaItem.artUri` (cover art) is only ever a **credential-free, platform-
  loadable** URI: the **token-free** image endpoint for Jellyfin, a **private
  `content://`** for a local embedded cover or a fetched-and-cached
  Subsonic/Plex cover, or `null`. An authenticated cover URL that embeds a
  credential (Subsonic's salt+token `getCoverArt`, or Plex's `X-Plex-Token`
  cover-art URL) is **never** put in `artUri`: Linthra fetches that cover itself
  and hands the session only the resulting private `content://` (see
  [the now-playing artwork note](#known-limitations)), so no credential rides
  along in artwork.
- The diagnostic log (see below) prints only the **category** of a media id
  (e.g. `library`, `album`, `artist`, `playlist`, `favorite`, `offline`) and
  small counts - never a raw id, title, URI, or token.
- Album/artist grouping ids and the cover-art URL never carry a token: browse
  art is the **token-free** `Track.artworkUri` (a public image endpoint, a
  private `file:`, or null). A credential-free reference (e.g. Subsonic's
  `subsonic-cover:<id>`) that hasn't been fetched to a local file is **dropped to
  null** for browse rows rather than handed over unloadable - only the
  now-playing cover is fetched and cached locally.

## Diagnostics / logging

Because Android Auto visibility can't be asserted in CI, the integration logs a
small, secret-free trace under the `Linthra.AndroidAuto` tag. View it while
testing:

```sh
adb logcat | grep Linthra.AndroidAuto
```

You should see, in order:

- `media session attached (Android Auto browser ready)` - `AudioService.init`
  succeeded. If you instead see `media session init failed: <Type>`, the media
  session never attached (so the app won't appear / won't browse) - investigate
  that first.
- `browse: root -> N children` - Android Auto bound and requested the root. If
  you never see a `browse:` line after connecting, Android Auto isn't binding
  (usually the "unknown sources" gate - see troubleshooting).
- `browse: albums -> N children` (or `library`, `artists`, `offline`, …) - a
  category was opened; `N` tells you whether the catalog is populated.
- `play: album-track resolved=true` - a selection resolved to something
  playable. `resolved=false` means a stale id resolved to nothing.

Transport commands are breadcrumbed separately, under the `linthra.stability`
tag:

```sh
adb logcat | grep linthra.stability
```

Those logcat lines are **debug builds only**. In a release build the same
breadcrumbs are still recorded, in the bounded in-memory event log the "Report a
bug" flow can attach - so a listener's report can carry them without a laptop.

- `skip command: next` / `skip command: previous` - a Next/Previous arrived
  through the media session. Android routes the car's on-screen control, a
  steering-wheel or Bluetooth button, a wired headset and the notification all
  through the one session, so the specific transport isn't distinguishable -
  what matters is that the command reached the app at all.
- `play command: media-session` / `pause command: media-session` - the same for
  play/pause.

These are secret-free: a fixed label, never a track, id, URL or token.

## Build / install

```sh
flutter pub get
flutter build apk --debug      # or: flutter build apk --release
adb install -r build/app/outputs/flutter-apk/app-debug.apk
```

Then **open Linthra once on the phone** and (if you use Jellyfin/Navidrome) sign
in and let the library sync. The Android Auto browse tree reads the **persisted**
on-device catalog, so it is empty until the app has synced at least once.

## Testing

### A) Desktop Head Unit (DHU) - no car required

The DHU is Google's official Android Auto emulator and is the fastest way to
verify the browse tree and playback from a desk.

1. Install **Android Auto** on the phone (Play Store) or use a phone with it
   built in.
2. On the phone: open Android Auto settings → tap the **version** ~10 times to
   unlock **Developer mode** → in the overflow menu enable **Add unknown
   sources** (required so a sideloaded Linthra is listed) and **Start head unit
   server**.
3. On the computer: install the **Desktop Head Unit** from the Android SDK
   (`Android SDK → extras → Android Auto Desktop Head Unit emulator`, binary at
   `$ANDROID_SDK/extras/google/auto/desktop-head-unit`).
4. Connect the phone by USB, enable USB debugging, then run:
   ```sh
   adb forward tcp:5277 tcp:5277
   $ANDROID_SDK/extras/google/auto/desktop-head-unit
   ```
5. In the DHU, open the **media app launcher** and confirm **Linthra** is listed.
   Open it, browse **Songs / Albums / Artists** (and **Playlists / Favorites /
   Offline** if you have any), play a track, and test the transport controls.

Reference: <https://developer.android.com/training/cars/testing/dhu>

### B) Real car / head unit

Use the [manual checklist](#manual-checklist) below. You still need Developer
mode → **Add unknown sources** enabled for a sideloaded build. If you only have
five minutes, run the
[track navigation smoke test](#track-navigation-smoke-test) instead - it is the
one that catches a broken Next/Previous.

## Manual checklist

1. Build and install the debug or release APK (see [Build / install](#build--install)).
2. **Open Linthra once on the phone.**
3. Sign in / sync Jellyfin or Navidrome if you use one (so the catalog persists);
   download a couple of tracks for offline if you want to test the Offline row.
4. Enable Android Auto **Developer mode → Add unknown sources** (sideloaded builds).
5. Connect the phone to Android Auto (USB or wireless) - or start the DHU.
6. Open the Android Auto **app launcher / media list** and confirm **Linthra
   appears**; open it.
7. Browse **Songs** and play a track - confirm it starts and the rest of the list
   becomes up-next.
8. Browse **Albums**, open an album, play a track - confirm the queue is that
   album, in track order.
9. Browse **Artists**, open an artist, play a track - confirm the queue is that
   artist's tracks.
10. Browse **Playlists**, open a playlist, play a track (if you have any).
11. Browse **Favorites** and play a track (if you have any liked tracks).
12. Browse **Offline** and play a downloaded track (if you have any) - confirm it
    plays (ideally with the phone offline, to prove no network is needed).
13. Press the car / head-unit **Next** / **Previous** - confirm Linthra skips
    correctly (Previous steps back; it does not restart the current track
    first). The [track navigation smoke test](#track-navigation-smoke-test)
    below covers this properly; run it on anything that touches the media
    session, the playback controller, or the queue.
14. Open the car's **Up Next** list and tap a row - confirm playback jumps to it.
15. Test **shuffle / repeat** and **Play / Pause** - confirm both stay in sync.
16. **Lock the phone screen** and press car **Next** - confirm music keeps
    playing and skips correctly (no drop-out during the track change).
17. Reopen Linthra on the phone - confirm it shows the **correct current track**
    and **no duplicate playback**.
18. With a **Cast** session active, select a track (and press Next) from Android
    Auto and confirm **no duplicate audio starts on the phone** (it follows the
    receiver).
19. On the car screen, confirm **no private server URL, token, or file path** is
    ever shown (only titles, artists, albums).
20. Skim `adb logcat | grep Linthra.AndroidAuto` - confirm **no tokens or
    authenticated stream URLs** appear (only category labels and counts).

## Track navigation smoke test

The short run to make on any build that touches the media session, playback
controller, or queue. It is the check that would have caught #638, where the
car's Next/Previous stopped reliably changing the song in v0.2.6.

Takes about five minutes on a real head unit or the DHU.

**Setup.** Install the build, open Linthra once on the phone, and start an album
or playlist with **at least 3 tracks**. Leave a `adb logcat | grep -E
"Linthra.AndroidAuto|linthra.stability"` running if you can - it is what turns a
"nothing happened" into a diagnosis.

| # | Do this | Expect |
| - | ------- | ------ |
| 1 | Connect Android Auto and open Linthra's now-playing screen. | The current track, its artist/album, artwork, and a **running progress bar**. |
| 2 | Press **Next** once. | Exactly **one** track forward. Title, artist, artwork and progress all follow within a second or so. |
| 3 | Press **Next** three more times, roughly one press per second. | Three tracks forward - not two, not five. Every press lands even though each one starts a new track opening. |
| 4 | Press **Previous** twice. | Two tracks back. Previous steps back; it does **not** restart the current track first. |
| 5 | Pause, then press **Next**. | The track changes while still paused, and the card updates. It does not start playing on its own. |
| 6 | Lock the phone, press **Next** on the head unit. | Music keeps playing and skips cleanly, with no drop-out across the change. |
| 7 | Go to the **first** track and press **Previous**; go to the **last** and press **Next**. | Both are quiet no-ops. Nothing restarts, nothing jumps to the other end of the queue, and the buttons stay live. |
| 8 | Turn **shuffle** on, press Next a few times; then **repeat-all**, then **repeat-one**. | Navigation follows the same order the phone shows. Repeat/shuffle state stays in sync between the car and the app. |
| 9 | Disconnect Android Auto, wait a few seconds, reconnect, press **Next**. | One track forward. Not two - a reconnect must not leave a second handler taking the same press. |
| 10 | Disconnect Android Auto. Start playback from the phone, **then** connect. Press **Next**. | One track forward, with the session showing the track that was already playing. |
| 11 | Open the car's **Up Next** list and tap a row. | Playback jumps to that row and the highlight moves to it. |
| 12 | Back on the phone: use the **notification** Next/Previous, then a **Bluetooth/headset** button. | Both still work, and the car stays in sync with them. |
| 13 | Reopen Linthra on the phone. | It shows the track the car ended on, and there is no second, duplicate playback. |

**Reading the log when a press seems to do nothing.** Every navigation command
that reaches the app records a `skip command: next` / `skip command: previous`
breadcrumb. That is what separates the two very different causes:

- **No breadcrumb** - the press never reached Linthra. The head unit swallowed
  it, which is the #638 shape: check that the session is not sitting in
  `STATE_CONNECTING` (i.e. that a track change reports *buffering*, not
  *loading*).
- **A breadcrumb, but no track change** - the command arrived and was a
  legitimate no-op: you are at a queue boundary, or the queue holds one track.

## Troubleshooting

### Linthra doesn't appear

1. **Enable "unknown sources" (most common fix).** Android Auto only lists
   Play-Store media apps unless you turn on Developer mode → **Add unknown
   sources**. Linthra is sideloaded (F-Droid / GitHub Releases), so this is
   required. Steps: Android Auto settings → tap **Version** ~10× → overflow menu
   → **Developer settings** → enable **Add unknown sources** → fully restart
   Android Auto (or reconnect).
2. **Open Linthra once on the phone** after installing, so the app and its media
   service have run at least once.
3. **Confirm the session attached:** `adb logcat | grep Linthra.AndroidAuto`
   should show `media session attached`. If it shows `media session init
   failed`, the media session isn't starting - that's the blocker.
4. **Re-install and reconnect.** Android Auto caches its media-app list; toggling
   the connection or restarting Android Auto refreshes it.

### A section is empty

- The browse tree reads the **persisted** catalog. Open Linthra on the phone and
  let it scan a local folder and/or sync your Jellyfin/Navidrome library first.
  Until then, **Songs / Albums / Artists** show a friendly placeholder ("Sync
  your library first", "No albums yet", …) rather than a blank screen.
- `Playlists` / `Favorites` / `Offline` only show at the root when you have some;
  a favourite / playlist / downloaded track that hasn't been synced to the
  on-device catalog is skipped.
- **Offline** lists only **user-downloaded** tracks. Smart pre-cached tracks are
  not counted as downloads, so they don't appear here - download a track from the
  app to see it in the car.
- Check `adb logcat | grep Linthra.AndroidAuto` for `browse: albums -> 0
  children` - that confirms the bind works but the catalog is empty.

### Playback controls don't work

- Confirm `play: <category> resolved=true` appears in the log when you tap a
  track. `resolved=false` means a stale id resolved to nothing (re-open the
  category to refresh).
- On Android 13+, the media notification (and some controls) require the
  `POST_NOTIFICATIONS` runtime permission - grant it when prompted on first
  launch, or in system app settings.

### Next / Previous doesn't change the song

Work it in this order - the first step tells you which half of the path is at
fault, and they need completely different fixes.

1. **Did the command reach the app?** On a debug build,
   `adb logcat | grep linthra.stability` and press Next; a `skip command: next`
   line means it did. On a release build, ask for the same breadcrumbs through
   "Report a bug" with recent app events included.
2. **No line at all** - the head unit never dispatched the press. That is the
   #638 failure: the session was reporting `PlaybackStateCompat.STATE_CONNECTING`
   (from `AudioProcessingState.loading`) for the whole of every track change,
   and Android Auto suspends its transport row in that state. A track change
   must report *buffering*. The notification and Bluetooth buttons keep working
   while this is broken, because a media-button intent is dispatched whatever
   state the session is in - so "the car is broken but my headphones aren't" is
   the signature, not a coincidence.
3. **A line, but no track change** - the command arrived and the controller made
   it a no-op. Check where you are in the queue: Next on the last track and
   Previous on the first are deliberate no-ops, and a one-track queue has
   nowhere to go. Next does not wrap even with repeat-all on; only auto-advance
   at the end of a track does.
4. **Two track changes for one press** - something attached the session twice.
   `connectMediaSession` attaches once per process and logs
   `media session already attached (reusing the live handler)` if it is asked
   again; a second `AudioService.init` would leave two handlers mirroring into
   one session.

### Playback doesn't start by itself when the car reconnects

With Android Auto's automatic playback on, the car should resume the restored
song on reconnect (#1116). If it doesn't, reconnect, wait a few seconds, then
open **Report a bug** on the phone with recent app events included and look at
the `session:` lines. They are kept in memory only and leave the phone only if
you copy or share the report.

- `session: attached` near the top means the car started a fresh Linthra
  engine (cold path). Without it the app was already running.
- `session: recent: 1 item(s)` means the car asked for the resume item and got
  the restored song. `0 item(s)` means nothing was loaded to offer.
- `play: forwarded, paused` then `play: 3s later playing` is a resume that
  worked. `3s later paused` means Play reached the player but it didn't start
  (look for an `audio-focus:` line around it).
- `play: held ...ms for restore` and `play: dropped for a newer command` show a
  Play that waited for startup restore or lost to a Pause/Stop.
- `click: media, session playing|paused` is a media key; it toggles, so a key
  sent while the session reported playing pauses instead.
- `prepare...`, `play from search...` or `play from uri...` lines ending in
  `not handled` mean the car sent a request Linthra doesn't act on yet.
- No `session:` line at all after the reconnect means the request never reached
  the Dart side. On a cable, `adb logcat | grep -i "flutterEngine warmed up"`
  shows whether the media service was recreated on connect.

### Cast vs Android Auto

- When a **Cast** session is active, Android Auto's transport and track
  selection are routed to the **single `PlaybackController`**, which has
  suspended the local engine for the duration of the cast session. So selecting
  a track or pressing play from the car updates the queue and the **cast
  receiver** plays it - the phone does **not** start a second, duplicate stream.
- Ending the cast session returns playback to the phone **paused** at the
  receiver's last position, so nothing surprise-starts.

## Known limitations

- **Sideloaded builds need "unknown sources"** (see above) - a device setting,
  not something Linthra can change.
- **Search from Android Auto is not implemented** (voice "play …" and the car's
  search box). It's a planned follow-up: the browse leaves already have stable,
  resolvable ids, so search can return them without new playback plumbing.
- **No folder grouping** and **no "Recently added" / smart-mixes** rows in the
  car yet (both are deliberate follow-ups to keep this change focused and the car
  tree simple). Songs is a flat list; Albums and Artists are grouped.
- **Large libraries are not paged**: the browse tree reads the whole synced
  catalog into memory and groups it per request. This is local-only (it never
  calls a server), but a very large catalog builds a long list. Paging via the
  `MediaBrowser` page options is a follow-up.
- **Artists open a flat track list** (album by album), not a list of album
  sub-folders. Selecting a track queues the whole artist; album sub-folders under
  an artist are a possible follow-up.
- The now-playing **Up Next** list mirrors the app's queue and you can tap a row
  to jump to it, but you **can't reorder or remove** queue items from the car
  (do that in the app). The browsable **Queue** category is likewise read + jump.
- **Previous** always steps to the previous track; there's no restart-then-go-back
  (single vs. double press) behaviour some apps use.
- Next on the last track / Previous on the first is a **no-op**; Next does not
  wrap to the start even with repeat-all on (only auto-advance at end-of-track
  wraps).
- The car experience is **basic browsing**, not a custom/polished car UI (no
  tabs, content-style hints, lyrics, or now-playing artwork tuning).
- Lock-screen / now-playing artwork covers Jellyfin (its token-free image URL),
  local embedded covers (extracted during the scan into a private `file:`),
  Subsonic/Navidrome, and Plex. A credentialed cover URL (Subsonic's salt+token
  `getCoverArt`, or Plex's `X-Plex-Token` cover-art URL) can't be handed to the
  session as a URL; Linthra instead:
  1. fetches the cover itself (Subsonic **server-downscaled** via its `size`
     param; Plex as the stored thumb) and caches the bytes to a private file,
     keyed by a hash of the credential-free reference (`subsonic-cover:` /
     `plex-thumb:`) - never the URL;
  2. **pre-warms** the now-playing + next few covers off the playback path
     (now-playing first, retrying a transient miss on the next queue change), so a
     cover is cached before its track reaches the now-playing card; if it lands
     *after* the card was published art-less, a `coverReady` event re-publishes
     the now-playing item at once (gated by the change check, so it never
     double-pushes or loops) instead of waiting for the next playback tick;
  3. hands the session a credential-free **`content://` URI** for the cover via a
     `FileProvider` (`MediaArtworkFileProvider`, authority
     `…linthra.mediaartwork`, serving only the hashed-filename cover cache -
     `res/xml/media_artwork_paths.xml`). The session loads `MediaItem.artUri` in
     its **own process**, which can read a `content://` URI (and `audio_service`
     also decodes it in-process) but **not** an app-private `file:` path. The
     embedded album-art bitmap is also downscaled (`artDownscaleWidth/Height`) so
     it survives delivery to the car.
  4. **grants the media consumers read access** to each cover URI. The provider
     is `exported="false"`, so Android Auto / SystemUI (lock screen) / Bluetooth
     would otherwise get a permission denial reading the URI from their own
     processes. `MediaArtworkFileProvider` overrides `openFile` to
     `grantUriPermission(<consumer>, uri, FLAG_GRANT_READ_URI_PERMISSION)` for
     those well-known media hosts whenever Linthra itself opens a cover - which
     `audio_service` does at metadata-publish time, just before the same URI is
     delivered to the consumers, so the **read** grant is already in place when
     they read it. Read-only, per-URI, best-effort, and never write.
  - **Why this path:** earlier attempts set `artUri` to a private `file:`, then a
    `content://` with no grant. Real head-unit tests showed the `file:`/no-grant
    paths fixed playback smoothness (downscale + pre-warm + a synchronous handler)
    but the cover stayed blank, because Android Auto loads the art URI in its own
    process and can't read an app-private `file:` (nor an *ungranted*
    `content://`) - Jellyfin's `http` cover works precisely because Android Auto
    can fetch it. The granted `content://` gives Android Auto a readable cover
    without ever exposing a credential. **Still pending real-car confirmation.**
  - **Privacy:** the `content://` path is `…/media_artwork/<sha256>.img` - no
    username, password, token, salt, server URL, or auth query, anywhere in the
    URI, the filename, the metadata, logs, or the DB. A failed/slow fetch leaves
    the card art-less and never blocks playback.
  - The car **browse-tree** thumbnail for a private-`file:` cover (a local
    embedded cover) may not be readable by the car's own process, so a Jellyfin
    server cover remains the most reliable browse thumbnail; this is a known
    limitation, not a regression.
- No MPRIS (Linux desktop media keys) yet.
