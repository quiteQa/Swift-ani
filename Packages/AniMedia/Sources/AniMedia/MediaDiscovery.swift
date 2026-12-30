import AniCore
import Foundation

/// Search, playback and verification signals are independent. Empty catalogs are not transport errors.
public struct SourcePerformance: Equatable, Codable, Sendable {
    public private(set) var ready = 0
    public private(set) var failures = 0
    public private(set) var challenges = 0
    public private(set) var prompts = 0
    public private(set) var latency: Double = 0
    public private(set) var searches = 0
    public private(set) var hits = 0
    public private(set) var searchErrors = 0
    public private(set) var searchLatency: Double = 0
    public private(set) var lastSearch: Date?
    public private(set) var updated = Date()
    private var cooldownUntil: Date?
    private var searchRetry: Date?
    private var playerRetry: Date?
    private var searchStreak = 0
    private var playerStreak = 0

    public enum Event: Sendable {
        case ready(seconds: Double)
        case failed
        case verification
        case prompt
        case search(seconds: Double, matched: Bool)
        case searchFailed
    }

    mutating func record(_ event: Event, now: Date) {
        updated = now
        switch event {
        case .ready(let seconds):
            let duration = max(0, seconds)
            latency = ready == 0 ? duration : 0.7 * latency + 0.3 * duration
            ready += 1
            playerStreak = 0
            playerRetry = nil
            cooldownUntil = nil
        case .failed:
            failures += 1
            playerStreak += 1
            if playerStreak >= 3 { playerRetry = now.addingTimeInterval(900) }
        case .verification:
            challenges += 1
            cooldownUntil = now.addingTimeInterval(300)
        case .prompt:
            prompts += 1
        case .search(let seconds, let matched):
            let duration = min(60, max(0, seconds))
            searchLatency = searches == searchErrors ? duration : 0.7 * searchLatency + 0.3 * duration
            searches += 1
            if matched { hits += 1 }
            lastSearch = now
            searchStreak = 0
            searchRetry = nil
        case .searchFailed:
            searches += 1
            searchErrors += 1
            lastSearch = now
            searchStreak += 1
            if searchStreak >= 3 { searchRetry = now.addingTimeInterval(900) }
        }
    }

    public func cooling(at now: Date) -> Bool { (cooldownUntil ?? .distantPast) > now }

    public func retrySeconds(at now: Date) -> Int {
        let retry = max(searchRetry ?? .distantPast, playerRetry ?? .distantPast)
        return Int(min(900, max(0, ceil(retry.timeIntervalSince(now)))))
    }

    func due(at now: Date) -> Bool {
        guard retrySeconds(at: now) == 0, !cooling(at: now) else { return false }
        if searchRetry != nil { return true }
        return now.timeIntervalSince(lastSearch ?? .distantPast) >= (searchStreak > 0 ? 900 : 21600)
    }

    func cost(at now: Date) -> Double {
        let count = Double(ready + failures + challenges + 2)
        let penalty = Double(failures + 2 * challenges + 1) / count
        let speed = min(searchLatency, 10) * 0.4
        let hitBonus = Double(hits - searchErrors) / Double(searches + 2)
        // A moving playback clock provides stronger evidence than an episode search result.
        let playback = ready > 0 && playerStreak == 0 ? -3.0 : Double(min(2, playerStreak))
        let quality = penalty * 8 + min(latency, 10) * 0.3 + speed - 3 * hitBonus + playback
        return quality + (cooling(at: now) ? 100 : 0) + (retrySeconds(at: now) > 0 ? 200 : 0)
    }
}

/// Configurations must agree on all request, parser, playback and tag fields to share a search.
public enum OnlineSourcePlan {
    public static func supports(_ source: any MediaSource) -> Bool { PlaylistConfiguration(source) != nil }

    public static func representatives(_ ordered: [any MediaSource]) -> [any MediaSource] {
        var seen: [PlaylistConfiguration] = []
        return ordered.filter { source in
            guard let config = PlaylistConfiguration(source) else { return true }
            let key: PlaylistConfiguration
            switch config {
            case .selector(var cfg):
                cfg.tier = 0
                key = .selector(cfg)
            case .json(var cfg):
                cfg.tier = 0
                key = .json(cfg)
            }
            guard !seen.contains(key) else { return false }
            seen.append(key)
            return true
        }
    }
}


