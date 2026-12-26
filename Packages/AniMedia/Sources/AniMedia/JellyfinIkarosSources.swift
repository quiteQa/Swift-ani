import AniCore
import Foundation

/// Configuration shared by Jellyfin and Emby media servers.
public struct JellyfinEmbyConfig: Codable, Equatable, Sendable {
    public enum ServerFlavor: String, Codable, Sendable {
        case jellyfin
        case emby
    }

    public var flavor: ServerFlavor
    public var baseURL: String
    public var userID: String
    public var apiKey: String
    public var preferDirectDownload: Bool

    public init(
        flavor: ServerFlavor = .jellyfin,
        baseURL: String,
        userID: String,
        apiKey: String,
        preferDirectDownload: Bool = true
    ) {
        self.flavor = flavor
        self.baseURL = baseURL
        self.userID = userID
        self.apiKey = apiKey
        self.preferDirectDownload = preferDirectDownload
    }
}

/// Jellyfin / Emby self-hosted server datasource resolving by Bangumi ProviderId or title fallback.
public struct JellyfinEmbyMediaSource: MediaSource {
    public let mediaSourceId: String
    public let displayName: String
    public let kind: MediaSourceKind = .web
    public let tier: Int = 0
    public let config: JellyfinEmbyConfig
    private let httpClient: AniHTTPClient

    public init(
        mediaSourceId: String,
        displayName: String,
        config: JellyfinEmbyConfig,
        httpClient: AniHTTPClient
    ) {
        self.mediaSourceId = mediaSourceId
        self.displayName = displayName
        self.config = config
        self.httpClient = httpClient
    }

    public func fetch(query: MediaFetchRequest) async throws -> [MediaMatch] {
        let base = config.baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !base.isEmpty, !config.userID.isEmpty, !config.apiKey.isEmpty else { return [] }

        struct ItemsResponse: Decodable {
            struct Item: Decodable {
                let Id: String
                let Name: String
                let IndexNumber: Int?
                let ProviderIds: [String: String]?
            }
            let Items: [Item]
        }

        let authHeaders = [
            "Accept": "application/json",
            "X-Emby-Token": config.apiKey,
        ]

        // 1. Search series by title or Bangumi ProviderId
        var matchedSeriesID: String?
        for name in query.subjectNames where !name.isEmpty {
            let seriesRes: ItemsResponse = try await httpClient.sendJSON(AniHTTPRequest(
                method: .get,
                pathOrURL: "\(base)/Users/\(config.userID)/Items",
                queryItems: [
                    URLQueryItem(name: "IncludeItemTypes", value: "Series"),
                    URLQueryItem(name: "Recursive", value: "true"),
                    URLQueryItem(name: "Fields", value: "ProviderIds"),
                    URLQueryItem(name: "SearchTerm", value: name),
                ],
                headers: authHeaders,
                requiresAuth: false,
                useAniServerFailover: false,
                attachInstallID: false
            ))
            if let exactByProvider = seriesRes.Items.first(where: { item in
                item.ProviderIds?.values.contains(String(query.subjectId)) == true
            }) {
                matchedSeriesID = exactByProvider.Id
                break
            }
            if let first = seriesRes.Items.first {
                matchedSeriesID = first.Id
                break
            }
        }

        guard let seriesID = matchedSeriesID else { return [] }

        // 2. Fetch episodes under series
        let episodesRes: ItemsResponse = try await httpClient.sendJSON(AniHTTPRequest(
            method: .get,
            pathOrURL: "\(base)/Shows/\(seriesID)/Episodes",
            queryItems: [URLQueryItem(name: "UserId", value: config.userID)],
            headers: authHeaders,
            requiresAuth: false,
            useAniServerFailover: false,
            attachInstallID: false
        ))

        let isLAN = Self.isPrivateHost(URL(string: base)?.host)
        return episodesRes.Items.map { ep in
            let streamPath = config.preferDirectDownload
                ? "\(base)/Items/\(ep.Id)/Download?api_key=\(config.apiKey)"
                : "\(base)/Videos/\(ep.Id)/stream?Static=true&api_key=\(config.apiKey)"
            let epSort = ep.IndexNumber.map(String.init) ?? ep.Name
            let item = AniMediaItem(
                mediaId: "\(mediaSourceId):\(ep.Id)",
                mediaSourceId: mediaSourceId,
                originalTitle: ep.Name,
                download: .httpStreaming(url: streamPath, headers: authHeaders),
                episodeRange: EpisodeRange.parse(fromEpisodeName: epSort),
                properties: MediaProperties(
                    subjectName: query.subjectNames.first ?? "",
                    episodeName: ep.Name,
                    alliance: displayName
                ),
                location: isLAN ? .lan : .online,
                kind: .web,
                tier: 0
            )
            return MediaMatch(media: item, kind: .exact)
        }
    }

