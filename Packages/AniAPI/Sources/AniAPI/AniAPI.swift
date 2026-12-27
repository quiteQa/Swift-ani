import AniCore
import Foundation

/// API module namespace for Animeko OpenAPI, Dandanplay, and Bangumi fallback clients.
public enum AniAPIConfiguration: Sendable {
    public static let defaultBaseURL = AniServers.primary
    public static let bangumiBaseURL = URL(string: "https://api.bgm.tv")!
    public static let dandanplayBaseURL = URL(string: "https://api.dandanplay.net")!
}

public extension AniSubjectRecommendation {
    /// Returns `true` for sponsored/external-link advertisement cards injected into recommendation feeds.
    var isAdvertisement: Bool {
        guard let subjectId, subjectId > 0 else { return true }
        if let uri, !uri.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return true
        }
        return false
    }
}
