import Foundation

/// Attempts belong to the current episode and selection. Separate IDs may point at one resource.
public struct PlaybackRouteHistory: Sendable {
    /// After the short progress indicator, accept later matches alongside the manual retry controls.
    public enum Wait: Equatable, Sendable { case none, grace, listening }

    private var resources = Set<ResourceLocation>()
    private var sourceCounts: [String: Int] = [:]
    private var blockedSources = Set<String>()
    public static let limit = 4
    public var count: Int { resources.count }
    public var exhausted: Bool { count >= Self.limit }

    public init() {}

    public mutating func record(_ media: AniMediaItem) {
        guard media.kind == .web, resources.insert(media.download).inserted else { return }
        sourceCounts[media.mediaSourceId, default: 0] += 1
    }

    public mutating func blockSource(_ id: String) { blockedSources.insert(id) }

    public func hasTriedSource(_ id: String) -> Bool { sourceCounts[id] != nil }

    public func waitForMatches(searching: Bool, verificationPending: Bool, graceElapsed: Bool) -> Wait {
        guard searching, !exhausted else { return .none }
        guard graceElapsed else { return .grace }
        return verificationPending ? .none : .listening
    }

    public func allows(_ item: AniMediaItem) -> Bool {
        if item.kind == .localCache { return true }
        guard item.kind == .web, !exhausted, !blockedSources.contains(item.mediaSourceId),
              sourceCounts[item.mediaSourceId, default: 0] < 2 else { return false }
        return !resources.contains(item.download)
    }
}
