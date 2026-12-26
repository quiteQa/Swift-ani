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

/// Multi-source danmaku loader combining Animeko Danmaku v2 API, Dandanplay pool/manual matching,
/// and SQLite offline cache fallback.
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

    public func fetchEpisodeDanmaku(
        episodeID: Int64,
        subjectID: Int64 = 0,
        dandanplayEpisodeIDOverride: Int64? = nil,
        applyNoiseFilter: Bool = true
    ) async -> [DanmakuItem] {
        var combined: [DanmakuItem] = []

        async let aniTask: [DanmakuItem] = {
            guard let pool = try? await api.danmaku.getAniDanmaku(episodeId: episodeID) else {
                return []
            }
            return pool.items.map { Self.mapPoolItem($0, prefix: "ani") }
        }()

        async let ddpPoolTask: [DanmakuItem] = {
            if let overrideID = dandanplayEpisodeIDOverride {
                if let pool = try? await api.danmaku.getDandanplayDanmakuById(dandanplayEpisodeId: overrideID) {
                    return pool.items.map { Self.mapPoolItem($0, prefix: "ddp") }
                }
                if let ddpClient = dandanplayClient,
                   let rawList = try? await ddpClient.getDanmakuList(episodeID: overrideID) {
                    return rawList.compactMap(DandanplayDanmakuParser.parse)
                }
                return []
            }
            if let pool = try? await api.danmaku.getDandanplayDanmaku(episodeId: episodeID),
               !pool.items.isEmpty {
                return pool.items.map { Self.mapPoolItem($0, prefix: "pool") }
            }
            return []
        }()

        let (aniItems, poolItems) = await (aniTask, ddpPoolTask)
        combined.append(contentsOf: aniItems)
        combined.append(contentsOf: poolItems)
        combined.sort { $0.playTimeMilliseconds < $1.playTimeMilliseconds }

        if applyNoiseFilter {
            combined = Self.deduplicateAdjacentBurst(combined)
        }

        if !combined.isEmpty {
            if let cacheRepository {
                let records = combined.map { item in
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
            return combined
        }

        // Offline / empty network fallback to SQLite cache
        if let cacheRepository,
           let cached = try? await cacheRepository.loadCached(episodeID: episodeID),
           !cached.isEmpty {
            return cached.map { rec in
                DanmakuItem(
                    id: rec.id,
                    playTimeMilliseconds: rec.content_playTimeMillis,
                    colorRGB: UInt32(bitPattern: Int32(rec.content_color)) & 0x00FFFFFF,
                    text: rec.content_text,
                    location: DanmakuLocation(rawValue: rec.content_location) ?? .normal
                )
            }
        }

        return []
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
