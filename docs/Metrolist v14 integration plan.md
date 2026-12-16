# Bringing Metrolist v14 features into Metrolist AutoMix (macOS)

## Context

Metrolist v14.0.0 came out on 2026-11-14. It is the first Kotlin/Compose Multiplatform release, and it adds an official macOS app: Compose Desktop on the JVM, FFmpeg audio and Material 3 Expressive design. This app is a native SwiftUI/Liquid Glass client built around AutoMix, and AutoMix must keep working as it does now. In particular, the transition pairs you approved must plan exactly as before (`--mixplan A B`).

This plan covers the v14 features this app lacks that don't clash with AutoMix or the native design, plus Last.fm, an older gap that v14's ListenBrainz support builds on. The facts about v14 come from the GitHub releases API, `docs/changelog.md` and `docs/*.md` in MetrolistGroup/Metrolist.

## What v14 adds, and the verdict for this app

| v14 feature | Verdict | Reason |
|---|---|---|
| MetroEQ (editable bands, AutoEQ import) | **Do** | Placed after the two decks are mixed, so AutoMix's per-deck EQ curves are untouched |
| Normalization level selector, limited boost | **Do** | Gain is set per deck before the fader, so AutoMix's volume curves stay relative to it |
| New lyrics sources (lrc.red, SimpMusic, Unison), provider search, lyrics and word-timing editor | **Do** | Better timings improve AutoMix's vocal-clash and shared-lyric hand-overs |
| ListenBrainz scrobbling, alongside Last.fm (the app has neither) | **Do** | Independent; it only needs the point where AutoMix hands over |
| Playlist import from Spotify, Apple Music, Deezer, Tidal, Amazon | **Do** | Writes local playlists; no playback change |
| Backup and restore; import of Metrolist, InnerTune, ViMusic, Kreate, SimpMusic and Prism backups | **Do** | Data only. Importing an Android Metrolist backup is the main use |
| Blocking AI-generated artists, hiding artists | **Do** | A filter applied before songs reach Autoplay and the sequencer |
| Casting: Google Cast, FCast, DLNA, Sonos | **Do, security-gated (Phase 7)** | Handing the receiver a YouTube URL would bypass AutoMix. Instead the Mac renders the mix and serves it as a private live stream, so AutoMix still works. AirPlay comes first (Phase 6) |
| Device Connect (LAN pairing with Android Metrolist) | **Do, security-gated (Phase 8)** | The Mac stays the player and AutoMix runs on it; the phone is a remote. Built only if Metrolist's protocol passes a security review |
| Podcasts and SponsorBlock, Listen Together | **Not planned** | You ruled them out |
| Music video and live playback | **Not planned** | Clashes with "Prefer audio versions" and with AutoMix: video timing differs from the audio release, and the tempo engine cannot stretch video |
| Material 3 Expressive redesign, player and mini-player styles, custom fonts | **Not planned** | Clashes with the Liquid Glass design language |
| Plain crossfade (up to 15 s) and silence skipping | **Already covered** | AutoMix's "Fade only" style and its audible start and end analysis |

## Integration principles

- **Audio graph.** AutoMix's graph stays as it is: player → per-deck EQ → time/pitch → fader → echo → main mixer (`Playback/AudioEngine.swift:676-684`). New processing goes only between `mainMixerNode` and `outputNode`, or into gain set before the fader.
- **macOS conventions, not Android ones.**
  - Settings go in new `Tab`s in `UI/SettingsView.swift`: Sound, Lyrics, Integrations, Content, Devices.
  - Tools go in menus: File → Import Playlist… / Back Up Library… / Restore…, and Window → Equalizer, as in Apple Music.
  - Use the existing Liquid Glass components and the sidebar.
- **Regression check.** Each phase ends with `--mixplan` on the approved pairs from the testing notes. Output must not change, except where Phase 2 deliberately changes lyrics, and that is reported.

## Security baseline (every phase)

- **Secrets in the Keychain** (`SecItem`, generic password, this-device-only). This covers the Last.fm session key, the ListenBrainz token, the Spotify import session, device-pairing keys and cast session keys. None of them go in JSON files or backups. Moving the existing `session` cookie file into the Keychain is a separate, optional change.
- **HTTPS only for outbound requests**, with no App Transport Security exceptions. The single exception is the LAN casting stream in Phase 7, which has its own rules.
- **No network listeners by default.** Any server (Phases 7 and 8) is off until you switch it on. It binds only to the active LAN interface, never to `0.0.0.0` on a public or VPN interface, and stops when the app quits or the feature is switched off.
- **Least data.** Remote devices and receivers get only what they need: an audio stream or now-playing state. They never get the library, history, cookies or account data.
- **Untrusted input.** Imported backups, playlist pages and remote commands are size-limited and validated before use. SQLite files from backups are opened read-only, in a temporary copy.

## Phases

### Phase 1: Sound (EQ and normalization)

