import AniCore
import Foundation

/// Per-source execution status emitted by `MediaFetcher`.
public enum MediaSourceFetchState: Equatable, Sendable {
    case suspended(Int)
    case duplicate
    case idle
    case working
    case succeeded(count: Int)
    case rateLimited(retryAfterSeconds: Int)
    case failed(String)
}

/// Aggregated snapshot of an ongoing or completed multi-source fetch session.
public struct MediaFetchSessionSnapshot: Equatable, Sendable {
    public let statesBySourceID: [String: MediaSourceFetchState]
    public let cumulativeMatches: [MediaMatch]
    public let hasCompleted: Bool
    public let cacheHits: Int

    public init(
        statesBySourceID: [String: MediaSourceFetchState] = [:],
        cumulativeMatches: [MediaMatch] = [],
        hasCompleted: Bool = false,
        cacheHits: Int = 0
    ) {
        self.statesBySourceID = statesBySourceID
        self.cumulativeMatches = cumulativeMatches
        self.hasCompleted = hasCompleted
        self.cacheHits = cacheHits
    }
}

/// Schedules bounded, incremental searches for the current episode.
public actor MediaFetcher {
    private let sources: [any MediaSource]
    private let enableBitTorrentSources: Bool

    public init(sources: [any MediaSource], enableBitTorrentSources: Bool = false) {
        self.sources = sources
        self.enableBitTorrentSources = enableBitTorrentSources
    }

    public func activeSources() -> [any MediaSource] {
        sources.filter { enableBitTorrentSources || $0.kind != .bitTorrent }
    }

    private enum Event: Sendable {
        case expand(Int)
        case result(String, Result<[MediaMatch], Error>)
    }

    /// Search cached catalogs first, then expand the online pool on deadlines or early exhaustion.
    public func fetchStream(
        query: MediaFetchRequest,
        discovery: MediaDiscovery? = nil,
        owner: String = "",
        remembered: String? = nil,
        useCache: Bool = true,
        refresh: Bool = false,
        learn: Bool = true,
        deduplicate: Bool = true,
        concurrency: Int = 5
    ) -> AsyncStream<MediaFetchSessionSnapshot> {
        let eligible = activeSources()
        let limit = min(10, max(2, concurrency))
        return AsyncStream(bufferingPolicy: .bufferingNewest(2)) { continuation in
            let task = Task {
                defer { continuation.finish() }
                var states = Dictionary(eligible.map { ($0.mediaSourceId, MediaSourceFetchState.idle) },
                                        uniquingKeysWith: { first, _ in first })
                var matches: [String: [MediaMatch]] = [:]
                var queue: [any MediaSource] = []
                let history = learn ? await discovery?.statistics() ?? [:] : [:]
                let now = Date()
                let sorted = eligible.sorted { a, b in
                    func cost(_ source: any MediaSource) -> Double {
                        if source.kind == .localCache { return -1000 }
                        if source.kind == .bitTorrent { return 1000 }
                        let score = history[source.mediaSourceId]?.cost(at: now) ?? 4
                        return score + Double(source.tier) * 0.25 - (source.mediaSourceId == remembered ? 12 : 0)
                    }
                    return cost(a) < cost(b)
                }
                let allowed = sorted.filter { source in
                    let id = source.mediaSourceId
                    let delay = history[id]?.retrySeconds(at: now) ?? 0
                    if !refresh, delay > 0, OnlineSourcePlan.supports(source) {
                        states[id] = .suspended(delay)
                        return false
                    }
                    return true
                }
                let ordered = deduplicate && !refresh ? OnlineSourcePlan.representatives(allowed) : allowed
                let kept = Set(ordered.map(\.mediaSourceId))
                for item in allowed where !kept.contains(item.mediaSourceId) {
                    states[item.mediaSourceId] = .duplicate
                }
                var hits = 0
                for source in ordered {
                    guard !Task.isCancelled else { return }
                    if useCache, !refresh,
                       let items = await discovery?.lookup(source: source, query: query, owner: owner) {
                        matches[source.mediaSourceId] = items
                        states[source.mediaSourceId] = .succeeded(count: items.count)
                        hits += 1
                    } else {
                        queue.append(source)
                    }
                }
                func publish(_ complete: Bool) {
                    let items = ordered.flatMap { matches[$0.mediaSourceId] ?? [] }
                    continuation.yield(MediaFetchSessionSnapshot(statesBySourceID: states, cumulativeMatches: items,
                                                               hasCompleted: complete, cacheHits: hits))
                }
                guard !queue.isEmpty else { publish(true); return }
                await withTaskGroup(of: Event.self) { group in
                    var index = 0
                    var running = 0
                    var stage = refresh ? 2 : 0
                    for (level, delay) in [(1, 800), (2, 2000), (3, 5000), (4, 15000)] where !refresh {
                        group.addTask {
                            try? await Task.sleep(for: .milliseconds(delay))
                            return .expand(level)
                        }
                    }
                    while !Task.isCancelled {
                        let capacity = stage == 0 ? min(3, limit - 1) : limit
                        while index < queue.count && running < capacity {
                            let source = queue[index]
                            if source.kind == .bitTorrent && stage < 2 && running > 0 { break }
                            index += 1
                            running += 1
                            states[source.mediaSourceId] = .working
                            group.addTask {
                                do {
                                    try Task.checkCancellation()
                                    let started = Date()
                                    let items = try await source.fetch(query: query)
                                    try Task.checkCancellation()
                                    if useCache {
                                        await discovery?.store(items, source: source, query: query, owner: owner)
                                    }
                                    let current = items.filter {
                                        $0.media.episodeRange.matches(episodeSort: query.episodeSort,
                                            episodeEp: query.episodeEp, splitSeasonOffset: query.splitSeasonOffset)
                                    }
                                    if learn, OnlineSourcePlan.supports(source), !Task.isCancelled {
                                        let hit = current.contains { $0.kind == .exact }
                                        await discovery?.record(.search(seconds: Date().timeIntervalSince(started),
                                                                        matched: hit), sourceID: source.mediaSourceId)
                                    }
                                    return .result(source.mediaSourceId, .success(current))
                                } catch {
                                    if learn, OnlineSourcePlan.supports(source), !Task.isCancelled {
                                        await discovery?.recordSearchError(error, sourceID: source.mediaSourceId)
                                    }
                                    return .result(source.mediaSourceId, .failure(error))
                                }
                            }
                        }
                        publish(running == 0)
                        guard running > 0, let event = await group.next() else { break }
                        switch event {
                        case .expand(let next):
                            stage = next
                        case .result(let id, let result):
                            running -= 1
                            switch result {
                            case .success(let items):
                                states[id] = .succeeded(count: items.count)
                                matches[id] = items
                            case .failure(let error):
                                if let limited = error as? MediaRateLimit {
                                    states[id] = .rateLimited(retryAfterSeconds: limited.seconds)
                                } else if case AniHTTPError.httpError(429, _, _) = error {
                                    states[id] = .rateLimited(retryAfterSeconds: 30)
                                } else {
                                    states[id] = .failed(error.localizedDescription)
                                }
                            }
                        }
                    }
                    group.cancelAll()
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
