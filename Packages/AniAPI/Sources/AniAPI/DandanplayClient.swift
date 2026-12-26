import AniCore
import CryptoKit
import Foundation

// MARK: - Dandanplay Models

public struct DandanplaySearchEpisodeResponse: Codable, Equatable, Sendable {
    public let hasMore: Bool
    public let animes: [DandanplaySearchEpisodesAnime]
    public let errorCode: Int
    public let success: Bool
    public let errorMessage: String?

    public init(
        hasMore: Bool = false,
        animes: [DandanplaySearchEpisodesAnime] = [],
        errorCode: Int = 0,
        success: Bool = true,
        errorMessage: String? = nil
    ) {
        self.hasMore = hasMore
        self.animes = animes
        self.errorCode = errorCode
        self.success = success
        self.errorMessage = errorMessage
    }
}

public struct DandanplaySeasonSearchResponse: Codable, Equatable, Sendable {
    public let hasMore: Bool
    public let bangumiList: [DandanplaySearchEpisodesAnime]
    public let errorCode: Int
    public let success: Bool
    public let errorMessage: String?
}

public struct DandanplaySearchEpisodesAnime: Codable, Equatable, Sendable {
    public let animeId: Int
    public let bangumiId: Int?
    public let animeTitle: String?
    public let typeDescription: String?
    public let episodes: [DandanplaySearchEpisodeDetails]?
}

public struct DandanplaySearchEpisodeDetails: Codable, Equatable, Sendable {
    public let episodeId: Int
    public let episodeTitle: String?
    public let episodeNumber: String?
}

public struct DandanplayGetBangumiResponse: Codable, Equatable, Sendable {
    public let hasMore: Bool?
    public let bangumi: DandanplayBangumiDetails?
    public let errorCode: Int
    public let success: Bool
    public let errorMessage: String?
}

public struct DandanplayBangumiDetails: Codable, Equatable, Sendable {
    public let type: String
    public let typeDescription: String?
    public let titles: [DandanplayBangumiTitle]?
    public let episodes: [DandanplayBangumiEpisode]?
    public let summary: String?
    public let metadata: [String]?
    public let animeTitle: String?
}

public struct DandanplayBangumiTitle: Codable, Equatable, Sendable {
    public let language: String?
    public let title: String?
}

public struct DandanplayBangumiEpisode: Codable, Equatable, Sendable {
    public let episodeId: Int64
    public let episodeTitle: String?
    public let episodeNumber: String?
    public let lastWatched: String?
    public let airDate: String?
}

public struct DandanplayEpisodeMatch: Codable, Equatable, Sendable {
    public let animeId: Int64
    public let animeTitle: String?
    public let episodeId: Int64
    public let episodeTitle: String?
    public let shift: Double
    public let type: String
    public let typeDescription: String?
}

public struct DandanplayMatchVideoResponse: Codable, Equatable, Sendable {
    public let isMatched: Bool
    public let matches: [DandanplayEpisodeMatch]?
    public let errorCode: Int
    public let success: Bool
    public let errorMessage: String?
}

public struct DandanplayDanmakuRaw: Codable, Equatable, Sendable {
    public let cid: Int64
    public let p: String
    public let m: String

    public init(cid: Int64, p: String, m: String) {
        self.cid = cid
        self.p = p
        self.m = m
    }
}

public struct DandanplayDanmakuListResponse: Codable, Equatable, Sendable {
    public let count: Int
    public let comments: [DandanplayDanmakuRaw]
}

// MARK: - Signed Dandanplay v2 Client

/// Direct Dandanplay API v2 client using SHA-256 request signatures (`X-AppId`, `X-Timestamp`, `X-Signature`).
public struct DandanplayClient: Sendable {
    private let client: AniHTTPClient
    private let appID: String
    private let appSecret: String
    private let timeout: TimeInterval

    public init(
        client: AniHTTPClient,
        appID: String,
        appSecret: String,
        timeout: TimeInterval = 60
    ) {
        self.client = client
        self.appID = appID
        self.appSecret = appSecret
        self.timeout = timeout
    }

    public static func generateSignature(
        appID: String,
        timestampSeconds: Int64,
        encodedPath: String,
        appSecret: String
    ) -> String {
        let payload = "\(appID)\(timestampSeconds)\(encodedPath)\(appSecret)"
        let digest = SHA256.hash(data: Data(payload.utf8))
        return Data(digest).base64EncodedString()
    }

    public func getSeasonAnimeList(year: Int, month: Int) async throws -> DandanplaySeasonSearchResponse {
        let path = "/api/v2/bangumi/season/anime/\(year)/\(month)"
        return try await sendSignedJSON(method: .get, path: path)
    }

