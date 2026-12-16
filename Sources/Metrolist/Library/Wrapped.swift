import Foundation

// Wrapped is split in three, so each kind of change touches one place:
//   - WrappedSchedule (below): when Wrapped opens and when Home offers it.
//   - Wrapped.figureSpecs and Wrapped.rankingSpecs (below): what the page shows.
//   - WrappedAccount (WrappedAccount.swift): everything read from the YouTube Music account.
// WrappedView only draws what these produce.

/// When Wrapped is open. Every date is worked out on the Gregorian calendar in the Mac's time
/// zone, whatever calendar the Mac is set to: with the Japanese or Buddhist calendar,
/// `Calendar.current` says the year is 8 or 2570, which would keep Wrapped shut for ever.
enum WrappedSchedule {
    /// The first year Wrapped is shown for. 2026's is kept from users (the owner's decision,
    /// 2026-12-16): plays are still counted, and Wrapped opens for 2027 onwards.
    static let firstYear = 2027
    /// A year's Wrapped opens at midnight at the start of this day of that year.
    static let opensOn = (month: 12, day: 1)
    /// Home shows the latest Wrapped in these months (December, and January for the year that
    /// just ended). History offers it all year, until the next one opens.
    static let homeMonths: Set<Int> = [12, 1]
    /// Home offers Wrapped only after this many plays in the year, so it never shows an empty page.
    static let minimumPlaysForHome = 10

    static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        return calendar
    }

    static func year(of date: Date) -> Int { calendar.component(.year, from: date) }

    /// Now, or the date in `METROLIST_WRAPPED_DATE` ("2027-12-01") so a check or a window test
    /// can see a year's Wrapped before it opens. Only the schedule reads it; plays are still
    /// counted on the real date.
    static func now() -> Date {
        guard let text = ProcessInfo.processInfo.environment["METROLIST_WRAPPED_DATE"] else { return Date() }
        let parts = text.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return Date() }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12)) ?? Date()
    }

    /// The moment the year's Wrapped opens.
    static func opening(of year: Int) -> Date {
        calendar.date(from: DateComponents(year: year, month: opensOn.month, day: opensOn.day)) ?? .distantFuture
    }

    /// Whether the year's Wrapped can be opened now.
    static func isOpen(_ year: Int, now: Date = WrappedSchedule.now()) -> Bool {
        year >= firstYear && now >= opening(of: year)
    }

    /// The most recent Wrapped that has opened, nil before the first one.
    static func latestOpenYear(now: Date = WrappedSchedule.now()) -> Int? {
        let thisYear = year(of: now)
        let latest = now >= opening(of: thisYear) ? thisYear : thisYear - 1
        return latest >= firstYear ? latest : nil
    }

    /// The Wrapped Home offers now, nil outside `homeMonths`.
    static func homeYear(now: Date = WrappedSchedule.now()) -> Int? {
        homeMonths.contains(calendar.component(.month, from: now)) ? latestOpenYear(now: now) : nil
    }
}

/// A year in music, worked out on this Mac from the year's listening tally (`ListeningLog`)
/// and, when signed in, the account's YouTube Music data (`WrappedAccount`). Nothing is sent
/// anywhere.
struct Wrapped {
    struct Entry: Identifiable {
        var id: String
        var title: String
        var subtitle: String
        var thumbnail: String?
        var plays: Int
        var minutes: Int
        var song: Song?
    }

    /// Where a figure or list came from; the page labels YouTube Music's.
    enum Source { case thisMac, youTubeMusic }

    /// One number on the page ("1,234 minutes listened").
    struct Figure: Identifiable {
        var id: String
        var symbol: String
        var value: String
        var caption: String
        var source: Source = .thisMac
    }

    /// One ranked list on the page ("Top Songs").
    struct Ranking: Identifiable {
        var id: String
        var title: String
        var entries: [Entry]
        /// Whether the entries are songs, so the list gets a Play button.
        var playable: Bool
        var source: Source = .thisMac
    }

    var year: Int
    var totalPlays: Int
    var minutes: Int
    var songCount: Int
    var topSongs: [Entry]
    var topArtists: [Entry]
    var topAlbums: [Entry]
    /// The hour of the day with the most plays (0–23), nil with no plays.
    var peakHour: Int?
    var longestStreak: Int
    var biggestDay: (day: String, minutes: Int)?
    /// What the account added: songs from its history that weren't played in this app, and any
    /// figures and lists its sources read.
    var account = WrappedAccountData()
    var fromAccount: [Song] { account.songs }

    var isEmpty: Bool { totalPlays == 0 && account.isEmpty }

    // MARK: What the page shows

    /// The figures, in order. To show another figure, add a line here; to drop one, delete
    /// its line. A spec returning nil hides its figure (a figure with nothing to say).
    struct FigureSpec {
        var id: String
        var symbol: String
        var make: (Wrapped) -> (value: String, caption: String)?
    }

    static let figureSpecs: [FigureSpec] = [
        FigureSpec(id: "minutes", symbol: "clock") { ("\($0.minutes.formatted())", "minutes listened") },
        FigureSpec(id: "songs", symbol: "music.note") { ("\($0.songCount.formatted())", $0.songCount == 1 ? "song" : "different songs") },
        FigureSpec(id: "peak-hour", symbol: "sun.max") { w in w.peakHour.map { (hourText($0), "your busiest hour") } },
        FigureSpec(id: "streak", symbol: "flame") { $0.longestStreak > 1 ? ("\($0.longestStreak) days", "longest listening streak") : nil },
        FigureSpec(id: "biggest-day", symbol: "calendar") { w in w.biggestDay.map { (dayText($0.day), "biggest day: \($0.minutes) min") } },
    ]

