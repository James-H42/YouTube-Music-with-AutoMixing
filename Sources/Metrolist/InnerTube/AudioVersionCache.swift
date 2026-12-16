import Foundation

/// Remembers which music videos have an audio release (and which have none), so a playlist
/// opened again swaps its videos at once, without searching. Entries expire after 30 days;
/// a "none" after 3, since releases can appear later.
actor AudioVersionCache {
    static let shared = AudioVersionCache()

    /// Raised when the matching finds releases it used to miss, so earlier "none" answers
    /// are asked again. 2: album track lists and the artist's page (2026-11-21).
    /// 3: an artist must be the video's artist, not merely start with it ("Ludwig" is not
    /// "Ludwig Bern"), so every earlier answer is asked again (2026-12-16).
    static let matcherVersion = 3
    /// Answers from matchers before this one are dropped, songs included.
    static let oldestTrusted = 3

    private struct Entry: Codable {
        var audio: Song?
        var date: Date
        /// The matcher that gave a "none"; nil for answers saved before versions were kept.
        var matcher: Int?
    }

    private var entries: [String: Entry]?
    private var saveTask: Task<Void, Never>?
    private let file: URL

    init(file: URL = AppPaths.audioVersions) { self.file = file }

    private func load() -> [String: Entry] {
        if let entries { return entries }
        var loaded = (try? JSONDecoder().decode([String: Entry].self, from: Data(contentsOf: file))) ?? [:]
        let now = Date()
        loaded = loaded.filter { entry in
            if entry.value.audio == nil, (entry.value.matcher ?? 1) < Self.matcherVersion { return false }
            if (entry.value.matcher ?? 1) < Self.oldestTrusted { return false }
            return now.timeIntervalSince(entry.value.date) < (entry.value.audio == nil ? 3 : 30) * 86_400
        }
        entries = loaded
        return loaded
    }

    /// Known answers for these videos: a song, or nil inside the optional for "has none".
    func lookup(_ ids: [String]) -> [String: Song?] {
        let all = load()
        var result: [String: Song?] = [:]
        for id in ids { if let entry = all[id] { result[id] = .some(entry.audio) } }
        return result
    }

    func store(_ answers: [String: Song?]) {
        var all = load()
        for (id, audio) in answers { all[id] = Entry(audio: audio, date: Date(), matcher: Self.matcherVersion) }
        // Bounded: the oldest answers go first.
        if all.count > 20_000 {
            for key in all.sorted(by: { $0.value.date < $1.value.date }).prefix(all.count - 20_000).map(\.key) { all[key] = nil }
        }
        entries = all
        saveTask?.cancel()
        saveTask = Task {
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            self.save()
        }
    }

    func save() {
        guard let entries, let data = try? JSONEncoder().encode(entries) else { return }
        try? data.write(to: file, options: .atomic)
    }
}
