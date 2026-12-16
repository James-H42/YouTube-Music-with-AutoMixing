import Foundation

/// How the app names itself to the services it asks, such as MusicBrainz and LRCLIB.
enum AppIdentity {
    /// The version shown in What's New (the packaged app's Info.plist says the same).
    static let version = "3.0"
    static let userAgent = "Metrolist+/3.0 (unofficial macOS app, not affiliated with Metrolist)"
    /// For MusicBrainz only, which asks every client for a contact address.
    static let musicBrainzUserAgent = "Metrolist+/3.0 (https://github.com/James-H42/YouTube-Music-with-AutoMixing; unofficial macOS app, not affiliated with Metrolist)"
}

/// On-disk locations, all under ~/Library/Application Support/Metrolist.
enum AppPaths {
    static let root: URL = {
        // Tests and snapshots can redirect all storage with METROLIST_HOME.
        if let override = ProcessInfo.processInfo.environment["METROLIST_HOME"], !override.isEmpty {
            return directory(URL(fileURLWithPath: override, isDirectory: true))
        }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let folder = base.appendingPathComponent("Metrolist", isDirectory: true)
        // Early builds kept their data in "Metrolist AutoMix". Carry it over, once, but never
        // into a folder that is already there: that would mix it with another app's data.
        let earlier = base.appendingPathComponent("Metrolist AutoMix", isDirectory: true)
        let files = FileManager.default
        if files.fileExists(atPath: earlier.path), !files.fileExists(atPath: folder.path) {
            do { try files.moveItem(at: earlier, to: folder) } catch { return directory(earlier) }
        }
        return directory(folder)
    }()

    /// Audio files, both automatically cached and explicitly downloaded.
    static let media = directory(root.appendingPathComponent("Media", isDirectory: true))
    /// The pictures of downloaded music videos (their sound is in `media`).
    static let videos = directory(root.appendingPathComponent("Videos", isDirectory: true))
    static let videoIndex = root.appendingPathComponent("videos.json")
    static let artwork = directory(root.appendingPathComponent("Artwork", isDirectory: true))
    /// Copies of the data that a restore replaced.
    static let backups = directory(root.appendingPathComponent("Backups", isDirectory: true))
    static let lyrics = directory(root.appendingPathComponent("Lyrics", isDirectory: true))
    /// Cached tempo, beat, key and energy analysis used by AutoMix.
    static let analysis = directory(root.appendingPathComponent("Analysis", isDirectory: true))

    static let library = root.appendingPathComponent("library.json")
    static let mediaIndex = root.appendingPathComponent("media.json")
    static let playerState = root.appendingPathComponent("player.json")
    /// Transitions edited by hand, by pair of songs.
    static let mixes = root.appendingPathComponent("mixes.json")
    /// Artists the listener hid, and the cached community list of AI-generated artists.
    static let blocked = root.appendingPathComponent("blocked.json")
    static let aiBlocklist = root.appendingPathComponent("ai-blocklist.txt")
    /// Plays waiting to be sent to Last.fm and ListenBrainz (track data only).
    static let scrobbles = root.appendingPathComponent("scrobbles.json")
    /// The equaliser's active profile and saved profiles.
    static let eq = root.appendingPathComponent("eq.json")
    /// Which music videos have an audio release, as found for playlists (video id → song).
    static let audioVersions = root.appendingPathComponent("audio-versions.json")
    /// Apple Music artist pictures and animated covers found so far (addresses only).
    static let appleArtwork = root.appendingPathComponent("apple-artwork.json")

    /// Where the app's settings (`AppSettings`) are kept. A run with METROLIST_HOME (every test)
    /// keeps them in a separate domain: tests switch Autoplay, AutoMix and the rest off and on,
    /// and when they ran from the packaged app they changed the listener's own settings
    /// (Autoplay was found switched off on 2026-11-21).
    nonisolated(unsafe) static let settings: UserDefaults = {
        if let override = ProcessInfo.processInfo.environment["METROLIST_HOME"], !override.isEmpty,
           let separate = UserDefaults(suiteName: "app.metrolist.mac.automix.tests") {
            return separate
        }
        return .standard
    }()

    private static func directory(_ url: URL) -> URL {
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}
