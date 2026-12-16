import Foundation

/// What Wrapped takes from the signed-in YouTube Music account. It is kept apart from the
/// counting and the page, because YouTube Music changes its responses without notice.
struct WrappedAccountData {
    /// Songs the account played, in no particular order; Wrapped keeps those not played here.
    var songs: [Song] = []
    /// Extra figures (shown after this Mac's, marked "From YouTube Music").
    var figures: [Wrapped.Figure] = []
    /// Extra ranked lists, the same way.
    var rankings: [Wrapped.Ranking] = []

    var isEmpty: Bool { songs.isEmpty && figures.isEmpty && rankings.isEmpty }

    mutating func add(_ other: WrappedAccountData) {
        songs += other.songs
        figures += other.figures
        rankings += other.rankings
    }
}

/// One page of the account that Wrapped reads. Each source names the request it makes and
/// turns the response into `WrappedAccountData`; parsing is separate from fetching so a saved
/// response can test it (`--featuretest` does).
///
/// When YouTube Music changes a page, only that source's `parse` changes. To read a new page
/// (for example YouTube Music's own Recap, if it becomes available to apps), add a source
/// to `WrappedAccount.sources`: its figures and lists then appear on the page with no change
/// to `WrappedView`. A source that finds nothing it understands returns empty data; it must
/// never throw or crash, so a changed response only hides that part of Wrapped.
protocol WrappedAccountSource {
    /// A short name, for logs.
    var name: String { get }
    /// The InnerTube `browse` request body.
    func request(year: Int) -> [String: Any]
    func parse(_ json: JSON, year: Int) -> WrappedAccountData
}

enum WrappedAccount {
    /// Every source, in the order their figures and lists appear.
    static let sources: [any WrappedAccountSource] = [HistorySource()]

    /// Reads every source for the year. Nothing is read when signed out, and a source that
    /// fails is skipped.
    static func load(year: Int) async -> WrappedAccountData {
        guard InnerTube.shared.isSignedIn else { return WrappedAccountData() }
        var data = WrappedAccountData()
        for source in sources {
            guard let json = try? await InnerTube.shared.post("browse", body: source.request(year: year)) else { continue }
            data.add(source.parse(json, year: year))
        }
        return data
    }

    /// The account's history (YouTube Music › History). Its sections are dated only "Today",
    /// "Yesterday", "This week" or by month, with no year, so every song in it is offered
    /// once and none is counted in this Mac's figures.
    struct HistorySource: WrappedAccountSource {
        var name: String { "history" }
        func request(year: Int) -> [String: Any] { ["browseId": "FEmusic_history"] }
        func parse(_ json: JSON, year: Int) -> WrappedAccountData {
            let songs = Parser.sections(json["contents"]).flatMap { section in
                section.items.compactMap { item -> Song? in
                    if case .song(let song) = item { return song }
                    return nil
                }
            }
            return WrappedAccountData(songs: songs)
        }
    }
}
