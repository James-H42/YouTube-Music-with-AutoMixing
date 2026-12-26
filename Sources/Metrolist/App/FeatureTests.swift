import AppKit
import Foundation
import Observation
import SwiftUI

/// `--featuretest`: offline checks for the features added on 2026-11-19. Run it with
/// `METROLIST_HOME` pointing at a throwaway folder: it writes a library there.
@MainActor
enum FeatureTests {
    private static var failures = 0

    private static func check(_ ok: Bool, _ label: String, _ detail: @autoclosure () -> String = "") {
        print("\(ok ? "PASS" : "FAIL") \(label)\(ok ? "" : " — \(detail())")")
        if !ok { failures += 1 }
    }

    static func run() {
        // METROLIST_RELINKCHECK=1 with METROLIST_HOME holding a copy of a real library: runs
        // one sync's merge with the playlists already listed and prints the result.
        if ProcessInfo.processInfo.environment["METROLIST_RELINKCHECK"] == "1" {
            let library = LibraryStore()
            library.mergeRemote(liked: nil, albums: nil, artists: nil, playlists: library.savedPlaylists)
            for playlist in library.playlists { print("local “\(playlist.name)” (\(playlist.songIds.count)) → \(playlist.remoteId ?? "not linked")") }
            print("sidebar:", library.sidebarPlaylists.map { entry -> String in
                switch entry { case .local(let p): "local:\(p.name)"; case .remote(let p): "account:\(p.title)" }
            })
            exit(0)
        }
        albumQueue()
        sidebarOrder()
        librarySaving()
        csvParsing()
        filterCounts()
        headerCrop()
        stemTiming()
        lyricWrapping()
        fullScreenToolbar()
        V3FeatureTests.run(check)
        print(failures == 0 ? "all feature checks passed" : "\(failures) feature check(s) failed")
        exit(failures == 0 ? 0 : 1)
    }

