import CryptoKit
import CoreServices
import Foundation
import Observation
import SQLite3

/// One music file on this Mac, as the index knows it. Files are only ever read.
struct LocalTrack: Codable, Hashable, Identifiable {
    /// "local:" and a hash of the path; doubles as the song id everywhere a song goes.
    var id: String
    var path: String
    var size: Int64
    var modified: Double
    var title: String
    var artist: String
    var albumArtist: String?
    var album: String?
    var track: Int?
    var trackCount: Int?
    var disc: Int?
    var year: Int?
    var genre: String?
    var isrc: String?
    var barcode: String?
    var musicBrainzRecording: String?
    var musicBrainzRelease: String?
    var musicBrainzReleaseGroup: String?
    var codec: String
    var sampleRate: Double
    var bitDepth: Int?
    var channels: Int
    var duration: Double
    var atmos: Bool
    /// The cover: a picture taken from the tags, or a cover file in the folder.
    var artwork: String?
    /// Why it can't be played, for files that can't.
    var unsupported: String?

    static func id(for path: String) -> String {
        "local:" + SHA256.hash(data: Data(path.utf8)).prefix(10).map { String(format: "%02x", $0) }.joined()
    }

    var url: URL { URL(fileURLWithPath: path) }
    var folder: String { (path as NSString).deletingLastPathComponent }
    var quality: LocalQuality { LocalQuality(codec: codec, sampleRate: sampleRate, bitDepth: bitDepth, atmos: atmos, channels: channels) }
}

/// How good a version sounds, best last. Badges follow Apple Music's: Lossless up to 48 kHz,
/// Hi-Res Lossless above it, Dolby Atmos for E-AC-3 with Joint Object Coding.
enum LocalQuality: Int, Comparable, Codable {
    case lossy, surround, lossless, hiRes, atmos

    init(codec: String, sampleRate: Double, bitDepth: Int?, atmos: Bool, channels: Int) {
        if atmos { self = .atmos }
        else if ["FLAC", "ALAC", "WAV", "AIFF", "PCM"].contains(codec) { self = sampleRate > 48_000 ? .hiRes : .lossless }
        else if channels > 2 { self = .surround }
        else { self = .lossy }
    }

    static func < (a: LocalQuality, b: LocalQuality) -> Bool { a.rawValue < b.rawValue }

    /// The Apple Music badge, if any.
    var badge: String? {
        switch self {
        case .atmos: "Dolby Atmos"
        case .hiRes: "Hi-Res Lossless"
        case .lossless: "Lossless"
        case .lossy, .surround: nil
        }
    }

    var symbol: String {
        switch self {
        case .atmos: "dot.radiowaves.left.and.right"
        case .hiRes, .lossless: "waveform"
        case .surround: "hifispeaker.2"
        case .lossy: "music.note"
        }
    }
}

/// One copy of an album in one folder and format (a FLAC copy and an Atmos copy of the same
/// album are two versions of one release).
struct LocalVersion: Identifiable, Hashable {
    var id: String
    var tracks: [LocalTrack]
    var quality: LocalQuality
    var folder: String
    /// What this copy is, from the folder's name ("First Pressing CD", "2024 Vinyl"), if it says.
    var edition: String?

    /// "Hi-Res Lossless · 24-bit/96 kHz", "Dolby Atmos", "MP3", "Mixed (FLAC and MP3)".
    var label: String {
        guard let first = tracks.first else { return "" }
        let codecs = Array(Set(tracks.map(\.codec))).sorted()
        if codecs.count > 1 { return "Mixed (" + ListFormatter.localizedString(byJoining: codecs) + ")" }
        let rate = Self.rateText(first.sampleRate)
        switch quality {
        case .atmos: return "Dolby Atmos"
        case .hiRes, .lossless:
            return "\(quality.badge ?? "Lossless") · \(first.bitDepth.map { "\($0)-bit/" } ?? "")\(rate) (\(first.codec))"
        case .surround: return "\(first.channels == 6 ? "5.1" : first.channels == 8 ? "7.1" : "\(first.channels)-channel") Surround (\(first.codec))"
        case .lossy: return first.codec
        }
    }

    static func rateText(_ rate: Double) -> String {
        let khz = rate / 1000
        return khz.rounded() == khz ? "\(Int(khz)) kHz" : String(format: "%.1f kHz", khz)
    }
}

