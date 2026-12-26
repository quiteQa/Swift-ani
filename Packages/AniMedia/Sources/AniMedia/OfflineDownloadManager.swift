import AniCore
import AniData
import Foundation
import GRDB

public enum DownloadTaskStatus: Int, Codable, Sendable {
    case queued = 0
    case downloading = 1
    case paused = 2
    case completed = 3
    case failed = 4

    public var displayTitle: String {
        switch self {
        case .queued: "Queued"
        case .downloading: "Downloading"
        case .paused: "Paused"
        case .completed: "Completed"
        case .failed: "Failed"
        }
    }
}

/// Manages HTTP direct & HLS `.m3u8` offline downloads persisted in SQLite `http_cache_download_state`.
public actor OfflineDownloadManager {
    private let database: AniDatabase
    private let cacheDirectory: URL
    private var activeTasks: [String: Task<Void, Never>] = [:]

    public init(database: AniDatabase, cacheDirectory: URL) {
        self.database = database
        self.cacheDirectory = cacheDirectory
    }

    public func listDownloads() async throws -> [HttpCacheDownloadStateRecord] {
        try await database.writer.read { db in
            try HttpCacheDownloadStateRecord.fetchAll(
                db,
                sql: "SELECT * FROM http_cache_download_state ORDER BY timestamp DESC"
            )
        }
    }

    public func completedDownloads() async throws -> [HttpCacheDownloadStateRecord] {
        try await database.writer.read { db in
            try HttpCacheDownloadStateRecord.fetchAll(
                db,
                sql: "SELECT * FROM http_cache_download_state WHERE status = ? ORDER BY timestamp DESC",
                arguments: [DownloadTaskStatus.completed.rawValue]
            )
        }
    }

    public func enqueueDownload(
        downloadID: String = UUID().uuidString,
        url: URL,
        headers: [String: String] = [:],
        fileExtension: String? = nil
    ) async throws -> HttpCacheDownloadStateRecord {
        try FileManager.default.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
        let isHLS = url.pathExtension.lowercased() == "m3u8" || url.absoluteString.lowercased().contains(".m3u8")
        let ext = fileExtension ?? (isHLS ? "m3u8" : "mp4")
        let segDir = cacheDirectory.appendingPathComponent("\(downloadID)_segments", isDirectory: true)
        let targetFile = isHLS
            ? segDir.appendingPathComponent("local.m3u8")
            : cacheDirectory.appendingPathComponent("\(downloadID).\(ext)")
        let encodedHeaders = (try? JSONEncoder().encode(headers)) ?? Data("{}".utf8)
        let record = HttpCacheDownloadStateRecord(
            downloadId: downloadID,
            url: url.absoluteString,
            path: targetFile.path,
            totalSegments: 1,
            downloadedBytes: 0,
            timestamp: Int64(Date().timeIntervalSince1970 * 1000),
            status: DownloadTaskStatus.downloading.rawValue,
            segmentDir: segDir.path,
            requestHeaders: encodedHeaders,
            mediaType: ext
        )
        try await database.writer.write { db in
            try record.save(db)
        }
        if isHLS {
            startHLSTransfer(record: record, playlistURL: url, headers: headers, segmentDir: segDir, localPlaylistURL: targetFile)
        } else {
            startDirectTransfer(record: record, url: url, headers: headers, destination: targetFile)
        }
        return record
    }

    public func pauseDownload(id: String) async throws {
        activeTasks[id]?.cancel()
        activeTasks[id] = nil
        try await database.writer.write { db in
            try db.execute(
                sql: "UPDATE http_cache_download_state SET status = ? WHERE downloadId = ?",
                arguments: [DownloadTaskStatus.paused.rawValue, id]
            )
        }
    }

    public func deleteDownload(id: String) async throws {
        activeTasks[id]?.cancel()
        activeTasks[id] = nil
        let existing: HttpCacheDownloadStateRecord? = try await database.writer.read { db in
            try HttpCacheDownloadStateRecord.fetchOne(
                db,
                sql: "SELECT * FROM http_cache_download_state WHERE downloadId = ?",
                arguments: [id]
            )
        }
        if let existing {
            try? FileManager.default.removeItem(atPath: existing.path)
            try? FileManager.default.removeItem(atPath: existing.segmentDir)
        }
        try await database.writer.write { db in
            try db.execute(sql: "DELETE FROM http_cache_download_state WHERE downloadId = ?", arguments: [id])
        }
    }

    public func totalCachedBytes() async -> Int64 {
        let records = (try? await listDownloads()) ?? []
        return records.reduce(0) { $0 + $1.downloadedBytes }
    }

    private func startDirectTransfer(
        record: HttpCacheDownloadStateRecord,
        url: URL,
        headers: [String: String],
        destination: URL
    ) {
        let id = record.downloadId
        let db = database
        activeTasks[id] = Task {
            var request = URLRequest(url: url)
            for (k, v) in headers { request.setValue(v, forHTTPHeaderField: k) }
            do {
                let (tempURL, response) = try await URLSession.shared.download(for: request)
                if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                    throw AniHTTPError.httpError(statusCode: http.statusCode, errorCode: nil, bodyPreview: "")
                }
                try? FileManager.default.removeItem(at: destination)
                try FileManager.default.moveItem(at: tempURL, to: destination)
                let attrs = try? FileManager.default.attributesOfItem(atPath: destination.path)
                let bytes = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
                try? await db.writer.write { dbConn in
                    try dbConn.execute(
                        sql: "UPDATE http_cache_download_state SET status = ?, downloadedBytes = ?, error_code = NULL, error_technicalMessage = NULL WHERE downloadId = ?",
                        arguments: [DownloadTaskStatus.completed.rawValue, bytes, id]
                    )
                }
            } catch is CancellationError {
                // Handled by pause/delete
            } catch {
                try? await db.writer.write { dbConn in
                    try dbConn.execute(
                        sql: "UPDATE http_cache_download_state SET status = ?, error_code = ?, error_technicalMessage = ? WHERE downloadId = ?",
                        arguments: [DownloadTaskStatus.failed.rawValue, "TRANSFER_ERROR", error.localizedDescription, id]
                    )
                }
            }
        }
    }

    /// Downloads an HLS `.m3u8` playlist and all its media segments into `segmentDir`,
    /// writing a self-contained `local.m3u8` directly playable offline by `AVPlayer`.
    private func startHLSTransfer(
        record: HttpCacheDownloadStateRecord,
        playlistURL: URL,
        headers: [String: String],
        segmentDir: URL,
        localPlaylistURL: URL
    ) {
        let id = record.downloadId
        let db = database
        activeTasks[id] = Task {
            do {
                try FileManager.default.createDirectory(at: segmentDir, withIntermediateDirectories: true)
                var req = URLRequest(url: playlistURL)
                for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
                let (manifestData, response) = try await URLSession.shared.data(for: req)
                if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                    throw AniHTTPError.httpError(statusCode: http.statusCode, errorCode: nil, bodyPreview: "")
                }
                guard let manifestText = String(data: manifestData, encoding: .utf8) else {
                    throw AniHTTPError.decodingFailed("Invalid UTF-8 HLS playlist")
                }

                let (filtered, _) = HLSManifestFilter.filterPlaylist(manifest: manifestText, baseURL: playlistURL, filterAds: true)
                let lines = filtered.components(separatedBy: .newlines)

                // If master playlist, pick the first variant URI and resolve it.
                var mediaLines = lines
                var resolvedBase = playlistURL
                if lines.contains(where: { $0.hasPrefix("#EXT-X-STREAM-INF") }),
                   let variantLine = lines.first(where: { !$0.isEmpty && !$0.hasPrefix("#") }),
                   let variantURL = URL(string: variantLine, relativeTo: playlistURL)?.absoluteURL {
                    var vReq = URLRequest(url: variantURL)
                    for (k, v) in headers { vReq.setValue(v, forHTTPHeaderField: k) }
                    let (vData, _) = try await URLSession.shared.data(for: vReq)
                    if let vText = String(data: vData, encoding: .utf8) {
                        let (vFiltered, _) = HLSManifestFilter.filterPlaylist(manifest: vText, baseURL: variantURL, filterAds: true)
                        mediaLines = vFiltered.components(separatedBy: .newlines)
                        resolvedBase = variantURL
                    }
                }

                let segmentURIs = mediaLines.filter { !$0.isEmpty && !$0.hasPrefix("#") }
                try? await db.writer.write { dbConn in
                    try dbConn.execute(
                        sql: "UPDATE http_cache_download_state SET totalSegments = ? WHERE downloadId = ?",
                        arguments: [max(1, segmentURIs.count), id]
                    )
                }

                var rewrittenLines: [String] = []
                var segIndex = 0
                var totalBytes: Int64 = 0

                for line in mediaLines {
                    try Task.checkCancellation()
                    let trimmed = line.trimmingCharacters(in: .whitespaces)
                    if trimmed.isEmpty || trimmed.hasPrefix("#") {
                        rewrittenLines.append(line)
                        continue
                    }
                    guard let segURL = URL(string: trimmed, relativeTo: resolvedBase)?.absoluteURL else { continue }
                    let localSegName = String(format: "seg_%05d.ts", segIndex)
                    let localSegURL = segmentDir.appendingPathComponent(localSegName)

                    var segReq = URLRequest(url: segURL)
                    for (k, v) in headers { segReq.setValue(v, forHTTPHeaderField: k) }
                    let (segData, _) = try await URLSession.shared.data(for: segReq)
                    try segData.write(to: localSegURL, options: .atomic)
                    totalBytes += Int64(segData.count)
                    segIndex += 1
                    rewrittenLines.append(localSegName)

                    if segIndex % 5 == 0 || segIndex == segmentURIs.count {
                        let currentBytes = totalBytes
                        try? await db.writer.write { dbConn in
                            try dbConn.execute(
                                sql: "UPDATE http_cache_download_state SET downloadedBytes = ? WHERE downloadId = ?",
                                arguments: [currentBytes, id]
                            )
                        }
                    }
                }

                let finalManifest = rewrittenLines.joined(separator: "\n") + "\n"
                try finalManifest.write(to: localPlaylistURL, atomically: true, encoding: .utf8)

                let finalBytes = totalBytes
                try? await db.writer.write { dbConn in
                    try dbConn.execute(
                        sql: "UPDATE http_cache_download_state SET status = ?, downloadedBytes = ?, error_code = NULL, error_technicalMessage = NULL WHERE downloadId = ?",
                        arguments: [DownloadTaskStatus.completed.rawValue, finalBytes, id]
                    )
                }
            } catch is CancellationError {
                // Handled by pause/delete
            } catch {
                try? await db.writer.write { dbConn in
                    try dbConn.execute(
                        sql: "UPDATE http_cache_download_state SET status = ?, error_code = ?, error_technicalMessage = ? WHERE downloadId = ?",
                        arguments: [DownloadTaskStatus.failed.rawValue, "HLS_ERROR", error.localizedDescription, id]
                    )
                }
            }
        }
    }
}

