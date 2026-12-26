// Auto-generated from client/src/commonMain/gen/me/him188/ani/client/apis.
// Regenerate via: node AnimekoSwift/Scripts/generate_ani_api_swift.mjs

import AniCore
import Foundation

public struct AnnouncementsAniAPI: Sendable {
    public let client: AniHTTPClient

    public init(client: AniHTTPClient) {
        self.client = client
    }

    public func getAnnouncement(announcementId: String) async throws -> AniAnnouncement {
        let request = AniHTTPRequest(
            method: .get,
            pathOrURL: "/v2/announcements/\(announcementId)",
            headers: ["Accept": "application/json"],
            requiresAuth: true
        )
        return try await client.sendJSON(request)
    }

    public func listAnnouncements(after: String? = nil, limit: Int? = nil) async throws -> AniAnnouncementPage {
        var queryItems: [URLQueryItem] = []
        if let value = after {
            queryItems.append(URLQueryItem(name: "after", value: String(describing: value)))
        }
        if let value = limit {
            queryItems.append(URLQueryItem(name: "limit", value: String(describing: value)))
        }
        let request = AniHTTPRequest(
            method: .get,
            pathOrURL: "/v2/announcements",
            queryItems: queryItems,
            headers: ["Accept": "application/json"],
            requiresAuth: true
        )
        return try await client.sendJSON(request)
    }

    public func markAllAnnouncementsRead(aniMarkAllAnnouncementsReadRequest: AniMarkAllAnnouncementsReadRequest? = nil) async throws -> AniHTTPResponse {
        let encodedBody = try aniMarkAllAnnouncementsReadRequest.map { try JSONEncoder.aniDefault.encode($0) }
        let request = AniHTTPRequest(
            method: .post,
            pathOrURL: "/v2/announcements/read-all",
            headers: ["Content-Type": "application/json", "Accept": "application/json"],
            body: encodedBody,
            requiresAuth: true
        )
        let response = try await client.send(request)
        guard response.isSuccess else {
            let preview = String(data: response.body.prefix(512), encoding: .utf8) ?? ""
            throw AniHTTPError.httpError(statusCode: response.statusCode, errorCode: response.headerValue(for: AniFailoverPolicy.errorCodeHeader), bodyPreview: preview)
        }
        return response
    }

    public func markAnnouncementsRead(aniMarkAnnouncementsReadRequest: AniMarkAnnouncementsReadRequest) async throws -> AniHTTPResponse {
        let encodedBody = try JSONEncoder.aniDefault.encode(aniMarkAnnouncementsReadRequest)
        let request = AniHTTPRequest(
            method: .post,
            pathOrURL: "/v2/announcements/read",
            headers: ["Content-Type": "application/json", "Accept": "application/json"],
            body: encodedBody,
            requiresAuth: true
        )
        let response = try await client.send(request)
        guard response.isSuccess else {
            let preview = String(data: response.body.prefix(512), encoding: .utf8) ?? ""
            throw AniHTTPError.httpError(statusCode: response.statusCode, errorCode: response.headerValue(for: AniFailoverPolicy.errorCodeHeader), bodyPreview: preview)
        }
        return response
    }
}

public struct BangumiAniAPI: Sendable {
    public let client: AniHTTPClient

    public init(client: AniHTTPClient) {
        self.client = client
    }

    public func bind(requestId: String, os: String, arch: String) async throws -> AniOAuthRedirectResponse {
        var queryItems: [URLQueryItem] = []
        queryItems.append(URLQueryItem(name: "requestId", value: String(describing: requestId)))
        queryItems.append(URLQueryItem(name: "os", value: String(describing: os)))
        queryItems.append(URLQueryItem(name: "arch", value: String(describing: arch)))
        let request = AniHTTPRequest(
            method: .get,
            pathOrURL: "/v2/users/bangumi/bind",
            queryItems: queryItems,
            headers: ["Accept": "application/json"],
            requiresAuth: true
        )
        return try await client.sendJSON(request)
    }

    public func executeSyncCommands() async throws -> AniHTTPResponse {
        let request = AniHTTPRequest(
            method: .post,
            pathOrURL: "/v2/bangumi/sync",
            headers: ["Accept": "application/json"],
            requiresAuth: true
        )
        let response = try await client.send(request)
        guard response.isSuccess else {
            let preview = String(data: response.body.prefix(512), encoding: .utf8) ?? ""
            throw AniHTTPError.httpError(statusCode: response.statusCode, errorCode: response.headerValue(for: AniFailoverPolicy.errorCodeHeader), bodyPreview: preview)
        }
        return response
    }

    public func getMergeState() async throws -> AniBangumiMergeState {
        let request = AniHTTPRequest(
            method: .get,
            pathOrURL: "/v2/bangumi/sync/merge",
            headers: ["Accept": "application/json"],
            requiresAuth: true
        )
        return try await client.sendJSON(request)
    }

    public func getMergeSummary() async throws -> AniBangumiMergeSummary {
        let request = AniHTTPRequest(
            method: .get,
            pathOrURL: "/v2/bangumi/sync/merge/summary",
            headers: ["Accept": "application/json"],
            requiresAuth: true
        )
        return try await client.sendJSON(request)
    }

    public func getToken(requestId: String) async throws -> AniUserAuthRoutingLoginResponse {
        var queryItems: [URLQueryItem] = []
        queryItems.append(URLQueryItem(name: "requestId", value: String(describing: requestId)))
        let request = AniHTTPRequest(
            method: .get,
            pathOrURL: "/v2/users/bangumi/result",
            queryItems: queryItems,
            headers: ["Accept": "application/json"],
            requiresAuth: true
        )
        return try await client.sendJSON(request)
    }

    public func listSyncCommands(offset: Int? = nil, limit: Int? = nil, sortBy: AniListSyncCommandsSortBy? = nil) async throws -> AniPaginatedResponse1BangumiSyncCommandEntity {
        var queryItems: [URLQueryItem] = []
        if let value = offset {
            queryItems.append(URLQueryItem(name: "offset", value: String(describing: value)))
        }
        if let value = limit {
            queryItems.append(URLQueryItem(name: "limit", value: String(describing: value)))
        }
        if let value = sortBy {
            queryItems.append(URLQueryItem(name: "sortBy", value: value.rawValue))
        }
        let request = AniHTTPRequest(
            method: .get,
            pathOrURL: "/v2/bangumi/sync/commands",
            queryItems: queryItems,
            headers: ["Accept": "application/json"],
            requiresAuth: true
        )
        return try await client.sendJSON(request)
    }

    public func loginWithRefreshToken(aniLoginWithRefreshTokenRequest: AniLoginWithRefreshTokenRequest) async throws -> AniUserAuthRoutingAuthenticationResponse {
        let encodedBody = try JSONEncoder.aniDefault.encode(aniLoginWithRefreshTokenRequest)
        let request = AniHTTPRequest(
            method: .post,
            pathOrURL: "/v2/users/bangumi/loginWithRefreshToken",
            headers: ["Content-Type": "application/json", "Accept": "application/json"],
            body: encodedBody,
            requiresAuth: true
        )
        return try await client.sendJSON(request)
    }

    public func oauth(requestId: String, os: String, arch: String) async throws -> AniOAuthRedirectResponse {
        var queryItems: [URLQueryItem] = []
        queryItems.append(URLQueryItem(name: "requestId", value: String(describing: requestId)))
        queryItems.append(URLQueryItem(name: "os", value: String(describing: os)))
        queryItems.append(URLQueryItem(name: "arch", value: String(describing: arch)))
        let request = AniHTTPRequest(
            method: .get,
            pathOrURL: "/v2/users/bangumi/oauth",
            queryItems: queryItems,
            headers: ["Accept": "application/json"],
            requiresAuth: true
        )
        return try await client.sendJSON(request)
    }

    public func oauthCallback(code: String, state: String) async throws -> AniHTTPResponse {
        var queryItems: [URLQueryItem] = []
        queryItems.append(URLQueryItem(name: "code", value: String(describing: code)))
        queryItems.append(URLQueryItem(name: "state", value: String(describing: state)))
        let request = AniHTTPRequest(
            method: .get,
            pathOrURL: "/v2/users/bangumi/oauth/callback",
            queryItems: queryItems,
            headers: ["Accept": "application/json"],
            requiresAuth: true
        )
        let response = try await client.send(request)
        guard response.isSuccess else {
            let preview = String(data: response.body.prefix(512), encoding: .utf8) ?? ""
            throw AniHTTPError.httpError(statusCode: response.statusCode, errorCode: response.headerValue(for: AniFailoverPolicy.errorCodeHeader), bodyPreview: preview)
        }
        return response
    }

    public func resolveMergeConflicts(aniResolveMergeConflictsRequest: AniResolveMergeConflictsRequest) async throws -> AniBangumiMergeState {
        let encodedBody = try JSONEncoder.aniDefault.encode(aniResolveMergeConflictsRequest)
        let request = AniHTTPRequest(
            method: .post,
            pathOrURL: "/v2/bangumi/sync/merge/resolve",
            headers: ["Content-Type": "application/json", "Accept": "application/json"],
            body: encodedBody,
            requiresAuth: true
        )
        return try await client.sendJSON(request)
    }

    public func unbind() async throws -> AniUserAuthRoutingAuthenticationResponse {
        let request = AniHTTPRequest(
            method: .delete,
            pathOrURL: "/v2/users/bangumi/bind",
            headers: ["Accept": "application/json"],
            requiresAuth: true
        )
        return try await client.sendJSON(request)
    }
}

public struct BangumiOAuthAniAPI: Sendable {
    public let client: AniHTTPClient

    public init(client: AniHTTPClient) {
        self.client = client
    }

    public func bangumiLogin(aniBangumiLoginRequest: AniBangumiLoginRequest? = nil) async throws -> AniBangumiLoginResponse {
        let encodedBody = try aniBangumiLoginRequest.map { try JSONEncoder.aniDefault.encode($0) }
        let request = AniHTTPRequest(
            method: .post,
            pathOrURL: "/v1/login/bangumi",
            headers: ["Content-Type": "application/json", "Accept": "application/json"],
            body: encodedBody,
            requiresAuth: false
        )
        return try await client.sendJSON(request)
    }

    public func bangumiOauthCallback(code: String, state: String) async throws -> AniHTTPResponse {
        var queryItems: [URLQueryItem] = []
        queryItems.append(URLQueryItem(name: "code", value: String(describing: code)))
        queryItems.append(URLQueryItem(name: "state", value: String(describing: state)))
        let request = AniHTTPRequest(
            method: .get,
            pathOrURL: "/v1/login/bangumi/oauth/callback",
            queryItems: queryItems,
            headers: ["Accept": "application/json"],
            requiresAuth: false
        )
        let response = try await client.send(request)
        guard response.isSuccess else {
            let preview = String(data: response.body.prefix(512), encoding: .utf8) ?? ""
            throw AniHTTPError.httpError(statusCode: response.statusCode, errorCode: response.headerValue(for: AniFailoverPolicy.errorCodeHeader), bodyPreview: preview)
        }
        return response
    }

    public func getBangumiOauthUrl(requestId: String) async throws -> AniHTTPResponse {
        var queryItems: [URLQueryItem] = []
        queryItems.append(URLQueryItem(name: "requestId", value: String(describing: requestId)))
        let request = AniHTTPRequest(
            method: .get,
            pathOrURL: "/v1/login/bangumi/oauth",
            queryItems: queryItems,
            headers: ["Accept": "application/json"],
            requiresAuth: false
        )
        let response = try await client.send(request)
        guard response.isSuccess else {
            let preview = String(data: response.body.prefix(512), encoding: .utf8) ?? ""
            throw AniHTTPError.httpError(statusCode: response.statusCode, errorCode: response.headerValue(for: AniFailoverPolicy.errorCodeHeader), bodyPreview: preview)
        }
        return response
    }

