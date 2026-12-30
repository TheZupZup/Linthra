# Network smoke test

Reading the code says which addresses are in it. This runs the app and looks at
where it connects, from outside, with `strace`.

| Run | What it does | What passes |
| --- | --- | --- |
| `clean` | Starts the bundle people install with an empty profile, and leaves it on its first screen for 40 seconds | No internet connection, no name looked up |
| `server` | Starts the real app, signs in to a small Subsonic server on the same machine, syncs it, plays a song and waits for what follows | Connections to that server's address and port, and to nothing else |

Both run in the Linux desktop build on every pull request and every release.
To run them yourself, on Linux with `strace`, `xvfb` and `xwininfo`:

```bash
flutter build linux --release
bash scripts/linux_network_smoke.sh clean build/linux/x64/release/bundle/linthra

flutter build linux --release --target=tool/linux_network_smoke.dart
bash scripts/linux_network_smoke.sh server build/linux/x64/release/bundle/linthra
```

The second run fails if `strace` missed the connection to the server, so a
watch that sees nothing can't pass for an app that does nothing. The app keeps
its data in a throwaway folder and never touches your own profile.

## Limits

- It is the Linux app. Android shares the Dart and Rust code, but its player
  and its system libraries aren't watched here.
- It covers a first launch and one Subsonic server. It doesn't open the cast
  device list, turn on online lyrics or connect GitHub, which do contact other
  addresses once you ask: see [network destinations](network-destinations.md).
- Something that waits longer than these runs, or for a date, wouldn't show.
