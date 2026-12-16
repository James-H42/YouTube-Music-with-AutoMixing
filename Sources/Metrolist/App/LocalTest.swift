import CryptoKit
import Foundation

/// `--localtest`: Local Music end to end with dummy files made by ffmpeg in the test home
/// (never the listener's own music). Matching needs the network; `--offline` skips it.
@MainActor
enum LocalTest {
    private static var failures = 0

    private static func check(_ ok: Bool, _ name: String, _ detail: @autoclosure () -> String = "") {
        if !ok { failures += 1 }
        let extra = detail()
        print("\(ok ? "PASS" : "FAIL") \(name)\(extra.isEmpty ? "" : " — " + extra)")
    }

    struct Spec {
        var path: String
        var title: String?
        var artist: String?
        var albumArtist: String?
        var album: String?
        var track: Int?
        var seconds: Double
        var args: [String]
        var extraTags: [String: String] = [:]
    }

    static func run() async {
        guard ProcessInfo.processInfo.environment["METROLIST_HOME"] != nil else {
            print("FAIL --localtest needs METROLIST_HOME (a test home), so no real data is touched")
            exit(1)
        }
        let offline = CommandLine.arguments.contains("--offline")
        let root = AppPaths.root.appendingPathComponent("LocalTestMusic", isDirectory: true)
        try? FileManager.default.removeItem(at: root)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)

        offlineParsers()

        // Graduation's real track list and lengths, from YouTube Music, so matching is real.
        var graduation: [(String, Double)] = []
        var graduationAlbum: AlbumPage?
        if !offline, let results = try? await YTMusic.search("Kanye West Graduation", filter: .albums) {
            let album = results.sections.flatMap(\.items).compactMap { item -> AlbumItem? in
                if case .album(let album) = item, album.title == "Graduation" { return album }
                return nil
            }.first
            if let album, let page = try? await YTMusic.album(album.id) {
                graduationAlbum = page
                graduation = page.songs.map { ($0.title, Double($0.duration ?? 200)) }
            }
        }
        if graduation.isEmpty {
            graduation = [("Good Morning", 195), ("Champion", 167), ("Stronger", 311), ("I Wonder", 243), ("Good Life", 207)]
        }
        print("Graduation: \(graduation.count) tracks\(graduationAlbum == nil ? " (offline list)" : " from YouTube Music \(graduationAlbum!.album.id)")")

