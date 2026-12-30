import AniCore
import Foundation
import SwiftSoup

/// Serializable configuration for a CSS-selector web datasource (`web-selector`),
/// supporting `a`, `indexed`, and `json-path-indexed` subject formats and
/// `no-channel`, `index-grouped`, and `flattened` episode formats.
public struct SelectorMediaSourceConfig: Codable, Equatable, Sendable {
    public var searchURLTemplate: String
    public var baseURL: String
    public var subjectFormat: String // "a", "indexed", "json-path-indexed"
    public var subjectItemSelector: String
    public var subjectNameSelector: String?
    public var subjectLinksSelector: String?
    public var subjectLinkTemplate: String?
    public var subjectURLAttr: String
    public var channelFormat: String // "no-channel", "index-grouped", "flattened"
    public var channelNameSelector: String?
    public var matchChannelNameRegex: String?
    public var episodeListSelector: String
    public var episodeItemSelector: String
    public var matchEpisodeSortRegex: String?
    public var matchVideoRegex: String
    public var userAgent: String?
    public var customHeaders: [String: String]
    public var videoHeaders: [String: String]
    public var channelTiers: [String: Int]
    public var searchUseOnlyFirstWord: Bool
    public var searchRemoveSpecial: Bool
    public var tier: Int
    public var tags: [String]

    public init(
        searchURLTemplate: String,
        baseURL: String = "",
        subjectFormat: String = "a",
        subjectItemSelector: String,
        subjectNameSelector: String? = nil,
        subjectLinksSelector: String? = nil,
        subjectLinkTemplate: String? = nil,
        subjectURLAttr: String = "href",
        channelFormat: String = "no-channel",
        channelNameSelector: String? = nil,
        matchChannelNameRegex: String? = nil,
        episodeListSelector: String,
        episodeItemSelector: String = "a",
        matchEpisodeSortRegex: String? = nil,
        matchVideoRegex: String = #"(?i)\.(m3u8|mp4)(\?.*)?$"#,
        userAgent: String? = nil,
        customHeaders: [String: String] = [:],
        videoHeaders: [String: String] = [:],
        channelTiers: [String: Int] = [:],
        searchUseOnlyFirstWord: Bool = false,
        searchRemoveSpecial: Bool = false,
        tier: Int = 2,
        tags: [String] = []
    ) {
        self.searchURLTemplate = searchURLTemplate
        self.baseURL = baseURL.isEmpty ? Self.inferBaseURL(from: searchURLTemplate) : baseURL
        self.subjectFormat = subjectFormat
        self.subjectItemSelector = subjectItemSelector
        self.subjectNameSelector = subjectNameSelector
        self.subjectLinksSelector = subjectLinksSelector
        self.subjectLinkTemplate = subjectLinkTemplate
        self.subjectURLAttr = subjectURLAttr
        self.channelFormat = channelFormat
        self.channelNameSelector = channelNameSelector
        self.matchChannelNameRegex = matchChannelNameRegex
        self.episodeListSelector = episodeListSelector
        self.episodeItemSelector = episodeItemSelector
        self.matchEpisodeSortRegex = matchEpisodeSortRegex
        self.matchVideoRegex = matchVideoRegex
        self.userAgent = userAgent
        self.customHeaders = customHeaders
        self.videoHeaders = videoHeaders
        self.channelTiers = channelTiers
        self.searchUseOnlyFirstWord = searchUseOnlyFirstWord
        self.searchRemoveSpecial = searchRemoveSpecial
        self.tier = tier
        self.tags = tags
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let searchURL = try c.decode(String.self, forKey: .searchURLTemplate)
        let decodedBase = try c.decodeIfPresent(String.self, forKey: .baseURL) ?? ""
        self.searchURLTemplate = searchURL
        self.baseURL = decodedBase.isEmpty ? Self.inferBaseURL(from: searchURL) : decodedBase
        self.subjectFormat = try c.decodeIfPresent(String.self, forKey: .subjectFormat) ?? "a"
        self.subjectItemSelector = try c.decodeIfPresent(String.self, forKey: .subjectItemSelector) ?? "a"
        self.subjectNameSelector = try c.decodeIfPresent(String.self, forKey: .subjectNameSelector)
        self.subjectLinksSelector = try c.decodeIfPresent(String.self, forKey: .subjectLinksSelector)
        self.subjectLinkTemplate = try c.decodeIfPresent(String.self, forKey: .subjectLinkTemplate)
        self.subjectURLAttr = try c.decodeIfPresent(String.self, forKey: .subjectURLAttr) ?? "href"
        self.channelFormat = try c.decodeIfPresent(String.self, forKey: .channelFormat) ?? "no-channel"
        self.channelNameSelector = try c.decodeIfPresent(String.self, forKey: .channelNameSelector)
        self.matchChannelNameRegex = try c.decodeIfPresent(String.self, forKey: .matchChannelNameRegex)
        self.episodeListSelector = try c.decodeIfPresent(String.self, forKey: .episodeListSelector) ?? "a"
        self.episodeItemSelector = try c.decodeIfPresent(String.self, forKey: .episodeItemSelector) ?? "a"
        self.matchEpisodeSortRegex = try c.decodeIfPresent(String.self, forKey: .matchEpisodeSortRegex)
        self.matchVideoRegex = try c.decodeIfPresent(String.self, forKey: .matchVideoRegex) ?? #"(?i)\.(m3u8|mp4)(\?.*)?$"#
        self.userAgent = try c.decodeIfPresent(String.self, forKey: .userAgent)
        self.customHeaders = try c.decodeIfPresent([String: String].self, forKey: .customHeaders) ?? [:]
        self.videoHeaders = try c.decodeIfPresent([String: String].self, forKey: .videoHeaders) ?? [:]
        self.channelTiers = try c.decodeIfPresent([String: Int].self, forKey: .channelTiers) ?? [:]
        self.searchUseOnlyFirstWord = try c.decodeIfPresent(Bool.self, forKey: .searchUseOnlyFirstWord) ?? false
        self.searchRemoveSpecial = try c.decodeIfPresent(Bool.self, forKey: .searchRemoveSpecial) ?? false
        self.tier = try c.decodeIfPresent(Int.self, forKey: .tier) ?? 2
        self.tags = try c.decodeIfPresent([String].self, forKey: .tags) ?? []
    }

