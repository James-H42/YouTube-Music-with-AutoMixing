import Foundation

/// Whether YouTube Music labels a song as AI-generated: its player shows a badge that links to
/// YouTube's disclosure page (support.google.com/youtube/answer/15447836). Only the Android
/// app's `next` answer carries the badge, so one small request (only the fields needed) is made
/// per song, and the answer is kept on disk. Used only when "Hide AI-labelled songs" is on.
actor AIMusicLabel {
    static let shared = AIMusicLabel()
    static let disclosure = "//support.google.com/youtube/answer/15447836"
    private static let fields = "currentVideoEndpoint/watchEndpoint/videoId,playerOverlays/playerOverlayRenderer/subtitleBadges/"
        + "musicInlineBadgeRenderer/onTap/elementsCommand/showActionSheetCommand/listOption/type/componentType/model/"
        + "musicInfoPanelDetailsModel/infoPanelDetailsViewModel/bodyText/commandRuns/onTap/innertubeCommand/urlEndpoint/url"

    private static var file: URL { AppPaths.root.appendingPathComponent("ai-labels.json") }
    private var known: [String: Bool]?

    private func loaded() -> [String: Bool] {
        if let known { return known }
        let read = (try? Data(contentsOf: Self.file)).flatMap { try? JSONDecoder().decode([String: Bool].self, from: $0) } ?? [:]
        known = read
        return read
    }

    /// True when labelled, false when not, nil when it couldn't be told (offline).
    func isLabelled(_ videoId: String) async -> Bool? {
        if let answer = loaded()[videoId] { return answer }
        guard let response = try? await InnerTube.shared.post("next", client: .androidMusic, body: ["videoId": videoId], query: ["fields": Self.fields]),
              let answer = Self.label(in: response, videoId: videoId) else { return nil }
        var all = loaded()
        all[videoId] = answer
        known = all
        if let data = try? JSONEncoder().encode(all) { try? data.write(to: Self.file, options: .atomic) }
        return answer
    }

    /// Reads the badge from a `next` answer for this video.
    static func label(in response: JSON, videoId: String) -> Bool? {
        guard response["currentVideoEndpoint"]["watchEndpoint"]["videoId"].string == videoId else { return nil }
        let overlay = response["playerOverlays"]["playerOverlayRenderer"]
        guard overlay.exists else { return nil }
        let badges = overlay["subtitleBadges"].array
        return badges.contains { badge in
            urls(in: badge["musicInlineBadgeRenderer"]["onTap"]).contains { url in
                let bare = url.components(separatedBy: "?").first ?? url
                return bare.replacingOccurrences(of: "https:", with: "") == disclosure
            }
        }
    }

    /// Every `urlEndpoint.url` inside a JSON value.
    private static func urls(in value: JSON) -> [String] {
        var found: [String] = []
        func walk(_ node: Any?) {
            if let object = node as? [String: Any] {
                if let endpoint = object["urlEndpoint"] as? [String: Any], let url = endpoint["url"] as? String { found.append(url) }
                object.values.forEach(walk)
            } else if let array = node as? [Any] {
                array.forEach(walk)
            }
        }
        walk(value.raw)
        return found
    }
}
