# Shared queue (household "Jam"): research and design

Status: designed, built and tested on 2026-11-17 (results near the end of this file).

## What was asked

People who have Metrolist can securely reach this Mac's queue and add songs to it, in the way
Spotify lets a household play and queue music from several devices. The Mac stays the device
that plays, so AutoMix keeps working.

## Research

**Spotify.** Spotify has two related features. Spotify Connect lets one account's devices control
each other. Jam lets other people join a session and add songs. In a Jam, guests can only add
songs unless the host switches on "Let others change what's playing". The host can remove any
participant, and the Jam ends for everyone when the host leaves. Spotify also invites people on
the same Wi-Fi automatically. This design does not copy that: the Mac may share its network
with strangers.

**Metrolist v14.** Metrolist has no guest or role concept. Its only way for devices to talk on the
LAN is Device Connect, which this app already implements as a target (phase 8). I read
`AccountIdentity.kt`, `DeviceConnectManager.kt`, `DeviceConnectRemote.kt` and
`DeviceConnectPlayback.kt` in MetrolistGroup/Metrolist (`main`). They show:

- A phone is "anonymous" exactly when it is signed out of YouTube Music. Signed in, it presents
  a fingerprint of its account id.
- The phone refuses a peer whose account fingerprint differs (`REJECT_ACCOUNT_MISMATCH`).
  Metrolist's documentation says mismatches "stay blocked".
- The protocol already has an error the phone shows as "blocked by the host": `NOT_ALLOWED`
  (`DcSyncError`).
- When the person picks a target, the phone sends `ATTACH` if its own queue is empty and
  `TRANSFER` (its whole queue) otherwise.
- The phone accepts a `STATE` from its target whatever session id it carries
  (`receiveState`). So a guest's `TRANSFER` can be answered with the host's queue: the
  guest follows the shared queue instead of replacing it.
- An `ERROR` that arrives while the phone waits for the target makes it give up controlling.

## Design

### Two identities on the Mac

| | Your devices (Device Connect, phase 8) | Guests (shared queue) |
|---|---|---|
| Advertised as | "Metrolist (Mac)" (your choice) | "<that name> · Shared queue" |
| Device id and keys | `deviceConnectId`, Keychain `deviceconnect.*` | separate `sharedQueueDeviceId`, Keychain `sharedqueue.guest.*` |
| Account | yours, if "Match my YouTube Music account" is on | always anonymous |
| Listening | while Device Connect is on | only while a shared queue is running |
| Rights | full remote control | add songs (see below) |

Guests pair with a different device identity, so a guest pairing can never become an owner
pairing, and the two lists of keys are separate. Because the guest identity is anonymous, you
can stay signed in on your own phone, while guests join from Metrolist signed out. A guest who is
signed in to their own YouTube account is refused by their own phone. Unmodified Metrolist cannot
do otherwise. Making the Mac claim the guest's account to get round this was considered and
rejected: it would be deceptive, and the phone may trust a same-account device with more.

Both identities feed one playback target (`DCTarget`), so there is one queue and one session.
Guests' peer keys are namespaced (`guest:<id>`), so a phone paired both ways is two separate
peers.

### What a guest may do

