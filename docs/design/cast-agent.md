# The cast agent

How casting works underneath, and why a Chromecast never gets to see your
server. What it looks like from the outside is in
[Cast](../features/cast.md).

## The idea

A Chromecast downloads what it plays by itself. The usual way to cast is to
give it the music server's stream address, and that address carries the
account's login. The device runs Google's software, so from then on the login
is outside your home's control.

Linthra puts an agent in between, in the Rust core
(`native/linthra_core/src/cast/`):

```
music server  <---  Linthra agent (on the phone)  <---  Chromecast
   login, server address      http://<phone>:<port>/cast/<random token>
```

The device is given addresses on the phone, one random token per track and per
cover. The agent fetches the real thing and passes it on. There is no other
path: the Cast connection belongs to the agent, so no part of the app can send
the device anything else, and when the agent can't listen there is no casting.

## What the device learns

| | |
| --- | --- |
| The server's address, account, login or tokens | Never |
| Which server software it is | Not told. The device gets the type, the length and the range, and no other response header |
| The phone's address on the home network | Yes, it downloads from it |
| Title, artist, album and cover | Only with the switch in the cast sheet on, off by default |
| What is written inside the file (tags, cover, buyer, comments) | Blanked on the way, for the formats [below](#what-is-written-inside-the-file) |
| The music, its length and its content type | Yes, it plays it |
| The queue, the library, other tracks | No |

The device's player is Google's own (the default media receiver). Linthra
can't know what that software reports to Google, so assume Google gets all of
what the device gets. Left on their defaults, that is a sound, how long it is,
and an address on a home network. It says neither where the music comes from nor
whose it is, but a song can be recognised by its sound, and nothing that plays
on a Chromecast can avoid that.

## A session, step by step

1. **Connect.** TLS to the device's port 8009. Only private and link-local IPv4
   addresses are accepted, for the device and for the phone's own end.
2. **Prove.** The agent sends a random nonce and asks for device
   authentication. Nothing else is said until the answer checks out.
3. **Compare.** A device used before has to have the same key as then.
4. **Launch** the default media receiver, and wait for the answer to that very
   request.
5. **Load.** The audio is published on the relay and its address sent, with the
   cover and the other details only when they may be shown. Pausing, seeking and changing track while a load is on its way are
   kept and applied once it settles.
6. **Leave.** The player is stopped, the relay closed, every download cut.

`session.rs` is that order as a state machine without a socket or a clock:
bytes, commands and the time go in, bytes and events come out. `agent.rs`
connects it to the real ones.

A device that is silent for 15 seconds is gone. A playing one is asked for its
position every 10 seconds, a paused one never; it reports changes by itself.

## Is it a genuine Cast device?

Anything on the network can call itself "Living room TV". So the device signs
the nonce and its own TLS certificate with the key its manufacturer put in it,
and the agent checks (`device_auth.rs`, `certificate.rs`):

- the TLS peer holds the key of its certificate, and that certificate has no
  more than four days left. Real ones last two; a longer one could be somebody
  else's recording;
- the nonce, when the device sends one back, is ours. Old devices send none.
  That is accepted, because the signature still covers this connection's
  certificate;
- the signature fits the device certificate's key (RSA of at least 2048 bits,
  SHA-256, or SHA-1 for old devices);
- the device certificate leads to one of the two Google roots below, through
  certificates that may issue others, and may itself be used for this. The path
  is checked by `rustls-webpki`, the library rustls uses for HTTPS. Only what it
  doesn't know is ours: SHA-1 signatures of old devices, key usage, and which
  day an old certificate is judged on;
- neither it nor its issuers were revoked. The device sends a list, which
  counts when Google signed it and it is current. The list Chromium ships is
  always checked as well, so sending none hides nothing.

The rules follow Chromium's, including its answer to the expiry of March 2025:
a device intermediate that was made for many years ran out then, and stopped
older Chromecasts in every app that took its date literally. Certificates
issued for that long get 15 more years, as in Chromium.

| Root | SHA-256 |
| --- | --- |
| Cast Root CA | `809af14700b3fe2611ad597eb1584d6354313b64ccdb3390f097fa3e5826d6ca` |
| Eureka Root CA | `caf6d1e37b532203e01a76bf07187bb731ccd38801565ab2211a2c0ab7f3bc46` |
| Cast CRL Root CA (lists only) | `8b77c60291f9d62764613083f49750b1c5caac2d9efbe5a28edf301f9d84831d` |

Where they come from is in
[their folder](../../native/linthra_core/src/cast/roots/README.md).

