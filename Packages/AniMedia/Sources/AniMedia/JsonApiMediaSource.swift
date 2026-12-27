import AniCore
import Foundation

/// Lightweight native Swift JSONPath evaluator supporting `$.a.b[0]`, `[*]` wildcards,
/// union keys `$[*]['url','link']`, and `..key` recursive descent.
public enum JSONPathEvaluator {
    public static func evaluate(path: String, in root: Any) -> [Any] {
        var trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("$") {
            trimmed.removeFirst()
        }
        if trimmed.hasPrefix(".") && !trimmed.hasPrefix("..") {
            trimmed.removeFirst()
        }
        let tokens = tokenize(trimmed)
        var current: [Any] = [root]

        for token in tokens {
            var next: [Any] = []
            switch token {
            case .property(let key):
                for node in current {
                    if let dict = node as? [String: Any], let value = dict[key] {
                        next.append(value)
                    }
                }
            case .unionProperties(let keys):
                for node in current {
                    if let dict = node as? [String: Any] {
                        for key in keys {
                            if let value = dict[key] {
                                next.append(value)
                            }
                        }
                    }
                }
            case .wildcard:
                for node in current {
                    if let array = node as? [Any] {
                        next.append(contentsOf: array)
                    } else if let dict = node as? [String: Any] {
                        next.append(contentsOf: dict.values)
                    }
                }
            case .index(let idx):
                for node in current {
                    if let array = node as? [Any], array.indices.contains(idx) {
                        next.append(array[idx])
                    }
                }
            case .recursive(let key):
                for node in current {
                    collectRecursive(node: node, key: key, into: &next)
                }
            }
            current = next
            if current.isEmpty { break }
        }
        return current
    }

    public static func evaluateString(path: String, in root: Any) -> String? {
        guard let first = evaluate(path: path, in: root).first else { return nil }
        if let str = first as? String { return str }
        if let num = first as? NSNumber { return num.stringValue }
        return nil
    }

    private enum Token {
        case property(String)
        case unionProperties([String])
        case index(Int)
        case wildcard
        case recursive(String)
    }

    private static func tokenize(_ path: String) -> [Token] {
        var tokens: [Token] = []
        let chars = Array(path)
        var i = 0
        while i < chars.count {
            if chars[i] == "." {
                if i + 1 < chars.count && chars[i + 1] == "." {
                    i += 2
                    let start = i
                    while i < chars.count && chars[i] != "." && chars[i] != "[" { i += 1 }
                    if i > start {
                        tokens.append(.recursive(String(chars[start..<i])))
                    }
                } else {
                    i += 1
                }
            } else if chars[i] == "[" {
                i += 1
                let start = i
                while i < chars.count && chars[i] != "]" { i += 1 }
                let inside = String(chars[start..<i]).trimmingCharacters(in: .whitespacesAndNewlines)
                if i < chars.count && chars[i] == "]" { i += 1 }
                if inside == "*" {
                    tokens.append(.wildcard)
                } else if let idx = Int(inside) {
                    tokens.append(.index(idx))
                } else if inside.contains(",") {
                    let parts = inside
                        .split(separator: ",")
                        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "\"'")) }
                        .filter { !$0.isEmpty }
                    if !parts.isEmpty { tokens.append(.unionProperties(parts)) }
                } else {
                    let unquoted = inside.trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
                    if !unquoted.isEmpty { tokens.append(.property(unquoted)) }
                }
            } else {
                let start = i
                while i < chars.count && chars[i] != "." && chars[i] != "[" { i += 1 }
                let seg = String(chars[start..<i])
                if seg == "*" {
                    tokens.append(.wildcard)
                } else if !seg.isEmpty {
                    tokens.append(.property(seg))
                }
            }
        }
        return tokens
    }

    private static func collectRecursive(node: Any, key: String, into results: inout [Any]) {
        if let dict = node as? [String: Any] {
            if let match = dict[key] {
                results.append(match)
            }
            for value in dict.values {
                collectRecursive(node: value, key: key, into: &results)
            }
        } else if let array = node as? [Any] {
            for item in array {
                collectRecursive(node: item, key: key, into: &results)
            }
        }
    }
}