        var specs: [Spec] = []
        let tone = ["-f", "lavfi", "-i"]
        func source(_ seconds: Double, _ frequency: Int = 440) -> [String] {
            tone + ["sine=frequency=\(frequency):duration=3,apad=whole_dur=\(String(format: "%.2f", seconds))"]
        }
        for (index, (title, seconds)) in graduation.enumerated() {
            let n = index + 1
            specs.append(Spec(path: "Kanye West/Graduation/\(String(format: "%02d", n)) \(title).flac", title: title, artist: "Kanye West", albumArtist: "Kanye West", album: "Graduation", track: n, seconds: seconds,
                              args: source(seconds) + ["-ac", "2", "-ar", "44100", "-c:a", "flac", "-sample_fmt", "s16"]))
            if n <= 4 {
                specs.append(Spec(path: "Hi-Res/Kanye West - Graduation [24-96]/\(String(format: "%02d", n)) \(title).m4a", title: title, artist: "Kanye West", albumArtist: "Kanye West", album: "Graduation [24bit-96kHz]", track: n, seconds: seconds,
                                  args: source(seconds, 523) + ["-ac", "2", "-ar", "96000", "-c:a", "alac", "-sample_fmt", "s32p"]))
            }
            if n <= 3 {
                specs.append(Spec(path: "MP3/Graduation/\(n) - \(title).mp3", title: title, artist: "Kanye West", albumArtist: nil, album: "Graduation", track: n, seconds: seconds,
                                  args: source(seconds, 330) + ["-ac", "2", "-c:a", "libmp3lame", "-b:a", "192k", "-id3v2_version", "3"]))
            }
        }
        // An unreleased album: never on YouTube Music, lengths made up.
        for (n, (title, seconds)) in [("Hurricane", 233.0), ("Law of Attraction", 197.0), ("We Got Love", 301.0), ("Alien", 211.0), ("New Body", 245.0)].enumerated() {
            specs.append(Spec(path: "Leaks/Yandhi/\(n + 1) \(title).flac", title: title, artist: "Kanye West", albumArtist: "Kanye West", album: "Yandhi", track: n + 1, seconds: seconds + 7,
                              args: source(seconds + 7, 600) + ["-ac", "2", "-ar", "48000", "-c:a", "flac", "-sample_fmt", "s32", "-bits_per_raw_sample", "24"]))
        }
        // 5.1 E-AC-3 (a stand-in for Dolby Atmos: ffmpeg can't write Joint Object Coding).
        specs.append(Spec(path: "Surround/Test Surround/01 Surround Tone.ec3", title: nil, artist: nil, albumArtist: nil, album: nil, track: nil, seconds: 20,
                          args: tone + ["sine=frequency=440:duration=20", "-ac", "6", "-c:a", "eac3", "-b:a", "640k"]))
        // Garbage tags, nested deeply.
        specs.append(Spec(path: "Deep/a/b/c/d/07 Mystery File.mp3", title: "\u{0001}\u{0002}", artist: "???", albumArtist: nil, album: "", track: nil, seconds: 12,
                          args: source(12) + ["-c:a", "libmp3lame", "-b:a", "128k"]))
        // A 120 BPM click track, for AutoMix's analysis (sine tones have no beats).
        specs.append(Spec(path: "Clicks/Tempo/01 Click 120.flac", title: "Click 120", artist: "Click Track", albumArtist: "Click Track", album: "Tempo", track: 1, seconds: 40,
                          args: ["-f", "lavfi", "-i", "aevalsrc=0.8*sin(2*PI*1000*t)*lt(mod(t\\,0.5)\\,0.03)+0.5*sin(2*PI*80*t)*lt(mod(t\\,2)\\,0.1):s=44100:d=40", "-ac", "2", "-c:a", "flac"]))
        // Unsupported.
        specs.append(Spec(path: "Old/Windows Song.wma", title: "Windows Song", artist: "Someone", albumArtist: nil, album: "Old", track: 1, seconds: 5,
                          args: source(5) + ["-c:a", "wmav2"]))
        // Opus in Ogg, with MusicBrainz-style tags.
        specs.append(Spec(path: "Opus/Night Drive/01 Night Drive.opus", title: "Night Drive", artist: "Test Artist", albumArtist: "Test Artist", album: "Night Drive", track: 1, seconds: 15,
                          args: source(15) + ["-c:a", "libopus", "-b:a", "128k"], extraTags: ["MUSICBRAINZ_ALBUMID": "11111111-2222-3333-4444-555555555555"]))

        let started = Date()
        for spec in specs { make(spec, in: root) }
        print(String(format: "made %d files in %.1f s", specs.count, Date().timeIntervalSince(started)))
        let before = fingerprints(root)

        // Scanning.
        let library = LocalLibrary.shared
        // Test homes share one settings suite: forget folders an earlier run added.
        for folder in library.folders { library.removeFolder(folder) }
        library.addFolder(root)
        await library.scan().value
        let tracks = library.tracks.values
        check(tracks.count == specs.count, "every file is found, nested folders included", "\(tracks.count) of \(specs.count)")
        let wma = tracks.first { $0.path.hasSuffix(".wma") }
        check(wma?.unsupported?.contains("Windows Media") == true, "WMA is listed as unsupported, with the reason", wma?.unsupported ?? "not found")
        let garbage = tracks.first { $0.path.hasSuffix("Mystery File.mp3") }
        check(garbage?.title == "Mystery File" && garbage?.artist == "Unknown Artist", "garbage tags fall back to the file name, without its track number", "\(garbage?.title ?? "?") / \(garbage?.artist ?? "?")")
        check(garbage?.track == 7, "a leading number in the file name becomes the track number", "\(garbage?.track ?? -1)")
        let flac = tracks.first { $0.path.hasSuffix("01 \(graduation[0].0).flac") && $0.path.contains("Kanye West/Graduation") }
        check(flac?.title == graduation[0].0 && flac?.album == "Graduation" && flac?.track == 1 && flac?.codec == "FLAC" && flac?.bitDepth == 16 && flac?.sampleRate == 44_100,
              "FLAC tags and format", "\(flac?.title ?? "") \(flac?.codec ?? "") \(flac?.bitDepth ?? 0)-bit \(flac?.sampleRate ?? 0)")
        check(abs((flac?.duration ?? 0) - graduation[0].1) < 0.1, "FLAC length", "\(flac?.duration ?? 0)")
        let alac = tracks.first { $0.path.contains("[24-96]") && $0.track == 1 }
        check(alac?.codec == "ALAC" && alac?.sampleRate == 96_000 && alac?.bitDepth == 24 && alac?.quality == .hiRes, "ALAC 24-bit/96 kHz is Hi-Res Lossless",
              "\(alac?.codec ?? "") \(alac?.bitDepth ?? 0) \(alac?.sampleRate ?? 0) \(String(describing: alac?.quality))")
        let mp3 = tracks.first { $0.path.contains("MP3/Graduation/1 -") }
        check(mp3?.codec == "MP3" && mp3?.quality == .lossy && mp3?.title == graduation[0].0 && mp3?.album == "Graduation", "MP3 with ID3v2.3 tags", "\(mp3?.title ?? "") \(mp3?.codec ?? "")")
        let yandhi = tracks.first { $0.album == "Yandhi" && $0.track == 1 }
        check(yandhi?.bitDepth == 24 && yandhi?.sampleRate == 48_000 && yandhi?.quality == .lossless, "24-bit/48 kHz FLAC is Lossless, not Hi-Res", "\(yandhi?.bitDepth ?? 0) \(yandhi?.sampleRate ?? 0)")
        let surround = tracks.first { $0.path.hasSuffix(".ec3") }
        check(surround?.codec == "E-AC-3" && surround?.channels == 6 && surround?.quality == .surround && surround?.atmos == false, "E-AC-3 5.1 plays, as surround (not Atmos)",
              "\(surround?.codec ?? "") \(surround?.channels ?? 0)ch \(surround?.unsupported ?? "")")
        let opus = tracks.first { $0.codec == "Opus" }
        check(opus?.title == "Night Drive" && opus?.musicBrainzRelease == "11111111-2222-3333-4444-555555555555" && opus?.unsupported == nil, "Ogg Opus with Vorbis comments and a MusicBrainz id",
              "\(opus?.title ?? "none") \(opus?.musicBrainzRelease ?? "")")
        check(flac?.artwork == nil || flac?.artwork?.hasPrefix("file://") == true, "artwork, when present, is a file on this Mac")

