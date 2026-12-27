import AniAPI
import AniCore
import AniData
import Foundation

/// Parses Dandanplay raw `p` CSV field (`timeSeconds,mode,colorRGB,userId`) into `DanmakuItem`.
public enum DandanplayDanmakuParser {
    public static func parse(_ raw: DandanplayDanmakuRaw) -> DanmakuItem? {
        let parts = raw.p.split(separator: ",")
        guard parts.count >= 4,
              let seconds = Double(parts[0]),
              let mode = Int(parts[1]),
              let color = UInt32(parts[2]) else {
            return nil
        }
        let location: DanmakuLocation
        switch mode {
        case 1: location = .normal
        case 4: location = .bottom
        case 5: location = .top
        default: return nil
        }
        return DanmakuItem(
            id: "ddp-\(raw.cid)",
            playTimeMilliseconds: Int64(seconds * 1000.0),
            colorRGB: color & 0x00FFFFFF,
            text: raw.m,
            location: location
        )
    }
}

/// Progressive snapshot emitted by `DanmakuLoader.streamEpisodeDanmaku`.
public struct DanmakuLoadUpdate: Sendable {
    public let items: [DanmakuItem]
    public let aniCount: Int
    public let dandanplayCount: Int
    public let matchedDandanplayEpisodeID: Int64?
    public let isPollingServerPool: Bool
    public let isFinished: Bool
    public let statusText: String

    public init(
        items: [DanmakuItem],
        aniCount: Int,
        dandanplayCount: Int,
        matchedDandanplayEpisodeID: Int64? = nil,
        isPollingServerPool: Bool = false,
        isFinished: Bool = false,
        statusText: String = ""
    ) {
        self.items = items
        self.aniCount = aniCount
        self.dandanplayCount = dandanplayCount
        self.matchedDandanplayEpisodeID = matchedDandanplayEpisodeID
        self.isPollingServerPool = isPollingServerPool
        self.isFinished = isFinished
        self.statusText = statusText
    }
}