    public func getBangumiToken(requestId: String) async throws -> AniBangumiUserToken {
        var queryItems: [URLQueryItem] = []
        queryItems.append(URLQueryItem(name: "requestId", value: String(describing: requestId)))
        let request = AniHTTPRequest(
            method: .get,
            pathOrURL: "/v1/login/bangumi/oauth/token",
            queryItems: queryItems,
            headers: ["Accept": "application/json"],
            requiresAuth: false
        )
        return try await client.sendJSON(request)
    }

    public func refreshBangumiToken(aniRefreshBangumiTokenRequest: AniRefreshBangumiTokenRequest? = nil) async throws -> AniAnonymousBangumiUserToken {
        let encodedBody = try aniRefreshBangumiTokenRequest.map { try JSONEncoder.aniDefault.encode($0) }
        let request = AniHTTPRequest(
            method: .post,
            pathOrURL: "/v1/login/bangumi/oauth/refresh",
            headers: ["Content-Type": "application/json", "Accept": "application/json"],
            body: encodedBody,
            requiresAuth: false
        )
        return try await client.sendJSON(request)
    }
}

public struct CharactersAniAPI: Sendable {
    public let client: AniHTTPClient

    public init(client: AniHTTPClient) {
        self.client = client
    }

    public func addCharacterCommentReaction(characterId: Int64, commentId: String, value: String) async throws -> AniHTTPResponse {
        let request = AniHTTPRequest(
            method: .put,
            pathOrURL: "/v2/characters/\(characterId)/comments/\(commentId)/reactions/\(value)",
            headers: ["Accept": "application/json"],
            requiresAuth: true
        )
        let response = try await client.send(request)
        guard response.isSuccess else {
            let preview = String(data: response.body.prefix(512), encoding: .utf8) ?? ""
            throw AniHTTPError.httpError(statusCode: response.statusCode, errorCode: response.headerValue(for: AniFailoverPolicy.errorCodeHeader), bodyPreview: preview)
        }
        return response
    }

    public func createCharacterComment(characterId: Int64, aniCreateCharacterCommentRequest: AniCreateCharacterCommentRequest) async throws -> AniHTTPResponse {
        let encodedBody = try JSONEncoder.aniDefault.encode(aniCreateCharacterCommentRequest)
        let request = AniHTTPRequest(
            method: .post,
            pathOrURL: "/v2/characters/\(characterId)/comments",
            headers: ["Content-Type": "application/json", "Accept": "application/json"],
            body: encodedBody,
            requiresAuth: true
        )
        let response = try await client.send(request)
        guard response.isSuccess else {
            let preview = String(data: response.body.prefix(512), encoding: .utf8) ?? ""
            throw AniHTTPError.httpError(statusCode: response.statusCode, errorCode: response.headerValue(for: AniFailoverPolicy.errorCodeHeader), bodyPreview: preview)
        }
        return response
    }

    public func createCharacterReply(characterId: Int64, commentId: String, aniCreateCharacterReplyRequest: AniCreateCharacterReplyRequest) async throws -> AniHTTPResponse {
        let encodedBody = try JSONEncoder.aniDefault.encode(aniCreateCharacterReplyRequest)
        let request = AniHTTPRequest(
            method: .post,
            pathOrURL: "/v2/characters/\(characterId)/comments/\(commentId)/replies",
            headers: ["Content-Type": "application/json", "Accept": "application/json"],
            body: encodedBody,
            requiresAuth: true
        )
        let response = try await client.send(request)
        guard response.isSuccess else {
            let preview = String(data: response.body.prefix(512), encoding: .utf8) ?? ""
            throw AniHTTPError.httpError(statusCode: response.statusCode, errorCode: response.headerValue(for: AniFailoverPolicy.errorCodeHeader), bodyPreview: preview)
        }
        return response
    }

    public func deleteCharacterComment(characterId: Int64, commentId: String) async throws -> AniHTTPResponse {
        let request = AniHTTPRequest(
            method: .delete,
            pathOrURL: "/v2/characters/\(characterId)/comments/\(commentId)",
            headers: ["Accept": "application/json"],
            requiresAuth: true
        )
        let response = try await client.send(request)
        guard response.isSuccess else {
            let preview = String(data: response.body.prefix(512), encoding: .utf8) ?? ""
            throw AniHTTPError.httpError(statusCode: response.statusCode, errorCode: response.headerValue(for: AniFailoverPolicy.errorCodeHeader), bodyPreview: preview)
        }
        return response
    }

    public func getCharacterComment(characterId: Int64, commentId: String) async throws -> AniPersonComment {
        let request = AniHTTPRequest(
            method: .get,
            pathOrURL: "/v2/characters/\(characterId)/comments/\(commentId)",
            headers: ["Accept": "application/json"],
            requiresAuth: true
        )
        return try await client.sendJSON(request)
    }

    public func getCharacterComments(characterId: Int64, offset: Int? = nil, limit: Int? = nil) async throws -> AniLegacyPersonCommentsPage {
        var queryItems: [URLQueryItem] = []
        if let value = offset {
            queryItems.append(URLQueryItem(name: "offset", value: String(describing: value)))
        }
        if let value = limit {
            queryItems.append(URLQueryItem(name: "limit", value: String(describing: value)))
        }
        let request = AniHTTPRequest(
            method: .get,
            pathOrURL: "/v2/characters/\(characterId)/comments",
            queryItems: queryItems,
            headers: ["Accept": "application/json"],
            requiresAuth: true
        )
        return try await client.sendJSON(request)
    }

    public func getCharacterDetails(characterId: Int64) async throws -> AniCharacterDetails {
        let request = AniHTTPRequest(
            method: .get,
            pathOrURL: "/v2/characters/\(characterId)",
            headers: ["Accept": "application/json"],
            requiresAuth: true
        )
        return try await client.sendJSON(request)
    }

    public func getCharacterSubjects(characterId: Int64, offset: Int? = nil, limit: Int? = nil) async throws -> AniCharacterSubjectsPage {
        var queryItems: [URLQueryItem] = []
        if let value = offset {
            queryItems.append(URLQueryItem(name: "offset", value: String(describing: value)))
        }
        if let value = limit {
            queryItems.append(URLQueryItem(name: "limit", value: String(describing: value)))
        }
        let request = AniHTTPRequest(
            method: .get,
            pathOrURL: "/v2/characters/\(characterId)/subjects",
            queryItems: queryItems,
            headers: ["Accept": "application/json"],
            requiresAuth: true
        )
        return try await client.sendJSON(request)
    }

    public func listCharacterCommentReplies(characterId: Int64, commentId: String, after: String? = nil, limit: Int? = nil) async throws -> AniPersonCommentRepliesResponse {
        var queryItems: [URLQueryItem] = []
        if let value = after {
            queryItems.append(URLQueryItem(name: "after", value: String(describing: value)))
        }
        if let value = limit {
            queryItems.append(URLQueryItem(name: "limit", value: String(describing: value)))
        }
        let request = AniHTTPRequest(
            method: .get,
            pathOrURL: "/v2/characters/\(characterId)/comments/\(commentId)/replies",
            queryItems: queryItems,
            headers: ["Accept": "application/json"],
            requiresAuth: true
        )
        return try await client.sendJSON(request)
    }

    public func listCharacterComments(characterId: Int64, offset: Int? = nil, limit: Int? = nil, includeBangumi: Bool? = nil, after: String? = nil) async throws -> AniPersonCommentsResponse {
        var queryItems: [URLQueryItem] = []
        if let value = offset {
            queryItems.append(URLQueryItem(name: "offset", value: String(describing: value)))
        }
        if let value = limit {
            queryItems.append(URLQueryItem(name: "limit", value: String(describing: value)))
        }
        if let value = includeBangumi {
            queryItems.append(URLQueryItem(name: "includeBangumi", value: String(describing: value)))
        }
        if let value = after {
            queryItems.append(URLQueryItem(name: "after", value: String(describing: value)))
        }
        let request = AniHTTPRequest(
            method: .get,
            pathOrURL: "/v2/characters/\(characterId)/comments/merged",
            queryItems: queryItems,
            headers: ["Accept": "application/json"],
            requiresAuth: true
        )
        return try await client.sendJSON(request)
    }

    public func removeCharacterCommentReaction(characterId: Int64, commentId: String, value: String) async throws -> AniHTTPResponse {
        let request = AniHTTPRequest(
            method: .delete,
            pathOrURL: "/v2/characters/\(characterId)/comments/\(commentId)/reactions/\(value)",
            headers: ["Accept": "application/json"],
            requiresAuth: true
        )
        let response = try await client.send(request)
        guard response.isSuccess else {
            let preview = String(data: response.body.prefix(512), encoding: .utf8) ?? ""
            throw AniHTTPError.httpError(statusCode: response.statusCode, errorCode: response.headerValue(for: AniFailoverPolicy.errorCodeHeader), bodyPreview: preview)
        }
        return response
    }

    public func removeCharacterCommentVote(characterId: Int64, commentId: String) async throws -> AniHTTPResponse {
        let request = AniHTTPRequest(
            method: .delete,
            pathOrURL: "/v2/characters/\(characterId)/comments/\(commentId)/vote",
            headers: ["Accept": "application/json"],
            requiresAuth: true
        )
        let response = try await client.send(request)
        guard response.isSuccess else {
            let preview = String(data: response.body.prefix(512), encoding: .utf8) ?? ""
            throw AniHTTPError.httpError(statusCode: response.statusCode, errorCode: response.headerValue(for: AniFailoverPolicy.errorCodeHeader), bodyPreview: preview)
        }
        return response
    }

    public func voteCharacterComment(characterId: Int64, commentId: String, vote: AniCommentVoteValue) async throws -> AniHTTPResponse {
        let request = AniHTTPRequest(
            method: .put,
            pathOrURL: "/v2/characters/\(characterId)/comments/\(commentId)/vote/\(vote.rawValue)",
            headers: ["Accept": "application/json"],
            requiresAuth: true
        )
        let response = try await client.send(request)
        guard response.isSuccess else {
            let preview = String(data: response.body.prefix(512), encoding: .utf8) ?? ""
            throw AniHTTPError.httpError(statusCode: response.statusCode, errorCode: response.headerValue(for: AniFailoverPolicy.errorCodeHeader), bodyPreview: preview)
        }
        return response
    }
}

public struct CommentsAniAPI: Sendable {
    public let client: AniHTTPClient

    public init(client: AniHTTPClient) {
        self.client = client
    }

    public func createCommentReport(aniCreateCommentReportRequest: AniCreateCommentReportRequest) async throws -> AniHTTPResponse {
        let encodedBody = try JSONEncoder.aniDefault.encode(aniCreateCommentReportRequest)
        let request = AniHTTPRequest(
            method: .post,
            pathOrURL: "/v2/comments/reports",
            headers: ["Content-Type": "application/json", "Accept": "application/json"],
            body: encodedBody,
            requiresAuth: true
        )
        let response = try await client.send(request)
        guard response.isSuccess else {
            let preview = String(data: response.body.prefix(512), encoding: .utf8) ?? ""
            throw AniHTTPError.httpError(statusCode: response.statusCode, errorCode: response.headerValue(for: AniFailoverPolicy.errorCodeHeader), bodyPreview: preview)
        }
        return response
    }

