import AniCore
import Foundation
import SwiftSoup

/// Serializable configuration for a CSS-selector web datasource (`web-selector`).
public struct SelectorMediaSourceConfig: Codable, Equatable, Sendable {
    public var searchURLTemplate: String // e.g. "https://example.com/search?wd={keyword}"
    public var baseURL: String
    public var subjectItemSelector: String
    public var subjectNameSelector: String?
    public var subjectURLAttr: String
    public var channelNameSelector: String?
    public var episodeListSelector: String
    public var episodeItemSelector: String
    public var matchVideoRegex: String
    public var customHeaders: [String: String]
    public var channelTiers: [String: Int]
    public var tier: Int
    public var tags: [String]

    public init(
        searchURLTemplate: String,
        baseURL: String,
        subjectItemSelector: String,
        subjectNameSelector: String? = nil,
        subjectURLAttr: String = "href",
        channelNameSelector: String? = nil,
        episodeListSelector: String,
        episodeItemSelector: String = "a",
        matchVideoRegex: String = #"(?i)\.(m3u8|mp4)(\?.*)?$"#,
        customHeaders: [String: String] = [:],
        channelTiers: [String: Int] = [:],
        tier: Int = 2,
        tags: [String] = []
    ) {
        self.searchURLTemplate = searchURLTemplate
        self.baseURL = baseURL
        self.subjectItemSelector = subjectItemSelector
        self.subjectNameSelector = subjectNameSelector
        self.subjectURLAttr = subjectURLAttr
        self.channelNameSelector = channelNameSelector
        self.episodeListSelector = episodeListSelector
        self.episodeItemSelector = episodeItemSelector
        self.matchVideoRegex = matchVideoRegex
        self.customHeaders = customHeaders
        self.channelTiers = channelTiers
        self.tier = tier
        self.tags = tags
    }
}

/// HTML CSS-selector datasource powered by `SwiftSoup` (replaces Ksoup/Jsoup).
public struct SelectorMediaSource: MediaSource {
    public let mediaSourceId: String
    public let displayName: String
    public let kind: MediaSourceKind = .web
    public let supportsBrowsing: Bool = true
    public let config: SelectorMediaSourceConfig
    private let httpClient: AniHTTPClient

    public var tier: Int { config.tier }
    public var tags: Set<String> { Set(config.tags) }

    public init(
        mediaSourceId: String,
        displayName: String,
        config: SelectorMediaSourceConfig,
        httpClient: AniHTTPClient
    ) {
        self.mediaSourceId = mediaSourceId
        self.displayName = displayName
        self.config = config
        self.httpClient = httpClient
    }

    public func fetch(query: MediaFetchRequest) async throws -> [MediaMatch] {
        var allMatches: [MediaMatch] = []
        for keyword in query.subjectNames where !keyword.isEmpty {
            let subjects = try await searchSubjects(keyword: keyword)
            guard let best = subjects.first else { continue }
            let items = try await browseSubject(best)
            let isExact = best.name.localizedCaseInsensitiveContains(keyword)
            allMatches.append(contentsOf: items.map { MediaMatch(media: $0, kind: isExact ? .exact : .fuzzy) })
            if !allMatches.isEmpty { break }
        }
        return allMatches
    }

    public func searchSubjects(keyword: String) async throws -> [BrowsableSubject] {
        let encoded = keyword.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? keyword
        let urlString = config.searchURLTemplate.replacingOccurrences(of: "{keyword}", with: encoded)
        let response = try await httpClient.send(AniHTTPRequest(
            method: .get,
            pathOrURL: urlString,
            headers: config.customHeaders,
            requiresAuth: false,
            useAniServerFailover: false,
            attachInstallID: false,
            userAgent: .browser
        ))
        guard response.isSuccess, let html = String(data: response.body, encoding: .utf8) else {
            return []
        }
        return try parseSearchHTML(html)
    }

