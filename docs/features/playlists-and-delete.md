# Playlists & safe song removal

This document describes how playlists work in Linthra, how (and how far) they
sync with a server (Jellyfin or Subsonic/Navidrome), and the
deliberately-separated model for removing or deleting songs. The guiding
principle throughout is safety: **"remove from Linthra" and "delete from your
source/server/device" are different actions, and Linthra never silently destroys
your real music files or server items.** Linthra also works with **no server at
all** - local-only playlists and favourites live entirely on-device.

## Playlists

A playlist is a user-authored, ordered collection of tracks. Each playlist
stores stable Linthra track ids (for Jellyfin tracks these are the Jellyfin item
ids), not copies of the tracks, so membership and order survive a library
re-scan. A local file moved to another folder keeps its place too, when the
scan can tell from its tags that it is the same song (the same rule that
carries its play count and heart across).

What you can do:

- **Create** a playlist (Playlists tab → "New playlist"). A name is required; a
  description is optional.
- **Rename** / re-describe a playlist (overflow menu on the row, or the playlist
  detail screen).
- **Delete** a playlist (always behind a confirmation).
- **Add tracks** from a track's overflow menu ("Add to playlist"), from the Now
  Playing actions, via multi-select, or, on desktop, by dragging tracks onto a
  playlist row (see [Dragging tracks into a playlist](#dragging-tracks-into-a-playlist)).
- **Remove tracks** from a playlist (per-row, with an Undo snackbar, or via
  multi-select). Undo puts the track back where it was, every copy of it if a
  synced playlist held it twice.
- **Reorder tracks** by dragging the handle on a row - see
  [Reordering a playlist](#reordering-a-playlist).
- **Play** the playlist, or **Shuffle** it, from the detail screen. Tapping any
  track plays from there and queues the rest of the playlist behind it.

A playlist with songs from a server can be kept offline, its new songs
included: see [Keeping a playlist offline](offline-cache.md#keeping-a-playlist-offline).

### Reordering a playlist

Drag a track by the handle on its row to move it. On desktop the handle behaves
the way a desktop control should: the pointer turns into a grab cursor over it,
hovering shows what it does, and the row lifts onto a shadow while it is being
dragged so you can see what you picked up.

**Without a pointer.** Tab to a row's handle and press **Ctrl + ↑ / ↓** (Cmd on
macOS) to move that row one position. Focus follows the track, so holding the
chord walks it up or down the playlist (the list scrolls along to keep the track
you are moving in view). The same two moves are exposed to screen readers as the
row's **Move up** / **Move down** actions, and a row at either end only offers
the move that goes somewhere.

Drag, keyboard and screen reader all run through the same
`PlaylistRepository.reorderTracks` call, so nothing behaves differently
depending on how you reached it. The new order is written locally first; a
server that refuses it leaves the local order applied and the playlist marked
`syncFailed` rather than losing the edit (see [Sync state](#sync-state)).

Reordering is offered only when every stored track resolved to something in your
library. If some entries are missing (the "N songs are no longer in your
library" note), the list is not reorderable at all - the visible rows no longer
line up 1:1 with the stored order, so a drag could scramble entries you cannot
see.

Playlists persist locally via `shared_preferences` (the same lightweight,
plugin-only storage used for favourites and the offline-download set) - no
secrets are ever written to playlist metadata.

### Dragging tracks into a playlist

On desktop, pull a track row sideways to pick it up and drop it on a playlist in
the Playlists tab. Dragging a row that is part of a multi-selection carries the
whole selection; dragging any other row carries just that row, which is what a
desktop list is expected to do.

The library and the playlist list are different tabs, so Linthra's navigation is
**spring-loaded**: rest a drag on it for a moment and it opens Playlists, with
the Playlists destination highlighted so you can see where the drag is heading.
Navigation never takes the drop itself, it only gets you to the rows. Crossing
it quickly on the way somewhere else does nothing.

This works on the rail of a wide window and on the bottom bar of a narrow one.
A mouse is still a mouse below the desktop breakpoint, so a drag that could
start there needs somewhere to go.

The spring always opens the **playlist list**, not whatever that tab had open
last. Favorites and the smart mixes live inside the Playlists tab and are not
playlists you can drop onto, so restoring one of those would leave a drag on a
page it could not finish on. Starting a drag from Favorites and resting it on
the navigation gets you back to the list for the same reason.

Only sideways drags pick a row up, so a vertical drag still scrolls the list.
None of this exists on mobile, where a long press already starts multi-select.

A drop goes through exactly the same rules as the "Add to playlist" sheet
(`PlaylistAddPlan`), so it can never put a track somewhere the sheet would have
refused:

- a synced playlist takes only its own server's tracks, and a drop of a mixed
  selection adds the supported half and says how many it skipped
- a drop a playlist cannot take at all writes nothing and explains why, rather
  than silently bouncing back
- tracks already in the playlist are skipped, and the confirmation counts only
  what genuinely landed

Drag-and-drop is an addition, never the only way in. Every playlist edit is
still reachable from the keyboard and the row menus.

### Sync state

Every playlist carries a sync state so the UI can be honest about what reached
the server: `localOnly`, `synced`, `pendingCreate`, `pendingUpdate`,
`pendingDelete`, or `syncFailed` (with a friendly, secret-free `lastSyncError`).
Linthra never pretends a sync worked when the server rejected it.

## Jellyfin playlist sync

When you're signed in to Jellyfin you can create a playlist that mirrors to your
server (toggle "Sync with Jellyfin" in the create dialog). Linthra also **imports
your existing Jellyfin playlists by default** - on app launch and on every
**Sync library** - so they appear on the Playlists tab without any extra step. A
synced playlist row shows a subtle "· Jellyfin" source label.

### Reconcile on refresh (server is the source of truth)

Each refresh (startup or Sync library):

- **imports** new server playlists (name + membership), mapping items to your
  synced tracks; items not in your library are counted as unavailable and shown
  honestly on the detail screen, never crashed;
- **updates** an already-synced playlist's name and membership - so a server-side
  rename shows up on the next sync - and is idempotent: repeated syncs never
  duplicate a playlist or its entries;
- **drops** a synced playlist whose server copy is gone (it was deleted on the
  server). One the server still lists but whose tracks couldn't be loaded this
  time (a timeout, a server error, a dropped connection) is kept exactly as it
  is until a later refresh can load it. Local-only playlists are never touched
  by a refresh.

A refresh takes a moment to hear back from the server, and anything you do in
the meantime wins: a playlist you create, edit or delete while one is loading
keeps your change. The server's answer predates it, so that playlist is left as
you left it and the next refresh reconciles it. The same goes for a change you
made just before the refresh whose push hasn't reached the server yet. Changes
to one playlist are pushed one at a time, in the order you made them, so an
older push can never land after a newer one and undo it. Creating the playlist
is the first of those pushes: a song you add (or a rename) while the server is
still creating it waits for it and then goes through, and a playlist you delete
in that moment is deleted on the server once it exists there. Signing out of a
server while a refresh is loading discards that server's answer.

On **sign-out**, this account's imported Jellyfin playlists (and its server
favourites) are cleared so they can't linger - or be confused with a different
account - after disconnecting; your local-only playlists stay on-device. A
playlist you created to sync that never reached the server (it was created
while the server couldn't be reached) stays too: this device has the only
copy, so it becomes a local playlist instead of being dropped.

Supported today (best-effort, server is the source of truth for synced
playlists):

- **List / import** remote playlists and their tracks.
- **Create** a Jellyfin playlist from Linthra.
- **Add** Jellyfin tracks to a Jellyfin playlist.
- **Remove** tracks from a Jellyfin playlist (resolved by playlist *entry* id).
- **Delete** a Jellyfin playlist from the server.

Friendly, secret-free errors are surfaced for: not signed in, an expired
session, an unreachable server, and unexpected/unsupported responses. A failed
server write never throws out of an edit - the local change stands and the
playlist's sync state flips to `syncFailed` so you can see it didn't reach the
server.

A playlist whose *create* failed (offline, server down, no answer in time) is
created again by the next refresh, and edits made meanwhile go with it. If the
server did make it and only its answer was lost, the refresh finds it by its
name and exactly its songs and binds the playlist to it, rather than importing
a second copy. A server playlist with the same name and other songs is left
alone, as it may be one of the server's own.

Only same-provider tracks can be added to a synced playlist (a Jellyfin playlist
holds only Jellyfin tracks, a Navidrome playlist only Navidrome tracks); adding a
different-source track is declined with a friendly message so a synced playlist
stays consistent with the server. Local Linthra playlists can hold tracks from
any source.

## Subsonic / Navidrome playlist sync

Signing in to Navidrome (or another Subsonic-compatible server) works exactly
like Jellyfin: your server playlists are imported on app launch and on every
**Sync library** (shown with a subtle “· Navidrome” source tag), and you can
create a playlist that mirrors to the server (toggle it in the create dialog when
signed in). The Subsonic playlist API lets Navidrome do a little **more** than
Jellyfin today:

- **List / import** remote playlists and their tracks (remote ids preserved,
  order preserved, no duplicates on repeated sync).
- **Create** a Navidrome playlist from Linthra (`createPlaylist`).
- **Add / remove / reorder** tracks in a synced playlist. Subsonic replaces the
  full ordered song list in one idempotent `createPlaylist` call, so add, remove,
  **and reorder** all reach the server.
- **Rename** a synced playlist (`updatePlaylist`) - pushed to the server.
- **Delete** a synced playlist from the server (`deletePlaylist`) - only behind
  the same explicit delete confirmation as every other provider.

Both providers run through the same provider-agnostic playlist repository, which
dispatches each remote operation to the signed-in provider that owns the
playlist - so a user connected to both keeps each server's playlists cleanly
scoped (a Jellyfin sign-out never drops Navidrome playlists, and vice-versa).

### Write-sync limitations (documented on purpose)

- **Rename** and **reorder** of a *synced Jellyfin* playlist are local-only for
  now; they are not pushed to the server, and a refresh re-adopts the server's
  name/order. (Navidrome pushes both, as noted above.) The same goes for where
  Undo puts a removed track back: Jellyfin adds it at the end.
- Server membership is treated as the source of truth on refresh, so a change
  that failed to push (marked `syncFailed`) may be reconciled to the server
  state on the next refresh.
- A big add to a synced Jellyfin playlist goes to the server 100 songs at a
  time, in order. If one of those requests fails, the songs sent before it are
  already on the server: the playlist is marked `syncFailed`, the next refresh
  shows what got there, and adding the songs again sends only the missing ones.

## Safe song removal / deletion

Linthra separates four distinct actions. Only the first two are enabled in this
release; the destructive file/server deletes are intentionally gated off behind
the provider capability model until they can be done robustly and safely.

| Action | What it touches | Reversible? | Enabled now |
| --- | --- | --- | --- |
| **Remove from Linthra library** | Linthra's local catalog/index only | Yes - a re-scan/re-sync brings it back | ✅ |
| **Remove offline copy** | Only Linthra's app-managed cached file | Yes - re-download / stream again | ✅ (cached tracks) |
| **Delete local file from device** | The real file on disk | No | ❌ (not wired up safely yet) |
| **Delete from server** | The item in Jellyfin, for all devices | No | ❌ (not enabled in this release) |

- **Remove from Linthra library** forgets the rows in Linthra's index. It does
  **not** delete the original local file and does **not** delete anything on
  Jellyfin/Navidrome. It's the safe default.
- **Remove offline copy** deletes only the app-managed download under Linthra's
  private cache directory. The source remains streamable. The currently-playing
  track is never deleted out from under playback - it's skipped and reported.
- **Delete local file** and **Delete from server** are modelled in the
  capability matrix but **not enabled** in this release, because doing them
  safely (SAF permissions for device files; admin permissions and irreversible
  server removal for Jellyfin) needs more than can be verified here. They never
  appear as actions while disabled.

### Bulk actions

Long-press a track (in the Library or a playlist) to enter multi-select. The
contextual bar shows the selected count and only the actions that are **safe for
the whole selection**:

- Add to playlist
- Remove from Linthra library
- Remove offline copies (when at least one selected track has a managed copy)
- Remove from playlist (inside a playlist)

A destructive *delete* would only ever be offered when **every** selected track
supports it (and, for a server delete, they're all the same provider) - so a
mixed-source selection automatically hides any unsafe delete. Bulk removals
always confirm with the count (e.g. "Remove 12 songs from Linthra?") and report
a success/failure summary.

## Confirmation dialogs

Every destructive action confirms first, with an explicit **Cancel** and a
clearly-labelled action button ("Remove", "Delete") - never a vague "OK".
Examples:

- Delete playlist: "Delete playlist '<name>'? This removes the playlist from
  Linthra. Synced playlists may also be removed from the server if sync is
  enabled."
- Remove from Linthra: "Remove '<title>' from Linthra? This will not delete the
  original file or server item."
- Remove offline copy: "Remove offline copy of '<title>'? You can still stream
  it if your server is available."

## Provider capability model

Per-provider capabilities (in `MusicProviderCapabilities`) drive which actions
are shown:

| Capability | Local | Jellyfin | Subsonic |
| --- | --- | --- | --- |
| `canRemoveFromLibrary` | ✅ | ✅ | ✅ |
| `canRemoveOfflineCopy` | - (already local) | ✅ | ✅ |
| `canDeleteLocalFile` | ❌ (not wired up) | ❌ | ❌ |
| `canDeleteRemoteItem` | ❌ | ❌ (not enabled) | ❌ |
| `canFavoriteTracks` | ✅ | ✅ | ✅ |
| `canReadFavoriteState` | ✅ | ✅ | ✅ |
| `canSyncFavorites` | ❌ (local-only) | ✅ | ✅ |
| `canListPlaylists` | ❌ | ✅ | ✅ |
| `canCreatePlaylist` | ✅ | ✅ | ✅ |
| `canEditPlaylist` | ✅ | ✅ | ✅ |
| `canDeletePlaylist` | ✅ | ✅ | ✅ |
| `canSyncPlaylists` | ❌ | ✅ | ✅ |

## Safety guarantees

1. Linthra never deletes a user's file or a server item without explicit
   confirmation - and the file/server delete actions stay disabled until they're
   robust.
2. Offline-cache cleanup (and "remove offline copy") only ever touches
   app-managed files inside Linthra's private cache directory, never the user's
   selected music-source folder.
3. No Jellyfin token or authenticated URL is ever stored in playlist or
   delete metadata, logged, or surfaced in an error message. Errors are friendly
   and secret-free.
4. The currently-playing cached file is never removed out from under playback.

## Future work

- Push rename/reorder of synced Jellyfin playlists to the server (Navidrome
  already does).
- Safe, SAF-gated device-file deletion for local tracks.
- Optional, clearly-confirmed server-item deletion for users with permission.
