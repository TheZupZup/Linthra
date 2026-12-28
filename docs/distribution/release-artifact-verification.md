# Verifying a release's artifacts

A green CI run says the *tree* was in the state we think it was. It does not say
the file a user installs was built from that tree. For what a security promise
rests on, that gap matters, so the shipped file is checked too.

The promise here is the one about [casting](../features/cast.md): a Chromecast
never gets a server address or a login, and has to prove that it is genuine
before it gets anything. The [cast agent](../design/cast-agent.md) keeps it, so
what is checked is that the shipped app casts with that agent, and that the
agent trusts Google's roots and no others in their place.

## The check

`scripts/verify_release_cast.py` reads an APK, an AAB, the Linux tarball, or
the Linux `.flatpak` bundle, and looks in both of Linthra's own libraries, for
every ABI:

- **the compiled Dart** (`libapp.so`) hands casting to the core's `CastDesk` and
  has nothing of the Cast protocol in it;
- **the Rust core** (`liblinthra_core.so`) asks a device for its proof, and has
  the three root certificates in it, byte for byte as the source tree has them.

A `.flatpak` is an OSTree static delta rather than an archive, so it is unpacked
with the extractor in `scripts/flatpak_bundle.py`. That needs `flatpak` and
`ostree` on the machine running it, installs nothing, and touches no Flatpak
installation; a missing tool is an error, not a skipped check.

It prints each artifact's SHA-256, and `--json` writes the same record to a file.

Run it on a published release like this, from a checkout of the commit it was
built from (or give that checkout with `--tree`):

```sh
gh release download <tag> --repo TheZupZup/Linthra --dir /tmp/linthra-release
python3 scripts/verify_release_cast.py \
  --json /tmp/linthra-release/record.json \
  /tmp/linthra-release/*.apk /tmp/linthra-release/*.aab \
  /tmp/linthra-release/*.tar.gz /tmp/linthra-release/*.flatpak
```

### What it proves, and what it does not

It is a byte search. It says that the artifact was built from a tree with the
agent in it and with these roots. It cannot see a second way to cast under a
name it doesn't know, or what the code does with the bytes it finds.

The evidence for that is the test suite at the commit the artifact is built
from: the agent's own tests in `native/linthra_core/src/cast/`,
`test/app/production_cast_test.dart` for what a shipped build is wired to, and
`test/tooling/cast_agent_boundary_test.dart`, which keeps any other Cast client
out of the app. What this script adds is the one thing those cannot give: it
looks at the file that is actually distributed.

It fails closed. An artifact without one of the two libraries, an unknown file
type, an unreadable archive, or a tree it cannot tell what to expect from all
exit non-zero rather than reporting a pass.

## Where it runs

