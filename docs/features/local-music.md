# Local music (on-device folders)

Linthra can play music that already lives on the phone - internal storage, a
removable SD card, or any folder you point it at - alongside (or instead of) a
Jellyfin or Navidrome / Subsonic server.

## How to set it up

There are three equivalent entry points; they all end up at the same place:

- **Folders ▸ Add folder**: the folder-shaped one, and where the folders you
  already configured are listed. The **+** in the header opens the picker; with
  nothing configured yet, the empty state offers the same **Add folder**.
- **Settings ▸ Connections ▸ Local music** - the primary home, grouped with the
  other music sources (Jellyfin, Navidrome / Subsonic). Choose a folder, **Rescan** it after
  you add files, **Add a folder** (desktop) or **Change** it (Android), remove a
  single folder with the ✕ beside it, or **Forget** the whole local source.
- **Library ▸ (empty state) ▸ Select / Change folder** - the same pick-and-scan
  flow, offered where you first notice an empty library.

Library itself has no folder action: it is for browsing and searching your
music, and adding a music folder lives with the folders on Folders.

## Browsing by folder

Tap a music folder on **Folders** to walk down it as it is on the disk. Songs
come in the order of their files, so an untagged album still plays in order, and
tapping one queues the rest of its folder. Albums and artists in Library are made
from the tags as before.

What you see is what the last scan found. Nothing is read from the disk, so a
folder on a drive that is asleep opens too, and one without any music isn't
shown. "All music on this device" has no folders: Android's library doesn't say
which one a song is in.