    public func searchSubject(keyword: String) async throws -> DandanplaySearchEpisodeResponse {
        let path = "/api/v2/search/anime"
        let response = try await sendSigned(
            method: .get,
            path: path,
            queryItems: [URLQueryItem(name: "keyword", value: keyword)]
        )
        if response.statusCode == 404 {
            return DandanplaySearchEpisodeResponse()
        }
        guard response.isSuccess else {
            throw AniHTTPError.httpError(
                statusCode: response.statusCode,
                errorCode: nil,
                bodyPreview: String(data: response.body.prefix(256), encoding: .utf8) ?? ""
            )
        }
        return try JSONDecoder.aniDefault.decode(DandanplaySearchEpisodeResponse.self, from: response.body)
    }

    public func searchEpisode(anime: String, episode: String?) async throws -> DandanplaySearchEpisodeResponse {
        var query = [URLQueryItem(name: "anime", value: anime)]
        if let episode {
            query.append(URLQueryItem(name: "episode", value: episode))
        }
        return try await sendSignedJSON(method: .get, path: "/api/v2/search/episodes", queryItems: query)
    }

    public func getBangumiEpisodes(bangumiID: Int) async throws -> DandanplayGetBangumiResponse {
        try await sendSignedJSON(method: .get, path: "/api/v2/bangumi/\(bangumiID)")
    }

    public func getBangumiEpisodesByBgmtvSubjectID(_ subjectID: Int) async throws -> DandanplayGetBangumiResponse {
        try await sendSignedJSON(method: .get, path: "/api/v2/bangumi/bgmtv/\(subjectID)")
    }

    public func matchVideo(
        fileName: String,
        fileSize: Int64?,
        videoDurationSeconds: Int64
    ) async throws -> DandanplayMatchVideoResponse {
        struct MatchBody: Encodable {
            let fileName: String
            let fileSize: Int64?
            let videoDuration: Int64
            let matchMode: String
        }
        let body = try JSONEncoder.aniDefault.encode(
            MatchBody(
                fileName: fileName,
                fileSize: fileSize,
                videoDuration: videoDurationSeconds,
                matchMode: "fileNameOnly"
            )
        )
        return try await sendSignedJSON(
            method: .post,
            path: "/api/v2/match",
            body: body,
            contentType: "application/json"
        )
    }

    public func getDanmakuList(episodeID: Int64) async throws -> [DandanplayDanmakuRaw] {
        let path = "/api/v2/comment/\(episodeID)"
        let query = [
            URLQueryItem(name: "chConvert", value: "0"),
            URLQueryItem(name: "withRelated", value: "true"),
        ]
        var lastError: Error?
        for attempt in 0..<2 {
            do {
                let response: DandanplayDanmakuListResponse = try await sendSignedJSON(
                    method: .get,
                    path: path,
                    queryItems: query
                )
                return response.comments
            } catch {
                lastError = error
                if attempt == 0 {
                    try? await Task.sleep(for: .milliseconds(300))
                }
            }
        }
        throw lastError!
    }

    private func sendSigned(
        method: HTTPMethod,
        path: String,
        queryItems: [URLQueryItem] = [],
        body: Data? = nil,
        contentType: String? = nil
    ) async throws -> AniHTTPResponse {
        let timestamp = Int64(Date().timeIntervalSince1970)
        let signature = Self.generateSignature(
            appID: appID,
            timestampSeconds: timestamp,
            encodedPath: path,
            appSecret: appSecret
        )
        var headers: [String: String] = [
            "Accept": "application/json",
            "X-AppId": appID,
            "X-Timestamp": String(timestamp),
            "X-Signature": signature,
        ]
        if let contentType {
            headers["Content-Type"] = contentType
        }
        let fullURL = AniAPIConfiguration.dandanplayBaseURL.absoluteString + path
        return try await client.send(
            AniHTTPRequest(
                method: method,
                pathOrURL: fullURL,
                queryItems: queryItems,
                headers: headers,
                body: body,
                requiresAuth: false,
                useAniServerFailover: false,
                attachInstallID: false,
                timeout: timeout
            )
        )
    }

    private func sendSignedJSON<T: Decodable>(
        method: HTTPMethod,
        path: String,
        queryItems: [URLQueryItem] = [],
        body: Data? = nil,
        contentType: String? = nil
    ) async throws -> T {
        let response = try await sendSigned(
            method: method,
            path: path,
            queryItems: queryItems,
            body: body,
            contentType: contentType
        )
        guard response.isSuccess else {
            throw AniHTTPError.httpError(
                statusCode: response.statusCode,
                errorCode: nil,
                bodyPreview: String(data: response.body.prefix(256), encoding: .utf8) ?? ""
            )
        }
        return try JSONDecoder.aniDefault.decode(T.self, from: response.body)
    }
}
