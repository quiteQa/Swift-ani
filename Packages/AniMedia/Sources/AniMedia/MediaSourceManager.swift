import AniCore
import AniData
import Foundation

/// Persisted remote media source subscription entry.
public struct MediaSourceSubscriptionRecord: Codable, Equatable, Identifiable, Sendable {
    public var subscriptionId: String
    public var url: String
    public var name: String?
    public var description: String?
    public var enabled: Bool
    public var lastUpdatedMillis: Int64?
    public var lastSourceCount: Int?
    public var lastError: String?

    public var id: String { subscriptionId }

    public var displayName: String {
        if let name, !name.isEmpty { return name }
        return url
            .replacingOccurrences(of: "https://", with: "")
            .replacingOccurrences(of: "http://", with: "")
    }

    public init(
        subscriptionId: String = UUID().uuidString,
        url: String,
        name: String? = nil,
        description: String? = nil,
        enabled: Bool = true,
        lastUpdatedMillis: Int64? = nil,
        lastSourceCount: Int? = nil,
        lastError: String? = nil
    ) {
        self.subscriptionId = subscriptionId
        self.url = url
        self.name = name
        self.description = description
        self.enabled = enabled
        self.lastUpdatedMillis = lastUpdatedMillis
        self.lastSourceCount = lastSourceCount
        self.lastError = lastError
    }

    /// Default online source subscription (`ani-subs` CSS/JSON online sources).
    public static let defaultOnlineSubscriptionURL = "https://sub.creamycake.org/v1/css1.json"
}

/// Serializable persisted media source instance covering all supported Apple-platform factories.
public struct MediaSourceInstanceRecord: Codable, Equatable, Identifiable, Sendable {
    public enum Payload: Codable, Equatable, Sendable {
        case selector(SelectorMediaSourceConfig)
        case jsonAPI(JsonApiMediaSourceConfig)
        case jellyfinEmby(JellyfinEmbyConfig)
        case ikaros(IkarosConfig)
        case rss(RssMediaSourceConfig)
    }

    public var instanceId: String
    public var factoryId: String
    public var displayName: String
    public var enabled: Bool
    public var subscriptionId: String?
    public var idInSubscription: String?
    public var tags: [String]
    public var payload: Payload

    public var id: String { instanceId }

    public init(
        instanceId: String = UUID().uuidString,
        factoryId: String,
        displayName: String,
        enabled: Bool = true,
        subscriptionId: String? = nil,
        idInSubscription: String? = nil,
        tags: [String] = [],
        payload: Payload
    ) {
        self.instanceId = instanceId
        self.factoryId = factoryId
        self.displayName = displayName
        self.enabled = enabled
        self.subscriptionId = subscriptionId
        self.idInSubscription = idInSubscription
        self.tags = tags
        self.payload = payload
    }
}

/// Root persisted container for subscriptions and configured media source instances.
public struct MediaSourceStorageSnapshot: Codable, Equatable, Sendable {
    public static let currentParserVersion: Int = 2

    public var subscriptions: [MediaSourceSubscriptionRecord]
    public var instances: [MediaSourceInstanceRecord]
    public var parserVersion: Int

    public init(
        subscriptions: [MediaSourceSubscriptionRecord] = [
            MediaSourceSubscriptionRecord(
                subscriptionId: "default-ani-subs-css1",
                url: MediaSourceSubscriptionRecord.defaultOnlineSubscriptionURL,
                name: "Animeko 在线数据源 (css1)"
            ),
        ],
        instances: [MediaSourceInstanceRecord] = [],
        parserVersion: Int = MediaSourceStorageSnapshot.currentParserVersion
    ) {
        self.subscriptions = subscriptions
        self.instances = instances
        self.parserVersion = parserVersion
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.subscriptions = try c.decodeIfPresent([MediaSourceSubscriptionRecord].self, forKey: .subscriptions) ?? []
        self.instances = try c.decodeIfPresent([MediaSourceInstanceRecord].self, forKey: .instances) ?? []
        self.parserVersion = try c.decodeIfPresent(Int.self, forKey: .parserVersion) ?? 1
    }
}

/// Parses Animeko subscription JSON payloads (schema v1 legacy & v2) into Swift `MediaSourceInstanceRecord`s.
public enum SubscriptionPayloadParser {
    public struct ParsedSubscription: Sendable {
        public let name: String?
        public let description: String?
        public let instances: [MediaSourceInstanceRecord]
    }