    public func getCommentImages(ids: [String]) async throws -> AniGetCommentImagesResponse {
        var queryItems: [URLQueryItem] = []
        for item in ids {
            queryItems.append(URLQueryItem(name: "ids", value: String(describing: item)))
        }
        let request = AniHTTPRequest(
            method: .get,
            pathOrURL: "/v2/comments/images",
            queryItems: queryItems,
            headers: ["Accept": "application/json"],
            requiresAuth: true
        )
        return try await client.sendJSON(request)
    }

    public func uploadCommentImage(body: Data) async throws -> AniCommentImageInfo {
        let request = AniHTTPRequest(
            method: .post,
            pathOrURL: "/v2/comments/images",
            headers: ["Content-Type": "application/octet-stream"],
            body: body,
            requiresAuth: true
        )
        return try await client.sendJSON(request)
    }
}

public struct DanmakuAniAPI: Sendable {
    public let client: AniHTTPClient

    public init(client: AniHTTPClient) {
        self.client = client
    }

    public func getAniDanmaku(episodeId: Int64) async throws -> AniDanmakuPool {
        let request = AniHTTPRequest(
            method: .get,
            pathOrURL: "/v2/danmaku/episodes/\(episodeId)/ani",
            headers: ["Accept": "application/json"],
            requiresAuth: true
        )
        return try await client.sendJSON(request)
    }

    public func getDandanplayDanmaku(episodeId: Int64) async throws -> AniDanmakuPool {
        let request = AniHTTPRequest(
            method: .get,
            pathOrURL: "/v2/danmaku/episodes/\(episodeId)/dandanplay",
            headers: ["Accept": "application/json"],
            requiresAuth: true
        )
        return try await client.sendJSON(request)
    }

    public func getDandanplayDanmakuById(dandanplayEpisodeId: Int64) async throws -> AniDanmakuPool {
        let request = AniHTTPRequest(
            method: .get,
            pathOrURL: "/v2/danmaku/dandanplay/\(dandanplayEpisodeId)",
            headers: ["Accept": "application/json"],
            requiresAuth: true
        )
        return try await client.sendJSON(request)
    }

    public func getDanmaku(episodeId: String, maxCount: Int? = nil, fromTime: Int64? = nil, toTime: Int64? = nil) async throws -> AniDanmakuGetResponse {
        var queryItems: [URLQueryItem] = []
        if let value = maxCount {
            queryItems.append(URLQueryItem(name: "maxCount", value: String(describing: value)))
        }
        if let value = fromTime {
            queryItems.append(URLQueryItem(name: "fromTime", value: String(describing: value)))
        }
        if let value = toTime {
            queryItems.append(URLQueryItem(name: "toTime", value: String(describing: value)))
        }
        let request = AniHTTPRequest(
            method: .get,
            pathOrURL: "/v1/danmaku/\(episodeId)",
            queryItems: queryItems,
            headers: ["Accept": "application/json"],
            requiresAuth: false
        )
        return try await client.sendJSON(request)
    }

    public func postAniDanmaku(episodeId: Int64, aniPostAniDanmakuRequest: AniPostAniDanmakuRequest) async throws -> AniDanmakuPoolItem {
        let encodedBody = try JSONEncoder.aniDefault.encode(aniPostAniDanmakuRequest)
        let request = AniHTTPRequest(
            method: .post,
            pathOrURL: "/v2/danmaku/episodes/\(episodeId)/ani",
            headers: ["Content-Type": "application/json", "Accept": "application/json"],
            body: encodedBody,
            requiresAuth: true
        )
        return try await client.sendJSON(request)
    }

    public func postDanmaku(episodeId: String, aniDanmakuPostRequest: AniDanmakuPostRequest? = nil) async throws -> AniHTTPResponse {
        let encodedBody = try aniDanmakuPostRequest.map { try JSONEncoder.aniDefault.encode($0) }
        let request = AniHTTPRequest(
            method: .post,
            pathOrURL: "/v1/danmaku/\(episodeId)",
            headers: ["Content-Type": "application/json", "Accept": "application/json"],
            body: encodedBody,
            requiresAuth: true
        )
        let response = try await client.send(request)
        guard response.isSuccess else {
            let preview = String(data: response.body.prefix(512), encoding: .utf8) ?? ""
            throw AniHTTPError.httpError(statusCode: response.statusCode, errorCode: response.headerValue(for: AniFailoverPolicy.errorCodeHeader), bodyPreview: preview)
        }
        return response
    }
}

public struct DeveloperVerificationAniAPI: Sendable {
    public let client: AniHTTPClient

    public init(client: AniHTTPClient) {
        self.client = client
    }

    public func applyForDeveloperVerification() async throws -> AniDeveloperVerificationState {
        let request = AniHTTPRequest(
            method: .post,
            pathOrURL: "/v2/users/developer-verification/apply",
            headers: ["Accept": "application/json"],
            requiresAuth: true
        )
        return try await client.sendJSON(request)
    }

    public func getDeveloperVerificationState() async throws -> AniDeveloperVerificationState {
        let request = AniHTTPRequest(
            method: .get,
            pathOrURL: "/v2/users/developer-verification/state",
            headers: ["Accept": "application/json"],
            requiresAuth: true
        )
        return try await client.sendJSON(request)
    }
}

public struct EpisodesAniAPI: Sendable {
    public let client: AniHTTPClient

    public init(client: AniHTTPClient) {
        self.client = client
    }

    public func addEpisodeCommentReaction(episodeId: Int64, commentId: String, value: String) async throws -> AniHTTPResponse {
        let request = AniHTTPRequest(
            method: .put,
            pathOrURL: "/v2/episodes/\(episodeId)/comments/\(commentId)/reactions/\(value)",
            headers: ["Accept": "application/json"],
            requiresAuth: true
        )
        let response = try await client.send(request)
        guard response.isSuccess else {
            let preview = String(data: response.body.prefix(512), encoding: .utf8) ?? ""
            throw AniHTTPError.httpError(statusCode: response.statusCode, errorCode: response.headerValue(for: AniFailoverPolicy.errorCodeHeader), bodyPreview: preview)
        }
        return response
    }

    public func createEpisodeComment(episodeId: Int64, aniCreateEpisodeCommentRequest: AniCreateEpisodeCommentRequest) async throws -> AniHTTPResponse {
        let encodedBody = try JSONEncoder.aniDefault.encode(aniCreateEpisodeCommentRequest)
        let request = AniHTTPRequest(
            method: .post,
            pathOrURL: "/v2/episodes/\(episodeId)/comments",
            headers: ["Content-Type": "application/json", "Accept": "application/json"],
            body: encodedBody,
            requiresAuth: true
        )
        let response = try await client.send(request)
        guard response.isSuccess else {
            let preview = String(data: response.body.prefix(512), encoding: .utf8) ?? ""
            throw AniHTTPError.httpError(statusCode: response.statusCode, errorCode: response.headerValue(for: AniFailoverPolicy.errorCodeHeader), bodyPreview: preview)
        }
        return response
    }

    public func createEpisodeReply(episodeId: Int64, commentId: String, aniCreateEpisodeReplyRequest: AniCreateEpisodeReplyRequest) async throws -> AniHTTPResponse {
        let encodedBody = try JSONEncoder.aniDefault.encode(aniCreateEpisodeReplyRequest)
        let request = AniHTTPRequest(
            method: .post,
            pathOrURL: "/v2/episodes/\(episodeId)/comments/\(commentId)/replies",
            headers: ["Content-Type": "application/json", "Accept": "application/json"],
            body: encodedBody,
            requiresAuth: true
        )
        let response = try await client.send(request)
        guard response.isSuccess else {
            let preview = String(data: response.body.prefix(512), encoding: .utf8) ?? ""
            throw AniHTTPError.httpError(statusCode: response.statusCode, errorCode: response.headerValue(for: AniFailoverPolicy.errorCodeHeader), bodyPreview: preview)
        }
        return response
    }

    public func deleteEpisodeComment(episodeId: Int64, commentId: String) async throws -> AniHTTPResponse {
        let request = AniHTTPRequest(
            method: .delete,
            pathOrURL: "/v2/episodes/\(episodeId)/comments/\(commentId)",
            headers: ["Accept": "application/json"],
            requiresAuth: true
        )
        let response = try await client.send(request)
        guard response.isSuccess else {
            let preview = String(data: response.body.prefix(512), encoding: .utf8) ?? ""
            throw AniHTTPError.httpError(statusCode: response.statusCode, errorCode: response.headerValue(for: AniFailoverPolicy.errorCodeHeader), bodyPreview: preview)
        }
        return response
    }

    public func getAutoSkipRules(episodeId: Int64) async throws -> AniAutoSkipRuleCalculatorAutoSkipRules {
        let request = AniHTTPRequest(
            method: .get,
            pathOrURL: "/v2/episodes/\(episodeId)/auto-skip",
            headers: ["Accept": "application/json"],
            requiresAuth: true
        )
        return try await client.sendJSON(request)
    }

    public func getEpisode(episodeId: Int64) async throws -> AniEpisodeCollection {
        let request = AniHTTPRequest(
            method: .get,
            pathOrURL: "/v2/episodes/\(episodeId)",
            headers: ["Accept": "application/json"],
            requiresAuth: true
        )
        return try await client.sendJSON(request)
    }

    public func getEpisodeComment(episodeId: Int64, commentId: String) async throws -> AniEpisodeComment {
        let request = AniHTTPRequest(
            method: .get,
            pathOrURL: "/v2/episodes/\(episodeId)/comments/\(commentId)",
            headers: ["Accept": "application/json"],
            requiresAuth: true
        )
        return try await client.sendJSON(request)
    }

    public func listEpisodeCommentReplies(episodeId: Int64, commentId: String, after: String? = nil, limit: Int? = nil) async throws -> AniEpisodeCommentRepliesResponse {
        var queryItems: [URLQueryItem] = []
        if let value = after {
            queryItems.append(URLQueryItem(name: "after", value: String(describing: value)))
        }
        if let value = limit {
            queryItems.append(URLQueryItem(name: "limit", value: String(describing: value)))
        }
        let request = AniHTTPRequest(
            method: .get,
            pathOrURL: "/v2/episodes/\(episodeId)/comments/\(commentId)/replies",
            queryItems: queryItems,
            headers: ["Accept": "application/json"],
            requiresAuth: true
        )
        return try await client.sendJSON(request)
    }

    public func listEpisodeComments(episodeId: Int64, offset: Int? = nil, limit: Int? = nil, includeBangumi: Bool? = nil, after: String? = nil) async throws -> AniEpisodeCommentsResponse {
        var queryItems: [URLQueryItem] = []
        if let value = offset {
            queryItems.append(URLQueryItem(name: "offset", value: String(describing: value)))
        }
        if let value = limit {
            queryItems.append(URLQueryItem(name: "limit", value: String(describing: value)))
        }
        if let value = includeBangumi {
            queryItems.append(URLQueryItem(name: "includeBangumi", value: String(describing: value)))
        }
        if let value = after {
            queryItems.append(URLQueryItem(name: "after", value: String(describing: value)))
        }
        let request = AniHTTPRequest(
            method: .get,
            pathOrURL: "/v2/episodes/\(episodeId)/comments",
            queryItems: queryItems,
            headers: ["Accept": "application/json"],
            requiresAuth: true
        )
        return try await client.sendJSON(request)
    }

    public func removeEpisodeCommentReaction(episodeId: Int64, commentId: String, value: String) async throws -> AniHTTPResponse {
        let request = AniHTTPRequest(
            method: .delete,
            pathOrURL: "/v2/episodes/\(episodeId)/comments/\(commentId)/reactions/\(value)",
            headers: ["Accept": "application/json"],
            requiresAuth: true
        )
        let response = try await client.send(request)
        guard response.isSuccess else {
            let preview = String(data: response.body.prefix(512), encoding: .utf8) ?? ""
            throw AniHTTPError.httpError(statusCode: response.statusCode, errorCode: response.headerValue(for: AniFailoverPolicy.errorCodeHeader), bodyPreview: preview)
        }
        return response
    }