## Is it your device?

The proof says "a genuine Chromecast", not "yours". The first time a device is
used, the SHA-256 of its key is remembered under the id it announces. Later it
has to be the same key, or the session ends before anything is played or shown
on it, and the app says that this isn't the device it knew. "Forget this
device" in the cast sheet is the way out after replacing one.

There is no question to answer on first use: nobody can compare a fingerprint
with a speaker. A stranger's genuine Chromecast picked by mistake the first
time gets that session's music, and still no login. When what was remembered
can't be read or written, the device is refused.

## The relay

`relay.rs`, a small HTTP server that only runs during a session.

- It listens on the phone's end of the connection to the device, so not on
  mobile data or a VPN, and answers only the device it is connected to.
- Addresses hold 256 random bits. One works from the moment its track is
  offered until the device has moved on to the next one, and no longer than
  the session. Taking one back also ends the downloads that use it, on the
  device's side and on the server's.
- `GET` and `HEAD` only, single byte ranges only, 16 connections at most. A
  request has 10 seconds to arrive in full. A download is let go once the device
  has taken nothing for 5 minutes. It is that long because devices read ahead
  and then leave a download alone.
- It is plain HTTP, because a Chromecast refuses a certificate the phone made
  itself. Somebody who can listen in on the home network can hear the music
  and copy a token that dies with the session. They can't get the login.
- Redirects are followed only on the same server: same host and port, or from
  HTTP to HTTPS on the same host. Never from HTTPS to HTTP.
- Only audio and pictures of known types are passed on, and never something
  that starts like a page, a document or a playlist, whatever the server calls
  it. The type and length are written anew, no header of the server's is
  copied, and a part has to be the part that was asked for. Anything else is an
  error that says nothing about what the server answered.

### What is written inside the file

A music file says what it is: title, artist, cover, the comments of whoever
ripped it, and in a bought M4A the buyer's name and account. `blanks.rs` finds
these parts, and the relay sends zeros or spaces in their place.

- Every byte keeps its position. Lengths, ranges and seeking stay the same, and
  so does the sound: nothing is decoded or rewritten.
- It reads as little as it can: the first 64 KB, and the few places these lead
  to, such as the end of an MP3 or an M4A. There are limits on how much, so a
  broken file can't keep it busy.
- MP3 (ID3v1, ID3v2, APE), FLAC, Ogg, Opus, M4A and WAV are covered. Others,
  such as WebM, pass as they are.
- When the server can't send parts of a file, only what the first 64 KB show is
  blanked.
- When the beginning can't be read, the device gets an error and not the file
  with its tags in it.

## The app's side

What casting does is decided in the core as well. `desk.rs` holds the whole of
it: what to play (the current track when connecting, from where the phone was,
and each new current track after that), when the phone goes quiet (once the
device took a track, not before), when it gets playback back (paused, at the
device's last position), the list of devices, the volume while it is being
dragged, and what the sheet says. It is a state machine like `session.rs`: it is
told what happened, and answers with steps. `office.rs` puts it together with
the agent, so an address the app looked up never comes back to it.

`DefaultCastService` in Dart carries the steps out, one after the other: ask for
the network permission, search, read or write a remembered device, look up a
track's address, show the state. `CastDiscovery` (mDNS through `bonsoir`) finds
the devices. Everything it reports is checked in the core.

Android and iOS cast. Linux has no way to find devices yet that works without
installing something.

## Limits

- IPv4 only.
- A phone may put Linthra to sleep when it is paused with the screen off. The
  session can then be lost, and playback comes back to the phone, paused.
- Files on the phone aren't cast. The relay could serve them; that is not
  built.
- Plex isn't cast yet.

## Tests

`device_auth_test.rs` makes its own roots and devices and breaks one thing at a
time, down to every byte of a device certificate. `session_test.rs` plays the
device's side of the conversation in any order. `relay_test.rs` puts stuck, slow and unwanted
receivers on the relay, and servers that answer the wrong thing. `blanks_test.rs`
blanks the tagged files of the tag tests and looks for anything left.
`desk_test.rs` makes everything happen in random order, taps, losses and late
answers included, and checks after each step that there is one session at most, that a
device gets nothing before it proved itself, and that the phone isn't silent for
nothing. `CAST_RUNS` widens it. `agent_test.rs` runs the whole
agent against a made-up Chromecast and music server on real sockets, and checks
that neither the login nor the server's address is in anything the device
receives.

They can't replace a real device. The pass to do with one is in the
[manual checklist](../development/manual-test-checklist.md#4-cast--chromecast).
