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
        case .queued: "排队中"
        case .downloading: "下载中"
        case .paused: "已暂停"
        case .completed: "已完成"
        case .failed: "失败"
        }
    }
}

/// Manages HTTP direct & HLS `.m3u8` offline downloads persisted in SQLite `http_cache_download_state`,
/// supporting pause/resume, `#EXT-X-MAP` init segment rewriting, and strict HTTP integrity checks.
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
        fileExtension: String? = nil,
        displayTitle: String? = nil
    ) async throws -> HttpCacheDownloadStateRecord {
        try FileManager.default.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
        let ext: String
        if let fileExtension {
            ext = fileExtension
        } else {
            ext = try await mediaExtension(url: url, headers: headers)
        }
        let isHLS = ext.lowercased() == "m3u8"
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
            mediaType: ext,
            displayTitle: displayTitle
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

    public func resumeDownload(id: String) async throws {
        guard let existing: HttpCacheDownloadStateRecord = try await database.writer.read({ db in
            try HttpCacheDownloadStateRecord.fetchOne(
                db,
                sql: "SELECT * FROM http_cache_download_state WHERE downloadId = ?",
                arguments: [id]
            )
        }), let url = URL(string: existing.url) else { return }

        activeTasks[id]?.cancel()
        let headers = (try? JSONDecoder().decode([String: String].self, from: existing.requestHeaders)) ?? [:]
        try await database.writer.write { db in
            try db.execute(
                sql: "UPDATE http_cache_download_state SET status = ?, error_code = NULL, error_technicalMessage = NULL WHERE downloadId = ?",
                arguments: [DownloadTaskStatus.downloading.rawValue, id]
            )
        }
        let isHLS = existing.mediaType.lowercased() == "m3u8" || existing.url.lowercased().contains(".m3u8")
        if isHLS {
            startHLSTransfer(
                record: existing,
                playlistURL: url,
                headers: headers,
                segmentDir: URL(fileURLWithPath: existing.segmentDir, isDirectory: true),
                localPlaylistURL: URL(fileURLWithPath: existing.path)
            )
        } else {
            startDirectTransfer(
                record: existing,
                url: url,
                headers: headers,
                destination: URL(fileURLWithPath: existing.path)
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

    private func mediaExtension(url: URL, headers: [String: String]) async throws -> String {
        let directExtensions: Set<String> = ["mp4", "m4v", "mov", "mkv", "webm", "flv", "ts", "avi", "mpg", "mpeg"]
        let pathExtension = url.pathExtension.lowercased()
        if url.absoluteString.lowercased().contains(".m3u8") { return "m3u8" }
        if directExtensions.contains(pathExtension) { return pathExtension }

        var request = URLRequest(url: url)
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        request.setValue("bytes=0-63", forHTTPHeaderField: "Range")
        let (bytes, response) = try await URLSession.shared.bytes(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            // Some signed direct media endpoints reject byte ranges.
            if [400, 403, 416].contains(http.statusCode) { return "mp4" }
            throw AniHTTPError.httpError(statusCode: http.statusCode, errorCode: nil, bodyPreview: "")
        }
        let mime = response.mimeType?.lowercased() ?? ""
        if mime.contains("mpegurl") { return "m3u8" }
        if let ext = ["video/webm": "webm", "video/quicktime": "mov", "video/x-matroska": "mkv",
                      "video/x-flv": "flv", "video/mp2t": "ts", "video/mp4": "mp4"][mime] {
            return ext
        }
        var prefix = Data()
        for try await byte in bytes {
            prefix.append(byte)
            if prefix.count == 64 { break }
        }
        if String(decoding: prefix, as: UTF8.self).trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{FEFF}")))
            .hasPrefix("#EXTM3U") {
            return "m3u8"
        }
        return "mp4"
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
                if let mime = response.mimeType, mime == "text/html" || mime == "application/json" || mime.contains("mpegurl") {
                    throw URLError(.cannotDecodeContentData)
                }
                try? FileManager.default.removeItem(at: destination)
                try FileManager.default.moveItem(at: tempURL, to: destination)
                guard FileManager.default.fileExists(atPath: destination.path) else {
                    throw AniHTTPError.decodingFailed("离线文件写入校验失败")
                }
                let attrs = try? FileManager.default.attributesOfItem(atPath: destination.path)
                let bytes = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
                guard bytes > 0 else {
                    throw AniHTTPError.decodingFailed("下载文件为空")
                }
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

    /// Downloads an HLS `.m3u8` playlist, `#EXT-X-MAP` init segments, and all media segments into `segmentDir`,
    /// reusing existing non-empty segments on resume and writing a self-contained `local.m3u8`.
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
                let manifestData = try await fetchValidatedData(url: playlistURL, headers: headers)
                guard let manifestText = String(data: manifestData, encoding: .utf8),
                      manifestText.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("#EXTM3U") else {
                    throw AniHTTPError.decodingFailed("无效的 HLS 播放列表")
                }

                let (filtered, _) = HLSManifestFilter.filterPlaylist(manifest: manifestText, baseURL: playlistURL, filterAds: true)
                let lines = filtered.components(separatedBy: .newlines)

                var mediaLines = lines
                var resolvedBase = playlistURL
                if lines.contains(where: { $0.hasPrefix("#EXT-X-STREAM-INF") }),
                   let variantLine = lines.first(where: { !$0.isEmpty && !$0.hasPrefix("#") }),
                   let variantURL = URL(string: variantLine, relativeTo: playlistURL)?.absoluteURL {
                    let vData = try await fetchValidatedData(url: variantURL, headers: headers)
                    guard let vText = String(data: vData, encoding: .utf8),
                          vText.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("#EXTM3U") else {
                        throw AniHTTPError.decodingFailed("子码率 HLS 列表为空")
                    }
                    let (vFiltered, _) = HLSManifestFilter.filterPlaylist(manifest: vText, baseURL: variantURL, filterAds: true)
                    mediaLines = vFiltered.components(separatedBy: .newlines)
                    resolvedBase = variantURL
                }

                if mediaLines.contains(where: { $0.hasPrefix("#EXT-X-KEY") && !$0.contains("METHOD=NONE") }) {
                    throw AniHTTPError.decodingFailed("暂不支持离线缓存加密 HLS 流")
                }
                guard mediaLines.contains(where: { $0.hasPrefix("#EXTINF:") }),
                      !mediaLines.contains(where: {
                          $0.hasPrefix("#EXT-X-BYTERANGE") || ($0.hasPrefix("#EXT-X-MAP") && $0.contains("BYTERANGE"))
                      }) else {
                    throw AniHTTPError.decodingFailed(AniL10n.string(forKey: "offline_hls_unsupported", fallback: "This HLS playlist uses an unsupported segment format."))
                }

                let segmentURIs = mediaLines.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty && !$0.trimmingCharacters(in: .whitespaces).hasPrefix("#") }
                guard !segmentURIs.isEmpty else {
                    throw AniHTTPError.decodingFailed("HLS 播放列表不含任何分片")
                }

                // Segment numbers identify resources within a single playlist.
                let identityURL = segmentDir.appendingPathComponent("source-playlist")
                let identity = Data(([resolvedBase.absoluteString] + mediaLines).joined(separator: "\n").utf8)
                if (try? Data(contentsOf: identityURL)) != identity {
                    for file in try FileManager.default.contentsOfDirectory(at: segmentDir, includingPropertiesForKeys: nil) {
                        let name = file.lastPathComponent
                        if name.hasPrefix("seg_") || name.hasPrefix("init_") {
                            try FileManager.default.removeItem(at: file)
                        }
                    }
                    try identity.write(to: identityURL, options: .atomic)
                }

                try? await db.writer.write { dbConn in
                    try dbConn.execute(
                        sql: "UPDATE http_cache_download_state SET totalSegments = ? WHERE downloadId = ?",
                        arguments: [segmentURIs.count, id]
                    )
                }

                var rewrittenLines: [String] = []
                var segIndex = 0
                var initIndex = 0
                var totalBytes: Int64 = 0

                for line in mediaLines {
                    try Task.checkCancellation()
                    let trimmed = line.trimmingCharacters(in: .whitespaces)

                    if trimmed.hasPrefix("#EXT-X-MAP:"),
                       let uriRange = trimmed.range(of: #"URI="([^"]+)""#, options: .regularExpression) {
                        let matched = String(trimmed[uriRange])
                        let rawURI = matched.replacingOccurrences(of: "URI=\"", with: "").replacingOccurrences(of: "\"", with: "")
                        if let initURL = URL(string: rawURI, relativeTo: resolvedBase)?.absoluteURL {
                            let localInitName = String(format: "init_%03d.mp4", initIndex)
                            let localInitURL = segmentDir.appendingPathComponent(localInitName)
                            let bytes = try await downloadSegmentIfNeeded(url: initURL, headers: headers, to: localInitURL)
                            totalBytes += bytes
                            initIndex += 1
                            let replacedLine = trimmed.replacingOccurrences(of: matched, with: "URI=\"\(localInitName)\"")
                            rewrittenLines.append(replacedLine)
                            continue
                        }
                    }

                    if trimmed.isEmpty || trimmed.hasPrefix("#") {
                        rewrittenLines.append(line)
                        continue
                    }

                    guard let segURL = URL(string: trimmed, relativeTo: resolvedBase)?.absoluteURL else {
                        throw AniHTTPError.decodingFailed("Invalid HLS segment URL")
                    }
                    let localSegName = String(format: "seg_%05d.ts", segIndex)
                    let localSegURL = segmentDir.appendingPathComponent(localSegName)

                    let bytes = try await downloadSegmentIfNeeded(url: segURL, headers: headers, to: localSegURL)
                    totalBytes += bytes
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

                try Task.checkCancellation()
                guard segIndex == segmentURIs.count else { throw AniHTTPError.decodingFailed("Incomplete HLS cache") }
                if !rewrittenLines.contains(where: { $0.hasPrefix("#EXT-X-ENDLIST") }) {
                    rewrittenLines.append("#EXT-X-ENDLIST")
                }
                let finalManifest = rewrittenLines.joined(separator: "\n") + "\n"
                try finalManifest.write(to: localPlaylistURL, atomically: true, encoding: .utf8)
                guard FileManager.default.fileExists(atPath: localPlaylistURL.path), totalBytes > 0 else {
                    throw AniHTTPError.decodingFailed("本地 HLS 索引写入校验失败")
                }

                let finalBytes = totalBytes
                try await db.writer.write { dbConn in
                    try dbConn.execute(
                        sql: "UPDATE http_cache_download_state SET status = ?, downloadedBytes = ?, error_code = NULL, error_technicalMessage = NULL WHERE downloadId = ?",
                        arguments: [DownloadTaskStatus.completed.rawValue, finalBytes, id]
                    )
                }
            } catch is CancellationError {
                // Handled by pause/delete
            } catch {
                guard !Task.isCancelled else { return }
                try? await db.writer.write { dbConn in
                    try dbConn.execute(
                        sql: "UPDATE http_cache_download_state SET status = ?, error_code = ?, error_technicalMessage = ? WHERE downloadId = ?",
                        arguments: [DownloadTaskStatus.failed.rawValue, "HLS_ERROR", error.localizedDescription, id]
                    )
                }
            }
        }
    }

    private func downloadSegmentIfNeeded(url: URL, headers: [String: String], to localURL: URL) async throws -> Int64 {
        if let attrs = try? FileManager.default.attributesOfItem(atPath: localURL.path),
           let size = (attrs[.size] as? NSNumber)?.int64Value, size > 0 {
            return size
        }
        let segData = try await fetchValidatedData(url: url, headers: headers)
        try segData.write(to: localURL, options: .atomic)
        return Int64(segData.count)
    }

    private func fetchValidatedData(url: URL, headers: [String: String]) async throws -> Data {
        var req = URLRequest(url: url)
        for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
        let (data, response) = try await URLSession.shared.data(for: req)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw AniHTTPError.httpError(statusCode: http.statusCode, errorCode: nil, bodyPreview: "")
        }
        guard !data.isEmpty else {
            throw AniHTTPError.decodingFailed("分片响应为空：\(url.lastPathComponent)")
        }
        return data
    }
}

/// Exposes completed offline downloads as a priority `.localCache` `MediaSource`.
public struct LocalCacheMediaSource: MediaSource {
    public static let sourceID = "local-cache"
    public let mediaSourceId = LocalCacheMediaSource.sourceID
    public let displayName = "离线缓存"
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
                originalTitle: "离线缓存 第 \(sortPart) 话",
                download: .localFile(path: rec.path, fileType: rec.mediaType, originalURL: rec.url),
                episodeRange: .single(sortPart),
                properties: MediaProperties(
                    subjectName: query.subjectNames.first ?? "",
                    episodeName: sortPart,
                    alliance: "离线缓存",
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
