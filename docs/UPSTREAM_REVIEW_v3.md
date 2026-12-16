# Upstream review for Metrolist+ 3.0 (2026-12-16)

Sources read through the GitHub API (read-only): MetrolistGroup/Metrolist v14.1.0 (2026-12-03) and the
nightly of 2026-12-16 (571 commits since 2026-11-19, the date of the v14.0.1 review), and
better-lyrics/better-lyrics v3.0.0 to v3.1.0.2-canary (2026-12-14). Material 3, Android, iOS, Linux,
Windows, Wayland, app-icon and sleep-timer-dialog commits were skipped as not relevant to this app.

## Fixes: compared with this app

| Upstream change | This app before 3.0 | Verdict |
|---|---|---|
| Load artist discography past the first 100 releases (#6241) | "See All" lists showed only the first page | Ported: `YTMusic.sections(for:)` follows a single list's continuations (up to 20 pages). Taylor Swift: 32 albums, 92 singles, 150 videos |
| Filter uncredited videos from artist pages (#5692) | Fan uploads crediting only the uploader appeared in artist video lists | Ported: `withoutUncreditedVideos`, on the artist page and its "See All" lists (`BrowseEndpoint.artistId`). Joey Valence & Brae: Charted / triple j uploads gone, 25 credited videos left |
| Refetch songs whose cached copy is incomplete (#6232) | A cached file shorter than its record played and stopped early | Ported: `MediaStore.open` drops and refetches it (downloads stay downloads); a download that ends short of its announced length is not kept |
| Keep text before the first word timestamp (lyrics) | Dropped, same bug | Ported in `LRCParser.parseWords`; `--featuretest` checks it |
| Preserve timed background vocals (lyrics) | The TTML parser already keeps background vocals as their own timed lines | No change |
| Renew rejected direct-audio URLs (#5823) | Already done: a 403/404/410 mid-download resolves the stream again (`ProgressiveDownload.run`) | No change |
| Fall back to progressive audio | Already uses progressive (non-SABR) streams only | No change |
| Discord presence reconnects after the gateway drops (#6230) | Already retries every 20 s while playing, reopening the socket | No change |
| Preserve original track numbers when filtering or sorting albums (#6204) | Albums have no filter or sort since 2026-11-21 | Not applicable |
| Remove UI-thread audio stalls (#6172) | Audio runs on its own queues | Not applicable |
| Power: suspend covered visuals (#5584), stop idle polling (#5613), bypass idle equaliser (#5575), avoid unused animated-artwork lookups (#5588), pace lyrics to the playback clock | Partly | Taken into step 3 (power) |

## New features

Approved by the owner on 2026-12-16 and built in 3.0: more lyrics sources (Spicy Lyrics, Limusic,
LRCLIB Lyricsfile), lyric translation (Kilo AI, later removed at the owner's request), "always show background vocals", library
sorts and Liked/Downloaded filters, the playlist picker with search, resume on launch, hiding songs
YouTube Music labels as AI-generated, Wrapped, scheduled backups and Dock progress.

Declined: lyrics in the Mini Player, a separate Crossfade mode.

Not proposed: Metro-mode train easter egg, Listening Age, story share cards, refresh-rate
selection, portable mode (a Mac app bundle already is), Homebrew tap, scrobbling to Sonosphere and
teal.fm (can be proposed later).

## YouTube Music crossfade (research)

As of 2026-12-16 no official YouTube Music crossfade was found: Google's community experts said in
November 2026 that it doesn't exist; guides report unconfirmed tests on some phones. Third-party
mods offer 0.25–12 s fades with curve choices and "Blend" or "Fade through" modes. AutoMix already
falls back to fades of the listener's chosen length; nothing else was adopted.
