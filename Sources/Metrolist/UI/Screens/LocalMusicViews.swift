import AppKit
import SwiftUI

/// The Apple Music style badge for a version's quality.
struct QualityBadge: View {
    let quality: LocalQuality

    var body: some View {
        if let badge = quality.badge {
            Label(badge, systemImage: quality.symbol)
                .labelStyle(.titleAndIcon)
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .foregroundStyle(.secondary)
                .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(.secondary.opacity(0.6), lineWidth: 1))
                .accessibilityLabel(badge)
        }
    }
}

/// Library › Local Music: albums found in the chosen folders, or the songs.
struct LocalMusicView: View {
    @Environment(AppModel.self) private var model
    @Bindable private var library = LocalLibrary.shared
    @AppStorage("localMusicShows") private var shows = "albums"
    @AppStorage("librarySort.Local Music") private var sortRaw = LibrarySort.artist.rawValue
    @AppStorage("librarySortDescending.Local Music") private var descending = false
    @ViewState private var filter = ""

    private var sort: LibrarySort { LibrarySort(rawValue: sortRaw) ?? .artist }

    private func sortName(_ text: String) -> String {
        let lowered = text.lowercased()
        return lowered.hasPrefix("the ") ? String(lowered.dropFirst(4)) : lowered
    }

    /// Albums in the chosen order, as the Albums and Playlists grids sort theirs.
    private func sorted(_ releases: [LocalRelease]) -> [LocalRelease] {
        let byTitle: (LocalRelease, LocalRelease) -> Bool = { sortName($0.title).localizedStandardCompare(sortName($1.title)) == .orderedAscending }
        var result = releases
        switch sort {
        case .recent:
            let added: (LocalRelease) -> Double = { $0.versions.flatMap(\.tracks).map(\.modified).max() ?? 0 }
            result.sort { added($0) > added($1) }
        case .played:
            let played = model.library.lastPlayed
            let last: (LocalRelease) -> Date? = { release in
                [played[release.id], LocalLibrary.shared.links[release.id]?.youTubeAlbumId.flatMap { played[$0] }].compactMap { $0 }.max()
            }
            result = result.enumerated().sorted { a, b in
                switch (last(a.element), last(b.element)) {
                case let (x?, y?): x > y
                case (_?, nil): true
                case (nil, _?): false
                default: a.offset < b.offset
                }
            }.map(\.element)
        case .title:
            result.sort(by: byTitle)
        case .artist:
            result.sort {
                let order = sortName($0.artist).localizedStandardCompare(sortName($1.artist))
                if order != .orderedSame { return order == .orderedAscending }
                return ($0.year ?? 0) == ($1.year ?? 0) ? byTitle($0, $1) : ($0.year ?? 0) < ($1.year ?? 0)
            }
        case .year:
            result.sort { ($0.year ?? 0) == ($1.year ?? 0) ? byTitle($0, $1) : ($0.year ?? 0) < ($1.year ?? 0) }
        }
        return descending ? result.reversed() : result
    }

    var body: some View {
        Group {
            if library.folders.isEmpty {
                ContentUnavailableView {
                    Label("No Local Music", systemImage: "internaldrive")
                } description: {
                    Text("Add a folder of music files and Metrolist+ plays them alongside YouTube Music. Files are only read, never changed.")
                } actions: {
                    Button("Add Folder…") { LocalMusicSettings.chooseFolder() }.buttonStyle(.glassProminent)
                }
            } else if library.isEmpty {
                ContentUnavailableView(library.isScanning ? "Looking for Music…" : "No Music Found", systemImage: "internaldrive",
                                       description: Text(library.isScanning ? "" : "The folders you added have no music files Metrolist+ can play."))
            } else {
                content
            }
        }
        .navigationTitle("Local Music")
        .toolbar {
            ToolbarItem {
                Picker("Show", selection: $shows) {
                    Text("Albums").tag("albums")
                    Text("Songs").tag("songs")
                }
                .pickerStyle(.segmented)
            }
            if shows != "songs" {
                ToolbarItem {
                    Menu {
                        Picker("Sort By", selection: $sortRaw) {
                            ForEach(LibrarySort.allCases) { Text($0 == .recent ? "Recently Added to This Mac" : $0.label).tag($0.rawValue) }
                        }
                        .pickerStyle(.inline)
                        Divider()
                        Toggle("Reverse Order", isOn: $descending)
                    } label: {
                        Label("Sort", systemImage: "arrow.up.arrow.down")
                    }
                    .help("Sort local albums")
                }
            }
        }
    }

