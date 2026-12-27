# Cast / Chromecast

> **Casting is temporarily unavailable.** It is switched off in shipped builds
> while a reported security issue is resolved. Local playback, downloads, and
> every server integration are unaffected, and your queue and settings are
> untouched. See [Temporary containment](#temporary-containment) below, and
> issues [#572](https://github.com/TheZupZup/Linthra/issues/572) and
> [#575](https://github.com/TheZupZup/Linthra/issues/575). The rest of this page
> describes how casting works and will work again once it is restored.

Linthra can play your Jellyfin and Navidrome/Subsonic music on a **Chromecast**
or another Google Cast speaker, TV or display. It needs **no Google Play
Services and no Google SDK**, so it works the same on an F-Droid or sideloaded
build.

**Your server and your login stay on your phone.** A Chromecast downloads what
it plays by itself, and most apps give it the server's address with your login
in it. Linthra doesn't: the device only ever gets an address on your phone, and
Linthra passes the music on.

## Using it

1. Be on the **same Wi-Fi** as the device.
2. Play a track from Jellyfin, Navidrome or another Subsonic server.
3. Tap the **cast icon** in Now Playing and pick a device.
4. The music goes on there from where the phone was, and the phone goes quiet.

Play, pause, seek, skip, repeat and the queue all work as usual, for the device.
The sheet also has the device's own volume and mute. When you disconnect, or
the device goes away, the phone takes over at the same spot, **paused**.

The phone has to stay on the network while casting, because the music goes
through it.

## What the device gets to know

| | |
| --- | --- |
| Your server's address | No |
| Your account, password or tokens | No |
| Your library or queue | No |
| Title, artist, album, length and cover of what is playing | Yes, it shows them |

The last row is worth knowing: the device runs Google's software, and Linthra
can't tell what that reports. Assume Google can see what is on the screen, and
not where it comes from or whose it is.

Before a device is told anything, it has to prove that it is a genuine Google
Cast device. Linthra then remembers it. If another one answers to the same name
later, you are told and nothing is played on it. After replacing a device, use
**Forget this device** in the sheet's menu for it.

How all this works is in [the cast agent](../design/cast-agent.md).

## Good to know

- **Files on the phone can't be cast yet**, nor music from Plex or
  Audiobookshelf. The sheet says so, and the phone keeps playing.
- **No device in the list?** It has to be on the same network, and guest or
  "isolated" Wi-Fi often hides devices from each other. On Android 17 and
  later, Linthra also needs the *Nearby devices* permission, which it asks for
  when you open the sheet.
- **A VPN on the phone** can keep it from reaching devices on your Wi-Fi.
- **A long pause with the screen off** can end the session, when Android puts
  Linthra to sleep. Playback is then back on the phone, paused.
- **Some formats** aren't played by every device. What a device refuses goes
  back to the phone with a message.
- **On Linux** casting isn't available yet.

## Receiver app name / logo (branding)

The device shows "Default Media Receiver", not Linthra's name or logo. That name
belongs to the player running on the device, and Linthra uses the one Google
ships on all of them. A player of our own would have to be registered with
Google and hosted somewhere, which is one more party that could see what you
play.

## Temporary containment

Casting is withheld from production builds by `CastContainment` while a reported
security issue is resolved. The report, its assessment, and the requirements a
restoration has to meet are held in the repository's private security advisory
and are not reproduced here, in the code, or in pull requests, until coordinated
disclosure. If you are picking this work up, ask a maintainer for advisory
access rather than inferring the details from the code.

It is enforced at three independent layers, because a containment one edit can
undo is not a containment:

1. **Production wiring** - `containedCastServiceOverride` binds
   `UnavailableCastService` on every platform. No live backend is constructed,
   so there is nothing to discover or connect with.
2. **Search and connection** - `BonsoirCastDiscovery` refuses to search and
   `AgentCastTransport` refuses to open a session. Re-wiring the service on its
   own, or injecting the transport from somewhere else, still cannot reach a
   receiver.
3. **Media handoff** - the session refuses to hand media to a receiver,
   so a session obtained some other way is still given nothing.

`CastContainment.isActive` is a compile-time constant. There is deliberately no
setting, environment variable, or debug affordance that flips it: an unreviewed
runtime switch would be a second production path with none of the review the
restoration requires.

What demonstrates the containment is the test suite: the production-wiring tests
build the real override list per platform and drive the service, and the
containment tests call the search and the transport directly. `scripts/check_cast_containment.py`, which also
runs in CI, is a much weaker tripwire on top of that - it matches source patterns
and only catches the obvious removals it knows about. Its limitations are written
down in the script itself; it is not evidence that casting cannot be reached.

Both of those look at the source tree. A release also has to answer a different
question - is the safeguard in the file people actually install? - so
`scripts/verify_release_containment.py` reads the compiled Dart inside the built
APK/AAB/tarball, and the release workflows run it before an artifact is uploaded
and again on the published assets. The shipped `v0.2.6` artifacts and their
SHA-256 digests are recorded in
[release-artifact-verification.md](../distribution/release-artifact-verification.md).

In the app, the cast button stays visible but muted and the sheet says casting is
temporarily unavailable - it does not claim the platform is unsupported, which
would be untrue on the phones this affects.

### Restoring casting

Restoration is a separate, reviewed change, not a revert. Its requirements are
tracked publicly in [#575](https://github.com/TheZupZup/Linthra/issues/575), and
in detail in the private advisory, which is where that work is reviewed before
anything is restored. [#576](https://github.com/TheZupZup/Linthra/issues/576) is
an additional layer, not a substitute for it.

The code for it is in the tree: the [cast agent](../design/cast-agent.md). What is
missing before it can be switched on is an independent security review, and the
[pass on real devices](../development/manual-test-checklist.md#4-cast--chromecast).
Automated tests replace neither.

The reviewed restoration updates `CastContainment`, the production wiring, the
guards, `scripts/check_cast_containment.py` and
`scripts/verify_release_containment.py` in one pull request, and the privacy pages
that say casting is off.