    /// 2026-11-21: stems in a transition. The outgoing vocals leave just before the incoming
    /// ones start, never with both heard for a quarter of the overlap; stems that arrive after a
    /// deck has read ahead change only what it reads next, faded in; a side without stems swaps
    /// its bass on the EQ.
    private static func stemTiming() {
        // 16 beats; the incoming sings from 37 % of the overlap, the outgoing throughout.
        let later = MixEngine.vocalHandOver(singingA: [0 ... 1], singingB: [0.37 ... 0.9], beats: 16, span: 8)
        let cut = later.curve?.points.first { $0.y < 0.001 }?.x ?? -1
        check(later.curve != nil && cut <= 0.37 && cut > 0.3 && later.curve!.value(at: 0.25) > 0.99,
              "the outgoing vocals stay until the beat before the incoming vocals, then leave", "out at \(cut)")
        let straight = MixEngine.vocalHandOver(singingA: [0 ... 1], singingB: [0 ... 1], beats: 16, span: 8)
        let first = straight.curve?.points.first { $0.y < 0.001 }?.x ?? -1
        check(first > 0 && first <= 1.0 / 16, "when both sing from the start, within the first beat", "out at \(first)")
        let brief = MixEngine.vocalHandOver(singingA: [0 ... 0.5], singingB: [0.45 ... 1], beats: 16, span: 8)
        check(brief.curve == nil, "less than a second of both singing leaves the outgoing vocals alone", String(format: "%.1f s together", brief.together))
        var lanes = StemLanes()
        lanes.vocals = MixCurve([(0, 1), (0.25, 0), (1, 0)])
        let onTime = MixEngine.stemGains(lanes, start: 100, span: 10, beats: 16, readFrom: 95)
        check(abs(onTime(101.25)[3] - 0.5) < 0.01, "stems in place in time follow the plan", "\(onTime(101.25)[3])")
        // The deck has already read up to 103 s (30 % of the overlap): from there the move fades in
        // over a beat instead of jumping to "vocals out".
        let late = MixEngine.stemGains(lanes, start: 100, span: 10, beats: 16, readFrom: 103)
        check(late(103.01)[3] > 0.9 && late(103.7)[3] < 0.01 && abs(late(103.3)[3] - 0.52) < 0.05,
              "late stems fade in from where the deck has read to, over a beat", "\(late(103.01)[3]) \(late(103.3)[3]) \(late(103.7)[3])")
        var plan = MixPlan(preset: .auto, outStart: 100, inPoint: 10, sync: true, beats: 16, seconds: 8, periodA: 0.5, periodB: 0.5,
                           outgoing: DeckLanes(volume: MixCurve([(0, 1), (1, 0)])), incoming: DeckLanes(volume: MixCurve([(0, 0), (1, 1)])))
        plan.outgoingStems = StemLanes(bass: MixCurve([(0, 1), (0.5, 1), (0.53, 0), (1, 0)]))
        plan.incomingStems = StemLanes(bass: MixCurve([(0, 0), (0.5, 0), (0.53, 1), (1, 1)]))
        plan.outgoing.bass = .constant(1)
        plan.incoming.bass = .constant(1)
        let fallback = MixEngine.withoutStems(plan, outgoing: true, incoming: false)
        check(fallback.outgoing.bass.isConstant && fallback.incoming.bass.value(at: 0.2) < 0.01 && fallback.incoming.bass.value(at: 0.8) > 0.99,
              "a side without its stems swaps its bass on the EQ")

        // 2026-12-23, the learned engine: both sides' stems in time, or the whole transition without.
        check(MixEngine.stemsInTime(readUpTo: 98, playedUpTo: 95, rate: 1, outStart: 100), "stems ready before the deck reads the overlap are used")
        check(!MixEngine.stemsInTime(readUpTo: 100.5, playedUpTo: 97.6, rate: 1, outStart: 100), "stems are not used once the deck has read into the overlap")
        check(!MixEngine.stemsInTime(readUpTo: 99.5, playedUpTo: 99, rate: 1, outStart: 100), "nor when there is no time to cue the next song again")
        func together(_ voices: (old: MixCurve, new: MixCurve), _ a: [ClosedRange<Double>], _ b: [ClosedRange<Double>]) -> Double {
            (0 ... 400).reduce(0.0) { most, step in
                let x = Double(step) / 400
                let old = a.contains { $0.contains(x) } ? voices.old.value(at: x) : 0
                let new = b.contains { $0.contains(x) } ? voices.new.value(at: x) : 0
                return max(most, min(old, new))
            }
        }
        for (a, b) in [([0.0 ... 1.0], [0.0 ... 1.0]), ([0.1 ... 0.5], [0.3 ... 1.0]), ([0.0 ... 0.84], [0.9 ... 1.0]), ([0.2 ... 1.0], [0.85 ... 1.0])] {
            let voices = MixEngine.vocalLanes(singingA: a, singingB: b, swap: 0.8, beats: 20)
            check(together(voices, a, b) < 0.51 && voices.old.value(at: 0.86) < 0.001, "never two singers at once, and the old one is gone by the beat after the swap",
                  "old \(a) new \(b): \(together(voices, a, b))")
        }
        let free = MixEngine.vocalLanes(singingA: [], singingB: [0 ... 1], swap: 0.8, beats: 20)
        check(free.new.value(at: 0.01) > 0.99, "a new voice with nobody singing over it is heard from the start")

        // 2026-12-23: the drop. The next song starts at full level at its own speed; the old one's
        // voice, bass and drums end there, and its stems are separated although no tempo is matched.
        let beats = (0 ..< 400).map { Double($0) * 0.5 }
        func track(shift: Int) -> TrackAnalysis {
            var x = TrackAnalysis(duration: 200, bpm: 120, beatConfidence: 1, beats: beats, beatStrength: beats.map { _ in 1 }, downbeatPhase: 0, key: 0,
                                  isMinor: false, keyConfidence: 1, energy: [Float](repeating: 1, count: 400), audibleStart: 0, audibleEnd: 199, introEnd: 0, outroStart: 190)
            x.beatChroma = FloatMatrix(rows: 400, columns: 12, values: (0 ..< 4800).map { ($0 % 12 + $0 / 192 + shift) % 7 == 0 ? 1 : 0.1 })
            x.beatTimbre = FloatMatrix(rows: 400, columns: 7, values: [Float](repeating: 0, count: 2800))
            x.beatLow = [Float](repeating: 1, count: 400); x.beatMid = x.beatLow; x.beatHigh = x.beatLow
            x.boundaries = stride(from: 0, to: 400, by: 32).map { $0 }
            return x
        }
        let (one, two) = (AutoMixer.Bars(track(shift: 0)), AutoMixer.Bars(track(shift: 3)))
        if let drop = AutoMixer.drop(one, two, AutoMixer.Match(one, two), stems: true), let swap = drop.swap {
            check(!drop.sync && drop.incoming.volume.value(at: 0) == 1 && drop.rates(at: 0.5, glide: true).incoming == 1, "a drop starts the next song at full level and at its own speed")
            check(drop.outgoing.volume.value(at: 1) == 0 && drop.duration(glide: true) * (1 - swap) <= 2.41, "the old song's tail is over within one bar", "\(drop.duration(glide: true)) s")
            check(MixEngine.usesStems(drop) && [drop.outgoingStems!.vocals, drop.outgoingStems!.bass, drop.outgoingStems!.drums].allSatisfy { $0.value(at: swap + 0.001) < 0.001 },
                  "its voice, bass and drums end where the new song begins")
            check(one.time.contains { abs($0 - (drop.outStart + swap * drop.seconds)) < 0.01 }, "it lands on a bar line of the old song")
        } else { check(false, "two steady songs can be dropped into each other") }
    }

