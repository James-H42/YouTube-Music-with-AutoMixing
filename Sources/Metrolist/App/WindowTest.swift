import AppKit
import SwiftUI
import AVFoundation

/// `METROLIST_WINDOWTEST=1`: opens the real main window, shows and hides the full-screen
/// player, and prints whether the window's close, minimise and zoom buttons stay usable.
/// Run it with `METROLIST_HOME` pointing at a throwaway folder.
@MainActor
enum WindowTest {
    static var isEnabled: Bool { ProcessInfo.processInfo.environment["METROLIST_WINDOWTEST"] == "1" }

    /// Test windows stay behind every other app's windows and never take the keyboard, so tests can
    /// run while the owner works. `METROLIST_WINDOWTEST_FRONT=1` opens them in front instead.
    nonisolated static var staysBehind: Bool {
        let environment = ProcessInfo.processInfo.environment
        return environment["METROLIST_WINDOWTEST"] == "1" && environment["METROLIST_WINDOWTEST_FRONT"] != "1"
    }

    static func stayBehind() {
        guard staysBehind else { return }
        NSApp.setActivationPolicy(.accessory)
        NotificationCenter.default.addObserver(forName: NSWindow.didUpdateNotification, object: nil, queue: nil) { note in
            MainActor.assumeIsolated {
                let below = NSWindow.Level(rawValue: NSWindow.Level.normal.rawValue - 1)
                if let window = note.object as? NSWindow, window.level == .normal { window.level = below }
            }
        }
    }

    private static func bringForward(_ window: NSWindow) {
        if staysBehind { window.orderBack(nil) } else { window.makeKeyAndOrderFront(nil) }
    }