    public func removeEpisodeCommentVote(episodeId: Int64, commentId: String) async throws -> AniHTTPResponse {
        let request = AniHTTPRequest(
            method: .delete,
            pathOrURL: "/v2/episodes/\(episodeId)/comments/\(commentId)/vote",
            headers: ["Accept": "application/json"],
            requiresAuth: true
        )
        let response = try await client.send(request)
        guard response.isSuccess else {
            let preview = String(data: response.body.prefix(512), encoding: .utf8) ?? ""
            throw AniHTTPError.httpError(statusCode: response.statusCode, errorCode: response.headerValue(for: AniFailoverPolicy.errorCodeHeader), bodyPreview: preview)
        }
        return response
    }

    public func reportAutoSkip(episodeId: Int64, aniReportAutoSkipRequest: AniReportAutoSkipRequest) async throws -> AniHTTPResponse {
        let encodedBody = try JSONEncoder.aniDefault.encode(aniReportAutoSkipRequest)
        let request = AniHTTPRequest(
            method: .post,
            pathOrURL: "/v2/episodes/\(episodeId)/skip-history",
            headers: ["Content-Type": "application/json", "Accept": "application/json"],
            body: encodedBody,
            requiresAuth: true
        )
        let response = try await client.send(request)
        guard response.isSuccess else {
            let preview = String(data: response.body.prefix(512), encoding: .utf8) ?? ""
            throw AniHTTPError.httpError(statusCode: response.statusCode, errorCode: response.headerValue(for: AniFailoverPolicy.errorCodeHeader), bodyPreview: preview)
        }
        return response
    }

    public func voteEpisodeComment(episodeId: Int64, commentId: String, vote: AniCommentVoteValue) async throws -> AniHTTPResponse {
        let request = AniHTTPRequest(
            method: .put,
            pathOrURL: "/v2/episodes/\(episodeId)/comments/\(commentId)/vote/\(vote.rawValue)",
            headers: ["Accept": "application/json"],
            requiresAuth: true
        )
        let response = try await client.send(request)
        guard response.isSuccess else {
            let preview = String(data: response.body.prefix(512), encoding: .utf8) ?? ""
            throw AniHTTPError.httpError(statusCode: response.statusCode, errorCode: response.headerValue(for: AniFailoverPolicy.errorCodeHeader), bodyPreview: preview)
        }
        return response
    }
}

public struct FeatureFlagsAniAPI: Sendable {
    public let client: AniHTTPClient

    public init(client: AniHTTPClient) {
        self.client = client
    }

    public func getFeatureFlag(key: String) async throws -> [String: AnyCodable] {
        let request = AniHTTPRequest(
            method: .get,
            pathOrURL: "/v2/feature-flags/\(key)",
            headers: ["Accept": "application/json"],
            requiresAuth: true
        )
        return try await client.sendJSON(request)
    }
}

public struct HomeAniAPI: Sendable {
    public let client: AniHTTPClient

    public init(client: AniHTTPClient) {
        self.client = client
    }

    public func getHomeRecommendations(offset: Int? = nil, limit: Int? = nil) async throws -> AniHomeRecommendationsResponse {
        var queryItems: [URLQueryItem] = []
        if let value = offset {
            queryItems.append(URLQueryItem(name: "offset", value: String(describing: value)))
        }
        if let value = limit {
            queryItems.append(URLQueryItem(name: "limit", value: String(describing: value)))
        }
        let request = AniHTTPRequest(
            method: .get,
            pathOrURL: "/v2/home/recommendations",
            queryItems: queryItems,
            headers: ["Accept": "application/json"],
            requiresAuth: true
        )
        return try await client.sendJSON(request)
    }
}

public struct ImagesAniAPI: Sendable {
    public let client: AniHTTPClient

    public init(client: AniHTTPClient) {
        self.client = client
    }

    public func getCharacterImage(characterId: Int64, size: String? = nil) async throws -> AniHTTPResponse {
        var queryItems: [URLQueryItem] = []
        if let value = size {
            queryItems.append(URLQueryItem(name: "size", value: String(describing: value)))
        }
        let request = AniHTTPRequest(
            method: .get,
            pathOrURL: "/v2/characters/\(characterId)/image",
            queryItems: queryItems,
            headers: ["Accept": "application/json"],
            requiresAuth: true
        )
        let response = try await client.send(request)
        guard response.isSuccess else {
            let preview = String(data: response.body.prefix(512), encoding: .utf8) ?? ""
            throw AniHTTPError.httpError(statusCode: response.statusCode, errorCode: response.headerValue(for: AniFailoverPolicy.errorCodeHeader), bodyPreview: preview)
        }
        return response
    }

    public func getPersonImage(personId: Int64, size: String? = nil) async throws -> AniHTTPResponse {
        var queryItems: [URLQueryItem] = []
        if let value = size {
            queryItems.append(URLQueryItem(name: "size", value: String(describing: value)))
        }
        let request = AniHTTPRequest(
            method: .get,
            pathOrURL: "/v2/persons/\(personId)/image",
            queryItems: queryItems,
            headers: ["Accept": "application/json"],
            requiresAuth: true
        )
        let response = try await client.send(request)
        guard response.isSuccess else {
            let preview = String(data: response.body.prefix(512), encoding: .utf8) ?? ""
            throw AniHTTPError.httpError(statusCode: response.statusCode, errorCode: response.headerValue(for: AniFailoverPolicy.errorCodeHeader), bodyPreview: preview)
        }
        return response
    }
}

public struct NotificationsAniAPI: Sendable {
    public let client: AniHTTPClient

    public init(client: AniHTTPClient) {
        self.client = client
    }

    public func getNotification(notificationId: String) async throws -> AniNotification {
        let request = AniHTTPRequest(
            method: .get,
            pathOrURL: "/v2/notifications/\(notificationId)",
            headers: ["Accept": "application/json"],
            requiresAuth: true
        )
        return try await client.sendJSON(request)
    }

    public func getNotificationUnreadSummary(categories: [String]? = nil, excludeTypes: [String]? = nil) async throws -> AniNotificationUnreadSummary {
        var queryItems: [URLQueryItem] = []
        if let value = categories {
            for item in value {
                queryItems.append(URLQueryItem(name: "categories", value: String(describing: item)))
            }
        }
        if let value = excludeTypes {
            for item in value {
                queryItems.append(URLQueryItem(name: "excludeTypes", value: String(describing: item)))
            }
        }
        let request = AniHTTPRequest(
            method: .get,
            pathOrURL: "/v2/notifications/unread-summary",
            queryItems: queryItems,
            headers: ["Accept": "application/json"],
            requiresAuth: true
        )
        return try await client.sendJSON(request)
    }

    public func listNotifications(category: String, excludeTypes: [String]? = nil, after: String? = nil, limit: Int? = nil) async throws -> AniNotificationPage {
        var queryItems: [URLQueryItem] = []
        if let value = excludeTypes {
            for item in value {
                queryItems.append(URLQueryItem(name: "excludeTypes", value: String(describing: item)))
            }
        }
        queryItems.append(URLQueryItem(name: "category", value: String(describing: category)))
        if let value = after {
            queryItems.append(URLQueryItem(name: "after", value: String(describing: value)))
        }
        if let value = limit {
            queryItems.append(URLQueryItem(name: "limit", value: String(describing: value)))
        }
        let request = AniHTTPRequest(
            method: .get,
            pathOrURL: "/v2/notifications",
            queryItems: queryItems,
            headers: ["Accept": "application/json"],
            requiresAuth: true
        )
        return try await client.sendJSON(request)
    }

    public func markAllNotificationsRead(aniMarkAllNotificationsReadRequest: AniMarkAllNotificationsReadRequest) async throws -> AniHTTPResponse {
        let encodedBody = try JSONEncoder.aniDefault.encode(aniMarkAllNotificationsReadRequest)
        let request = AniHTTPRequest(
            method: .post,
            pathOrURL: "/v2/notifications/read-all",
            headers: ["Content-Type": "application/json", "Accept": "application/json"],
            body: encodedBody,
            requiresAuth: true
        )
        let response = try await client.send(request)
        guard response.isSuccess else {
            let preview = String(data: response.body.prefix(512), encoding: .utf8) ?? ""
            throw AniHTTPError.httpError(statusCode: response.statusCode, errorCode: response.headerValue(for: AniFailoverPolicy.errorCodeHeader), bodyPreview: preview)
        }
        return response
    }

    public func markNotificationsRead(aniMarkNotificationsReadRequest: AniMarkNotificationsReadRequest) async throws -> AniHTTPResponse {
        let encodedBody = try JSONEncoder.aniDefault.encode(aniMarkNotificationsReadRequest)
        let request = AniHTTPRequest(
            method: .post,
            pathOrURL: "/v2/notifications/read",
            headers: ["Content-Type": "application/json", "Accept": "application/json"],
            body: encodedBody,
            requiresAuth: true
        )
        let response = try await client.send(request)
        guard response.isSuccess else {
            let preview = String(data: response.body.prefix(512), encoding: .utf8) ?? ""
            throw AniHTTPError.httpError(statusCode: response.statusCode, errorCode: response.headerValue(for: AniFailoverPolicy.errorCodeHeader), bodyPreview: preview)
        }
        return response
    }
}

public struct OAuthAniAPI: Sendable {
    public let client: AniHTTPClient

    public init(client: AniHTTPClient) {
        self.client = client
    }

    public func callback(provider: String, state: String, code: String? = nil, error: String? = nil) async throws -> AniHTTPResponse {
        var queryItems: [URLQueryItem] = []
        queryItems.append(URLQueryItem(name: "state", value: String(describing: state)))
        if let value = code {
            queryItems.append(URLQueryItem(name: "code", value: String(describing: value)))
        }
        if let value = error {
            queryItems.append(URLQueryItem(name: "error", value: String(describing: value)))
        }
        let request = AniHTTPRequest(
            method: .get,
            pathOrURL: "/v2/users/oauth/\(provider)/callback",
            queryItems: queryItems,
            headers: ["Accept": "application/json"],
            requiresAuth: true
        )
        let response = try await client.send(request)
        guard response.isSuccess else {
            let preview = String(data: response.body.prefix(512), encoding: .utf8) ?? ""
            throw AniHTTPError.httpError(statusCode: response.statusCode, errorCode: response.headerValue(for: AniFailoverPolicy.errorCodeHeader), bodyPreview: preview)
        }
        return response
    }

    public func getProviders() async throws -> AniOAuthProvidersResponse {
        let request = AniHTTPRequest(
            method: .get,
            pathOrURL: "/v2/users/oauth/providers",
            headers: ["Accept": "application/json"],
            requiresAuth: true
        )
        return try await client.sendJSON(request)
    }

    public func getResult(requestId: String) async throws -> AniUserAuthRoutingLoginResponse {
        var queryItems: [URLQueryItem] = []
        queryItems.append(URLQueryItem(name: "requestId", value: String(describing: requestId)))
        let request = AniHTTPRequest(
            method: .get,
            pathOrURL: "/v2/users/oauth/result",
            queryItems: queryItems,
            headers: ["Accept": "application/json"],
            requiresAuth: true
        )
        return try await client.sendJSON(request)
    }