    @ViewBuilder private var content: some View {
        let text = filter.trimmingCharacters(in: .whitespaces)
        if shows == "songs" {
            let all = library.playableTracks.sorted { ($0.artist, $0.album ?? "", $0.disc ?? 1, $0.track ?? 0) < ($1.artist, $1.album ?? "", $1.disc ?? 1, $1.track ?? 0) }.map { library.song($0) }
            LocalSongsScreen(title: "Local Music", kind: "Songs on This Mac", symbol: "internaldrive", tint: .teal, songs: all, emptyTitle: "No Songs")
        } else {
            let releases = sorted(text.isEmpty ? library.releases : library.releases.filter { $0.title.localizedStandardContains(text) || $0.artist.localizedStandardContains(text) })
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    FilterField(text: $filter, shown: releases.count, total: library.releases.count, loading: false)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 160, maximum: 220), spacing: 18)], alignment: .leading, spacing: 22) {
                        ForEach(releases) { release in
                            LocalReleaseCard(release: release)
                        }
                    }
                }
                .padding(24)
            }
        }
    }
}

struct LocalReleaseCard: View {
    let release: LocalRelease
    @Environment(AppModel.self) private var model

    var body: some View {
        let link = LocalLibrary.shared.links[release.id]
        Button {
            model.push(.album(link?.status == .matched ? (link?.youTubeAlbumId ?? release.id) : release.id))
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                ArtworkView(url: release.artwork ?? link?.thumbnail, size: 170, cornerRadius: 8)
                    .frame(maxWidth: .infinity)
                    .aspectRatio(1, contentMode: .fit)
                Text(release.title).font(.callout.weight(.medium)).lineLimit(1)
                Text(release.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                HStack(spacing: 4) {
                    if let badge = release.best.quality.badge {
                        Image(systemName: release.best.quality.symbol).accessibilityHidden(true)
                        Text(badge)
                    } else {
                        Text(release.best.tracks.first?.codec ?? "")
                    }
                    if release.versions.count > 1 { Text("· \(release.versions.count) versions") }
                }
                .font(.caption2)
                .foregroundStyle(.tertiary)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("Play", systemImage: "play.fill") { model.player.play(LocalLibrary.shared.songs(release.best, in: release), startAt: 0, source: release.id) }
            Button("Show in Finder", systemImage: "folder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: release.best.folder)]) }
        }
    }
}

/// Chooses which copy of an album its page plays: the streamed one or a local version.
/// Badges describe the chosen version only, and disappear on Streamed.
struct LocalVersionBar: View {
    let release: LocalRelease
    /// Nil when there is no streamed album (a local-only release).
    let streamed: Bool
    @Binding var choice: String

    var body: some View {
        HStack(spacing: 10) {
            Picker("Version", selection: $choice) {
                if streamed { Label("Streamed (YouTube Music)", systemImage: "cloud").tag("streamed") }
                ForEach(release.versions) { version in
                    Label(version.label + " · \(version.tracks.count) tracks" + (version.edition.map { " · " + $0 } ?? ""), systemImage: version.quality.symbol).tag(version.id)
                }
            }
            .pickerStyle(.menu)
            .fixedSize()
            if let version = release.versions.first(where: { $0.id == choice }) {
                QualityBadge(quality: version.quality)
                // What this copy is, from its folder's name, when the copies need telling apart.
                if let edition = version.edition {
                    Text(edition)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .help("From the folder's name: \((version.folder as NSString).lastPathComponent)")
                }
            }
        }
    }

    static func defaultChoice(_ release: LocalRelease, albumKey: String, preferLocal: Bool) -> String {
        if let saved = LocalLibrary.shared.chosenVersion(for: albumKey), saved == "streamed" || release.versions.contains(where: { $0.id == saved }) { return saved }
        return preferLocal ? release.best.id : "streamed"
    }
}

/// The page of a local album that isn't on YouTube Music (or wasn't recognised).
struct LocalAlbumView: View {
    let releaseId: String
    @Environment(AppModel.self) private var model
    @ViewState private var choice = ""

    var body: some View {
        if let release = LocalLibrary.shared.release(releaseId) {
            let version = release.versions.first { $0.id == choice } ?? release.best
            let songs = LocalLibrary.shared.songs(version, in: release)
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    PageHeader(
                        artwork: release.artwork,
                        kind: "Album · Local Music",
                        title: release.title,
                        subtitle: release.year.map(String.init) ?? "",
                        artists: [ArtistRef(name: release.artist, id: nil)],
                        details: "\(songs.count) songs, \(Int((version.tracks.map(\.duration).reduce(0, +) / 60).rounded())) min"
                    ) {
                        Button("Play", systemImage: "play.fill") { model.player.play(songs, startAt: 0, source: release.id) }
                            .buttonStyle(.glassProminent).controlSize(.large)
                        Button("Shuffle", systemImage: "shuffle") { model.player.play(songs, startAt: 0, shuffled: true, source: release.id) }
                            .buttonStyle(.glass).controlSize(.large)
                        Button("Show in Finder", systemImage: "folder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: version.folder)]) }
                            .labelStyle(.iconOnly).buttonStyle(.glass).controlSize(.large)
                    }
                    LocalVersionBar(release: release, streamed: false, choice: $choice)
                        .padding(.horizontal, 24)
                        .onChange(of: choice) { LocalLibrary.shared.choose(choice, for: release.id) }
                    if let link = LocalLibrary.shared.links[release.id] {
                        Text(link.status == .matched ? "Identified by \(link.method)." : "Not found on MusicBrainz or YouTube Music, so its own tags are shown. Nothing is matched by guesswork.")
                            .font(.callout).foregroundStyle(.secondary).padding(.horizontal, 24)
                    }
                    SongList(songs: songs, numbered: true, showArtwork: false, showAlbum: false)
                        .padding(.horizontal, 14)
                }
                .padding(.bottom, 16)
                .background(alignment: .top) { ArtworkBackdrop(url: release.artwork) }
            }
            .navigationTitle(release.title)
            .onAppear { if choice.isEmpty { choice = LocalVersionBar.defaultChoice(release, albumKey: release.id, preferLocal: true) } }
        } else {
            ContentUnavailableView("Album Not Found", systemImage: "internaldrive", description: Text("Its files may have been moved or removed."))
        }
    }
}

/// The streamed album page's songs with the chosen local version swapped in, track by track.
@MainActor
enum LocalAlbumMerge {
    struct Result {
        var songs: [Song]
        /// Streamed songs the version doesn't have.
        var streamedFallback: Set<String>
    }