    private static func song(_ id: String, album: String?) -> Song {
        Song(id: id, title: id, artists: [ArtistRef(name: "A", id: nil)], album: album.map { AlbumRef(name: $0, id: $0) })
    }

    /// Task 7: a queue made of one album stops at its end; anything else keeps Autoplay.
    private static func albumQueue() {
        let album = [song("a1", album: "MPREb_x"), song("a2", album: "MPREb_x"), song("a3", album: "MPREb_x")]
        check(PlayerController.albumId(of: album, source: nil) == "MPREb_x", "three tracks of one album are an album queue")
        check(PlayerController.albumId(of: [song("p", album: "MPREb_y")], source: "MPREb_y") == "MPREb_y", "a queue started from an album page is an album queue")
        check(PlayerController.albumId(of: album + [song("b", album: "MPREb_z")], source: nil) == nil, "a playlist mixing albums is not")
        check(PlayerController.albumId(of: [song("s", album: "MPREb_x")], source: nil) == nil, "a single song (radio) is not")
        check(PlayerController.albumId(of: album, source: "VLPL123") == "MPREb_x", "an album's songs played from a playlist page still count")
    }

    /// Tasks 6 and 9: the sidebar order is kept, and a local playlist with an account copy
    /// is listed once.
    private static func sidebarOrder() {
        try? FileManager.default.removeItem(at: AppPaths.library)
        let library = LibraryStore()
        let first = library.createPlaylist(name: "First")
        let second = library.createPlaylist(name: "Second")
        library.mergeRemote(liked: nil, albums: nil, artists: nil, playlists: [PlaylistItem(id: "PLremote", title: "Remote")])
        check(library.sidebarPlaylists.map(\.id) == ["local:\(first.id)", "local:\(second.id)", "remote:PLremote"], "default order: local then account playlists",
              library.sidebarPlaylists.map(\.id).description)
        library.moveSidebarPlaylists(from: IndexSet(integer: 2), to: 0)
        library.moveSidebarPlaylists(from: IndexSet(integer: 2), to: 1)
        let arranged = library.sidebarPlaylists.map(\.id)
        check(arranged == ["remote:PLremote", "local:\(second.id)", "local:\(first.id)"], "dragging rearranges the list", arranged.description)
        let third = library.createPlaylist(name: "Third")
        check(library.sidebarPlaylists.last?.id == "local:\(third.id)", "a new playlist goes at the end")
        library.saveNow()
        let reloaded = LibraryStore()
        check(reloaded.sidebarPlaylists.map(\.id) == library.sidebarPlaylists.map(\.id), "the order survives a restart")

        reloaded.link(first.id, toRemote: PlaylistItem(id: "PLcopy", title: "First"))
        let ids = reloaded.sidebarPlaylists.map(\.id)
        check(!ids.contains("remote:PLcopy") && ids.contains("local:\(first.id)"), "an uploaded playlist is listed once in the sidebar", ids.description)
        check(reloaded.savedPlaylists.contains { $0.id == "PLcopy" }, "and appears with the account's playlists (Playlists page)")
        // A sync sees the copy on the account; a later one no longer does (deleted on
        // another device): unlink, keep the local playlist.
        reloaded.mergeRemote(liked: nil, albums: nil, artists: nil, playlists: [PlaylistItem(id: "PLremote", title: "Remote"), PlaylistItem(id: "PLcopy", title: "First")])
        check(reloaded.playlist(first.id)?.remoteId == "PLcopy", "a sync that sees the copy keeps the link")
        reloaded.mergeRemote(liked: nil, albums: nil, artists: nil, playlists: [PlaylistItem(id: "PLremote", title: "Remote")])
        check(reloaded.playlist(first.id)?.remoteId == nil, "a copy deleted elsewhere unlinks the local playlist")

        // A failed request (no playlists at all) and a copy too new to be listed keep links.
        reloaded.link(second.id, toRemote: PlaylistItem(id: "PLnew", title: "Second"))
        reloaded.mergeRemote(liked: nil, albums: nil, artists: nil, playlists: [PlaylistItem(id: "PLremote", title: "Remote")])
        check(reloaded.playlist(second.id)?.remoteId == "PLnew", "a copy not listed yet stays linked")
        reloaded.mergeRemote(liked: nil, albums: nil, artists: nil, playlists: [PlaylistItem(id: "PLremote", title: "Remote"), PlaylistItem(id: "PLnew", title: "Second")])
        reloaded.mergeRemote(liked: nil, albums: nil, artists: nil, playlists: [])
        check(reloaded.playlist(second.id)?.remoteId == "PLnew", "an empty list (failed request) keeps the link")

        // The case seen on 2026-11-20: the link was lost, the copy is listed separately.
        try? FileManager.default.removeItem(at: AppPaths.library)
        let fresh = LibraryStore()
        let liked = fresh.createPlaylist(name: "Liked Songs - Spotify", songs: (0 ..< 3).map { song("v\($0)", album: nil) })
        let other = fresh.createPlaylist(name: "Same Name", songs: [song("w", album: nil)])
        fresh.mergeRemote(liked: nil, albums: nil, artists: nil, playlists: [
            PlaylistItem(id: "PLBbS0ZVq4_W0", title: "Liked Songs - Spotify", author: "3 tracks"),
            PlaylistItem(id: "PLsomeone", title: "Same Name", author: "Someone", subtitle: "12 tracks"),
        ])
        check(fresh.playlist(liked.id)?.remoteId == "PLBbS0ZVq4_W0", "a lost link is restored by name and song count")
        check(fresh.playlist(other.id)?.remoteId == nil, "a same-named playlist with another song count isn't linked")
        let sidebar = fresh.sidebarPlaylists.map(\.id)
        check(sidebar.filter { $0.contains("PLBbS0ZVq4_W0") }.isEmpty && sidebar.count == 3, "and the sidebar lists it once", sidebar.description)
        check(LibraryStore.trackCount(of: PlaylistItem(id: "x", title: "x", subtitle: "Someone • 1,204 songs")) == 1204, "song counts with separators are read")
    }

