import AniAPI
import AniCore
import AniDanmaku
import AniData
import AniMedia
import AniPlayer
import Foundation

/// Resolves episode deep links (`ani://subjects/{id}?ep={sort}` and `ani://episodes/{id}`).
public struct DeepLinkResolver: Sendable {
    private let api: AniAPIServices
    private let bangumiFallback: BangumiFallbackClient

    public init(api: AniAPIServices, bangumiFallback: BangumiFallbackClient) {
        self.api = api
        self.bangumiFallback = bangumiFallback
    }

    public func resolveEpisodeID(subjectID: Int, episodeSort: String) async -> Int? {
        guard let subject = try? await api.subjects.getSubject(subjectId: Int64(subjectID)) else {
            return nil
        }
        let normalized = episodeSort.trimmingCharacters(in: .whitespacesAndNewlines)
        let matches = subject.episodes.filter { ep in
            ep.sort == normalized || ep.ep == normalized
        }
        guard matches.count == 1 else { return nil }
        return Int(matches[0].episodeId)
    }

    public func resolveSubjectID(forEpisodeID episodeID: Int) async -> Int? {
        try? await bangumiFallback.resolveSubjectID(forEpisodeID: episodeID)
    }
}

/// Observable settings holder syncing `AppSettingsSnapshot` reactively across the SwiftUI hierarchy.
@MainActor
@Observable
public final class AppSettingsState {
    public var snapshot: AppSettingsSnapshot
    private let store: FileJSONStore<AppSettingsSnapshot>

    public init(store: FileJSONStore<AppSettingsSnapshot>, initial: AppSettingsSnapshot = AppSettingsSnapshot()) {
        self.store = store
        self.snapshot = initial
    }

    public func load() async {
        snapshot = await store.read()
    }

    public func save(_ updated: AppSettingsSnapshot) async {
        snapshot = updated
        try? await store.write(updated)
    }

    public func update(_ transform: (inout AppSettingsSnapshot) -> Void) async {
        var next = snapshot
        transform(&next)
        snapshot = next
        try? await store.write(next)
    }
}

/// Root dependency container composing Animeko's networking, persistence, and domain services.
@MainActor
public final class AppContainer: Sendable {
    public let apiBaseURL: URL
    public let httpClient: AniHTTPClient
    public let api: AniAPIServices
    public let bangumiFallback: BangumiFallbackClient
    public let database: AniDatabase
    public let tokenStore: any TokenStore
    public let settingsStore: FileJSONStore<AppSettingsSnapshot>
    public let appSettingsState: AppSettingsState
    public let searchHistoryRepository: SearchHistoryRepository
    public let playbackHistoryRepository: PlaybackHistoryRepository
    public let episodeCollectionPendingRepository: EpisodeCollectionPendingRepository
    public let preferredWebMediaSourceRepository: PreferredWebMediaSourceRepository
    public let danmakuCacheRepository: DanmakuCacheRepository
    public let logWriter: DailyRollingFileLogWriter
    public let sessionManager: SessionManager
    public let notificationBadgeManager: NotificationBadgeManager
    public let watchTogetherManager: WatchTogetherManager
    public let downloadManager: OfflineDownloadManager
    public let mediaSourceManager: MediaSourceManager
    public let hlsProxyServer: LocalHLSProxyServer
    public let backgroundKeepAliveManager: BackgroundKeepAliveManager
    public let torrentEngine: PureSwiftTorrentEngine
    public let pikpakClient: PikPakCloudClient
    public let qbtClient: QBittorrentWebClient
    public let deepLinkResolver: DeepLinkResolver
    public var onSetFullscreenOrientation: (@MainActor @Sendable (Bool) -> Void)?