/// Only sources whose detail requests return a full episode list can reuse it across episodes.
enum PlaylistConfiguration: Equatable, Sendable {
    case selector(SelectorMediaSourceConfig)
    case json(JsonApiMediaSourceConfig)

    init?(_ source: any MediaSource) {
        if let selector = source as? SelectorMediaSource { self = .selector(selector.config) }
        else if let api = source as? JsonApiMediaSource { self = .json(api.config) }
        else { return nil }
    }
}

/// Owned by a single MediaSourceManager. Configuration, headers and episode lists stay in memory.
public actor MediaDiscovery {
    private struct Key: Hashable {
        let owner: String
        let source: String
        let subject: Int
    }

    private struct Playlist {
        let configuration: PlaylistConfiguration
        let names: [String]
        let matches: [MediaMatch]
        let expires: Date
    }

    private var playlists: [Key: Playlist] = [:]
    private var performance: [String: SourcePerformance] = [:]

    private let historyURL: URL?
    private var flushTask: Task<Void, Never>?
    private var checking = false

    public init(historyURL: URL? = nil) {
        self.historyURL = historyURL
        if let file = historyURL, let data = try? Data(contentsOf: file),
           let saved = try? JSONDecoder().decode([String: SourcePerformance].self, from: data) {
            performance = saved.filter { $0.value.updated.timeIntervalSinceNow > -30 * 86400 }
        }
    }

    private func scheduleSave() {
        guard historyURL != nil, flushTask == nil else { return }
        flushTask = Task {
            do { try await Task.sleep(for: .seconds(1)) } catch { return }
            flush()
        }
    }

    public func flush() {
        flushTask?.cancel()
        flushTask = nil
        guard let file = historyURL, let data = try? JSONEncoder().encode(performance) else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
    }

    public func statistics() -> [String: SourcePerformance] { performance }

    public func clear() {
        performance.removeAll()
        playlists.removeAll()
        flush()
    }

    public func record(_ event: SourcePerformance.Event, sourceID: String, subjectID: Int = 0,
                       owner: String = "", learn: Bool = true) {
        if case .failed = event {
            playlists[Key(owner: owner, source: sourceID, subject: subjectID)] = nil
        }
        if learn {
            performance[sourceID, default: SourcePerformance()].record(event, now: Date())
            scheduleSave()
        }
    }

    /// A cancelled search, loss of connectivity or a server backoff does not indicate a broken source.
    public func recordSearchError(_ error: any Error, sourceID: String) {
        guard !Task.isCancelled, !(error is CancellationError), !(error is MediaRateLimit) else { return }
        if let urlError = error as? URLError,
           [.cancelled, .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed].contains(urlError.code) { return }
        if case AniHTTPError.httpError(429, _, _) = error { return }
        record(.searchFailed, sourceID: sourceID)
    }

    /// A sweep rotates through stale catalogs. It never opens a player or a verification sheet.
    public func checkDueSources(_ sources: [any MediaSource]) async {
        guard !checking else { return }
        checking = true
        defer { checking = false }
        let now = Date()
        let options = OnlineSourcePlan.representatives(sources.sorted { $0.tier < $1.tier }).filter {
            OnlineSourcePlan.supports($0) && (performance[$0.mediaSourceId]?.due(at: now) ?? true)
        }.sorted {
            (performance[$0.mediaSourceId]?.lastSearch ?? .distantPast) <
            (performance[$1.mediaSourceId]?.lastSearch ?? .distantPast)
        }
        let titles = ["孤独摇滚", "葬送的芙莉莲", "紫罗兰永恒花园"]
        for source in options.prefix(4) {
            guard !Task.isCancelled else { return }
            let id = source.mediaSourceId
            let index = (performance[id]?.searches ?? 0) % titles.count
            let request = MediaFetchRequest(subjectId: 0, subjectNames: [titles[index]], episodeSort: "1")
            let start = Date()
            do {
                let matches = try await source.fetch(query: request)
                try Task.checkCancellation()
                let hit = matches.contains { $0.kind == .exact && $0.media.episodeRange.matches(episodeSort: "1", episodeEp: "1") }
                record(.search(seconds: Date().timeIntervalSince(start), matched: hit), sourceID: id)
            } catch {
                recordSearchError(error, sourceID: id)
            }
        }
    }


    /// Keep warm-up reads and writes scoped to the same catalog and owner.
    public func preloadIfMissing(source: any MediaSource, query: MediaFetchRequest, owner: String) async {
        guard PlaylistConfiguration(source) != nil,
              lookup(source: source, query: query, owner: owner) == nil,
              !Task.isCancelled, let matches = try? await source.fetch(query: query), !Task.isCancelled,
              matches.contains(where: { $0.kind == .exact && $0.media.episodeRange.matches(
                episodeSort: query.episodeSort, episodeEp: query.episodeEp, splitSeasonOffset: query.splitSeasonOffset)
              }) else { return }
        store(matches, source: source, query: query, owner: owner)
    }

    func store(_ matches: [MediaMatch], source: any MediaSource, query: MediaFetchRequest,
               owner: String, now: Date = Date()) {
        guard query.subjectId > 0, let configuration = PlaylistConfiguration(source) else { return }
        let key = Key(owner: owner, source: source.mediaSourceId, subject: query.subjectId)
        let exact = matches.filter { $0.kind == .exact && $0.media.mediaSourceId == source.mediaSourceId }
        guard !exact.isEmpty, exact.count <= 500 else { playlists[key] = nil; return }
        playlists = playlists.filter { $0.value.expires > now }
        if playlists.count >= 64, let oldest = playlists.min(by: { $0.value.expires < $1.value.expires }) {
            playlists[oldest.key] = nil
        }
        let direct = exact.contains { if case .httpStreaming = $0.media.download { true } else { false } }
        playlists[key] = Playlist(configuration: configuration, names: query.subjectNames,
                                  matches: exact, expires: now.addingTimeInterval(direct ? 60 : 900))
    }

    func lookup(source: any MediaSource, query: MediaFetchRequest, owner: String, now: Date = Date()) -> [MediaMatch]? {
        let key = Key(owner: owner, source: source.mediaSourceId, subject: query.subjectId)
        guard let list = playlists[key], list.expires > now, list.names == query.subjectNames,
              list.configuration == PlaylistConfiguration(source) else { return nil }
        let current = list.matches.filter {
            $0.media.episodeRange.matches(episodeSort: query.episodeSort, episodeEp: query.episodeEp,
                                         splitSeasonOffset: query.splitSeasonOffset)
        }
        return current.isEmpty ? nil : current
    }
}