    /// The library saves in the background: a save asked for straight away must still win, and only
    /// what changed is reported to views.
    private static func librarySaving() {
        try? FileManager.default.removeItem(at: AppPaths.library)
        let library = LibraryStore()
        let known = song("save-1", album: "Album")
        library.remember([known])
        for name in ["A", "B", "C"] { library.createPlaylist(name: name) }
        library.saveNow()
        check(LibraryStore().playlists.map(\.name) == library.playlists.map(\.name) && LibraryStore().song("save-1") == known, "a save asked for now is on disk when it returns")
        let written = try? FileManager.default.attributesOfItem(atPath: AppPaths.library.path)[.systemFileNumber] as? Int
        library.remember([known])
        RunLoop.main.run(until: Date().addingTimeInterval(1))
        let later = try? FileManager.default.attributesOfItem(atPath: AppPaths.library.path)[.systemFileNumber] as? Int
        check(written != nil && written == later, "remembering a song that hasn't changed writes nothing")
        var songsChanged = false
        withObservationTracking { _ = library.song("save-1") } onChange: { songsChanged = true }
        library.createPlaylist(name: "D")
        check(!songsChanged, "a new playlist doesn't redraw what shows a song")
        library.remember([song("save-2", album: nil)])
        check(songsChanged, "a new song does")
    }

