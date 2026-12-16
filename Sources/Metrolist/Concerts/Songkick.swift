import Foundation

/// Concerts from the public artist calendar pages of Songkick, read from the schema.org
/// `MusicEvent` data those pages publish for search engines. There is no key and no account.
///
/// Rules this follows (checked 2026-12-16): Songkick's robots.txt disallows its search but
/// allows artist pages, so an artist's page is found only through the Songkick link MusicBrainz
/// keeps for the artist, never by searching. Only the listener's own artists are asked for, one
/// page at a time and at most one every 2 s, with a plain app user agent; each artist's answer
/// is kept for 24 hours. At the first sign of being refused (403, 429, 503 or a challenge page)
/// it stops and leaves Songkick alone for a day, and never tries to work around it.
enum Songkick {
    private static let pacer = Pacer(interval: 2.0)
    static let userAgent = "Metrolist+/3.0 (macOS music player; concert listings for the user's own artists)"
    static let keep: TimeInterval = 24 * 3600
    private static let blockedKey = "songkickBlockedUntil"

    enum Failure: Error, LocalizedError {
        case refused(Int)
        case pausing(Date)
        var errorDescription: String? {
            switch self {
            case .refused(let status): "Songkick refused the request (\(status)), so it is left alone for a day."
            case .pausing: "Songkick is being left alone for a day after it refused a request."
            }
        }
    }

    /// While set and in the future, Songkick is not asked at all.
    static var blockedUntil: Date? {
        get { (UserDefaults.standard.object(forKey: blockedKey) as? Date).flatMap { $0 > Date() ? $0 : nil } }
        set { UserDefaults.standard.set(newValue, forKey: blockedKey) }
    }

    /// Whether a URL is a Songkick artist page (as MusicBrainz links them).
    static func artistPage(_ url: String) -> URL? {
        guard let parsed = URL(string: url), let host = parsed.host, host.hasSuffix("songkick.com"),
              parsed.path.hasPrefix("/artists/") else { return nil }
        let id = parsed.path.split(separator: "/").dropFirst().first.map(String.init) ?? ""
        guard !id.isEmpty else { return nil }
        return URL(string: "https://www.songkick.com/artists/\(id)/calendar")
    }

    private static let cache = SongkickCache()

    /// The artist's upcoming concerts from their Songkick calendar, from the 24-hour cache when
    /// it holds them.
    static func events(calendar page: URL, artist: String, today: Date = Date()) async throws -> [Concert] {
        if let cached = await cache.get(page.absoluteString) { return upcoming(cached, today: today) }
        if let until = blockedUntil { throw Failure.pausing(until) }
        await pacer.wait()
        var request = URLRequest(url: page, timeoutInterval: 20)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("text/html", forHTTPHeaderField: "Accept")
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let html = String(decoding: data, as: UTF8.self)
        if status == 404 {
            await cache.set(page.absoluteString, [])
            return []
        }
        if status == 403 || status == 429 || status == 503 || status == 406 || challenged(html) {
            blockedUntil = Date().addingTimeInterval(keep)
            throw Failure.refused(status)
        }
        guard status == 200 else { throw Ticketmaster.Failure.http(status) }
        let found = parse(html: html, artist: artist)
        await cache.set(page.absoluteString, found)
        return upcoming(found, today: today)
    }

    private static func upcoming(_ concerts: [Concert], today: Date) -> [Concert] {
        let day = MusicBrainzEvents.day(today)
        return concerts.filter { $0.localDate >= day }
    }

    /// A page asking the visitor to prove they are human, which is a refusal.
    static func challenged(_ html: String) -> Bool {
        let lower = html.prefix(20_000).lowercased()
        return lower.contains("captcha") || lower.contains("cf-chl") || lower.contains("just a moment...")
    }

    // MARK: Parsing

    /// The `MusicEvent` entries of a Songkick page as concerts for `artist`.
    static func parse(html: String, artist: String) -> [Concert] {
        var result: [Concert] = []
        var seen = Set<String>()
        for block in jsonLD(html) {
            let items: [[String: Any]] = (block as? [[String: Any]]) ?? ((block as? [String: Any]).map { [$0] } ?? [])
            for item in items where (item["@type"] as? String) == "MusicEvent" {
                guard let concert = concert(item, artist: artist), seen.insert(concert.id).inserted else { continue }
                result.append(concert)
            }
        }
        return result
    }

