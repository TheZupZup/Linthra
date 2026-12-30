# Flathub screenshots

Flathub listings are judged on their screenshots, and `flatpak-builder-lint`
refuses a submission without them: it reports `metainfo-missing-screenshots`,
and once they are referenced it also checks
`appstream-screenshots-not-mirrored-in-ostree`, meaning every URL has to be
reachable at build time so Flathub can mirror it into the OSTree.

Both findings are open against Linthra today, deliberately. This page is what
is needed to close them (issues
[#437](https://github.com/TheZupZup/Linthra/issues/437) and
[#450](https://github.com/TheZupZup/Linthra/issues/450)).

## How the current set was taken

From the release bundle built from `main`, at its default window size, on a
virtual X display. It is the same desktop build the Flatpak packages, but not
the installed Flatpak itself.

A bare headless runner makes the app look broken, because it has no desktop
fonts and no GNOME session. These are what it takes to look like the real
window:

- the Inter font as the default sans (close to what GNOME ships)
- a window manager that reports itself as `GNOME Shell`, so the runner picks
  its GTK header bar (`linux/runner/my_application.cc`)
- the dark GTK theme, with only a close button in the header
- an unlocked keyring, otherwise the app waits behind a password prompt
- PulseAudio or PipeWire with one output, so playback really runs

A real GNOME or KDE session works just as well. CI doesn't take these, on
purpose: somebody has to look at them before they go in a listing.

The library is made up: the artists, albums, covers, sounds and lyrics were
all generated for these pictures, so there is nothing to license.

## What to capture

Only features that are actually validated on Linux. The point of #450 is that
the listing must not promise things nobody has run.

| Shot | View | Why it belongs |
| --- | --- | --- |
| 1 (default) | **Library**, albums with one open | What the app is for, and covered end to end by the sandbox smokes |
| 2 | **Now Playing** with artwork and the transport | Playback is validated on the packaged libmpv (#446) |
| 3 | **Lyrics** following the song | Read from an `.lrc` file next to the song |
| 4 | **Settings**, output device and equalizer | Desktop-specific, and it shows the sound options |

Leave out anything server-backed (Jellyfin, Navidrome/Subsonic, Plex) and the
Downloads view until a server has been used from the installed Flatpak. Same
for Android-only features.

## Rules for the content on screen

From #437, and they matter:

- **No private information.** No server hostnames or IP addresses, no
  usernames, no tokens, no personal filesystem paths in a visible breadcrumb or
  title bar.
- **Sample library, real files.** Use a folder of music you are happy to show.
  Album and artist names are visible and permanent once published.
- **One window size for the whole set**, so the images do not jump in the
  carousel. `1180x780` is the app's own default (`kDefaultWindowWidth` and
  `kDefaultWindowHeight` in `linux/runner/my_application.cc`), and it is a
  sensible choice: it is what a first-run user actually sees.
- **One theme for the whole set.** Pick light or dark and stay there.
- **No window shadow or desktop wallpaper** around the app if you can avoid it.
  Capture the window itself, not the screen.

Take them at 100% display scale unless you are deliberately showing HiDPI. The
scaling matrix in [hidpi-and-scaling.md](../../linux/hidpi-and-scaling.md) covers whether
the UI holds up; screenshots are not the place to prove that.

## Where the files go

Put the PNGs in `docs/screenshots/`, named for what they show:

```
docs/screenshots/library.png
docs/screenshots/now-playing.png
docs/screenshots/lyrics.png
docs/screenshots/settings-audio.png
```

PNG, no alpha channel. Keep them under about 1 MB each; they are committed to
the repository and mirrored by Flathub on every build.

## Referencing them

They go in the `<screenshots>` block of
`linux/packaging/io.github.thezupzup.linthra.metainfo.xml`, after
`<content_rating/>` and before `<releases>`, one caption and one image each.

**Pin the URLs to a commit on `main` or to a tag, never to a branch.**
`raw.githubusercontent.com/.../main/...` would let a later commit silently
change the images behind a published listing. Change the pin when the
screenshots are refreshed, not otherwise.

Captions are worth writing properly: software centres show them under each
image, and they are the only prose most people read.

## Verifying

```sh
appstreamcli validate --pedantic linux/packaging/io.github.thezupzup.linthra.metainfo.xml
python3 scripts/check_release_metadata_sync.py
```

`appstreamcli` checks the markup. It does not check that the URLs resolve, and
that is the half that fails a submission, so also run the real linter, which is
the authority here:

```sh
python3 scripts/flathub_builder_lint.py appstream <built-repo>
```

CI runs it on every Flatpak build; see
[flathub-builder-lint.md](flathub-builder-lint.md). The PNGs have to be on
`main` before the URLs can point at them, so a refresh takes two pull requests:
the images first, then the URLs.

## Refreshing later

Retake the whole set rather than one image. A carousel where three shots are
from one release and one is from another looks worse than four slightly dated
ones, and the theme and window size will not match.

## Related

- [flathub-builder-lint.md](flathub-builder-lint.md), the linter that gates this
- [hidpi-and-scaling.md](../../linux/hidpi-and-scaling.md), whether the UI holds up at other scales
- [flathub-update-process.md](flathub-update-process.md), publishing a new version