    static func run() {
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2))
            // Start from a window filling the screen, as most people use it.
            if let window = mainWindow, let screen = window.screen ?? NSScreen.main {
                window.setFrame(screen.visibleFrame, display: true)
                try? await Task.sleep(for: .seconds(1))
                // macOS window tiling (Window > Move & Resize > Fill), which re-tiles windows
                // whose frame changes: METROLIST_WINDOWTEST_TILE=1.
                if ProcessInfo.processInfo.environment["METROLIST_WINDOWTEST_TILE"] == "1" {
                    bringForward(window)
                    @MainActor func find(_ menu: NSMenu?, _ title: String) -> NSMenuItem? {
                        if let menu { menu.delegate?.menuNeedsUpdate?(menu); menu.update() }
                        if ProcessInfo.processInfo.environment["METROLIST_WINDOWTEST_MENUS"] == "1" { print("menu \(menu?.title ?? "-"): \(menu?.items.map(\.title) ?? [])") }
                        for item in menu?.items ?? [] {
                            if item.title == title { return item }
                            if let found = find(item.submenu, title) { return found }
                        }
                        return nil
                    }
                    if let fill = find(NSApp.mainMenu, "Fill"), let menu = fill.menu, let index = Optional(menu.index(of: fill)) {
                        menu.performActionForItem(at: index)
                        print("chose Window > Fill")
                    } else {
                        print("no Fill menu item")
                    }
                    try? await Task.sleep(for: .seconds(1.5))
                }
            }
            // METROLIST_WINDOWTEST_LOCALFOLDER=path: that folder becomes Local Music's only folder
            // (test homes share one settings suite, so earlier runs' folders are forgotten first).
            if let path = ProcessInfo.processInfo.environment["METROLIST_WINDOWTEST_LOCALFOLDER"] {
                let library = LocalLibrary.shared
                for folder in library.folders { library.removeFolder(folder) }
                library.addFolder(URL(fileURLWithPath: path, isDirectory: true))
                // Long enough for the scan and the match with YouTube Music.
                for _ in 0 ..< 40 where library.links.values.allSatisfy({ $0.status != .matched }) { try? await Task.sleep(for: .seconds(0.5)) }
                try? await Task.sleep(for: .seconds(2))
                print("local music: \(library.releases.map { "\($0.title) (\($0.versions.count) versions)" })")
            }
            // METROLIST_WINDOWTEST_SIZE=1440x900: the main window's size for the captures below.
            if let spec = ProcessInfo.processInfo.environment["METROLIST_WINDOWTEST_SIZE"]?.split(separator: "x").compactMap({ Double($0) }), spec.count == 2,
               let window = mainWindow, let screen = window.screen ?? NSScreen.main {
                let area = screen.visibleFrame
                let size = CGSize(width: min(spec[0], area.width), height: min(spec[1], area.height))
                window.setFrame(CGRect(x: area.midX - size.width / 2, y: area.midY - size.height / 2, width: size.width, height: size.height), display: true)
                try? await Task.sleep(for: .seconds(1))
            }
            // METROLIST_WINDOWTEST_STAGE="videoId seconds lyrics|karaoke": the full-screen player on a
            // cached song at that point, with lyrics beside it (and karaoke on), as screen-stage-<mode>.png.
            if let spec = ProcessInfo.processInfo.environment["METROLIST_WINDOWTEST_STAGE"]?.split(separator: " ").map(String.init), spec.count == 3 {
                await stage(id: spec[0], at: Double(spec[1]) ?? 30, mode: spec[2])
                exit(0)
            }
            // METROLIST_WINDOWTEST_REMOTE="id id id": a phone's Device Connect commands (the ones
            // Metrolist on Android sends) played into this Mac's player through DCTarget, with a
            // capture after each, as screen-remote-<n>.png. The transport and pairing are left out.
            if let ids = ProcessInfo.processInfo.environment["METROLIST_WINDOWTEST_REMOTE"]?.split(separator: " ").map(String.init), !ids.isEmpty {
                await remote(ids)
                exit(0)
            }
            // METROLIST_WINDOWTEST_SETTINGS=1: the Settings window, as screen-settings.png.
            if ProcessInfo.processInfo.environment["METROLIST_WINDOWTEST_SETTINGS"] == "1" {
                try? await Task.sleep(for: .seconds(3))
                // The app menu's "Settings…" item (⌘,), as a person would open it.
                if let appMenu = NSApp.mainMenu?.items.first?.submenu,
                   let index = appMenu.items.firstIndex(where: { $0.keyEquivalent == "," }) {
                    appMenu.performActionForItem(at: index)
                }
                try? await Task.sleep(for: .seconds(2.5))
                if let settings = NSApp.windows.first(where: { $0.isVisible && $0 !== mainWindow && $0.frame.width > 300 }) {
                    print("settings window \(Int(settings.frame.width)) × \(Int(settings.frame.height)); toolbar items: \(settings.toolbar?.visibleItems?.count ?? -1) visible of \(settings.toolbar?.items.count ?? -1)")
                    captureWindow(settings, "settings")
                } else { print("no settings window") }
                exit(0)
            }
            // METROLIST_WINDOWTEST_EQ="Sennheiser HD 600": that headphone's AutoEq profile loaded and
            // the equalizer window pictured, as screen-equalizer.png.
            if let query = ProcessInfo.processInfo.environment["METROLIST_WINDOWTEST_EQ"] {
                if let entry = try? await AutoEQ.search(AutoEQ.catalog(), query).first,
                   let result = try? await AutoEQ.download(entry.profileAddress) {
                    MasterEQ.shared.profile = result.profile
                    MasterEQ.shared.enabled = true
                    print("equalizer: \(result.profile.name), \(result.profile.bands.count) filters, preamp \(result.profile.preamp) dB")
                } else { print("no AutoEq profile for \(query)") }
                let window = NSWindow(contentRect: CGRect(x: 200, y: 200, width: 680, height: 600), styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
                window.title = "Equalizer"
                window.contentView = NSHostingView(rootView: EqualizerView().environment(AppModel.shared))
                bringForward(window)
                try? await Task.sleep(for: .seconds(3))
                captureWindow(window, "equalizer")
                exit(0)
            }
            // METROLIST_WINDOWTEST_SHEET=welcome|whatsNew: the first-run sheet, as screen-sheet-<name>.png.
            if let name = ProcessInfo.processInfo.environment["METROLIST_WINDOWTEST_SHEET"] {
                try? await Task.sleep(for: .seconds(4))
                if let sheet = mainWindow?.attachedSheet { captureWindow(sheet, "sheet-\(name)") } else { print("no sheet") }
                if let inner = mainWindow?.attachedSheet?.attachedSheet { try? await Task.sleep(for: .seconds(4)); captureWindow(inner, "sheet-\(name)-inner") }
                exit(0)
            }
            // METROLIST_WINDOWTEST_ROUTES="album:ID artist:ID localalbum:ID": each page pushed and
            // captured as window-route-<n>.png (album version menus, artist Local Music shelves).
            if let routes = ProcessInfo.processInfo.environment["METROLIST_WINDOWTEST_ROUTES"]?.split(separator: " ").map(String.init) {
                let model = AppModel.shared
                for (index, spec) in routes.enumerated() {
                    // "_" stands for a space in the routes that take text; ids keep theirs (MPREb_…).
                    let raw = spec.split(separator: ":", maxSplits: 1).map(String.init)
                    let parts = raw.count == 2 && ["localtitle", "artistof", "search"].contains(raw[0])
                        ? [raw[0], raw[1].replacingOccurrences(of: "_", with: " ")] : raw
                    guard parts.count == 2 else { continue }
                    model.path = []
                    model.sidebar = .home
                    try? await Task.sleep(for: .seconds(1))
                    switch parts[0] {
                    case "album", "localalbum": model.push(.album(parts[1]))
                    case "artist": model.push(.artist(parts[1]))
                    case "wrapped": model.push(.wrapped(Int(parts[1]) ?? 2026))
                    case "localtitle":
                        guard let release = LocalLibrary.shared.releases.first(where: { $0.title == parts[1] }) else { print("no local album \(parts[1])"); continue }
                        // The Version menu's entries, as the page labels them.
                        print("versions of \(release.title): " + release.versions.map { $0.label + " · \($0.tracks.count) tracks" + ($0.edition.map { " · " + $0 } ?? "") }.joined(separator: " | "))
                        let link = LocalLibrary.shared.links[release.id]
                        model.push(.album(link?.status == .matched ? (link?.youTubeAlbumId ?? release.id) : release.id))
                    case "artistof":
                        guard let id = LocalLibrary.shared.links.values.first(where: { $0.artist == parts[1] })?.youTubeArtistId else { print("no artist id for \(parts[1])"); continue }
                        model.push(.artist(id))
                    case "search": model.push(.search(parts[1]))
                    default: continue
                    }
                    try? await Task.sleep(for: .seconds(7))
                    capture("route-\(index)")
                    // METROLIST_WINDOWTEST_VERSIONMENU=1: the album's Version menu opened as well, as
                    // screen-route-<n>-menu.png (the window with the menu above it).
                    if ProcessInfo.processInfo.environment["METROLIST_WINDOWTEST_VERSIONMENU"] == "1" { openVersionMenu("route-\(index)-menu") }
                }
                exit(0)
            }
            // METROLIST_WINDOWTEST_SWEEP="700 900 1180": every main page at each window width
            // (points), with a song loaded, for checking that titles scale and nothing is cut.
            // METROLIST_WINDOWTEST_PAGES limits the pages ("home albums concerts …").
            if let widths = ProcessInfo.processInfo.environment["METROLIST_WINDOWTEST_SWEEP"]?.split(separator: " ").compactMap({ Double($0) }), !widths.isEmpty {
                await sweep(widths)
                exit(0)
            }
            // METROLIST_WINDOWTEST_POWER="scenario idA idB seconds": holds the app in one state
            // for measuring its power use from outside (`top`). Scenarios: idle, visible, hidden,
            // full (the full-screen player with lyrics), mix (an AutoMix transition with stems).
            if let spec = ProcessInfo.processInfo.environment["METROLIST_WINDOWTEST_POWER"]?.split(separator: " ").map(String.init), spec.count == 4 {
                await powerScenario(spec[0], ids: [spec[1], spec[2]], seconds: Double(spec[3]) ?? 60)
                exit(0)
            }
            // METROLIST_WINDOWTEST_MOTION="Artist|Album": the full-screen player for a song of that
            // album with "Play animated album covers" on; prints when the animated cover shows.
            if let spec = ProcessInfo.processInfo.environment["METROLIST_WINDOWTEST_MOTION"]?.split(separator: "|").map(String.init), spec.count == 2 {
                let model = AppModel.shared
                model.settings.animatedAlbumCovers = true
                model.player.play([Song(id: "windowtest-motion", title: "Motion test", artists: [ArtistRef(name: spec[0])], album: AlbumRef(name: spec[1]))])
                model.player.pause()
                model.showExpandedPlayer = true
                try? await Task.sleep(for: .seconds(12))
                print("player open: \(model.showExpandedPlayer)")
                exit(0)
            }
            // METROLIST_WINDOWTEST_MIX="idA idB": a real (muted) AutoMix transition in the
            // full-screen player, pictured before, while both covers show, and after the next
            // song takes over.
            if let ids = ProcessInfo.processInfo.environment["METROLIST_WINDOWTEST_MIX"]?.split(separator: " ").map(String.init), ids.count == 2 {
                await mixTransition(ids)
                exit(0)
            }
            // METROLIST_WINDOWTEST_SHOWCASE="idA idB": pictures of the main screens for the README,
            // with a transition from A into B (both cached in the test home).
            if let ids = ProcessInfo.processInfo.environment["METROLIST_WINDOWTEST_SHOWCASE"]?.split(separator: " ").map(String.init), ids.count == 2 {
                await showcase(ids)
                exit(0)
            }
            // METROLIST_WINDOWTEST_PUSH=1: open a page with a back button first (a concert
            // page, which needs no network), to check the button doesn't show over the player.
            if ProcessInfo.processInfo.environment["METROLIST_WINDOWTEST_PUSH"] == "1" {
                AppModel.shared.push(.concert("windowtest"))
                try? await Task.sleep(for: .seconds(1))
            }
            // METROLIST_WINDOWTEST_CONCERTS=1: start from the Concerts page, whose toolbar has a
            // sort menu and a refresh button (they showed over the player on 2026-11-22).
            if ProcessInfo.processInfo.environment["METROLIST_WINDOWTEST_CONCERTS"] == "1" {
                AppModel.shared.sidebar = .concerts
                try? await Task.sleep(for: .seconds(2))
            }
            report("normal")
            AppModel.shared.showExpandedPlayer = true
            try? await Task.sleep(for: .seconds(1.5))
            report("full-screen player")
            try? await Task.sleep(for: .seconds(4))
            report("full-screen player later")
            // METROLIST_WINDOWTEST_FULLSCREEN=1: the open player in macOS's own full screen, where
            // the toolbar moves to a window of its own above the content.
            if ProcessInfo.processInfo.environment["METROLIST_WINDOWTEST_FULLSCREEN"] == "1", let window = mainWindow {
                // Only the active app's window can enter full screen.
                if !staysBehind {
                    NSApp.setActivationPolicy(.regular)
                    NSApp.activate(ignoringOtherApps: true)
                }
                bringForward(window)
                try? await Task.sleep(for: .seconds(1))
                window.toggleFullScreen(nil)
                try? await Task.sleep(for: .seconds(3))
                report("player in macOS full screen")
                window.toggleFullScreen(nil)
                try? await Task.sleep(for: .seconds(3))
                report("player after full screen")
            }
            AppModel.shared.showExpandedPlayer = false
            try? await Task.sleep(for: .seconds(1.5))
            report("closed again")
            // Metrolist 14.0.1 fixed its Mac app not reopening after being hidden: close the
            // window, then send the event a click on the Dock icon sends.
            NSApp.windows.first { $0.title == "Metrolist+" || $0.identifier?.rawValue.hasPrefix("main") == true }?.close()
            try? await Task.sleep(for: .seconds(1))
            print("after closing: main window visible = \(mainVisible)")
            let event = NSAppleEventDescriptor(eventClass: AEEventClass(kCoreEventClass), eventID: AEEventID(kAEReopenApplication),
                                               targetDescriptor: NSAppleEventDescriptor(processIdentifier: ProcessInfo.processInfo.processIdentifier),
                                               returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
            _ = try? event.sendEvent(options: [.noReply], timeout: 5)
            try? await Task.sleep(for: .seconds(1.5))
            print("after a Dock click: main window visible = \(mainVisible)")
            exit(0)
        }
    }

    /// Pictures of the main pages at each width, with the song with the longest title loaded
    /// (paused), as `window-sweep-<page>-<width>.png` and `screen-…`.
    private static func sweep(_ widths: [Double]) async {
        let model = AppModel.shared, player = model.player
        func wait(_ seconds: Double) async { try? await Task.sleep(for: .milliseconds(Int(seconds * 1000))) }
        guard let window = mainWindow else { print("FAIL main window not found"); return }
        if let song = model.library.allSongs.max(by: { $0.title.count < $1.title.count }) {
            player.play([song])
            player.muteOutputForTesting()
            await wait(2)
            player.pause()
            print("loaded \"\(song.title)\"")
        }
        // METROLIST_WINDOWTEST_INSPECTOR=lyrics|queue: the side panel open during the sweep.
        if let name = ProcessInfo.processInfo.environment["METROLIST_WINDOWTEST_INSPECTOR"], let tab = InspectorTab.allCases.first(where: { $0.rawValue.lowercased().hasPrefix(name) }) {
            model.toggleInspector(tab)
            await wait(1.5)
            print("with the \(tab.rawValue) panel open, the window's minimum size is \(Int(window.contentMinSize.width)) × \(Int(window.contentMinSize.height)) (min \(Int(window.minSize.width)))")
        }
        var pages: [(String, SidebarItem)] = [("home", .home), ("albums", .albums), ("artists", .artists), ("liked", .liked),
                                              ("downloads", .downloads), ("history", .history), ("concerts", .concerts)]
        pages += extraSweepPages
        if let only = ProcessInfo.processInfo.environment["METROLIST_WINDOWTEST_PAGES"]?.split(separator: " ").map(String.init) {
            pages = pages.filter { only.contains($0.0) }
        }
        for width in widths {
            if let screen = window.screen ?? NSScreen.main {
                let area = screen.visibleFrame
                let size = CGSize(width: min(width, area.width), height: min(760, area.height))
                window.setFrame(CGRect(x: area.minX + 40, y: area.maxY - size.height - 40, width: size.width, height: size.height), display: true)
            }
            for (name, item) in pages {
                model.path = []
                model.sidebar = item
                await wait(name == "home" || name == "concerts" ? 6 : 2.5)
                capture("sweep-\(name)-\(Int(width))")
            }
        }
    }

    private static func powerScenario(_ scenario: String, ids: [String], seconds: Double) async {
        let model = AppModel.shared, player = model.player
        func wait(_ seconds: Double) async { try? await Task.sleep(for: .milliseconds(Int(seconds * 1000))) }
        model.settings.autoMix = scenario == "mix"
        model.settings.mixStems = scenario == "mix"
        model.settings.autoplay = false
        if scenario != "idle" {
            player.play(ids.map { model.library.song($0) ?? Song(id: $0, title: $0) })
            player.muteOutputForTesting()
            await wait(3)
            player.muteOutputForTesting()
        }
        switch scenario {
        case "hidden": mainWindow?.orderOut(nil)
        case "full":
            model.settings.fullScreenLyrics = true
            model.showExpandedPlayer = true
        case "mix":
            for _ in 0 ..< 900 where player.nextMixPlan == nil { await wait(0.1) }
            if let plan = player.nextMixPlan {
                player.seek(to: max(0, plan.outStart - (plan.approach ?? 0) - 25))
                print("mix planned: \(plan.summary) at \(plan.outStart)"); fflush(stdout)
            }
        default: break
        }
        await wait(2)
        print("POWER READY \(scenario) pid \(ProcessInfo.processInfo.processIdentifier)"); fflush(stdout)
        if scenario == "full", ProcessInfo.processInfo.environment["METROLIST_WINDOWTEST_SHOTS"] == "1" {
            // Lyrics captures: now, after a few lines, and while browsing is not simulated.
            for (index, delay) in [4.0, 9.0, 9.0].enumerated() {
                await wait(delay)
                capture("lyrics-\(index)")
                print("lyrics capture \(index) at \(Int(player.position)) s, provider \(player.lyrics?.provider ?? "none")"); fflush(stdout)
            }
            return
        }
        await wait(seconds)
        print("window visible=\(mainWindow?.occlusionState.contains(.visible) == true)")
        print("POWER DONE playing=\(player.isPlaying) at \(Int(player.position)) s song=\(player.currentSong?.id ?? "-")")
    }

    /// Pages added by later features (Local Music and others), swept after the main ones.
    static var extraSweepPages: [(String, SidebarItem)] { [("localmusic", .localMusic)] }

    /// The songs for these ids, from the library or else from YouTube Music, so a test home that
    /// holds only the audio still shows titles, artists and covers.
    private static func resolvedSongs(_ ids: [String]) async -> [Song] {
        var songs: [Song] = []
        for id in ids {
            if let song = AppModel.shared.library.song(id), song.title != id { songs.append(song); continue }
            let found = try? await YTMusic.queue(videoId: id).songs.first { $0.id == id }
            songs.append(found ?? Song(id: id, title: id))
        }
        return songs
    }

    /// Clicks the page's Version pop-up and, while its menu is tracking, pictures the window and
    /// everything above it (the menu), then closes the menu.
    private static func openVersionMenu(_ label: String) {
        guard let window = mainWindow, let content = window.contentView else { return }
        func popUps(_ view: NSView) -> [NSPopUpButton] { (view as? NSPopUpButton).map { [$0] } ?? view.subviews.flatMap(popUps) }
        guard let button = popUps(content).first(where: { $0.itemTitles.contains { $0.contains("Streamed") } }) ?? popUps(content).first else {
            print("no version menu on this page"); return
        }
        print("version menu: \(button.itemTitles)")
        let timer = Timer(timeInterval: 1.2, repeats: false) { _ in
            MainActor.assumeIsolated {
                typealias CreateImage = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
                if let handle = dlopen("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics", RTLD_NOW),
                   let symbol = dlsym(handle, "CGWindowListCreateImage"), let screen = window.screen ?? NSScreen.screens.first {
                    let create = unsafeBitCast(symbol, to: CreateImage.self)
                    let f = window.frame
                    let rect = CGRect(x: f.minX, y: (NSScreen.screens.first?.frame.maxY ?? screen.frame.maxY) - f.maxY, width: f.width, height: f.height)
                    // kCGWindowListOptionOnScreenAboveWindow | kCGWindowListOptionIncludingWindow; best resolution.
                    if let image = create(rect, (1 << 1) | (1 << 3), UInt32(window.windowNumber), (1 << 0) | (1 << 3))?.takeRetainedValue() {
                        try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?
                            .write(to: AppPaths.root.appendingPathComponent("screen-\(label).png"))
                        print("wrote screen-\(label).png (\(image.width)×\(image.height))")
                    }
                }
                button.menu?.cancelTracking()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        button.performClick(nil)
    }

    private static func mixTransition(_ ids: [String]) async {
        let model = AppModel.shared, player = model.player
        func wait(_ seconds: Double) async { try? await Task.sleep(for: .milliseconds(Int(seconds * 1000))) }
        model.settings.autoMix = true
        model.settings.autoplay = false
        model.settings.animatedAlbumCovers = false
        let pair = await resolvedSongs(ids)
        player.play(pair)
        player.volume = 0
        model.showExpandedPlayer = true
        for _ in 0 ..< 600 where player.nextMixPlan == nil || !player.isPlaying || player.position < 1 { await wait(0.1) }
        guard let plan = player.nextMixPlan else { print("FAIL no transition planned"); return }
        print("planned: \(plan.summary), out at \(String(format: "%.1f", plan.outStart)) s")
        player.seek(to: max(0, plan.outStart - (plan.approach ?? 0) - 5))
        await wait(2)
        func state() -> String {
            "at \(String(format: "%.1f", player.position)) s playing=\(player.isPlaying) current=\(player.currentSong?.title ?? "-") incoming=\(player.mixIncoming?.title ?? "-") progress=\(player.mixActivity.map { String(format: "%.2f", $0.progress) } ?? "-")"
        }
        var lastLog = Date()
        print("before: \(state())")
        capture("mix-1-before")
        var sawPair = false, sawHandOver = false
        let deadline = Date().addingTimeInterval(60 + (plan.approach ?? 0))
        while Date() < deadline {
            await wait(0.1)
            if Date().timeIntervalSince(lastLog) > 2 { print("  \(state())"); lastLog = Date() }
            if !sawPair, player.mixIncoming != nil {
                sawPair = true
                await wait(1.2)
                print("both covers: \(state())")
                capture("mix-2-both")
            }
            if sawPair, !sawHandOver, player.mixIncoming == nil, player.currentIndex == 1 {
                sawHandOver = true
                await wait(1.4)
                print("taken over: \(state())")
                capture("mix-3-taken-over")
            }
            if sawHandOver, player.mixActivity == nil { break }
        }
        await wait(1)
        print("after: \(state())")
        capture("mix-4-after")
        print(sawPair ? "PASS the next cover joined during the transition" : "FAIL no incoming cover was shown")
        print(sawHandOver ? "PASS the next song took over half-way and its cover was centred" : "FAIL no hand-over seen")
        player.pause()
    }

    private static func remote(_ ids: [String]) async {
        let model = AppModel.shared, player = model.player
        func wait(_ seconds: Double) async { try? await Task.sleep(for: .milliseconds(Int(seconds * 1000))) }
        model.settings.autoMix = false
        var songs: [Song] = []
        for id in ids {
            if let song = model.library.song(id) { songs.append(song); continue }
            if let song = try? await YTMusic.queue(videoId: id).songs.first(where: { $0.id == id }) { songs.append(song) }
        }
        let target = DCTarget(player: player)
        var out: [[String: Any]] = []
        target.send = { _, message in out.append(message); return true }
        let phone = "simulated-phone-0001"
        func send(_ object: [String: Any]) { target.receive((try? JSONSerialization.data(withJSONObject: object)) ?? Data(), from: phone) }
        func last(_ type: String) -> [String: Any]? { out.last { ($0["type"] as? String) == type } }
        send(["type": "ATTACH"])
        let session = last("STATE")?["sessionId"] as? String ?? ""
        func command(_ body: [String: Any]) {
            let revision = ((last("STATE")?["snapshot"] as? [String: Any])?["queueRevision"] as? NSNumber)?.intValue ?? 0
            send(["type": "COMMAND", "sessionId": session, "queueRevision": revision, "command": body])
            let errors = out.compactMap { ($0["type"] as? String) == "ERROR" ? $0["error"] as? String : nil }
            print("remote \(body["action"] ?? "?"): now \(player.currentSong?.title ?? "-") at \(Int(player.position)) s, playing \(player.isPlaying)\(errors.isEmpty ? "" : ", errors \(errors)")")
        }
        command(["action": "REPLACE_QUEUE", "songs": songs.map(DCTarget.item(for:)), "index": 0, "positionMs": 0, "enabled": false, "title": "From the phone"])
        player.muteOutputForTesting()
        for _ in 0 ..< 300 where !player.isPlaying || player.position < 0.5 { await wait(0.1) }
        command(["action": "SEEK", "positionMs": 62_000])
        await wait(4)
        capture("remote-1")
        command(["action": "NEXT"])
        for _ in 0 ..< 300 where !player.isPlaying || player.position < 0.5 { await wait(0.1) }
        await wait(3)
        capture("remote-2")
        command(["action": "PAUSE"])
        await wait(2)
        capture("remote-3")
        send(["type": "RELEASE", "sessionId": session])
        print("remote: session \(session.isEmpty ? "not started" : "started and released"), \(out.count) messages to the phone")
    }

    private static func stage(id: String, at seconds: Double, mode: String) async {
        let model = AppModel.shared, player = model.player
        func wait(_ seconds: Double) async { try? await Task.sleep(for: .milliseconds(Int(seconds * 1000))) }
        model.settings.autoMix = false
        // Marketing captures: animated covers crop the cover, so they stay off here.
        model.settings.animatedAlbumCovers = false
        model.settings.animatedArtistArtwork = false
        // "cover": the player without lyrics; "video": a music video chosen on its own, in the video player.
        model.settings.fullScreenLyrics = mode != "cover" && mode != "video"
        var song = model.library.song(id)
        if song == nil { song = try? await YTMusic.queue(videoId: id).songs.first { $0.id == id } }
        player.play([song ?? Song(id: id, title: id)], chosen: mode == "video")
        player.muteOutputForTesting()
        for _ in 0 ..< 300 where !player.isPlaying || player.position < 0.5 { await wait(0.1) }
        if mode == "karaoke" {
            Karaoke.shared.level = 0
            Karaoke.shared.isOn = true
        }
        if mode == "video" {
            // The picture only: no closed captions drawn over it.
            let picture = NowPlayingVideo.shared.player
            picture.appliesMediaSelectionCriteriaAutomatically = false
            for _ in 0 ..< 100 where picture.currentItem == nil { await wait(0.1) }
            if let item = picture.currentItem, let group = try? await item.asset.loadMediaSelectionGroup(for: .legible) { item.select(nil, in: group) }
        }
        player.seek(to: max(0, seconds - 4))
        model.showExpandedPlayer = true
        if mode == "karaoke" {
            for second in 1 ... 14 {
                await wait(1)
                print(String(format: "karaoke +%d s: position %.1f, ready until %.1f", second, player.position, Karaoke.shared.readyUntil))
            }
        } else {
            await wait(8)
        }
        if mode == "karaoke" {
            Karaoke.shared.popoverRequestedForTesting = true
            await wait(1.5)
            if let main = mainWindow, let popover = NSApp.windows.first(where: { $0.isVisible && $0 !== main && $0.frame.width < 400 && $0.frame.height > 60 }) {
                let f = popover.frame, m = main.frame
                print("popover at \(Int(f.minX - m.minX)),\(Int(m.maxY - f.maxY)) size \(Int(f.width))x\(Int(f.height)) in window \(Int(m.width))x\(Int(m.height))")
                captureWindow(popover, "stage-popover")
            }
        }
        player.muteOutputForTesting()
        print("stage \(mode): \(player.currentSong?.title ?? "-") at \(Int(player.position)) s, karaoke \(Karaoke.shared.isOn)")
        capture("stage-\(mode)")
    }

    private static func showcase(_ ids: [String]) async {
        let model = AppModel.shared, player = model.player
        func wait(_ seconds: Double) async { try? await Task.sleep(for: .milliseconds(Int(seconds * 1000))) }
        guard let window = mainWindow else { print("FAIL main window not found"); return }
        if let screen = window.screen ?? NSScreen.main {
            let area = screen.visibleFrame
            let size = CGSize(width: min(1440, area.width), height: min(900, area.height))
            window.setFrame(CGRect(x: area.midX - size.width / 2, y: area.midY - size.height / 2, width: size.width, height: size.height), display: true)
        }
        model.settings.autoMix = true
        model.settings.autoplay = false
        model.settings.mixStems = true
        model.settings.animatedAlbumCovers = false
        model.settings.animatedArtistArtwork = false
        player.volume = 0.7
        player.muteOutputForTesting()
        let pair = await resolvedSongs(ids)
        await wait(10)
        capture("showcase-home")
        model.searchText = "Daft Punk"
        model.submitSearch()
        await wait(8)
        capture("showcase-search")
        model.searchText = ""
        if let album = pair[0].album?.id {
            model.push(.album(album))
            await wait(8)
            capture("showcase-album")
        }
        if let artist = pair[0].artists.first?.id {
            model.push(.artist(artist))
            await wait(10)
            capture("showcase-artist")
        }
        model.path = []

        // The pair, mixed: the transition editor, then the full-screen player through it.
        player.play(pair)
        player.muteOutputForTesting()
        for _ in 0 ..< 900 where player.nextMixPlan == nil || !player.isPlaying || player.position < 1 { await wait(0.1) }
        // Give a sample lookup time to name the transition.
        for _ in 0 ..< 100 where player.nextMixPlan?.known == nil { await wait(0.1) }
        guard let plan = player.nextMixPlan else { print("FAIL no transition planned"); return }
        print("planned: \(plan.summary) — \(plan.note)")
        capture("showcase-playing")
        model.showMixEditor = true
        await wait(4)
        if let sheet = window.attachedSheet ?? NSApp.windows.first(where: { $0.isSheet && $0.isVisible }) {
            captureWindow(sheet, "showcase-mix-editor")
        }
        model.showMixEditor = false
        await wait(1.5)
        model.showExpandedPlayer = true
        player.seek(to: max(0, plan.outStart - (plan.approach ?? 0) - 30))
        await wait(5)
        capture("showcase-player")
        // Just before the tempo approach (jumping into it leaves the planned transition behind),
        // then film from a moment before the mix point to after the next song takes over.
        player.seek(to: max(0, plan.outStart - (plan.approach ?? 0) - 3))
        var frames: [CGImage] = []
        var tookBoth = false, tookNext = false, handOverAt: Date?
        let deadline = Date().addingTimeInterval(60 + (plan.approach ?? 0))
        while Date() < deadline {
            player.muteOutputForTesting()
            if player.mixActivity == nil, player.currentIndex == 0, player.position < plan.outStart - 1 {
                try? await Task.sleep(for: .milliseconds(100))
                continue
            }
            if let image = composited(window, best: false) { frames.append(image) }
            try? await Task.sleep(for: .milliseconds(30))
            if !tookBoth, player.mixIncoming != nil {
                tookBoth = true
                // Let the covers settle, keep filming meanwhile.
                let settle = Date().addingTimeInterval(1.3)
                while Date() < settle {
                    if let image = composited(window, best: false) { frames.append(image) }
                    try? await Task.sleep(for: .milliseconds(30))
                }
                capture("showcase-transition")
            }
            if tookBoth, handOverAt == nil, player.mixIncoming == nil { handOverAt = Date() }
            if let handOverAt, !tookNext, Date().timeIntervalSince(handOverAt) > 1.5 {
                tookNext = true
                capture("showcase-taken-over")
                break
            }
        }
        let folder = AppPaths.root.appendingPathComponent("frames", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (index, frame) in frames.enumerated() {
            try? NSBitmapImageRep(cgImage: frame).representation(using: .png, properties: [:])?
                .write(to: folder.appendingPathComponent(String(format: "frame-%04d.png", index)))
        }
        print("transition: both covers \(tookBoth), taken over \(tookNext), \(frames.count) frames")
        model.settings.fullScreenLyrics = true
        await wait(6)
        capture("showcase-lyrics")
        model.settings.fullScreenLyrics = false
        model.showExpandedPlayer = false
        await wait(2)
        capture("showcase-bar")

        // A music video, played as a video.
        if let video = try? await YTMusic.search("Daft Punk Instant Crush official video", filter: .videos).sections.flatMap(\.items)
            .compactMap({ if case .song(let song) = $0, song.isMusicVideo { song } else { nil } }).first {
            player.play(song: video)
            player.muteOutputForTesting()
            model.showExpandedPlayer = true
            for _ in 0 ..< 300 where !NowPlayingVideo.shared.isShowing { await wait(0.1) }
            await wait(3)
            player.seek(to: 70)
            await wait(4)
            // Paused, the player keeps its controls on screen.
            player.pause()
            await wait(2)
            capture("showcase-video")
            model.showExpandedPlayer = false
        }
        player.pause()
    }

    /// A picture of the whole window frame, title bar included, in the test home. Also, when
    /// macOS allows it, the window as composited on screen (Liquid Glass and blur included),
    /// which `cacheDisplay` leaves out.
    static func capture(_ label: String) {
        guard let window = mainWindow, let frame = window.contentView?.superview, let rep = frame.bitmapImageRepForCachingDisplay(in: frame.bounds) else { return }
        frame.cacheDisplay(in: frame.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: AppPaths.root.appendingPathComponent("window-\(label).png"))
        print("window \(window.windowNumber): wrote window-\(label).png")
        captureWindow(window, label, plain: false)
    }

    /// The window as composited on screen, as `screen-<label>.png`.
    private static func captureWindow(_ window: NSWindow, _ label: String, plain: Bool = true) {
        guard let image = composited(window) else { return }
        let bitmap = NSBitmapImageRep(cgImage: image)
        try? bitmap.representation(using: .png, properties: [:])?.write(to: AppPaths.root.appendingPathComponent("screen-\(label).png"))
        print("window \(window.windowNumber): wrote screen-\(label).png (\(image.width)×\(image.height))")
    }

    /// The app's own window as the window server draws it. `CGWindowListCreateImage` is gone
    /// from the macOS 15 SDK but still answers for a process's own windows; it is looked up at
    /// run time, and nil means it isn't available.
    private static func composited(_ window: NSWindow, best: Bool = true) -> CGImage? {
        typealias CreateImage = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        guard let handle = dlopen("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics", RTLD_NOW),
              let symbol = dlsym(handle, "CGWindowListCreateImage") else { return nil }
        let create = unsafeBitCast(symbol, to: CreateImage.self)
        // kCGWindowListOptionIncludingWindow; kCGWindowImageBoundsIgnoreFraming (| kCGWindowImageBestResolution).
        return create(.null, 1 << 3, UInt32(window.windowNumber), (1 << 0) | (best ? 1 << 3 : 0))?.takeRetainedValue()
    }

    private static var mainWindow: NSWindow? {
        NSApp.windows.first { $0.identifier?.rawValue.hasPrefix("main") == true || $0.title == "Metrolist+" }
    }

    private static var mainVisible: Bool {
        NSApp.windows.contains { ($0.title == "Metrolist+" || $0.identifier?.rawValue.hasPrefix("main") == true) && $0.isVisible }
    }

    /// A window button counts as usable when it and every view above it are shown and it
    /// sits inside the window's visible frame.
    private static func report(_ label: String) {
        guard let window = NSApp.windows.first(where: { $0.identifier?.rawValue.hasPrefix("main") == true || $0.title == "Metrolist+" }) else {
            print("\(label): main window not found")
            return
        }
        var parts: [String] = []
        for (name, kind) in [("close", NSWindow.ButtonType.closeButton), ("minimise", .miniaturizeButton), ("zoom", .zoomButton)] {
            guard let button = window.standardWindowButton(kind) else { parts.append("\(name)=missing"); continue }
            var hidden = button.isHiddenOrHasHiddenAncestor
            var alpha = button.alphaValue
            var view: NSView? = button.superview
            while let current = view { alpha *= current.alphaValue; view = current.superview }
            if alpha < 0.05 { hidden = true }
            parts.append("\(name)=\(hidden ? "hidden" : "shown")\(button.isEnabled ? "" : ",disabled")")
        }
        // Buttons drawn in the title bar besides the window's own three (a back button, say).
        var titlebarButtons: [String] = []
        if let frame = window.contentView?.superview {
            func walk(_ view: NSView) {
                if let button = view as? NSButton, !button.isHiddenOrHasHiddenAncestor,
                   ![NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].contains(where: { window.standardWindowButton($0) === button }),
                   button.convert(button.bounds, to: nil).minY > window.frame.height - 60 {
                    var alpha = button.alphaValue
                    var up = button.superview
                    while let current = up { alpha *= current.alphaValue; up = current.superview }
                    if alpha > 0.05 { titlebarButtons.append(button.accessibilityLabel() ?? button.title) }
                }
                for sub in view.subviews { walk(sub) }
            }
            walk(frame)
        }
        print("\(label): titlebar buttons=\(titlebarButtons)")
        // Text the title bar shows (a page's title, say), in the window itself and, in full
        // screen, in the separate window that then holds the toolbar.
        var titlebarText: [String] = []
        for host in NSApp.windows where host === window || String(describing: type(of: host)).contains("FullScreen") {
            guard host.isVisible || host === window, let root = host.contentView?.superview ?? host.contentView else { continue }
            func walk(_ view: NSView) {
                if let field = view as? NSTextField, !field.isHiddenOrHasHiddenAncestor, !field.stringValue.isEmpty {
                    let rect = field.convert(field.bounds, to: nil)
                    var alpha = field.alphaValue
                    var up = field.superview
                    while let current = up { alpha *= current.alphaValue; up = current.superview }
                    if alpha > 0.05, host !== window || rect.minY > window.frame.height - 60 { titlebarText.append(field.stringValue) }
                }
                for sub in view.subviews { walk(sub) }
            }
            walk(root)
        }
        let options = NSApp.presentationOptions
        print("\(label): titlebar text=\(titlebarText) fullScreen=\(window.styleMask.contains(.fullScreen)) autoHideToolbar=\(options.contains(.autoHideToolbar)) contentHeight=\(Int(window.contentLayoutRect.height))")
        print("\(label): \(parts.joined(separator: " ")) frame=\(Int(window.frame.width))x\(Int(window.frame.height))@\(Int(window.frame.minX)),\(Int(window.frame.minY)) resizable=\(window.styleMask.contains(.resizable)) toolbar=\(window.toolbar.map { $0.isVisible ? "visible" : "hidden" } ?? "none") title=\(window.titleVisibility == .hidden ? "hidden" : "shown") items=\((window.toolbar?.items ?? []).map { "\($0.itemIdentifier.rawValue)\($0.isHidden ? "[hidden]" : "")" })")
        // METROLIST_WINDOWTEST_TREE=1: the views of the title bar area that draw something,
        // to find what shows above the full-screen player.
        if ProcessInfo.processInfo.environment["METROLIST_WINDOWTEST_TREE"] == "1", let frame = window.contentView?.superview {
            func dump(_ view: NSView, depth: Int) {
                guard depth < 14 else { return }
                let inTitlebar = view.convert(view.bounds, to: nil).maxY > window.frame.height - 80
                if inTitlebar || depth < 3 {
                    let effect = (view as? NSVisualEffectView).map { " material=\($0.material.rawValue) state=\($0.state.rawValue)" } ?? ""
                    let layer = view.layer.map { " layerBG=\($0.backgroundColor != nil) layerAlpha=\($0.opacity)" } ?? ""
                    print(String(repeating: "  ", count: depth) + "\(type(of: view)) \(Int(view.frame.minX)),\(Int(view.frame.minY)) \(Int(view.frame.width))x\(Int(view.frame.height))\(view.isHidden ? " HIDDEN" : "") alpha=\(view.alphaValue)\(effect)\(layer)")
                }
                for sub in view.subviews { dump(sub, depth: depth + 1) }
            }
            print("— view tree (\(label)) —")
            dump(frame, depth: 0)
        }
        // A picture of the whole window frame, title bar included, for checking by eye.
        if let frame = window.contentView?.superview, let rep = frame.bitmapImageRepForCachingDisplay(in: frame.bounds) {
            frame.cacheDisplay(in: frame.bounds, to: rep)
            let name = label.replacingOccurrences(of: " ", with: "-")
            try? rep.representation(using: .png, properties: [:])?.write(to: AppPaths.root.appendingPathComponent("window-\(name).png"))
        }
    }
}
