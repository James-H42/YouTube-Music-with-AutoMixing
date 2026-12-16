import AppKit
import Foundation

/// Command-line checks added in version 3.0. Each flag ends the process when it is done.
enum V3Probes {
    @MainActor
    static func localScan(_ paths: [String], match: Bool) async {
        let library = LocalLibrary.shared
        for folder in library.folders { library.removeFolder(folder) }
        for path in paths { library.addFolder(URL(fileURLWithPath: path, isDirectory: true)) }
        await library.scan().value
        if match { await LocalMatcher.matchPending(library, force: true) }
        print("\(library.playableTracks.count) tracks, \(library.releases.count) albums")
        for release in library.releases {
            let link = library.links[release.id]
            print("== \(release.artist) — \(release.title) (\(release.year.map(String.init) ?? "-")) cover:\(release.artwork == nil ? "NONE" : "yes")" + (match ? " link: \(link?.status.rawValue ?? "-") \(link?.method ?? "") yt:\(link?.youTubeAlbumId ?? "-") mapped:\(link?.trackMap.count ?? 0)" : ""))
            for version in release.versions {
                print("   version: \(version.label) · \(version.tracks.count) tracks · edition: \(version.edition ?? "-") · \((version.folder as NSString).lastPathComponent)")
            }
            print("   titles: " + release.best.tracks.prefix(4).map { "\($0.track.map(String.init) ?? "?"). \($0.title)" }.joined(separator: " | "))
        }
        if !CommandLine.arguments.contains("--keep") { for folder in library.folders { library.removeFolder(folder) } }
    }

    static let flags = ["--seeall", "--ailabel", "--localscan"]
    static var isRequested: Bool { CommandLine.arguments.contains { flags.contains($0) } }

    static func runIfRequested() async {
        let args = CommandLine.arguments
        func value(after flag: String) -> String? {
            guard let index = args.firstIndex(of: flag), args.count > index + 1 else { return nil }
            return args[index + 1]
        }
        // `--seeall "artist"`: an artist page's "See All" lists, with how many items each holds
        // after following continuations and dropping uncredited fan videos.
        // `--ailabel query…`: searches songs and prints whether YouTube Music labels each as AI-generated.
        if let query = value(after: "--ailabel") {
            let songs = ((try? await YTMusic.search(query, filter: .songs).sections.flatMap(\.items)) ?? []).compactMap { item -> Song? in
                if case .song(let song) = item { return song } else { return nil }
            }
            for song in songs.prefix(8) {
                let answer = await AIMusicLabel.shared.isLabelled(song.id)
                print("\(song.id)  \(answer.map { $0 ? "AI-LABELLED" : "not labelled" } ?? "NO ANSWER")  \(song.title) — \(song.artistText)")
            }
            exit(0)
        }
        // `--localscan FOLDER… [--match]`: indexes folders into the test home's library (the
        // music files are only read) and prints albums, versions, editions, covers and titles;
        // `--match` also runs the matcher and prints each album's link.
        if args.contains("--localscan") {
            await localScan(args.drop { $0 != "--localscan" }.dropFirst().filter { !$0.hasPrefix("--") }, match: args.contains("--match"))
            exit(0)
        }
        if let query = value(after: "--seeall") {
            await seeAll(query)
            exit(0)
        }
    }

    private static func seeAll(_ query: String) async {
        guard let artist = try? await YTMusic.search(query, filter: .artists).sections.flatMap(\.items).compactMap({ item -> ArtistItem? in
            if case .artist(let artist) = item { return artist } else { return nil }
        }).first else { print("FAIL no artist for \(query)"); return }
        guard let page = try? await YTMusic.artist(artist.id) else { print("FAIL artist page"); return }
        print("artist \(page.artist.title) \(artist.id)")
        for section in page.sections {
            guard let more = section.more else { continue }
            let started = Date()
            let sections = (try? await YTMusic.sections(for: more)) ?? []
            let items = sections.flatMap(\.items)
            let videos = items.compactMap { item -> Song? in if case .song(let song) = item, song.isVideo { return song } else { return nil } }
            print(String(format: "  %@: %d items (%d videos) in %.1f s, artist filter %@", section.title, items.count, videos.count, Date().timeIntervalSince(started), more.artistId == nil ? "off" : "on"))
            for video in videos.prefix(4) { print("     \(video.title) — \(video.artistText)") }
        }
    }
}