- **Master EQ.** New `Playback/MasterEQ.swift`: an `AVAudioUnitEQ` with up to 10 parametric bands plus a preamp, between `engine.mainMixerNode` and `engine.outputNode`.
  - It is bypassed when flat, so default output is identical to today.
  - If each deck has its own `AVAudioEngine`, insert the EQ in each and drive both from one profile store.
- **Limiter.** A peak limiter follows the EQ, enabled only when the preamp or the normalization target adds gain. This prevents clipping while two decks overlap.
- **Profiles** are stored in `eq.json`.
  - Built-in presets.
  - AutoEQ import: parse `ParametricEQ.txt` (filter type, Fc, gain, Q), from the AutoEq repository on raw.githubusercontent.com or from a local file.
- **UI.** A Window → Equalizer panel with a curve and draggable band handles, in the style of the mix editor lanes (`UI/Player/MixEditorView.swift`), plus a Sound tab in Settings.
- **Normalization.** Extend `AudioEngine.gain(for:)` (`AudioEngine.swift:711`) with Quiet, Normal and Loud targets and up to +3 dB of boost. "Turn down only" stays the default.

### Phase 2: Lyrics

- **New providers** in `Lyrics/LyricsService.swift`, beside `betterLyrics` and `lrcLib`:
  - Unison, using the same TTML parser as BetterLyrics
  - lrc.red
  - SimpMusic
  - optionally KuGou

  Check each request format against Metrolist's `shared/.../api/lyrics/*Provider.kt` first.
- **Left out:** Lyprio, because it needs signed requests to a configurable server.
- **Lyrics tab in Settings:** provider order and a "prefer word-synced" switch. These reuse the `consider(_:)` ranking in `fetch`. Misses are cached for 7 days.
- **"Search lyrics…" sheet:** shows results from every provider. The chosen result is stored with `store(_:for:)`.
- **Lyrics editor sheet:**
  - edits `[mm:ss.xx] text` lines;
  - "tap to time" sets the selected line from the playback position;
  - saves a "User" copy that survives a provider refresh.
- **AutoMix hook.** After a store or an edit, mark cached plans involving that song as stale, so the planner re-runs with the new vocal timings (`MixPlanner.vocalIntervals`, `MixPlanner.swift:194`). Transitions you kept in `mixes.json` are never touched.

### Phase 3: Scrobbling (Last.fm and ListenBrainz)

- **New `Library/Scrobbler.swift`.** Pending listens are kept in `scrobbles.json`. They hold track data only, no credentials, and are retried when `NetworkStatus` reports the connection is back.
- **Last.fm:** desktop auth (`auth.getToken`, approve in the browser, `auth.getSession`), then `track.updateNowPlaying` and `track.scrobble`. The API secret is used only to sign requests. Because it ships in the binary it isn't truly secret, so it gets nothing beyond what Last.fm grants any desktop app.
- **ListenBrainz:** a pasted user token, then `api.listenbrainz.org/1/submit-listens`.
- **When a listen counts.** The trigger sits at the same point as `YTMusic.reportPlayback` in `PlayerController`. Under AutoMix, "now playing" fires at the hand-over, at 50 % of the overlap.
- **Integrations tab in Settings:** sign in and out, a switch for each service, and the number of queued listens. Signing out deletes the Keychain item.

### Phase 4: Library data (backup, foreign backups, playlist import)

- **Own backup.** File → Back Up Library… writes a `.zip` of `library.json`, `mixes.json`, `samples.json`, `eq.json`, the lyrics overrides and the settings.
  - No cookies, tokens or Keychain items are included.
  - Media and analysis files are optional.
  - Restore… asks for confirmation first, and keeps a copy of the current data beside it.
- **Foreign backups.**
  - A Metrolist Android `.backup` importer reads `song.db` with the system `libsqlite3`, through a small read-only wrapper, from a temporary copy.
  - Other clients are added one at a time from Metrolist's `ForeignBackupArchive.kt` and `PrismBackupImport.kt` table mappings.
  - Zip extraction rejects path traversal and caps sizes.
- **Playlist import.** File → Import Playlist… takes a URL or a CSV or text file.
  - Spotify and Apple Music public playlists come first. Spotify sign-in, if needed, uses a non-persistent web view, following the `SignInWebView` pattern.
  - Each track is matched with `YTMusic` search: title, artist, duration within ±3 s, preferring audio versions.
  - You review matched, uncertain and missing tracks before a local playlist is created in `LibraryStore`.

### Phase 5: Content filters

- **New `Library/BlockedContent.swift`:**
  - artists hidden from the `ItemMenu` and `SongMenu` context menus;
  - an optional AI-artist blocklist (AiSList, as v14 uses), fetched over HTTPS, refreshed weekly, and parsed as data only.
- **Where the filter applies:**
  - in `PlayerController.extendQueueIfNeeded` (`PlayerController.swift:867`), before songs reach `MixSequencer`, so blocked songs are never downloaded or analysed;
  - optionally in search and home results.
- **Content tab in Settings** lists hidden artists so you can unhide them.

### Phase 6: AirPlay and output device