When you pick a folder, the system's own folder chooser opens - Android's on a
phone, the desktop's on Linux. Linthra keeps **only** the access you grant for
that one folder; it never asks for a broad "all files" or media permission, and
on Linux it needs no host filesystem permission at all (see
[On Linux](#on-linux-including-the-flatpak)).

On Android you can pick **All music on this device** instead of a folder. That
mode reads the system's music library, so it asks for Android's **Music and
audio** permission (on Android 12 and older, the storage permission, which
covers more than audio) and only asks once you choose it.

## Several folders (desktop)

On Linux a library is often spread around - an internal music folder, an
external drive, a NAS mount - so **Settings ▸ Connections ▸ Local music** takes
as many folders as you like and scans them as one library. Android keeps a single selection: its
local access is one Storage Access Framework grant (or the device-wide MediaStore
mode) at a time.

What that means in practice:

- **Overlapping folders import a file once.** Selecting `~/Music` and then
  `~/Music/Live sets` is not an error and does not duplicate anything: the inner
  folder is already covered, so only `~/Music` is walked. Adding a folder that
  contains ones you already selected replaces them, again keeping one walk.
- **An offline folder doesn't take the rest down.** If a drive is unplugged
  when you rescan, the folders Linthra *can* read are refreshed and the offline
  one keeps the tracks it already contributed. The card says how many folders
  couldn't be read, and the library is not silently shortened. If **no** folder
  can be read, nothing is written at all - the catalog stays exactly as it was.
- **Removing a folder removes only its music.** The ✕ beside a folder drops it
  and rescans the rest, so the other folders' tracks stay indexed. Removing the
  last folder is the same as Forget: the local index is emptied, and nothing on
  disk is touched.
- **The selection survives restarts**, and an existing single-folder library is
  carried over untouched - it simply becomes the first folder in the list.

## Music on a removable drive (desktop)

A lot of libraries live on a USB disk or an external SSD, so a music folder that
is there in the morning and gone in the afternoon is normal, not an error. The
rule Linthra follows is one sentence: **a drive that is unplugged is temporarily
unavailable, and that is not the same thing as deleted.**

What that means while the drive is out:

- **The folder stays configured.** It keeps its place in
  Settings ▸ Connections ▸ Local music. Nothing removes it but you.
- **Its music stays indexed.** The tracks it contributed stay in the library and
  keep their play counts, hearts and "added on" dates. A rescan while the drive
  is away refreshes the folders it *can* read and leaves that folder's tracks
  exactly as they were; if no folder at all can be read, nothing is written.
- **Unplugging it mid-scan is safe too.** A scan that was still walking the
  folder when the drive went is treated as a folder that could not be read,
  rather than as a folder whose remaining files were all deleted, so the
  half-walk is thrown away instead of written.
- **Everything else keeps working.** The other local folders scan and update
  normally, and server sources (Jellyfin, Navidrome / Subsonic, Plex) are
  untouched: a local drive going away costs them nothing.
- **Playing a track from the drive fails cleanly.** It stops on that track with a
  message saying the file isn't where Linthra last saw it and that the drive may
  not be connected, and the queue keeps its shape: the track stays in its place
  and skipping past it works normally.

And when you plug it back in:

- **Linthra notices on its own.** While a folder is away it asks that path again
  every few seconds, so the folder coming back needs no button. (While every
  folder is present nothing is polled at all, so a drive that spun down is never
  woken by Linthra's schedule.)
- **It refreshes itself.** The folder returning runs the ordinary incremental
  rescan (the same one the Rescan button runs), so anything added, removed or
  moved while the drive was elsewhere lands in the library, and files that did
  not change are not re-read.
- **Its live updates come back too.** The filesystem watch died with the mount;
  a returning folder is watched again.
- **You do not add the folder again.** The selection never changed.

None of this looks at mount points, automounters, `/run/media`, `/media`, or
anything GNOME- or KDE-specific. A removable drive, to Linthra, is a configured
path that is sometimes there, which is the only property that holds on every
distribution and inside the Flatpak.

### A folder that is itself a mount point

An fstab NAS share, or a USB disk mounted at a fixed folder under `/mnt` or
`/media`, behaves differently from an automounted drive when it goes away: the
folder doesn't disappear, it stays behind empty. Read naively, that is a library
you emptied, and a rescan would drop every track from it.

So a folder whose whole walk finds **no files at all**, while your library has
music from it, is not taken as emptied. It shows as **Folder is empty**, its
music stays indexed, and nothing is written for it. Linthra keeps asking the
folder while it is in that state, and only a folder that holds files again
counts as back, so the poll never rescans an empty mount point over and over.
Mount the share and the ordinary incremental rescan runs once, as for a drive
plugged back in.

If you emptied the folder on purpose, choose **It's empty on purpose** on its
row: one rescan then takes its music out of the library. That only applies while
the folder really holds nothing, so a share mounted again in the meantime is
simply read. A folder that holds files that aren't music (covers, playlists) is
read as usual, and a folder you just added that has no music yet is just empty.

A share whose server went away can also stop answering instead of failing: on
an NFS hard mount (the default) or a stalled FUSE mount, reading it waits for as
long as the mount retries. A scan doesn't wait for it. A folder that gives no
answer for 30 seconds counts as one that couldn't be read, so its music stays
indexed, the other folders are refreshed, and the scan ends.

### The one case Linthra will not guess

**A drive that comes back at a different path is not adopted.** Automounters
name mount points after the volume label, the device, or the user, and those can
change between sessions, so the folder now sitting at another path *might* be
the same disk, and might be a different one entirely. Linthra has no way to
prove which, and pointing your configured library at whatever happens to be
there would be worse than saying nothing.

So the configured folder stays configured and stays unavailable, and the choice
is yours: mount the drive where it was, or select the new folder (which indexes
it as the folder it actually is). Nothing is deleted either way.

### Removing a folder is still a different thing

Removing a source is a decision, and it is the only thing that drops a folder's
tracks. The ✕ beside a folder (or Forget, for the whole local source) removes
exactly that folder's music from the index and nothing else, whether the drive is
plugged in at the time or not. You never need the drive back to remove it, and
your files are never touched on disk.

## What's supported

- Internal phone storage and **removable / external SD cards**.
- Any folder chosen through Android's file picker (Storage Access Framework).
- Files **directly inside** the chosen folder *and* **nested** artist/album
  subfolders - the scan is recursive.
- Audio formats: **mp3, m4a, aac, flac, ogg, opus, wav**. A file is treated as
  audio if it has one of those extensions **or** the system reports an `audio/*`
  content type, so an oddly-named file the platform still recognises as audio is
  not dropped.
- FLAC plays on every supported Android version. Android only guarantees a
  built-in FLAC decoder from Android 8.1 (API 27); on older devices without one
  (some Android 7 phones, tablets and Fire OS devices) Linthra decodes FLAC
  itself with a bundled libFLAC. Devices that have a platform decoder keep using
  it. The same applies to FLAC from Plex, Jellyfin, Navidrome and the offline
  cache (#674).
- A track whose audio this device cannot decode at all shows "This track's
  format isn't supported on this device." instead of playing silently.
  Settings ▸ Diagnostics lists the Android SDK level, ABI and how FLAC is
  decoded, for bug reports.

### Track metadata (tags)

Local tracks index like a real source, not a flat file list:

- **Audio tags are read** during the scan - title, artist, album, album artist,
  track number, and duration - so a tagged file shows and groups exactly like a
  Jellyfin / Navidrome track. On Android the picked folder is read through the
  content resolver, and each file's tags are read there too (no extra
  permission - the same folder grant covers it).
- **Clean fallback when tags are missing.** A file with no (or partial) tags
  never shows an ugly path: the title and any leading track number come from the
  file name (`01 - Holocene.flac` → track 1, "Holocene"), and the artist/album
  come from the conventional `…/Artist/Album/Track` folders. Each field falls
  back on its own, so a half-tagged file still gets the best of both. A file with
  nothing to go on still folds into **Unknown Album / Artist** (see
  [library.md](library.md)).
- **CUE sheets split a single audio file** into the tracks described by a
  neighboring `.cue` file. Track titles, performers, numbers, and `INDEX 01`
  positions are used for the library and playback; the referenced audio file
  is not also added as one whole track. This works on Linux and for Android
  folders selected through the folder picker. Android's device-wide **All
  music** MediaStore view does not currently read CUE sheets. Both UTF-8 and
  legacy Windows-1251 CUE sheets are supported, including Cyrillic file names;
  Windows-style path separators and unquoted titles and performers are accepted.
- **Embedded cover art is shown.** During the scan, a file's embedded album art
  (ID3 `APIC`, FLAC picture, MP4 cover, …) is read through the same content
  resolver and the same SAF grant as the tags - no extra permission - and cached
  once inside Linthra's own private storage. The track then carries a `file://`
  `artworkUri` into that cache, so the cover appears in library rows, the
  album/artist views, and the queue / now-playing / mini-player. A file with no
  embedded art keeps the calm placeholder. The cache is keyed by a hash of the
  file's content URI (never its name or path), so a cover is extracted **once**
  and reused on later launches and re-scans rather than re-read every time; if
  the OS reclaims the cache, the next rescan simply re-extracts. (A server copy's
  cover is still used when the same song is also on a server - see
  [unified-library.md](../development/unified-library.md).)

## How it works (and why it's reliable)

On Android 11+ ("scoped storage"), an app **cannot** read arbitrary
`/storage/...` paths with normal file APIs. The reliable, permission-free way to
read a user-chosen folder is the **Storage Access Framework (SAF)**:

1. The folder chooser returns a `content://…/tree/…` **tree URI**, not a raw
   filesystem path.
2. Linthra **persists the read grant** for that URI, so the same folder can be
   re-scanned after a reboot (important for removable SD cards) without
   re-prompting.
3. The scan walks the tree through the **content resolver**
   (`DocumentsContract`), visiting the root's direct files first and then
   descending into subfolders. One unreadable subfolder is skipped and counted,
   not fatal; a totally unreadable selected folder surfaces a clear error rather
   than a silent empty result.
4. That walk runs **off the platform (main) thread**, on `PlatformChannelWorker`'s
   single background thread, and the method-channel reply is encoded and sent
   there too. A real library means thousands of
   content-resolver queries plus a `MediaMetadataRetriever` open per file, so
   scanning inline would freeze the UI and eventually trip an ANR. Two scans
   never run at once. Picking a second folder mid-scan **supersedes** the first
   rather than queueing behind it: the abandoned walk stops at its next file and
   answers `saf_superseded`, so the folder you just chose starts right away
   instead of waiting out a scan you already moved on from. Forgetting the
   folder or switching to the device-wide library cancels it the same way, even
   though neither starts a replacement scan. That flag is process-scoped, so it
   keeps working if Android recreates the activity mid-scan. `scripts/check_android_channel_threading.py` guards both the thread
   boundary and the cancellation, because a walk that drifts back onto the
   platform thread, or a supersede that quietly stops superseding, still
   compiles and still passes every test.

This is why a raw path like `/storage/emulated/0/Music/...` is the wrong thing to
store - it looks fine but can't be read under scoped storage. If you selected a
folder in a much older build and see "no music found", just **choose the folder
again**: the new selection grants and persists proper access.

### On Linux (including the Flatpak)

Linux stores a real filesystem path rather than a `content://` URI, and the scan
is an ordinary `dart:io` walk. What differs is where the path comes from:

1. The folder chooser is GTK's own (`GtkFileChooserNative`, opened by Linthra's
   Linux runner). On a native build that is the familiar in-process dialog.
2. Inside the **Flatpak**, GTK routes exactly the same chooser to
   **xdg-desktop-portal**, which runs it on the host. Only the folder you picked
   is handed back to the sandbox, exported through the document portal, and it
   stays readable after a restart. Nothing else on the host becomes visible, and
   Linthra ships no `--filesystem=host` or `--filesystem=home` permission - see
   [`flatpak/README.md`](../../flatpak/README.md#local-music-folders).
3. If a folder later stops resolving - an unplugged drive, a folder you moved
   or deleted, or a portal grant you revoked - Linthra says so, on that folder's
   own row, and asks you to select it again. It does **not** treat that as "this
   folder is empty now", so its music stays indexed until you choose, and the
   other folders keep scanning normally.
4. **Tags are read from the files themselves**, not guessed from their names:
   title, artist, album artist, album, track number and duration, from ID3
   (MP3), Vorbis comments (FLAC, OGG, Opus), MP4 atoms (M4A), APEv2 and RIFF
   INFO (WAV). Only the tag structures are parsed, so a 60 MB FLAC is not read
   into memory to find its title. A file with no tags, or one that cannot be
   parsed, still appears in the library with its filename-derived name - a
   track is never dropped for having bad tags. A FLAC whose tags trip the
   parser on one odd field (a vinyl `A1` track number, an empty `TRACKTOTAL`)
   still keeps its other comments and its length, read from the file
   directly.

   One honest gap on Linux today: **album artist** depends on the container. ID3
   (TPE2), APEv2 and FLAC report a real one, so a compilation groups under the
   album artist. OGG and Opus do not: the tag reader Linthra uses folds their
   `ARTIST` and `ALBUMARTIST` comments into one list and loses which was which,
   and guessing would be worse than reporting none, so those group by album and
   artist instead. FLAC avoids that because Linthra reads its comment block
   itself and keeps the field names.

## When files move or disappear

Your music folder is yours, and Linthra assumes you will reorganise it. A
rescan is what brings the library back in step, and it follows three rules.

**A file that is really gone leaves the library.** If a folder was read fine
and a file it used to hold is not in it any more, the track is dropped from the
index. Nothing is deleted from disk: the file was already gone, and Linthra never
removes or moves your audio, on a rescan or at any other time.

**A folder that could not be read changes nothing.** An unplugged drive, a
network mount that is down, a revoked portal document: none of those are
deletions, and none of them are treated as one. That folder's tracks stay
indexed exactly as they were while the folders Linthra *can* read are
refreshed. If no folder at all can be read, nothing is written.

**A file that moved keeps its history, when that can be proven.** Local tracks
are identified by their path, so moving one would normally reset its play
count, un-heart it, and make a five-year-old rip look newly added. Linthra
avoids that by matching a file that vanished against a file that appeared,
using the **tags read out of the file** (exact duration, title, artist, album,
album artist, track number), and never the file name.

The matching is deliberately cautious, and gives up rather than guessing:

- a file whose tags could not be read is never matched, because its title and
  artist/album came from the file name and folders and matching on those is
  matching the path in disguise;
- if two files that disappeared share the same tags, or two that appeared do,
  the match is ambiguous and nothing is claimed, because copying an album is not the
  same as moving it;
- a file that was re-encoded or re-tagged no longer matches, so it is simply
  treated as a new track.

Every one of those falls back to the same safe result: the old path counts as
removed, the new one as a new track, and no listening history changes hands.
It is better to lose a play count than to hand one song's history to another.

Once a move is proven, it reaches everything keyed on the path: play counts,
hearts, the "added on" date and the song's place in your local playlists. If
one of those can't be saved right then (a full disk, say), the move is kept
and applied on a later scan, also after a restart, so nothing stays behind at
the old path. If the record of kept moves can't be read, it is never taken for
an empty one: it is set aside unchanged, next to the new one, and nothing
deletes it.

**If the file that is playing disappears**, playback stops on that track with a
message saying so, and the queue is left exactly as it is: the track keeps its
place and skipping past it works normally.

### What this cannot see

Rescans compare what is on disk against what Linthra last indexed, so:

- **A move is only noticed when the folder is looked at.** On Linux that
  happens on its own, because the selected folders are watched (see below); a
  manual rescan is what brings Android, and any folder that cannot be watched,
  back in step.
- **Hardlinks and bind mounts** make one file visible at two paths. Linthra
  imports it once (per selected folder) and cannot tell such a pair apart from
  a genuine copy, so it treats it as one.
- **A file moved *out of* a folder Linthra can read into one it cannot** (an
  offline drive) looks like a deletion, because the destination was never
  scanned. Rescanning with the drive connected brings it back.
- **Moving a file while it plays** is not noticed until the next rescan or the
  next time that track is loaded.

## The library keeps itself up to date (Linux)

On Linux, Linthra watches the folders you selected and refreshes the library
when something under one of them changes. Adding an album, deleting a track, or
renaming a folder shows up without pressing Rescan.

What that means in practice:

- **Only the folders you chose are watched**, recursively. Nothing else on the
  machine is looked at, and removing a folder from the list releases its watch
  immediately.
- **A burst is one refresh, not hundreds.** Copying a 12-track album produces
  dozens of filesystem events; Linthra waits for the copying to go quiet and
  then refreshes once. A long copy that never goes quiet (over a slow network
  mount, say) still refreshes periodically while it runs, so the album fills in
  rather than appearing only at the end.
- **The refresh is the ordinary incremental scan**, the same one the Rescan
  button runs, so it re-reads only the files that actually changed. There is no
  separate "live update" path that could disagree with a manual rescan.
- **Files that are not music are ignored.** A downloader's `.part` files, cover
  art, `.nfo` / `.log` / `.cue` sidecars and editor swap files change constantly
  while music is being added and cannot change the library, so they do not
  trigger anything.
- **Nothing is written to your folders.** Watching only reads, exactly like
  scanning.

### When watching is not available

Watching is best-effort, and Linthra says so rather than pretending the library
is live:

- **Linux uses inotify, which has a per-user watch limit.** A very large library
  on a machine with a low `fs.inotify.max_user_watches` can exhaust it. That
  folder is then simply not watched; the others still are, and **manual Rescan
  keeps working exactly as before**. Raising the limit is a system setting
  (`sysctl fs.inotify.max_user_watches`), not something an app can do for you.
- **Many network filesystems cannot be watched at all** (NFS and SMB do not
  report changes another machine made). Those folders need a manual rescan.
- **A folder on an unmounted drive** cannot be watched until it comes back.
  The drive returning re-opens the watch on its own (see
  [Music on a removable drive](#music-on-a-removable-drive-desktop)); rescanning
  or re-selecting retries it too.
- **Hidden files and folders are not watched.** `.DS_Store` and the bookkeeping
  folders sync tools scatter around (`.stfolder`, `.stversions`) change on
  someone else's schedule; music inside a hidden folder is still found by a
  manual rescan.
- **A folder moved out whose name ends like a file extension** ("N.W.A") can be
  missed. The kernel reports a folder moved out of the library without saying
  it was a folder, so its name is all there is to go on. Names such as "R.E.M.",
  "Dr. Dre" or "Greatest Hits Vol. 2" are recognised; for the rest, a manual
  rescan catches it.
- **Android does not use this at all.** Its local library is a Storage Access
  Framework tree or a MediaStore query rather than a directory, so there is no
  path to watch.

## Rescans only read what changed

A scan of a real library spends nearly all of its time opening files and
parsing their metadata blocks. On a routine rescan almost none of those files
changed, so Linthra does not open them again.

Each candidate file is `stat`-ed for its size and last-modified time, which is
one syscall. If the catalog already holds that path with the identical size and
mtime, the stored track is reused as it is and the file is never opened. Only
new files, and files whose size or mtime moved, are parsed.

On a synthetic 100,000-track library, with a fixed per-file parse cost, a full
scan takes about 23 seconds and a rescan of the same untouched library takes
about 0.65 seconds. The harness that produces those numbers is
`test/benchmarks/local_incremental_scan_bench.dart`; run it on your own machine
rather than trusting these figures, since the real cost is dominated by your
disk.

Details worth knowing:

- **Each folder is independent.** A changed file in one music folder does not
  cause the others to be re-read.
- **An offline folder keeps its stamps** along with its tracks, so plugging a
  drive back in does not re-parse everything on it.
- **An update that reads tags better reaches what is already indexed.** When a
  new version of Linthra changes what a file's tags read as, the next scan of
  each folder reads every file in it once more, then goes back to reading only
  what changed. A folder that is offline at the time is read in full once it is
  back.
- **A file that vanishes mid-scan keeps its row.** A file the scan listed but
  can then neither `stat` nor read (the drive was pulled, or the file was moved,
  while the scan was running) keeps the tags, cover and history it had, rather
  than being rewritten from its file name. The next scan reads it again, and
  drops it if it really is gone.
- **Android is unaffected.** Its local library comes through the content
  resolver rather than from paths, so there is nothing to `stat`, and it scans
  exactly as it always did.
- The stamps live in the catalog database (schema v5), added as two nullable
  columns. Upgrading keeps every row; the columns simply read back empty until
  the first scan after the upgrade fills them in.

### When to rescan everything

Size and mtime miss exactly one kind of change: a write that restores the
previous modification time *and* lands on the same byte count. A backup tool
putting an old file back over a new one does it, and so does `touch -r` after
an in-place edit. Hashing every file would catch those, at the cost of reading
every byte of the library on every scan, which is the thing being avoided.

So if the library ever looks wrong, rebuild the local index from the files
themselves: forget the source and select the folders again. There is then
nothing indexed to compare against, so every file is read.

## Local music vs Offline downloads vs Cache

These three are easy to confuse but are distinct:

| Concept | What it is | Where |
| --- | --- | --- |
| **Local music** | Music files that already live on the device, SD card or computer, played in place from a folder you chose in the system chooser (SAF on Android, the desktop/portal chooser on Linux). Linthra never moves or copies them. | Settings ▸ Connections ▸ Local music |
| **Offline downloads** | Copies Linthra makes of **server** tracks (Jellyfin / Subsonic) so they play without a network. You choose what to download. | The download action / Settings ▸ Offline |
| **Cache** | Linthra-managed **temporary** storage (e.g. streamed/pre-cached audio), bounded by a size limit and reclaimable at any time. | Settings ▸ Cache - see [offline-cache.md](offline-cache.md) |

"Forget folder" only removes Linthra's index of the local source - it **deletes
nothing on disk**. Your files stay exactly where they are, and re-selecting the
folder brings them back.

## Troubleshooting "no music found"

Settings ▸ Diagnostics (and the "Report a bug" flow) include **secret-free** scan
counters - counts only, never a path, file name, or URI:

- **Local folder**: selected / not selected (how many folders is reported by the
  scan line below, never which ones)
- **Local folder access**: persisted / not persisted (on Android the SAF grant -
  the removable-SD-card-after-reboot signal; on Linux whether the chosen folder
  can still be listed at all)
- **Local scan**: files visited, folders visited, audio candidates, imported,
  skipped (unsupported), read failures, and - for a multi-folder library - how
  many selected folders were scanned and how many were unreachable
- **Local scan recursive**: yes / no
- **Local supported types**: the extensions Linthra accepts
- **Local scan status**: ok, or the failure kind

Reading them:

- `folders 0` with a selected folder usually means the root couldn't be read -
  pick the folder again to refresh access.
- `read failures > 0` points at a permission / removable-storage problem rather
  than an empty folder.
- `audio 0, skipped N` means files were found but none matched a supported audio
  type.
- `access: not persisted` after a reboot means the SD-card grant was lost -
  re-select the folder. On Linux the same line means the folder no longer
  resolves (drive not connected, folder moved, portal access revoked); the
  library you already indexed is kept, so re-selecting restores it.

Please don't paste full private paths into public bug reports; the diagnostics
above are designed so you don't have to.
