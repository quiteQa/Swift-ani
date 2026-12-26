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

/// Multi-source danmaku loader combining Animeko Danmaku v2 API and server-filtered Dandanplay pools.
public actor DanmakuLoader {
    private let api: AniAPIServices
    private let dandanplayClient: DandanplayClient?

    public init(api: AniAPIServices, dandanplayClient: DandanplayClient? = nil) {
        self.api = api
        self.dandanplayClient = dandanplayClient
    }

    public func fetchEpisodeDanmaku(episodeID: Int64) async -> [DanmakuItem] {
        var combined: [DanmakuItem] = []

        async let aniTask: [DanmakuItem] = {
            guard let pool = try? await api.danmaku.getAniDanmaku(episodeId: episodeID) else {
                return []
            }
            return pool.items.map { Self.mapPoolItem($0, prefix: "ani") }
        }()

        async let ddpPoolTask: [DanmakuItem] = {
            guard let pool = try? await api.danmaku.getDandanplayDanmaku(episodeId: episodeID) else {
                return []
            }
            return pool.items.map { Self.mapPoolItem($0, prefix: "pool") }
        }()

        let (aniItems, poolItems) = await (aniTask, ddpPoolTask)
        combined.append(contentsOf: aniItems)
        combined.append(contentsOf: poolItems)
        combined.sort { $0.playTimeMilliseconds < $1.playTimeMilliseconds }
        return combined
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
