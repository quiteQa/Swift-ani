import AniCore
import Foundation

public struct TorrentRSSSubscription: Identifiable, Codable, Equatable, Sendable {
    public let id: UUID
    public let url: URL
    public let titleFilter: String
    public let autoDownload: Bool
    fileprivate var seen: [String]?
}

public struct TorrentRSSItem: Identifiable, Sendable {
    public let id: String
    public let title: String
    public let url: URL
}

/// Polls user-supplied feeds and keeps each subscription's auto-download history on disk.
public actor TorrentRSS {
    private let client: AniHTTPClient
    private let queue: TorrentDownloadQueue
    private let file: URL
    private var subscriptions: [TorrentRSSSubscription]?
    private var items: [UUID: [TorrentRSSItem]] = [:]
    private var refreshing: Set<UUID> = []

    public init(client: AniHTTPClient, queue: TorrentDownloadQueue, directory: URL) {
        self.client = client
        self.queue = queue
        file = directory.appendingPathComponent("torrent-rss.json")
    }

    public func list() throws -> [TorrentRSSSubscription] {
        if let subscriptions { return subscriptions }
        guard FileManager.default.fileExists(atPath: file.path) else { return [] }
        let loaded = try JSONDecoder().decode([TorrentRSSSubscription].self, from: Data(contentsOf: file))
        subscriptions = loaded
        return loaded
    }

    public func entries(for id: UUID) -> [TorrentRSSItem] { items[id] ?? [] }

    public func add(url: URL, titleFilter: String, autoDownload: Bool) throws -> TorrentRSSSubscription {
        guard Self.isHTTP(url) else { throw URLError(.badURL) }
        let record = TorrentRSSSubscription(
            id: UUID(), url: url, titleFilter: titleFilter.trimmingCharacters(in: .whitespacesAndNewlines),
            autoDownload: autoDownload, seen: nil
        )
        try save(list() + [record])
        return record
    }

    public func remove(_ id: UUID) throws {
        try save(list().filter { $0.id != id })
        items.removeValue(forKey: id)
    }

    public func refreshAutomatic(maxConnections: Int) async {
        guard let list = try? list() else { return }
        for feed in list where feed.autoDownload {
            if Task.isCancelled { return }
            _ = try? await refresh(feed.id, maxConnections: maxConnections)
        }
    }

    @discardableResult
    public func refresh(_ id: UUID, maxConnections: Int) async throws -> [TorrentRSSItem] {
        guard let subscription = try list().first(where: { $0.id == id }) else { return [] }
        guard refreshing.insert(id).inserted else { return items[id] ?? [] }
        defer { refreshing.remove(id) }
        let data = try await client.fetchDocument(from: subscription.url, maximumBytes: 2 * 1024 * 1024)
        try Task.checkCancellation()
        guard try list().contains(where: { $0.id == id }) else { return [] }
        let source = RssMediaSource(
            mediaSourceId: id.uuidString, displayName: subscription.url.host ?? "RSS",
            config: RssMediaSourceConfig(searchURLTemplate: subscription.url.absoluteString), httpClient: client
        )
        var ids: Set<String> = []
        let parsed = source.parseRSSFeed(data: data, subjectName: "").compactMap { item -> TorrentRSSItem? in
            guard subscription.titleFilter.isEmpty || item.originalTitle.localizedCaseInsensitiveContains(subscription.titleFilter),
                  let url = URL(string: item.download.uri, relativeTo: subscription.url)?.absoluteURL,
                  url.scheme?.lowercased() == "magnet" || Self.isHTTP(url),
                  ids.insert(item.mediaId).inserted else { return nil }
            return TorrentRSSItem(id: item.mediaId, title: item.originalTitle, url: url)
        }
        let entries = Array(parsed.prefix(250))
        items[id] = entries
        guard subscription.autoDownload else { return entries }
        let history = Set(subscription.seen ?? [])
        var matched = entries.map(\.id)
        var failure: (any Error)?
        if subscription.seen != nil {
            for item in entries.reversed() where !history.contains(item.id) {
                try Task.checkCancellation()
                guard try list().contains(where: { $0.id == id }) else { return [] }
                do {
                    _ = try await queue.importTorrent(from: item.url, maxConnections: maxConnections, automaticallySelectFiles: true)
                } catch {
                    matched.removeAll { $0 == item.id }
                    failure = error
                }
            }
        }
        var current = try list()
        guard let index = current.firstIndex(where: { $0.id == id }) else { return [] }
        let recent = Set(matched)
        current[index].seen = Array((matched + (subscription.seen ?? []).filter { !recent.contains($0) }).prefix(500))
        try save(current)
        if let failure { throw failure }
        return entries
    }

    private func save(_ list: [TorrentRSSSubscription]) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(list).write(to: file, options: .atomic)
        subscriptions = list
    }

    private static func isHTTP(_ url: URL) -> Bool {
        ["http", "https"].contains(url.scheme?.lowercased() ?? "") && url.host != nil
            && url.user == nil && url.password == nil
    }
}
