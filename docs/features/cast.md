# Cast / Chromecast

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
