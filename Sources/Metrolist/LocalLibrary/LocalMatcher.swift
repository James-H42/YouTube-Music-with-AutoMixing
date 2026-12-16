import Foundation

/// Works out what a local album is, as Picard, Plex and MusicBee do, and never forces a match:
/// 1. MusicBrainz release ids in the tags;
/// 2. (AcoustID fingerprints: not yet, see the project guide);
/// 3. a MusicBrainz search on album artist, album and track count, accepted only when every
///    track's length is within 3 seconds;
/// 4. otherwise the file's own tags.
/// A known release is then linked to its YouTube Music album (track count, titles and
/// lengths checked), so the streamed album page offers the local copy.
enum LocalMatcher {
    static let tolerance = 3.0

    struct Release: Equatable {
        var id: String
        var title: String
        var artist: String
        var lengths: [Double]
        var barcode: String?
    }

    /// Raised when matching improves, so albums without a YouTube Music album are tried again once.
    static let version = 2

    @MainActor
    static func matchPending(_ library: LocalLibrary? = nil, force: Bool = false) async {
        let library = library ?? .shared
        let retry = AppPaths.settings.integer(forKey: "localMatcherVersion") < version
        for release in library.releases {
            if !force, let link = library.links[release.id] {
                if link.status == .matched, link.youTubeAlbumId != nil { continue }
                if !retry, link.status == .matched || Date().timeIntervalSince(link.checked) < 14 * 86_400 { continue }
            }
            let link = await match(release)
            library.setLink(link, for: release.id)
            MixLog.write("local music: \(release.artist) – \(release.title): \(link.status.rawValue) by \(link.method)")
        }
        if retry { AppPaths.settings.set(version, forKey: "localMatcherVersion") }
    }

    static func match(_ release: LocalRelease) async -> LocalLink {
        let version = release.best
        let lengths = version.tracks.map(\.duration)
        var known: Release?
        var method = "file tags"
        if let id = version.tracks.compactMap(\.musicBrainzRelease).first, let found = try? await musicBrainzRelease(id) {
            known = found
            method = "MusicBrainz ids in the tags"
        } else if let found = await musicBrainzSearch(artist: release.artist, album: release.title, lengths: lengths) {
            known = found
            method = "MusicBrainz search"
        }
        let title = known?.title ?? release.title
        let artist = known?.artist ?? release.artist
        if let album = await youTubeAlbum(artist: artist, title: title, tracks: version.tracks, identified: known != nil) {
            return LocalLink(status: .matched, method: known == nil ? "YouTube Music album (titles and lengths)" : method + ", YouTube Music album",
                             youTubeAlbumId: album.id, youTubeArtistId: album.artistId, musicBrainzRelease: known?.id,
                             title: album.title, artist: album.artist, thumbnail: album.thumbnail, trackMap: album.map, checked: Date())
        }
        return LocalLink(status: known == nil ? .unmatched : .matched, method: method, musicBrainzRelease: known?.id,
                         title: known?.title, artist: known?.artist, checked: Date())
    }

    // MARK: MusicBrainz

    static func musicBrainzRelease(_ id: String) async throws -> Release? {
        let json = try await MusicBrainzEvents.get("release/" + id, ["inc": "recordings+artist-credits"])
        return parseRelease(json)
    }

    static func parseRelease(_ json: [String: Any]) -> Release? {
        guard let id = json["id"] as? String, let title = json["title"] as? String else { return nil }
        let credit = (json["artist-credit"] as? [[String: Any]])?.map { ($0["name"] as? String ?? "") + ($0["joinphrase"] as? String ?? "") }.joined() ?? ""
        let media = json["media"] as? [[String: Any]] ?? []
        let lengths = media.flatMap { ($0["tracks"] as? [[String: Any]]) ?? [] }.map { Double(($0["length"] as? Int) ?? 0) / 1000 }
        return Release(id: id, title: title, artist: credit, lengths: lengths, barcode: json["barcode"] as? String)
    }

    /// Accepted only when the track count matches and every length is within the tolerance.
    static func lengthsAgree(_ local: [Double], _ remote: [Double]) -> Bool {
        guard !local.isEmpty, local.count == remote.count else { return false }
        return zip(local, remote).allSatisfy { $1 > 0 && abs($0 - $1) <= tolerance }
    }

    static func musicBrainzSearch(artist: String, album: String, lengths: [Double]) async -> Release? {
        guard artist != "Unknown Artist", album != "Unknown Album" else { return nil }
        let quote: (String) -> String = { "\"" + $0.replacingOccurrences(of: "\"", with: " ").replacingOccurrences(of: "\\", with: " ") + "\"" }
        let query = "release:\(quote(album)) AND artist:\(quote(artist)) AND tracks:\(lengths.count)"
        guard let json = try? await MusicBrainzEvents.get("release", ["query": query, "limit": "5"]) else { return nil }
        let candidates = (json["releases"] as? [[String: Any]] ?? []).filter { (($0["score"] as? Int) ?? 0) >= 90 }.compactMap { $0["id"] as? String }
        for id in candidates.prefix(4) {
            if let release = try? await musicBrainzRelease(id), lengthsAgree(lengths, release.lengths) { return release }
        }
        return nil
    }