/// An album found in local files: one or more versions of the same release.
struct LocalRelease: Identifiable, Hashable {
    var id: String
    var title: String
    var artist: String
    var year: Int?
    var versions: [LocalVersion]
    var artwork: String?

    /// The version played unless the listener picks another: the best sounding.
    var best: LocalVersion { versions.max { $0.quality != $1.quality ? $0.quality < $1.quality : $0.tracks.count < $1.tracks.count }! }
    var trackCount: Int { versions.map(\.tracks.count).max() ?? 0 }
}

/// What a local release was matched to, kept in the index.
struct LocalLink: Codable, Hashable {
    enum Status: String, Codable { case matched, unmatched }
    var status: Status
    var method: String
    var youTubeAlbumId: String?
    var youTubeArtistId: String?
    var musicBrainzRelease: String?
    var title: String?
    var artist: String?
    var thumbnail: String?
    /// Local track id → the streamed song's video id.
    var trackMap: [String: String] = [:]
    var checked: Date
}

/// Folders of music on this Mac, indexed in SQLite (`local-library.sqlite`), watched for
/// changes and grouped into albums with versions.
@MainActor
@Observable
final class LocalLibrary {
    static let shared = LocalLibrary()

    nonisolated static let playable: Set<String> = ["mp3", "m4a", "m4b", "aac", "alac", "flac", "wav", "wave", "aif", "aiff", "aifc", "caf", "ogg", "oga", "opus", "ec3", "eac3", "mp4"]
    /// Recognised as music but not playable here, with the reason shown in Settings.
    nonisolated static let unsupportedKinds: [String: String] = [
        "wma": "Windows Media Audio isn't supported by macOS.",
        "ape": "Monkey's Audio isn't supported by macOS.",
        "wv": "WavPack isn't supported by macOS.",
        "dsf": "DSD isn't supported by macOS.",
        "dff": "DSD isn't supported by macOS.",
        "mka": "Matroska audio (often TrueHD) isn't supported by macOS.",
        "mkv": "Matroska (often TrueHD) isn't supported by macOS.",
        "thd": "Dolby TrueHD isn't supported by macOS.",
        "mlp": "Dolby TrueHD isn't supported by macOS.",
    ]

    private(set) var folders: [URL] = []
    private(set) var tracks: [String: LocalTrack] = [:]
    private(set) var releases: [LocalRelease] = []
    private(set) var links: [String: LocalLink] = [:]
    private(set) var isScanning = false
    private(set) var lastScan: Date?
    /// Release id by YouTube Music album id, for the album page's version menu.
    private(set) var releaseByAlbum: [String: String] = [:]

    @ObservationIgnored private let index: LocalIndex?
    @ObservationIgnored private var watcher: FolderWatcher?
    @ObservationIgnored private var rescan: Task<Void, Never>?
    /// Scans run one after another, each starting from what the last one left.
    @ObservationIgnored private var lastScanTask: Task<Void, Never>?
    @ObservationIgnored private let defaults: UserDefaults

    var playableTracks: [LocalTrack] { tracks.values.filter { $0.unsupported == nil } }
    var unsupportedTracks: [LocalTrack] { tracks.values.filter { $0.unsupported != nil }.sorted { $0.path < $1.path } }
    var isEmpty: Bool { playableTracks.isEmpty }

    init(file: URL = AppPaths.root.appendingPathComponent("local-library.sqlite"), defaults: UserDefaults = AppPaths.settings) {
        self.defaults = defaults
        index = LocalIndex(file: file)
        for track in index?.allTracks() ?? [] { tracks[track.id] = track }
        links = index?.allLinks() ?? [:]
        folders = Self.resolveBookmarks(defaults.array(forKey: "localFolders") as? [Data] ?? [])
        regroup()
    }

    // MARK: Folders

    func addFolder(_ url: URL) {
        guard !folders.contains(where: { $0.standardizedFileURL == url.standardizedFileURL }) else { return }
        folders.append(url)
        saveFolders()
        scan()
    }

    func removeFolder(_ url: URL) {
        folders.removeAll { $0.standardizedFileURL == url.standardizedFileURL }
        saveFolders()
        let prefix = Self.canonical(url) + "/"
        let gone = tracks.values.filter { $0.path.hasPrefix(prefix) }.map(\.id)
        for id in gone { tracks[id] = nil }
        index?.delete(gone)
        regroup()
        watch()
    }

