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

/// Manages third-party service credentials (PikPak tokens, qBittorrent password) strictly in Keychain.
public actor ServiceCredentialsManager {
    private static let pikpakService = "org.animeko.animeko.pikpak"
    private static let qbtService = "org.animeko.animeko.qbt"
    private static let mcpService = "org.animeko.animeko.mcp"

    private let secretStore: any SecretStore

    public init(secretStore: any SecretStore) {
        self.secretStore = secretStore
    }

    public func loadPikPakTokens(account: String) async throws -> PikPakSessionTokens? {
        let key = account.isEmpty ? "default" : account.lowercased()
        guard let data = try await secretStore.loadData(service: Self.pikpakService, account: key) else {
            return nil
        }
        return try JSONDecoder().decode(PikPakSessionTokens.self, from: data)
    }

    public func savePikPakTokens(_ tokens: PikPakSessionTokens, account: String) async throws {
        let key = account.isEmpty ? "default" : account.lowercased()
        let data = try JSONEncoder().encode(tokens)
        try await secretStore.saveData(data, service: Self.pikpakService, account: key)
    }

    public func clearPikPakTokens(account: String) async throws {
        let key = account.isEmpty ? "default" : account.lowercased()
        try await secretStore.delete(service: Self.pikpakService, account: key)
    }

    public func loadQBittorrentPassword(serverURL: String, username: String) async throws -> String? {
        let key = "\(serverURL.lowercased())::\(username.lowercased())"
        return try await secretStore.loadString(service: Self.qbtService, account: key)
    }

    public func saveQBittorrentPassword(_ password: String, serverURL: String, username: String) async throws {
        let key = "\(serverURL.lowercased())::\(username.lowercased())"
        if password.isEmpty {
            try await secretStore.delete(service: Self.qbtService, account: key)
        } else {
            try await secretStore.saveString(password, service: Self.qbtService, account: key)
        }
    }

    public func loadMCPToken() async throws -> String? {
        try await secretStore.loadString(service: Self.mcpService, account: "bearer")
    }

    public func saveMCPToken(_ token: String) async throws {
        try await secretStore.saveString(token, service: Self.mcpService, account: "bearer")
    }

    public func loadOrCreateMCPToken() async throws -> String {
        if let token = try await loadMCPToken(), !token.isEmpty { return token }
        let token = MCPServerSettings.generateRandomToken()
        try await saveMCPToken(token)
        return token
    }
}

