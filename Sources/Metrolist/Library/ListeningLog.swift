import Foundation

/// A year's listening on this Mac, for Wrapped: plays and minutes per song, plays per hour of
/// the day and minutes per day. One small file per year (`listening-2026.json`); nothing is
/// sent anywhere. The history in the library keeps only the last 1,000 plays, so Wrapped needs
/// its own tally.
@MainActor
final class ListeningLog {
    static let shared = ListeningLog()

    struct Year: Codable {
        var plays: [String: Int] = [:]
        /// Seconds per song, counted as the song's length for each play.
        var seconds: [String: Double] = [:]
        /// Plays by hour of the day, 0–23, in the Mac's time zone at the time.
        var hours: [Int] = Array(repeating: 0, count: 24)
        /// Seconds per day ("2026-12-16").
        var days: [String: Double] = [:]
    }

    private var years: [Int: Year] = [:]
    private var saveTask: Task<Void, Never>?

    static func file(_ year: Int) -> URL { AppPaths.root.appendingPathComponent("listening-\(year).json") }

    func year(_ year: Int) -> Year {
        if let loaded = years[year] { return loaded }
        let read = (try? Data(contentsOf: Self.file(year))).flatMap { try? JSONDecoder().decode(Year.self, from: $0) } ?? Year()
        years[year] = read
        return read
    }

    func record(_ song: Song, at date: Date = Date()) {
        // Gregorian years, days and hours in the Mac's time zone, as Wrapped's schedule uses.
        let calendar = WrappedSchedule.calendar
        let number = calendar.component(.year, from: date)
        var entry = year(number)
        let length = Double(song.duration ?? 0) > 0 ? Double(song.duration ?? 0) : 180
        entry.plays[song.id, default: 0] += 1
        entry.seconds[song.id, default: 0] += length
        entry.hours[calendar.component(.hour, from: date)] += 1
        entry.days[Self.dayKey(date), default: 0] += length
        years[number] = entry
        scheduleSave(number)
    }

    static func dayKey(_ date: Date) -> String {
        let parts = WrappedSchedule.calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    private func scheduleSave(_ year: Int) {
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled, let self, let entry = self.years[year] else { return }
            if let data = try? JSONEncoder().encode(entry) { try? data.write(to: Self.file(year), options: .atomic) }
        }
    }

    /// Writes any pending change now (quitting, checks).
    func saveNow() {
        saveTask?.cancel()
        for (year, entry) in years {
            if let data = try? JSONEncoder().encode(entry) { try? data.write(to: Self.file(year), options: .atomic) }
        }
    }

    /// Forgets a year (checks, and Clear History).
    func clear(_ year: Int) {
        years[year] = Year()
        try? FileManager.default.removeItem(at: Self.file(year))
    }
}