        // Versions of one release.
        let releases = library.releases.filter { $0.title == "Graduation" }
        check(releases.count == 1, "three copies of Graduation are one album", "\(releases.count) albums named Graduation")
        if let release = releases.first {
            check(release.versions.count == 3, "with three versions", release.versions.map(\.label).joined(separator: " | "))
            check(release.best.quality == .hiRes, "the default version is the best sounding (Hi-Res)", release.best.label)
            check(release.versions.map(\.quality) == [.hiRes, .lossless, .lossy], "versions are listed best first", release.versions.map { "\($0.quality)" }.joined(separator: ","))
            check(release.versions.first { $0.quality == .lossless }?.tracks.map(\.track) == Array(1 ... graduation.count).map { Optional($0) }, "a version's tracks are in order")
            check(release.best.label == "Hi-Res Lossless · 24-bit/96 kHz (ALAC)", "version label", release.best.label)
        }
        check(library.releases.contains { $0.title == "Yandhi" }, "Yandhi is an album of its own")

        // Incremental rescans.
        let rescanStart = Date()
        await library.scan().value
        let rescanTime = Date().timeIntervalSince(rescanStart)
        check(library.tracks.count == specs.count, "a rescan with nothing changed keeps everything", String(format: "%.2f s", rescanTime))
        let removed = root.appendingPathComponent(specs.last!.path)
        try? FileManager.default.moveItem(at: removed, to: AppPaths.root.appendingPathComponent("moved-away.opus"))
        await library.scan().value
        check(!library.tracks.values.contains { $0.codec == "Opus" }, "a removed file leaves the index")
        try? FileManager.default.moveItem(at: AppPaths.root.appendingPathComponent("moved-away.opus"), to: removed)
        await library.scan().value
        check(library.tracks.values.contains { $0.codec == "Opus" }, "and comes back when it returns")
        let reopened = LocalLibrary(file: AppPaths.root.appendingPathComponent("local-library.sqlite"))
        check(reopened.tracks.count == library.tracks.count, "the SQLite index keeps everything across launches", "\(reopened.tracks.count)")