    static func merge(streamed: [Song], version: LocalVersion, release: LocalRelease) -> Result {
        // The map saved when the release was matched comes first: it also covers releases
        // matched by position, whose titles are in another language ("君の名は。"). A version
        // the saved map doesn't cover is matched by title, then by position.
        let streamedIds = Set(streamed.map(\.id))
        let saved = (LocalLibrary.shared.links[release.id]?.trackMap ?? [:]).filter { id, video in
            streamedIds.contains(video) && version.tracks.contains { $0.id == id }
        }
        let map = saved.count * 2 >= max(1, version.tracks.count) ? saved
            : LocalMatcher.trackMap(version.tracks, streamed, identified: true)
                ?? LocalMatcher.positionalMap(version.tracks, streamed) ?? saved
        var byVideo: [String: LocalTrack] = [:]
        for track in version.tracks { if let video = map[track.id] { byVideo[video] = track } }
        var fallback = Set<String>()
        let songs = streamed.map { song -> Song in
            if let track = byVideo[song.id] {
                var local = LocalLibrary.shared.song(track, in: release)
                local.artists = song.artists
                local.album = song.album
                local.explicit = song.explicit
                if track.artwork == nil { local.thumbnail = song.thumbnail }
                return local
            }
            fallback.insert(song.id)
            return song
        }
        return Result(songs: songs, streamedFallback: fallback)
    }
}

/// The artist page's "Local Music" shelf: local albums by this artist that aren't on
/// YouTube Music (unreleased, rare or unrecognised).
struct ArtistLocalMusicSection: View {
    let artistName: String
    @Environment(AppModel.self) private var model

