import Foundation
import Security

/// Authenticated session token bundle persisted securely in Keychain.
public struct AccessTokenPair: Codable, Equatable, Sendable {
    public let aniAccessToken: String
    public let expiresAtMillis: Int64
    public let refreshToken: String?
    public let bangumiAccessToken: String?

    public init(
        aniAccessToken: String,
        expiresAtMillis: Int64,
        refreshToken: String? = nil,
        bangumiAccessToken: String? = nil
    ) {
        self.aniAccessToken = aniAccessToken
        self.expiresAtMillis = expiresAtMillis
        self.refreshToken = refreshToken
        self.bangumiAccessToken = bangumiAccessToken
    }

    public func isExpired(nowMillis: Int64 = Int64(Date().timeIntervalSince1970 * 1000)) -> Bool {
        nowMillis >= expiresAtMillis
    }

    /// Server issues 31-day tokens; Animeko proactively refreshes 7 days before expiry.
    public func needsProactiveRefresh(
        nowMillis: Int64 = Int64(Date().timeIntervalSince1970 * 1000),
        leadTimeMillis: Int64 = 7 * 24 * 3600 * 1000
    ) -> Bool {
        nowMillis + leadTimeMillis >= expiresAtMillis
    }
}

public protocol TokenStore: Sendable {
    func load() async throws -> AccessTokenPair?
    func save(_ tokens: AccessTokenPair) async throws
    func clear() async throws
}

public enum KeychainError: Error, Equatable, Sendable {
    case unhandledStatus(OSStatus)
}

/// Keychain-backed token store replacing plaintext DataStore token storage on Apple platforms.
public actor KeychainTokenStore: TokenStore {
    private let service: String
    private let account: String

    public init(service: String = "org.animeko.animeko.auth", account: String = "session_tokens") {
        self.service = service
        self.account = account
    }

    public func load() async throws -> AccessTokenPair? {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account,
            kSecReturnData: true,
            kSecMatchLimit: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound {
            return nil
        }
        guard status == errSecSuccess, let data = item as? Data else {
            throw KeychainError.unhandledStatus(status)
        }
        return try JSONDecoder().decode(AccessTokenPair.self, from: data)
    }

    public func save(_ tokens: AccessTokenPair) async throws {
        let data = try JSONEncoder().encode(tokens)
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account,
        ]
        let attributes: [CFString: Any] = [
            kSecValueData: data,
            kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        let updateStatus = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if updateStatus == errSecItemNotFound {
            var addQuery = query
            addQuery[kSecValueData] = data
            addQuery[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
            guard addStatus == errSecSuccess else {
                throw KeychainError.unhandledStatus(addStatus)
            }
        } else if updateStatus != errSecSuccess {
            throw KeychainError.unhandledStatus(updateStatus)
        }
    }

    public func clear() async throws {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account,
        ]
        let status = SecItemDelete(query as CFDictionary)
        if status != errSecSuccess && status != errSecItemNotFound {
            throw KeychainError.unhandledStatus(status)
        }
    }
}

/// In-memory token store for unit tests and previews.
public actor InMemoryTokenStore: TokenStore {
    private var tokens: AccessTokenPair?

    public init(initial: AccessTokenPair? = nil) {
        self.tokens = initial
    }

    public func load() async throws -> AccessTokenPair? { tokens }
    public func save(_ tokens: AccessTokenPair) async throws { self.tokens = tokens }
    public func clear() async throws { self.tokens = nil }
}
