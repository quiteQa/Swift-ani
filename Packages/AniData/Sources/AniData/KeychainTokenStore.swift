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
    private var logoutMarker: String { "\(service).\(account).loggedOut" }

    public init(service: String = "org.animeko.animeko.auth", account: String = "session_tokens") {
        self.service = service
        self.account = account
    }

    public func load() async throws -> AccessTokenPair? {
        guard !UserDefaults.standard.bool(forKey: logoutMarker) else { return nil }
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
        UserDefaults.standard.removeObject(forKey: logoutMarker)
    }

    public func clear() async throws {
        UserDefaults.standard.set(true, forKey: logoutMarker)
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

/// Generic secret storage abstraction for third-party credentials (PikPak, qBittorrent, proxy auth).
public protocol SecretStore: Sendable {
    func loadData(service: String, account: String) async throws -> Data?
    func saveData(_ data: Data, service: String, account: String) async throws
    func delete(service: String, account: String) async throws
}

public extension SecretStore {
    func loadString(service: String, account: String) async throws -> String? {
        guard let data = try await loadData(service: service, account: account) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    func saveString(_ value: String, service: String, account: String) async throws {
        try await saveData(Data(value.utf8), service: service, account: account)
    }
}

/// Keychain-backed secret store isolating third-party passwords and OAuth tokens outside `settings.json`.
public actor KeychainSecretStore: SecretStore {
    public init() {}

    public func loadData(service: String, account: String) async throws -> Data? {
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecAttrAccount: account,
            kSecReturnData: true,
            kSecMatchLimit: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = item as? Data else {
            throw KeychainError.unhandledStatus(status)
        }
        return data
    }

    public func saveData(_ data: Data, service: String, account: String) async throws {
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

    public func delete(service: String, account: String) async throws {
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

/// In-memory secret store for tests and previews.
public actor InMemorySecretStore: SecretStore {
    private var storage: [String: Data] = [:]

    public init() {}

    private func key(_ service: String, _ account: String) -> String { "\(service)::\(account)" }

    public func loadData(service: String, account: String) async throws -> Data? {
        storage[key(service, account)]
    }

    public func saveData(_ data: Data, service: String, account: String) async throws {
        storage[key(service, account)] = data
    }

    public func delete(service: String, account: String) async throws {
        storage.removeValue(forKey: key(service, account))
    }
}