    var body: some View {
        let releases = LocalLibrary.shared.unmatchedReleases(byArtist: artistName)
        if !releases.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text("Local Music").font(.title2.bold()).padding(.horizontal, 24)
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: 18) {
                        ForEach(releases) { release in LocalReleaseCard(release: release).frame(width: 170) }
                    }
                    .padding(.horizontal, 24)
                }
                .scrollIndicators(.hidden)
            }
        }
    }
}

/// Settings › Local Music.
struct LocalMusicSettings: View {
    @Bindable private var library = LocalLibrary.shared
    @Environment(AppModel.self) private var model

    static func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.prompt = "Add"
        panel.message = "Choose folders of music. Files are only read, never changed."
        guard panel.runModal() == .OK else { return }
        for url in panel.urls { LocalLibrary.shared.addFolder(url) }
        Task { @MainActor in
            await LocalLibrary.shared.scan().value
            await LocalMatcher.matchPending()
        }
    }

    var body: some View {
        @Bindable var settings = model.settings
        Form {
            Section("Folders") {
                if library.folders.isEmpty { Text("No folders yet.").foregroundStyle(.secondary) }
                ForEach(library.folders, id: \.self) { folder in
                    HStack {
                        Label(folder.path(percentEncoded: false), systemImage: "folder").lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Button("Remove") { library.removeFolder(folder) }
                    }
                }
                HStack {
                    Button("Add Folder…") { Self.chooseFolder() }
                    Button("Rescan") {
                        Task { @MainActor in
                            await library.scan().value
                            await LocalMatcher.matchPending(force: true)
                        }
                    }
                    .disabled(library.folders.isEmpty || library.isScanning)
                    if library.isScanning { ProgressView().controlSize(.small) }
                }
                LabeledContent("Found", value: "\(library.playableTracks.count) songs in \(library.releases.count) albums")
                Toggle("Prefer local files on album pages", isOn: $settings.preferLocalFiles)
                Text("Albums you also have as files open on your best local version (Dolby Atmos, then Hi-Res Lossless, then Lossless). Pick another, or Streamed, from the album's version menu; the choice is remembered.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Section("Identifying Albums") {
                Text("Albums are recognised from MusicBrainz ids in their tags, else by a MusicBrainz search that must agree on every track's length within 3 seconds, and then linked to YouTube Music by titles and lengths. Anything that doesn't match keeps its own tags: nothing is matched by guesswork, and files are never changed. MusicBrainz and YouTube Music see only album and artist names.")
                    .font(.callout).foregroundStyle(.secondary)
                Text("Fingerprint matching (AcoustID) isn't available yet.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Section("Unsupported Files") {
                let unsupported = library.unsupportedTracks
                if unsupported.isEmpty {
                    Text("None. MP3, AAC, ALAC, FLAC, WAV, AIFF, CAF, Ogg Opus and Dolby Digital Plus (E-AC-3, including Dolby Atmos) play.")
                        .font(.callout).foregroundStyle(.secondary)
                } else {
                    ForEach(unsupported.prefix(50)) { track in
                        VStack(alignment: .leading, spacing: 2) {
                            Text((track.path as NSString).lastPathComponent).lineLimit(1)
                            Text(track.unsupported ?? "").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    if unsupported.count > 50 { Text("and \(unsupported.count - 50) more").foregroundStyle(.secondary) }
                }
            }
        }
        .formStyle(.grouped)
    }
}
