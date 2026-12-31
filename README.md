# Linthra

[![License: AGPL-3.0-or-later](https://img.shields.io/badge/License-AGPL--3.0--or--later-brightgreen.svg)](./LICENSE)
[![Platform: Android](https://img.shields.io/badge/platform-Android-3ddc84.svg)](#install)
[![Platform: Linux](https://img.shields.io/badge/platform-Linux-FCC624.svg)](#install)
[![Built with Flutter](https://img.shields.io/badge/built%20with-Flutter-02569B.svg)](https://flutter.dev)
[![Latest release](https://img.shields.io/github/v/release/TheZupZup/Linthra?label=release&color=7C5CFF)](https://github.com/TheZupZup/Linthra/releases/latest)
[![Releases](https://img.shields.io/badge/download-releases-blue.svg)](https://github.com/thezupzup/linthra/releases)

[![Get it on Google Play](https://img.shields.io/badge/Get_it_on-Google_Play-34A853?logo=googleplay&logoColor=white)](https://play.google.com/store/apps/details?id=io.github.thezupzup.linthra)


![Linthra](fastlane/metadata/android/en-US/images/featureGraphic.png)

### Your music, your server.

**Linthra is an open-source music player for people who keep their music on
their own devices or self-hosted servers.** Android is the mature mobile target,
and native Linux desktop support is now available for early testing. Linthra
plays local files and streams from your own Jellyfin, Navidrome / Subsonic, or
Plex server. No ads, no tracking, no account.

## Features

- Plays music from a folder on your phone. Uses the Android folder picker, so
  it never asks for a broad storage permission.
- Streams from your own Jellyfin, Navidrome / Subsonic, or Plex server.
  Streaming is the default and nothing is downloaded unless you ask for it.
- Offline cache: download the tracks you want, Wi-Fi only by default, with a
  size limit and "Keep offline" pinning.
- Chromecast, without giving it your server or your login: the music goes
  through your phone. No Google Play Services needed. See [Cast](docs/features/cast.md).
- Android Auto.
- Android Automotive OS, in cars that run apps themselves (a
  [build of its own](docs/development/android-automotive.md)).
- Queue, playlists and favorites. Playlists and hearts sync both ways with
  Jellyfin and Navidrome, and also work without a server.
- Smart mixes (recently played, most played, never played). Built from
  listening data that stays on the device.
- Background playback with lock-screen, Bluetooth and headset controls,
  shuffle, repeat, and synced lyrics.
- Themes and launcher icon switching.

Each of these has its own page in [the docs](./docs/README.md).

## Two builds

Linthra comes in two flavours. The F-Droid build is fully free and open: no
account, no GitHub sign-in, all the music features, and the built-in themes
(Classic, Neon, Gold, and Black & White). That's the complete player, and it
stays free.

The universal APK from GitHub Releases and the Google Play bundle have everything the F-Droid one has, plus the custom colour
palette for supporters. It unlocks when you sponsor the project for at least
$3 USD per month, after you choose to connect your GitHub account.

**Why isn't the palette on F-Droid, even as a paid option?** Because I want the F-Droid build to stay fully libre: no paywalled features, no code that phones a proprietary service like GitHub. That's what an F-Droid build should be, and I'd rather keep it clean than bend it. So the F-Droid build gives you the complete player for free, and the custom palette lives in the GitHub and Google Play builds for supporters.

And it's not DRM. Linthra is open source. If you really want the palette, you
can clone the repo and build it yourself. The $3 isn't locking you out; it's a
way to support the project and get the official supporter build without the
hassle. If Linthra is useful to you, sponsoring genuinely helps: it tells me the
work matters and keeps me building it. And if you just want a clean libre player
with no account, the F-Droid build is yours, free, for good.

## Screenshots

![Linthra on Linux, playing an album from Navidrome with synced lyrics](docs/images/screenshots/linux-demo.webp)

| Library on Linux | Synced lyrics |
| --- | --- |
| ![Library on Linux](docs/screenshots/library.png) | ![Synced lyrics on Linux](docs/screenshots/lyrics.png) |

| Welcome | Choose your source | Now Playing |
| --- | --- | --- |
| ![Welcome](docs/images/screenshots/01-welcome-v020.webp) | ![Choose your source](docs/images/screenshots/02-source-chooser-v020.webp) | ![Now Playing](docs/images/screenshots/03-now-playing-v020.webp) |

| Branding | Offline downloads | About v0.2.0 |
| --- | --- | --- |
| ![Branding](docs/images/screenshots/04-branding-v020.webp) | ![Offline downloads](docs/images/screenshots/05-offline-downloads-v020.webp) | ![About v0.2.0](docs/images/screenshots/06-about-v020.webp) |

## Install

**Android (recommended):** [Install Linthra on Google Play](https://play.google.com/store/apps/details?id=io.github.thezupzup.linthra)
for automatic Store updates. Google Play reviews can take longer than GitHub releases.

**Direct downloads:** [GitHub Releases](https://github.com/TheZupZup/Linthra/releases/latest)
has the latest official signed Android APKs and Linux builds.
[F-Droid](https://f-droid.org/packages/io.github.thezupzup.linthra/) remains
an alternative; its builds and updates may arrive later.

> **Don't mix Android install sources.** Play, GitHub, and F-Droid packages
> may use different signing keys. Switching sources can require a reinstall;
> stick with one source for updates.

### Official channels only

Linthra is only distributed through F-Droid, GitHub Releases, and Google Play
once it is live. Any other site, app-preview service, or third-party host
running or listing Linthra is not sanctioned and not controlled by this
project: its behavior, tracking, or hosting infrastructure is outside
Linthra's privacy guarantees. If you spot one, please
[open an issue](https://github.com/TheZupZup/Linthra/issues) or contact me
before trusting it with a real server connection.

To install the GitHub APK and get updates outside Google Play, use
[Obtainium](https://github.com/ImranR98/Obtainium):

1. Install Obtainium.
2. Tap **Add App** and paste the source URL:
   `https://github.com/thezupzup/linthra`
3. Install the latest release. Obtainium handles updates from then on. (Enable
   **"Include prereleases"** only if you want to test pre-release builds.)

Or download the `.apk` from the
[latest release](https://github.com/thezupzup/linthra/releases/latest) and open
it on your phone.

For Linux, the easiest install is the `.flatpak` bundle on the same Release
(`Linthra-<tag>-x86_64.flatpak`). Open it with a software centre that handles
Flatpak bundles, or install it from a terminal:

```sh
flatpak install --user Linthra-<tag>-x86_64.flatpak
```

It brings its own GTK and libmpv, so there is nothing else to install, and
Linthra appears in the application launcher like any other app. Linthra is
**not on Flathub yet**; this bundle is the recommended install until it is.

The native archive `Linthra-<tag>-linux-x64.tar.gz` is still published for
anyone who wants the plain build. It needs the runtime packages listed in
[docs/linux/desktop.md](docs/linux/desktop.md), which also covers both
install routes and native development.

Notes:

- Android Auto only shows sideloaded media apps after a one-time developer
  toggle. See [docs/features/android-auto.md](docs/features/android-auto.md).
- To build from source, see
  [docs/development/setup.md](docs/development/setup.md).

## Supported sources

| Source | Status |
| --- | --- |
| **Local files** | ✅ Scan a folder, play directly (SAF, no broad permission) ([docs](docs/features/local-music.md)) |
| **Jellyfin** | ✅ Stream, cache, cast, playlists & favorites ([docs](docs/servers/jellyfin.md)) |
| **Navidrome / Subsonic** | ✅ Stream, cache, cast, lyrics, playlists & favorites, two-way sync ([docs](docs/servers/overview.md)) |
| **Plex** | ✅ Browse, stream & cache from your own Plex Media Server ([docs](docs/servers/plex.md)) |
| **WebDAV / NAS** | ✅ Stream the music on a NAS, Nextcloud or any WebDAV server, read-only, sorted by the files' own tags, with covers and lyrics, downloads for offline listening, playlist import and cast ([docs](docs/servers/overview.md#webdav--nas)) |

## Privacy

Linthra does not send telemetry or analytics.

- Bug reports are built locally and only sent if you open the prefilled issue
  yourself.
- Downloads only happen when you start them, or for a playlist you chose to
  always keep offline.
- Minimal permissions: playback, notifications and network. Picking a folder
  needs no storage permission. The optional "All music on this device" mode
  asks only when you choose it: for Android's "Music and audio" permission on
  Android 13+, or the older storage permission on Android 12 and below, which
  covers more than music.
- The server password is used once to get a token, then discarded. The token
  is stored encrypted and never logged. The one exception is Subsonic's opt-in
  legacy sign-in for servers like Nextcloud Music that refuse tokens: it keeps
  the password encrypted on the device and only works over https.

Details are in [PRIVACY.md](./PRIVACY.md) and the provider docs.

## Album artwork

Linthra displays artwork from your local music files and the music servers you
choose to connect. It does not search public artwork databases for missing
commercial covers or bundle third-party commercial album artwork with the app.

We're open to working with rights holders and official artwork providers.
Before integrating a provider, Linthra would require a signed agreement with
the rights holder or authorized provider, reviewed by legal counsel, that
explicitly permits in-app display and local caching under terms compatible
with an open-source, privacy-first player. To discuss an agreement, contact
[support@linthra.ca](mailto:support@linthra.ca).

We plan to support authorized artwork APIs once those contracts are in place.
These integrations would include per-provider expiration and revocation controls
and removal of artwork cached under an expired or revoked permission, without
interrupting music playback. This is not implemented yet.

See the [artwork and copyright policy](docs/features/library.md#album-artwork-and-copyright).

## Contributing

Testing against your own server, screenshots, and doc fixes are useful
contributions, not just code. [CONTRIBUTING.md](./CONTRIBUTING.md) covers
setup. The [contributor roadmap](docs/development/contributor-roadmap.md) lists where
help is needed. To support development, see
[docs/SUPPORT.md](./docs/SUPPORT.md).

## Roadmap

See [docs/roadmap.md](./docs/roadmap.md). In short: keep Android stable, deepen
the native Linux desktop experience, and finish Flatpak/Flathub packaging while
continuing backup/restore and optional Linthra Connect work. Linthra always
works on its own: no Docker, no account, no required pairing.

## Documentation

Everything is indexed in [docs/README.md](./docs/README.md): setup,
architecture, and a page per feature.

## License

[AGPL-3.0-or-later](./LICENSE)

Linthra moved from MPL-2.0 to AGPL-3.0-or-later. Releases published before that
change - up to and including **v0.2.4** - remain under the MPL-2.0 terms they
were published under; that text is preserved at
[docs/licenses/MPL-2.0.txt](./docs/licenses/MPL-2.0.txt). See
[docs/audits/license-transition.md](docs/audits/license-transition.md).

Vendored third-party code in `third_party/` keeps its own upstream license.