        // Playback through the deck, at the file's own rate.
        if let alac {
            let engine = AudioEngine()
            let opened = AppModel.shared.media.open(videoId: alac.id)
            check(opened.fileURL?.path == alac.path, "a local song opens its file")
            engine.load(opened, startAt: 0, autoplay: true, normalize: false)
            var played = 0.0
            for _ in 0 ..< 30 {
                try? await Task.sleep(for: .milliseconds(100))
                played = engine.currentTime
                if played > 1 { break }
            }
            check(played > 0.5, "a local file plays through the audio engine", String(format: "%.2f s", played))
            check(engine.deckSampleRate == 96_000, "the deck runs at the file's rate (bit-perfect output follows it)", "\(engine.deckSampleRate)")
            engine.stop()
        }
        if let clicks = library.tracks.values.first(where: { $0.title == "Click 120" }) {
            let analysis = await TrackAnalyzer.shared.analysis(videoId: clicks.id, file: clicks.url)
            check(analysis.map { abs($0.bpm - 120) < 2 || abs($0.bpm - 60) < 1 || abs($0.bpm - 240) < 3 } == true, "AutoMix analyses a local file (a 120 BPM click track)", analysis.map { String(format: "%.1f BPM", $0.bpm) } ?? "no analysis")
        }
        if let surround {
            check(PlayerController.isSurroundLocal(LocalLibrary.shared.song(surround)), "surround and Atmos files are never mixed")
        }
        check(AppModel.shared.media.isAvailableOffline(flac?.id ?? ""), "local songs count as available offline")
        AppModel.shared.media.download([flac?.id ?? ""])
        check(AppModel.shared.media.state(for: flac?.id ?? "") == .none, "a local song is never downloaded from YouTube")

        // Matching (live).
        if !offline {
            let matchStart = Date()
            await LocalMatcher.matchPending(force: true)
            print(String(format: "matching took %.1f s", Date().timeIntervalSince(matchStart)))
            if let release = library.releases.first(where: { $0.title == "Graduation" }) {
                let link = library.links[release.id]
                check(link?.status == .matched && link?.youTubeAlbumId == graduationAlbum?.album.id, "Graduation is linked to its YouTube Music album",
                      "\(link?.status.rawValue ?? "none") by \(link?.method ?? "") → \(link?.youTubeAlbumId ?? "none")")
                check(library.release(forAlbum: graduationAlbum?.album.id ?? "")?.id == release.id, "the streamed album page knows its local copy")
                if let page = graduationAlbum {
                    let partial = release.versions.first { $0.quality == .hiRes }!
                    let merged = LocalAlbumMerge.merge(streamed: page.songs, version: partial, release: release)
                    check(merged.songs.filter(\.isLocal).count == 4 && merged.streamedFallback.count == page.songs.count - 4,
                          "the Hi-Res version plays its 4 tracks and the rest stream, marked", "\(merged.songs.filter(\.isLocal).count) local, \(merged.streamedFallback.count) streamed")
                    check(merged.songs.first?.isLocal == true && merged.songs.first?.artists.first?.id != nil, "a merged local track keeps the streamed artist links")
                    let full = release.versions.first { $0.quality == .lossless }!
                    let all = LocalAlbumMerge.merge(streamed: page.songs, version: full, release: release)
                    check(all.streamedFallback.isEmpty, "the full FLAC version covers every track", "\(all.streamedFallback.count) streamed")
                }
            }
            if let release = library.releases.first(where: { $0.title == "Yandhi" }) {
                let link = library.links[release.id]
                check(link?.status == .unmatched && link?.youTubeAlbumId == nil, "Yandhi is not forced onto a streamed album", "\(link?.status.rawValue ?? "none") \(link?.youTubeAlbumId ?? "")")
                let shelf = library.unmatchedReleases(byArtist: "Kanye West").map(\.title)
                check(shelf == ["Yandhi"], "Kanye West's artist page shows Yandhi under Local Music, not Graduation", shelf.joined(separator: ", "))
            }
            let garbageRelease = library.releases.first { $0.versions.contains { $0.tracks.contains { $0.path.hasSuffix("Mystery File.mp3") } } }
            check(garbageRelease.flatMap { library.links[$0.id]?.status } == .unmatched, "an untagged file is left unmatched")
        }

        // Search.
        check(library.search("Yandhi").count == 5, "search finds local songs by album", "\(library.search("Yandhi").count)")
        check(library.search("hurricane").first?.title == "Hurricane", "and by title, any case")