- **Output-device button** in the player bar. It lists Core Audio outputs, including AirPlay speakers, and sets the device on `engine.outputNode`'s audio unit (`kAudioOutputUnitProperty_CurrentDevice`). It reuses `AudioEngine`'s existing device-change recovery.
- **AutoMix stays fully intact**, because audio is still rendered by this app. AirPlay's own pairing and encryption are handled by macOS. No listener is needed.
- **Spike first.** Confirm that AirPlay devices can be selected this way, and that AutoMix's host-time start allows for AirPlay latency (`outputNode.presentationLatency`, `AudioEngine.swift:705`), using `mix.log` timings.

### Phase 7: Casting (Google Cast, FCast, DLNA/Sonos), security-gated

**Design.** The receiver never gets a YouTube URL or account data. A tap after the main mixer captures the finished mix, including AutoMix transitions and the EQ. It is encoded with AudioToolbox (AAC or FLAC) and served as a live stream by a local `NWListener`. The receiver is told to play that stream. Local output is muted while casting, and the extra receiver latency doesn't matter because nothing has to stay in sync with it.

**Security requirements:**
- The stream server runs only while a cast session is active. It binds to the LAN interface used to reach the receiver.
- It accepts connections only from the receiver's IP address.
- It serves exactly one path, which contains a random 128-bit per-session token, and returns 404 for anything else. There is no directory listing and no other route.
- The token is rotated for every session.
- The server is never advertised on Bonjour.

**Per protocol:**
- **Google Cast:** CASTV2 over TLS to port 8009, using the Default Media Receiver. Device authentication is checked against Google's Cast root certificates, as Metrolist's `GoogleCastSession` does; review that file first. If the device's certificate cannot be verified, the user is warned and must confirm.
- **FCast:** check whether its v3 protocol has encryption. If it is plaintext, mark it as such in the UI, or leave it out.
- **DLNA and Sonos (UPnP):** the protocol has no authentication or encryption on the LAN, so anyone on the network can see and control these sessions. These protocols ship last, behind a "less secure devices" switch that is off by default, with a one-line explanation.

**Gate.** Before building, write a short threat model in `docs/`: who on the LAN can see or control what. Each protocol ships only if its risks are acceptable to you.

### Phase 8: Device Connect, security-gated

**Step 1: protocol review, before any code.** Read Metrolist's `docs/device-connect.md` and `shared/.../deviceconnect/*` and record:
- how the pairing code becomes keys: a PAKE, or ECDH plus a short authentication string (acceptable), versus a key derived directly from a short code (offline brute-forceable, not acceptable);
- cipher and MAC choice;
- nonce and replay handling;
- session-key rotation;
- what the remote can command or read.

The outcome is a go/no-go written in `docs/`. If interoperating with Android would mean accepting a weak point, this app does not interoperate: it stays a target only for a hardened subset, or the phase is dropped.

**Step 2: if approved, build the Mac as a target device:**
- **Off by default.** It is switched on in Settings → Devices, and Bonjour advertising runs only while it is on.
- **Pairing.** Pairing needs a code shown on the Mac and entered on the phone (or the reverse). Attempts are rate-limited, with lock-out after 5 failures. Paired-device keys are stored in the Keychain.
- **Device management.** A list of paired devices lets you revoke any of them, and revocation immediately closes their connections.
- **Command allowlist:** play/pause, skip, seek, volume, queue add and reorder, like, and now-playing state. Commands go through `PlayerController`, so AutoMix behaves exactly as with local controls. There is no access to history, library export, settings, account or files.
- **Transport.** `Network.framework` (already used in `MediaHTTP.swift`) on the LAN interface only. Every message is authenticated, with replay protection.

## Verification (each phase)

- **Build and run.** Build with `Scripts/build.sh`. Run with `METROLIST_HOME=/tmp/mlhome` (a throwaway data folder) and offline test songs copied into it.
- **AutoMix regression.** Run `--mixplan` on the approved pairs (P.Y.T. → Good Life, BIRDBRAIN → keep me going, HBFS → Stronger, and the rest). Compare against the output from before the phase. Run `--mixplay A B` and check `mix.log` for on-time starts.
- **Phase 1:** a flat EQ leaves the output sample-identical (compare rendered buffers). Test the limiter on a loud overlap.
- **Phase 2:** run `--probe` against each new provider. Check that an edited lyric re-plans its pairs.
- **Phase 3:** scrobble to a test Last.fm or ListenBrainz account that you provide. Confirm no token appears in any file in the data folder.
- **Phase 4:** back up, then restore into an empty `METROLIST_HOME` and compare. Import a real Android Metrolist backup that you provide. Feed in a crafted zip with `../` paths and check it is rejected.
- **Phases 7 and 8:**
  - Run `lsof -i` and `nmap` against the Mac from another machine: no ports open when the features are off; when on, only the expected port, on the LAN interface.
  - Requests without the token, or from another IP, get nothing.
  - Revoked devices are refused.
  - A replayed message is rejected.
- **Screens.** Take `--snapshot` screenshots of every new screen.
- **How it sounds** is still judged by your listening. I can only measure.