| Phone sends | Mac does |
|---|---|
| `ATTACH` | Joins the session and receives the shared queue |
| `TRANSFER` (the phone's own queue) | Treated as `ATTACH`: the host's queue is not replaced; the guest is sent it |
| `ADD`, `PLAY_NEXT` | Adds the songs at the guest's fair place (below) |
| `REPLACE_QUEUE` (the guest tapped a song to play it) | Adds only the tapped song, in the same way |
| `REMOVE` | Allowed only for upcoming songs this guest added |
| `PLAY`, `PAUSE`, `NEXT`, `PREVIOUS`, `VOLUME`, `REPEAT` | Only if the host has switched on "Let guests control playback" (off by default) |
| `RELEASE` | Leaves; its "pause" flag is ignored |
| `PULL` (take playback to the phone), `SEEK`, `SELECT`, `MOVE`, `REORDER`, `CLEAR`, `SHUFFLE`, `SPEED`, `PITCH` and anything else | `NOT_ALLOWED` |

**Where a guest's songs go.** Songs you or guests queue go before the songs Autoplay lined up,
so they are not buried, and AutoMix only re-orders Autoplay's songs, as before. Within the queued
part, contributors take turns: a guest's first song goes after everyone's first song, their
second after everyone's second, and so on. Your own queued songs count as one contributor.
The order of anyone's own songs is never changed.

**Limits per guest.**
- At most 10 songs per request (`TOO_LARGE`).
- At most 20 of their songs waiting in the queue at once.
- At most 30 songs per 10 minutes (`NOT_ALLOWED`).
- Songs already waiting are skipped.
- Songs by artists you've hidden, or on the AI-artist list if that is on, are dropped.
- Only YouTube video ids are accepted, as before; phone-local files are refused.

### Security

Everything from phase 8 still applies: authenticated encryption, replay rejection, LAN-only
peers, no cellular or VPN interfaces, connection limits, and pairing only while open, with the
same six digits approved on both devices and lock-out after five failures. In addition:

- **Nothing listens for guests unless a shared queue is running.** It is not restored at launch,
  and ending it, or quitting, closes every guest connection and the listener.
- **Joining needs you.** "Let someone join" opens pairing for 5 minutes. Each new guest needs the
  six-digit code approved on this Mac. A remembered guest can reconnect without a code, but only
  while a shared queue is running, and you can remove a guest at any time; removal deletes their
  key and disconnects them at once.
- **Least access.** Guests see the queue and what is playing, which is what they came for. They
  cannot reach volume, settings, the library, history, account or files. The protocol has no
  messages for those, and the Mac refuses everything not listed above.
- **Untrusted input.** Guest songs pass the same validation as phase 8, plus the limits above.

### AutoMix

The Mac remains the player. Guest songs enter the queue through `PlayerController`, exactly as
your own queued songs do, so AutoMix plans the transition into and out of them. A fix made for
this feature also helps phase 8. Every remote queue edit used to make the player forget which
songs Autoplay had added, which silently stopped AutoMix re-ordering them. Those marks are now
kept for songs still in the queue.

### Joining from another Mac

This app can also join a shared queue, as a guest, from another Mac. Window → Shared Queue
→ Join finds shared queues on the network, or takes an address and port where multicast is
blocked (as on many campus networks). It shows the same six digits to compare, then the host's queue. It adds
songs from any song's context menu ("Add to Shared Queue"). The joining Mac never plays the
audio. It is a remote, with an anonymous identity and its own Keychain items
(`sharedqueue.joined.*`), and it only connects to private-range addresses.

## Files

- `DeviceConnect/DCManager.swift`: `DeviceConnect` runs as `shared` (your devices) or `guests`.
- `DeviceConnect/DCTarget.swift`: the guest rules, fair placement (`fairIndex`) and `stop(guests:)`.
- `DeviceConnect/SharedQueue.swift`: `SharedQueuePolicy` (limits, who added what) and the start
  and end controls.
- `DeviceConnect/SharedQueueClient.swift`: joining from this Mac.
- `UI/SharedQueueView.swift`: the window and "Add to Shared Queue".
- `DeviceConnect/SQTest.swift`: the tests.

## Test results (2026-11-17)

- `--sqtest`: 50 checks pass, including every refused command; turns and order; limits; hidden
  artists; a tapped song adding only itself; guest songs going before Autoplay's; Autoplay marks
  surviving a remote edit; the host's phone keeping full control; and a guest Mac pairing and
  adding over the encrypted protocol.
- `--sqnettest`, over real sockets on the Mac's LAN address: 17 checks pass.
  - No listening port before the shared queue starts, exactly one while it runs, none after it
    ends (checked with `lsof`); your own Device Connect stays off.
  - The same code shows on both sides; joining, adding and being refused work.
  - Pairing closes after one guest. A stranger is refused with no prompt on the host. A
    remembered guest rejoins without a code. A removed guest is cut off and can't get back in.
    Joining after it has ended fails.
- `--sqmixtest y32ejtuxSjM GTmbyuTKT_c`: with P.Y.T. playing alone, a guest adds Good Life.
  AutoMix plans the approved "Sample match" (67 % speed, +2 st, leaving at 204.1 s) and starts
  it at 203.96 s against 204.05 s planned, then hands over.
- Regression: `--mixplan` on the ten approved pairs is identical to before; `--dctest` 32/32,
  `--blocktest`, `--scrobbletest` and `--soundtest` all pass.

**Not tested:** a real Android phone joining the shared queue. It uses the same protocol paths
that the user's phone test of phase 8 exercised (pairing, ATTACH or TRANSFER, ADD). The new
parts are the guest identity and the replies a guest gets. The `NOT_ALLOWED` code and
answering a guest's TRANSFER with the host's state were checked against Metrolist's source,
not against a phone. Joining from this app through Bonjour discovery was not tested either,
because the test process excludes its own services. Joining by address was tested.

## Changes on 2026-11-17 (evening), after the user's first test

- **Where it lives.** "Shared Queue" is in the sidebar, beside Home and Explore, with a count
  of connected guests. A people button in the player bar is lit while a shared queue runs or
  this Mac has joined one.
- **Volume and repeat.** Metrolist's phone forwards loop and volume as `REPEAT`
  (`repeatMode` OFF/ALL/ONE, or none to cycle) and `VOLUME` (0–1). The Mac already obeyed
  these from your own phone. Guests now get them too, under "Let guests control playback".
  Changes made on the Mac while paused are now sent to phones (before, updates went out only
  while playing).
- **Signed-in guests (opt-in, off by default).** Metrolist's `onIdentity` accepts a peer only
  if it presents the same account fingerprint and anonymous flag. With code pairing it asks
  for no proof of the account (`DeviceConnectManager.kt`). Metrolist sends its identity straight
  after the hello. So with the switch on, the guest endpoint waits for the phone's identity
  and answers with the same label (`DCSession.mirrorPeerAccount`). What the guest sees: their
  phone's pairing dialog says the Mac "uses the same account", which is not true. What doesn't
  change: no credential or account id goes either way, the six digits must still be approved
  on both screens, joining must be open, and guests get only guest rights. Metrolist uses the
  fingerprint only for this check and that dialog. Its playback code never reads it, and its
  default playback device is chosen by the person, not by account. **Not tested against a real
  phone.** Tested with this app's own phone-side session, which applies the same check.

## Not done

- Guests signed in to a different YouTube account can join only with the opt-in switch above;
  otherwise they sign out in Metrolist, or join from this Mac app.
- Metrolist shows no "added by" names. The Mac shows them in its queue.
- There is no automatic joining on the same Wi-Fi, by design.
