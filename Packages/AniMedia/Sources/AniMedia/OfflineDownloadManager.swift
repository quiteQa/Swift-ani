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

/// Manages HTTP & HLS offline downloads persisted in SQLite `http_cache_download_state`
/// and exposes completed files as a priority `.localCache` `MediaSource`.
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

    public func enqueueDownload(
        downloadID: String = UUID().uuidString,
        url: URL,
        headers: [String: String] = [:],
        fileExtension: String = "mp4"
    ) async throws -> HttpCacheDownloadStateRecord {
        try FileManager.default.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
        let targetFile = cacheDirectory.appendingPathComponent("\(downloadID).\(fileExtension)")
        let segDir = cacheDirectory.appendingPathComponent("\(downloadID)_segments", isDirectory: true)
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
            mediaType: fileExtension
        )
        try await database.writer.write { db in
            try record.save(db)
        }
        startTransfer(record: record, url: url, headers: headers, destination: targetFile)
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

    private func startTransfer(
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
}