    public static func parse(data: Data, subscriptionId: String) throws -> ParsedSubscription {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw AniHTTPError.decodingFailed("Subscription root is not a JSON object")
        }
        let name = root["name"] as? String
        let description = root["description"] as? String

        let rawSources: [[String: Any]]
        if let list = root["mediaSources"] as? [[String: Any]] {
            rawSources = list
        } else if let legacy = root["exportedMediaSourceDataList"] as? [String: Any],
                  let list = legacy["mediaSources"] as? [[String: Any]] {
            rawSources = list
        } else {
            throw AniHTTPError.decodingFailed("Subscription JSON missing mediaSources")
        }

        var parsed: [MediaSourceInstanceRecord] = []
        var usedInstanceIDs = Set<String>()

        func makeUniqueInstanceID(base: String) -> String {
            if !usedInstanceIDs.contains(base) {
                usedInstanceIDs.insert(base)
                return base
            }
            var suffix = 2
            while usedInstanceIDs.contains("\(base)#\(suffix)") {
                suffix += 1
            }
            let unique = "\(base)#\(suffix)"
            usedInstanceIDs.insert(unique)
            return unique
        }

        for entry in rawSources {
            guard let factoryId = entry["factoryId"] as? String,
                  let args = entry["arguments"] as? [String: Any] else {
                continue
            }
            let idInSub = entry["id"] as? String
            let tags = entry["tags"] as? [String] ?? []
            let sourceName = (args["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let displayName = (sourceName?.isEmpty == false ? sourceName! : (idInSub ?? factoryId))
            let tier = parseTier(args["tier"])
            let channelTiers = parseChannelTiers(args["channelTiers"])
            let baseID = "\(subscriptionId):\(idInSub ?? displayName)"

            switch factoryId {
            case "web-selector":
                guard let searchConfig = args["searchConfig"] as? [String: Any],
                      let config = decodeSelectorConfig(searchConfig, tier: tier, channelTiers: channelTiers, tags: tags) else {
                    continue
                }
                parsed.append(MediaSourceInstanceRecord(
                    instanceId: makeUniqueInstanceID(base: baseID),
                    factoryId: factoryId,
                    displayName: displayName,
                    enabled: true,
                    subscriptionId: subscriptionId,
                    idInSubscription: idInSub,
                    tags: tags,
                    payload: .selector(config)
                ))

            case "json-api":
                guard let searchConfig = args["searchConfig"] as? [String: Any],
                      let config = decodeJsonApiConfig(searchConfig, tier: tier, tags: tags) else {
                    continue
                }
                parsed.append(MediaSourceInstanceRecord(
                    instanceId: makeUniqueInstanceID(base: baseID),
                    factoryId: factoryId,
                    displayName: displayName,
                    enabled: true,
                    subscriptionId: subscriptionId,
                    idInSubscription: idInSub,
                    tags: tags,
                    payload: .jsonAPI(config)
                ))

            case "rss":
                let searchConfig = args["searchConfig"] as? [String: Any]
                let searchUrl = (searchConfig?["searchUrl"] as? String) ?? (args["searchUrl"] as? String) ?? ""
                guard !searchUrl.isEmpty else { continue }
                let config = RssMediaSourceConfig(
                    searchURLTemplate: searchUrl,
                    tier: tier,
                    tags: tags.isEmpty ? ["bt", "rss"] : tags
                )
                parsed.append(MediaSourceInstanceRecord(
                    instanceId: makeUniqueInstanceID(base: baseID),
                    factoryId: factoryId,
                    displayName: displayName,
                    enabled: true,
                    subscriptionId: subscriptionId,
                    idInSubscription: idInSub,
                    tags: tags,
                    payload: .rss(config)
                ))

            default:
                continue
            }
        }

        return ParsedSubscription(name: name, description: description, instances: parsed)
    }

    private static func parseTier(_ raw: Any?) -> Int {
        if let intVal = raw as? Int { return intVal }
        if let str = raw as? String {
            switch str.uppercased() {
            case "TIER_0", "PRIMARY", "0": return 0
            case "TIER_1", "SECONDARY", "1": return 1
            default: return 2
            }
        }
        return 2
    }

    private static func parseChannelTiers(_ raw: Any?) -> [String: Int] {
        guard let dict = raw as? [String: Any] else { return [:] }
        var out: [String: Int] = [:]
        for (k, v) in dict {
            out[k] = parseTier(v)
        }
        return out
    }

    private static func parseHeaderBlock(_ raw: Any?) -> [String: String] {
        if let dict = raw as? [String: String] { return dict }
        guard let text = raw as? String else { return [:] }
        var headers: [String: String] = [:]
        for line in text.components(separatedBy: .newlines) {
            if let colon = line.firstIndex(of: ":") {
                let k = line[..<colon].trimmingCharacters(in: .whitespaces)
                let v = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                if !k.isEmpty { headers[k] = v }
            }
        }
        return headers
    }

    private static func decodeSelectorConfig(
        _ dict: [String: Any],
        tier: Int,
        channelTiers: [String: Int],
        tags: [String]
    ) -> SelectorMediaSourceConfig? {
        guard let searchUrl = dict["searchUrl"] as? String, !searchUrl.isEmpty else { return nil }
        if let supported = dict["onlySupportsPlayers"] as? [String], !supported.isEmpty,
           !supported.contains(where: {
               $0.caseInsensitiveCompare("mpv") == .orderedSame
                   || $0.caseInsensitiveCompare("avkit") == .orderedSame
           }) {
            return nil
        }

        let rawBaseUrl = dict["rawBaseUrl"] as? String ?? ""
        let userAgent = (dict["userAgent"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let subjectFormat = (dict["subjectFormatId"] as? String) ?? "a"
        let explicitChannelFormat = dict["channelFormatId"] as? String

        var subjectItemSelector = "a"
        var subjectNameSelector: String?
        var subjectLinksSelector: String?
        var subjectLinkTemplate: String?

        if subjectFormat == "json-path-indexed", let cfg = dict["selectorSubjectFormatJsonPathIndexed"] as? [String: Any] {
            subjectNameSelector = cfg["selectNames"] as? String
            subjectLinksSelector = cfg["selectLinks"] as? String
            subjectLinkTemplate = cfg["linkTemplate"] as? String
            subjectItemSelector = subjectLinksSelector ?? "a"
        } else if subjectFormat == "indexed", let cfg = dict["selectorSubjectFormatIndexed"] as? [String: Any] {
            subjectNameSelector = cfg["selectNames"] as? String
            subjectLinksSelector = cfg["selectLinks"] as? String
            subjectLinkTemplate = cfg["linkTemplate"] as? String
            subjectItemSelector = subjectLinksSelector ?? "a"
        } else if let cfg = dict["selectorSubjectFormatA"] as? [String: Any] {
            subjectItemSelector = (cfg["selectLists"] as? String) ?? "div.video-info-header > a"
            subjectLinkTemplate = cfg["linkTemplate"] as? String
        }

        var channelFormat = explicitChannelFormat ?? "no-channel"
        var channelNameSelector: String?
        var matchChannelNameRegex: String?
        var episodeListSelector = ".anthology-list-box"
        var episodeItemSelector = "a"
        var matchEpisodeSortRegex: String?

        if explicitChannelFormat == "index-grouped" {
            if let cfg = (dict["selectorChannelFormatIndexGrouped"] as? [String: Any])
                ?? (dict["selectorChannelFormatFlattened"] as? [String: Any]) {
                channelFormat = "index-grouped"
                channelNameSelector = (cfg["selectChannelNames"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                matchChannelNameRegex = (cfg["matchChannelName"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                episodeListSelector = (cfg["selectEpisodeLists"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                    ?? (cfg["selectEpisodes"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                    ?? ".anthology-list-box"
                episodeItemSelector = (cfg["selectEpisodesFromList"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "a"
                matchEpisodeSortRegex = (cfg["matchEpisodeSortFromName"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            }
        } else if explicitChannelFormat == "no-channel" {
            if let cfg = dict["selectorChannelFormatNoChannel"] as? [String: Any] {
                channelFormat = "no-channel"
                episodeListSelector = (cfg["selectEpisodes"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "a"
                episodeItemSelector = "a"
                matchEpisodeSortRegex = (cfg["matchEpisodeSortFromName"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            }
        } else if let cfg = dict["selectorChannelFormatFlattened"] as? [String: Any],
                  explicitChannelFormat == nil || explicitChannelFormat == "flattened" {
            channelFormat = "flattened"
            channelNameSelector = (cfg["selectChannelNames"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            matchChannelNameRegex = (cfg["matchChannelName"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            episodeListSelector = (cfg["selectEpisodeLists"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                ?? (cfg["selectEpisodes"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                ?? ".anthology-list-box"
            episodeItemSelector = (cfg["selectEpisodesFromList"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "a"
            matchEpisodeSortRegex = (cfg["matchEpisodeSortFromName"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        } else if let cfg = dict["selectorChannelFormatNoChannel"] as? [String: Any] {
            channelFormat = "no-channel"
            episodeListSelector = (cfg["selectEpisodes"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "a"
            episodeItemSelector = "a"
            matchEpisodeSortRegex = (cfg["matchEpisodeSortFromName"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        }

        var matchVideoRegex = #"(?i)\.(m3u8|mp4)(\?.*)?$"#
        var videoHeaders: [String: String] = [:]
        if let mv = dict["matchVideo"] as? [String: Any] {
            if let pattern = mv["matchVideoUrl"] as? String, !pattern.isEmpty {
                matchVideoRegex = pattern
            }
            videoHeaders = parseHeaderBlock(mv["headers"] ?? mv["videoHeaders"])
            if let addHeaders = mv["addHeadersToVideo"] as? [String: Any] {
                if let referer = addHeaders["referer"] as? String, !referer.isEmpty {
                    videoHeaders["Referer"] = referer
                }
                if let ua = addHeaders["userAgent"] as? String, !ua.isEmpty {
                    videoHeaders["User-Agent"] = ua
                }
            }
            if let cookies = mv["cookies"] as? String, !cookies.isEmpty, videoHeaders["Cookie"] == nil {
                videoHeaders["Cookie"] = cookies
            }
        }

        let searchUseOnlyFirstWord = (dict["searchUseOnlyFirstWord"] as? Bool) ?? false
        let searchRemoveSpecial = (dict["searchRemoveSpecial"] as? Bool) ?? false

        return SelectorMediaSourceConfig(
            searchURLTemplate: searchUrl,
            baseURL: rawBaseUrl,
            subjectFormat: subjectFormat,
            subjectItemSelector: subjectItemSelector,
            subjectNameSelector: subjectNameSelector,
            subjectLinksSelector: subjectLinksSelector,
            subjectLinkTemplate: subjectLinkTemplate,
            channelFormat: channelFormat,
            channelNameSelector: channelNameSelector,
            matchChannelNameRegex: matchChannelNameRegex,
            episodeListSelector: episodeListSelector,
            episodeItemSelector: episodeItemSelector,
            matchEpisodeSortRegex: matchEpisodeSortRegex,
            matchVideoRegex: matchVideoRegex,
            userAgent: userAgent?.isEmpty == true ? nil : userAgent,
            customHeaders: parseHeaderBlock(dict["headers"]),
            videoHeaders: videoHeaders,
            channelTiers: channelTiers,
            searchUseOnlyFirstWord: searchUseOnlyFirstWord,
            searchRemoveSpecial: searchRemoveSpecial,
            tier: tier,
            tags: tags
        )
    }

    private static func decodeJsonApiConfig(
        _ dict: [String: Any],
        tier: Int,
        tags: [String]
    ) -> JsonApiMediaSourceConfig? {
        if let supported = dict["onlySupportsPlayers"] as? [String], !supported.isEmpty,
           !supported.contains(where: {
               $0.caseInsensitiveCompare("mpv") == .orderedSame
                   || $0.caseInsensitiveCompare("avkit") == .orderedSame
           }) {
            return nil
        }
        let baseUrl = (dict["baseUrl"] as? String ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let search = dict["search"] as? [String: Any],
              let searchReq = search["request"] as? [String: Any],
              let rawSearchUrl = searchReq["url"] as? String, !rawSearchUrl.isEmpty,
              let subject = dict["subject"] as? [String: Any],
              let subjectReq = subject["request"] as? [String: Any],
              let rawSubjectUrl = subjectReq["url"] as? String, !rawSubjectUrl.isEmpty else {
            return nil
        }

        func absolutize(_ path: String) -> String {
            if path.hasPrefix("http://") || path.hasPrefix("https://") { return path }
            return baseUrl + (path.hasPrefix("/") ? path : "/\(path)")
        }

        let searchMethod = (searchReq["method"] as? String) ?? "GET"
        let searchBody = (searchReq["body"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        let searchPageSize = (search["pageSize"] as? Int) ?? 20
        let searchItemsPath = (search["selectItems"] as? String)
            ?? (search["selectSubjects"] as? String)
            ?? "$.data[*]"
        let subjectIDPath = (search["selectId"] as? String) ?? "$.id"
        let subjectNamePath = (search["selectName"] as? String) ?? "$.name"

        let subjectMethod = (subjectReq["method"] as? String) ?? "GET"
        let subjectBody = (subjectReq["body"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        let groupedObj = subject["channelFormatGrouped"] as? [String: Any]
        let episodesObj = subject["episodes"] as? [String: Any]
        let channelsPath = (groupedObj?["selectChannels"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            ?? (episodesObj?["selectChannels"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            ?? (subject["selectChannels"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        let channelNamePath = (groupedObj?["selectChannelName"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            ?? (episodesObj?["selectChannelName"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            ?? (subject["selectChannelName"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        let explicitJsonChannelFormat = subject["channelFormatId"] as? String
        let channelFormat = (explicitJsonChannelFormat == "grouped" || channelsPath != nil) ? "grouped" : "flat"

        let episodeItemsPath = (episodesObj?["selectEpisodes"] as? String)
            ?? (subject["selectEpisodes"] as? String)
            ?? (episodesObj?["selectList"] as? String)
            ?? "$.episodes[*]"
        let episodeNamePath = (episodesObj?["selectName"] as? String) ?? "$.name"
        let episodeSortPath = (episodesObj?["selectSort"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        let episodePlayURLPath = (episodesObj?["selectVideoUrl"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            ?? (episodesObj?["selectId"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            ?? (episodesObj?["selectPlayId"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            ?? "$.url"

        let playObj = dict["play"] as? [String: Any]
        let playReq = playObj?["request"] as? [String: Any]
        let rawPlayUrl = playReq?["url"] as? String
        let playMethod = (playReq?["method"] as? String) ?? "GET"
        let playBody = (playReq?["body"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        let playCandidatesPath = (playObj?["selectCandidates"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        let playCandidateChannelPath = (playObj?["selectChannelName"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            ?? (playObj?["selectCandidateChannel"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        let playStreamPath = (playObj?["selectVideoUrl"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            ?? (playObj?["selectUrl"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        let playReferer = (playObj?["referer"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        let userAgent = (dict["userAgent"] as? String).flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.flatMap { $0.isEmpty ? nil : $0 }

        var headers = parseHeaderBlock(dict["headers"])
        for extraBlock in [searchReq["headers"], subjectReq["headers"], playReq?["headers"]] {
            for (k, v) in parseHeaderBlock(extraBlock) {
                if headers[k] == nil { headers[k] = v }
            }
        }

        return JsonApiMediaSourceConfig(
            searchURLTemplate: absolutize(rawSearchUrl),
            searchMethod: searchMethod,
            searchBodyTemplate: searchBody,
            searchItemsPath: searchItemsPath,
            subjectIDPath: subjectIDPath,
            subjectNamePath: subjectNamePath,
            subjectURLTemplate: absolutize(rawSubjectUrl),
            subjectMethod: subjectMethod,
            subjectBodyTemplate: subjectBody,
            channelFormat: channelFormat,
            channelsPath: channelsPath,
            channelNamePath: channelNamePath,
            episodeItemsPath: episodeItemsPath,
            episodeNamePath: episodeNamePath,
            episodeSortPath: episodeSortPath,
            episodePlayURLPath: episodePlayURLPath,
            playResolveURLTemplate: rawPlayUrl.flatMap { $0.isEmpty ? nil : absolutize($0) },
            playMethod: playMethod,
            playBodyTemplate: playBody,
            playResolvedStreamPath: playStreamPath,
            playCandidatesPath: playCandidatesPath,
            playCandidateChannelPath: playCandidateChannelPath,
            playReferer: playReferer,
            searchPageSize: searchPageSize,
            userAgent: userAgent,
            headers: headers,
            tier: tier,
            tags: tags
        )
    }
}

/// Manages media source subscriptions, custom sources, remote syncing (direct + Ani server proxy fallback),
/// and instantiates live `MediaSource` engines for playback and manual browsing.
public actor MediaSourceManager {
    public nonisolated let discovery: MediaDiscovery
    private var backgroundSync: Task<Void, Never>?
    private let store: FileJSONStore<MediaSourceStorageSnapshot>
    private let httpClient: AniHTTPClient
    private let downloadManager: OfflineDownloadManager?

    public init(
        store: FileJSONStore<MediaSourceStorageSnapshot>,
        httpClient: AniHTTPClient,
        downloadManager: OfflineDownloadManager? = nil,
        historyURL: URL? = nil
    ) {
        self.discovery = MediaDiscovery(historyURL: historyURL)
        self.store = store
        self.httpClient = httpClient
        self.downloadManager = downloadManager
    }

    public func snapshot() async -> MediaSourceStorageSnapshot {
        await store.read()
    }

    public func addSubscription(url: String, name: String? = nil) async throws -> MediaSourceSubscriptionRecord {
        let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
        let record = MediaSourceSubscriptionRecord(url: trimmed, name: name)
        try await store.update { $0.subscriptions.append(record) }
        await syncSubscription(id: record.subscriptionId)
        return record
    }

    public func removeSubscription(id: String) async throws {
        try await store.update { snap in
            snap.subscriptions.removeAll { $0.subscriptionId == id }
            snap.instances.removeAll { $0.subscriptionId == id }
        }
    }

    public func upsertCustomSource(_ instance: MediaSourceInstanceRecord) async throws {
        try await store.update { snap in
            if let idx = snap.instances.firstIndex(where: { $0.instanceId == instance.instanceId }) {
                snap.instances[idx] = instance
            } else {
                snap.instances.append(instance)
            }
        }
    }

    public func deleteSource(instanceId: String) async throws {
        try await store.update { snap in
            snap.instances.removeAll { $0.instanceId == instanceId }
        }
    }

    public func setSourceEnabled(instanceId: String, enabled: Bool) async throws {
        try await store.update { snap in
            if let idx = snap.instances.firstIndex(where: { $0.instanceId == instanceId }) {
                snap.instances[idx].enabled = enabled
            }
        }
    }

    /// Parses and imports raw Animeko subscription JSON payload directly as custom or grouped instances.
    public func importSubscriptionPayload(data: Data, groupId: String = "mcp-import") async throws -> [MediaSourceInstanceRecord] {
        let parsed = try SubscriptionPayloadParser.parse(data: data, subscriptionId: groupId)
        try await store.update { snap in
            for item in parsed.instances {
                if let idx = snap.instances.firstIndex(where: { $0.instanceId == item.instanceId }) {
                    snap.instances[idx] = item
                } else {
                    snap.instances.append(item)
                }
            }
        }
        return parsed.instances
    }

    /// Syncs all enabled subscriptions if outdated, after a parser schema upgrade, or when `force == true`.
    public func syncAllSubscriptions(force: Bool = false) async {
        if force {
            await synchronize(force: true)
        } else if let backgroundSync {
            await backgroundSync.value
        } else {
            let task = Task { await self.synchronize(force: false) }
            backgroundSync = task
            await task.value
            backgroundSync = nil
        }
    }

    private func synchronize(force: Bool) async {
        let snap = await store.read()
        let needsParserUpgrade = snap.parserVersion < MediaSourceStorageSnapshot.currentParserVersion
        let effectiveForce = force || needsParserUpgrade
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        let oneHourMs: Int64 = 3600 * 1000
        for sub in snap.subscriptions where sub.enabled {
            if !effectiveForce, let last = sub.lastUpdatedMillis, (nowMs - last) < oneHourMs,
               snap.instances.contains(where: { $0.subscriptionId == sub.subscriptionId }) {
                continue
            }
            await syncSubscription(id: sub.subscriptionId)
        }
        if needsParserUpgrade {
            _ = try? await store.update { current in
                current.parserVersion = MediaSourceStorageSnapshot.currentParserVersion
            }
        }
    }

    /// Fetches a subscription directly first, then falls back to Animeko's `/v1/subs/proxy` endpoint.
    public func syncSubscription(id: String) async {
        let current = await store.read()
        guard let sub = current.subscriptions.first(where: { $0.subscriptionId == id }) else { return }
        let expectedURL = sub.url
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)

        do {
            let data = try await fetchSubscriptionData(url: expectedURL)
            let parsed = try SubscriptionPayloadParser.parse(data: data, subscriptionId: id)

            try await store.update { snap in
                // Re-verify subscription still exists with the same URL before committing
                guard let idx = snap.subscriptions.firstIndex(where: { $0.subscriptionId == id && $0.url == expectedURL }) else {
                    return
                }
                let existingEnabled = Dictionary(
                    snap.instances
                        .filter { $0.subscriptionId == id }
                        .map { ($0.instanceId, $0.enabled) },
                    uniquingKeysWith: { first, _ in first }
                )
                snap.instances.removeAll { $0.subscriptionId == id }
                for var item in parsed.instances {
                    if let prevEnabled = existingEnabled[item.instanceId] {
                        item.enabled = prevEnabled
                    }
                    snap.instances.append(item)
                }
                snap.subscriptions[idx].name = parsed.name ?? snap.subscriptions[idx].name
                snap.subscriptions[idx].description = parsed.description
                snap.subscriptions[idx].lastUpdatedMillis = nowMs
                snap.subscriptions[idx].lastSourceCount = parsed.instances.count
                snap.subscriptions[idx].lastError = nil
            }
        } catch {
            _ = try? await store.update { snap in
                if let idx = snap.subscriptions.firstIndex(where: { $0.subscriptionId == id && $0.url == expectedURL }) {
                    snap.subscriptions[idx].lastUpdatedMillis = nowMs
                    snap.subscriptions[idx].lastError = error.localizedDescription
                }
            }
        }
    }

    /// Builds live `MediaSource` engines from all enabled persisted instances plus completed offline caches.
    public func activeMediaSources() async -> [any MediaSource] {
        var result: [any MediaSource] = []
        if let downloadManager {
            result.append(LocalCacheMediaSource(downloadManager: downloadManager))
        }

        let snap = await store.read()
        var seenIDs = Set<String>(result.map(\.mediaSourceId))
        for inst in snap.instances where inst.enabled {
            guard seenIDs.insert(inst.instanceId).inserted else { continue }
            result.append(Self.makeSource(from: inst, httpClient: httpClient))
        }
        return result
    }

    /// Builds a source from its stored or imported configuration without changing subscriptions.
    public static func makeSource(from record: MediaSourceInstanceRecord, httpClient: AniHTTPClient) -> any MediaSource {
        switch record.payload {
        case .selector(let config):
            SelectorMediaSource(
                mediaSourceId: record.instanceId, displayName: record.displayName, config: config, httpClient: httpClient
            )
        case .jsonAPI(let config):
            JsonApiMediaSource(
                mediaSourceId: record.instanceId, displayName: record.displayName, config: config, httpClient: httpClient
            )
        case .jellyfinEmby(let config):
            JellyfinEmbyMediaSource(
                mediaSourceId: record.instanceId, displayName: record.displayName, config: config, httpClient: httpClient
            )
        case .ikaros(let config):
            IkarosMediaSource(
                mediaSourceId: record.instanceId, displayName: record.displayName, config: config, httpClient: httpClient
            )
        case .rss(let config):
            RssMediaSource(
                mediaSourceId: record.instanceId, displayName: record.displayName, config: config, httpClient: httpClient
            )
        }
    }

    private func fetchSubscriptionData(url: String) async throws -> Data {
        do {
            let direct = try await httpClient.send(AniHTTPRequest(
                method: .get,
                pathOrURL: url,
                headers: ["Accept": "application/json"],
                requiresAuth: false,
                useAniServerFailover: false,
                attachInstallID: false
            ))
            if direct.isSuccess && !direct.body.isEmpty {
                return direct.body
            }
        } catch {
            // Fall through to Animeko server proxy
        }

        let proxied = try await httpClient.send(AniHTTPRequest(
            method: .get,
            pathOrURL: "/v1/subs/proxy",
            queryItems: [URLQueryItem(name: "url", value: url)],
            headers: ["Accept": "application/json"],
            requiresAuth: false,
            useAniServerFailover: true,
            attachInstallID: true
        ))
        guard proxied.isSuccess else {
            throw AniHTTPError.httpError(statusCode: proxied.statusCode, errorCode: nil, bodyPreview: "")
        }
        return proxied.body
    }
}