/// Multi-source danmaku loader mirroring Animeko's `DanmakuRepository` & `AniDandanplayPoolSource`:
/// yields cached SQLite danmaku immediately, fetches Ani Danmaku + Dandanplay server pool concurrently,
/// and polls `PENDING` pools with server-specified `retryAfterSeconds` up to 30 seconds.
public actor DanmakuLoader {
    private let api: AniAPIServices
    private let dandanplayClient: DandanplayClient?
    private let cacheRepository: DanmakuCacheRepository?

    public init(
        api: AniAPIServices,
        dandanplayClient: DandanplayClient? = nil,
        cacheRepository: DanmakuCacheRepository? = nil
    ) {
        self.api = api
        self.dandanplayClient = dandanplayClient
        self.cacheRepository = cacheRepository
    }

    /// Streams progressive multi-source danmaku snapshots (SQLite cache -> Ani pool -> Dandanplay pool with `PENDING` backoff).
    public func streamEpisodeDanmaku(
        episodeID: Int64,
        subjectID: Int64 = 0,
        dandanplayEpisodeIDOverride: Int64? = nil,
        applyNoiseFilter: Bool = true
    ) -> AsyncStream<DanmakuLoadUpdate> {
        AsyncStream { continuation in
            let worker = Task {
                // 1. Emit offline SQLite cache immediately so playback has zero cold-start delay.
                var cachedFallback: [DanmakuItem] = []
                if dandanplayEpisodeIDOverride == nil,
                   let cacheRepository,
                   let cached = try? await cacheRepository.loadCached(episodeID: episodeID),
                   !cached.isEmpty {
                    cachedFallback = cached.map { rec in
                        DanmakuItem(
                            id: rec.id,
                            playTimeMilliseconds: rec.content_playTimeMillis,
                            colorRGB: UInt32(bitPattern: Int32(rec.content_color)) & 0x00FFFFFF,
                            text: rec.content_text,
                            location: DanmakuLocation(rawValue: rec.content_location) ?? .normal
                        )
                    }
                    let cachedAni = cachedFallback.filter { $0.id.hasPrefix("ani-") }.count
                    let cachedDdp = cachedFallback.count - cachedAni
                    continuation.yield(DanmakuLoadUpdate(
                        items: cachedFallback,
                        aniCount: cachedAni,
                        dandanplayCount: cachedDdp,
                        isPollingServerPool: true,
                        isFinished: false,
                        statusText: "已加载缓存 \(cachedFallback.count) 条，正在同步云端弹幕..."
                    ))
                } else {
                    continuation.yield(DanmakuLoadUpdate(
                        items: [],
                        aniCount: 0,
                        dandanplayCount: 0,
                        isPollingServerPool: true,
                        isFinished: false,
                        statusText: "正在匹配云端弹幕池..."
                    ))
                }

                // 2. Fetch Ani Danmaku and Dandanplay pool concurrently (polling `PENDING` up to 30s).
                async let aniTask: [DanmakuItem] = {
                    guard let pool = try? await api.danmaku.getAniDanmaku(episodeId: episodeID) else {
                        return []
                    }
                    return pool.items.map { Self.mapPoolItem($0, prefix: "ani") }
                }()

                async let ddpTask: (items: [DanmakuItem], matchedEpisodeID: Int64?, status: AniDanmakuPoolStatus?) = {
                    await self.fetchDandanplayPoolWithPolling(
                        episodeID: episodeID,
                        overrideID: dandanplayEpisodeIDOverride
                    )
                }()

                let aniItems = await aniTask
                if Task.isCancelled {
                    continuation.finish()
                    return
                }

                // Emit Ani danmaku immediately while Dandanplay pool may still be polling.
                if !aniItems.isEmpty {
                    let interim = Self.finalize(items: aniItems, applyNoiseFilter: applyNoiseFilter)
                    continuation.yield(DanmakuLoadUpdate(
                        items: interim,
                        aniCount: interim.count,
                        dandanplayCount: 0,
                        isPollingServerPool: true,
                        isFinished: false,
                        statusText: "已加载 Ani 弹幕 \(interim.count) 条，等待弹弹play 弹幕池..."
                    ))
                }

                let ddpResult = await ddpTask
                if Task.isCancelled {
                    continuation.finish()
                    return
                }

                let merged = Self.finalize(
                    items: aniItems + ddpResult.items,
                    applyNoiseFilter: applyNoiseFilter
                )

                if !merged.isEmpty {
                    await self.persistCache(subjectID: subjectID, episodeID: episodeID, items: merged)
                    let finalAni = merged.filter { $0.id.hasPrefix("ani-") }.count
                    let finalDdp = merged.count - finalAni
                    continuation.yield(DanmakuLoadUpdate(
                        items: merged,
                        aniCount: finalAni,
                        dandanplayCount: finalDdp,
                        matchedDandanplayEpisodeID: ddpResult.matchedEpisodeID,
                        isPollingServerPool: false,
                        isFinished: true,
                        statusText: "已加载 \(merged.count) 条（Ani \(finalAni) · 弹弹 \(finalDdp)）"
                    ))
                } else if !cachedFallback.isEmpty {
                    let cachedAni = cachedFallback.filter { $0.id.hasPrefix("ani-") }.count
                    let cachedDdp = cachedFallback.count - cachedAni
                    continuation.yield(DanmakuLoadUpdate(
                        items: cachedFallback,
                        aniCount: cachedAni,
                        dandanplayCount: cachedDdp,
                        matchedDandanplayEpisodeID: ddpResult.matchedEpisodeID,
                        isPollingServerPool: false,
                        isFinished: true,
                        statusText: "已使用本地缓存 \(cachedFallback.count) 条"
                    ))
                } else {
                    let summary: String
                    switch ddpResult.status {
                    case .unmatched: summary = "云端未匹配到该集弹幕，可手动绑定"
                    case .pending: summary = "云端弹幕池准备超时，可点击重试"
                    default: summary = "当前剧集暂无弹幕"
                    }
                    continuation.yield(DanmakuLoadUpdate(
                        items: [],
                        aniCount: 0,
                        dandanplayCount: 0,
                        matchedDandanplayEpisodeID: ddpResult.matchedEpisodeID,
                        isPollingServerPool: false,
                        isFinished: true,
                        statusText: summary
                    ))
                }
                continuation.finish()
            }

            continuation.onTermination = { _ in
                worker.cancel()
            }
        }
    }

    public func fetchEpisodeDanmaku(
        episodeID: Int64,
        subjectID: Int64 = 0,
        dandanplayEpisodeIDOverride: Int64? = nil,
        applyNoiseFilter: Bool = true
    ) async -> [DanmakuItem] {
        var latest: [DanmakuItem] = []
        for await update in streamEpisodeDanmaku(
            episodeID: episodeID,
            subjectID: subjectID,
            dandanplayEpisodeIDOverride: dandanplayEpisodeIDOverride,
            applyNoiseFilter: applyNoiseFilter
        ) {
            latest = update.items
        }
        return latest
    }

    public func searchDandanplayEpisodes(keyword: String, episode: String? = nil) async throws -> [DandanplaySearchEpisodesAnime] {
        guard let dandanplayClient else { return [] }
        let res = try await dandanplayClient.searchEpisode(anime: keyword, episode: episode)
        return res.animes
    }

    public func sendDanmaku(
        episodeID: Int64,
        playTimeMillis: Int64,
        text: String,
        colorRGB: UInt32 = 0xFFFFFF,
        location: DanmakuLocation = .normal
    ) async throws -> DanmakuItem {
        let sanitized = DanmakuValidation.sanitize(text)
        guard DanmakuValidation.isValidForSend(sanitized) else {
            throw AniHTTPError.httpError(
                statusCode: 400,
                errorCode: "INVALID_DANMAKU",
                bodyPreview: "Length must be 1..100"
            )
        }
        let apiLocation: AniDanmakuLocation
        switch location {
        case .normal: apiLocation = .normal
        case .top: apiLocation = .top
        case .bottom: apiLocation = .bottom
        }
        let request = AniPostAniDanmakuRequest(
            playTime: playTimeMillis,
            color: Int(colorRGB & 0x00FFFFFF),
            text: sanitized,
            location: apiLocation
        )
        _ = try await api.danmaku.postAniDanmaku(
            episodeId: episodeID,
            aniPostAniDanmakuRequest: request
        )
        return DanmakuItem(
            id: "local-\(UUID().uuidString)",
            playTimeMilliseconds: playTimeMillis,
            colorRGB: colorRGB,
            text: sanitized,
            location: location
        )
    }

    // MARK: - Internal Helpers

    private func fetchDandanplayPoolWithPolling(
        episodeID: Int64,
        overrideID: Int64?
    ) async -> (items: [DanmakuItem], matchedEpisodeID: Int64?, status: AniDanmakuPoolStatus?) {
        let deadline = Date().addingTimeInterval(30)
        var lastMatchedID = overrideID
        var lastStatus: AniDanmakuPoolStatus?

        while Date() < deadline && !Task.isCancelled {
            let pool: AniDanmakuPool?
            if let overrideID {
                pool = try? await api.danmaku.getDandanplayDanmakuById(dandanplayEpisodeId: overrideID)
            } else {
                pool = try? await api.danmaku.getDandanplayDanmaku(episodeId: episodeID)
            }

            guard let pool else {
                break
            }
            lastStatus = pool.status
            if let epID = pool.dandanplayEpisodeId, epID > 0 {
                lastMatchedID = epID
            }

            switch pool.status {
            case .ready:
                let mapped = pool.items.map { Self.mapPoolItem($0, prefix: overrideID != nil ? "ddp" : "pool") }
                return (mapped, lastMatchedID, .ready)
            case .pending:
                let waitSeconds = max(1, min(pool.retryAfterSeconds ?? 3, 10))
                let remaining = deadline.timeIntervalSinceNow
                guard remaining > 0.5 else { break }
                try? await Task.sleep(for: .seconds(min(Double(waitSeconds), remaining)))
            case .unmatched, .unavailable:
                break
            }

            if pool.status != .pending {
                break
            }
        }

        // Direct Dandanplay API fallback when configured and server pool did not resolve.
        if let ddpClient = dandanplayClient, let targetID = lastMatchedID, targetID > 0,
           let rawList = try? await ddpClient.getDanmakuList(episodeID: targetID) {
            return (rawList.compactMap(DandanplayDanmakuParser.parse), targetID, .ready)
        }

        return ([], lastMatchedID, lastStatus)
    }

    private func persistCache(subjectID: Int64, episodeID: Int64, items: [DanmakuItem]) async {
        guard let cacheRepository else { return }
        let records = items.map { item in
            DanmakuRecord(
                id: item.id,
                subjectId: subjectID,
                episodeId: episodeID,
                serviceId: item.id.hasPrefix("ani-") ? "ani" : "dandanplay",
                presentationServiceId: item.id.hasPrefix("ani-") ? "ani" : "dandanplay",
                senderId: "",
                content_playTimeMillis: item.playTimeMilliseconds,
                content_color: Int(item.colorRGB),
                content_text: item.text,
                content_location: item.location.rawValue
            )
        }
        try? await cacheRepository.replaceCache(subjectID: subjectID, episodeID: episodeID, records: records)
    }

    private static func finalize(items: [DanmakuItem], applyNoiseFilter: Bool) -> [DanmakuItem] {
        var result = items.filter { item in
            let trimmed = item.text.trimmingCharacters(in: .whitespacesAndNewlines)
            return !trimmed.isEmpty
        }
        result.sort { $0.playTimeMilliseconds < $1.playTimeMilliseconds }
        if applyNoiseFilter {
            result = deduplicateAdjacentBurst(result)
        }
        return result
    }

    private static func deduplicateAdjacentBurst(_ items: [DanmakuItem]) -> [DanmakuItem] {
        var lastSeenMsByText: [String: Int64] = [:]
        var filtered: [DanmakuItem] = []
        filtered.reserveCapacity(items.count)
        for item in items {
            let key = item.text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if let prevMs = lastSeenMsByText[key], item.playTimeMilliseconds - prevMs < 1_500 {
                continue
            }
            lastSeenMsByText[key] = item.playTimeMilliseconds
            filtered.append(item)
        }
        return filtered
    }

    private static func mapPoolItem(_ dto: AniDanmakuPoolItem, prefix: String) -> DanmakuItem {
        DanmakuItem(
            id: "\(prefix)-\(dto.id)",
            playTimeMilliseconds: dto.playTime,
            colorRGB: UInt32(bitPattern: Int32(dto.color)) & 0x00FFFFFF,
            text: dto.text,
            location: mapLocation(dto.location)
        )
    }

    private static func mapLocation(_ raw: AniDanmakuLocation) -> DanmakuLocation {
        switch raw {
        case .top: .top
        case .bottom: .bottom
        case .normal: .normal
        }
    }
}