/// Configuration for a 3-stage JSON API media source (`search` -> `subject` -> `play`),
/// supporting both `GET` and `POST` JSON bodies, grouped channels, and candidate stream resolution.
public struct JsonApiMediaSourceConfig: Codable, Equatable, Sendable {
    public var searchURLTemplate: String
    public var searchMethod: String
    public var searchBodyTemplate: String?
    public var searchItemsPath: String
    public var subjectIDPath: String
    public var subjectNamePath: String
    public var subjectURLTemplate: String
    public var subjectMethod: String
    public var subjectBodyTemplate: String?
    public var channelFormat: String // "flat" or "grouped"
    public var channelsPath: String?
    public var channelNamePath: String?
    public var episodeItemsPath: String
    public var episodeNamePath: String
    public var episodeSortPath: String?
    public var episodePlayURLPath: String
    public var playResolveURLTemplate: String?
    public var playMethod: String
    public var playBodyTemplate: String?
    public var playResolvedStreamPath: String?
    public var playCandidatesPath: String?
    public var playCandidateChannelPath: String?
    public var playReferer: String?
    public var searchPageSize: Int
    public var userAgent: String?
    public var headers: [String: String]
    public var tier: Int
    public var tags: [String]

    public init(
        searchURLTemplate: String,
        searchMethod: String = "GET",
        searchBodyTemplate: String? = nil,
        searchItemsPath: String,
        subjectIDPath: String = "$.id",
        subjectNamePath: String = "$.name",
        subjectURLTemplate: String,
        subjectMethod: String = "GET",
        subjectBodyTemplate: String? = nil,
        channelFormat: String = "flat",
        channelsPath: String? = nil,
        channelNamePath: String? = nil,
        episodeItemsPath: String,
        episodeNamePath: String = "$.name",
        episodeSortPath: String? = nil,
        episodePlayURLPath: String = "$.url",
        playResolveURLTemplate: String? = nil,
        playMethod: String = "GET",
        playBodyTemplate: String? = nil,
        playResolvedStreamPath: String? = nil,
        playCandidatesPath: String? = nil,
        playCandidateChannelPath: String? = nil,
        playReferer: String? = nil,
        searchPageSize: Int = 20,
        userAgent: String? = nil,
        headers: [String: String] = [:],
        tier: Int = 1,
        tags: [String] = []
    ) {
        self.searchURLTemplate = searchURLTemplate
        self.searchMethod = searchMethod
        self.searchBodyTemplate = searchBodyTemplate
        self.searchItemsPath = searchItemsPath
        self.subjectIDPath = subjectIDPath
        self.subjectNamePath = subjectNamePath
        self.subjectURLTemplate = subjectURLTemplate
        self.subjectMethod = subjectMethod
        self.subjectBodyTemplate = subjectBodyTemplate
        self.channelFormat = channelFormat
        self.channelsPath = channelsPath
        self.channelNamePath = channelNamePath
        self.episodeItemsPath = episodeItemsPath
        self.episodeNamePath = episodeNamePath
        self.episodeSortPath = episodeSortPath
        self.episodePlayURLPath = episodePlayURLPath
        self.playResolveURLTemplate = playResolveURLTemplate
        self.playMethod = playMethod
        self.playBodyTemplate = playBodyTemplate
        self.playResolvedStreamPath = playResolvedStreamPath
        self.playCandidatesPath = playCandidatesPath
        self.playCandidateChannelPath = playCandidateChannelPath
        self.playReferer = playReferer
        self.searchPageSize = searchPageSize
        self.userAgent = userAgent
        self.headers = headers
        self.tier = tier
        self.tags = tags
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.searchURLTemplate = try c.decode(String.self, forKey: .searchURLTemplate)
        self.searchMethod = try c.decodeIfPresent(String.self, forKey: .searchMethod) ?? "GET"
        self.searchBodyTemplate = try c.decodeIfPresent(String.self, forKey: .searchBodyTemplate)
        self.searchItemsPath = try c.decode(String.self, forKey: .searchItemsPath)
        self.subjectIDPath = try c.decodeIfPresent(String.self, forKey: .subjectIDPath) ?? "$.id"
        self.subjectNamePath = try c.decodeIfPresent(String.self, forKey: .subjectNamePath) ?? "$.name"
        self.subjectURLTemplate = try c.decode(String.self, forKey: .subjectURLTemplate)
        self.subjectMethod = try c.decodeIfPresent(String.self, forKey: .subjectMethod) ?? "GET"
        self.subjectBodyTemplate = try c.decodeIfPresent(String.self, forKey: .subjectBodyTemplate)
        self.channelFormat = try c.decodeIfPresent(String.self, forKey: .channelFormat) ?? "flat"
        self.channelsPath = try c.decodeIfPresent(String.self, forKey: .channelsPath)
        self.channelNamePath = try c.decodeIfPresent(String.self, forKey: .channelNamePath)
        self.episodeItemsPath = try c.decode(String.self, forKey: .episodeItemsPath)
        self.episodeNamePath = try c.decodeIfPresent(String.self, forKey: .episodeNamePath) ?? "$.name"
        self.episodeSortPath = try c.decodeIfPresent(String.self, forKey: .episodeSortPath)
        self.episodePlayURLPath = try c.decodeIfPresent(String.self, forKey: .episodePlayURLPath) ?? "$.url"
        self.playResolveURLTemplate = try c.decodeIfPresent(String.self, forKey: .playResolveURLTemplate)
        self.playMethod = try c.decodeIfPresent(String.self, forKey: .playMethod) ?? "GET"
        self.playBodyTemplate = try c.decodeIfPresent(String.self, forKey: .playBodyTemplate)
        self.playResolvedStreamPath = try c.decodeIfPresent(String.self, forKey: .playResolvedStreamPath)
        self.playCandidatesPath = try c.decodeIfPresent(String.self, forKey: .playCandidatesPath)
        self.playCandidateChannelPath = try c.decodeIfPresent(String.self, forKey: .playCandidateChannelPath)
        self.playReferer = try c.decodeIfPresent(String.self, forKey: .playReferer)
        self.searchPageSize = try c.decodeIfPresent(Int.self, forKey: .searchPageSize) ?? 20
        self.userAgent = try c.decodeIfPresent(String.self, forKey: .userAgent)
        self.headers = try c.decodeIfPresent([String: String].self, forKey: .headers) ?? [:]
        self.tier = try c.decodeIfPresent(Int.self, forKey: .tier) ?? 1
        self.tags = try c.decodeIfPresent([String].self, forKey: .tags) ?? []
    }
}