    // MARK: YouTube Music

    struct YouTubeAlbum {
        var id: String
        var title: String
        var artist: String
        var artistId: String?
        var thumbnail: String?
        var map: [String: String]
    }

    /// Local track → streamed song, by title and length (and position as a tie-break).
    /// Every local track must find its song, unless MusicBrainz already identified the
    /// release, when at least half must (a deluxe copy has extra tracks).
    static func trackMap(_ tracks: [LocalTrack], _ songs: [Song], identified: Bool) -> [String: String]? {
        var map: [String: String] = [:]
        var used = Set<String>()
        for (position, track) in tracks.enumerated() {
            let keys = YTMusic.titleKeys(track.title, artists: [track.artist])
            let candidates = songs.enumerated().filter { _, song in
                !used.contains(song.id) && abs(Double(song.duration ?? 0) - track.duration) <= tolerance
                    && (!keys.isDisjoint(with: YTMusic.titleKeys(song.title, artists: song.artists.map(\.name)))
                        || YTMusic.normalized(song.title) == YTMusic.normalized(track.title))
            }
            let pick = candidates.min { abs($0.offset - position) < abs($1.offset - position) }
            if let pick {
                map[track.id] = pick.element.id
                used.insert(pick.element.id)
            }
        }
        let needed = identified ? max(1, (tracks.count + 1) / 2) : tracks.count
        return map.count >= needed ? map : nil
    }

    /// For a release MusicBrainz identified, under a title in another language ("君の名は。" is
    /// "Your Name." on YouTube Music, with English track titles): track n is song n when their
    /// lengths agree (within 6 s or 5 %), and at least 90 % of the tracks (and all but two) must.
    static func positionalMap(_ tracks: [LocalTrack], _ songs: [Song]) -> [String: String]? {
        guard !tracks.isEmpty, songs.count == tracks.count else { return nil }
        var map: [String: String] = [:]
        for (position, track) in tracks.enumerated() {
            let index = track.track.map { $0 - 1 }.flatMap { $0 >= 0 && $0 < songs.count && (track.disc ?? 1) == 1 ? $0 : nil } ?? position
            let song = songs[index]
            // Vinyl and other pressings run a few seconds off the streamed master (Your Name.'s
            // 2024 vinyl is about 4 s shorter a track), so 6 s or 5 % is allowed here, where
            // the release is known and every position must line up.
            if let length = song.duration, abs(Double(length) - track.duration) <= max(6, track.duration * 0.05) { map[track.id] = song.id }
        }
        let needed = max(Int((Double(tracks.count) * 0.9).rounded(.up)), tracks.count - 2)
        return map.count >= needed ? map : nil
    }

    static func youTubeAlbum(artist: String, title: String, tracks: [LocalTrack], identified: Bool) async -> YouTubeAlbum? {
        guard !tracks.isEmpty, title != "Unknown Album" else { return nil }
        guard let results = try? await YTMusic.search("\(artist) \(title)", filter: .albums, hidingBlocked: false) else { return nil }
        let albums = results.sections.flatMap(\.items).compactMap { item -> AlbumItem? in
            if case .album(let album) = item { return album }
            return nil
        }
        let artistKey = YTMusic.normalized(artist)
        let titleKey = YTMusic.normalized(LocalLibrary.baseAlbum(title))
        for album in albums.prefix(6) {
            let sameArtist = album.artists.contains { YTMusic.normalized($0.name) == artistKey || artistKey.contains(YTMusic.normalized($0.name)) }
            let albumKey = YTMusic.normalized(YTMusic.baseTitle(album.title))
            let sameTitle = albumKey == titleKey || albumKey.hasPrefix(titleKey) || titleKey.hasPrefix(albumKey)
            // Another title is allowed only for an identified release, and then only by lengths.
            guard sameArtist, sameTitle || identified else { continue }
            guard let page = try? await YTMusic.album(album.id) else { continue }
            let byTitle = sameTitle ? trackMap(tracks, page.songs, identified: identified) : nil
            guard let map = byTitle ?? (identified ? positionalMap(tracks, page.songs) : nil) else { continue }
            return YouTubeAlbum(id: album.id, title: page.album.title, artist: page.album.artists.first?.name ?? artist,
                                artistId: page.album.artists.first?.id, thumbnail: page.album.thumbnail, map: map)
        }
        return nil
    }
}
