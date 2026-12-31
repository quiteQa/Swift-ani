import Foundation
import AniCore

public enum TorrentFilePriority: UInt8, CaseIterable, Codable, Sendable {
    case skip = 0
    case low = 1
    case normal = 4
    case high = 7
}

public struct TorrentDownloadFile: Identifiable, Equatable, Sendable {
    public let id: Int
    public let path: String
    public let size: Int64
    public let verifiedBytes: Int64
    public let priority: TorrentFilePriority
}

public struct NativeTorrentTransfer: Codable, Equatable, Sendable {
    public let canEditFiles: Bool
    public let canPlayFiles: Bool
    public let hasSelection: Bool
    public let seedAfterDownload: Bool
    public let uploadedBytes: Int64
    public let uploadBytesPerSecond: Int64
    public let notifyOnCompletion: Bool?
    public let backgroundRequested: Bool?
    public let sequentialDownload: Bool?
}

public struct TorrentTracker: Identifiable, Sendable {
    public var id: String { url }
    public let url: String
    public let tier: Int
    public let responded: Bool
}

public struct TorrentPeer: Identifiable, Sendable {
    public var id: String { "\(address):\(port)" }
    public let address: String
    public let port: UInt16
    public let client: String
    public let progress: Double
    public let downloadRate: Int64
    public let uploadRate: Int64
}

public struct TorrentNetworkDetails: Sendable {
    public let trackers: [TorrentTracker]
    public let peers: [TorrentPeer]
}

public struct TorrentSharedFile: Identifiable, Sendable {
    public let id: Int
    public let path: String
    public let url: URL
}

/// Standalone on-device downloads and the existing playback cache share a task list.
public struct TorrentDownloadQueue: Sendable {
    private let legacy: PureSwiftTorrentEngine
    #if canImport(AniTorrentNative) && os(iOS) && !targetEnvironment(simulator)
    private let native: LibtorrentDownloadQueue
    #endif

    public init(legacy: PureSwiftTorrentEngine, httpClient: AniHTTPClient, directory: URL,
                logWriter: DailyRollingFileLogWriter? = nil) {
        self.legacy = legacy
        #if canImport(AniTorrentNative) && os(iOS) && !targetEnvironment(simulator)
        self.native = LibtorrentDownloadQueue(httpClient: httpClient, directory: directory, legacy: legacy, logWriter: logWriter)
        #endif
    }

    public func setForeground(_ foreground: Bool) async {
        await legacy.setForeground(foreground)
        #if canImport(AniTorrentNative) && os(iOS) && !targetEnvironment(simulator)
        await native.setForeground(foreground)
        #endif
    }

    public func updateBlockedIPRanges(_ ranges: [IPSequenceRange]) async {
        await legacy.updateBlockedIPRanges(ranges)
        #if canImport(AniTorrentNative) && os(iOS) && !targetEnvironment(simulator)
        await native.updateBlockedIPRanges(ranges)
        #endif
    }

    public func importTorrent(from url: URL, maxConnections: Int, automaticallySelectFiles: Bool = false) async throws -> TorrentSessionSnapshot {
        #if canImport(AniTorrentNative) && os(iOS) && !targetEnvironment(simulator)
        return try await native.add(from: url, maxConnections: maxConnections, automaticallySelectFiles: automaticallySelectFiles)
        #else
        return try await legacy.importTorrent(from: url, maxConnections: maxConnections)
        #endif
    }

