import AniCore
import Foundation

/// API module namespace for Animeko OpenAPI, Dandanplay, and Bangumi fallback clients.
public enum AniAPIConfiguration: Sendable {
    public static let defaultBaseURL = AniServers.primary
    public static let bangumiBaseURL = URL(string: "https://api.bgm.tv")!
    public static let dandanplayBaseURL = URL(string: "https://api.dandanplay.net")!
}