    public func browseSubject(_ subject: BrowsableSubject) async throws -> [AniMediaItem] {
        let response = try await httpClient.send(AniHTTPRequest(
            method: .get,
            pathOrURL: subject.url,
            headers: config.customHeaders,
            requiresAuth: false,
            useAniServerFailover: false,
            attachInstallID: false,
            userAgent: .browser
        ))
        guard response.isSuccess, let html = String(data: response.body, encoding: .utf8) else {
            return []
        }
        return try parseSubjectHTML(html, subjectName: subject.name)
    }

    /// Pure HTML parser for search results — directly unit-testable offline.
    public func parseSearchHTML(_ html: String) throws -> [BrowsableSubject] {
        let doc = try SwiftSoup.parse(html, config.baseURL)
        let nodes = try doc.select(config.subjectItemSelector)
        var results: [BrowsableSubject] = []

        for (idx, element) in nodes.array().enumerated() {
            let linkEl = element.tagName() == "a" ? element : (try? element.select("a").first()) ?? element
            let rawHref = try linkEl.attr(config.subjectURLAttr)
            let resolvedURL = resolveURL(rawHref)
            guard !resolvedURL.isEmpty else { continue }

            let title: String
            if let nameSel = config.subjectNameSelector, let nameEl = try? element.select(nameSel).first() {
                title = try nameEl.text().trimmingCharacters(in: .whitespacesAndNewlines)
            } else {
                title = try linkEl.text().trimmingCharacters(in: .whitespacesAndNewlines)
            }
            guard !title.isEmpty else { continue }

            results.append(BrowsableSubject(
                id: "\(mediaSourceId)-\(idx)-\(resolvedURL)",
                mediaSourceId: mediaSourceId,
                name: title,
                url: resolvedURL,
                imageURL: try? element.select("img").first()?.attr("src")
            ))
        }
        return results
    }

    /// Pure HTML parser for subject channels & episodes — directly unit-testable offline.
    public func parseSubjectHTML(_ html: String, subjectName: String) throws -> [AniMediaItem] {
        let doc = try SwiftSoup.parse(html, config.baseURL)
        let channelNames: [String]
        if let chSel = config.channelNameSelector {
            channelNames = try doc.select(chSel).array().map { try $0.text().trimmingCharacters(in: .whitespacesAndNewlines) }
        } else {
            channelNames = []
        }

        let lists = try doc.select(config.episodeListSelector).array()
        var items: [AniMediaItem] = []

        for (listIndex, listEl) in lists.enumerated() {
            let channelName = listIndex < channelNames.count && !channelNames[listIndex].isEmpty
                ? channelNames[listIndex]
                : "Line \(listIndex + 1)"
            let effectiveTier = config.channelTiers[channelName] ?? config.tier
            let epNodes = try listEl.select(config.episodeItemSelector).array()

            for epEl in epNodes {
                let epTitle = try epEl.text().trimmingCharacters(in: .whitespacesAndNewlines)
                let href = resolveURL(try epEl.attr("href"))
                guard !epTitle.isEmpty, !href.isEmpty else { continue }

                let isDirectStream = href.range(of: config.matchVideoRegex, options: .regularExpression) != nil
                let location: ResourceLocation = isDirectStream
                    ? .httpStreaming(url: href, headers: config.customHeaders)
                    : .webVideo(url: href, headers: config.customHeaders)

                items.append(AniMediaItem(
                    mediaId: "\(mediaSourceId):\(channelName):\(href)",
                    mediaSourceId: mediaSourceId,
                    originalTitle: "\(subjectName) - \(epTitle)",
                    download: location,
                    episodeRange: EpisodeRange.parse(fromEpisodeName: epTitle),
                    properties: MediaProperties(
                        subjectName: subjectName,
                        episodeName: epTitle,
                        alliance: channelName
                    ),
                    location: .online,
                    kind: .web,
                    tier: effectiveTier,
                    tags: Set(config.tags)
                ))
            }
        }
        return items
    }

    private func resolveURL(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        if trimmed.hasPrefix("http://") || trimmed.hasPrefix("https://") {
            return trimmed
        }
        guard let base = URL(string: config.baseURL) else { return trimmed }
        return URL(string: trimmed, relativeTo: base)?.absoluteString ?? trimmed
    }
}
