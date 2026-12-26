import AniCore
import AniData
import Foundation
import SwiftSoup

/// Supported media source categories on Apple platforms.
public enum MediaSourceKind: String, Codable, Sendable {
    case web
    case bitTorrent
    case localCache
}

/// Lightweight HTML parser verification helper backed by SwiftSoup.
public enum AniHTMLParser {
    public static func parseTitle(html: String) throws -> String {
        try SwiftSoup.parse(html).title()
    }
}