    public func listSessions() async -> [TorrentSessionSnapshot] {
        var sessions = await legacy.listSessions()
        #if canImport(AniTorrentNative) && os(iOS) && !targetEnvironment(simulator)
        sessions += await native.listSessions()
        #endif
        return sessions.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    public func pause(_ task: TorrentSessionSnapshot) async throws {
        #if canImport(AniTorrentNative) && os(iOS) && !targetEnvironment(simulator)
        if task.nativeTransfer != nil {
            try await native.pause(task.infoHashHex)
            return
        }
        #endif
        await legacy.pause(infoHashHex: task.infoHashHex)
    }

    public func resume(_ task: TorrentSessionSnapshot) async throws {
        #if canImport(AniTorrentNative) && os(iOS) && !targetEnvironment(simulator)
        if task.nativeTransfer != nil {
            try await native.resume(task.infoHashHex)
            return
        }
        #endif
        await legacy.resume(infoHashHex: task.infoHashHex)
    }

    public func remove(_ task: TorrentSessionSnapshot) async throws {
        #if canImport(AniTorrentNative) && os(iOS) && !targetEnvironment(simulator)
        if task.nativeTransfer != nil {
            try await native.remove(task.infoHashHex)
            return
        }
        #endif
        await legacy.remove(infoHashHex: task.infoHashHex)
    }

    public func files(for task: TorrentSessionSnapshot) async throws -> [TorrentDownloadFile] {
        #if canImport(AniTorrentNative) && os(iOS) && !targetEnvironment(simulator)
        if task.nativeTransfer != nil { return try await native.files(task.infoHashHex) }
        #endif
        return []
    }

    public func setFiles(_ priorities: [Int: TorrentFilePriority], for task: TorrentSessionSnapshot,
                         seedAfterDownload: Bool) async throws {
        #if canImport(AniTorrentNative) && os(iOS) && !targetEnvironment(simulator)
        if task.nativeTransfer != nil {
            try await native.setFiles(priorities, id: task.infoHashHex, seedAfterDownload: seedAfterDownload)
        }
        #endif
    }

    public func setSeeding(_ enabled: Bool, for task: TorrentSessionSnapshot) async throws {
        #if canImport(AniTorrentNative) && os(iOS) && !targetEnvironment(simulator)
        if task.nativeTransfer != nil { try await native.setSeeding(enabled, id: task.infoHashHex) }
        #endif
    }

    public func setCompletionNotification(_ enabled: Bool, for task: TorrentSessionSnapshot) async throws {
        #if canImport(AniTorrentNative) && os(iOS) && !targetEnvironment(simulator)
        if task.nativeTransfer != nil { try await native.setCompletionNotification(enabled, id: task.infoHashHex) }
        #endif
    }

    #if os(iOS)
    @available(iOS 26.0, *)
    public func requestBackgroundDownload(for task: TorrentSessionSnapshot) async throws {
        #if canImport(AniTorrentNative) && !targetEnvironment(simulator)
        if task.nativeTransfer != nil {
            try await native.requestBackgroundDownload(task.infoHashHex)
            return
        }
        #endif
        throw URLError(.unsupportedURL)
    }
    #endif

    public func downloadedFiles(for task: TorrentSessionSnapshot) async -> [TorrentSharedFile] {
        #if canImport(AniTorrentNative) && os(iOS) && !targetEnvironment(simulator)
        if task.nativeTransfer != nil { return await native.downloadedFiles(task.infoHashHex) }
        #endif
        return []
    }

    public func networkDetails(for task: TorrentSessionSnapshot) async throws -> TorrentNetworkDetails {
        #if canImport(AniTorrentNative) && os(iOS) && !targetEnvironment(simulator)
        if task.nativeTransfer != nil { return try await native.networkDetails(task.infoHashHex) }
        #endif
        return TorrentNetworkDetails(trackers: [], peers: [])
    }

    public func setTrackers(_ urls: [String], for task: TorrentSessionSnapshot) async throws {
        #if canImport(AniTorrentNative) && os(iOS) && !targetEnvironment(simulator)
        if task.nativeTransfer != nil { try await native.setTrackers(urls, id: task.infoHashHex) }
        #endif
    }

    public func reannounce(_ task: TorrentSessionSnapshot) async throws {
        #if canImport(AniTorrentNative) && os(iOS) && !targetEnvironment(simulator)
        if task.nativeTransfer != nil { try await native.reannounce(task.infoHashHex) }
        #endif
    }

    public func setSequential(_ enabled: Bool, for task: TorrentSessionSnapshot) async throws {
        #if canImport(AniTorrentNative) && os(iOS) && !targetEnvironment(simulator)
        if task.nativeTransfer != nil { try await native.setSequential(enabled, id: task.infoHashHex) }
        #endif
    }

    public func playableFiles(for task: TorrentSessionSnapshot) async -> [TorrentVideoFile] {
        #if canImport(AniTorrentNative) && os(iOS) && !targetEnvironment(simulator)
        if task.nativeTransfer != nil { return await native.playableFiles(task.infoHashHex) }
        #endif
        return await legacy.playableFiles(infoHashHex: task.infoHashHex)
    }

    public func preparePlayback(for task: TorrentSessionSnapshot, fileIndex: Int?) async throws -> URL? {
        #if canImport(AniTorrentNative) && os(iOS) && !targetEnvironment(simulator)
        if task.nativeTransfer != nil { return try await native.playbackURL(task.infoHashHex, index: fileIndex) }
        #endif
        return try await legacy.prepareStream(infoHashHex: task.infoHashHex, fileIndex: fileIndex)
    }
}