    /// Artist header: a square portrait in a wide header is cropped around the faces.
    private static func headerCrop() {
        let area = CGSize(width: 1500, height: 400)
        let square = CGSize(width: 1000, height: 1000)
        let top = FillImage.placement(of: square, in: area, focus: nil, alignment: .top)
        check(top.width == 1500 && top.height == 1500 && top.minY == 0, "no faces, top alignment: the top of the picture", "\(top)")
        let face = FillImage.placement(of: square, in: area, focus: CGPoint(x: 0.5, y: 0.4), alignment: .top)
        check(abs(face.minY - (200 - 600)) < 0.5, "a face 40% down is centred in the header", "\(face)")
        let low = FillImage.placement(of: square, in: area, focus: CGPoint(x: 0.5, y: 0.98), alignment: .top)
        check(low.minY == -1100, "never past the bottom edge", "\(low)")
        let wide = FillImage.placement(of: CGSize(width: 3000, height: 800), in: area, focus: nil, alignment: .center)
        check(wide.width == 1500 && abs(wide.height - 400) < 0.5, "a banner of about the header's shape fits whole", "\(wide)")
    }

    /// Task 1: video-id columns, other separators and Excel's `sep=` line.
    private static func csvParsing() {
        let file = "Title,Artist,Album,YouTube Video ID\n\"A, B\",X,\"\",iCEToNLagMc\nNo id,Y,Z,\n"
        let tracks = PlaylistImporter.parseCSV(file)
        check(tracks.count == 2 && tracks[0].videoId == "iCEToNLagMc" && tracks[0].title == "A, B" && tracks[0].album == nil && tracks[1].videoId == nil,
              "the YouTube Video ID column is read", tracks.description)
        let semicolon = PlaylistImporter.parseCSV("\u{FEFF}Track name;Artist name(s);Duration (ms)\nSong;Someone;215000\n")
        check(semicolon.first?.title == "Song" && semicolon.first?.duration == 215, "semicolon-separated file with a byte-order mark", semicolon.description)
        let directive = PlaylistImporter.parseCSV("sep=;\nTitle;Artist\nSong, with comma;Someone\n")
        check(directive.first?.title == "Song, with comma", "a sep=; line chooses the separator", directive.description)
        let tabs = PlaylistImporter.parseCSV("title\tartist\turl\nSong\tSomeone\thttps://music.youtube.com/watch?v=UlKjIWvPNWY&list=x\n")
        check(tabs.first?.videoId == "UlKjIWvPNWY", "tab-separated file with a YouTube link", tabs.description)
        check(PlaylistImporter.youTubeVideoId("https://youtu.be/ATpVIK55l1c?t=3") == "ATpVIK55l1c", "youtu.be links")
        check(PlaylistImporter.youTubeVideoId("https://evil.example/watch?v=ATpVIK55l1c") == nil, "links to other sites are ignored")
    }