/// 3-stage JSONPath API media source with 60-second in-memory play URL resolution cache.
public actor JsonApiMediaSource: MediaSource {
    public let mediaSourceId: String
    public let displayName: String
    public let kind: MediaSourceKind = .web
    public let supportsBrowsing: Bool = true
    public let config: JsonApiMediaSourceConfig
    private let httpClient: AniHTTPClient
    private var playCache: [String: (url: String, expiresAt: Date)] = [:]
    private var inFlightPlayResolutions: [String: Task<String, Error>] = [:]
    private var rateLimitedUntil: Date?

    public nonisolated var tier: Int { config.tier }
    public nonisolated var tags: Set<String> { Set(config.tags) }

    public init(
        mediaSourceId: String,
        displayName: String,
        config: JsonApiMediaSourceConfig,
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
        var visitedSubjectIDs = Set<String>()
        var seenMediaIDs = Set<String>()

        for keyword in keywords {
            let subjects = try await searchSubjects(keyword: keyword)
            let ranked = MediaTitleMatcher.rankSubjects(subjects, against: query.subjectNames, limit: 3)
            var foundEpisodeMatch = false

            for (candidate, matchKind) in ranked {
                guard visitedSubjectIDs.insert(candidate.id).inserted else { continue }
                let items = (try? await browseSubject(candidate)) ?? []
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
        return allMatches
    }

    public func searchSubjects(keyword: String) async throws -> [BrowsableSubject] {
        let encoded = keyword.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? keyword
        let pageSizeStr = String(max(1, config.searchPageSize))
        let url = substituteTemplate(config.searchURLTemplate, values: ["keyword": encoded, "page": "1", "pageSize": pageSizeStr])
        let body = config.searchBodyTemplate.map {
            substituteJSONTemplate($0, values: ["keyword": keyword, "page": "1", "pageSize": pageSizeStr])
        }
        let json = try await fetchJSONObject(url: url, method: config.searchMethod, bodyString: body)
        let nodes = JSONPathEvaluator.evaluate(path: config.searchItemsPath, in: json)
        return nodes.compactMap { node in
            guard let id = JSONPathEvaluator.evaluateString(path: config.subjectIDPath, in: node),
                  let name = JSONPathEvaluator.evaluateString(path: config.subjectNamePath, in: node) else {
                return nil
            }
            let detailURL = substituteTemplate(config.subjectURLTemplate, values: ["id": id, "subjectId": id])
            return BrowsableSubject(id: id, mediaSourceId: mediaSourceId, name: name, url: detailURL, imageURL: nil)
        }
    }

    public func browseSubject(_ subject: BrowsableSubject) async throws -> [AniMediaItem] {
        let body = config.subjectBodyTemplate.map {
            substituteJSONTemplate($0, values: ["id": subject.id, "subjectId": subject.id])
        }
        let json = try await fetchJSONObject(url: subject.url, method: config.subjectMethod, bodyString: body)

        if config.channelFormat == "grouped", let channelsPath = config.channelsPath {
            let channels = JSONPathEvaluator.evaluate(path: channelsPath, in: json)
            var out: [AniMediaItem] = []
            for (idx, chNode) in channels.enumerated() {
                let chName = config.channelNamePath.flatMap { JSONPathEvaluator.evaluateString(path: $0, in: chNode) }
                    ?? "\(displayName) \(idx + 1)"
                let epNodes = JSONPathEvaluator.evaluate(path: config.episodeItemsPath, in: chNode)
                out.append(contentsOf: epNodes.compactMap {
                    makeEpisodeItem(node: $0, subject: subject, channelName: chName)
                })
            }
            return out
        }

        let nodes = JSONPathEvaluator.evaluate(path: config.episodeItemsPath, in: json)
        return nodes.compactMap { makeEpisodeItem(node: $0, subject: subject, channelName: displayName) }
    }

    private func makeEpisodeItem(node: Any, subject: BrowsableSubject, channelName: String) -> AniMediaItem? {
        let epName = JSONPathEvaluator.evaluateString(path: config.episodeNamePath, in: node)
            ?? config.episodeSortPath.flatMap { JSONPathEvaluator.evaluateString(path: $0, in: node) }
        guard let epName, !epName.isEmpty,
              let rawURL = JSONPathEvaluator.evaluateString(path: config.episodePlayURLPath, in: node),
              !rawURL.isEmpty else {
            return nil
        }

        var mergedHeaders = config.headers
        if let referer = config.playReferer, !referer.isEmpty, mergedHeaders["Referer"] == nil {
            mergedHeaders["Referer"] = referer
        }

        let location: ResourceLocation
        if config.playResolveURLTemplate != nil {
            location = .webVideo(
                url: rawURL,
                headers: mergedHeaders,
                apiParameters: ["ep": rawURL, "channel": channelName, "subjectId": subject.id]
            )
        } else {
            location = .httpStreaming(url: rawURL, headers: mergedHeaders)
        }

        let sortHint = config.episodeSortPath.flatMap { JSONPathEvaluator.evaluateString(path: $0, in: node) } ?? epName
        return AniMediaItem(
            mediaId: "\(mediaSourceId):\(subject.id):\(channelName):\(rawURL)",
            mediaSourceId: mediaSourceId,
            originalTitle: "\(subject.name) - \(epName)",
            download: location,
            episodeRange: EpisodeRange.parse(fromEpisodeName: sortHint),
            properties: MediaProperties(subjectName: subject.name, episodeName: epName, alliance: channelName),
            location: .online,
            kind: .web,
            tier: config.tier,
            tags: Set(config.tags)
        )
    }

    /// Resolves short-lived stream URLs on demand with a 60-second TTL cache and single-flight deduplication.
    public func resolvePlayURL(token: String, preferredChannel: String? = nil) async throws -> String {
        let cacheKey = "\(token)::\(preferredChannel ?? "")"
        let now = Date()
        if let cached = playCache[cacheKey], cached.expiresAt > now {
            return cached.url
        }
        guard config.playResolveURLTemplate != nil else {
            return token
        }
        if let existingTask = inFlightPlayResolutions[cacheKey] {
            return try await existingTask.value
        }

        let task = Task<String, Error> {
            try await self.performResolvePlayURL(token: token, preferredChannel: preferredChannel, cacheKey: cacheKey)
        }
        inFlightPlayResolutions[cacheKey] = task
        defer { inFlightPlayResolutions[cacheKey] = nil }
        return try await task.value
    }

    private func performResolvePlayURL(token: String, preferredChannel: String?, cacheKey: String) async throws -> String {
        guard let template = config.playResolveURLTemplate else {
            return token
        }
        let now = Date()
        let encoded = token.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? token
        let url = substituteTemplate(template, values: ["id": encoded, "ep": encoded, "episodeId": encoded])
        let body = config.playBodyTemplate.map {
            substituteJSONTemplate($0, values: ["id": token, "ep": token, "episodeId": token])
        }
        let json = try await fetchJSONObject(url: url, method: config.playMethod, bodyString: body)

        if let candidatesPath = config.playCandidatesPath,
           !candidatesPath.isEmpty,
           let streamPath = config.playResolvedStreamPath,
           !streamPath.isEmpty {
            let candidates = JSONPathEvaluator.evaluate(path: candidatesPath, in: json)
            if let preferredChannel, let chPath = config.playCandidateChannelPath, !chPath.isEmpty {
                for candidate in candidates {
                    if let ch = JSONPathEvaluator.evaluateString(path: chPath, in: candidate),
                       ch.localizedCaseInsensitiveContains(preferredChannel),
                       let matched = JSONPathEvaluator.evaluateString(path: streamPath, in: candidate),
                       !matched.isEmpty {
                        playCache[cacheKey] = (matched, now.addingTimeInterval(60))
                        return matched
                    }
                }
            }
            for candidate in candidates {
                if let resolved = JSONPathEvaluator.evaluateString(path: streamPath, in: candidate),
                   !resolved.isEmpty {
                    playCache[cacheKey] = (resolved, now.addingTimeInterval(60))
                    return resolved
                }
            }
        }

        if let streamPath = config.playResolvedStreamPath,
           let streamURL = JSONPathEvaluator.evaluateString(path: streamPath, in: json),
           !streamURL.isEmpty {
            playCache[cacheKey] = (streamURL, now.addingTimeInterval(60))
            return streamURL
        }

        throw AniHTTPError.decodingFailed("Missing resolved stream URL")
    }

    private func fetchJSONObject(url: String, method: String, bodyString: String?) async throws -> Any {
        let httpMethod = HTTPMethod(rawValue: method.uppercased()) ?? .get
        var reqHeaders = config.headers.merging(["Accept": "application/json"]) { a, _ in a }
        let bodyData: Data?
        if let bodyString, !bodyString.isEmpty {
            bodyData = bodyString.data(using: .utf8)
            if reqHeaders["Content-Type"] == nil {
                reqHeaders["Content-Type"] = "application/json"
            }
        } else {
            bodyData = nil
        }

        let uaMode: HTTPUserAgentMode = if let ua = config.userAgent, !ua.isEmpty {
            .ani(ua)
        } else {
            .browser
        }

        let maxRateLimitRetries = 2
        var lastRetryAfterSeconds: Double?

        for attempt in 0...maxRateLimitRetries {
            try Task.checkCancellation()
            if let until = rateLimitedUntil {
                let remaining = until.timeIntervalSinceNow
                if remaining > 0.05 {
                    let wait = min(remaining, 15.0)
                    try await Task.sleep(for: .milliseconds(Int(wait * 1000)))
                    try Task.checkCancellation()
                }
            }

            let response = try await httpClient.send(AniHTTPRequest(
                method: httpMethod,
                pathOrURL: url,
                headers: reqHeaders,
                body: bodyData,
                requiresAuth: false,
                useAniServerFailover: false,
                attachInstallID: false,
                userAgent: uaMode
            ))

            if response.isSuccess {
                rateLimitedUntil = nil
                return try JSONSerialization.jsonObject(with: response.body)
            }

            if response.statusCode == 429 {
                let delay = computeRateLimitDelay(
                    retryAfterHeader: response.headerValue(for: "Retry-After"),
                    attempt: attempt
                )
                lastRetryAfterSeconds = delay
                rateLimitedUntil = Date().addingTimeInterval(delay)
                if attempt < maxRateLimitRetries {
                    try await Task.sleep(for: .milliseconds(Int(delay * 1000)))
                    continue
                }
                let hint = "限流退避 \(Int(ceil(delay)))s"
                throw AniHTTPError.httpError(statusCode: 429, errorCode: "RATE_LIMITED", bodyPreview: hint)
            }

            let preview = String(data: response.body.prefix(120), encoding: .utf8) ?? ""
            throw AniHTTPError.httpError(statusCode: response.statusCode, errorCode: nil, bodyPreview: preview)
        }

        let fallbackHint = lastRetryAfterSeconds.map { "限流退避 \(Int(ceil($0)))s" } ?? ""
        throw AniHTTPError.httpError(statusCode: 429, errorCode: "RATE_LIMITED", bodyPreview: fallbackHint)
    }

    private func computeRateLimitDelay(retryAfterHeader: String?, attempt: Int) -> Double {
        if let raw = retryAfterHeader?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty {
            if let secs = Double(raw), secs.isFinite, secs > 0 {
                return min(max(secs, 0.5), 15.0)
            }
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "EEE',' dd MMM yyyy HH':'mm':'ss z"
            if let date = formatter.date(from: raw) {
                let delta = date.timeIntervalSinceNow
                if delta > 0 {
                    return min(max(delta, 0.5), 15.0)
                }
            }
        }
        let base = 1.5 * pow(2.0, Double(attempt))
        let jitter = Double.random(in: 0.1...0.65)
        return min(base + jitter, 15.0)
    }

    private func substituteTemplate(_ template: String, values: [String: String]) -> String {
        var result = template
        for (k, v) in values {
            result = result.replacingOccurrences(of: "{\(k)}", with: v)
        }
        return result
    }

    private func substituteJSONTemplate(_ template: String, values: [String: String]) -> String {
        var result = template
        for (k, v) in values {
            let escaped = v
                .replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "\"", with: "\\\"")
            result = result.replacingOccurrences(of: "{\(k)}", with: escaped)
        }
        return result
    }
}