/// Exposes completed offline downloads as a priority `.localCache` `MediaSource`.
public struct LocalCacheMediaSource: MediaSource {
    public static let sourceID = "local-cache"
    public let mediaSourceId = LocalCacheMediaSource.sourceID
    public let displayName = "Offline Cache"
    public let kind: MediaSourceKind = .localCache
    public let tier: Int = 0

    private let downloadManager: OfflineDownloadManager

    public init(downloadManager: OfflineDownloadManager) {
        self.downloadManager = downloadManager
    }

    public func fetch(query: MediaFetchRequest) async throws -> [MediaMatch] {
        let completed = try await downloadManager.completedDownloads()
        let prefix = "sub\(query.subjectId)_ep"
        return completed.compactMap { rec in
            guard FileManager.default.fileExists(atPath: rec.path),
                  rec.downloadId.hasPrefix(prefix) else {
                return nil
            }
            let sortPart = rec.downloadId.replacingOccurrences(of: prefix, with: "")
                .components(separatedBy: "_").first ?? query.episodeSort
            let item = AniMediaItem(
                mediaId: "cache:\(rec.downloadId)",
                mediaSourceId: Self.sourceID,
                originalTitle: "Cached Ep.\(sortPart)",
                download: .localFile(path: rec.path, fileType: rec.mediaType, originalURL: rec.url),
                episodeRange: .single(sortPart),
                properties: MediaProperties(
                    subjectName: query.subjectNames.first ?? "",
                    episodeName: sortPart,
                    alliance: "Offline Cache",
                    sizeBytes: rec.downloadedBytes
                ),
                location: .local,
                kind: .localCache,
                publishedTimeMillis: rec.timestamp,
                tier: 0
            )
            return MediaMatch(media: item, kind: .exact)
        }
    }
}