    /// 2026-11-21: the highlighted lyric line is laid out syllable by syllable (`FlowLayout`).
    /// Words break at spaces, so a line of Japanese was one word wider than the lyrics column
    /// beside a music video, and the end of it was cut off.
    private static func lyricWrapping() {
        final class Frames { var all: [Int: CGRect] = [:] }
        let frames = Frames()
        // 頸動脈からアイラブユーが噴き出て アイリスアウト, as BetterLyrics times it: one word, then another.
        let parts = [("頸動脈", 0), ("から", 0), ("アイ", 0), ("ラブ", 0), ("ユー", 0), ("が", 0), ("噴き", 0), ("出て ", 0), ("アイリス", 1), ("アウト", 1), ("short ", 2), ("words ", 3)]
        let width: CGFloat = 300
        let view = FlowLayout {
            ForEach(parts.indices, id: \.self) { index in
                Text(parts[index].0)
                    .font(.system(size: 30, weight: .bold, design: .rounded))
                    .layoutValue(key: FlowWord.self, value: parts[index].1)
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("flow")) } action: { frames.all[index] = $0 }
            }
        }
        .frame(width: width, alignment: .leading)
        .coordinateSpace(.named("flow"))
        let host = NSHostingView(rootView: view)
        host.frame = CGRect(x: 0, y: 0, width: width, height: 600)
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        let placed = parts.indices.compactMap { frames.all[$0] }
        check(placed.count == parts.count, "every syllable of the line is laid out", "\(placed.count) of \(parts.count)")
        let widest = placed.map(\.maxX).max() ?? .infinity
        let firstWord = parts.indices.filter { parts[$0].1 == 0 }.compactMap { frames.all[$0]?.width }.reduce(0, +)
        check(widest <= width + 0.5, "a line of Japanese without spaces wraps inside the lyrics column", String(format: "reaches %.0f of %.0f pt", widest, width))
        print(String(format: "  (its first word is %.0f pt wide in a %.0f pt column: kept whole, as before, it overflowed)", firstWord, width))
        // Words that fit still keep their syllables together on one row.
        if let a = frames.all[8], let b = frames.all[9] {
            check(abs(a.midY - b.midY) < 1, "a word that fits is not broken", "\(a) \(b)")
        }
    }

    /// 2026-11-21: in macOS full screen the toolbar sat over the top of a music video. While the
    /// player is open there, it now auto-hides (`ImmersiveWindowChrome.presentation`).
    private static func fullScreenToolbar() {
        let fullScreen: NSApplication.PresentationOptions = [.fullScreen, .autoHideMenuBar, .autoHideDock]
        let decide = ImmersiveWindowChrome.presentation
        check(decide(fullScreen, true, true, false) == fullScreen.union(.autoHideToolbar), "the player in full screen hides the toolbar until the pointer reaches the top")
        check(decide(fullScreen.union(.autoHideToolbar), true, true, false) == nil, "and leaves it so")
        check(decide(fullScreen.union(.autoHideToolbar), false, true, false) == fullScreen, "closing the player in full screen brings the toolbar back")
        check(decide(fullScreen.union(.autoHideToolbar), true, true, true) == fullScreen, "leaving full screen gives the toolbar back first")
        check(decide([], true, false, false) == nil, "outside full screen nothing changes")
        check(decide([.fullScreen], true, true, false) == nil, "never an option set AppKit rejects (auto-hiding toolbar without an auto-hiding menu bar)")
    }

    /// Task 10: the count shown beside a filter.
    private static func filterCounts() {
        check(FilterCount.text(shown: 3, total: 120, noun: "song") == "3 of 120 songs", "a filtered count reads “3 of 120 songs”", FilterCount.text(shown: 3, total: 120, noun: "song"))
        check(FilterCount.text(shown: 1, total: 1, noun: "song") == "1 of 1 song", "singular", FilterCount.text(shown: 1, total: 1, noun: "song"))
        check(FilterCount.text(shown: 2, total: 9, noun: "playlist") == "2 of 9 playlists", "other kinds of item")
    }
}
