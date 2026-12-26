import AniCore
import Foundation

/// Per-source execution status emitted by `MediaFetcher`.
public enum MediaSourceFetchState: Equatable, Sendable {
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

    public init(
        statesBySourceID: [String: MediaSourceFetchState] = [:],
        cumulativeMatches: [MediaMatch] = [],
        hasCompleted: Bool = false
    ) {
        self.statesBySourceID = statesBySourceID
        self.cumulativeMatches = cumulativeMatches
        self.hasCompleted = hasCompleted
    }
}

/// Executes concurrent subject-scoped fetches across enabled non-BT media sources.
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

    /// Runs all eligible sources in parallel and streams incremental `MediaFetchSessionSnapshot` updates.
    public func fetchStream(query: MediaFetchRequest) -> AsyncStream<MediaFetchSessionSnapshot> {
        let eligible = activeSources()
        return AsyncStream { continuation in
            let task = Task {
                var states: [String: MediaSourceFetchState] = Dictionary(
                    eligible.map { ($0.mediaSourceId, .working) },
                    uniquingKeysWith: { first, _ in first }
                )
                var matchesBySource: [String: [MediaMatch]] = [:]

                continuation.yield(MediaFetchSessionSnapshot(
                    statesBySourceID: states,
                    cumulativeMatches: [],
                    hasCompleted: eligible.isEmpty
                ))

                guard !eligible.isEmpty else {
                    continuation.finish()
                    return
                }

                await withTaskGroup(of: (String, Result<[MediaMatch], Error>).self) { group in
                    for source in eligible {
                        group.addTask {
                            do {
                                let items = try await source.fetch(query: query)
                                return (source.mediaSourceId, .success(items))
                            } catch {
                                return (source.mediaSourceId, .failure(error))
                            }
                        }
                    }

                    for await (sourceID, result) in group {
                        switch result {
                        case .success(let items):
                            states[sourceID] = .succeeded(count: items.count)
                            matchesBySource[sourceID] = items
                        case .failure(let error):
                            if case AniHTTPError.httpError(let code, _, _) = error, code == 429 {
                                states[sourceID] = .rateLimited(retryAfterSeconds: 30)
                            } else {
                                states[sourceID] = .failed(error.localizedDescription)
                            }
                        }

                        let combined = eligible.flatMap { matchesBySource[$0.mediaSourceId] ?? [] }
                        continuation.yield(MediaFetchSessionSnapshot(
                            statesBySourceID: states,
                            cumulativeMatches: combined,
                            hasCompleted: false
                        ))
                    }
                }

                let finalCombined = eligible.flatMap { matchesBySource[$0.mediaSourceId] ?? [] }
                continuation.yield(MediaFetchSessionSnapshot(
                    statesBySourceID: states,
                    cumulativeMatches: finalCombined,
                    hasCompleted: true
                ))
                continuation.finish()
            }

            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }
}