| When | Where | What it checks |
| --- | --- | --- |
| Every PR and push | `ci.yml` ▸ *Artifact checks* | The verifier's own tests (`test/tooling/verify_release_cast_test.py`), on synthetic artifacts, so a change that stops it catching a bad build is caught here. |
| Every release build | `android-release-build.yml` ▸ *Verify what the built artifacts cast with* | The APK/AAB in `dist/`, before they are uploaded anywhere. |
| Every Linux release build | `linux-desktop-build.yml` ▸ *Verify what the archive casts with* | The `.tar.gz`, before it is attached to the Release - the Release is already public by then, so an artifact that fails the check must never become downloadable from it. |
| Every Flatpak release build | `flatpak-build.yml` ▸ *Verify what the bundle casts with* | The `.flatpak` bundle, before it is attached to the Release, for the same reason. The bundle is also checked against its own manifest first (`scripts/flatpak_bundle.py verify`) - see [release-process.md §4b](release-process.md#4b-linux-flatpak-bundle-dispatched-alongside-the-android-and-linux-builds). |
| Stable publication | `publish-stable-release.yml` ▸ *Verify what the published artifacts cast with* | The assets downloaded back from the published GitHub Release, with every SHA-256 written into the job summary. |

Each of those release builds checks out the tag it is building, so the script
itself comes from a second, script-only checkout of the revision the workflow is
running from, and `--tree` points it at the *built* tree. Rebuilding an existing
release is still verified that way, against what that release had to be. A tag
from before `v0.2.6` has nothing to check: there the step says so and
continues.

## Record: `v0.2.6` (security maintenance release)

The containment landed in `fix(cast): disable casting in production pending a
security fix (#572, #573)` (PR #577) and shipped in `v0.2.6`, which also carried
the Linux and Android work already on `main`. No feature work was added to the
release for its own sake.

| Field | Value |
| --- | --- |
| Tag | `v0.2.6` |
| Commit | `f1d61f982b87665a95a447b47b49aa7fbf8aa046` |
| Version | `0.2.6+206999` (`pubspec.yaml`, mirrored by `AppInfo._devVersionName`) |
| Published | 2026-09-08 |
| Release notes | [docs/release-notes/v0.2.6.md](../release-notes/v0.2.6.md) |

Casting was switched off from this release until the
[cast agent](../design/cast-agent.md) replaced it. Every published asset was
downloaded from the Release and checked for that: the message saying so has to
be in the compiled app, and the old cast code must not be. Digests are of the assets as published:

| Asset | Bytes | SHA-256 |
| --- | --- | --- |
| `linthra-v0.2.6-release-signed.apk` | 69433151 | `3926bc77dc48a9ade7ed8d23c0f51c6072ae6c71e2a10baec3195a92667cfc6d` |
| `linthra-v0.2.6-release-signed.aab` | 66113660 | `97616d6b49fd43b2a856773ce496f24c4c461f37c8dc6dcd4dc7a98fe9ea707d` |
| `linthra-v0.2.6-arm64-v8a-release-signed.apk` | 24680721 | `a842079d61a4762c8cf02ea9f25005d11c562c3c7cfc074ebdf56e4fc4487c6a` |
| `linthra-v0.2.6-armeabi-v7a-release-signed.apk` | 22549117 | `8b7646b879a802bbab40ce3effd044c149e8b1a973aff73da3ba707d25f325e5` |
| `linthra-v0.2.6-x86_64-release-signed.apk` | 26244309 | `b8e80a7761952ea6d450e814c1940b187b288907ff6306ea4797ba799f3a6015` |
| `Linthra-v0.2.6-linux-x64.tar.gz` | 13243680 | `bd27149460c17effb7cc94182a9fe7f4cbdcac7335231c1f20e891ee15571f50` |

Payloads checked: `lib/{arm64-v8a,armeabi-v7a,x86_64}/libapp.so` in the universal
APK, the matching single payload in each per-ABI APK, `base/lib/<abi>/libapp.so`
in the AAB, and `Linthra-v0.2.6-linux-x64/lib/libapp.so` in the Linux bundle.
Every one carries the containment message and `UnavailableCastService`, and none
carries a live-cast marker.

### Distribution channels

| Channel | State |
| --- | --- |
| GitHub Release | Published, assets verified above. |
| F-Droid | F-Droid builds `v0.2.6` from source on its own infrastructure and signs with its own key, picked up automatically (`UpdateCheckMode: Tags` + `AutoUpdateMode: Version`; `metadata/io.github.thezupzup.linthra.yml` names `0.2.6` / `2069993`). It is on F-Droid's build cycle, not ours, so confirm the published version on f-droid.org rather than assuming the tag is enough. An F-Droid APK is built from the same tagged source as the verified GitHub asset, but is a different binary - verify it there by version, not by the digests above. |
| Google Play (closed testing) | Only ever receives the release-signed AAB from a tagged build, and only a non-production track ([Google Play publishing](google-play/publishing.md)). |

The user-facing message, the disclosure timing, and any credential-rotation
guidance are coordinated in the private advisory. Nothing in this repository
claims that exploitation or credential theft occurred; there is no evidence of
either, and saying otherwise without it would be its own harm.
