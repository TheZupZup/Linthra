# Android Automotive OS

Cars with Android Automotive OS run apps themselves, without a phone. Linthra
has a build for them. It is not [Android Auto](../features/android-auto.md),
which shows the phone's app on the car's screen and hasn't changed.

The car draws the library and the player with its own media app, from the same
media service Android Auto uses. Linthra only draws one screen, for signing in
and a few settings, and the car opens it when parked.

## Building it

```bash
flutter build appbundle --release --flavor automotive
# build/app/outputs/bundle/automotiveRelease/app-automotive-release.aab
```

The `automotive` flavor only exists in Gradle while it is being built
(`android/app/build.gradle` reads the name Flutter passes). So the phone's
commands, outputs and the F-Droid recipe stay as they were. Opening the Android
project in Android Studio shows the phone build, for the same reason.

What the car build has of its own:

- `android/app/src/automotive/`: its manifest, icons, and three Kotlin files
  (starting the engine with the media service, the settings activity, the
  sign-in button).
- `lib/features/automotive/`, `lib/app/car_application.dart` and
  `lib/core/services/car_session.dart`: the screens, and what the shared media
  service does differently in a car.
- `androidx.media`, already in the app through `audio_service`. No Google Play
  services, no car library, nothing that reports anything.

Everything else is the phone's code: the Rust core, playback, adaptive
streaming, retries, downloads and the catalog.

## Google Play

`Android Release Build` signs the car bundle next to the phone's and keeps it as
the `linthra-release-signed-automotive-aab` workflow artifact. Nothing sends it
to Google Play or attaches it to the GitHub Release. Upload it by hand to the
Automotive OS track in Play Console.

- Its version code is the phone's plus 1,000,000,000. Google Play keeps one list
  of codes per app and refuses one it has seen.
- The listing needs screenshots from a car: at least two portrait (800 x 1280)
  and two landscape (1024 x 768). The CI job below
  keeps landscape ones. The portrait ones have to come from an emulator with a
  tall screen.
- Reviewers need a server to sign in to, as for the phone
  ([review notes](../distribution/google-play/review-notes.md)).

## What it does

- **Browsing:** Favorites, Playlists, Library (songs, albums, artists)
  and Offline. Four tabs is the most a car shows.
- **Signing in:** Navidrome / Subsonic, Jellyfin, Plex and WebDAV. While nothing
  is set up, the car shows a message with a Sign in button.
- **Offline:** playlists are ticked in Settings, Offline music. They play
  without a connection. Downloads wait for Wi-Fi unless mobile data is allowed on
  that same screen.
- **Voice:** "play something by ..." reaches Linthra through the car's own
  assistant. The matching is in the Rust core
  (`native/linthra_core/src/voice_search.rs`), and nothing is sent anywhere.
- **Audio focus:** the same as on the phone. A call or a spoken direction pauses
  or lowers the music, and it resumes if it was playing.
- **Ignition:** the car starts Linthra's service again and finds the last queue,
  song and position, paused. It never starts to play by itself. The car decides
  whether to resume.
- **Weak or no signal:** the phone's buffering, retries and lower quality on a
  slow link. Lists refresh when the connection comes back.

## Testing it

`.github/workflows/android-automotive.yml` runs on every pull request that
touches the app. It builds the bundle, holds its manifest to
`android/manifest-baseline-automotive.txt`, then installs a release build on
Google's Automotive OS emulator and uses it through the car's media app: sign
in, browse, play, the steering wheel's buttons, and coming back after the
process ended. The driver, with its own small music server, is
`tools/car_smoke`. Its screenshots are in the run's artifacts.

To run it here, start an emulator with an Automotive OS image from Android
Studio, then:

```bash
flutter build apk --release --flavor automotive --target-platform android-x64
cargo run --manifest-path tools/car_smoke/Cargo.toml -- \
  build/app/outputs/flutter-apk/app-automotive-release.apk car-screenshots
```

The APK has to be signed for that, see
[release signing](../distribution/release-signing.md). The tool removes Linthra
from the emulator first.

## Limits

- No music from the car's own storage or a USB drive, no Cast, no audiobooks,
  lyrics or equalizer.
- Covers of server albums may be missing in the lists. Cars are only asked to
  load pictures an app serves itself, and Linthra gives the lists the server's
  address. The player's cover is fine.
- The library is read again in full from the server's Sync button. Playlists
  and favorites refresh by themselves.
- The Sign in button is added to `audio_service`'s session by reflection. If an
  update breaks that, the message stays and the car's settings button still
  opens the sign-in.
- A server at home is only reachable from the car if it is reachable from the
  internet or through a VPN the car can run. Certificates have to be ones the
  car trusts, and many cars don't let the owner add one.
- Cars in Portuguese show the car's own sentences in English for now.

## To check in a real car

An emulator has no ignition, no radio and no calls. Before a public release:

1. Switch the car off and on during a song, after a minute and after a night.
   The song is there, paused or resumed as the car wants, never twice.
2. Take a call and follow spoken directions while music plays.
3. Drive through a tunnel or a dead spot, online and with an offline playlist.
4. Drive off with Settings open. The car must cover it.
5. Use the steering wheel's buttons, the rotary knob if there is one, and the
   car's assistant.
6. Sign in with the car's keyboard, on each server type in use.
7. Switch drivers. Each one has their own sign-in and downloads.
8. Go from the radio to Linthra and back.
9. Look at every tab by day and by night, on a wide and on a tall screen.

## Sources

- https://developer.android.com/training/cars/media/automotive-os
- https://developer.android.com/docs/quality-guidelines/car-app-quality
- https://developer.android.com/training/cars/distribute
- https://developer.android.com/training/cars/testing/emulator