    public init(
        apiBaseURL: URL = AniAPIConfiguration.defaultBaseURL,
        database: AniDatabase,
        tokenStore: any TokenStore,
        settingsStore: FileJSONStore<AppSettingsSnapshot>,
        mediaSourcesStore: FileJSONStore<MediaSourceStorageSnapshot>? = nil,
        logWriter: DailyRollingFileLogWriter,
        cacheDirectory: URL = FileManager.default.temporaryDirectory.appendingPathComponent("AnimekoCaches", isDirectory: true),
        httpClient: AniHTTPClient? = nil
    ) {
        self.apiBaseURL = apiBaseURL
        self.database = database
        self.tokenStore = tokenStore
        self.settingsStore = settingsStore
        self.appSettingsState = AppSettingsState(store: settingsStore)
        self.logWriter = logWriter

        // Build an unauthenticated helper client specifically for token refresh so 401 refresh never recurses.
        let refreshHTTPClient = httpClient ?? AniHTTPClient(
            serverListProvider: {
                let preferred = await settingsStore.read().preferredServerURL.flatMap(URL.init(string:))
                var ordered = AniServers.orderedEndpoints()
                if let preferred {
                    ordered.removeAll { $0 == preferred }
                    ordered.insert(preferred, at: 0)
                }
                return ordered
            }
        )
        let refreshAuthAPI = UserAuthenticationAniAPI(client: refreshHTTPClient)

        let resolvedClient = httpClient ?? AniHTTPClient(
            serverListProvider: {
                let preferred = await settingsStore.read().preferredServerURL.flatMap(URL.init(string:))
                var ordered = AniServers.orderedEndpoints()
                if let preferred {
                    ordered.removeAll { $0 == preferred }
                    ordered.insert(preferred, at: 0)
                }
                return ordered
            },
            tokenProvider: {
                try? await tokenStore.load()?.aniAccessToken
            },
            tokenRefresher: {
                guard let stored = try? await tokenStore.load(),
                      let refreshToken = stored.refreshToken,
                      !refreshToken.isEmpty else {
                    return nil
                }
                guard let response = try? await refreshAuthAPI.refreshToken(
                    aniRefreshTokenRequest: AniRefreshTokenRequest(refreshToken: refreshToken)
                ) else {
                    return nil
                }
                let updated = AccessTokenPair(
                    aniAccessToken: response.tokens.accessToken,
                    expiresAtMillis: response.tokens.expiresAtMillis,
                    refreshToken: response.tokens.refreshToken,
                    bangumiAccessToken: response.tokens.bangumiAccessToken
                )
                try? await tokenStore.save(updated)
                return updated.aniAccessToken
            }
        )

        self.httpClient = resolvedClient
        self.api = AniAPIServices(client: resolvedClient)
        self.bangumiFallback = BangumiFallbackClient(client: resolvedClient)
        self.searchHistoryRepository = SearchHistoryRepository(database: database)
        self.playbackHistoryRepository = PlaybackHistoryRepository(database: database)
        self.episodeCollectionPendingRepository = EpisodeCollectionPendingRepository(database: database)
        self.preferredWebMediaSourceRepository = PreferredWebMediaSourceRepository(database: database)
        self.danmakuCacheRepository = DanmakuCacheRepository(database: database)
        self.sessionManager = SessionManager(api: self.api, tokenStore: tokenStore)
        self.notificationBadgeManager = NotificationBadgeManager(api: self.api)
        self.watchTogetherManager = WatchTogetherManager(httpClient: resolvedClient, api: self.api.watchTogether)
        self.downloadManager = OfflineDownloadManager(database: database, cacheDirectory: cacheDirectory)
        let resolvedMediaSourcesStore = mediaSourcesStore ?? FileJSONStore(
            fileURL: cacheDirectory.appendingPathComponent("media_sources.json"),
            defaultValue: MediaSourceStorageSnapshot()
        )
        self.mediaSourceManager = MediaSourceManager(
            store: resolvedMediaSourcesStore,
            httpClient: resolvedClient,
            downloadManager: self.downloadManager
        )
        self.hlsProxyServer = LocalHLSProxyServer()
        let keepAlive = BackgroundKeepAliveManager()
        self.backgroundKeepAliveManager = keepAlive
        let engine = PureSwiftTorrentEngine(
            httpClient: resolvedClient,
            cacheDirectory: cacheDirectory.appendingPathComponent("Torrents", isDirectory: true)
        )
        self.torrentEngine = engine
        self.pikpakClient = PikPakCloudClient(httpClient: resolvedClient)
        self.qbtClient = QBittorrentWebClient(httpClient: resolvedClient)
        Task {
            await engine.setActiveCountHandler { activeCount in
                if activeCount > 0 {
                    keepAlive.begin(reason: "bt-active")
                } else {
                    keepAlive.end(reason: "bt-active")
                }
            }
        }
        self.deepLinkResolver = DeepLinkResolver(api: self.api, bangumiFallback: self.bangumiFallback)
    }

    public static func makeLive() -> AppContainer {
        let fileManager = FileManager.default
        let appSupport = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fileManager.temporaryDirectory
        let caches = fileManager.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? fileManager.temporaryDirectory
        let baseDir = appSupport.appendingPathComponent("Animeko", isDirectory: true)
        let dbURL = baseDir.appendingPathComponent("animeko.sqlite")
        let settingsURL = baseDir.appendingPathComponent("settings.json")
        let mediaSourcesURL = baseDir.appendingPathComponent("media_sources.json")
        let logsDir = caches.appendingPathComponent("Logs", isDirectory: true)

        let database: AniDatabase
        do {
            database = try AniDatabase.openOnDisk(at: dbURL)
        } catch {
            NSLog("Falling back to in-memory database: %@", error.localizedDescription)
            database = try! AniDatabase.makeInMemory()
        }

        return AppContainer(
            database: database,
            tokenStore: KeychainTokenStore(),
            settingsStore: FileJSONStore(fileURL: settingsURL, defaultValue: AppSettingsSnapshot()),
            mediaSourcesStore: FileJSONStore(fileURL: mediaSourcesURL, defaultValue: MediaSourceStorageSnapshot()),
            logWriter: DailyRollingFileLogWriter(logsDirectory: logsDir),
            cacheDirectory: caches.appendingPathComponent("MediaCaches", isDirectory: true)
        )
    }

    public static func makeInMemory() throws -> AppContainer {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("animeko-mem-\(UUID().uuidString)", isDirectory: true)
        return AppContainer(
            database: try AniDatabase.makeInMemory(),
            tokenStore: InMemoryTokenStore(),
            settingsStore: FileJSONStore(
                fileURL: tempDir.appendingPathComponent("settings.json"),
                defaultValue: AppSettingsSnapshot()
            ),
            mediaSourcesStore: FileJSONStore(
                fileURL: tempDir.appendingPathComponent("media_sources.json"),
                defaultValue: MediaSourceStorageSnapshot()
            ),
            logWriter: DailyRollingFileLogWriter(logsDirectory: tempDir.appendingPathComponent("Logs", isDirectory: true))
        )
    }
}
