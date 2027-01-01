# Manual Android QA checklist

Linthra's automated suite (`flutter test`) covers the logic seams - controllers,
repositories, resolvers, the cache policy, the media-browser tree, cast routing.
What it **can't** cover is the real device: the audio engine, the platform media
session, Chromecast on a LAN, Android Auto in a car/head-unit, and the SAF file
picker. This checklist is the human pass before cutting a sideloadable alpha.

Run it on a physical Android phone (not just an emulator) against a real Jellyfin
server and, where possible, a real Chromecast and an Android Auto head-unit (or
the Desktop Head Unit / Android Auto "developer" phone mode).

Legend: ☑ = verified on a real device for the current alpha · ☐ = re-verify each release.

---

## 0. Build & install

- ☐ `flutter build apk --debug` (or the release-signed APK) installs and launches.
- ☐ App icon and name (`Linthra`) appear correctly in the launcher.
- ☐ **App icon switching** (Settings ▸ Appearance ▸ App icon & branding): each
  variant updates the real launcher icon; the app still opens from the launcher,
  still shows in Android Auto, and playback/notification stays uninterrupted
  during the switch; the choice survives a restart; switching back to Classic
  works. Full list in
  [docs/features/app-icon-branding.md](../features/app-icon-branding.md#manual-qa-checklist-android).
- ☐ Settings ▸ About shows the **same** version as the installed build and the
  GitHub release tag (guarded by `app_info_version_test.dart`, but eyeball it).

## 1. Startup / lifecycle

- ☐ Cold start lands on the Library with no crash and no flash of error.
- ☐ Background the app during playback, return - playback continues, position is
  correct, the controller/engine were **not** recreated (audio doesn't restart).
- ☐ Kill the app from recents and reopen - it relaunches cleanly. *(Known
  limitation: the play queue/position is not restored across a kill - see
  "Known limitations".)*
- ☐ Returning to the foreground while casting re-syncs the shown position and
  never starts a second local stream.
- ☐ Screen-off / lock-screen playback survives a 5-minute screen-off for local,
  streaming, cached, and cast playback. See the dedicated checklist and battery
  troubleshooting in [background-playback.md](../features/background-playback.md).

## 2. Library

- ☑ Local tracks appear after picking a folder (SAF) and a sync.
- ☑ Jellyfin tracks appear automatically after sign-in (no manual Sync needed).
- ☐ While that first sync runs, the empty Library shows "Your Jellyfin library
  is syncing" rather than the folder-pick prompt.
- ☐ Alphabet fast-scroller jumps to the right section and does not overlap rows
  or the overflow menu (narrow phones included).
- ☐ Each Songs sort order reorders the list, tapping a song queues the list in
  that order, and the order survives a restart.
- ☐ Row overflow menu (download / add to playlist / favorite / delete) works.
- ☐ Long titles/artists/albums ellipsize - no layout overflow on a narrow phone.
- ☐ Empty library shows the friendly empty state (not a spinner forever).
- ☐ A failed scan / sync shows a friendly, **token-free** error (no paths/SQL).

## 3. Playback

- ☑ Local file playback (play, pause, resume).
- ☑ Jellyfin direct streaming (first tap after launch streams without needing a
  prior download).
- ☐ Cached Jellyfin playback (download a track, go offline, it plays from cache).
- ☐ Switching tracks (tap another track replaces the queue from that point).
- ☐ Seek via the progress bar; position updates smoothly.
- ☑ Next / Previous (Previous restarts/steps back correctly).
- ☑ Shuffle on/off (current track keeps playing; up-next reorders).
- ☑ Repeat off → all → one (one loops without re-minting a stream each loop).
- ☐ Queue sheet (Now Playing → Queue) shows history, current, and live up-next;
  Clear empties up-next + history but keeps the current track playing.
- ☐ Play next / Add to queue (song ⋮ menu in Songs, Album, Artist, Playlist,
  Search) land in the right place and never restart the current track.
- ☐ Reorder an up-next track by its handle; remove one with ✕ (library + offline
  copy stay intact); tap an up-next/history row to jump there.
- ☐ Save queue as playlist creates a local playlist with the queue's songs.
- ☐ While casting, queue edits and "play now" never start audio on the phone.
- ☑ Mini-player shows on every tab, collapses when nothing is loaded, opens Now
  Playing on tap.
- ☑ Now Playing: artwork, metadata, source badge / casting indicator, controls.
- ☑ Background playback continues with the screen off.
- ☐ Media notification shows correct metadata + controls; lock-screen controls
  work; notification clears on stop.
- ☐ A failed stream shows a friendly error on Now Playing (not a raw exception).
- ☐ A **WebDAV / NAS** song: play, seek near the end and back, pause for more than ten
  minutes and go on, skip through several, switch Wi-Fi off and on while it plays.
  With the screen off too. Signing out stops it.
- ☐ A **WebDAV / NAS** FLAC on a connection slower than it (a phone limited to
  300 kbps): a few waits instead of one every few seconds, and none after it was
  paused for as long as the song lasts. The next song starts at once then.
- ☐ **Equalizer** (Settings, Music & playback): with a loud song, each preset can
  be heard, on the speaker, wired and over Bluetooth. No crackling with every
  band at +12 dB, no jump in volume or gap while a band is dragged.
- ☐ The equalizer still plays after the next song, a restart of the app, and in
  Android Auto when the app wasn't open before. Turned off, it changes nothing.
- ☐ With **Normalize volume** on as well, songs stay as even as without it.
- ☐ A phone with its own sound effects (Samsung, Xiaomi) or another equalizer app
  running: Linthra plays, and says so if it can't use the equalizer.
- ☐ Cast with the equalizer on: the device plays the song unchanged, and the
  equalizer is back on the phone after disconnecting.
- ☐ Linux, installed and as Flatpak: **Crossfade** at 5 s with a playlist, on
  PipeWire. Each song fades into the next with no click, hole or double start.
  Pause, skip and seek during a fade leave only one song. An album in order plays
  without fades.
- ☐ Linux, installed and as Flatpak: presets, dragging and fast on/off while a
  song plays, on PipeWire. Never any noise.

## 3a. Bluetooth, wired & LE audio

Linthra drives all of this through the **standard Android `MediaSession` + audio
focus** (`audio_service` + `just_audio`) - there is no custom Bluetooth code (see
[Audit - Bluetooth, Bluetooth LE / modern-Android compatibility, and CPU efficiency](../audits/bluetooth-and-cpu.md)). CI can't exercise a
real radio/headset/car, so verify on a device. Test what you have; mark the rest
N/A.

**Outputs - play/pause/next/previous/stop from the device's own buttons:**

- ☐ **Wired / no Bluetooth** (phone speaker or wired headset): play, pause, next,
  previous, stop all work; the wired in-line remote (if any) drives playback.
- ☐ **Classic Bluetooth headphones** (A2DP/AVRCP): connect, play; the headset's
  play/pause/next/previous work; track metadata (title/artist/album) shows on a
  headset/watch display that renders it.
- ☐ **Output device** (Settings, Music & playback, Audio): with headphones
  connected, the speaker can be chosen and back, mid-song. Unplug the chosen
  one: the music pauses or goes on elsewhere, never both outputs at once. Plug
  it back in: it is used again. A call and a notification go where they did.
- ☐ **USB DAC**: it is listed by its name, plays, and survives unplugging
  mid-song. Note what rate its display shows, if it has one.
- ☐ **Decoders** (Advanced audio): MP3, AAC, FLAC and Opus play with each choice.
- ☐ **Android Auto** with "System default": the music plays in the car.
- ☐ **Bluetooth speaker**: audio routes to the speaker; transport buttons (if the
  speaker has them) work.
- ☐ **Bluetooth car audio** *(if available)*: audio routes to the car; the head
  unit's Play/Pause/Next/Previous and steering-wheel buttons work; the car display
  shows title/artist/album (and artwork for Jellyfin tracks).
- ☐ **LE Audio device** *(if available, Android 13+/14+)*: pairs and plays as a
  media output; transport controls work the same as classic Bluetooth. (No
  LE-specific code - confirming standard routing is enough.)

**Metadata:**

- ☐ Title, artist, and album appear on the device/car where it renders them;
  **artwork** appears for Jellyfin tracks (token-free image URL) and is simply
  absent for local/Subsonic tracks (not a failure).
- ☐ Skipping a track updates the device's metadata to the new track (no stale
  title lingering).

**Disconnect / reconnect:**

- ☐ **Disconnect while playing** (turn the headset off / walk out of range):
  playback **pauses** (it must **not** keep blasting from the phone speaker) and the
  app does **not** crash.
- ☐ **Reconnect while paused**: reconnecting does **not** auto-start playback; the
  queue/current track/position are unchanged; pressing play resumes the same track.
- ☐ A phone call (or another media app) **pauses/ducks** Linthra and it resumes
  afterwards only if it was playing - it never double-starts.

**Lock screen / notification / Android Auto:**

- ☐ **Lock-screen controls** (play/pause/next/previous/seek) work; metadata +
  artwork show.
- ☐ **Notification controls** work; the notification clears on stop; Previous is
  hidden with no history and Next is hidden with nothing queued (no dead buttons).
- ☐ **Android Auto** *(if available)* - see §5 for the full pass; in particular
  confirm Bluetooth/steering-wheel Next/Previous reach the same session.

**Long-idle CPU / wake-ups** (the battery-relevant part - pairs with the cast
check in §4 #14b):

- ☐ **Screen-off playback ≥ 30 min** over Bluetooth (and again wired): music keeps
  playing without dropouts; afterwards *Settings → Battery → Linthra* (or
  `adb shell dumpsys batterystats`) shows CPU in line with audio decoding, with no
  excess background wake-ups.
- ☐ **Paused ≥ 30 min** (Bluetooth connected, screen off): Linthra's background CPU
  is **negligible** - confirming the position flush stopped on pause and nothing
  polls while idle. This is the key "no unnecessary polling/wake-ups" check.
- ☐ **Screen-off playback with a Jellyfin server configured**: on the server's
  own access log (or a proxy log), Linthra makes **no** availability probes
  while the app is off screen - only the playback reports for a streamed track.
  Returning to the app probes once, immediately, and the library is intact
  either way. This is the visibility gate from issue #344.

## 3b. Server playback reporting (Now Playing on your server)

While a remote track plays, Linthra reports its playback to the server that
owns it - Plex timelines, Jellyfin play sessions, Subsonic/Navidrome
now-playing + scrobble. Reporting is best-effort: it must never affect
playback.

- ☐ Play a **Plex** track: the PMS dashboard shows Linthra under Now Playing;
  pause/resume update the entry; stop/skip clears it (unchanged from before).
- ☐ Play a **Jellyfin** track: the server dashboard shows Linthra as an active
  session with the playing item; pause shows paused; position advances on the
  ~10 s heartbeat; stop/skip clears the session.
- ☐ Play a **Navidrome (or other Subsonic)** track: the server's activity /
  `getNowPlaying` shows Linthra as the client; letting the track run past
  half (or 4 minutes) bumps its play count when it ends; skipping early does
  **not** count a play.
- ☐ Play a **local** track: no server traffic, nothing appears on any
  dashboard.
- ☐ Pause / resume / skip / stop across providers (including a queue mixing
  providers): each server only ever shows its own track, and the outgoing
  track's session closes on a cross-provider skip.
- ☐ Reporting failure is invisible: play a remote track, then cut the server
  off (stop the server or drop the tunnel) - playback of the already-started
  stream continues, pause/skip/stop still work, and no error surfaces. No log
  line contains a token (`adb logcat | grep -i linthra` spot-check).

## 4. Cast / Chromecast

This needs a **real Chromecast** on the same Wi-Fi as a real phone: the automated
tests only have a made-up one. Do the pass with a current device, with an older
one (before 2016, which proves itself with other certificates), and with an
Android TV or a TV with Cast built in.

The pass, with a queue of a few **Jellyfin** tracks, then again with
**Navidrome/Subsonic**:

1. ☐ Start a track, let it play for a minute, and open the cast sheet. The
   device **appears** (on Android 17, after allowing nearby devices).
2. ☐ **Connect**. The music goes on **on the device from where the phone was**,
   and the phone goes quiet: no double sound, no jump to the start.
3. ☐ A TV or display plays it and shows **nothing about the song**, only the
   length and "Default Media Receiver"
   ([expected](../features/cast.md#receiver-app-name--logo-branding)). Turn on
   **Show the song on the device** and skip: title, artist, album and cover
   appear. Turn it off and skip: they are gone again.
4. ☐ **Pause, play, seek** from the phone. The phone's seek bar follows.
5. ☐ **Skip** forward and back, also several times fast. The device plays the
   one it stopped on.
6. ☐ Let a track **play to its end**: the next one starts by itself. With repeat
   one, the same one does.
7. ☐ **Volume and mute** in the sheet move the device's own, and follow it when
   it is changed on the device.
8. ☐ **Screen off for 10 minutes while playing**: the music doesn't stop, not at
   track changes either. Back in the app, track and position are right.
9. ☐ **Disconnect**: the phone is at the device's last position, **paused**.
10. ☐ Connect again: the device is recognised without a question.
    Then play a song from a WebDAV server: it plays and seeks there too, and one
    in WMA says that it can't be cast.
11. ☐ In `adb logcat | grep -iE "api_key|AccessToken|Bearer|[?&](t|s|p)="` and in
    a diagnostics report, **no token and no authenticated address**.

When something goes wrong:

- ☐ **Pull the device's plug** while it plays: within half a minute the phone
  says so and is at the last position, paused.
- ☐ **Turn the phone's Wi-Fi off** while casting: same.
- ☐ **Cast something else** to the device from another app: Linthra lets go and
  says so. It doesn't fight for the device.
- ☐ **Stop it by voice** or with the TV remote, then press play in Linthra.
- ☐ **Pause with the screen off for 10 minutes**, then press play. If the
  session was lost, the phone says so and plays from there. Battery use in the
  meantime is negligible.
- ☐ Open the sheet with a **file on the phone** playing and connect: it says
  that files on the phone can't be cast, and the phone keeps playing.
- ☐ **Cancel** while connecting: nothing happens on the device, and the phone
  keeps playing.
- ☐ **Forget this device**, then connect again.

What only real devices can answer:

- ☐ A **speaker group** and a **stereo pair** play. The phone serves the music
  only to the address it is connected to, so this shows whether another member
  asks for it.
- ☐ A device with **both Ethernet and Wi-Fi** plays.
- ☐ **Pause for more than 5 minutes** with the screen on, then play: the music
  goes on. The phone lets go of a download nobody reads for that long, and the
  device has to ask for the rest.
- ☐ **Seek to near the end** of a long FLAC, and back.
- ☐ A tagged **MP3, FLAC, Opus and M4A** each play from the start, with a cover
  inside the file: the relay blanks it on the way.
- ☐ A track the server **converts** while it streams plays, and covers of every
  server show up.
- ☐ With the server behind a **reverse proxy** and HTTPS, both play.

## 5. Android Auto

- ☑ App appears in Android Auto after enabling "Unknown sources" in Android
  Auto developer settings.
- ☑ Browse tree is not empty (Library + Queue always present).
- ☐ Library node lists tracks; selecting one plays it.
- ☐ Queue node reflects the live queue.
- ☐ Playlists / Favorites nodes appear only when the user has some, and play.
- ☐ Play / pause / next / previous from the car controls work.
- ☐ **No token leaks**: with `adb logcat | grep Linthra.AndroidAuto`, only
  category labels + counts are logged - never a track id, URI, or token. Media
  ids/extras carry no token.
- ☐ No duplicate local playback if a Cast session is active.

## 6. Downloads / offline cache

- ☐ Manual download of a Jellyfin track shows progress, then "Downloaded".
- ☐ **Cancel mid-download** removes it and leaves no file (does not reappear as
  "Downloaded"). *(Regression-fixed this release.)*
- ☐ Remove offline copy deletes the managed file and updates usage.
- ☐ Cache limit: lots of downloads stay under the configured limit; a single
  track larger than the limit is refused with a friendly message.
- ☐ Cache usage display ("used of max") is plausible.
- ☐ "Keep offline" (pin) survives "Clear unpinned"; "Clear all" removes pinned
  too (after confirmation).
- ☐ Clear cache while a download is in flight leaves nothing resurrected.
  *(Regression-fixed this release.)*
- ☐ **Local source files are never deleted** by any cache action.
- ☐ Tokens / authenticated URLs never appear in the downloads UI or progress.
- ☐ **Wi-Fi only by default**: with **Allow mobile data** off, a download on
  mobile data is queued with a friendly "limited to Wi-Fi" message.
- ☐ Enabling **Allow mobile data** shows the confirmation dialog; allowing it
  lets the same download run over mobile data; cancelling leaves it off.
- ☐ The toggle persists across restart and stays in sync between the Downloads
  tab and **Settings → Downloads & network**.
- ☐ With mobile data allowed, the **cache size limit still applies** over LTE.

### Album / playlist "Download all"

- ☐ An album with server tracks shows the **download** action in its app bar; an
  all-local album does not.
- ☐ A playlist's menu offers **Download all** on the same rule.
- ☐ The confirmation names the exact number of songs, and **Cancel downloads
  nothing**.
- ☐ Confirming downloads every song; the **Downloads** screen shows the batch
  ("Downloading <name>: N of M") with per-track rows below it.
- ☐ **Stop** ends the batch. Songs already downloaded stay downloaded, and
  nothing is deleted.
- ☐ Running it again on the same album re-downloads nothing and says everything
  is already offline.
- ☐ On mobile data with **Allow mobile data** off, the whole album is queued
  with the same friendly "limited to Wi-Fi" message.
- ☐ With a small cache limit, the batch stops with the "not enough cache space"
  message instead of evicting pinned tracks.
- ☐ In a playlist mixing server and on-device songs, only the server ones are
  counted in the confirmation and only they appear in Downloads.
- ☐ Starting a second "Download all" while one runs is refused with a message.

## 7. Smart pre-cache

- ☐ Disabled: nothing is pre-fetched as playback advances.
- ☐ Enabled: only the next small window (1/3/5/10) is warmed; not the whole
  library.
- ☐ Respects shuffle order and stays quiet under repeat-one.
- ☐ Respects the cache limit and the "Allow mobile data" setting.
- ☐ Never blocks or stutters what's playing.

## 7a. Remote prebuffer (in-memory stream-URL warming)

The remote playback cache warms the current + next remote stream URL into memory
so skips start faster (see [remote-playback-cache.md](remote-playback-cache.md)).
It is **not** the offline cache - no audio bytes and no stream URLs are written
to disk. A durable, credential-free **index** (`remote_cache/index.json`) does
persist *which* tracks were prepared (opaque key + timestamps only), so the
cache's knowledge survives a restart; it never holds a URL or token.

- ☐ Play a **Jellyfin** track; let it settle, then skip to the next - the next
  track starts quickly (no fresh buffering spinner before it begins).
- ☐ **Skip Jellyfin tracks quickly** (several in a row) - no crash, no audible
  stall on the track that finally lands, no doubled playback.
- ☐ Play a **Plex** track, then skip - same fast start (Plex benefits most: its
  resolution is a two-step metadata lookup).
- ☐ **Skip Plex tracks quickly** - stable.
- ☐ Play a **Subsonic/Navidrome** track, then skip - fast start.
- ☐ **Skip Subsonic/Navidrome tracks quickly** - stable.
- ☐ On Navidrome, Jellyfin and Plex, set **Streaming quality** to **Data Saver**
  and play a FLAC: it starts, seeks forward and back, and rolls into the next
  song. Plex converts to AAC, which was never tried on a real server.
- ☐ On Linux over a slow connection, let a song end: the next one starts within a
  second.
- ☐ On **Automatic** over a slow mobile connection, scroll through a page of
  albums while a song streams: the song doesn't stop, and covers come one by one.
- ☐ The same on **Automatic** over a slow mobile connection, with a few seconds
  in airplane mode halfway: it picks up where it was.
- ☐ Play a **local file** and skip between local tracks - unaffected; local
  playback never uses the remote cache.
- ☐ Background / app-switch during remote playback, then return - playback
  continues; the controller/engine were not recreated.
- ☐ Lock-screen playback of a remote track behaves normally.
- ☐ Let a track sit paused past the warm TTL (~2 min) then resume/skip - it
  resolves a **fresh** URL (no failure from a stale/expired stream URL).
- ☐ Pull the network briefly during a skip - the skip may buffer, but playback
  never **fails because of** prebuffering, and recovers when the network returns.
- ☐ `adb logcat` during all of the above shows **no token / api_key / stream URL**
  from the prebuffer path (see §12).
- ☐ Play a remote track, then fully **kill and relaunch** the app - playback
  still works and the first remote play resolves a **fresh** URL (the index never
  replays a stored one, because it stores none).
- ☐ Pull the on-device manifest and confirm it is credential-free:
  `adb exec-out run-as io.github.thezupzup.linthra cat files/remote_cache/index.json`
  - it lists only opaque keys (`jellyfin:…` / `subsonic:…` / `plex:…`) and
  timestamps; **no token, api_key, stream URL, or artwork URL**.
- ☐ Play only **local** files across a restart - no `remote_cache/index.json` is
  created for them (local/`content://` tracks never touch the remote cache).
- ☐ With two remote providers connected (e.g. Jellyfin + Plex), play a few
  tracks from each, then **disconnect one** (Settings → that provider →
  disconnect / sign out). The manifest keeps the *other* provider's keys and
  drops the disconnected one's - `cat files/remote_cache/index.json` shows no
  `jellyfin:`/`subsonic:`/`plex:` keys for the provider you just disconnected.
- ☐ Disconnecting returns to the signed-out card immediately (the index cleanup
  never blocks or breaks sign-out).

## 8. Favorites

- ☐ Favorite / unfavorite a local track (persists across restart).
- ☐ Favorite / unfavorite a Jellyfin track (syncs to the server; heart matches
  the server after a refresh).
- ☐ Heart state is consistent between Library, Now Playing, and Favorites view.
- ☐ A failed server push keeps the optimistic local state.
- ☐ **Sign out of Jellyfin clears that account's synced hearts** (they don't
  linger, and don't cross over if you sign into a different account). On-device
  favorites are kept. *(Regression-fixed this release.)*

## 9. Lyrics

- ☐ Lyrics button opens the lyrics sheet without restarting playback.
- ☐ No-lyrics tracks show the calm empty state.
- ☐ Lyrics follow the current track (skipping reloads them; no stale lines).
- ☐ Synced lyrics highlight + auto-scroll with playback position.
- ☐ While casting, lyrics follow the **cast** position.

## 10. Playlists

- ☐ Create a playlist (local, and Jellyfin-synced when signed in).
- ☐ Add / remove tracks; "Add to playlist" reports the **actual** number added
  (duplicates already present are not counted). *(Fixed this release.)*
- ☐ Play a playlist (right tracks, right order, right start index).
- ☐ Delete a playlist asks for confirmation.
- ☐ Jellyfin playlist sync: create/add/remove propagate; offline edits show an
  honest "sync failed" status rather than a false success.
- ☐ Opening a deleted/missing playlist shows "Playlist not found", not a crash.

## 11. Settings

- ☐ Jellyfin connect: test, sign in, sign out & clear.
- ☐ **Auto-sync on connect**: signing in starts a sync on its own (card shows
  "Syncing your Jellyfin library…", then a summary). *(New this release.)*
- ☐ Closing/reopening Settings, or relaunching the app, does **not** start
  another full sync for the same account. *(New this release.)*
- ☐ Connecting a **different** server/user starts a fresh first sync, and none
  of the previous account's tracks are left, even when the new library is
  empty or that first sync fails.
- ☐ With the previous account's songs queued (one playing), connecting a
  **different** server/user (Jellyfin, Navidrome, or a different Plex server)
  takes them out of the queue: playback stops on the next song left. Signing
  back in to the same account keeps the queue. On Linux, a restart under the
  other account doesn't bring them back either.
- ☐ Kill the app halfway through a first sync, then open it again: the songs
  read so far are there and the sync goes on by itself.
- ☐ Add a song and remove another on the server, then sync: both show.
- ☐ A failed first sync shows "Connected, but the library sync didn't finish."
  with a **Retry** that works. *(New this release.)*
- ☐ Subsonic/Navidrome connect: test, sign in, sign out & clear.
- ☐ WebDAV / NAS connect: over `https`, over `http` (asks first), with a NAS's own
  certificate (shows its fingerprint), with a wrong password; pick the music
  folder, sync (songs show by file name, then by their tags), sign out.
- ☐ WebDAV / NAS covers and lyrics: an album with a `cover.jpg`, one with pictures
  only in the songs, one with neither. The covers show in the lists, on Now
  Playing, on the lock screen and in Android Auto, also after a restart without
  network. A song with an `.lrc` next to it shows its lines in time.
- ☐ WebDAV / NAS in the Folders tab: walk down to an album and play it from there,
  and back up with the system's Back. Tap an `.m3u8` there: it becomes a playlist,
  and says how many of its songs aren't in the library.
- ☐ WebDAV / NAS downloads: an album, with the network cut and back in the middle.
  Then without network: the songs play and seek, with their covers. Sign in as
  another user: the album isn't shown as downloaded there.
- ☐ Sign out resets the sync status line (no stale "Synced N tracks" after
  signing back in). *(Fixed this release.)*
- ☐ "Copy Jellyfin diagnostics" after a **failed** test of a different address
  does not report the previously-seen server. *(Fixed this release.)*
- ☐ **Diagnostics card**: "Copy diagnostics" copies the app snapshot to the
  clipboard and shows the "no passwords, tokens, or URLs" confirmation; pasting
  it shows app version, connection state, a **described** server line (scheme,
  kind of network, default or custom port), counts, and feature status, and
  **no** server hostname or IP, token, password, `Authorization` header, or
  full authenticated URL (see §12).
- ☐ "Save diagnostics" writes the same snapshot and confirms with a **redacted**
  location (basename only, never the private app directory path). On Linux it
  opens the save dialog first (the portal's inside the Flatpak); the file lands
  where you chose and survives closing the app, and cancelling the dialog shows
  no message.
- ☐ Cache settings: change the limit (persists); clear cache (confirms first).
- ☐ Pre-cache settings: toggle + count persist.
- ☐ Version display matches the build; about/privacy links present.
- ☐ No dead buttons; no misleading status.

## 12. Security / privacy (spot-check)

- ☐ `adb logcat | grep -iE "api_key|AccessToken|Bearer"` during sign-in, sync,
  streaming, downloading, casting, and Android Auto browsing shows **no token**.
- ☐ Playback errors and UI status lines never show a token or full stream URL.
- ☐ No local source file is removed by any cache cleanup.

## 13. UI / UX consistency

- ☐ No layout overflow on a narrow phone (≤360dp wide).
- ☐ Bottom nav + mini-player never overlap content.
- ☐ Keyboard screens (server URL / sign-in) are usable; fields scroll into view.
- ☐ Dark and light themes are consistent: neutral surfaces, one violet accent
  (Classic).
- ☐ Loading / error / empty states are friendly everywhere.
- ☐ Destructive actions (delete playlist, clear cache) confirm first.

### High refresh rate & scroll smoothness

- ☐ On a 90/120/144 Hz phone, fling the Songs list in a large library (1000+
  tracks) - scrolling is smooth and tracks the panel's refresh rate (not capped
  at 60 fps). Albums and the Queue sheet scroll just as smoothly.
- ☐ During playback, the Now Playing progress bar and the equalizer indicator
  update with no stutter in the artwork/background around them.
- ☐ Enable battery saver: the system is free to drop the refresh rate (Linthra
  doesn't fight it); the app stays responsive and playback is unaffected.
  Disable battery saver - high refresh resumes.
- ☐ (Optional) Confirm via *Developer options ▸ Show refresh rate* that the rate
  rises to the panel's max with Linthra in the foreground.

### TalkBack

The full pass, with the setup steps and what is worth failing on, is in
[accessibility.md](../features/accessibility.md#real-device-talkback-smoke-checklist).
The short version, for a release pass:

- ☐ Every destination, row and icon-only button announces something.
- ☐ Nothing announces the same words twice in a row.
- ☐ Shuffle, repeat and favourite sound different on and off.
- ☐ A loading screen says it is loading rather than being silent.
- ☐ No token, password or full server URL is ever spoken.

### Linux Orca / screen reader

The full pass - window title, rail destinations, library rows, Now Playing,
dialogs, connection forms, and keyboard-only traversal - is in
[accessibility.md](../features/accessibility.md#linux-orca-smoke-checklist).
Use Orca. Native `flutter run -d linux` first; a silent Flatpak is a
sandbox issue, not a missing label.

- ☐ The window says **Linthra** when focused.
- ☐ Each sidebar destination is named, and the current one says selected.
- ☐ Play/pause, seek, shuffle and repeat are understandable without sight.
- ☐ No token, password or full server URL is ever spoken.

### Desktop GNOME & KDE Plasma pass (Linux)

Linux ships on two desktops that most users are on, and a build tuned to one of
them looks fine until the other one breaks after release. The full pass, with a
copy-paste result sheet, is
[GNOME and KDE Plasma compatibility matrix](../linux/compatibility-matrix.md); it covers
launch, window sizing and maximize/restore, appearance, the file portal, local
folder selection, notifications, MPRIS, media keys, audio output, secure
storage, the Flatpak, provider setup, playback and relaunch, on both desktops,
Wayland first.

- ☐ Run the matrix on a GNOME session and a KDE Plasma session before a Linux
  milestone release, and record the result sheet on the release issue.
- ☐ Any row that fails on one desktop and passes on the other gets filed with
  both results and the session facts from the top of that page.
- ☐ A difference that turns out to belong to the compositor or the portal
  backend gets a row in that page's
  [differences table](../linux/compatibility-matrix.md#differences-linthra-does-not-normalize),
  never a branch on which desktop is running.

### Desktop HiDPI & fractional scaling (Linux)

The scale matrix is covered by widget tests, so this pass is only about what a
compositor does that Flutter's own layout cannot tell you. The full GNOME/KDE
steps live in [hidpi-and-scaling.md](../linux/hidpi-and-scaling.md); the short version:

- ☐ GNOME: Library, an album, an artist and Now Playing at 100 / 125 / 150 /
  175 / 200% display scale: nothing clipped, artwork sharp rather than soft.
- ☐ GNOME with Large Text on, at 100% and 150%.
- ☐ KDE Plasma: the same five scales, plus Force font DPI at 96 and 120.
- ☐ Drag the window to its minimum size: it stops somewhere usable and the
  layout still works there.
- ☐ Drag the window between a HiDPI panel and an external 1080p monitor: it
  re-renders sharply on the second screen rather than staying blurry.
- ☐ On an ultrawide, content stays centred and capped rather than stretching a
  track row across the whole panel.

### Desktop mouse wheel & trackpad (Linux)

Which surface takes a notch is covered by widget tests; this pass is about how
it feels against a real mouse and a real touchpad. What each piece does is in
[Linux desktop](../linux/desktop.md#mouse-wheel-and-trackpad).

- ☐ Wheel over the Songs list, the Albums and Artists grids, a playlist, the
  queue and Settings: each scrolls at a steady, predictable rate and stops dead
  at its ends - no glow, no stretch, no bounce.
- ☐ Two-finger trackpad scrolling on the same surfaces is smooth rather than
  stepped, including slow scrolling of a few pixels at a time.
- ☐ Wheel over the volume slider and over the seek bar: the control moves by
  one step per click and the page behind it does not move at all. A trackpad
  flick over the volume moves it at the same rate a wheel does, not to an end.
- ☐ Hold the seek bar down and spin the wheel, letting the pointer drift off
  the bar: nothing on the page scrolls until the button is released.
- ☐ With the queue column or a detail pane open, wheel over each of the two
  columns in turn: only the one under the pointer moves.
- ☐ A sideways two-finger flick over a vertical list does nothing; over the
  Audiobookshelf library picker the wheel walks the row of libraries, and
  scrolls the book list under it once the row is at its end.
- ☐ Repeat the volume and seek checks at 150% display scale: one click is still
  one step.

---

## Reporting a bug (for testers and users)

When something goes wrong, attach a diagnostics snapshot so it can be triaged
without a back-and-forth - and without you having to share anything sensitive.

**How to copy diagnostics**

1. Open **Settings ▸ Diagnostics**.
2. Tap **Copy diagnostics** (or **Save diagnostics** to write a
   `linthra-diagnostics.txt` file). A confirmation appears.
3. Paste it into your bug report.

The snapshot is **secret-free by design**: it carries the app version, Android
version and device model (when available), the Jellyfin/Subsonic connection
state and a **description** of each server address (`http`/`https`, the kind
of network, default or custom port), the library track count, cache used/limit,
the current playback output, the last safe error kind, and feature status
(Cast, Android Auto, offline cache, smart pre-cache). It **never** includes your
server's hostname or IP, your password, any token, an `Authorization` header,
or a full authenticated URL, so it is safe to paste into a public issue.

**What to include in a bug report**

- The pasted **diagnostics** snapshot (above).
- **What you did** - the exact steps to reproduce, in order.
- **What you expected** vs. **what happened**.
- **How often** it happens (every time / sometimes / once).
- Your **server type** (Jellyfin / Navidrome / Subsonic) if it's connection-,
  sync-, streaming-, or cast-related.
- A screenshot or screen recording if it's a UI/layout issue.

Please **do not** paste raw `logcat` output, your server URL with credentials,
or any token - the diagnostics snapshot already has the safe details needed.

---

## Known limitations (not bugs to fail the pass on)

- **Playback state is not restored after the app is killed** - reopening starts
  with an empty queue. (Background/return *is* preserved.)
- **Playlist rename/reorder are local-only** for Jellyfin-synced playlists; a
  later server refresh re-adopts the server's name/order.
- **A deleted Jellyfin-synced playlist can reappear** if the server delete failed
  (offline) and the server still has it - see the follow-up issues in the PR.
- **Lowering the cache limit doesn't immediately reclaim space**; usage settles
  as new downloads arrive. The "used of max" header can read over 100% until then.

See the PR description for the current list of fixed bugs and tracked follow-ups.
