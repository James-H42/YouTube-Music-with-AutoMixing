# YouTube Music with AutoMix 3.0

Draft release notes for the GitHub release page. The What's New sheet in the app reads this
release's text from GitHub, and shows its own bundled notes when it can't.

## New

**Local Music.** Add folders of your own files in Settings › Local Music. The app reads their
tags and never changes the files. It plays FLAC, ALAC, MP3, AAC, Opus, WAV, AIFF and E-AC-3 at
the file's own sample rate. Albums are matched to YouTube Music through MusicBrainz ids in the
tags, then a strict MusicBrainz search, then a YouTube Music album search where every track has
to line up by number, title and length. An album that doesn't match keeps its own tags and is
never forced onto a streamed one. Unreleased albums appear in a Local Music section on the
artist's page. When an album has a local copy, its page has a version menu. Each local version
(Dolby Atmos, Hi-Res Lossless, Lossless) is listed by its format, and the badges describe the
version you chose. Tracks missing from your copy stream and are marked Streamed.

**Karaoke.** The microphone button in the lyrics panel and the full-screen player turns the
vocals down, to nothing by default or to any level with the Vocals slider. It separates the song
with HT-Demucs in 8-second pieces ahead of what you hear and keeps them on disk, so the second
play costs nothing. Songs play straight through while karaoke is on. It isn't offered for music
videos, Dolby Atmos or surround files, or with bit-perfect output on.

**Lyrics like Apple Music.** Lines spring into place, the sung word lifts, lines further away
blur, instrumental breaks show three dots, and songwriter credits follow the last line. Every
source is asked at once and the best answer replaces an earlier one in place. Limusic and
LRCLIB's word-timed lyrics are new sources.

**Also new:**
- Concerts appear at once from a week-long cache, with Songkick's public listings next to
  MusicBrainz, and a Concerts Near You shelf on Home.
- Scheduled backups, daily or weekly, keeping the newest few.
- Resume where you left off at launch (off by default).
- Skip songs YouTube Music labels as AI-generated (Settings › Content).
- Library sorts by recently played and most played, and Liked and Downloaded filters.
- A playlist picker with search, which lists the playlists that already have the song.
- Playback progress on the Dock icon (off by default).
- A welcome guide on first launch, and What's New after updates, which you can turn off on the
  sheet or in Settings › General.
- The artist's logo on artist pages, when Apple Music has one, and accent-coloured sidebar icons
  as in macOS 27.

## Fixed

- The song title in a narrow player bar keeps enough width to read.
- Animated artist pictures work for names that differ only in spacing from another artist
  (Don Toliver, for one).
- The animated album cover plays only in the full-screen player, and pauses when the window is
  hidden, in Low Power Mode or with Reduce Motion.
- The menu bar player is off unless you turn it on.
- Fixes from Metrolist: artist discographies past 100 releases, uncredited videos on artist
  pages, incomplete cached songs fetched again, rejected stream addresses renewed, lyrics text
  before the first timestamp kept, and timed background vocals kept.
- Lower energy use: AutoMix's 10 ms timer starts 3 seconds before a mix instead of 30, and the
  player's clock slows down while no window is on screen.