    public static func inferBaseURL(from urlTemplate: String) -> String {
        guard let url = URL(string: urlTemplate.replacingOccurrences(of: "{keyword}", with: "a")),
              let scheme = url.scheme, let host = url.host else {
            return ""
        }
        if let port = url.port {
            return "\(scheme)://\(host):\(port)"
        }
        return "\(scheme)://\(host)"
    }
}

/// HTML CSS-selector datasource powered by `SwiftSoup`.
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
        var keywords: [String] = []
        for name in query.subjectNames {
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            if !keywords.contains(trimmed) { keywords.append(trimmed) }
            let simplified = MediaTitleMatcher.toSimplified(trimmed)
            if !simplified.isEmpty && !keywords.contains(simplified) {
                keywords.append(simplified)
            }
        }

        var allMatches: [MediaMatch] = []
        var searched = Set<String>()
        var lastKeywordError: Error?
        var searchedSuccessfully = false
        var visitedSubjectURLs = Set<String>()
        var seenMediaIDs = Set<String>()

        for keyword in keywords {
            try Task.checkCancellation()
            let normalized = prepareSearchKeyword(keyword)
            guard !normalized.isEmpty, searched.insert(normalized).inserted else { continue }
            let subjects: [BrowsableSubject]
            do {
                subjects = try await searchSubjects(keyword: keyword)
                searchedSuccessfully = true
            } catch AniHTTPError.httpError(let status, let code, let preview) where [400, 404, 422].contains(status) {
                lastKeywordError = AniHTTPError.httpError(statusCode: status, errorCode: code, bodyPreview: preview)
                continue
            }
            let ranked = MediaTitleMatcher.rankSubjects(subjects, against: query.subjectNames, limit: 3)
            var foundEpisodeMatch = false

            for (candidate, matchKind) in ranked {
                guard visitedSubjectURLs.insert(candidate.url).inserted else { continue }
                try Task.checkCancellation()
                let items: [AniMediaItem]
                do { items = try await browseSubject(candidate) }
                catch let error as MediaRateLimit { throw error }
                catch { try Task.checkCancellation(); continue }
                guard !items.isEmpty else { continue }
                for item in items where seenMediaIDs.insert(item.mediaId).inserted {
                    allMatches.append(MediaMatch(media: item, kind: matchKind))
                    if item.episodeRange.matches(
                        episodeSort: query.episodeSort,
                        episodeEp: query.episodeEp,
                        splitSeasonOffset: query.splitSeasonOffset
                    ) {
                        foundEpisodeMatch = true
                    }
                }
                if foundEpisodeMatch && matchKind == .exact {
                    return allMatches
                }
            }
            if foundEpisodeMatch {
                return allMatches
            }
        }
        if !searchedSuccessfully, let lastKeywordError { throw lastKeywordError }
        return allMatches
    }

    public func searchSubjects(keyword: String) async throws -> [BrowsableSubject] {
        guard let page = try await fetchSearchPage(keyword: keyword) else { return [] }
        guard page.response.isSuccess else {
            throw AniHTTPError.httpError(statusCode: page.response.statusCode, errorCode: nil, bodyPreview: "")
        }
        if config.subjectFormat == "json-path-indexed" { return try parseSearchJSON(page.response.body) }
        guard let text = page.text else { return [] }
        return try parseSearchHTML(text)
    }

    public func browseSubject(_ subject: BrowsableSubject) async throws -> [AniMediaItem] {
        let page = try await fetchPage(at: subject.url)
        guard page.response.isSuccess, let html = page.text else { return [] }
        return try parseSubjectHTML(html, subjectName: subject.name, pageURL: page.response.finalURL ?? URL(string: subject.url))
    }

    /// Fetches a search response using the source's normal URL, headers and page handling.
    public func fetchSearchPage(keyword: String) async throws -> (url: String, response: AniHTTPResponse, text: String?)? {
        let prepared = prepareSearchKeyword(keyword)
        guard !prepared.isEmpty else { return nil }
        let encoded = prepared.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? prepared
        let urlString = config.searchURLTemplate.replacingOccurrences(of: "{keyword}", with: encoded)
        let page = try await fetchPage(at: urlString, detectsCaptcha: config.subjectFormat != "json-path-indexed")
        return (urlString, page.response, page.text)
    }

    /// Fetches a subject or search result page in the source's network context.
    public func fetchPage(at urlString: String, detectsCaptcha: Bool = true) async throws
        -> (response: AniHTTPResponse, text: String?)
    {
        guard let url = URL(string: urlString), let scheme = url.scheme?.lowercased(),
              ["http", "https"].contains(scheme), url.host != nil else {
            throw AniHTTPError.invalidURL(urlString)
        }
        try await MediaRequestLimits.shared.check(urlString)
        let headers = headersWithCookies(for: urlString)
        let response = try await httpClient.send(AniHTTPRequest(
            method: .get,
            pathOrURL: urlString,
            headers: headers,
            requiresAuth: false,
            useAniServerFailover: false,
            attachInstallID: false,
            userAgent: effectiveUserAgent,
            timeout: 10
        ))
        if response.statusCode == 429 {
            try await MediaRequestLimits.shared.reject(urlString, retryAfter: response.headerValue(for: "Retry-After"))
        }
        var text = String(data: response.body, encoding: .utf8)
        if response.isSuccess, detectsCaptcha, let html = text,
           WebCaptchaDetector.detect(pageURL: urlString, html: html) == .image,
           let unlocked = await MacCMSImageCaptchaSolver().attemptSolve(pageURL: url, headers: headers) {
            text = unlocked
        }
        return (response, text)
    }

    /// Parses JSON search responses for `json-path-indexed` subject configs.
    public func parseSearchJSON(_ data: Data) throws -> [BrowsableSubject] {
        guard let json = try? JSONSerialization.jsonObject(with: data),
              let namePath = config.subjectNameSelector,
              let linkPath = config.subjectLinksSelector else {
            return []
        }
        let names = JSONPathEvaluator.evaluate(path: namePath, in: json).compactMap(stringifyJSONValue)
        let links = JSONPathEvaluator.evaluate(path: linkPath, in: json).compactMap(stringifyJSONValue)
        let count = min(names.count, links.count)
        var results: [BrowsableSubject] = []
        for idx in 0..<count {
            let title = names[idx].trimmingCharacters(in: .whitespacesAndNewlines)
            let resolvedURL = applyLinkTemplateAndResolve(links[idx])
            guard !title.isEmpty, !resolvedURL.isEmpty else { continue }
            results.append(BrowsableSubject(
                id: "\(mediaSourceId)-\(idx)-\(resolvedURL)",
                mediaSourceId: mediaSourceId,
                name: title,
                url: resolvedURL,
                imageURL: nil
            ))
        }
        return results
    }

    /// Pure HTML parser for search results — directly unit-testable offline.
    public func parseSearchHTML(_ html: String) throws -> [BrowsableSubject] {
        if config.subjectFormat == "json-path-indexed", let data = html.data(using: .utf8) {
            return try parseSearchJSON(data)
        }
        let doc = try SwiftSoup.parse(html, effectiveBaseURL)
        var results: [BrowsableSubject] = []

        if config.subjectFormat == "indexed",
           let nameSel = config.subjectNameSelector,
           let linkSel = config.subjectLinksSelector {
            let names = try doc.select(nameSel).array()
            let links = try doc.select(linkSel).array()
            let count = min(names.count, links.count)
            for idx in 0..<count {
                let title = try names[idx].text().trimmingCharacters(in: .whitespacesAndNewlines)
                let rawHref = try links[idx].attr(config.subjectURLAttr)
                let resolvedURL = applyLinkTemplateAndResolve(rawHref)
                guard !title.isEmpty, !resolvedURL.isEmpty else { continue }
                results.append(BrowsableSubject(
                    id: "\(mediaSourceId)-\(idx)-\(resolvedURL)",
                    mediaSourceId: mediaSourceId,
                    name: title,
                    url: resolvedURL,
                    imageURL: nil
                ))
            }
            return results
        }

        let nodes = try doc.select(config.subjectItemSelector)
        for (idx, element) in nodes.array().enumerated() {
            let linkEl = element.tagName() == "a" ? element : (try? element.select("a").first()) ?? element
            let rawHref = try linkEl.attr(config.subjectURLAttr)
            let resolvedURL = applyLinkTemplateAndResolve(rawHref)
            guard !resolvedURL.isEmpty else { continue }

            let title: String
            if let nameSel = config.subjectNameSelector, let nameEl = try? element.select(nameSel).first() {
                title = try nameEl.text().trimmingCharacters(in: .whitespacesAndNewlines)
            } else {
                let attrTitle = (try? linkEl.attr("title"))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let text = (try? linkEl.text())?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                title = attrTitle.isEmpty ? text : attrTitle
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
    public func parseSubjectHTML(_ html: String, subjectName: String, pageURL: URL? = nil) throws -> [AniMediaItem] {
        let doc = try SwiftSoup.parse(html, pageURL?.absoluteString ?? effectiveBaseURL)
        var items: [AniMediaItem] = []

        if config.channelFormat == "no-channel" {
            let epNodes = try doc.select(config.episodeListSelector).array()
            for epEl in epNodes {
                let linkEl = epEl.tagName() == "a" ? epEl : (try? epEl.select(config.episodeItemSelector).first()) ?? epEl
                let epTitle = try linkEl.text().trimmingCharacters(in: .whitespacesAndNewlines)
                let href = resolveURL(try linkEl.attr("href"), relativeTo: pageURL)
                guard !epTitle.isEmpty, !href.isEmpty else { continue }
                items.append(makeMediaItem(subjectName: subjectName, channelName: displayName, epTitle: epTitle, href: href, tier: config.tier))
            }
            return items
        }

        if config.channelFormat == "flattened" {
            let channelNames: [String]
            if let chSel = config.channelNameSelector, !chSel.isEmpty {
                channelNames = try doc.select(chSel).array().map {
                    cleanChannelName(try $0.text())
                }
            } else {
                channelNames = []
            }
            let lists = try doc.select(config.episodeListSelector).array()
            if lists.count > 1 || (lists.count == 1 && ((try? lists[0].select(config.episodeItemSelector).array().count) ?? 0) > 1) {
                for (listIndex, listEl) in lists.enumerated() {
                    let channelName = listIndex < channelNames.count && !channelNames[listIndex].isEmpty
                        ? channelNames[listIndex]
                        : (channelNames.first ?? displayName)
                    let effectiveTier = config.channelTiers[channelName] ?? config.tier
                    let epNodes = try listEl.select(config.episodeItemSelector).array()
                    if epNodes.isEmpty && listEl.tagName() == "a" {
                        let epTitle = try listEl.text().trimmingCharacters(in: .whitespacesAndNewlines)
                        let href = resolveURL(try listEl.attr("href"), relativeTo: pageURL)
                        if !epTitle.isEmpty, !href.isEmpty {
                            items.append(makeMediaItem(subjectName: subjectName, channelName: channelName, epTitle: epTitle, href: href, tier: effectiveTier))
                        }
                    } else {
                        for epEl in epNodes {
                            let epTitle = try epEl.text().trimmingCharacters(in: .whitespacesAndNewlines)
                            let href = resolveURL(try epEl.attr("href"), relativeTo: pageURL)
                            guard !epTitle.isEmpty, !href.isEmpty else { continue }
                            items.append(makeMediaItem(subjectName: subjectName, channelName: channelName, epTitle: epTitle, href: href, tier: effectiveTier))
                        }
                    }
                }
            } else {
                let flatNodes = try doc.select(config.episodeListSelector).array()
                let channelName = channelNames.first(where: { !$0.isEmpty }) ?? displayName
                let effectiveTier = config.channelTiers[channelName] ?? config.tier
                for epEl in flatNodes {
                    let linkEl = epEl.tagName() == "a" ? epEl : (try? epEl.select(config.episodeItemSelector).first()) ?? epEl
                    let epTitle = try linkEl.text().trimmingCharacters(in: .whitespacesAndNewlines)
                    let href = resolveURL(try linkEl.attr("href"), relativeTo: pageURL)
                    guard !epTitle.isEmpty, !href.isEmpty else { continue }
                    items.append(makeMediaItem(subjectName: subjectName, channelName: channelName, epTitle: epTitle, href: href, tier: effectiveTier))
                }
            }
            return items
        }

        let channelNames: [String]
        if let chSel = config.channelNameSelector, !chSel.isEmpty {
            channelNames = try doc.select(chSel).array().map {
                cleanChannelName(try $0.text())
            }
        } else {
            channelNames = []
        }

        let lists = try doc.select(config.episodeListSelector).array()
        for (listIndex, listEl) in lists.enumerated() {
            let channelName = listIndex < channelNames.count && !channelNames[listIndex].isEmpty
                ? channelNames[listIndex]
                : "线路 \(listIndex + 1)"
            let effectiveTier = config.channelTiers[channelName] ?? config.tier
            let epNodes = try listEl.select(config.episodeItemSelector).array()

            for epEl in epNodes {
                let epTitle = try epEl.text().trimmingCharacters(in: .whitespacesAndNewlines)
                let href = resolveURL(try epEl.attr("href"), relativeTo: pageURL)
                guard !epTitle.isEmpty, !href.isEmpty else { continue }
                items.append(makeMediaItem(subjectName: subjectName, channelName: channelName, epTitle: epTitle, href: href, tier: effectiveTier))
            }
        }
        return items
    }

    private func cleanChannelName(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        if let pattern = config.matchChannelNameRegex, !pattern.isEmpty,
           let regex = try? NSRegularExpression(pattern: pattern, options: []) {
            let fullRange = NSRange(trimmed.startIndex..<trimmed.endIndex, in: trimmed)
            if let match = regex.firstMatch(in: trimmed, options: [], range: fullRange) {
                let namedRange = match.range(withName: "ch")
                if namedRange.location != NSNotFound, let r = Range(namedRange, in: trimmed) {
                    let extracted = String(trimmed[r]).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !extracted.isEmpty { return extracted }
                }
                if match.numberOfRanges > 1 {
                    let g1 = match.range(at: 1)
                    if g1.location != NSNotFound, let r = Range(g1, in: trimmed) {
                        let extracted = String(trimmed[r]).trimmingCharacters(in: .whitespacesAndNewlines)
                        if !extracted.isEmpty { return extracted }
                    }
                }
            }
        }
        let filteredScalars = trimmed.unicodeScalars.filter { scalar in
            !(0xE000...0xF8FF).contains(scalar.value)
        }
        return String(String.UnicodeScalarView(filteredScalars)).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Parses an episode label with the same numbering rules used by the source.
    public func parseEpisodeRange(from epTitle: String) -> EpisodeRange {
        if let pattern = config.matchEpisodeSortRegex, !pattern.isEmpty,
           let regex = try? NSRegularExpression(pattern: pattern, options: []) {
            let fullRange = NSRange(epTitle.startIndex..<epTitle.endIndex, in: epTitle)
            if let match = regex.firstMatch(in: epTitle, options: [], range: fullRange) {
                let namedRange = match.range(withName: "ep")
                if namedRange.location != NSNotFound, let r = Range(namedRange, in: epTitle) {
                    let extracted = String(epTitle[r]).trimmingCharacters(in: .whitespacesAndNewlines)
                    let parsed = EpisodeRange.parse(fromEpisodeName: extracted)
                    if parsed != .unknown { return parsed }
                }
                if match.numberOfRanges > 1 {
                    let g1 = match.range(at: 1)
                    if g1.location != NSNotFound, let r = Range(g1, in: epTitle) {
                        let extracted = String(epTitle[r]).trimmingCharacters(in: .whitespacesAndNewlines)
                        let parsed = EpisodeRange.parse(fromEpisodeName: extracted)
                        if parsed != .unknown { return parsed }
                    }
                }
            }
        }
        return EpisodeRange.parse(fromEpisodeName: epTitle)
    }

    private func prepareSearchKeyword(_ keyword: String) -> String {
        var text = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        if config.searchRemoveSpecial {
            let stripped = text.unicodeScalars.filter { scalar in
                !CharacterSet.punctuationCharacters.contains(scalar)
                    && !CharacterSet.symbols.contains(scalar)
            }
            let cleaned = String(String.UnicodeScalarView(stripped)).trimmingCharacters(in: .whitespacesAndNewlines)
            if !cleaned.isEmpty { text = cleaned }
        }
        if config.searchUseOnlyFirstWord {
            if let first = text.split(whereSeparator: \.isWhitespace).first, !first.isEmpty {
                text = String(first)
            }
        }
        return text
    }

    private func stringifyJSONValue(_ value: Any) -> String? {
        if let str = value as? String { return str }
        if let num = value as? NSNumber { return num.stringValue }
        return nil
    }

    private func makeMediaItem(
        subjectName: String,
        channelName: String,
        epTitle: String,
        href: String,
        tier: Int
    ) -> AniMediaItem {
        let direct = WebVideoURLMatcher(pattern: config.matchVideoRegex).extractURL(from: href)
        let mergedHeaders = requestHeaders.merging(config.videoHeaders) { _, new in new }
        let location: ResourceLocation
        if let direct, let address = URL(string: direct, relativeTo: URL(string: href))?.absoluteURL,
           let scheme = address.scheme?.lowercased(), ["http", "https"].contains(scheme), address.host != nil {
            location = .httpStreaming(url: address.absoluteString, headers: mergedHeaders)
        } else {
            location = .webVideo(url: href, headers: mergedHeaders)
        }

        return AniMediaItem(
            mediaId: "\(mediaSourceId):\(channelName):\(href)",
            mediaSourceId: mediaSourceId,
            originalTitle: "\(subjectName) - \(epTitle)",
            download: location,
            episodeRange: parseEpisodeRange(from: epTitle),
            properties: MediaProperties(
                subjectName: subjectName,
                episodeName: epTitle,
                alliance: channelName
            ),
            location: .online,
            kind: .web,
            tier: tier,
            tags: Set(config.tags)
        )
    }

    private var effectiveBaseURL: String {
        config.baseURL.isEmpty ? SelectorMediaSourceConfig.inferBaseURL(from: config.searchURLTemplate) : config.baseURL
    }

    private var effectiveUserAgent: HTTPUserAgentMode {
        if let ua = config.userAgent, !ua.isEmpty {
            return .ani(ua)
        }
        return .browser
    }

    private var requestHeaders: [String: String] {
        var headers = config.customHeaders
        if let ua = config.userAgent, !ua.isEmpty, headers["User-Agent"] == nil {
            headers["User-Agent"] = ua
        }
        return headers
    }

    private func headersWithCookies(for urlString: String) -> [String: String] {
        var headers = requestHeaders
        if headers["Cookie"] == nil,
           let url = URL(string: urlString),
           let cookies = HTTPCookieStorage.shared.cookies(for: url),
           !cookies.isEmpty {
            let cookieFields = HTTPCookie.requestHeaderFields(with: cookies)
            for (k, v) in cookieFields where headers[k] == nil {
                headers[k] = v
            }
        }
        return headers
    }

    private func applyLinkTemplateAndResolve(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        if let template = config.subjectLinkTemplate, !template.isEmpty {
            return resolveURL(template.replacingOccurrences(of: "{value}", with: trimmed))
        }
        return resolveURL(trimmed)
    }

    private func resolveURL(_ raw: String, relativeTo pageURL: URL? = nil) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        if trimmed.hasPrefix("http://") || trimmed.hasPrefix("https://") {
            return trimmed
        }
        guard let base = pageURL ?? URL(string: effectiveBaseURL) else { return trimmed }
        return URL(string: trimmed, relativeTo: base)?.absoluteString ?? trimmed
    }
}

extension SelectorMediaSource {
    /// Validates the fields used by the Swift selector engine without fetching a page.
    public func configurationIssues() -> [String] {
        var issues: [String] = []
        let sampleURL = config.searchURLTemplate.replacingOccurrences(of: "{keyword}", with: "animeko")
        if let url = URL(string: sampleURL), let host = url.host, !host.isEmpty,
           let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme) {
            if !config.searchURLTemplate.contains("{keyword}") {
                issues.append("searchURLTemplate 缺少 {keyword}")
            }
        } else {
            issues.append("searchURLTemplate 必须是 HTTP 或 HTTPS 地址")
        }
        if !["a", "indexed", "json-path-indexed"].contains(config.subjectFormat) {
            issues.append("不支持的 subjectFormat：\(config.subjectFormat)")
        }
        if !["no-channel", "index-grouped", "flattened"].contains(config.channelFormat) {
            issues.append("不支持的 channelFormat：\(config.channelFormat)")
        }

        var css: [(String, String)] = [
            ("episodeListSelector", config.episodeListSelector), ("episodeItemSelector", config.episodeItemSelector),
        ]
        if let channel = config.channelNameSelector { css.append(("channelNameSelector", channel)) }
        switch config.subjectFormat {
        case "json-path-indexed":
            let pathPattern = #"^\$?(?:\.{1,2})?(?:[\w-]+|\*|\[(?:\*|\d+|['"][^'"\[\]]+['"](?:\s*,\s*['"][^'"\[\]]+['"])*)\])(?:(?:\.{1,2})(?:[\w-]+|\*)|\[(?:\*|\d+|['"][^'"\[\]]+['"](?:\s*,\s*['"][^'"\[\]]+['"])*)\])*$"#
            for (field, path) in [("subjectNameSelector", config.subjectNameSelector),
                                  ("subjectLinksSelector", config.subjectLinksSelector)] {
                if let path, path.range(of: pathPattern, options: .regularExpression) != nil { continue }
                issues.append("\(field) 不是 Swift 引擎支持的 JSONPath")
            }
        case "indexed":
            css.append(("subjectNameSelector", config.subjectNameSelector ?? ""))
            css.append(("subjectLinksSelector", config.subjectLinksSelector ?? ""))
        default:
            css.append(("subjectItemSelector", config.subjectItemSelector))
        }
        if let doc = try? SwiftSoup.parse("") {
            for (field, selector) in css {
                do {
                    _ = try doc.select(selector)
                } catch {
                    issues.append("\(field) 不是有效的 CSS 选择器")
                }
            }
        }
        let patterns = [("matchVideoRegex", Optional(config.matchVideoRegex)),
                        ("matchEpisodeSortRegex", config.matchEpisodeSortRegex),
                        ("matchChannelNameRegex", config.matchChannelNameRegex)]
        for (field, pattern) in patterns {
            guard let pattern else { continue }
            if pattern.isEmpty || (try? NSRegularExpression(pattern: pattern)) == nil {
                issues.append("\(field) 不是有效的正则表达式")
            }
        }
        return issues
    }
}
