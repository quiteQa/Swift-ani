import Foundation

/// Evidence emitted by the page is ranked independently of the order in which frames load.
struct WebVideoSelection {
    enum Evidence: Int {
        case navigation = 1, resource, request, element, metadata
    }

    private(set) var best: ExtractedWebVideo?
    private(set) var score = 0

    mutating func consider(_ url: URL, evidence: Evidence, frame: URL?, page: URL,
                           headers: [String: String]) -> Bool {
        guard let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
              url.host != nil, url.user == nil, url.password == nil else { return false }
        let path = url.path.lowercased()
        let promo = ["/ads/", "/preroll/", "/advert/"].contains(where: path.contains)
        let candidateScore = promo ? 1 : evidence.rawValue * 2
        guard candidateScore > score else { return false }
        var result = headers
        if !Self.sameOrigin(page, url) {
            result = result.filter { !["cookie", "authorization", "proxy-authorization"].contains($0.key.lowercased()) }
        }
        if !result.keys.contains(where: { ["referer", "referrer"].contains($0.lowercased()) }) {
            let origin = frame.flatMap { frame -> URL? in
                guard let scheme = frame.scheme?.lowercased(), ["http", "https"].contains(scheme),
                      frame.host != nil else { return nil }
                return frame
            } ?? page
            if var ref = URLComponents(url: origin, resolvingAgainstBaseURL: true),
               !(origin.scheme?.lowercased() == "https" && scheme == "http") {
                ref.user = nil
                ref.password = nil
                ref.fragment = nil
                if !Self.sameOrigin(origin, url) { ref.query = nil }
                result["Referer"] = ref.string
            }
        }
        score = candidateScore
        best = ExtractedWebVideo(streamURL: url, headers: result)
        return true
    }

    static func sameOrigin(_ lhs: URL, _ rhs: URL) -> Bool {
        let defaultPort = lhs.scheme?.lowercased() == "https" ? 443 : 80
        return lhs.scheme?.lowercased() == rhs.scheme?.lowercased()
            && lhs.host?.lowercased() == rhs.host?.lowercased()
            && (lhs.port ?? defaultPort) == (rhs.port ?? defaultPort)
    }

    /// Only compact, rendered notices qualify. HTML templates, comments and status codes are inconclusive.
    static func restrictedNotice(_ text: String) -> Bool {
        guard text.utf8.count <= 1536, !text.contains("<") else { return false }
        let compact = text.lowercased().filter { !$0.isWhitespace }
        return ["暂不支持该地区访问", "暂不支持您所在的地区访问", "您所在的地区暂不支持播放",
                "暫不支援該地區訪問", "暫不支持該地區訪問", "您所在地區無法播放",
                "thisvideoisnotavailableinyourregion", "notavailableinyourcountry"].contains(where: compact.contains)
    }
}
