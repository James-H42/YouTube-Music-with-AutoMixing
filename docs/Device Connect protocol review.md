# Device Connect (Phase 8), step 1: protocol review and go / no-go

Sources read, all in MetrolistGroup/Metrolist at `main`: `docs/device-connect.md`, and under `shared/src/commonMain/kotlin/com/metrolist/shared/deviceconnect/`: `DeviceConnectProtocol.kt`, `DeviceConnectPairing.kt`, `DeviceCrypto.kt` (with `jvmSharedMain/.../DeviceCrypto.jvm.kt`), `DeviceConnectPlayback.kt` (command names only) and, for the framing, `DeviceConnectManager.kt` (the lines that encrypt and decrypt frames).

## What the pairing does

1. **Hello, committed first.** Each side sends `hello_commit`: SHA-256 of (version, role, device id, a 16-byte nonce, its ephemeral P-256 public key). Only after both commitments are in does each side send the `hello` that reveals the nonce and key, and each checks the reveal against the commitment in constant time.
2. **Key agreement.** ECDH on secp256r1 with ephemeral keys, per connection.
3. **Transcript.** SHA-256 over the length-prefixed protocol version, both commitments, both roles, device ids, nonces and public keys.
4. **Keys.** HKDF-SHA256 with the ECDH secret as input and the transcript as salt. The traffic key is derived per sender role, so each direction has its own key. A separate "pair secret" is derived the same way.
5. **Short authentication string.** `HMAC-SHA256(pairSecret, "…/sas")`, first four bytes, mod 10⁶: a six-digit code. Both devices display it and the user approves on **both** within five minutes. The account fingerprint is "a discovery filter, not authorization"; every new pair needs approval.
6. **Transport.** WebSocket text frames. After the hello, every message is `base64(IV(12) ‖ AES-256-GCM ciphertext)`. The message type and the sequence number are the GCM associated data (`deviceConnectAad(type, seq)` in `DeviceConnectManager.kt`), so neither can be altered or replayed under another type. The receiver rejects any sequence number that is not strictly greater than the last one it saw from that sender (`sequence > previousSequence`).
7. **Proofs.** Later reconnects prove knowledge of the stored pair secret with `HMAC-SHA256(secret, label ‖ phase ‖ role ‖ both device ids ‖ transcript)`, bound to the fresh transcript of that connection, compared in constant time.
8. **Admission.** At most two unauthenticated incoming connections per source and four in total; outgoing queues are bounded and stalled peers are disconnected.

## Assessment against the plan's questions

| Question | Finding |
|---|---|
| How does the pairing code become keys? | It does not. The keys come from an ephemeral ECDH exchange; the six-digit code is only a *comparison* value derived from that exchange, so it is **ECDH plus a short authentication string**, the form the plan calls acceptable. It cannot be brute-forced offline because the code protects nothing by itself. |
| Why the SAS is sound | The commit-then-reveal step stops a man-in-the-middle from choosing its key after seeing the other side's. With a 6-digit SAS the chance that an active attacker goes unnoticed is about 1 in 10⁶ per attempt, and each attempt needs the user to approve on both devices. |
| Cipher and MAC | AES-256-GCM (random 96-bit IV, 128-bit tag), HMAC-SHA256, HKDF-SHA256, P-256 ECDH. Sound choices. Random IVs are safe at these message volumes and the per-direction keys are fresh per connection. |
| Nonce and replay | Per-sender strictly increasing sequence numbers inside the authenticated encryption; fresh keys per connection, so a captured session cannot be replayed into a new one. |
| Session-key rotation | There is no rekeying inside a connection; keys live as long as the connection. Acceptable for this use (a music remote); the long-term pair secret never encrypts traffic directly. |
| What the remote can command or read | `DcPlaybackAction` is: `PLAY`, `PAUSE`, `SEEK`, `NEXT`, `PREVIOUS`, `SELECT`, `REPLACE_QUEUE`, `ADD`, `PLAY_NEXT`, `REMOVE`, `MOVE`, `REORDER`, `CLEAR`, `SHUFFLE`, `REPEAT`, `SPEED`, `PITCH`, `VOLUME`, `RESTORE_QUEUE`, `REPLACE_CURRENT`. A paired remote can read the queue and now-playing state and control all of that. There is no command for files, settings, history, library or account data. The plan's smaller allowlist (play/pause, skip, seek, volume, queue add and reorder, like, state) would leave out `SPEED`, `PITCH`, `CLEAR`, `REPLACE_QUEUE`/`RESTORE_QUEUE`/`REPLACE_CURRENT` and `REPEAT`/`SHUFFLE`; whether a phone still works with a Mac that refuses those is another thing only a real phone could show. |

## Weak points and conditions

1. **Pairing has no attempt limit in the protocol.** The five-minute window and the double approval limit it, but the plan's lock-out after 5 failures would have to be added on the Mac side.
2. **Six digits is the floor.** It is acceptable only because both sides must approve every pairing and because of the commitment step. I would not weaken either on the Mac.
3. **Account fingerprint and "transfer".** The docs say scrobble sessions are retained "for transfer" between devices. I could not see from the files I read what that carries; it must not include Last.fm or ListenBrainz credentials. On the Mac only track data would be accepted and sent.
4. **Queue contents are untrusted input.** A paired phone can send a very large queue or odd ids; the Mac must size-limit and validate them (video-id syntax, count, chunk reassembly sizes), as the plan says.
5. **Playback protocol version 4, clock and pitch, chunked messages, revisioned queue (`queueRevision`, `queueStateId`)** are a sizeable, evolving surface. Interoperating means implementing all of it to the letter; a mismatch fails quietly rather than unsafely, but it cannot be tested without an Android Metrolist on the same network.
6. **Discovery.** mDNS service advertisement exists only while the feature is on, as the plan requires. Direct connection by IP is limited to private, shared (100.64/10) and local IPv6 ranges in Metrolist; the Mac should keep that restriction.

## Decision

**Security gate: pass, conditionally.** The cryptographic design is the acceptable kind (ECDH with commitments and a short authentication string), with sound primitives and replay protection. It is not a key derived from a short code. The conditions are points 1, 3 and 4 above: lock-out after 5 failed pairings, only track data accepted, and validated, size-limited input.

**Build decision: not built in this pass.** Step 2 would make the Mac the audible target for an Android phone's remote. That depends on interoperating exactly with playback protocol v4 over mDNS and WebSocket, and I have no second Metrolist client here to test pairing, reconnecting, transfer, queue edits and clock correction against. The plan's verification (`lsof`/`nmap` from another machine, replay and revocation tests) also needs that second machine. Writing an unverified implementation of a security protocol would be worse than not having one.

If you want it, the build specification is already in the plan (off by default, Keychain-held pair secrets, five-failure lock-out, revocable device list that closes connections, command allowlist through `PlayerController`, `Network.framework` on the LAN interface only). The next step is to have an Android Metrolist on the same network to test against; say so and the build can start.