    public func removeBind(provider: String) async throws -> AniUserAuthRoutingAuthenticationResponse {
        let request = AniHTTPRequest(
            method: .delete,
            pathOrURL: "/v2/users/oauth/\(provider)/bind",
            headers: ["Accept": "application/json"],
            requiresAuth: true
        )
        return try await client.sendJSON(request)
    }

    public func startBind(provider: String, requestId: String, os: String, arch: String) async throws -> AniOAuthRedirectResponse {
        var queryItems: [URLQueryItem] = []
        queryItems.append(URLQueryItem(name: "requestId", value: String(describing: requestId)))
        queryItems.append(URLQueryItem(name: "os", value: String(describing: os)))
        queryItems.append(URLQueryItem(name: "arch", value: String(describing: arch)))
        let request = AniHTTPRequest(
            method: .get,
            pathOrURL: "/v2/users/oauth/\(provider)/bind",
            queryItems: queryItems,
            headers: ["Accept": "application/json"],
            requiresAuth: true
        )
        return try await client.sendJSON(request)
    }

    public func startLogin(provider: String, requestId: String, os: String, arch: String) async throws -> AniOAuthRedirectResponse {
        var queryItems: [URLQueryItem] = []
        queryItems.append(URLQueryItem(name: "requestId", value: String(describing: requestId)))
        queryItems.append(URLQueryItem(name: "os", value: String(describing: os)))
        queryItems.append(URLQueryItem(name: "arch", value: String(describing: arch)))
        let request = AniHTTPRequest(
            method: .get,
            pathOrURL: "/v2/users/oauth/\(provider)/login",
            queryItems: queryItems,
            headers: ["Accept": "application/json"],
            requiresAuth: true
        )
        return try await client.sendJSON(request)
    }
}

public struct PeerFilterRuleAniAPI: Sendable {
    public let client: AniHTTPClient

    public init(client: AniHTTPClient) {
        self.client = client
    }

    public func get() async throws -> AniPeerFilterRule {
        let request = AniHTTPRequest(
            method: .get,
            pathOrURL: "/v2/pfrule",
            headers: ["Accept": "application/json"],
            requiresAuth: true
        )
        return try await client.sendJSON(request)
    }
}

public struct PersonsAniAPI: Sendable {
    public let client: AniHTTPClient

    public init(client: AniHTTPClient) {
        self.client = client
    }

    public func addPersonCommentReaction(personId: Int64, commentId: String, value: String) async throws -> AniHTTPResponse {
        let request = AniHTTPRequest(
            method: .put,
            pathOrURL: "/v2/persons/\(personId)/comments/\(commentId)/reactions/\(value)",
            headers: ["Accept": "application/json"],
            requiresAuth: true
        )
        let response = try await client.send(request)
        guard response.isSuccess else {
            let preview = String(data: response.body.prefix(512), encoding: .utf8) ?? ""
            throw AniHTTPError.httpError(statusCode: response.statusCode, errorCode: response.headerValue(for: AniFailoverPolicy.errorCodeHeader), bodyPreview: preview)
        }
        return response
    }

    public func createPersonComment(personId: Int64, aniCreatePersonCommentRequest: AniCreatePersonCommentRequest) async throws -> AniHTTPResponse {
        let encodedBody = try JSONEncoder.aniDefault.encode(aniCreatePersonCommentRequest)
        let request = AniHTTPRequest(
            method: .post,
            pathOrURL: "/v2/persons/\(personId)/comments",
            headers: ["Content-Type": "application/json", "Accept": "application/json"],
            body: encodedBody,
            requiresAuth: true
        )
        let response = try await client.send(request)
        guard response.isSuccess else {
            let preview = String(data: response.body.prefix(512), encoding: .utf8) ?? ""
            throw AniHTTPError.httpError(statusCode: response.statusCode, errorCode: response.headerValue(for: AniFailoverPolicy.errorCodeHeader), bodyPreview: preview)
        }
        return response
    }

    public func createPersonReply(personId: Int64, commentId: String, aniCreatePersonReplyRequest: AniCreatePersonReplyRequest) async throws -> AniHTTPResponse {
        let encodedBody = try JSONEncoder.aniDefault.encode(aniCreatePersonReplyRequest)
        let request = AniHTTPRequest(
            method: .post,
            pathOrURL: "/v2/persons/\(personId)/comments/\(commentId)/replies",
            headers: ["Content-Type": "application/json", "Accept": "application/json"],
            body: encodedBody,
            requiresAuth: true
        )
        let response = try await client.send(request)
        guard response.isSuccess else {
            let preview = String(data: response.body.prefix(512), encoding: .utf8) ?? ""
            throw AniHTTPError.httpError(statusCode: response.statusCode, errorCode: response.headerValue(for: AniFailoverPolicy.errorCodeHeader), bodyPreview: preview)
        }
        return response
    }

    public func deletePersonComment(personId: Int64, commentId: String) async throws -> AniHTTPResponse {
        let request = AniHTTPRequest(
            method: .delete,
            pathOrURL: "/v2/persons/\(personId)/comments/\(commentId)",
            headers: ["Accept": "application/json"],
            requiresAuth: true
        )
        let response = try await client.send(request)
        guard response.isSuccess else {
            let preview = String(data: response.body.prefix(512), encoding: .utf8) ?? ""
            throw AniHTTPError.httpError(statusCode: response.statusCode, errorCode: response.headerValue(for: AniFailoverPolicy.errorCodeHeader), bodyPreview: preview)
        }
        return response
    }

    public func getPersonCasts(personId: Int64, offset: Int? = nil, limit: Int? = nil) async throws -> AniPersonCastsPage {
        var queryItems: [URLQueryItem] = []
        if let value = offset {
            queryItems.append(URLQueryItem(name: "offset", value: String(describing: value)))
        }
        if let value = limit {
            queryItems.append(URLQueryItem(name: "limit", value: String(describing: value)))
        }
        let request = AniHTTPRequest(
            method: .get,
            pathOrURL: "/v2/persons/\(personId)/casts",
            queryItems: queryItems,
            headers: ["Accept": "application/json"],
            requiresAuth: true
        )
        return try await client.sendJSON(request)
    }

    public func getPersonComment(personId: Int64, commentId: String) async throws -> AniPersonComment {
        let request = AniHTTPRequest(
            method: .get,
            pathOrURL: "/v2/persons/\(personId)/comments/\(commentId)",
            headers: ["Accept": "application/json"],
            requiresAuth: true
        )
        return try await client.sendJSON(request)
    }

    public func getPersonComments(personId: Int64, offset: Int? = nil, limit: Int? = nil) async throws -> AniLegacyPersonCommentsPage {
        var queryItems: [URLQueryItem] = []
        if let value = offset {
            queryItems.append(URLQueryItem(name: "offset", value: String(describing: value)))
        }
        if let value = limit {
            queryItems.append(URLQueryItem(name: "limit", value: String(describing: value)))
        }
        let request = AniHTTPRequest(
            method: .get,
            pathOrURL: "/v2/persons/\(personId)/comments",
            queryItems: queryItems,
            headers: ["Accept": "application/json"],
            requiresAuth: true
        )
        return try await client.sendJSON(request)
    }

    public func getPersonDetails(personId: Int64) async throws -> AniPersonDetails {
        let request = AniHTTPRequest(
            method: .get,
            pathOrURL: "/v2/persons/\(personId)",
            headers: ["Accept": "application/json"],
            requiresAuth: true
        )
        return try await client.sendJSON(request)
    }

    public func getPersonWorks(personId: Int64, offset: Int? = nil, limit: Int? = nil) async throws -> AniPersonWorksPage {
        var queryItems: [URLQueryItem] = []
        if let value = offset {
            queryItems.append(URLQueryItem(name: "offset", value: String(describing: value)))
        }
        if let value = limit {
            queryItems.append(URLQueryItem(name: "limit", value: String(describing: value)))
        }
        let request = AniHTTPRequest(
            method: .get,
            pathOrURL: "/v2/persons/\(personId)/works",
            queryItems: queryItems,
            headers: ["Accept": "application/json"],
            requiresAuth: true
        )
        return try await client.sendJSON(request)
    }

    public func listPersonCommentReplies(personId: Int64, commentId: String, after: String? = nil, limit: Int? = nil) async throws -> AniPersonCommentRepliesResponse {
        var queryItems: [URLQueryItem] = []
        if let value = after {
            queryItems.append(URLQueryItem(name: "after", value: String(describing: value)))
        }
        if let value = limit {
            queryItems.append(URLQueryItem(name: "limit", value: String(describing: value)))
        }
        let request = AniHTTPRequest(
            method: .get,
            pathOrURL: "/v2/persons/\(personId)/comments/\(commentId)/replies",
            queryItems: queryItems,
            headers: ["Accept": "application/json"],
            requiresAuth: true
        )
        return try await client.sendJSON(request)
    }

    public func listPersonComments(personId: Int64, offset: Int? = nil, limit: Int? = nil, includeBangumi: Bool? = nil, after: String? = nil) async throws -> AniPersonCommentsResponse {
        var queryItems: [URLQueryItem] = []
        if let value = offset {
            queryItems.append(URLQueryItem(name: "offset", value: String(describing: value)))
        }
        if let value = limit {
            queryItems.append(URLQueryItem(name: "limit", value: String(describing: value)))
        }
        if let value = includeBangumi {
            queryItems.append(URLQueryItem(name: "includeBangumi", value: String(describing: value)))
        }
        if let value = after {
            queryItems.append(URLQueryItem(name: "after", value: String(describing: value)))
        }
        let request = AniHTTPRequest(
            method: .get,
            pathOrURL: "/v2/persons/\(personId)/comments/merged",
            queryItems: queryItems,
            headers: ["Accept": "application/json"],
            requiresAuth: true
        )
        return try await client.sendJSON(request)
    }

    public func removePersonCommentReaction(personId: Int64, commentId: String, value: String) async throws -> AniHTTPResponse {
        let request = AniHTTPRequest(
            method: .delete,
            pathOrURL: "/v2/persons/\(personId)/comments/\(commentId)/reactions/\(value)",
            headers: ["Accept": "application/json"],
            requiresAuth: true
        )
        let response = try await client.send(request)
        guard response.isSuccess else {
            let preview = String(data: response.body.prefix(512), encoding: .utf8) ?? ""
            throw AniHTTPError.httpError(statusCode: response.statusCode, errorCode: response.headerValue(for: AniFailoverPolicy.errorCodeHeader), bodyPreview: preview)
        }
        return response
    }

    public func removePersonCommentVote(personId: Int64, commentId: String) async throws -> AniHTTPResponse {
        let request = AniHTTPRequest(
            method: .delete,
            pathOrURL: "/v2/persons/\(personId)/comments/\(commentId)/vote",
            headers: ["Accept": "application/json"],
            requiresAuth: true
        )
        let response = try await client.send(request)
        guard response.isSuccess else {
            let preview = String(data: response.body.prefix(512), encoding: .utf8) ?? ""
            throw AniHTTPError.httpError(statusCode: response.statusCode, errorCode: response.headerValue(for: AniFailoverPolicy.errorCodeHeader), bodyPreview: preview)
        }
        return response
    }

    public func votePersonComment(personId: Int64, commentId: String, vote: AniCommentVoteValue) async throws -> AniHTTPResponse {
        let request = AniHTTPRequest(
            method: .put,
            pathOrURL: "/v2/persons/\(personId)/comments/\(commentId)/vote/\(vote.rawValue)",
            headers: ["Accept": "application/json"],
            requiresAuth: true
        )
        let response = try await client.send(request)
        guard response.isSuccess else {
            let preview = String(data: response.body.prefix(512), encoding: .utf8) ?? ""
            throw AniHTTPError.httpError(statusCode: response.statusCode, errorCode: response.headerValue(for: AniFailoverPolicy.errorCodeHeader), bodyPreview: preview)
        }
        return response
    }
}

