# Casting (Phase 7): threat model and gate

Status: **not built.** The plan makes this a gate: nothing is built until you accept the risks below. Phase 6 (AirPlay and the output-device button) is built and does not need this: AirPlay is paired and encrypted by macOS, and this app opens no port for it.

## What casting would do

The Mac keeps playing and mixing, so AutoMix, the equaliser and normalisation all still apply. A tap after the main mixer captures the finished mix, it is encoded (AAC or FLAC) and served as a live stream by a local `NWListener`. The receiver is told to play that stream's address. The receiver never gets a YouTube address, cookies, the library or any account data. Local output is muted while casting.

## Who can do what on the LAN

Assume other devices on the same network are not trusted: guests on a shared Wi-Fi, a compromised phone or TV, a router with other tenants. Such a device can:

- see and send multicast traffic (SSDP, mDNS), so it can **advertise a fake receiver** or hide a real one;
- send packets to any port the Mac opens, so it can **try to read the stream or send commands**;
- on most home networks, **sniff or redirect unencrypted traffic** between the Mac and the receiver (open Wi-Fi, ARP spoofing on a shared segment);
- pretend to be the receiver's IP address.

What the Mac sends over casting is audio you chose to play. The worst realistic outcomes are therefore: someone else hears it, someone else takes over the receiver, or a fake receiver collects the stream. It cannot expose the library, history, cookies or account data, because none of those are ever on this path.

## Findings from Metrolist's own code (read before writing this)

I read `shared/src/jvmSharedMain/kotlin/com/metrolist/shared/cast/` in MetrolistGroup/Metrolist.

- **Google Cast: Metrolist does not verify the device.** `GoogleCastSession.connectSocket()` installs a trust manager whose `checkServerTrusted` does nothing, and there is no `deviceauth` exchange. The comment says receivers use self-signed certificates and the socket is limited to the address found by discovery. The plan assumed Metrolist checks Google's Cast root certificates; **it does not**, so there is nothing to copy for that part. Any device on the LAN that answers on port 8009 is accepted.
- **FCast:** `FcastSession` uses a plain `java.net.Socket()` with no TLS and no authentication.
- **DLNA and Sonos:** plain HTTP and SOAP to the address in the device's own description (`validatedLocalHttpUri` only checks that it is a local address). UPnP has no authentication or encryption.

## Requirements if any protocol is built

These apply to the stream server and are not negotiable:

1. The server runs only while a cast session is active, and stops when the session ends, the app quits or the feature is switched off. No Bonjour advertisement of it, ever.
2. It binds to the one LAN interface address used to reach the receiver, never `0.0.0.0` and never a VPN or public interface.
3. It accepts connections only from the receiver's IP address; everything else is closed without a reply.
4. It serves exactly one path containing a fresh random 128-bit token (`SecRandomCopyBytes`), generated per session; every other path returns 404. No listing, no other route.
5. Nothing besides the encoded mix is ever served.

Limits that remain even with all five: the stream is plain HTTP on the LAN (receivers cannot be expected to do TLS to a self-signed Mac), so someone who can sniff the LAN or spoof the receiver's IP can hear the stream while it plays. That is the accepted residual risk of any local cast.

## Per protocol

| Protocol | Authenticates the receiver | Encrypts control | Verdict |
|---|---|---|---|
| Google Cast (CASTV2, TLS to 8009) | Only if **device authentication** is implemented: the receiver signs a challenge, and its certificate chain must lead to a Google Cast root. Without it, a fake receiver on the LAN is indistinguishable. | TLS (control only; the stream itself is plain HTTP) | **Ship only with real device authentication** (X.509 chain check against pinned Cast roots through `SecTrust`, the `urn:x-cast:com.google.cast.tp.deviceauth` challenge/response). If a device fails it, show a warning and require explicit confirmation. Needs the Cast root certificates, which I would take from Chromium's published list; I cannot test it without a real Chromecast. |
| FCast | No | No (plain TCP) | **Leave out**, or ship with a visible "unencrypted" label behind the "less secure devices" switch. I recommend leaving it out. |
| DLNA / UPnP, Sonos | No | No | Behind a "less secure devices" switch that is off by default, with the one-line explanation "anyone on this network can see and control these sessions". Last to ship. Recommend building only if you actually use a Sonos or DLNA speaker. |

## What I need from you

For each protocol, one of: **build with these requirements**, **build only behind the less-secure switch**, or **leave out**. My recommendation: Google Cast with device authentication; DLNA/Sonos only if you own one; FCast out. Nothing here changes AirPlay, which already works through the output button.

## What cannot be tested here

Casting needs a receiver on the LAN. Without one, only the server's access rules (token, source address, interface binding, 404s) can be tested, with `lsof -i` and requests from a second machine. The cast protocols themselves would need your hardware.