/// Rate limits apply to subsequent searches and manual requests to the same server.
public struct MediaRateLimit: Error, LocalizedError, Sendable {
    public let seconds: Int
    public let retryAt: Date
    public var errorDescription: String? { "HTTP 429 (\(seconds)s)" }

    public init(seconds: Int = 30, now: Date = Date()) {
        self.seconds = min(Int(Int32.max), max(1, seconds))
        self.retryAt = now.addingTimeInterval(Double(self.seconds))
    }

    public init(retryAfter: String?) {
        self.init(seconds: Self.delay(retryAfter))
    }

    public static func matching(_ error: any Error) -> Self? {
        if let limit = error as? Self { return limit }
        if case AniHTTPError.httpError(429, _, _) = error { return Self() }
        return nil
    }

    public static func check(_ url: URL) async throws {
        try await MediaRequestLimits.shared.check(url.absoluteString)
    }

    /// A redirected stream can be reached through its original address or the final CDN.
    public func record(for url: URL, redirectedTo destination: URL?) async {
        await MediaRequestLimits.shared.record(self, for: url.absoluteString)
        if let destination, destination.host?.lowercased() != url.host?.lowercased() {
            await MediaRequestLimits.shared.record(self, for: destination.absoluteString)
        }
    }

    static func delay(_ value: String?, now: Date = Date()) -> Int {
        let raw = value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if let seconds = Int(raw), seconds >= 0 { return max(1, seconds) }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "EEE',' dd MMM yyyy HH':'mm':'ss z"
        if let date = formatter.date(from: raw), date > now { return Int(ceil(date.timeIntervalSince(now))) }
        return 30
    }
}

actor MediaRequestLimits {
    static let shared = MediaRequestLimits()
    private var deadlines: [String: Date] = [:]

    func check(_ url: String) throws {
        guard let host = URL(string: url)?.host?.lowercased(), let until = deadlines[host] else { return }
        let remaining = until.timeIntervalSinceNow
        if remaining > 0 { throw MediaRateLimit(seconds: Int(min(ceil(remaining), Double(Int32.max)))) }
        deadlines[host] = nil
    }

    func record(_ limit: MediaRateLimit, for url: String) {
        if let host = URL(string: url)?.host?.lowercased() {
            deadlines[host] = max(deadlines[host] ?? .distantPast, limit.retryAt)
        }
    }

    func reject(_ url: String, retryAfter: String?) throws -> Never {
        let limit = MediaRateLimit(retryAfter: retryAfter)
        record(limit, for: url)
        throw limit
    }
}

