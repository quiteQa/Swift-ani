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
    public let backgroundKeepAliveManager: BackgroundKeepAliveManager
    public let torrentEngine: PureSwiftTorrentEngine
    public let pikpakClient: PikPakCloudClient
    public let qbtClient: QBittorrentWebClient
    public let mcpServer: AniMCPServer
    public let deepLinkResolver: DeepLinkResolver
    public var onSetFullscreenOrientation: (@MainActor @Sendable (Bool) -> Void)?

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
        let pikpak = PikPakCloudClient(httpClient: resolvedClient)
        self.pikpakClient = pikpak
        self.qbtClient = QBittorrentWebClient(httpClient: resolvedClient)
        self.mcpServer = AniMCPServer(
            mediaSourceManager: self.mediaSourceManager,
            logWriter: self.logWriter,
            settingsState: self.appSettingsState
        )
        Task {
            await engine.setActiveCountHandler { activeCount in
                if activeCount > 0 {
                    keepAlive.begin(reason: "bt-active")
                } else {
                    keepAlive.end(reason: "bt-active")
                }
            }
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
        var needsRewrite = false

        if let refresh = raw.bitTorrent.pikpakRefreshToken, !refresh.isEmpty {
            let tokens = PikPakSessionTokens(
                accessToken: raw.bitTorrent.pikpakAccessToken ?? "",
                refreshToken: refresh,
                expiresAtMillis: 0
            )
            do {
                try await credentialsManager.savePikPakTokens(tokens, account: raw.bitTorrent.pikpakEmail)
                if try await credentialsManager.loadPikPakTokens(account: raw.bitTorrent.pikpakEmail) != nil {
                    needsRewrite = true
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
                    needsRewrite = true
                }
            } catch {}
        }

        if needsRewrite {
            try? await settingsStore.write(raw.sanitizedForBackup())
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

    /// Automatically flushes pending offline playback history & episode collection ops when signed in.
    public func flushPendingOfflineSync() async {
        guard sessionManager.isSignedIn else { return }
        let pendingPlayback = (try? await playbackHistoryRepository.pendingOperations()) ?? []
        let pendingEpisodes = (try? await episodeCollectionPendingRepository.allPending()) ?? []
        guard !pendingPlayback.isEmpty || !pendingEpisodes.isEmpty else { return }

        if !pendingPlayback.isEmpty {
            let isoFormatter = ISO8601DateFormatter()
            isoFormatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            var encodedOps: [AniPlaybackHistoryOp] = []
            var sentIDs: [Int64] = []
            for op in pendingPlayback {
                guard let rowID = op.id else { continue }
                if op.opType == "DELETE" {
                    let ts = Date(timeIntervalSince1970: Double(op.deletedAtMillis ?? Int64(Date().timeIntervalSince1970 * 1000)) / 1000.0)
                    encodedOps.append(.delete(AniDELETE(episodeId: op.episodeId, deletedAt: isoFormatter.string(from: ts))))
                    sentIDs.append(rowID)
                } else if let subjectId = op.subjectId, subjectId > 0 {
                    let ts = Date(timeIntervalSince1970: Double(op.updatedAtMillis ?? Int64(Date().timeIntervalSince1970 * 1000)) / 1000.0)
                    encodedOps.append(.upsert(AniUPSERT(
                        episodeId: op.episodeId,
                        subjectId: subjectId,
                        positionMillis: op.positionMillis ?? 0,
                        durationMillis: op.durationMillis ?? 0,
                        updatedAt: isoFormatter.string(from: ts),
                        episodeSort: op.episodeSort.map(Float.init),
                        subjectName: op.subjectName,
                        subjectImageUrl: op.subjectImageUrl,
                        episodeName: op.episodeName
                    )))
                    sentIDs.append(rowID)
                }
            }
            if !encodedOps.isEmpty,
               let syncRes = try? await api.playbackHistory.sync(aniSyncRequest: AniSyncRequest(ops: encodedOps, lastSyncAt: nil)) {
                try? await playbackHistoryRepository.clearPendingOperations(ids: sentIDs)
                let remoteUpserts: [PlaybackHistoryRecord] = syncRes.upserts.map { item in
                    let parsed = isoFormatter.date(from: item.updatedAt) ?? Date()
                    return PlaybackHistoryRecord(
                        episodeId: item.episodeId,
                        positionMillis: item.positionMillis,
                        subjectId: item.subjectId,
                        episodeSort: item.episodeSort.map(Double.init),
                        subjectName: item.subjectName,
                        subjectImageUrl: item.subjectImageUrl,
                        episodeName: item.episodeName,
                        durationMillis: item.durationMillis,
                        updatedAtMillis: Int64(parsed.timeIntervalSince1970 * 1000),
                        deletedAtMillis: nil
                    )
                }
                try? await playbackHistoryRepository.applyRemoteSync(
                    upserts: remoteUpserts,
                    deletedEpisodeIDs: syncRes.deletes.map(\.episodeId)
                )
            }
        }

        for op in pendingEpisodes {
            let updateType: AniEpisodeCollectionTypeUpdate = op.collectionType == "DONE" ? .done : .notCollected
            if (try? await api.subjects.updateEpisodeCollection(
                subjectId: op.subjectId,
                episodeId: op.episodeId,
                aniUpdateEpisodeCollectionRequest: AniUpdateEpisodeCollectionRequest(episodeCollectionType: updateType)
            )) != nil {
                try? await episodeCollectionPendingRepository.remove(episodeID: op.episodeId)
            }
        }
    }

    /// Loads remote BT peer IP filter rules from Animeko API and pushes them into `PureSwiftTorrentEngine`.
    public func syncPeerFilterRules() async -> Int {
        guard let rule = try? await api.peerFilterRule.get() else { return 0 }
        let ranges = rule.blockedIpPattern.compactMap { IPSequenceRange.parse($0) }
        await torrentEngine.updateBlockedIPRanges(ranges)
        return ranges.count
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
        var usingFallback = false
        do {
            database = try AniDatabase.openOnDisk(at: dbURL)
        } catch {
            NSLog("Falling back to in-memory database: %@", error.localizedDescription)
            usingFallback = true
            database = try! AniDatabase.makeInMemory()
        }

        return AppContainer(
            database: database,
            isUsingFallbackInMemoryDatabase: usingFallback,
            tokenStore: KeychainTokenStore(),
            secretStore: KeychainSecretStore(),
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