    private static func isPrivateHost(_ host: String?) -> Bool {
        guard let host else { return false }
        return host == "localhost"
            || host == "127.0.0.1"
            || host.hasPrefix("192.168.")
            || host.hasPrefix("10.")
            || host.hasSuffix(".local")
    }
}

/// Configuration for an Ikaros self-hosted anime CMS server.
public struct IkarosConfig: Codable, Equatable, Sendable {
    public var baseURL: String
    public var username: String
    public var password: String

    public init(baseURL: String, username: String, password: String) {
        self.baseURL = baseURL
        self.username = username
        self.password = password
    }
}

/// Ikaros CMS datasource authenticated with HTTP Basic Auth and keyed by Bangumi subject ID.
public struct IkarosMediaSource: MediaSource {
    public let mediaSourceId: String
    public let displayName: String
    public let kind: MediaSourceKind = .web
    public let tier: Int = 0
    public let config: IkarosConfig
    private let httpClient: AniHTTPClient

    public init(
        mediaSourceId: String,
        displayName: String,
        config: IkarosConfig,
        httpClient: AniHTTPClient
    ) {
        self.mediaSourceId = mediaSourceId
        self.displayName = displayName
        self.config = config
        self.httpClient = httpClient
    }

    public func fetch(query: MediaFetchRequest) async throws -> [MediaMatch] {
        let base = config.baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !base.isEmpty else { return [] }
        let credentials = Data("\(config.username):\(config.password)".utf8).base64EncodedString()
        let headers = [
            "Authorization": "Basic \(credentials)",
            "Accept": "application/json",
        ]

        struct IkarosSubjectDetail: Decodable {
            struct Episode: Decodable {
                let id: Int64
                let sequence: Int
                let name: String
                let resources: [Resource]?
            }
            struct Resource: Decodable {
                let id: Int64
                let url: String
            }
            let name: String
            let episodes: [Episode]
        }

        let detail: IkarosSubjectDetail = try await httpClient.sendJSON(AniHTTPRequest(
            method: .get,
            pathOrURL: "\(base)/api/v1alpha1/subject/sync/bgm/\(query.subjectId)",
            headers: headers,
            requiresAuth: false,
            useAniServerFailover: false,
            attachInstallID: false
        ))

        return detail.episodes.flatMap { ep -> [MediaMatch] in
            (ep.resources ?? []).map { res in
                let fullURL = res.url.hasPrefix("http") ? res.url : "\(base)\(res.url)"
                let media = AniMediaItem(
                    mediaId: "\(mediaSourceId):\(ep.id):\(res.id)",
                    mediaSourceId: mediaSourceId,
                    originalTitle: "\(detail.name) - \(ep.name)",
                    download: .httpStreaming(url: fullURL, headers: headers),
                    episodeRange: .single(String(ep.sequence)),
                    properties: MediaProperties(
                        subjectName: detail.name,
                        episodeName: ep.name,
                        alliance: displayName
                    ),
                    location: .online,
                    kind: .web,
                    tier: 0
                )
                return MediaMatch(media: media, kind: .exact)
            }
        }
    }
}