public struct PlaybackHistoryAniAPI: Sendable {
    public let client: AniHTTPClient

    public init(client: AniHTTPClient) {
        self.client = client
    }

    public func sync(aniSyncRequest: AniSyncRequest? = nil) async throws -> AniPlaybackHistorySyncResponse {
        let encodedBody = try aniSyncRequest.map { try JSONEncoder.aniDefault.encode($0) }
        let request = AniHTTPRequest(
            method: .post,
            pathOrURL: "/v2/playback-histories/sync",
            headers: ["Content-Type": "application/json", "Accept": "application/json"],
            body: encodedBody,
            requiresAuth: true
        )
        return try await client.sendJSON(request)
    }
}

public struct QRLoginAniAPI: Sendable {
    public let client: AniHTTPClient

    public init(client: AniHTTPClient) {
        self.client = client
    }

    public func confirmQrLogin(requestId: String, aniConfirmQrLoginRequest: AniConfirmQrLoginRequest) async throws -> AniHTTPResponse {
        let encodedBody = try JSONEncoder.aniDefault.encode(aniConfirmQrLoginRequest)
        let request = AniHTTPRequest(
            method: .post,
            pathOrURL: "/v2/users/qr-login/\(requestId)/confirm",
            headers: ["Content-Type": "application/json", "Accept": "application/json"],
            body: encodedBody,
            requiresAuth: true
        )
        let response = try await client.send(request)
        guard response.isSuccess else {
            let preview = String(data: response.body.prefix(512), encoding: .utf8) ?? ""
            throw AniHTTPError.httpError(statusCode: response.statusCode, errorCode: response.headerValue(for: AniFailoverPolicy.errorCodeHeader), bodyPreview: preview)
        }
        return response
    }

    public func createQrLogin(aniCreateQrLoginRequest: AniCreateQrLoginRequest? = nil) async throws -> AniQrLoginCreateResponse {
        let encodedBody = try aniCreateQrLoginRequest.map { try JSONEncoder.aniDefault.encode($0) }
        let request = AniHTTPRequest(
            method: .post,
            pathOrURL: "/v2/users/qr-login",
            headers: ["Content-Type": "application/json", "Accept": "application/json"],
            body: encodedBody,
            requiresAuth: true
        )
        return try await client.sendJSON(request)
    }

    public func pollQrLogin(aniPollQrLoginRequest: AniPollQrLoginRequest) async throws -> AniQrLoginPollResponse {
        let encodedBody = try JSONEncoder.aniDefault.encode(aniPollQrLoginRequest)
        let request = AniHTTPRequest(
            method: .post,
            pathOrURL: "/v2/users/qr-login/poll",
            headers: ["Content-Type": "application/json", "Accept": "application/json"],
            body: encodedBody,
            requiresAuth: true
        )
        return try await client.sendJSON(request)
    }

    public func scanQrLogin(requestId: String) async throws -> AniQrLoginSessionInfo {
        let request = AniHTTPRequest(
            method: .post,
            pathOrURL: "/v2/users/qr-login/\(requestId)/scan",
            headers: ["Accept": "application/json"],
            requiresAuth: true
        )
        return try await client.sendJSON(request)
    }
}

public struct ScheduleAniAPI: Sendable {
    public let client: AniHTTPClient

    public init(client: AniHTTPClient) {
        self.client = client
    }

    public func getAnimeSeason(seasonId: String) async throws -> AniAnimeSchedule {
        let request = AniHTTPRequest(
            method: .get,
            pathOrURL: "/v1/schedule/season/\(seasonId)",
            headers: ["Accept": "application/json"],
            requiresAuth: false
        )
        return try await client.sendJSON(request)
    }

    public func getAnimeSeasons() async throws -> AniAnimeSeasonIdList {
        let request = AniHTTPRequest(
            method: .get,
            pathOrURL: "/v1/schedule/seasons",
            headers: ["Accept": "application/json"],
            requiresAuth: false
        )
        return try await client.sendJSON(request)
    }

    public func getLatestAiringSchedule(today: String, timeZone: String) async throws -> AniLatestAiringSchedule {
        var queryItems: [URLQueryItem] = []
        queryItems.append(URLQueryItem(name: "today", value: String(describing: today)))
        queryItems.append(URLQueryItem(name: "timeZone", value: String(describing: timeZone)))
        let request = AniHTTPRequest(
            method: .get,
            pathOrURL: "/v1/schedule/airing",
            queryItems: queryItems,
            headers: ["Accept": "application/json"],
            requiresAuth: false
        )
        return try await client.sendJSON(request)
    }

    public func getLatestAnimeSeasons() async throws -> AniLatestAnimeSchedules {
        let request = AniHTTPRequest(
            method: .get,
            pathOrURL: "/v1/schedule/seasons/latest",
            headers: ["Accept": "application/json"],
            requiresAuth: false
        )
        return try await client.sendJSON(request)
    }

    public func getSubjectRecurrences(ids: [Int]) async throws -> AniBatchGetSubjectRecurrenceResponse {
        var queryItems: [URLQueryItem] = []
        for item in ids {
            queryItems.append(URLQueryItem(name: "ids", value: String(describing: item)))
        }
        let request = AniHTTPRequest(
            method: .get,
            pathOrURL: "/v1/schedule/subjects",
            queryItems: queryItems,
            headers: ["Accept": "application/json"],
            requiresAuth: false
        )
        return try await client.sendJSON(request)
    }
}

public struct SubjectRelationsAniAPI: Sendable {
    public let client: AniHTTPClient

    public init(client: AniHTTPClient) {
        self.client = client
    }

    public func getSubjectRelations(subjectId: Int64) async throws -> AniSubjectRelations {
        let request = AniHTTPRequest(
            method: .get,
            pathOrURL: "/v1/subject-relations/\(subjectId)",
            headers: ["Accept": "application/json"],
            requiresAuth: false
        )
        return try await client.sendJSON(request)
    }
}

public struct SubjectsAniAPI: Sendable {
    public let client: AniHTTPClient

    public init(client: AniHTTPClient) {
        self.client = client
    }

    public func bangumiFullSync() async throws -> AniHTTPResponse {
        let request = AniHTTPRequest(
            method: .post,
            pathOrURL: "/v2/subjects/bangumi/full-sync",
            headers: ["Accept": "application/json"],
            requiresAuth: true
        )
        let response = try await client.send(request)
        guard response.isSuccess else {
            let preview = String(data: response.body.prefix(512), encoding: .utf8) ?? ""
            throw AniHTTPError.httpError(statusCode: response.statusCode, errorCode: response.headerValue(for: AniFailoverPolicy.errorCodeHeader), bodyPreview: preview)
        }
        return response
    }

    public func batchUpdateEpisodeCollections(subjectId: Int64, aniBatchUpdateEpisodeCollectionsRequest: AniBatchUpdateEpisodeCollectionsRequest) async throws -> AniHTTPResponse {
        let encodedBody = try JSONEncoder.aniDefault.encode(aniBatchUpdateEpisodeCollectionsRequest)
        let request = AniHTTPRequest(
            method: .patch,
            pathOrURL: "/v2/subjects/\(subjectId)/episodes/batchUpdate",
            headers: ["Content-Type": "application/json", "Accept": "application/json"],
            body: encodedBody,
            requiresAuth: true
        )
        let response = try await client.send(request)
        guard response.isSuccess else {
            let preview = String(data: response.body.prefix(512), encoding: .utf8) ?? ""
            throw AniHTTPError.httpError(statusCode: response.statusCode, errorCode: response.headerValue(for: AniFailoverPolicy.errorCodeHeader), bodyPreview: preview)
        }
        return response
    }

    public func deleteSubjectCollection(subjectId: Int64) async throws -> AniHTTPResponse {
        let request = AniHTTPRequest(
            method: .delete,
            pathOrURL: "/v2/subjects/\(subjectId)",
            headers: ["Accept": "application/json"],
            requiresAuth: true
        )
        let response = try await client.send(request)
        guard response.isSuccess else {
            let preview = String(data: response.body.prefix(512), encoding: .utf8) ?? ""
            throw AniHTTPError.httpError(statusCode: response.statusCode, errorCode: response.headerValue(for: AniFailoverPolicy.errorCodeHeader), bodyPreview: preview)
        }
        return response
    }

    public func getBangumiFullSyncState() async throws -> AniBangumiSyncStateEntity {
        let request = AniHTTPRequest(
            method: .get,
            pathOrURL: "/v2/subjects/bangumi/full-sync/state",
            headers: ["Accept": "application/json"],
            requiresAuth: true
        )
        return try await client.sendJSON(request)
    }

    public func getEpisode(subjectId: Int64, episodeId: Int64) async throws -> AniEpisodeCollection {
        let request = AniHTTPRequest(
            method: .get,
            pathOrURL: "/v2/subjects/\(subjectId)/episodes/\(episodeId)",
            headers: ["Accept": "application/json"],
            requiresAuth: true
        )
        return try await client.sendJSON(request)
    }

    public func getRelatedSubjects(subjectId: Int64) async throws -> [AniRelatedSubject] {
        let request = AniHTTPRequest(
            method: .get,
            pathOrURL: "/v2/subjects/\(subjectId)/related-subjects",
            headers: ["Accept": "application/json"],
            requiresAuth: true
        )
        return try await client.sendJSON(request)
    }

    public func getSubject(subjectId: Int64) async throws -> AniSubjectCollection {
        let request = AniHTTPRequest(
            method: .get,
            pathOrURL: "/v2/subjects/\(subjectId)",
            headers: ["Accept": "application/json"],
            requiresAuth: true
        )
        return try await client.sendJSON(request)
    }

    public func getSubjectCharacters(subjectId: Int64, withActors: Bool? = nil) async throws -> [AniRelatedCharacter] {
        var queryItems: [URLQueryItem] = []
        if let value = withActors {
            queryItems.append(URLQueryItem(name: "withActors", value: String(describing: value)))
        }
        let request = AniHTTPRequest(
            method: .get,
            pathOrURL: "/v2/subjects/\(subjectId)/characters",
            queryItems: queryItems,
            headers: ["Accept": "application/json"],
            requiresAuth: true
        )
        return try await client.sendJSON(request)
    }

    public func getSubjectCollectionStats() async throws -> AniSubjectCollectionCountStats {
        let request = AniHTTPRequest(
            method: .get,
            pathOrURL: "/v2/subjects/count",
            headers: ["Accept": "application/json"],
            requiresAuth: true
        )
        return try await client.sendJSON(request)
    }

    public func getSubjectCollections(offset: Int? = nil, limit: Int? = nil, type: AniCollectionType? = nil) async throws -> AniPaginatedResponseSubjectCollection {
        var queryItems: [URLQueryItem] = []
        if let value = offset {
            queryItems.append(URLQueryItem(name: "offset", value: String(describing: value)))
        }
        if let value = limit {
            queryItems.append(URLQueryItem(name: "limit", value: String(describing: value)))
        }
        if let value = type {
            queryItems.append(URLQueryItem(name: "type", value: value.rawValue))
        }
        let request = AniHTTPRequest(
            method: .get,
            pathOrURL: "/v2/subjects/list",
            queryItems: queryItems,
            headers: ["Accept": "application/json"],
            requiresAuth: true
        )
        return try await client.sendJSON(request)
    }

