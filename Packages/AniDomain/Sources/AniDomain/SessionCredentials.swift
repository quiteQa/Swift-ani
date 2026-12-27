import AniAPI
import AniCore
import AniData

/// Orders Keychain mutations and rejects authentication responses from a replaced session.
actor SessionCredentials {
    struct Snapshot: Equatable, Sendable {
        let generation: UInt64
        let tokens: AccessTokenPair
    }

    private let store: any TokenStore
    private let refreshAPI: UserAuthenticationAniAPI
    private(set) var generation: UInt64 = 0
    private var isReadable = true
    private var pendingWrite: Task<Void, Error>?
    private var pendingRefresh: (source: Snapshot, task: Task<Snapshot?, Never>)?

    init(store: any TokenStore, refreshAPI: UserAuthenticationAniAPI) {
        self.store = store
        self.refreshAPI = refreshAPI
    }

    func snapshot() async throws -> Snapshot? {
        let expected = generation
        guard isReadable else { return nil }
        try await pendingWrite?.value
        guard expected == generation, isReadable else { return nil }
        let tokens = try await store.load()
        guard expected == generation, isReadable, let tokens else { return nil }
        return Snapshot(generation: expected, tokens: tokens)
    }

    func install(_ tokens: AccessTokenPair, expectedGeneration: UInt64) async throws -> UInt64 {
        guard expectedGeneration == generation else { throw CancellationError() }
        generation &+= 1
        let installedGeneration = generation
        isReadable = false
        let task = enqueueWrite { try await $0.save(tokens) }
        try await task.value
        guard generation == installedGeneration else { throw CancellationError() }
        isReadable = true
        return installedGeneration
    }

    func clear() async throws {
        generation &+= 1
        isReadable = false
        pendingRefresh?.task.cancel()
        pendingRefresh = nil
        try await enqueueWrite { try await $0.clear() }.value
    }

    func refresh(rejectedToken: String? = nil) async -> Snapshot? {
        guard let source = try? await snapshot(),
              rejectedToken == nil || rejectedToken == source.tokens.aniAccessToken,
              let refreshToken = source.tokens.refreshToken, !refreshToken.isEmpty else { return nil }
        if let pendingRefresh, pendingRefresh.source == source { return await pendingRefresh.task.value }
        let task = Task { [weak self, refreshAPI] () -> Snapshot? in
            do {
                let response = try await AniHTTPClient.$pinnedBearerToken.withValue(source.tokens.aniAccessToken) {
                    try await refreshAPI.refreshToken(
                        aniRefreshTokenRequest: AniRefreshTokenRequest(refreshToken: refreshToken)
                    )
                }
                return try await self?.saveRefresh(response.tokens, replacing: source)
            } catch {
                return nil
            }
        }
        pendingRefresh = (source, task)
        let result = await task.value
        if pendingRefresh?.source == source { pendingRefresh = nil }
        return result
    }

    private func saveRefresh(_ tokens: AniAniTokens, replacing source: Snapshot) async throws -> Snapshot? {
        guard let current = try await snapshot(), current == source, generation == source.generation else { return nil }
        let refreshed = AccessTokenPair(
            aniAccessToken: tokens.accessToken,
            expiresAtMillis: tokens.expiresAtMillis,
            refreshToken: tokens.refreshToken,
            bangumiAccessToken: tokens.bangumiAccessToken
        )
        try await enqueueWrite { try await $0.save(refreshed) }.value
        guard generation == source.generation, isReadable else { return nil }
        return Snapshot(generation: source.generation, tokens: refreshed)
    }

    private func enqueueWrite(_ write: @escaping @Sendable (any TokenStore) async throws -> Void) -> Task<Void, Error> {
        let previous = pendingWrite
        let task = Task { [store] in
            _ = try? await previous?.value
            try await write(store)
        }
        pendingWrite = task
        return task
    }
}
