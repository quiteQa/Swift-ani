import Foundation

/// Localization access backed by the `AniCore` `.lproj/Localizable.strings` bundles.
public enum AniL10n {
    private static let lock = NSLock()
    private nonisolated(unsafe) static var overrideBundle: Bundle?

    /// Overrides the active localization bundle (`nil` follows system language).
    public static func setLanguageOverride(_ languageTag: String?) {
        lock.lock()
        defer { lock.unlock() }
        guard let tag = languageTag, !tag.isEmpty,
              let path = Bundle.module.path(forResource: tag, ofType: "lproj"),
              let bundle = Bundle(path: path) else {
            overrideBundle = nil
            return
        }
        overrideBundle = bundle
    }

    private static var activeBundle: Bundle {
        lock.lock()
        defer { lock.unlock() }
        return overrideBundle ?? .module
    }

    public static func string(_ key: String.LocalizationValue) -> String {
        String(localized: key, bundle: activeBundle)
    }

    public static func string(forKey key: String) -> String {
        NSLocalizedString(key, tableName: nil, bundle: activeBundle, value: key, comment: "")
    }

    public static func string(forKey key: String, fallback: String) -> String {
        let missingSentinel = "__ANI_MISSING_L10N_KEY__"
        let resolved = NSLocalizedString(key, tableName: nil, bundle: activeBundle, value: missingSentinel, comment: "")
        return resolved == missingSentinel ? fallback : resolved
    }
}

/// Animeko backend server endpoints and default regional ordering.
public enum AniServers {
    public static let primary = URL(string: "https://api.animeko.org")!
    public static let cn = URL(string: "https://danmaku-cn.myani.org")!
    public static let global = URL(string: "https://danmaku-global.myani.org")!
    public static let backup = URL(string: "https://s1.animeko.openani.org")!

    /// Returns whether the device timezone indicates a non-UTC+8 region.
    public static func shouldUseGlobalServer(timeZone: TimeZone = .current) -> Bool {
        timeZone.secondsFromGMT() != 8 * 3600
    }

    /// Ordered failover server list for the given timezone.
    public static func orderedEndpoints(timeZone: TimeZone = .current) -> [URL] {
        if shouldUseGlobalServer(timeZone: timeZone) {
            return [primary, global, cn, backup]
        }
        return [primary, cn, global, backup]
    }
}

/// Parsed representation of supported `ani://` deep links.
public enum AniDeepLink: Equatable, Hashable, Sendable {
    case qrLoginConfirm(requestId: String)
    case subjectDetail(subjectId: Int)
    case subjectEpisodeBySort(subjectId: Int, episodeSort: String)
    case episodeDetail(episodeId: Int)

    public init?(url: URL) {
        guard url.scheme?.lowercased() == "ani" else { return nil }
        let host = url.host?.lowercased() ?? ""
        let pathComponents = url.pathComponents.filter { $0 != "/" }
        let queryItems = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []

        switch host {
        case "qr-login":
            guard let requestId = queryItems.first(where: { $0.name == "requestId" })?.value,
                  !requestId.isEmpty else { return nil }
            self = .qrLoginConfirm(requestId: requestId)

        case "subjects":
            guard let idString = pathComponents.first, let subjectId = Int(idString), subjectId > 0 else {
                return nil
            }
            if let ep = queryItems.first(where: { $0.name == "ep" })?.value, !ep.isEmpty {
                self = .subjectEpisodeBySort(subjectId: subjectId, episodeSort: ep)
            } else {
                self = .subjectDetail(subjectId: subjectId)
            }

        case "episodes":
            guard let idString = pathComponents.first, let episodeId = Int(idString), episodeId > 0 else {
                return nil
            }
            self = .episodeDetail(episodeId: episodeId)

        default:
            return nil
        }
    }
}