    /// The ranked lists, in order, the same way.
    struct RankingSpec {
        var id: String
        var title: String
        var playable: Bool
        var entries: (Wrapped) -> [Entry]
    }

    static let rankingSpecs: [RankingSpec] = [
        RankingSpec(id: "songs", title: "Top Songs", playable: true) { $0.topSongs },
        RankingSpec(id: "artists", title: "Top Artists", playable: false) { $0.topArtists },
        RankingSpec(id: "albums", title: "Top Albums", playable: false) { $0.topAlbums },
    ]

    /// This Mac's figures, then the account's.
    var figures: [Figure] {
        Self.figureSpecs.compactMap { spec in
            spec.make(self).map { Figure(id: spec.id, symbol: spec.symbol, value: $0.value, caption: $0.caption) }
        } + account.figures
    }

    /// This Mac's lists that have entries, then the account's.
    var rankings: [Ranking] {
        Self.rankingSpecs.compactMap { spec in
            let entries = spec.entries(self)
            return entries.isEmpty ? nil : Ranking(id: spec.id, title: spec.title, entries: entries, playable: spec.playable)
        } + account.rankings.filter { !$0.entries.isEmpty }
    }

    /// How many entries each top list keeps.
    static let listLength = 10

    // MARK: Working it out

    static func make(year: Int, log: ListeningLog.Year, song: (String) -> Song?, account: WrappedAccountData = WrappedAccountData()) -> Wrapped {
        let total = log.plays.values.reduce(0, +)
        let seconds = log.seconds.values.reduce(0, +)

        var songs: [Entry] = []
        var artists: [String: Entry] = [:]
        var albums: [String: Entry] = [:]
        for (id, plays) in log.plays {
            let known = song(id)
            let minutes = Int(((log.seconds[id] ?? 0) / 60).rounded())
            songs.append(Entry(id: id, title: known?.title ?? "Unknown song", subtitle: known?.artistText ?? "", thumbnail: known?.thumbnail, plays: plays, minutes: minutes, song: known))
            guard let known else { continue }
            if let artist = known.artists.first {
                let key = artist.id ?? artist.name.lowercased()
                var entry = artists[key] ?? Entry(id: key, title: artist.name, subtitle: "", thumbnail: nil, plays: 0, minutes: 0)
                entry.plays += plays
                entry.minutes += minutes
                if entry.thumbnail == nil { entry.thumbnail = known.thumbnail }
                artists[key] = entry
            }
            if let album = known.album {
                let key = album.id ?? (album.name + "|" + known.artistText).lowercased()
                var entry = albums[key] ?? Entry(id: key, title: album.name, subtitle: known.artists.first?.name ?? "", thumbnail: known.thumbnail, plays: 0, minutes: 0)
                entry.plays += plays
                entry.minutes += minutes
                albums[key] = entry
            }
        }
        let order: (Entry, Entry) -> Bool = { $0.plays != $1.plays ? $0.plays > $1.plays : ($0.minutes != $1.minutes ? $0.minutes > $1.minutes : $0.title < $1.title) }

        let peak = log.hours.enumerated().max { $0.element < $1.element }
        let biggest = log.days.max { $0.value != $1.value ? $0.value < $1.value : $0.key > $1.key }
        // The account's songs count only when they weren't played here, and once each.
        let played = Set(log.plays.keys)
        var seen = Set<String>()
        var extra = account
        extra.songs = account.songs.filter { !played.contains($0.id) && seen.insert($0.id).inserted }

        return Wrapped(
            year: year, totalPlays: total, minutes: Int((seconds / 60).rounded()), songCount: log.plays.count,
            topSongs: Array(songs.sorted(by: order).prefix(listLength)),
            topArtists: Array(artists.values.sorted(by: order).prefix(listLength)),
            topAlbums: Array(albums.values.sorted(by: order).prefix(listLength)),
            peakHour: (peak?.element ?? 0) > 0 ? peak?.offset : nil,
            longestStreak: streak(Array(log.days.keys)),
            biggestDay: biggest.map { ($0.key, Int(($0.value / 60).rounded())) },
            account: extra
        )
    }

    /// The longest run of consecutive days with a play.
    static func streak(_ days: [String]) -> Int {
        let calendar = WrappedSchedule.calendar
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        let dates = days.compactMap { formatter.date(from: $0) }.sorted()
        guard !dates.isEmpty else { return 0 }
        var best = 1
        var run = 1
        for (previous, next) in zip(dates, dates.dropFirst()) {
            let gap = calendar.dateComponents([.day], from: previous, to: next).day ?? 0
            run = gap == 1 ? run + 1 : (gap == 0 ? run : 1)
            best = max(best, run)
        }
        return best
    }

    // MARK: Text

    static func hourText(_ hour: Int) -> String {
        let date = WrappedSchedule.calendar.date(from: DateComponents(year: 2000, month: 1, day: 1, hour: hour)) ?? Date()
        return date.formatted(.dateTime.hour())
    }

    static func dayText(_ key: String) -> String {
        let formatter = DateFormatter()
        formatter.calendar = WrappedSchedule.calendar
        formatter.timeZone = WrappedSchedule.calendar.timeZone
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        guard let date = formatter.date(from: key) else { return key }
        return date.formatted(.dateTime.day().month(.abbreviated))
    }
}