    public func getSubjectRecommendations(subjectId: Int64, userAgent: String, limit: Int? = nil) async throws -> [AniSubjectRecommendation] {
        var queryItems: [URLQueryItem] = []
        if let value = limit {
            queryItems.append(URLQueryItem(name: "limit", value: String(describing: value)))
        }
        let request = AniHTTPRequest(
            method: .get,
            pathOrURL: "/v2/subjects/\(subjectId)/recommendations",
            queryItems: queryItems,
            headers: ["Accept": "application/json"],
            requiresAuth: true
        )
        return try await client.sendJSON(request)
    }

    public func getSubjectRelationGraph(subjectId: Int64) async throws -> AniSubjectRelationGraph {
        let request = AniHTTPRequest(
            method: .get,
            pathOrURL: "/v2/subjects/\(subjectId)/relation-graph",
            headers: ["Accept": "application/json"],
            requiresAuth: true
        )
        return try await client.sendJSON(request)
    }

    public func getSubjectReviews(subjectId: Int64, offset: Int? = nil, limit: Int? = nil) async throws -> AniSubjectReviewsResponse {
        var queryItems: [URLQueryItem] = []
        if let value = offset {
            queryItems.append(URLQueryItem(name: "offset", value: String(describing: value)))
        }
        if let value = limit {
            queryItems.append(URLQueryItem(name: "limit", value: String(describing: value)))
        }
        let request = AniHTTPRequest(
            method: .get,
            pathOrURL: "/v2/subjects/\(subjectId)/reviews",
            queryItems: queryItems,
            headers: ["Accept": "application/json"],
            requiresAuth: true
        )
        return try await client.sendJSON(request)
    }

    public func getSubjectStaff(subjectId: Int64) async throws -> [AniRelatedPerson] {
        let request = AniHTTPRequest(
            method: .get,
            pathOrURL: "/v2/subjects/\(subjectId)/staff",
            headers: ["Accept": "application/json"],
            requiresAuth: true
        )
        return try await client.sendJSON(request)
    }

    public func removeSubjectReviewVote(subjectId: Int64, reviewId: String) async throws -> AniHTTPResponse {
        let request = AniHTTPRequest(
            method: .delete,
            pathOrURL: "/v2/subjects/\(subjectId)/reviews/\(reviewId)/vote",
            headers: ["Accept": "application/json"],
            requiresAuth: true
        )
        let response = try await client.send(request)
        guard response.isSuccess else {
            let preview = String(data: response.body.prefix(512), encoding: .utf8) ?? ""
            throw AniHTTPError.httpError(statusCode: response.statusCode, errorCode: response.headerValue(for: AniFailoverPolicy.errorCodeHeader), bodyPreview: preview)
        }
        return response
    }

    public func searchSubjects(q: String, offset: Int? = nil, limit: Int? = nil, tags: [String]? = nil, airDates: [String]? = nil, ratings: [String]? = nil, ranks: [String]? = nil, includeNsfw: AniNsfwFilter? = nil, sortBy: AniSubjectSearchSortBy? = nil, fields: [AniSubjectSearchField]? = nil, mode: AniSubjectSearchMode? = nil, excludeCollectionTypes: [AniCollectionType]? = nil) async throws -> AniPaginatedResponse2SubjectSearch {
        var queryItems: [URLQueryItem] = []
        if let value = tags {
            for item in value {
                queryItems.append(URLQueryItem(name: "tags", value: String(describing: item)))
            }
        }
        if let value = airDates {
            for item in value {
                queryItems.append(URLQueryItem(name: "airDates", value: String(describing: item)))
            }
        }
        if let value = ratings {
            for item in value {
                queryItems.append(URLQueryItem(name: "ratings", value: String(describing: item)))
            }
        }
        if let value = ranks {
            for item in value {
                queryItems.append(URLQueryItem(name: "ranks", value: String(describing: item)))
            }
        }
        if let value = fields {
            for item in value {
                queryItems.append(URLQueryItem(name: "fields", value: item.rawValue))
            }
        }
        if let value = excludeCollectionTypes {
            for item in value {
                queryItems.append(URLQueryItem(name: "excludeCollectionTypes", value: item.rawValue))
            }
        }
        queryItems.append(URLQueryItem(name: "q", value: String(describing: q)))
        if let value = offset {
            queryItems.append(URLQueryItem(name: "offset", value: String(describing: value)))
        }
        if let value = limit {
            queryItems.append(URLQueryItem(name: "limit", value: String(describing: value)))
        }
        if let value = sortBy {
            queryItems.append(URLQueryItem(name: "sortBy", value: value.rawValue))
        }
        if let value = includeNsfw {
            queryItems.append(URLQueryItem(name: "includeNsfw", value: value.rawValue))
        }
        if let value = mode {
            queryItems.append(URLQueryItem(name: "mode", value: value.rawValue))
        }
        let request = AniHTTPRequest(
            method: .get,
            pathOrURL: "/v2/subjects/search",
            queryItems: queryItems,
            headers: ["Accept": "application/json"],
            requiresAuth: true
        )
        return try await client.sendJSON(request)
    }

    public func updateEpisodeCollection(subjectId: Int64, episodeId: Int64, aniUpdateEpisodeCollectionRequest: AniUpdateEpisodeCollectionRequest) async throws -> AniHTTPResponse {
        let encodedBody = try JSONEncoder.aniDefault.encode(aniUpdateEpisodeCollectionRequest)
        let request = AniHTTPRequest(
            method: .patch,
            pathOrURL: "/v2/subjects/\(subjectId)/episodes/\(episodeId)",
            headers: ["Content-Type": "application/json", "Accept": "application/json"],
            body: encodedBody,
            requiresAuth: true
        )
        let response = try await client.send(request)
        guard response.isSuccess else {
            let preview = String(data: response.body.prefix(512), encoding: .utf8) ?? ""
            throw AniHTTPError.httpError(statusCode: response.statusCode, errorCode: response.headerValue(for: AniFailoverPolicy.errorCodeHeader), bodyPreview: preview)
        }
        return response
    }

    public func updateSubjectCollection(subjectId: Int64, aniUpdateSubjectCollectionRequest: AniUpdateSubjectCollectionRequest? = nil) async throws -> AniSubjectStats {
        let encodedBody = try aniUpdateSubjectCollectionRequest.map { try JSONEncoder.aniDefault.encode($0) }
        let request = AniHTTPRequest(
            method: .patch,
            pathOrURL: "/v2/subjects/\(subjectId)",
            headers: ["Content-Type": "application/json", "Accept": "application/json"],
            body: encodedBody,
            requiresAuth: true
        )
        return try await client.sendJSON(request)
    }

    public func voteSubjectReview(subjectId: Int64, reviewId: String, vote: AniCommentVoteValue) async throws -> AniHTTPResponse {
        let request = AniHTTPRequest(
            method: .put,
            pathOrURL: "/v2/subjects/\(subjectId)/reviews/\(reviewId)/vote/\(vote.rawValue)",
            headers: ["Accept": "application/json"],
            requiresAuth: true
        )
        let response = try await client.send(request)
        guard response.isSuccess else {
            let preview = String(data: response.body.prefix(512), encoding: .utf8) ?? ""
            throw AniHTTPError.httpError(statusCode: response.statusCode, errorCode: response.headerValue(for: AniFailoverPolicy.errorCodeHeader), bodyPreview: preview)
        }
        return response
    }
}

public struct SubscriptionsAniAPI: Sendable {
    public let client: AniHTTPClient

    public init(client: AniHTTPClient) {
        self.client = client
    }

    public func proxy(url: String) async throws -> String {
        var queryItems: [URLQueryItem] = []
        queryItems.append(URLQueryItem(name: "url", value: String(describing: url)))
        let request = AniHTTPRequest(
            method: .get,
            pathOrURL: "/v1/subs/proxy",
            queryItems: queryItems,
            headers: ["Accept": "application/json"],
            requiresAuth: false
        )
        return try await client.sendJSON(request)
    }
}

public struct TrendsAniAPI: Sendable {
    public let client: AniHTTPClient

    public init(client: AniHTTPClient) {
        self.client = client
    }

    public func getTrendingSubjects(offset: Int? = nil, limit: Int? = nil) async throws -> AniPaginatedResponseTrendingRankingItem {
        var queryItems: [URLQueryItem] = []
        if let value = offset {
            queryItems.append(URLQueryItem(name: "offset", value: String(describing: value)))
        }
        if let value = limit {
            queryItems.append(URLQueryItem(name: "limit", value: String(describing: value)))
        }
        let request = AniHTTPRequest(
            method: .get,
            pathOrURL: "/v2/trends/subjects",
            queryItems: queryItems,
            headers: ["Accept": "application/json"],
            requiresAuth: true
        )
        return try await client.sendJSON(request)
    }

    public func getTrends() async throws -> AniTrends {
        let request = AniHTTPRequest(
            method: .get,
            pathOrURL: "/v1/trends",
            headers: ["Accept": "application/json"],
            requiresAuth: false
        )
        return try await client.sendJSON(request)
    }
}

public struct UpdatesAniAPI: Sendable {
    public let client: AniHTTPClient

    public init(client: AniHTTPClient) {
        self.client = client
    }

    public func getDetailedUpdates(clientVersion: String, clientPlatform: String, clientArch: String, releaseClass: String) async throws -> AniReleaseUpdatesDetailedResponse {
        var queryItems: [URLQueryItem] = []
        queryItems.append(URLQueryItem(name: "clientVersion", value: String(describing: clientVersion)))
        queryItems.append(URLQueryItem(name: "clientPlatform", value: String(describing: clientPlatform)))
        queryItems.append(URLQueryItem(name: "clientArch", value: String(describing: clientArch)))
        queryItems.append(URLQueryItem(name: "releaseClass", value: String(describing: releaseClass)))
        let request = AniHTTPRequest(
            method: .get,
            pathOrURL: "/v1/updates/incremental/details",
            queryItems: queryItems,
            headers: ["Accept": "application/json"],
            requiresAuth: false
        )
        return try await client.sendJSON(request)
    }

    public func getLatestVersion(releaseClass: String? = nil) async throws -> AniLatestVersionInfo {
        var queryItems: [URLQueryItem] = []
        if let value = releaseClass {
            queryItems.append(URLQueryItem(name: "releaseClass", value: String(describing: value)))
        }
        let request = AniHTTPRequest(
            method: .get,
            pathOrURL: "/v1/updates/latest",
            queryItems: queryItems,
            headers: ["Accept": "application/json"],
            requiresAuth: false
        )
        return try await client.sendJSON(request)
    }

    public func getUpdates(clientVersion: String, clientPlatform: String, clientArch: String, releaseClass: String) async throws -> AniReleaseUpdatesResponse {
        var queryItems: [URLQueryItem] = []
        queryItems.append(URLQueryItem(name: "clientVersion", value: String(describing: clientVersion)))
        queryItems.append(URLQueryItem(name: "clientPlatform", value: String(describing: clientPlatform)))
        queryItems.append(URLQueryItem(name: "clientArch", value: String(describing: clientArch)))
        queryItems.append(URLQueryItem(name: "releaseClass", value: String(describing: releaseClass)))
        let request = AniHTTPRequest(
            method: .get,
            pathOrURL: "/v1/updates/incremental",
            queryItems: queryItems,
            headers: ["Accept": "application/json"],
            requiresAuth: false
        )
        return try await client.sendJSON(request)
    }
}

public struct UserAniAPI: Sendable {
    public let client: AniHTTPClient

    public init(client: AniHTTPClient) {
        self.client = client
    }

    public func getUser() async throws -> AniAniSelfUser {
        let request = AniHTTPRequest(
            method: .get,
            pathOrURL: "/v1/me",
            headers: ["Accept": "application/json"],
            requiresAuth: true
        )
        return try await client.sendJSON(request)
    }
}

