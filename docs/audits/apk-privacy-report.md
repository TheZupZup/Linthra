# APK privacy report

What an APK can access is decided when it is built: plugins add permissions and
components of their own to Linthra's manifest. So this is read out of the built
file, not the source.

## Read one yourself

You need Rust, and no Android tools:

```bash
cargo run --release --manifest-path tools/apk_privacy/Cargo.toml -- \
  report linthra-v0.3.0-release-signed.apk \
  --hosts scripts/network_destinations.json \
  --baseline android/manifest-baseline.txt
```

It prints the APK's SHA-256, version and signing certificate, every permission,
everything other apps can reach, the native libraries, any well-known tracking
SDK, and the web addresses written in the code. Releases from v0.3.0 on carry
the same report as `linthra-<tag>-release-signed-privacy-report.txt`, for the
universal APK and the three per-ABI ones.

It works on any Linthra APK, F-Droid's too. The certificate differs there,
since F-Droid signs with its own key.

## The manifest baseline

[`android/manifest-baseline.txt`](../../android/manifest-baseline.txt) lists the
permissions, components, intent filters, package queries and security settings
that were reviewed. The Android job of every pull request compares the merged
release manifest with it, and a release compares its APKs. Anything new fails
the check, and so does anything gone, whoever it came from.

When the change is meant, edit the baseline in the same pull request and say in
it what the line is for. To see what a build has now:

```bash
cargo run --manifest-path tools/apk_privacy/Cargo.toml -- manifest <apk or merged AndroidManifest.xml>
```

A permission change also needs the tables in the
[F-Droid](../distribution/f-droid/readiness.md) and
[Google Play](../distribution/google-play/readiness.md) checklists updated.

## Limits

- An SDK is found by the name of its classes. One that was renamed, or that
  isn't on the list in `tools/apk_privacy/src/strings.rs`, isn't.
- A web address in the list is only text. Most are documentation links in
  libraries, and being there doesn't mean the app contacts it. One put together
  while the app runs isn't there. See the
  [network smoke test](network-smoke.md) for what the app does contact.
- The certificate is read, not verified. `apksigner verify` does that, and
  Android does it when you install.