/// One pending challenge is sufficient; other routes on a challenged site should not interrupt playback.
public struct VerificationFallback: Sendable {
    public private(set) var pending: (media: AniMediaItem, url: URL)?
    private var sites = Set<String>()
    private var sources = Set<String>()
    public private(set) var prompted = false

    public init() {}

    public mutating func deferChallenge(_ item: AniMediaItem, url: URL) {
        sources.insert(item.mediaSourceId)
        for address in [URL(string: item.download.uri), url] {
            if let host = address?.host?.lowercased() { sites.insert(host) }
        }
        if pending == nil && !prompted { pending = (item, url) }
    }

    public mutating func takePrompt() -> (media: AniMediaItem, url: URL)? {
        guard let pending, !prompted else { return nil }
        prompted = true
        self.pending = nil
        return pending
    }

    public func allows(_ item: AniMediaItem) -> Bool {
        if sources.contains(item.mediaSourceId) { return false }
        guard let host = URL(string: item.download.uri)?.host?.lowercased() else { return true }
        return !sites.contains(host)
    }
}


/// Resolve at most two candidates for one automatic selection. A completed failure never wins.
public enum PlaybackRoutes {
    public static func next(after primary: AniMediaItem?, matches: [MediaMatch], tried: Set<String>,
                            verification: VerificationFallback, exactOnly: Bool,
                            history: PlaybackRouteHistory? = nil) -> AniMediaItem? {
        let candidates = matches.filter { match in
            let item = match.media
            guard item.mediaId != primary?.mediaId, !tried.contains(item.mediaId),
                  verification.allows(item), item.download != primary?.download,
                  history?.allows(item) != false else { return false }
            if primary?.kind == .web && item.kind == .bitTorrent { return false }
            if exactOnly { return match.kind == .exact && item.kind != .bitTorrent }
            return true
        }
        if let history, let fresh = candidates.first(where: {
            $0.kind == .exact && !history.hasTriedSource($0.media.mediaSourceId)
        }) {
            return fresh.media
        }
        if let primary, primary.kind == .web,
           let sibling = candidates.first(where: {
               $0.kind == .exact && $0.media.mediaSourceId == primary.mediaSourceId &&
               $0.media.properties.alliance != primary.properties.alliance
           }) {
            return sibling.media
        }
        return candidates.first?.media
    }

    public struct Attempt: Sendable {
        public let media: AniMediaItem
        public let result: Result<ExtractedWebVideo, Error>
        public let timings: StreamTimings

        public init(media: AniMediaItem, result: Result<ExtractedWebVideo, Error>, timings: StreamTimings) {
            self.media = media
            self.result = result
            self.timings = timings
        }
    }

    public static func race(_ primary: AniMediaItem, delay: Duration = .milliseconds(900),
                            alternative: (@MainActor @Sendable () -> AniMediaItem?)?,
                            resolve: @escaping @Sendable (AniMediaItem) async -> Attempt) async throws -> [Attempt] {
        let attempts = await withTaskGroup(of: Attempt?.self, returning: [Attempt].self) { group in
            group.addTask { await resolve(primary) }
            if alternative != nil {
                group.addTask { try? await Task.sleep(for: delay); return nil }
            }
            var completed: [Attempt] = []
            var launched = false
            var ticks = 0
            defer { group.cancelAll() }
            while !Task.isCancelled, let event = await group.next() {
                if let attempt = event {
                    completed.append(attempt)
                    if case .success = attempt.result { break }
                    if !launched { break }
                } else if !Task.isCancelled, let alternative {
                    if let item = await alternative() {
                        launched = true
                        group.addTask { await resolve(item) }
                    } else if ticks < 20 {
                        ticks += 1
                        group.addTask { try? await Task.sleep(for: .milliseconds(200)); return nil }
                    }
                }
            }
            return completed
        }
        try Task.checkCancellation()
        guard !attempts.isEmpty else { throw CancellationError() }
        return attempts
    }
}