public struct UserAuthenticationAniAPI: Sendable {
    public let client: AniHTTPClient

    public init(client: AniHTTPClient) {
        self.client = client
    }

    public func editEmail(aniEditEmailRequest: AniEditEmailRequest) async throws -> AniUserAuthRoutingAuthenticationResponse {
        let encodedBody = try JSONEncoder.aniDefault.encode(aniEditEmailRequest)
        let request = AniHTTPRequest(
            method: .put,
            pathOrURL: "/v2/users/auth/email",
            headers: ["Content-Type": "application/json", "Accept": "application/json"],
            body: encodedBody,
            requiresAuth: true
        )
        return try await client.sendJSON(request)
    }

    public func refreshToken(aniRefreshTokenRequest: AniRefreshTokenRequest) async throws -> AniUserAuthRoutingLoginResponse {
        let encodedBody = try JSONEncoder.aniDefault.encode(aniRefreshTokenRequest)
        let request = AniHTTPRequest(
            method: .post,
            pathOrURL: "/v2/users/auth/refresh",
            headers: ["Content-Type": "application/json", "Accept": "application/json"],
            body: encodedBody,
            requiresAuth: true
        )
        return try await client.sendJSON(request)
    }

    public func registerOrLoginByEmailOtp(aniRegisterOrLoginByEmailOtpRequest: AniRegisterOrLoginByEmailOtpRequest) async throws -> AniUserAuthRoutingAuthenticationResponse {
        let encodedBody = try JSONEncoder.aniDefault.encode(aniRegisterOrLoginByEmailOtpRequest)
        let request = AniHTTPRequest(
            method: .post,
            pathOrURL: "/v2/users/auth/email",
            headers: ["Content-Type": "application/json", "Accept": "application/json"],
            body: encodedBody,
            requiresAuth: true
        )
        return try await client.sendJSON(request)
    }

    public func sendEmailOtp(aniSendEmailOtpRequest: AniSendEmailOtpRequest) async throws -> AniUserAuthRoutingSendOptResponse {
        let encodedBody = try JSONEncoder.aniDefault.encode(aniSendEmailOtpRequest)
        let request = AniHTTPRequest(
            method: .post,
            pathOrURL: "/v2/users/auth/email/otp",
            headers: ["Content-Type": "application/json", "Accept": "application/json"],
            body: encodedBody,
            requiresAuth: true
        )
        return try await client.sendJSON(request)
    }

    public func setPassword(aniSetPasswordRequest: AniSetPasswordRequest) async throws -> AniUserAuthRoutingAuthenticationResponse {
        let encodedBody = try JSONEncoder.aniDefault.encode(aniSetPasswordRequest)
        let request = AniHTTPRequest(
            method: .put,
            pathOrURL: "/v2/users/auth/password",
            headers: ["Content-Type": "application/json", "Accept": "application/json"],
            body: encodedBody,
            requiresAuth: true
        )
        return try await client.sendJSON(request)
    }

    public func unbindEmail() async throws -> AniUserAuthRoutingAuthenticationResponse {
        let request = AniHTTPRequest(
            method: .delete,
            pathOrURL: "/v2/users/auth/email",
            headers: ["Accept": "application/json"],
            requiresAuth: true
        )
        return try await client.sendJSON(request)
    }
}

public struct UserProfileAniAPI: Sendable {
    public let client: AniHTTPClient

    public init(client: AniHTTPClient) {
        self.client = client
    }

    public func deleteAccount() async throws -> AniHTTPResponse {
        let request = AniHTTPRequest(
            method: .delete,
            pathOrURL: "/v2/users/me",
            headers: ["Accept": "application/json"],
            requiresAuth: true
        )
        let response = try await client.send(request)
        guard response.isSuccess else {
            let preview = String(data: response.body.prefix(512), encoding: .utf8) ?? ""
            throw AniHTTPError.httpError(statusCode: response.statusCode, errorCode: response.headerValue(for: AniFailoverPolicy.errorCodeHeader), bodyPreview: preview)
        }
        return response
    }

    public func reportInstall(userAgent: String, aniReportInstallRequest: AniReportInstallRequest) async throws -> AniHTTPResponse {
        let encodedBody = try JSONEncoder.aniDefault.encode(aniReportInstallRequest)
        let request = AniHTTPRequest(
            method: .put,
            pathOrURL: "/v2/users/me/install-report",
            headers: ["Content-Type": "application/json", "Accept": "application/json"],
            body: encodedBody,
            requiresAuth: true
        )
        let response = try await client.send(request)
        guard response.isSuccess else {
            let preview = String(data: response.body.prefix(512), encoding: .utf8) ?? ""
            throw AniHTTPError.httpError(statusCode: response.statusCode, errorCode: response.headerValue(for: AniFailoverPolicy.errorCodeHeader), bodyPreview: preview)
        }
        return response
    }

    public func updateProfile(aniUpdateProfileRequest: AniUpdateProfileRequest? = nil) async throws -> AniHTTPResponse {
        let encodedBody = try aniUpdateProfileRequest.map { try JSONEncoder.aniDefault.encode($0) }
        let request = AniHTTPRequest(
            method: .patch,
            pathOrURL: "/v2/users/me",
            headers: ["Content-Type": "application/json", "Accept": "application/json"],
            body: encodedBody,
            requiresAuth: true
        )
        let response = try await client.send(request)
        guard response.isSuccess else {
            let preview = String(data: response.body.prefix(512), encoding: .utf8) ?? ""
            throw AniHTTPError.httpError(statusCode: response.statusCode, errorCode: response.headerValue(for: AniFailoverPolicy.errorCodeHeader), bodyPreview: preview)
        }
        return response
    }

    public func uploadAvatar(body: Data) async throws -> AniHTTPResponse {
        let request = AniHTTPRequest(
            method: .put,
            pathOrURL: "/v2/users/me/avatar",
            headers: ["Content-Type": "application/octet-stream"],
            body: body,
            requiresAuth: true
        )
        let response = try await client.send(request)
        guard response.isSuccess else {
            let preview = String(data: response.body.prefix(512), encoding: .utf8) ?? ""
            throw AniHTTPError.httpError(statusCode: response.statusCode, errorCode: response.headerValue(for: AniFailoverPolicy.errorCodeHeader), bodyPreview: preview)
        }
        return response
    }
}

public struct WatchTogetherAniAPI: Sendable {
    public let client: AniHTTPClient

    public init(client: AniHTTPClient) {
        self.client = client
    }

    public func joinWatchTogetherRoom(aniJoinWatchTogetherRoomRequest: AniJoinWatchTogetherRoomRequest) async throws -> AniWatchTogetherJoinResponse {
        let encodedBody = try JSONEncoder.aniDefault.encode(aniJoinWatchTogetherRoomRequest)
        let request = AniHTTPRequest(
            method: .post,
            pathOrURL: "/v2/watch-together/rooms/join",
            headers: ["Content-Type": "application/json", "Accept": "application/json"],
            body: encodedBody,
            requiresAuth: true
        )
        return try await client.sendJSON(request)
    }

    public func leaveWatchTogetherRoom(roomId: String, aniLeaveWatchTogetherRoomRequest: AniLeaveWatchTogetherRoomRequest) async throws -> AniHTTPResponse {
        let encodedBody = try JSONEncoder.aniDefault.encode(aniLeaveWatchTogetherRoomRequest)
        let request = AniHTTPRequest(
            method: .post,
            pathOrURL: "/v2/watch-together/rooms/\(roomId)/leave",
            headers: ["Content-Type": "application/json", "Accept": "application/json"],
            body: encodedBody,
            requiresAuth: true
        )
        let response = try await client.send(request)
        guard response.isSuccess else {
            let preview = String(data: response.body.prefix(512), encoding: .utf8) ?? ""
            throw AniHTTPError.httpError(statusCode: response.statusCode, errorCode: response.headerValue(for: AniFailoverPolicy.errorCodeHeader), bodyPreview: preview)
        }
        return response
    }

    public func reportWatchTogetherState(roomId: String, aniReportWatchTogetherStateRequest: AniReportWatchTogetherStateRequest) async throws -> AniWatchTogetherReportResponse {
        let encodedBody = try JSONEncoder.aniDefault.encode(aniReportWatchTogetherStateRequest)
        let request = AniHTTPRequest(
            method: .post,
            pathOrURL: "/v2/watch-together/rooms/\(roomId)/report",
            headers: ["Content-Type": "application/json", "Accept": "application/json"],
            body: encodedBody,
            requiresAuth: true
        )
        return try await client.sendJSON(request)
    }
}

/// Aggregate container exposing all generated Animeko backend API clients.
public struct AniAPIServices: Sendable {
    public let announcements: AnnouncementsAniAPI
    public let bangumi: BangumiAniAPI
    public let bangumiOAuth: BangumiOAuthAniAPI
    public let characters: CharactersAniAPI
    public let comments: CommentsAniAPI
    public let danmaku: DanmakuAniAPI
    public let developerVerification: DeveloperVerificationAniAPI
    public let episodes: EpisodesAniAPI
    public let featureFlags: FeatureFlagsAniAPI
    public let home: HomeAniAPI
    public let images: ImagesAniAPI
    public let notifications: NotificationsAniAPI
    public let oAuth: OAuthAniAPI
    public let peerFilterRule: PeerFilterRuleAniAPI
    public let persons: PersonsAniAPI
    public let playbackHistory: PlaybackHistoryAniAPI
    public let qRLogin: QRLoginAniAPI
    public let schedule: ScheduleAniAPI
    public let subjectRelations: SubjectRelationsAniAPI
    public let subjects: SubjectsAniAPI
    public let subscriptions: SubscriptionsAniAPI
    public let trends: TrendsAniAPI
    public let updates: UpdatesAniAPI
    public let user: UserAniAPI
    public let userAuthentication: UserAuthenticationAniAPI
    public let userProfile: UserProfileAniAPI
    public let watchTogether: WatchTogetherAniAPI

    public init(client: AniHTTPClient) {
        self.announcements = AnnouncementsAniAPI(client: client)
        self.bangumi = BangumiAniAPI(client: client)
        self.bangumiOAuth = BangumiOAuthAniAPI(client: client)
        self.characters = CharactersAniAPI(client: client)
        self.comments = CommentsAniAPI(client: client)
        self.danmaku = DanmakuAniAPI(client: client)
        self.developerVerification = DeveloperVerificationAniAPI(client: client)
        self.episodes = EpisodesAniAPI(client: client)
        self.featureFlags = FeatureFlagsAniAPI(client: client)
        self.home = HomeAniAPI(client: client)
        self.images = ImagesAniAPI(client: client)
        self.notifications = NotificationsAniAPI(client: client)
        self.oAuth = OAuthAniAPI(client: client)
        self.peerFilterRule = PeerFilterRuleAniAPI(client: client)
        self.persons = PersonsAniAPI(client: client)
        self.playbackHistory = PlaybackHistoryAniAPI(client: client)
        self.qRLogin = QRLoginAniAPI(client: client)
        self.schedule = ScheduleAniAPI(client: client)
        self.subjectRelations = SubjectRelationsAniAPI(client: client)
        self.subjects = SubjectsAniAPI(client: client)
        self.subscriptions = SubscriptionsAniAPI(client: client)
        self.trends = TrendsAniAPI(client: client)
        self.updates = UpdatesAniAPI(client: client)
        self.user = UserAniAPI(client: client)
        self.userAuthentication = UserAuthenticationAniAPI(client: client)
        self.userProfile = UserProfileAniAPI(client: client)
        self.watchTogether = WatchTogetherAniAPI(client: client)
    }
}