    private static func jsonLD(_ html: String) -> [Any] {
        var blocks: [Any] = []
        var rest = html[...]
        let open = "<script type=\"application/ld+json\">"
        while let start = rest.range(of: open) {
            guard let end = rest.range(of: "</script>", range: start.upperBound ..< rest.endIndex) else { break }
            let text = rest[start.upperBound ..< end.lowerBound]
            if let object = try? JSONSerialization.jsonObject(with: Data(text.utf8)) { blocks.append(object) }
            rest = rest[end.upperBound...]
        }
        return blocks
    }

    private static func concert(_ item: [String: Any], artist: String) -> Concert? {
        guard let startDate = item["startDate"] as? String, startDate.count >= 10 else { return nil }
        let link = (item["url"] as? String).map(clean)
        let concertId = link.flatMap { URL(string: $0)?.path.split(separator: "/").last.map(String.init) }?
            .split(separator: "-").first.map(String.init) ?? "\(artist)|\(startDate)"
        let location = item["location"] as? [String: Any] ?? [:]
        let address = location["address"] as? [String: Any] ?? [:]
        let geo = location["geo"] as? [String: Any] ?? [:]
        var country = (address["addressCountry"] as? String)?.uppercased()
        if country == "UK" { country = "GB" }
        let venue = ConcertVenue(
            name: (location["name"] as? String) ?? (address["addressLocality"] as? String) ?? "",
            address: address["streetAddress"] as? String,
            city: address["addressLocality"] as? String,
            region: address["addressRegion"] as? String,
            countryCode: country,
            countryName: Geo.countryName(country),
            latitude: number(geo["latitude"]),
            longitude: number(geo["longitude"]),
            url: nil
        )
        let performers = (item["performer"] as? [[String: Any]] ?? []).compactMap { performer -> ConcertPerformer? in
            guard let name = performer["name"] as? String, !name.isEmpty else { return nil }
            return ConcertPerformer(name: name)
        }
        let time = startDate.count >= 19 && startDate.contains("T") ? String(startDate.dropFirst(11).prefix(8)) : nil
        var status = Concert.Status.scheduled
        switch (item["eventStatus"] as? String)?.components(separatedBy: "/").last {
        case "EventCancelled": status = .cancelled
        case "EventPostponed": status = .postponed
        case "EventRescheduled": status = .rescheduled
        default: break
        }
        // Festivals are listed under their own name; a single show as "Artist @ Venue".
        let rawName = (item["name"] as? String) ?? artist
        let name = rawName.components(separatedBy: " @ ").first.map { $0.isEmpty ? rawName : $0 } ?? rawName
        return Concert(
            id: "sk:" + concertId,
            name: name,
            artists: [artist],
            performers: performers.isEmpty ? [ConcertPerformer(name: artist)] : performers,
            venue: venue,
            localDate: String(startDate.prefix(10)),
            localTime: time == "00:00:00" ? nil : time,
            timeZone: nil,
            status: status,
            ticketURL: link,
            ticketSeller: link == nil ? nil : "songkick.com",
            source: "songkick"
        )
    }

    /// A Songkick link without its tracking query.
    private static func clean(_ link: String) -> String {
        guard var components = URLComponents(string: link) else { return link }
        components.queryItems = nil
        components.scheme = "https"
        return components.url?.absoluteString ?? link
    }

    private static func number(_ value: Any?) -> Double? {
        if let value = value as? Double { return value }
        if let value = value as? NSNumber { return value.doubleValue }
        if let value = value as? String { return Double(value) }
        return nil
    }
}

/// Each artist's Songkick concerts for 24 hours, on disk, so a relaunch asks again only for
/// artists whose answer is older than a day.
private actor SongkickCache {
    private struct Entry: Codable {
        var date: Date
        var concerts: [Concert]
    }

    private static var file: URL { AppPaths.root.appendingPathComponent("concert-songkick.json") }
    private var entries: [String: Entry]?

    private func loaded() -> [String: Entry] {
        if let entries { return entries }
        let read = (try? Data(contentsOf: Self.file)).flatMap { try? JSONDecoder().decode([String: Entry].self, from: $0) } ?? [:]
        let fresh = read.filter { Date().timeIntervalSince($0.value.date) < Songkick.keep }
        entries = fresh
        return fresh
    }

    func get(_ key: String) -> [Concert]? {
        guard let entry = loaded()[key], Date().timeIntervalSince(entry.date) < Songkick.keep else { return nil }
        return entry.concerts
    }

    func set(_ key: String, _ concerts: [Concert]) {
        var all = loaded()
        all[key] = Entry(date: Date(), concerts: concerts)
        entries = all
        if let data = try? JSONEncoder().encode(all) { try? data.write(to: Self.file, options: .atomic) }
    }
}
