<div align="center">

<img src="docs/images/icon.png" alt="Metrolist+ app icon" width="128" />

<h1>Metrolist+</h1>

**YouTube Music, native to macOS: ad-free streaming, smart AutoMix transitions and your own lossless files.**<br/>
Stream YouTube Music without ads, keep your library in sync, and add your own FLAC, ALAC and Dolby Atmos files.<br/>
AutoMix plans each transition from beats, key and known samples. Built in SwiftUI with Liquid Glass.

<br/>

[![Latest release](https://img.shields.io/github/v/release/James-H42/YouTube-Music-with-AutoMixing?label=release&color=34C759)](https://github.com/James-H42/YouTube-Music-with-AutoMixing/releases/latest)
[![Downloads](https://img.shields.io/github/downloads/James-H42/YouTube-Music-with-AutoMixing/total?color=0A84FF)](https://github.com/James-H42/YouTube-Music-with-AutoMixing/releases)
[![Stars](https://img.shields.io/github/stars/James-H42/YouTube-Music-with-AutoMixing?style=flat&color=FFD60A)](https://github.com/James-H42/YouTube-Music-with-AutoMixing/stargazers)
![macOS 26+](https://img.shields.io/badge/macOS-26%2B-000000?logo=apple&logoColor=white)
![Apple silicon](https://img.shields.io/badge/Apple%20silicon-M1%20and%20later-8E8E93)
![Swift 6.2](https://img.shields.io/badge/Swift-6.2-F05138?logo=swift&logoColor=white)
![No package dependencies](https://img.shields.io/badge/package%20dependencies-none-8E8E93)
[![License GPL-3.0](https://img.shields.io/github/license/James-H42/YouTube-Music-with-AutoMixing?color=blue)](LICENSE)

<br/>

<a href="https://github.com/James-H42/YouTube-Music-with-AutoMixing/releases/latest"><img src="https://img.shields.io/badge/Download%20for%20Mac-Metrolist%2B.zip-000000?style=for-the-badge&logo=apple&logoColor=white" alt="Download Metrolist+ for Mac" /></a>

<br/><br/>

<img src="docs/images/banner.jpg" alt="Metrolist+ on a MacBook Air, playing an AutoMix transition from P.Y.T. (Pretty Young Thing) into Good Life on a known sample" width="100%" />

</div>

> [!WARNING]
> Metrolist+ is an unofficial client. Using it to access YouTube Music may break YouTube's Terms of Service, and you use it at your own risk. See the [disclaimer](#disclaimer).

## What's new in 3.0

- **Local Music.** Add folders of FLAC, ALAC, MP3, AAC, Opus, WAV, AIFF or E-AC-3 files. Albums you also stream get a version picker with Lossless, Hi-Res Lossless and Dolby Atmos badges.
- **Karaoke.** Turn the vocals down, or off, on any song apart from music videos and Atmos or surround files, and not with bit-perfect output on. The stem model AutoMix already uses removes them on your Mac. Songs play straight through, without AutoMix, while karaoke is on.
- **Lyrics in the Apple Music style.** Words lift as they are sung, three dots fill instrumental breaks, and all six lyric sources are asked at once.
- **Faster concerts.** Upcoming concerts by the artists you play most, now with Songkick listings, also shown on Home.
- **Library tools.** New sorts and filters, a searchable playlist picker, scheduled backups and a filter for AI-labelled songs. Dock progress and resume on launch are there to turn on.
- **Animated artwork.** Turn on Apple Music's animated covers in the full-screen player, and animated artist pictures with the artist's logo, in Settings › General.

The full list is in the [release notes](docs/RELEASE_NOTES_v3.0.md).

## Features

### AutoMix
- Beat-matched transitions placed on phrase boundaries, planned for every pair of songs
- Sample detection through MusicBrainz, and Genius with your own free token, so a song can mix into the record it samples
- Stem separation with HT-Demucs and beat tracking with Beat This!, both on your Mac through Core ML
- A transition editor with waveforms, curves, presets and alternative plans

### Listening
- Home, Explore, search, albums, artists and playlists from YouTube Music, signed in or not
- No ads, a queue with Play Next, Start Radio and Autoplay, and downloads for offline play
- Local Music with versions, quality badges and matching to YouTube Music albums
- Karaoke with a vocal level slider
- A mini player, an optional menu-bar player and macOS Now Playing

### Sound
- Bit-perfect output that runs your DAC at each song's own sample rate. AutoMix and karaoke pause while it is on
- Exclusive (hog) mode and a live view of the signal path
- An equaliser with presets and AutoEq headphone profiles
- Loudness normalisation with a limiter

### Lyrics
- Word-synced lyrics from Better Lyrics, LRCLIB, SimpMusic, lrc.red, Limusic and YouTube Music
- Romanised readings for Japanese, Korean, Chinese, Cyrillic, Greek, Thai and more
- Background vocals, duet layout, songwriter credits and timing edits

### Music videos
- A full-screen music-video player, up to 4K on Macs with an AV1 decoder (M3 and later), with lyrics or Up Next beside the picture
- Video downloads for offline viewing

### Together
- A shared queue that friends on your network add to from Metrolist on Android or another Mac, and AutoMix mixes their picks in
- Last.fm and ListenBrainz scrobbling, and Discord presence

### Your data
- Backups of your library without your credentials, on a daily or weekly schedule
- Imports from Metrolist, InnerTune, ViMusic and Kreate, and playlists from Spotify, Apple Music, Deezer, CSV or text

## Screenshots

### Streaming and your own files

Metrolist+ streams songs, albums and music videos from YouTube Music with no ads and no subscription. Sign in and your likes, playlists, albums and artists sync both ways. Add folders of your own files and they join the same library. Lossless files play bit-perfect at their own sample rate, and Dolby Atmos files play as a stereo fold-down. When you own an album that you also stream, both versions share one album page, and a picker switches between your copy and YouTube Music.

<table>
  <tr>
    <td width="50%"><img src="docs/images/card-free.jpg" alt="Home on a MacBook Air, with YouTube Music's mixes and playlists" /></td>
    <td width="50%"><img src="docs/images/card-local.jpg" alt="The Local Music grid of RADWIMPS and YOASOBI albums from the listener's own folders" /></td>
  </tr>
  <tr>
    <td width="50%"><img src="docs/images/card-versions.jpg" alt="The album page for Your Name., with a version picker set to a Hi-Res Lossless vinyl rip from Local Music" /></td>
    <td width="50%"><img src="docs/images/card-video.jpg" alt="The official Virtual Insanity music video playing full screen" /></td>
  </tr>
</table>

### AutoMix

AutoMix replaces the fixed crossfade with a transition planned for each pair of songs. On your Mac, it learns each track's tempo, beats, key, harmony and sections. Then it chooses where and how to hand over. It might blend on matched beats, start the next song on its first beat as a DJ would, switch on a line both songs sing, or play into the record the next song samples at its real speed. With the stem model, it splits vocals, drums and bass so the singers don't overlap. Hold the AutoMix button to see why it chose each plan, and change it. AutoMix is off until you turn it on.

<table>
  <tr>
    <td width="50%"><img src="docs/images/card-automix.jpg" alt="The full-screen player moving from P.Y.T. (Pretty Young Thing) into Good Life, labeled Known sample, 4 bars" /></td>
    <td width="50%"><img src="docs/images/card-automix-editor.jpg" alt="The transition editor, with both songs' waveforms, volume curves, BPM and key, and the reason for the plan" /></td>
  </tr>
</table>

### Lyrics, karaoke and sound

Lyrics are synced word by word, with romanization for Japanese (dictionary readings), Korean (Revised Romanization), Chinese (pinyin), Cyrillic, Greek and Thai. Karaoke turns the vocals down or off on your Mac. The parametric equalizer takes up to ten filters, presets, and AutoEq profiles for your headphones.

<table>
  <tr>
    <td width="50%"><img src="docs/images/card-lyrics.jpg" alt="Synced lyrics for YOASOBI's Yoru ni Kakeru, with romanization under each line" /></td>
    <td width="50%"><img src="docs/images/card-karaoke.jpg" alt="Karaoke on for ABBA's Dancing Queen, with the vocal slider turned down beside the lyrics" /></td>
  </tr>
  <tr>
    <td width="50%"><img src="docs/images/card-equalizer.jpg" alt="The equalizer with the AutoEq profile for Sennheiser HD 600 loaded" /></td>
    <td width="50%"><img src="docs/images/card-native.jpg" alt="An artist page in the native SwiftUI interface with Liquid Glass" /></td>
  </tr>
</table>

### Your phone as the remote

Pair Metrolist for Android with your Mac on the same Wi-Fi network, using a six-digit code. Then play, pause, skip, seek and queue from your phone while AutoMix keeps running on the Mac. Metrolist for Android is a separate app by its own developers.

<img src="docs/images/card-remote.jpg" alt="Get Lucky playing on a MacBook Air and in Metrolist for Android on a phone beside it" width="100%" />

<sub>The MacBook Air frame comes from Apple's Design Resources and is used under Apple's license for mock-ups. That license doesn't allow it to be extracted or reused outside these images.</sub>

## Install

You need a Mac with Apple silicon (M1 or later) and macOS 26 or later.

1. Download `Metrolist+.zip` from the [latest release](https://github.com/James-H42/YouTube-Music-with-AutoMixing/releases/latest) and unzip it.
2. Move Metrolist+ to your Applications folder and open it.
3. The app is not notarised, so macOS stops it the first time. Open System Settings, go to Privacy & Security and click Open Anyway.

The download includes both machine-learning models. Then, if you like, sign in from the Account pane of Settings to bring your library. Press ⌥⌘M or click the AutoMix button in the player bar to turn AutoMix on.

## AutoMix

<div align="center">
<img src="docs/images/automix-transition.gif" alt="Animation of the transition view. The next song's cover slides in beside the playing one, then moves to the centre when the next song takes over" width="80%" />
</div>

AutoMix plans each transition instead of fading by a fixed number of seconds. It analyses every song once, on your Mac, for its tempo, beats, bars, key, harmony, sections and vocals. For each pair of songs it then picks one of these transitions.

- A **blend** with the beats matched. The next song's highs come in first, then its middle, and the bass changes hands on a bar line.
- A **drop**, which starts the next song on its first beat at full level while the playing one rings out for a bar. It needs no matching tempos.
- A **lyric match**, which hands over on a line both songs sing.
- A **sound match**, which dissolves between passages that sound alike.
- A **sample match**, which plays into the record the next song samples at its real speed and pitch. Good Life uses P.Y.T. at 67 % speed.
- A **fade** when a song has no clear beat.

The blends and drops come from an engine trained on 173 transitions by Apple Music's AutoMix, Spotify users and DJs. In a blend the playing song bends to the next song's tempo, by up to 18 %. With the stem model installed, AutoMix splits both songs into vocals, drums, bass and the rest, so one singer stops before the other starts and the bass and drums change hands on the same beat. It also re-orders the songs Autoplay lines up, with weights taken from 501 transitions in 28 DJ-made sequences.

Hold the AutoMix button or press ⌥⌘E to open the transition editor. Each plan explains why AutoMix chose it, and you can move the mix point, draw the curves or pick another plan.

The [AutoMix paper](docs/paper/automix-paper.pdf) describes version 2.0, the design before the engine in 3.1, and how it was tested against DJ-mixed albums, Spotify's "Mixed By" playlists and published research on 20,765 DJ transitions. The more detailed notes are under [Under the hood](#under-the-hood).

## FAQ

**Do I need YouTube Music Premium?** No. Metrolist+ plays music with or without an account. Signing in brings your library, likes, playlists and history.

**Does it work on Intel Macs?** The release download is for Apple silicon only. `Scripts/make-dist.sh --universal` builds a copy with an Intel version as well, for Intel Macs on macOS 26. That build needs full Xcode, and the copy is not tested on Intel.

**Where are my files and settings?** Your library, cache and AutoMix data are in `~/Library/Application Support/Metrolist`. Settings are in macOS's preferences for `app.metrolist.mac.automix`. Local Music stays in your own folders, which the app only reads. Your sign-in is kept in the Keychain and never goes into backups.

**Why do some features need a model?** Beat tracking and stem separation use two Core ML models. Both are in the release download. A build from source has the beat model and can make the stem model, as [Build from source](#build-from-source) explains.

## Build from source

You need the Xcode Command Line Tools with Swift 6.2 or later and the macOS 26 SDK. Full Xcode is needed only for the `--universal` build.

```bash
git clone https://github.com/James-H42/YouTube-Music-with-AutoMixing.git
cd YouTube-Music-with-AutoMixing

Scripts/make-app.sh                 # builds build/Metrolist+.app
open build/Metrolist+.app

Scripts/make-dist.sh [version]      # release: dist/Metrolist+.app and dist/Metrolist+.zip
```

Release builds are ad-hoc signed and not notarised.

- `Models/BeatThis.mlpackage`, the 6 MB Beat This! model, is in the repository, and the build bundles it.
- `Models/HTDemucs.mlpackage`, the HT-Demucs model of about 200 MB, is too large for git. Without it, transitions play whole songs and karaoke is unavailable. To make it, set up the stems environment that [`Tools/ml/README.md`](Tools/ml/README.md) describes, with torch 2.7, demucs 4.0.1 and coremltools 9, then run `convert_demucs.py ../../Models` from `Tools/ml`. `make-dist.sh` bundles the model when it is there.

Metrolist+ is inspired by [Metrolist](https://github.com/MetrolistGroup/Metrolist) for Android. It is a separate Swift app. Several features follow Metrolist's design, but it is not affiliated with, endorsed by or maintained by the Metrolist project.

---

## Under the hood

| Area | What it uses |
|---|---|
| Interface | SwiftUI with Liquid Glass, and AppKit where the window needs it |
| Audio | AVAudioEngine with two decks, each with time-stretch and pitch through `AVAudioUnitTimePitch`, EQ, filter and echo; WebM demuxing and Opus decoding; a master equaliser and limiter; Core Audio for bit-perfect and exclusive output |
| Analysis | Accelerate and vDSP for the spectra, chroma and similarity matrices, and Core ML for Beat This! and HT-Demucs |
| YouTube Music | The InnerTube API, as Metrolist uses it, and yt-dlp's EJS solver in JavaScriptCore for signed-in playback |
| Video | AVPlayer, timed to the audio engine's clock |
| Devices | The Network framework for Device Connect and the shared queue, and the Keychain for every credential |
| Places | MapKit for the Concerts place search; the app never reads the Mac's location |

```
Sources/Metrolist/
  App/            app state, settings, storage paths, test and audit commands
  InnerTube/      YouTube Music API, stream resolution, Apple Music artwork
  Playback/       queue, audio engine, media cache, video picture, bit-perfect output
  Mix/            AutoMix: analysis, beat model, learned engine, planner, sample lookups, sequencer, stems
  Concerts/       Ticketmaster, MusicBrainz and Songkick listings, place search
  Lyrics/         lyrics sources, parsing, romanisation
  Library/        library, scrobbling, Discord, content filter
  Backup/         backups and imports
  DeviceConnect/  Metrolist's Device Connect protocol, shared queue
  UI/             SwiftUI views
Models/           Core ML models
Tools/            AutoMix ground truth, training and test tools
```

<details>
<summary><b>AutoMix in detail</b></summary>

<br/>

AutoMix is off by default. To switch it on or off, click the AutoMix button in the player bar, the
full-screen player or the mini player, or press ⌥⌘M. To open the transition editor, hold the
button or press ⌥⌘E. The button is hidden while an album plays in order, unless "Mix within
albums" is on in Settings.

`Mix/TrackAnalysis.swift` analyses each cached track on the Mac. It finds the tempo with an
autocorrelation that it checks at the half bar and the bar. It also finds the beat grid, the bar
phase, the key, the harmony of each beat as chroma, the tone colour and band levels, the section
boundaries with Foote's novelty measure, and a three-band waveform.

`Mix/BeatModel.swift` runs a small neural beat and bar-line tracker, Beat This! by Foscarin,
Schlüter and Widmer from ISMIR 2024, under the MIT licence. It runs on the Mac through Core ML from
`Models/BeatThis.mlpackage`, which is about 10 MB and takes 3 to 5 s per song, once. It corrects the
built-in grid where that grid counted the wrong pulse, a beat two-thirds or three-halves as long
as the real one. This error is common in fast vocaloid and J-pop songs, and it makes the planner
beat-match on the wrong beats. Everything else keeps the built-in grid. A larger role for the model
was measured and made mixes worse, as `Tools/ml/README.md` records. Without the model files the app
uses the built-in tracker alone.

`Mix/AutoMixer.swift` makes most transitions since version 3.1. It decides on one moment, the bar line
where the bass changes hands, and builds the rest around it. It scores every pair of bar lines in the
two songs. The weights, in `Mix/AutoMixerWeights.swift`, come from reference transitions whose songs
were lined up with the full recordings, so the exact place and the level of each song are known. When
two passages share the same harmony much more than the rest of the songs do, that match wins over the
learned score, anywhere in either song.

The level curves are medians of measured transitions. In 29 blends by Apple Music's AutoMix the next
song's highs come in about six seconds early while the old ones leave, the middle follows, and the
bass switches in one step. In 21 changes from DJ sets the next record starts on its first beat at full
level and the old one rings out. AutoMix calls that a drop. It uses one when the tempos don't fit, and
when the next song opens with its beat and bass, because a blend would cover that opening.

On songs left out of training, the engine put both ends of a blend within two bars of the reference in
18 % of 45 cases. The planner before it managed 7 %. Always leaving late and entering early also gets
18 %, so the learned weights help with the order of the choices more than with the exact bar. They rank
the reference in the best 0.3 % of all places, against 2.3 % for that simple rule. Where a DJ leaves a song in the middle could not be learned from this data, so a drop leaves in
the last 45 seconds. Of 848 test pairs, 5 % now end in a plain fade. It was 17 % before.

`Mix/MixPlanner.swift` is the earlier planner. It still finds samples and lyrics both songs share, and
those keep first place. It also supplies the fade and the other proposals in the editor. The "Fade
only" setting keeps to fades.

The planner also checks whether the next song has sampled the playing one. It judges speed and
pitch separately, because a producer can slow a sample with or without letting its pitch fall.
Good Life runs P.Y.T. at two-thirds speed, yet higher in pitch. The tempo ratio gives the speed,
and the harmony at that speed, tried at several pitches, gives the pitch. The playing song then
moves to that speed and pitch over 12 to 32 s before the overlap, which `MixPlan.approach` holds.
A DJ adjusts the pitch fader in the same way before bringing in the next record. The two songs
then run beat for beat, and the next song plays unchanged. Neither song changes pitch while both
are heard. Key nudges of a semitone or two work the same way.

When the planner finds a match at another speed in songs that may share no material, the learned
sample gate decides. `SampleGate` is a logistic model on six features of the match, trained on
reference mixes. When the gate says no, the planner can still offer the pair as a "Tempo match",
but only within 20 % of speed and two semitones. A bigger speed change between unrelated songs
sounds unnatural, and DJs make one in only about 1.4 % of transitions. Songs 12 to 20 % apart with
nothing lining up get a tempo ramp instead of a fade. The app records what happened to each
transition in `mix.log` in the data folder.

`Mix/SampleDatabase.swift` asks whether one of the two songs is documented as sampling the other,
or whether both sample the same record. WhoSampled has no API and blocks automated requests, so the
sources are MusicBrainz and Genius. MusicBrainz records "samples material" relationships. It is
open and needs no account, but its coverage is patchy. Genius's official API is far more complete
and knows interpolations, and it needs a token, which you enter in Settings. The lookups run in the
background, once per song, at MusicBrainz's limit of one request a second, and the app stores the
answers in `samples.json`. Planning never waits for a lookup, and the planner plans the pair again
if a link turns up. A confirmed link names the transition "Known sample", ranks it first and offers
the tempo move even when the tempos alone gave no clue. A link does not lower the evidence the
planner needs to place the passage. That was tried, and it invented matches in unrelated pairs.
Neither source says where the sample sits or how it was changed, so the planner still finds that in
the audio.

`Mix/MixSequencer.swift` orders what Autoplay lines up. It fetches the next five Autoplay songs, one
at a time, analyses them ahead, and chains them by how well each fits the song before. The fit
counts the tempo gap, allowing for half and double time, the key relationship and a shared artist.
The weights come from a conditional logit model trained on 501 transitions in 28 DJ-made sequences
with `Tools/ml/train_sequencer.py`. On held-out sequences the DJ's own choice ranks first 29.9 % of
the time, against 27.8 % for the hand-set weights it replaced and 20 % by chance. The gain is small,
and on this much data it isn't yet statistically clear. A small pull keeps Autoplay's own order
in close calls. The sequencer orders the songs to follow the song just before them, which is a Play
Next song when one is waiting. It leaves the next song alone once its transition is near, and it
never moves songs you queued, albums or playlists. The switch is "Order Autoplay songs for smoother
mixes" in Settings.

`Mix/MixPlan.swift` holds a transition as data. A plan has mix points, a length in bars, the
approach, a tempo curve and an optional loop. It also has breakpoint curves for volume, bass, mids,
highs, filter and echo on each deck, and lanes for each stem. The presets are Fade, Blend, Rise,
Cut, Echo Out and Loop. Blend is a cross-fade that hands the bass over. Cut and Echo Out both switch
on a bar line, on the phrase AutoMix chose.

`Mix/MixEngine.swift` runs two decks. Before the overlap, the playing deck follows the approach by
its position, so pausing and seeking during it are safe. The incoming track starts at an exact host
time, a phase lock keeps the beats together, and afterwards each song eases back to its own tempo
and pitch.

`Mix/StemSeparator.swift` runs HT-Demucs, under the MIT licence, through Core ML when "Mix with
stems" is on, which is the default, and the model is installed. As soon as the planner decides a
transition with the beats matched, of two bars or more, it splits the two stretches of the overlap
into vocals, drums, bass and the rest, and caches them. When both songs sing at once in the overlap,
the outgoing vocals stop on the beat before the incoming vocals start. In blends and drops the
old vocals, bass and drums end on the bar line where the new ones start. The earlier planner's
transitions follow the rules of Mosaikbox by Sowula and Knees from ISMIR 2024. Both songs' stems have
to be ready before the player reads the overlap. If they are not, the whole transition uses the EQ
instead, so nothing changes part-way. Without the model, transitions play whole songs.

`UI/Player/MixEditorView.swift` is the editor. Drag a waveform to move its mix point, drag curve
points, or pick a preset or another of AutoMix's proposals. A proposal or preset you pick only
applies to this play of the pair, and Keep saves it. The app keeps hand edits for each pair of
songs in `mixes.json`.

`UI/Player/MixTransitionViews.swift` draws the transition view in the full-screen player. Until the
hand-over it shows the next song's cover beside the playing one, over a background split between
their colours. `PlayerController.mixIncoming` holds the incoming song.

**Play Next.** A song you choose with Play Next is the next one played, whether you choose it on the
Mac or on your phone through Device Connect. Nothing moves it out of that place. AutoMix orders the
Autoplay songs after it to follow it, shuffle leaves it in front, switching shuffle off keeps it
there, and shared-queue guests' songs go behind it. If you press Play Next while a transition is
already audible, the song goes straight after the song fading in, and AutoMix mixes into it. If the
next song changes so late that the best transition's mix point or tempo approach has already gone by,
AutoMix uses the best transition still ahead for that play only and notes this in `mix.log`. If none
is left, the song follows without one. The ranking and your saved transitions stay as they were.

**Start Radio.** Start Radio, in a song's menu, fills the queue with that song's YouTube Music radio
at once and keeps adding to it, whether or not Autoplay is on. If you start it on the song that is
playing, the song keeps playing where it is, and the radio replaces what was lined up after it. Add
to Queue puts songs after the ones you queued yourself and before what Autoplay or a radio lined up.

**Videos in the queue.** With "Prefer audio versions" on, the app plays a video as its audio release
when one exists. It looks the release up as soon as the video is next and puts it in the queue then,
so AutoMix analyses and plans against what will really play. When there is no release, as with fan
uploads and freestyles, AutoMix analyses and mixes the video's own audio like any song. AutoMix
never mixes music videos that you chose to play as videos.

</details>

<details>
<summary><b>Sound, bit-perfect output and the equaliser</b></summary>

<br/>

These features come from [LastWave](https://github.com/Clash-Projects/LastWave-Native), an Android
YouTube Music client with audiophile features, adapted to Core Audio.

**Bit-perfect output.** This setting is in the Sound pane of Settings. The output runs at the song's
own sample rate, which is 48 kHz for YouTube's streams, in its deepest format, so nothing resamples
the audio. The equaliser, the limiter and loudness normalisation stay out of the path, AutoMix and karaoke pause, and
the volume slider sets the output's own volume. You can also keep the output to this app alone,
which Core Audio calls hog mode. The app undoes all of this when you turn the setting off or quit.
YouTube's audio is still lossy Opus, so this setting keeps everything after the decoder from
changing it.

**Signal path.** The Sound pane of Settings shows each stage and says whether the path is
bit-perfect.

**AutoEq headphone search.** In the equaliser, choose Find Your Headphones under Profile.

Three LastWave features were left out. Lossless add-ons stream Tidal through third-party servers
with DRM decryption and need a paid service. DSD playback has no DSD sources here. The "Studio
Master Clarity" enhancer colours the sound.

The equaliser comes from Metrolist v14. Open it from the Window menu or with ⇧⌘E. It has presets,
editable bands, a preamp and AutoEq import. It sits after AutoMix's mixing, so transitions are
unchanged, and it is bypassed when flat. Loudness normalisation has Quiet, Normal and Loud targets
and an optional boost of up to 3 dB. A limiter keeps added gain from clipping. An output button in
the player bar picks any speaker, including AirPlay ones, and the Mac still renders the mix.

</details>

<details>
<summary><b>Lyrics, scrobbling, your data and content filters</b></summary>

<br/>

These features came in from Metrolist v14.

**Lyrics.** SimpMusic and lrc.red join Better Lyrics, LRCLIB and YouTube Music. You can choose
which sources are used and which one wins, prefer word-synced lyrics, search every source and edit
timings. AutoMix plans a pair again when a song's lyrics change.

**Scrobbling.** The app scrobbles to Last.fm with your own API key and to ListenBrainz, and queues
listens made offline. With AutoMix on, a song counts from the hand-over.

**Your data.** Back Up Library and Restore in the File menu save and restore your library, without
any credentials. The app imports Metrolist, InnerTune, ViMusic and Kreate backups. It imports
playlists from Spotify, Apple Music and Deezer addresses, or from a CSV or text file. For private
and collaborative Spotify playlists it opens Exportify inside the app.

**Content filters.** You can hide any artist from a song's menu. In the Content pane of Settings you
can also block the artists on AiSList, a community list of AI-generated channels. Both filters apply
to Autoplay, search and Home. AiSList mostly lists AI video channels, so it catches few AI music
acts.

**Device Connect.** A paired Android phone running Metrolist can control this Mac. The setting is in
the Devices pane of Settings and is off by default. The phone is the remote, and AutoMix keeps
running on the Mac.

Casting to Google Cast, FCast and DLNA was left out, because without device authentication another
device on the network could pose as the receiver and collect the audio.

</details>

<details>
<summary><b>Concerts</b></summary>

<br/>

Concerts in the sidebar lists upcoming concerts by the artists you follow and listen to most, near a
place you type. The place can be a city, a county or state, or a whole country. The app never reads
your Mac's location. Apple Maps turns the place you type into coordinates. For a city, the page shows
the city's own concerts first, within 40 km, then those a short trip away, within 150 km, then the
rest of the country, each group sorted soonest first. You can also sort nearest first. A concert's
page has the date and local time, the venue with directions, the official ticket page, the event's
website when it has one, Add to Calendar, and the line-up. Each artist in the line-up links to their
page in the app, with a Listen button. Artist pages have a Concerts section, nearest first.

The listings come from two sources.
- Ticketmaster's Discovery API has official listings, ticket links and line-ups for the UK,
  Ireland, Europe, North America, Australia and New Zealand. It needs your own free key from
  developer.ticketmaster.com, which asks for no payment details and allows 5,000 lookups a day. You
  add the key in Concerts or in the Integrations pane of Settings, and the app keeps it in the
  Keychain. A search sends only the country, and the Mac works out the distances. The app keeps
  results for six hours, as Ticketmaster's terms ask.
- MusicBrainz is open, needs no key and covers every country, including Japan. Volunteers enter its
  concerts, so many are missing. The app asks it about up to 150 of your artists, in batches, at one
  request a second.

Two sources are not used. Bandsintown, which powers Spotify's concerts, only gives API access to
artists' teams with written approval. YouTube's own ticket shelf shows one event per artist, placed
by your IP address, so it can't follow a place you choose.

</details>

<details>
<summary><b>Shared queue</b></summary>

<br/>

Shared Queue lets other people on your network add songs to what this Mac is playing, much as
Spotify's Jam does. Open it from the sidebar, the people button in the player bar, the Window menu,
or ⇧⌘J. This Mac stays the player, so AutoMix mixes the guests' songs in like any other. Guests join
from Metrolist on Android, through its device picker and this Mac's "Shared queue" entry, or from
this app on another Mac, through the "Join a Shared Queue" side of the same window.

**It is off until you start it.** The app never restores a shared queue at launch. Ending it, or
quitting, closes every guest connection and the listener.

**Each new guest needs you.** "Let Someone Join" opens joining for 5 minutes, and both devices must
approve the same six digits. Remembered guests can rejoin without a code while a shared queue is
running. Removing a guest deletes their key and disconnects them.

**Guests add songs and don't take over.** Guests can add songs and remove the ones they added. "Let
guests control playback", which is off by default, also gives them play, pause, next, previous,
volume and repeat. The app always refuses seeking, clearing, reordering and moving playback to a
guest's phone.

**Turns are fair.** Contributors' queued songs alternate, and all of them come before Autoplay's.
Each guest can add 10 songs per request, have 20 waiting and add 30 in 10 minutes. Hidden artists
stay hidden.

**Guests use a separate identity.** Guests pair with a second device identity that is always
anonymous and has its own Keychain items. Your own phone's Device Connect pairing, in the Devices
pane of Settings, is unaffected. Metrolist only pairs devices on the same YouTube account, so by
default Android guests must be signed out of YouTube Music in Metrolist. "Let guests join while
signed in to YouTube Music", which is off by default, answers each guest with their own account's
label instead. The devices exchange no account details, but the guest's phone will then say this
Mac "uses the same account".

</details>

<details>
<summary><b>Playback identity and bot checks</b></summary>

<br/>

The app follows the Android Metrolist app here. It requests audio with anonymous device identities
that never carry the account's cookies and have their own visitor ID. It reports listening history
once per listen, through a signed-in WEB_REMIX request made only for that. `StreamResolver` removes
duplicate player requests and spaces them out. It cools identities down after repeated failures,
retries a bot check once with a fresh identity, and then backs off for 1 to 10 minutes instead of
hammering the endpoint.

When YouTube bot-checks a whole connection, it refuses every anonymous client, even with a valid
attestation token. Its own website does the same in a signed-out browser. For that case there is a
signed-in fallback, which is on by default once you sign in and which you can switch in the Account
pane of Settings. `StreamResolver.resolveSignedIn` asks as YouTube Music's web client with the
account's cookies. `InnerTube/PoToken.swift` mints BotGuard PO tokens in a web view, as the Android
app does. `InnerTube/PlayerCipher.swift` unscrambles the stream addresses by running yt-dlp's EJS
solver, `EJSSolver.swift`, pinned at version 0.8.0, in JavaScriptCore.

YouTube Music sends the "All" search tab as a top result followed by a flat run of single-row
sections. `Parser.searchSections` groups them by kind, and the app fetches the song results
alongside to fill out the Songs section.

</details>

<details>
<summary><b>Checks and measurement for developers</b></summary>

<br/>

Every check is a flag on the built binary. `METROLIST_HOME` redirects all of the app's storage and
settings, so tests never touch your own data.

```bash
METROLIST_HOME=/tmp/m .build/debug/Metrolist --featuretest       # offline feature checks
METROLIST_HOME=/tmp/m .build/debug/Metrolist --playnexttest      # Play Next and AutoMix
METROLIST_HOME=/tmp/m .build/release/Metrolist --radiotest       # Start Radio and queue order, live
METROLIST_HOME=/tmp/m .build/debug/Metrolist --mixplan A B --debug   # how the planner plans a pair
METROLIST_HOME=/tmp/m .build/debug/Metrolist --bitperfecttest [--live]
METROLIST_HOME=/tmp/m .build/debug/Metrolist --concerttest [--live]
METROLIST_HOME=/tmp/m .build/debug/Metrolist --videoplayertest   # music videos end to end, live
METROLIST_HOME=/tmp/m .build/debug/Metrolist --snapshot out/     # offscreen screenshots
METROLIST_HOME=/tmp/m METROLIST_WINDOWTEST=1 .build/debug/Metrolist   # the real window and player
```

For AutoMix measurement, use a release build. `Tools/run_audits.sh` runs all of these.

```bash
.build/release/Metrolist --mixaudit Tools/groundtruth/groups.csv   # plans by style group
.build/release/Metrolist --mixaudit --approved                      # the approved reference pairs
.build/release/Metrolist --mixaudit --pairs-file pairs.tsv          # any pairs
.build/release/Metrolist --analysisaudit Tools/groundtruth/silver   # beat grids against reference labels
.build/release/Metrolist --beatmodeltest refDir                     # the Core ML model against Python
.build/release/Metrolist --stemtest FILE START DIR                  # stems against PyTorch
```

Other checks are `--mixtest A B [--stems] [--ahead]`, `--mixplay A B`, `--analyze id`,
`--videomixtest`, `--soundtest`, `--outputtest`, `--sqtest`, `--sqnettest`, `--dctest`,
`--probe "query"`, `--matchwhy videoId`, `--potoken` and `--ciphertest`. `METROLIST_BEATMODEL=off`
turns the beat model off, and `METROLIST_MODELS=dir` points at another model folder.

</details>

---

## Disclaimer

**This is an unofficial, independent project. It is not affiliated with, endorsed by or sponsored
by Google, YouTube, YouTube Music, Spotify, Apple, Ticketmaster, MusicBrainz, Genius, WhoSampled,
Last.fm, ListenBrainz, Discord or the Metrolist or LastWave projects.** All product and company
names are trademarks of their respective owners. This README uses them only to say what this
software works with. Metrolist+ is inspired by Metrolist and has no connection to its developers.
Please report problems with Metrolist+ in this repository and not to the Metrolist project.

**Personal use only.** The app plays audio from YouTube Music through the same interfaces its own
web client uses. It is provided for personal, non-commercial use with your own account. It is not a
way to redistribute, record or download copyrighted music, and nothing here grants any right to the
music. You are responsible for following the laws where you live and the terms of the services you
use.

**Terms of service.** Using an unofficial client, signing in with account cookies, and working
around YouTube's bot checks, as described under "Playback identity and bot checks", may breach
YouTube's Terms of Service. It could lead to rate limits, blocked requests or action against your
account. Use the app at your own risk.

**Your credentials stay on your Mac.** The app stores the signed-in session, which is your account
cookies, and the optional Genius token in files in its data folder that only your user can read. It
uses the cookies only for requests to YouTube. It keeps the Last.fm and ListenBrainz sign-ins, the
Ticketmaster key and the Device Connect pairing keys in the macOS Keychain, never in files or
backups. Never commit any of these, and never share your data folder,
`~/Library/Application Support/Metrolist`, which also holds your library, your listening history and
cached audio. The folder keeps that name under Metrolist+, so an existing library carries over.

**Online lookups.** If "Look up known samples online" is on, the app sends the title and artist of
the playing and next songs to musicbrainz.org, and to Genius if you add a token. You can switch this
off in the AutoMix pane of Settings. The app also sends song titles, artists and lengths to the
lyrics sources you leave on in the Lyrics pane of Settings, which are Better Lyrics, LRCLIB,
SimpMusic and lrc.red. It sends what you play to Last.fm or ListenBrainz if you sign in to them.
Concerts sends artist names to MusicBrainz, and to Ticketmaster if you add your key, and sends the
place you type to Apple Maps. The app downloads the AI-artist blocklist from GitHub when that filter
is on, and the AutoEq headphone catalogue when you search it. Playlist import reads only the page
you give it. The app sends nothing else about you.

**Local network.** Device Connect and the shared queue are off until you switch them on. They listen
only on the local network, and every new device needs a six-digit code that you approve on the Mac.

**No warranty.** The software is provided "as is", without warranty of any kind, as the GNU General
Public License v3.0 in `LICENSE` sets out. Automatic analysis produces the transitions, and they may
not sound as intended.

**Third-party code and credit.** The design, and the way the app talks to YouTube Music, follow the
Metrolist Android app, which is licensed under GPL-3.0, and its authors deserve the credit for them.
`InnerTube/EJSSolver.swift` bundles yt-dlp's EJS solver under the Unlicense, with meriyah under ISC
and astring under MIT, and their licences and credits apply to those parts. The app uses two
services without bundling them. It opens Exportify, from github.com/watsonbox/exportify under MIT,
in a window for exporting private Spotify playlists. It downloads AiSList, from
github.com/Override92/AiSList under CC BY-NC 4.0, at run time when AI-artist blocking is on.

**Releases.** Builds are ad-hoc signed and not notarised, so macOS will ask you to allow the app in
System Settings, under Privacy & Security. Distribute the source with any build you share, as the
GPL requires.

---

## Acknowledgements

**Software, models and services**

- [Metrolist](https://github.com/MetrolistGroup/Metrolist) gave the design this app follows, and
  the way it talks to YouTube Music.
- [LastWave](https://github.com/Clash-Projects/LastWave-Native) gave bit-perfect output, the signal
  path and the AutoEq search.
- [Beat This!](https://github.com/CPJKU/beat_this), under MIT, is the beat and bar-line model.
- [HT-Demucs](https://github.com/facebookresearch/demucs), under MIT, separates the stems.
- [yt-dlp](https://github.com/yt-dlp/yt-dlp) provides the EJS solver for signed-in playback.
- MusicBrainz and Genius provide sample links. Better Lyrics, LRCLIB, SimpMusic and lrc.red provide
  lyrics. [AutoEq](https://github.com/jaakkopasanen/AutoEq) provides headphone curves.

**Research**

- F. Foscarin, J. Schlüter and G. Widmer, "Beat This! Accurate Beat Tracking Without DBN
  Postprocessing", *Proc. 25th ISMIR*, 2024.
  [doi:10.5281/zenodo.14877491](https://doi.org/10.5281/zenodo.14877491). This is the beat model.
- S. Rouard, F. Massa and A. Défossez, "Hybrid Transformers for Music Source Separation",
  *Proc. IEEE ICASSP*, 2023, pp. 1 to 5.
  [doi:10.1109/ICASSP49357.2023.10096956](https://doi.org/10.1109/ICASSP49357.2023.10096956). This
  is HT-Demucs, the stem model.
- R. Sowula and P. Knees, "Mosaikbox: Improving Fully Automatic DJ Mixing Through Rule-Based Stem
  Modification and Precise Beat-Grid Estimation", *Proc. 25th ISMIR*, 2024, pp. 850 to 857.
  [doi:10.5281/zenodo.14877463](https://doi.org/10.5281/zenodo.14877463). AutoMix's stem rules come
  from this paper.
- T. Kim, M. Choi, E. Sacks, Y.-H. Yang and J. Nam, "A Computational Analysis of Real-World DJ Mixes
  using Mix-To-Track Subsequence Alignment", *Proc. 21st ISMIR*, 2020, pp. 764 to 770.
  [doi:10.5281/zenodo.4245544](https://doi.org/10.5281/zenodo.4245544). It measures how far real DJs
  move tempo and pitch, and where they cue.
- J. Foote, "Automatic Audio Segmentation Using a Measure of Audio Novelty", *Proc. IEEE ICME*,
  2000, pp. 452 to 455. [doi:10.1109/ICME.2000.869637](https://doi.org/10.1109/ICME.2000.869637).
  The track analysis uses it to find section boundaries.

The technical paper on AutoMix version 2.0, the current version, is
[`docs/paper/automix-paper.pdf`](docs/paper/automix-paper.pdf). The paper on version 1.0, from
14 November 2026, stays in `docs/` as a record.

## License

GPL-3.0, like Metrolist. See `LICENSE`.