/// Observable settings holder syncing sanitized `AppSettingsSnapshot` reactively across SwiftUI.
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
        snapshot = await store.read().sanitizedForBackup()
    }

    public func save(_ updated: AppSettingsSnapshot) async {
        let sanitized = updated.sanitizedForBackup()
        snapshot = sanitized
        try? await store.write(sanitized)
    }

    public func update(_ transform: (inout AppSettingsSnapshot) -> Void) async {
        var next = snapshot
        transform(&next)
        let sanitized = next.sanitizedForBackup()
        snapshot = sanitized
        try? await store.write(sanitized)
    }

    public func exportSanitizedBackupJSON() async throws -> Data {
        let sanitized = snapshot.sanitizedForBackup()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(sanitized)
    }

    public func importSanitizedBackupJSON(_ data: Data) async throws -> AppSettingsSnapshot {
        let decoded = try JSONDecoder().decode(AppSettingsSnapshot.self, from: data)
        let merged = snapshot.mergingImportedBackup(decoded)
        snapshot = merged
        try await store.write(merged)
        return merged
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
    public let isUsingFallbackInMemoryDatabase: Bool
    public let tokenStore: any TokenStore
    public let secretStore: any SecretStore
    public let credentialsManager: ServiceCredentialsManager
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
    public let torrentEngine: PureSwiftTorrentEngine
    public let torrentDownloads: TorrentDownloadQueue
    public let torrentRSS: TorrentRSS
    public let pikpakClient: PikPakCloudClient
    public let qbtClient: QBittorrentWebClient
    public let mcpServer: AniMCPServer
    public let deepLinkResolver: DeepLinkResolver
    public var onSetFullscreenOrientation: (@MainActor @Sendable (Bool) -> Void)?
    var isSyncingPlaybackHistory = false

    public init(
        apiBaseURL: URL = AniAPIConfiguration.defaultBaseURL,
        database: AniDatabase,
        isUsingFallbackInMemoryDatabase: Bool = false,
        tokenStore: any TokenStore,
        secretStore: any SecretStore = InMemorySecretStore(),
        settingsStore: FileJSONStore<AppSettingsSnapshot>,
        mediaSourcesStore: FileJSONStore<MediaSourceStorageSnapshot>? = nil,
        logWriter: DailyRollingFileLogWriter,
        cacheDirectory: URL = FileManager.default.temporaryDirectory.appendingPathComponent("AnimekoCaches", isDirectory: true),
        nativeTorrentDirectory: URL? = nil,
        httpClient: AniHTTPClient? = nil
    ) {
        self.apiBaseURL = apiBaseURL
        self.database = database
        self.isUsingFallbackInMemoryDatabase = isUsingFallbackInMemoryDatabase
        self.tokenStore = tokenStore
        self.secretStore = secretStore
        let credMgr = ServiceCredentialsManager(secretStore: secretStore)
        self.credentialsManager = credMgr
        self.settingsStore = settingsStore
        self.appSettingsState = AppSettingsState(store: settingsStore)
        self.logWriter = logWriter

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
        let sessionCredentials = SessionCredentials(store: tokenStore, refreshAPI: refreshAuthAPI)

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
                try? await sessionCredentials.snapshot()?.tokens.aniAccessToken
            },
            tokenRefresher: {
                guard let rejected = AniHTTPClient.rejectedBearerToken else { return nil }
                return await sessionCredentials.refresh(rejectedToken: rejected)?.tokens.aniAccessToken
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
        self.sessionManager = SessionManager(api: self.api, credentials: sessionCredentials)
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
            downloadManager: self.downloadManager,
            historyURL: cacheDirectory.appendingPathComponent("source-health-v1.json")
        )
        self.hlsProxyServer = LocalHLSProxyServer()
        let engine = PureSwiftTorrentEngine(
            httpClient: resolvedClient,
            cacheDirectory: cacheDirectory.appendingPathComponent("Torrents", isDirectory: true)
        )
        self.torrentEngine = engine
        self.torrentDownloads = TorrentDownloadQueue(
            legacy: engine, httpClient: resolvedClient,
            directory: nativeTorrentDirectory ?? cacheDirectory.appendingPathComponent("TorrentDownloads", isDirectory: true),
            logWriter: logWriter
        )
        self.torrentRSS = TorrentRSS(
            client: resolvedClient, queue: self.torrentDownloads,
            directory: nativeTorrentDirectory ?? cacheDirectory.appendingPathComponent("TorrentDownloads", isDirectory: true)
        )
        let pikpak = PikPakCloudClient(httpClient: resolvedClient)
        self.pikpakClient = pikpak
        self.qbtClient = QBittorrentWebClient(httpClient: resolvedClient)
        self.mcpServer = AniMCPServer(
            mediaSourceManager: self.mediaSourceManager,
            logWriter: self.logWriter,
            settingsState: self.appSettingsState,
            httpClient: resolvedClient
        )
        Task {
            await pikpak.setTokenUpdateHandler { updated in
                let email = await settingsStore.read().bitTorrent.pikpakEmail
                if let updated {
                    try? await credMgr.savePikPakTokens(updated, account: email)
                } else {
                    try? await credMgr.clearPikPakTokens(account: email)
                }
            }
        }
        self.deepLinkResolver = DeepLinkResolver(api: self.api, bangumiFallback: self.bangumiFallback)
    }

    /// Migrates any legacy plaintext service credentials in `settings.json` into Keychain,
    /// verifies read-back, then strips them from disk JSON and hydrates runtime clients.
    public func migrateAndHydrateServiceCredentials() async {
        let raw = await settingsStore.read()
        var stripPikPak = false
        var stripQBittorrent = false
        var stripMCP = false

        if let refresh = raw.bitTorrent.pikpakRefreshToken, !refresh.isEmpty {
            let tokens = PikPakSessionTokens(
                accessToken: raw.bitTorrent.pikpakAccessToken ?? "",
                refreshToken: refresh,
                expiresAtMillis: 0
            )
            do {
                try await credentialsManager.savePikPakTokens(tokens, account: raw.bitTorrent.pikpakEmail)
                if try await credentialsManager.loadPikPakTokens(account: raw.bitTorrent.pikpakEmail) != nil {
                    stripPikPak = true
                }
            } catch {}
        }

        if !raw.bitTorrent.qbtPassword.isEmpty && !raw.bitTorrent.qbtServerURL.isEmpty {
            do {
                try await credentialsManager.saveQBittorrentPassword(
                    raw.bitTorrent.qbtPassword,
                    serverURL: raw.bitTorrent.qbtServerURL,
                    username: raw.bitTorrent.qbtUsername
                )
                if try await credentialsManager.loadQBittorrentPassword(
                    serverURL: raw.bitTorrent.qbtServerURL,
                    username: raw.bitTorrent.qbtUsername
                ) != nil {
                    stripQBittorrent = true
                }
            } catch {}
        }

        if !raw.mcpServer.authToken.isEmpty {
            do {
                if try await credentialsManager.loadMCPToken() == nil {
                    try await credentialsManager.saveMCPToken(raw.mcpServer.authToken)
                }
                stripMCP = try await credentialsManager.loadMCPToken()?.isEmpty == false
            } catch {}
        }

        if stripPikPak || stripQBittorrent || stripMCP {
            var migrated = raw
            if stripPikPak {
                migrated.bitTorrent.pikpakAccessToken = nil
                migrated.bitTorrent.pikpakRefreshToken = nil
            }
            if stripQBittorrent { migrated.bitTorrent.qbtPassword = "" }
            if stripMCP { migrated.mcpServer.authToken = "" }
            try? await settingsStore.write(migrated)
        }

        if let storedPikPak = try? await credentialsManager.loadPikPakTokens(account: raw.bitTorrent.pikpakEmail) {
            await pikpakClient.setTokens(storedPikPak)
        }
        if !raw.bitTorrent.qbtServerURL.isEmpty {
            let pwd = (try? await credentialsManager.loadQBittorrentPassword(
                serverURL: raw.bitTorrent.qbtServerURL,
                username: raw.bitTorrent.qbtUsername
            )) ?? ""
            await qbtClient.configure(
                baseURL: raw.bitTorrent.qbtServerURL,
                username: raw.bitTorrent.qbtUsername,
                password: pwd,
                streamBaseURL: raw.bitTorrent.qbtStreamBaseURL
            )
        }
    }

    /// Applies Animeko's peer IP filter rules to the on-device BitTorrent engines.
    public func syncPeerFilterRules() async -> Int {
        guard let rule = try? await api.peerFilterRule.get() else { return 0 }
        let ranges = rule.blockedIpPattern.compactMap { IPSequenceRange.parse($0) }
        await torrentDownloads.updateBlockedIPRanges(ranges)
        return ranges.count
    }

    /// Sends one task through a client scoped to the configured WebUI endpoint.
    public func submitTorrentToQBittorrent(_ source: ResourceLocation) async throws {
        switch source {
        case .magnetLink, .httpTorrentFile: break
        default: throw URLError(.unsupportedURL)
        }
        let settings = appSettingsState.snapshot.bitTorrent
        guard let endpoint = URL(string: settings.qbtServerURL.trimmingCharacters(in: .whitespacesAndNewlines)),
              let scheme = endpoint.scheme?.lowercased(), ["http", "https"].contains(scheme),
              endpoint.host != nil, endpoint.user == nil, endpoint.password == nil,
              endpoint.query == nil, endpoint.fragment == nil else {
            throw CloudBTError.notConfigured(AniL10n.string(
                forKey: "episode_download_qbt_configure", fallback: "Set the qBittorrent WebUI address in BitTorrent settings."
            ))
        }
        let password = try await credentialsManager.loadQBittorrentPassword(
            serverURL: settings.qbtServerURL, username: settings.qbtUsername
        ) ?? ""
        let client = QBittorrentWebClient(
            httpClient: httpClient, baseURL: endpoint.absoluteString, username: settings.qbtUsername,
            password: password, streamBaseURL: settings.qbtStreamBaseURL
        )
        try await client.addTorrent(magnetOrURL: source.uri)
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
        let startupError: String?
        do {
            database = try AniDatabase.openOnDisk(at: dbURL)
            startupError = nil
        } catch {
            let underlying = error as NSError
            let message = "Falling back to in-memory database after opening or migrating \(dbURL.lastPathComponent) failed. [\(underlying.domain) \(underlying.code)] \(String(describing: error))"
            NSLog("%@", message)
            startupError = message
            database = try! AniDatabase.makeInMemory()
        }
        let logWriter = DailyRollingFileLogWriter(logsDirectory: logsDir, startupError: startupError)
        if startupError != nil {
            Task { await logWriter.flushStartupError() }
        }

        return AppContainer(
            database: database,
            isUsingFallbackInMemoryDatabase: startupError != nil,
            tokenStore: KeychainTokenStore(),
            secretStore: KeychainSecretStore(),
            settingsStore: FileJSONStore(fileURL: settingsURL, defaultValue: AppSettingsSnapshot()),
            mediaSourcesStore: FileJSONStore(fileURL: mediaSourcesURL, defaultValue: MediaSourceStorageSnapshot()),
            logWriter: logWriter,
            cacheDirectory: caches.appendingPathComponent("MediaCaches", isDirectory: true),
            nativeTorrentDirectory: baseDir.appendingPathComponent("TorrentDownloads", isDirectory: true)
        )
    }

    public static func makeInMemory() throws -> AppContainer {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("animeko-mem-\(UUID().uuidString)", isDirectory: true)
        return AppContainer(
            database: try AniDatabase.makeInMemory(),
            isUsingFallbackInMemoryDatabase: false,
            tokenStore: InMemoryTokenStore(),
            secretStore: InMemorySecretStore(),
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