        let after = fingerprints(root)
        check(before == after, "no music file was changed (sizes, dates and contents)", "\(before.count) files")
        print(failures == 0 ? "all local music checks passed" : "\(failures) local music checks failed")
        exit(failures == 0 ? 0 : 1)
    }

    /// Byte-level parser checks that need no files.
    private static func offlineParsers() {
        // dec3 with one independent substream, no dependents, and the JOC extension flag.
        func dec3(joc: Bool) -> [UInt8] {
            let body: [UInt8] = [0x02, 0x80, 0x20, 0x0F, 0x00] + (joc ? [0x01, 0x10] : [])
            let size = body.count + 8
            return [0, 0, 0, UInt8(size)] + Array("dec3".utf8) + body
        }
        check(MP4.atmos(dec3: dec3(joc: true), at: 4), "a dec3 box with Joint Object Coding is Dolby Atmos")
        check(!MP4.atmos(dec3: dec3(joc: false), at: 4), "plain E-AC-3 is not")
        check(FileTags.numberPair("3/12") == (3, 12) && FileTags.numberPair("x") == (nil, nil) && FileTags.numberPair("0") == (nil, nil), "track numbers \"3/12\", garbage and zero")
        check(FileTags.year("2007-09-11") == 2007 && FileTags.year("in 1999") == 1999 && FileTags.year("12") == nil, "years from dates")
        check(LocalLibrary.baseAlbum("Graduation [24bit-96kHz]") == "Graduation" && LocalLibrary.baseAlbum("Kimi no Na wa. (Dolby Atmos)") == "Kimi no Na wa." && LocalLibrary.baseAlbum("Abbey Road (Remastered)") == "Abbey Road (Remastered)",
              "format words leave album titles; edition words stay", LocalLibrary.baseAlbum("Kimi no Na wa. (Dolby Atmos)"))
        check(LocalQuality(codec: "FLAC", sampleRate: 192_000, bitDepth: 24, atmos: false, channels: 2) == .hiRes && LocalQuality(codec: "ALAC", sampleRate: 44_100, bitDepth: 16, atmos: false, channels: 2) == .lossless
              && LocalQuality(codec: "E-AC-3", sampleRate: 48_000, bitDepth: nil, atmos: true, channels: 6) == .atmos && LocalQuality(codec: "AAC", sampleRate: 44_100, bitDepth: nil, atmos: false, channels: 2) == .lossy,
              "badges: Hi-Res above 48 kHz, Lossless, Dolby Atmos, none for lossy")
        check(LocalQuality.lossy.badge == nil && LocalQuality.atmos.badge == "Dolby Atmos", "lossy files have no badge")
        check(LocalMatcher.lengthsAgree([200, 180.5], [202.9, 178]) && !LocalMatcher.lengthsAgree([200, 180], [204, 180]) && !LocalMatcher.lengthsAgree([200], [200, 100]),
              "lengths must agree within 3 s, track for track")
        let id3 = Data([0x49, 0x44, 0x33, 3, 0, 0, 0, 0, 0, 23] + Array("TIT2".utf8) + [0, 0, 0, 6, 0, 0] + [0] + Array("Hello".utf8) + [0, 0])
        check(ID3.read(id3).title == "Hello", "an ID3v2.3 title frame")
        let utf16: [UInt8] = [1, 0xFF, 0xFE] + Array("ﾅ".utf16.flatMap { [UInt8($0 & 0xFF), UInt8($0 >> 8)] })
        check(ID3.string(utf16) == "ﾅ", "UTF-16 ID3 text")
        var tags = FileTags()
        tags.set("MUSICBRAINZ_ALBUMID", "not-a-uuid")
        check(tags.musicBrainzRelease == nil, "a malformed MusicBrainz id is ignored")
    }

    private static func make(_ spec: Spec, in root: URL) {
        let file = root.appendingPathComponent(spec.path)
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        var args = ["-loglevel", "error", "-y"] + spec.args
        var tags: [String: String] = spec.extraTags
        if let title = spec.title { tags["title"] = title }
        if let artist = spec.artist { tags["artist"] = artist }
        if let albumArtist = spec.albumArtist { tags["album_artist"] = albumArtist }
        if let album = spec.album { tags["album"] = album }
        if let track = spec.track { tags["track"] = "\(track)" }
        for (key, value) in tags.sorted(by: { $0.key < $1.key }) { args += ["-metadata", "\(key)=\(value)"] }
        args.append(file.path)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/opt/homebrew/bin/ffmpeg")
        process.arguments = args
        try? process.run()
        process.waitUntilExit()
        if process.terminationStatus != 0 { print("ffmpeg failed for \(spec.path)") }
    }

    private static func fingerprints(_ root: URL) -> [String: String] {
        var result: [String: String] = [:]
        guard let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.contentModificationDateKey]) else { return result }
        for case let url as URL in walker where !url.hasDirectoryPath {
            guard let data = try? Data(contentsOf: url) else { continue }
            let date = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)?.timeIntervalSince1970 ?? 0
            result[url.path] = "\(data.count)|\(date)|" + SHA256.hash(data: data).prefix(8).map { String(format: "%02x", $0) }.joined()
        }
        return result
    }
}