    private func saveFolders() {
        let marks = folders.compactMap { try? $0.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil) }
        defaults.set(marks, forKey: "localFolders")
    }

    private static func resolveBookmarks(_ marks: [Data]) -> [URL] {
        marks.compactMap { mark in
            var stale = false
            guard let url = try? URL(resolvingBookmarkData: mark, options: [.withSecurityScope], relativeTo: nil, bookmarkDataIsStale: &stale) else { return nil }
            _ = url.startAccessingSecurityScopedResource()
            return url
        }
    }

    /// Starts watching and catches up on changes made while the app was closed.
    func start() {
        guard !folders.isEmpty else { return }
        watch()
        scan()
    }

    private func watch() {
        watcher = folders.isEmpty ? nil : FolderWatcher(paths: folders.map(\.path)) { [weak self] in
            Task { @MainActor in self?.scheduleRescan() }
        }
    }

    private func scheduleRescan() {
        rescan?.cancel()
        rescan = Task {
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            scan()
        }
    }

    // MARK: Scanning

    /// Indexes new and changed files (by size and modification date) and forgets removed ones.
    @discardableResult
    func scan() -> Task<Void, Never> {
        let previous = lastScanTask
        isScanning = true
        let task = Task {
            await previous?.value
            let known = tracks
            let roots = folders
            isScanning = true
            // An index written by an older reader is read again in full, so improvements to
            // titles and covers reach files already indexed.
            let reread = defaults.integer(forKey: "localIndexVersion") < Self.indexVersion
            let result = await Task.detached(priority: .utility) { Self.scanFiles(roots: roots, known: known, reread: reread) }.value
            if reread, !roots.isEmpty { defaults.set(Self.indexVersion, forKey: "localIndexVersion") }
            for track in result.changed { tracks[track.id] = track }
            for id in result.removed { tracks[id] = nil }
            index?.save(result.changed)
            index?.delete(result.removed)
            lastScan = Date()
            isScanning = false
            regroup()
            if !result.changed.isEmpty || !result.removed.isEmpty { MixLog.write("local music: \(result.changed.count) files indexed, \(result.removed.count) removed") }
        }
        lastScanTask = task
        return task
    }

    /// One spelling per file, so a path through a link (/tmp → /private/tmp) is the same file.
    nonisolated static func canonical(_ url: URL) -> String { url.resolvingSymlinksInPath().standardizedFileURL.path }

    /// Raised when reading files changes, so existing indexes are read again once.
    nonisolated static let indexVersion = 2

    nonisolated static func scanFiles(roots: [URL], known: [String: LocalTrack], reread: Bool = false) -> (changed: [LocalTrack], removed: [String]) {
        var changed: [LocalTrack] = []
        var seen = Set<String>()
        let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey]
        for root in roots {
            guard let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { continue }
            for case let url as URL in walker {
                let ext = url.pathExtension.lowercased()
                guard playable.contains(ext) || unsupportedKinds[ext] != nil,
                      let values = try? url.resourceValues(forKeys: Set(keys)), values.isRegularFile == true else { continue }
                let path = canonical(url)
                let id = LocalTrack.id(for: path)
                seen.insert(id)
                let size = Int64(values.fileSize ?? 0)
                let modified = values.contentModificationDate?.timeIntervalSince1970 ?? 0
                if !reread, let old = known[id], old.size == size, old.modified == modified { continue }
                changed.append(read(url, id: id, size: size, modified: modified))
            }
        }
        let removed = known.keys.filter { !seen.contains($0) }
        return (changed, removed)
    }

    /// Reads one file's tags and format. Unreadable or garbage tags fall back to the file name.
    nonisolated static func read(_ url: URL, id: String, size: Int64, modified: Double) -> LocalTrack {
        let ext = url.pathExtension.lowercased()
        let name = url.deletingPathExtension().lastPathComponent
        var track = LocalTrack(id: id, path: canonical(url), size: size, modified: modified, title: name, artist: "Unknown Artist",
                               codec: ext.uppercased(), sampleRate: 0, channels: 0, duration: 0, atmos: false)
        if let reason = unsupportedKinds[ext] {
            track.unsupported = reason
            return track
        }
        guard let probe = AudioProbe.read(url) else {
            track.unsupported = "This file couldn't be opened (damaged, or an unsupported format)."
            return track
        }
        let tags = TagReader.read(url)
        track.title = clean(tags.title).map { tidyTitle($0, track: tags.track, fromFileName: false) } ?? tidyTitle(name, track: tags.track, fromFileName: true)
        track.artist = clean(tags.artist) ?? clean(tags.albumArtist) ?? "Unknown Artist"
        track.albumArtist = clean(tags.albumArtist)
        track.album = clean(tags.album)
        track.track = tags.track
        track.trackCount = tags.trackCount
        track.disc = tags.disc
        track.year = tags.year
        track.genre = clean(tags.genre)
        track.isrc = tags.isrc
        track.barcode = tags.barcode
        track.musicBrainzRecording = tags.musicBrainzRecording
        track.musicBrainzRelease = tags.musicBrainzRelease
        track.musicBrainzReleaseGroup = tags.musicBrainzReleaseGroup
        track.codec = probe.codec
        track.sampleRate = probe.sampleRate
        track.bitDepth = probe.bitDepth ?? tags.bitDepth
        track.channels = probe.channels
        track.duration = probe.duration
        track.atmos = probe.codec == "E-AC-3" && tags.atmos
        if track.track == nil, let leading = name.prefix(3).split(separator: " ").first.flatMap({ Int($0.prefix { $0.isNumber }) }), leading > 0, leading < 100 {
            track.track = leading
        }
        track.artwork = artwork(tags.artwork, folder: url.deletingLastPathComponent())
        return track
    }

    /// A title without a track number in front ("01 - アイドル", "01. Intro", and for file names
    /// "01 OKAN GOMEN"), so lyrics and matching search for the song's own name. The number goes
    /// only when it is the track's number (or the file has none) and something is left.
    nonisolated static func tidyTitle(_ title: String, track: Int?, fromFileName: Bool) -> String {
        var patterns = [#"^\s*(\d{1,3})(?:\s*[-–—_:)]|\.)\s+(.+)$"#]
        if fromFileName { patterns += [#"^\s*\d-(\d{1,3})\s+(.+)$"#, #"^\s*(\d{1,3})\s+(.+)$"#] }
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern),
                  let match = regex.firstMatch(in: title, range: NSRange(title.startIndex..., in: title)),
                  let numberRange = Range(match.range(at: 1), in: title), let restRange = Range(match.range(at: 2), in: title),
                  let number = Int(title[numberRange]) else { continue }
            let rest = title[restRange].trimmingCharacters(in: .whitespaces)
            guard !rest.isEmpty, track == nil || track == number || fromFileName else { continue }
            // A plain "7 Rings" in a title tag is the song's name, not a track number.
            if !fromFileName, pattern == patterns[0] || title[numberRange].hasPrefix("0") || track == number { return rest }
            if fromFileName { return rest }
        }
        return title
    }
    /// Tags that are only control characters or "unknown" count as none.
    nonisolated static func clean(_ text: String?) -> String? {
        guard let text else { return nil }
        let trimmed = text.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }.map(String.init).joined().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !["unknown", "unknown artist", "unknown album", "track"].contains(trimmed.lowercased()) else { return nil }
        guard trimmed.unicodeScalars.contains(where: { CharacterSet.alphanumerics.contains($0) }) else { return nil }
        return trimmed
    }

    /// Saves embedded art once per picture (by hash) to the artwork folder, or uses the
    /// folder's cover file. The music file itself is never touched.
    nonisolated static func artwork(_ data: Data?, folder: URL) -> String? {
        if let data, data.count > 100 {
            let name = SHA256.hash(data: data).prefix(12).map { String(format: "%02x", $0) }.joined()
            let file = AppPaths.root.appendingPathComponent("LocalArtwork", isDirectory: true).appendingPathComponent(name)
            if !FileManager.default.fileExists(atPath: file.path) {
                try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? data.write(to: file, options: .atomic)
            }
            return file.absoluteString
        }
        return coverFile(in: folder)?.absoluteString
    }

    /// A cover picture beside the music: "cover", "folder", "front" and similar names in any
    /// case, then the only picture in the folder, then a front scan in "Scans" or "Artwork",
    /// then the same in the parent folder (for "CD1"/"Disc 2" folders).
    nonisolated static func coverFile(in folder: URL, lookUp: Bool = true) -> URL? {
        let images: Set<String> = ["jpg", "jpeg", "png", "webp", "heic", "tif", "tiff", "bmp"]
        let names = ["cover", "folder", "front", "albumart", "albumartsmall", "album", "artwork", "frontcover", "cover front", "front cover"]
        func pictures(_ url: URL) -> [URL] {
            ((try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? [])
                .filter { images.contains($0.pathExtension.lowercased()) }
                .sorted { $0.lastPathComponent < $1.lastPathComponent }
        }
        func named(_ list: [URL]) -> URL? {
            for name in names {
                if let hit = list.first(where: { $0.deletingPathExtension().lastPathComponent.lowercased() == name }) { return hit }
            }
            return list.first { let base = $0.deletingPathExtension().lastPathComponent.lowercased(); return base.contains("front") || base.contains("cover") }
        }
        let here = pictures(folder)
        if let hit = named(here) { return hit }
        if here.count == 1 { return here[0] }
        let subfolders = ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? [])
            .filter { ["scans", "scan", "artwork", "art", "covers", "images"].contains($0.lastPathComponent.lowercased()) }
        for sub in subfolders { if let hit = named(pictures(sub)) { return hit } }
        if lookUp, folder.lastPathComponent.range(of: #"(?i)^(cd|disc|disk)\s*\d+"#, options: .regularExpression) != nil {
            return coverFile(in: folder.deletingLastPathComponent(), lookUp: false)
        }
        return nil
    }

    // MARK: Grouping

    /// Album title without format words: "Album (Dolby Atmos)", "Album [24bit-96kHz FLAC]".
    nonisolated static func baseAlbum(_ title: String) -> String {
        let format = #"(?i)\s*[\(\[\{][^\)\]\}]*(atmos|hi-?res|\d{2}\s?-?bit|\d+(\.\d)?\s?khz|flac|alac|mp3|aac|lossless|spatial|5\.1|7\.1|surround|web|cd|vinyl)[^\)\]\}]*[\)\]\}]"#
        return title.replacingOccurrences(of: format, with: "", options: .regularExpression).trimmingCharacters(in: .whitespaces)
    }

    /// The main artist of a track: the album artist, else the artist before any features
    /// ("Kanye West, Ant Clemons" and "Ye feat. CeeLo Green" give "Kanye West" and "Ye").
    nonisolated static func primaryArtist(_ track: LocalTrack) -> String {
        if let albumArtist = track.albumArtist { return albumArtist }
        var artist = track.artist
        for separator in [", ", " feat. ", " feat ", " ft. ", " featuring ", " Feat. ", " Ft. ", " x ", "; ", " / "] {
            if let range = artist.range(of: separator) { artist = String(artist[..<range.lowerBound]) }
        }
        return artist.trimmingCharacters(in: .whitespaces)
    }

    /// What a folder says its copy is: the bracketed notes in its name, without the year, the
    /// barcode, catalogue numbers and format words ("BULLY (2026) [First Pressing CD][9120005656093]"
    /// gives "First Pressing CD"; "結束バンド (2022) [Vinyl][FLAC 96kHz-24bit]" gives "Vinyl").
    nonisolated static func edition(fromFolder folder: String) -> String? {
        let name = (folder as NSString).lastPathComponent
        guard let regex = try? NSRegularExpression(pattern: #"[\(\[\{]([^\(\)\[\]\{\}]+)[\)\]\}]"#) else { return nil }
        let formatWord = #"(?i)^(flac|alac|mp3|aac|m4a|ogg|opus|wav|aiff|dsd|web|lossless|hi-?res|cbr|vbr|v0|v2|\d+\s?kbps|\d+(\.\d+)?\s?-?khz|\d+\s?-?bits?|\d+(\.\d+)?khz-\d+bit|\d+bit-\d+(\.\d+)?khz|khz|hz|kbps|bits?|\d{2,3})$"#
        var notes: [String] = []
        for match in regex.matches(in: name, range: NSRange(name.startIndex..., in: name)) {
            guard let range = Range(match.range(at: 1), in: name) else { continue }
            let note = name[range].trimmingCharacters(in: .whitespaces)
            if note.range(of: #"^\d{4}$"#, options: .regularExpression) != nil { continue }                 // year
            if note.range(of: #"^[\d\s-]{8,}$"#, options: .regularExpression) != nil { continue }            // barcode
            let tokens = note.components(separatedBy: CharacterSet(charactersIn: ",")).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            if !tokens.isEmpty, tokens.allSatisfy({ $0.range(of: #"^[A-Z]{2,}[\s-]?\d[\d∕/\-]*$"#, options: .regularExpression) != nil }) { continue } // catalogue numbers
            let words = note.split(whereSeparator: { $0 == " " || $0 == "," }).map(String.init)
            let kept = words.filter { $0.range(of: formatWord, options: .regularExpression) == nil }
            guard kept.contains(where: { $0.contains(where: \.isLetter) }) else { continue }
            let words2 = words.filter { $0 != "-" }
            let text = kept.filter { $0 != "-" }.count == words2.count ? note : kept.filter { $0 != "-" }.joined(separator: " ")
            notes.append(text.trimmingCharacters(in: CharacterSet(charactersIn: " -,")))
        }
        return notes.isEmpty ? nil : notes.joined(separator: " · ")
    }

    nonisolated static func releaseKey(_ track: LocalTrack) -> String {
        if let group = track.musicBrainzReleaseGroup { return "mbrg:" + group }
        return tagKey(artist: primaryArtist(track), album: track.album)
    }

    nonisolated static func tagKey(artist: String, album: String?) -> String {
        "tag:" + YTMusic.normalized(artist) + "|" + YTMusic.normalized(baseAlbum(album ?? "Unknown Album"))
    }

    /// The most common value, ties going to the first seen.
    nonisolated static func mostCommon<T: Hashable>(_ values: [T]) -> T? {
        var counts: [T: Int] = [:]
        for value in values { counts[value, default: 0] += 1 }
        return values.max { counts[$0]! < counts[$1]! }
    }

    /// Builds albums and versions from the tracks. A folder's files with the same album tag
    /// are one copy (a version), whatever their artist tags or formats say, so a folder of
    /// mixed FLAC and MP3 files with featured artists in each tag stays one album. Copies are
    /// versions of one release when they share a MusicBrainz release group, or the main
    /// artist and album title.
    nonisolated static func group(_ tracks: [LocalTrack]) -> [LocalRelease] {
        let playable = tracks.filter { $0.unsupported == nil }
        // 1. Copies: one folder and album title.
        var copies: [String: [LocalTrack]] = [:]
        for track in playable { copies[track.folder + "|" + YTMusic.normalized(baseAlbum(track.album ?? ""))] = (copies[track.folder + "|" + YTMusic.normalized(baseAlbum(track.album ?? ""))] ?? []) + [track] }
        // 2. Each copy's release key, by majority, and tag keys that point to a release group.
        var keyOf: [String: String] = [:]
        var groupByTag: [String: String] = [:]
        for (copy, members) in copies {
            let artist = mostCommon(members.map(primaryArtist)) ?? "Unknown Artist"
            let tag = tagKey(artist: artist, album: mostCommon(members.compactMap(\.album)))
            if let group = mostCommon(members.compactMap(\.musicBrainzReleaseGroup)) {
                keyOf[copy] = "mbrg:" + group
                groupByTag[tag] = groupByTag[tag] ?? "mbrg:" + group
            } else {
                keyOf[copy] = tag
            }
        }
        // A copy without MusicBrainz ids joins a tagged copy of the same album.
        for (copy, key) in keyOf where key.hasPrefix("tag:") {
            if let group = groupByTag[key] { keyOf[copy] = group }
        }
        var byRelease: [String: [String]] = [:]
        for (copy, key) in keyOf { byRelease[key, default: []].append(copy) }
        var releases: [LocalRelease] = []
        for (key, copyKeys) in byRelease {
            let versions = copyKeys.map { copyKey -> LocalVersion in
                let sorted = copies[copyKey]!.sorted { ($0.disc ?? 1, $0.track ?? 999, $0.title) < ($1.disc ?? 1, $1.track ?? 999, $1.title) }
                let quality = sorted.map(\.quality).min() ?? .lossy
                return LocalVersion(id: "v:" + SHA256.hash(data: Data(copyKey.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined(),
                                    tracks: sorted, quality: quality, folder: sorted[0].folder, edition: edition(fromFolder: sorted[0].folder))
            }.sorted { $0.quality != $1.quality ? $0.quality > $1.quality : $0.tracks.count > $1.tracks.count }
            let members = versions.flatMap(\.tracks)
            let first = versions.first?.tracks.first ?? members[0]
            releases.append(LocalRelease(
                id: "LOCAL:" + SHA256.hash(data: Data(key.utf8)).prefix(10).map { String(format: "%02x", $0) }.joined(),
                title: baseAlbum(mostCommon(versions[0].tracks.compactMap(\.album)) ?? first.album ?? "Unknown Album"),
                artist: mostCommon(members.map(primaryArtist)) ?? first.artist,
                year: members.compactMap(\.year).min(),
                versions: versions,
                artwork: versions.lazy.compactMap { $0.tracks.lazy.compactMap(\.artwork).first }.first
            ))
        }
        return releases.sorted { ($0.artist.lowercased(), $0.year ?? 0, $0.title.lowercased()) < ($1.artist.lowercased(), $1.year ?? 0, $1.title.lowercased()) }
    }

    private func regroup() {
        releases = Self.group(Array(tracks.values))
        var byAlbum: [String: String] = [:]
        for release in releases {
            if let album = links[release.id]?.youTubeAlbumId { byAlbum[album] = release.id }
        }
        releaseByAlbum = byAlbum
    }

    func release(_ id: String) -> LocalRelease? { releases.first { $0.id == id } }
    func release(forAlbum albumId: String) -> LocalRelease? { releaseByAlbum[albumId].flatMap { id in releases.first { $0.id == id } } }
    func track(_ id: String) -> LocalTrack? { tracks[id] }
    func fileURL(_ id: String) -> URL? { tracks[id].flatMap { $0.unsupported == nil ? $0.url : nil } }

    func setLink(_ link: LocalLink, for releaseId: String) {
        links[releaseId] = link
        index?.saveLink(link, key: releaseId)
        regroup()
    }

    /// Releases not on the streaming side, for an artist's page (unreleased or rare albums).
    func unmatchedReleases(byArtist name: String) -> [LocalRelease] {
        let key = YTMusic.normalized(name)
        return releases.filter { release in
            links[release.id]?.status != .matched
                && (YTMusic.normalized(release.artist) == key || release.versions.contains { $0.tracks.contains { YTMusic.normalized($0.artist) == key } })
        }
    }

    // MARK: Songs

    /// A local track as a song the player, queue and library understand.
    func song(_ track: LocalTrack, in release: LocalRelease? = nil) -> Song {
        let release = release ?? releases.first { $0.versions.contains { $0.tracks.contains { $0.id == track.id } } }
        let link = release.flatMap { links[$0.id] }
        let artistId = link?.status == .matched && YTMusic.normalized(track.artist) == YTMusic.normalized(link?.artist ?? "") ? link?.youTubeArtistId : nil
        return Song(
            id: track.id, title: track.title,
            artists: [ArtistRef(name: track.artist, id: artistId)],
            album: AlbumRef(name: release?.title ?? track.album ?? "", id: link?.status == .matched ? link?.youTubeAlbumId : release?.id),
            duration: Int(track.duration.rounded()),
            thumbnail: track.artwork ?? release?.artwork ?? link?.thumbnail
        )
    }

    func songs(_ version: LocalVersion, in release: LocalRelease) -> [Song] { version.tracks.map { song($0, in: release) } }

    /// Local songs whose title, artist or album contains the text, for search.
    func search(_ text: String, limit: Int = 20) -> [Song] {
        let query = text.trimmingCharacters(in: .whitespaces)
        guard query.count >= 2 else { return [] }
        let hits = playableTracks.filter { track in
            track.title.localizedStandardContains(query) || track.artist.localizedStandardContains(query) || (track.album ?? "").localizedStandardContains(query)
        }
        return hits.sorted { ($0.artist, $0.album ?? "", $0.track ?? 0) < ($1.artist, $1.album ?? "", $1.track ?? 0) }.prefix(limit).map { song($0) }
    }

    // MARK: Version choice

    /// The version an album page plays: "streamed", a version id, or nil for the default
    /// (the best local version).
    func chosenVersion(for albumKey: String) -> String? { (defaults.dictionary(forKey: "localVersionChoice") as? [String: String])?[albumKey] }

    func choose(_ version: String?, for albumKey: String) {
        var all = (defaults.dictionary(forKey: "localVersionChoice") as? [String: String]) ?? [:]
        all[albumKey] = version
        defaults.set(all, forKey: "localVersionChoice")
    }
}

extension Song {
    /// A file in Local Music rather than a YouTube Music song.
    var isLocal: Bool { id.hasPrefix("local:") }
}

// MARK: - SQLite index

/// The Local Music index: one row per file and per matched release. The music files
/// themselves are never written.
final class LocalIndex {
    private var db: OpaquePointer?
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    init?(file: URL) {
        guard sqlite3_open(file.path, &db) == SQLITE_OK else { return nil }
        exec("PRAGMA journal_mode=WAL")
        exec("CREATE TABLE IF NOT EXISTS tracks (id TEXT PRIMARY KEY, path TEXT NOT NULL, size INTEGER, modified REAL, data BLOB NOT NULL)")
        exec("CREATE TABLE IF NOT EXISTS links (key TEXT PRIMARY KEY, data BLOB NOT NULL)")
        exec("CREATE INDEX IF NOT EXISTS tracks_path ON tracks(path)")
    }

    deinit { sqlite3_close(db) }

    private func exec(_ sql: String) { sqlite3_exec(db, sql, nil, nil, nil) }

    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    func save(_ tracks: [LocalTrack]) {
        guard !tracks.isEmpty else { return }
        exec("BEGIN")
        var statement: OpaquePointer?
        sqlite3_prepare_v2(db, "INSERT OR REPLACE INTO tracks (id, path, size, modified, data) VALUES (?, ?, ?, ?, ?)", -1, &statement, nil)
        for track in tracks {
            guard let data = try? encoder.encode(track) else { continue }
            sqlite3_bind_text(statement, 1, track.id, -1, Self.transient)
            sqlite3_bind_text(statement, 2, track.path, -1, Self.transient)
            sqlite3_bind_int64(statement, 3, track.size)
            sqlite3_bind_double(statement, 4, track.modified)
            _ = data.withUnsafeBytes { sqlite3_bind_blob(statement, 5, $0.baseAddress, Int32(data.count), Self.transient) }
            sqlite3_step(statement)
            sqlite3_reset(statement)
        }
        sqlite3_finalize(statement)
        exec("COMMIT")
    }

    func delete(_ ids: [String]) {
        guard !ids.isEmpty else { return }
        exec("BEGIN")
        var statement: OpaquePointer?
        sqlite3_prepare_v2(db, "DELETE FROM tracks WHERE id = ?", -1, &statement, nil)
        for id in ids {
            sqlite3_bind_text(statement, 1, id, -1, Self.transient)
            sqlite3_step(statement)
            sqlite3_reset(statement)
        }
        sqlite3_finalize(statement)
        exec("COMMIT")
    }

    func allTracks() -> [LocalTrack] {
        rows("SELECT data FROM tracks").compactMap { try? decoder.decode(LocalTrack.self, from: $0.1) }
    }

    func saveLink(_ link: LocalLink, key: String) {
        guard let data = try? encoder.encode(link) else { return }
        var statement: OpaquePointer?
        sqlite3_prepare_v2(db, "INSERT OR REPLACE INTO links (key, data) VALUES (?, ?)", -1, &statement, nil)
        sqlite3_bind_text(statement, 1, key, -1, Self.transient)
        _ = data.withUnsafeBytes { sqlite3_bind_blob(statement, 2, $0.baseAddress, Int32(data.count), Self.transient) }
        sqlite3_step(statement)
        sqlite3_finalize(statement)
    }

    func allLinks() -> [String: LocalLink] {
        var links: [String: LocalLink] = [:]
        for (key, data) in rows("SELECT key, data FROM links", keyed: true) {
            if let link = try? decoder.decode(LocalLink.self, from: data) { links[key] = link }
        }
        return links
    }

    private func rows(_ sql: String, keyed: Bool = false) -> [(String, Data)] {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(statement) }
        var result: [(String, Data)] = []
        let column: Int32 = keyed ? 1 : 0
        while sqlite3_step(statement) == SQLITE_ROW {
            let key = keyed ? String(cString: sqlite3_column_text(statement, 0)) : ""
            let count = Int(sqlite3_column_bytes(statement, column))
            guard let bytes = sqlite3_column_blob(statement, column) else { continue }
            result.append((key, Data(bytes: bytes, count: count)))
        }
        return result
    }
}

// MARK: - FSEvents

/// Calls back (on any thread) when anything changes under the watched folders.
final class FolderWatcher {
    private var stream: FSEventStreamRef?
    private let onChange: () -> Void

    init?(paths: [String], onChange: @escaping () -> Void) {
        self.onChange = onChange
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, _, _, _, _ in
            guard let info else { return }
            Unmanaged<FolderWatcher>.fromOpaque(info).takeUnretainedValue().onChange()
        }
        guard let stream = FSEventStreamCreate(nil, callback, &context, paths as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 1.5,
                                               FSEventStreamCreateFlags(kFSEventStreamCreateFlagNoDefer | kFSEventStreamCreateFlagFileEvents)) else { return nil }
        self.stream = stream
        FSEventStreamSetDispatchQueue(stream, DispatchQueue.global(qos: .utility))
        FSEventStreamStart(stream)
    }

    deinit {
        if let stream {
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
        }
    }
}
