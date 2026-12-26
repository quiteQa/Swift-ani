import AniCore
import Foundation

/// Lightweight native Swift JSONPath evaluator supporting `$.a.b[0]`, `[*]` wildcards, and `..key` recursive descent.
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

/// Configuration for a 3-stage JSON API media source (`search` -> `subject` -> `play`).
public struct JsonApiMediaSourceConfig: Codable, Equatable, Sendable {
    public var searchURLTemplate: String
    public var searchItemsPath: String
    public var subjectIDPath: String
    public var subjectNamePath: String
    public var subjectURLTemplate: String
    public var episodeItemsPath: String
    public var episodeNamePath: String
    public var episodePlayURLPath: String
    public var playResolveURLTemplate: String?
    public var playResolvedStreamPath: String?
    public var headers: [String: String]
    public var tier: Int
    public var tags: [String]

    public init(
        searchURLTemplate: String,
        searchItemsPath: String,
        subjectIDPath: String = "$.id",
        subjectNamePath: String = "$.name",
        subjectURLTemplate: String,
        episodeItemsPath: String,
        episodeNamePath: String = "$.name",
        episodePlayURLPath: String = "$.url",
        playResolveURLTemplate: String? = nil,
        playResolvedStreamPath: String? = nil,
        headers: [String: String] = [:],
        tier: Int = 1,
        tags: [String] = []
    ) {
        self.searchURLTemplate = searchURLTemplate
        self.searchItemsPath = searchItemsPath
        self.subjectIDPath = subjectIDPath
        self.subjectNamePath = subjectNamePath
        self.subjectURLTemplate = subjectURLTemplate
        self.episodeItemsPath = episodeItemsPath
        self.episodeNamePath = episodeNamePath
        self.episodePlayURLPath = episodePlayURLPath
        self.playResolveURLTemplate = playResolveURLTemplate
        self.playResolvedStreamPath = playResolvedStreamPath
        self.headers = headers
        self.tier = tier
        self.tags = tags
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
        for keyword in query.subjectNames where !keyword.isEmpty {
            let subjects = try await searchSubjects(keyword: keyword)
            guard let best = subjects.first else { continue }
            let items = try await browseSubject(best)
            let exact = best.name.localizedCaseInsensitiveContains(keyword)
            return items.map { MediaMatch(media: $0, kind: exact ? .exact : .fuzzy) }
        }
        return []
    }

    public func searchSubjects(keyword: String) async throws -> [BrowsableSubject] {
        let encoded = keyword.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? keyword
        let url = config.searchURLTemplate.replacingOccurrences(of: "{keyword}", with: encoded)
        let json = try await fetchJSONObject(url: url)
        let nodes = JSONPathEvaluator.evaluate(path: config.searchItemsPath, in: json)
        return nodes.compactMap { node in
            guard let id = JSONPathEvaluator.evaluateString(path: config.subjectIDPath, in: node),
                  let name = JSONPathEvaluator.evaluateString(path: config.subjectNamePath, in: node) else {
                return nil
            }
            let detailURL = config.subjectURLTemplate.replacingOccurrences(of: "{id}", with: id)
            return BrowsableSubject(id: id, mediaSourceId: mediaSourceId, name: name, url: detailURL, imageURL: nil)
        }
    }

    public func browseSubject(_ subject: BrowsableSubject) async throws -> [AniMediaItem] {
        let json = try await fetchJSONObject(url: subject.url)
        let nodes = JSONPathEvaluator.evaluate(path: config.episodeItemsPath, in: json)
        return nodes.compactMap { node in
            guard let epName = JSONPathEvaluator.evaluateString(path: config.episodeNamePath, in: node),
                  let rawURL = JSONPathEvaluator.evaluateString(path: config.episodePlayURLPath, in: node) else {
                return nil
            }
            let location: ResourceLocation
            if config.playResolveURLTemplate != nil {
                location = .webVideo(url: rawURL, headers: config.headers, apiParameters: ["ep": rawURL])
            } else {
                location = .httpStreaming(url: rawURL, headers: config.headers)
            }
            return AniMediaItem(
                mediaId: "\(mediaSourceId):\(subject.id):\(epName)",
                mediaSourceId: mediaSourceId,
                originalTitle: "\(subject.name) - \(epName)",
                download: location,
                episodeRange: EpisodeRange.parse(fromEpisodeName: epName),
                properties: MediaProperties(subjectName: subject.name, episodeName: epName, alliance: displayName),
                location: .online,
                kind: .web,
                tier: config.tier,
                tags: Set(config.tags)
            )
        }
    }

    /// Resolves short-lived stream URLs on demand with a 60-second TTL cache.
    public func resolvePlayURL(token: String) async throws -> String {
        let now = Date()
        if let cached = playCache[token], cached.expiresAt > now {
            return cached.url
        }
        guard let template = config.playResolveURLTemplate,
              let streamPath = config.playResolvedStreamPath else {
            return token
        }
        let encoded = token.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? token
        let url = template.replacingOccurrences(of: "{id}", with: encoded)
        let json = try await fetchJSONObject(url: url)
        guard let streamURL = JSONPathEvaluator.evaluateString(path: streamPath, in: json) else {
            throw AniHTTPError.decodingFailed("Missing resolved stream URL at \(streamPath)")
        }
        playCache[token] = (streamURL, now.addingTimeInterval(60))
        return streamURL
    }

    private func fetchJSONObject(url: String) async throws -> Any {
        let response = try await httpClient.send(AniHTTPRequest(
            method: .get,
            pathOrURL: url,
            headers: config.headers.merging(["Accept": "application/json"]) { a, _ in a },
            requiresAuth: false,
            useAniServerFailover: false,
            attachInstallID: false
        ))
        guard response.isSuccess else {
            throw AniHTTPError.httpError(statusCode: response.statusCode, errorCode: nil, bodyPreview: "")
        }
        return try JSONSerialization.jsonObject(with: response.body)
    }
}
