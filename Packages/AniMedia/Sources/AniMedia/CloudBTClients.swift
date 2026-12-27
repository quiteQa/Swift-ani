import AniCore
import Foundation

// MARK: - Scheme C: PikPak Cloud BT Offline Streaming

public struct PikPakSessionTokens: Codable, Equatable, Sendable {
    public var accessToken: String
    public var refreshToken: String
    public var userID: String?
    public var expiresAtMillis: Int64
    public var clientID: String?
    public var deviceID: String?

    public init(
        accessToken: String,
        refreshToken: String,
        userID: String? = nil,
        expiresAtMillis: Int64,
        clientID: String? = nil,
        deviceID: String? = nil
    ) {
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.userID = userID
        self.expiresAtMillis = expiresAtMillis
        self.clientID = clientID
        self.deviceID = deviceID
    }
}

public struct PikPakResolvedStream: Equatable, Sendable {
    public let fileID: String
    public let fileName: String
    public let streamURL: URL
    public let isHLS: Bool

    public init(fileID: String, fileName: String, streamURL: URL, isHLS: Bool) {
        self.fileID = fileID
        self.fileName = fileName
        self.streamURL = streamURL
        self.isHLS = isHLS
    }
}

public enum CloudBTError: Error, LocalizedError, Equatable, Sendable {
    case notConfigured(String)
    case authFailed(String)
    case captchaChallengeRequired(URL?)
    case offlineTaskFailed(String)
    case streamNotReady
    case networkError(String)

    public var errorDescription: String? {
        switch self {
        case .notConfigured(let msg): return msg
        case .authFailed(let msg): return "登录失败：\(msg)"
        case .captchaChallengeRequired: return "PikPak 需要完成人机验证，请使用网页登录完成认证。"
        case .offlineTaskFailed(let msg): return "云端离线任务失败：\(msg)"
        case .streamNotReady: return "云端文件仍在离线准备中，请稍后重试。"
        case .networkError(let msg): return msg
        }
    }
}

/// PikPak Cloud Drive BT offline-download and HLS/MP4 direct-streaming client (Scheme C).
public actor PikPakCloudClient {
    private static let authBase = "https://user.mypikpak.com"
    private static let driveBase = "https://api-drive.mypikpak.com"
    private static let defaultClientID = "YNxT9w7GMdWvEOKa"

    private let httpClient: AniHTTPClient
    private var tokens: PikPakSessionTokens?
    private var onTokensUpdated: (@Sendable (PikPakSessionTokens?) async -> Void)?

    public init(httpClient: AniHTTPClient, tokens: PikPakSessionTokens? = nil) {
        self.httpClient = httpClient
        self.tokens = tokens
    }

    public func setTokenUpdateHandler(_ handler: (@Sendable (PikPakSessionTokens?) async -> Void)?) {
        onTokensUpdated = handler
    }

    public func setTokens(_ newTokens: PikPakSessionTokens?) {
        tokens = newTokens
    }

    public func currentTokens() -> PikPakSessionTokens? {
        tokens
    }

    public func signIn(username: String, password: String, captchaToken providedCaptchaToken: String? = nil) async throws -> PikPakSessionTokens {
        let deviceID = Self.stableDeviceID(for: username)
        var captchaToken = providedCaptchaToken ?? ""

        // Step 1: Request shield captcha init token before submitting credentials.
        if captchaToken.isEmpty {
            let metaKey = username.contains("@") ? "email" : "phone_number"
            let initPayload: [String: Any] = [
                "client_id": Self.defaultClientID,
                "action": "POST:/v1/auth/signin",
                "device_id": deviceID,
                "captcha_token": "",
                "meta": [metaKey: username],
            ]
            if let initBody = try? JSONSerialization.data(withJSONObject: initPayload),
               let initRes = try? await httpClient.send(AniHTTPRequest(
                    method: .post,
                    pathOrURL: "\(Self.authBase)/v1/shield/captcha/init",
                    headers: [
                        "Content-Type": "application/json",
                        "Accept": "application/json",
                        "X-Device-ID": deviceID,
                    ],
                    body: initBody,
                    requiresAuth: false,
                    useAniServerFailover: false,
                    attachInstallID: false
               )),
               let initJSON = try? JSONSerialization.jsonObject(with: initRes.body) as? [String: Any] {
                if let token = initJSON["captcha_token"] as? String, !token.isEmpty {
                    captchaToken = token
                } else if let challengeStr = initJSON["url"] as? String, !challengeStr.isEmpty {
                    throw CloudBTError.captchaChallengeRequired(URL(string: challengeStr))
                }
            }
        }

        var payload: [String: Any] = [
            "client_id": Self.defaultClientID,
            "username": username,
            "password": password,
        ]
        var headers: [String: String] = [
            "Content-Type": "application/json",
            "Accept": "application/json",
            "X-Device-ID": deviceID,
        ]
        if !captchaToken.isEmpty {
            payload["captcha_token"] = captchaToken
            headers["X-Captcha-Token"] = captchaToken
        }

        let body = try JSONSerialization.data(withJSONObject: payload)
        let response = try await httpClient.send(AniHTTPRequest(
            method: .post,
            pathOrURL: "\(Self.authBase)/v1/auth/signin",
            headers: headers,
            body: body,
            requiresAuth: false,
            useAniServerFailover: false,
            attachInstallID: false
        ))
        guard response.isSuccess,
              let json = try? JSONSerialization.jsonObject(with: response.body) as? [String: Any],
              let accessToken = json["access_token"] as? String,
              let refreshToken = json["refresh_token"] as? String else {
            if let errJSON = try? JSONSerialization.jsonObject(with: response.body) as? [String: Any],
               let errCode = errJSON["error"] as? String,
               errCode.lowercased().contains("captcha") {
                throw CloudBTError.captchaChallengeRequired(URL(string: "https://mypikpak.com/drive/login"))
            }
            let preview = String(data: response.body.prefix(256), encoding: .utf8) ?? "HTTP \(response.statusCode)"
            throw CloudBTError.authFailed(preview)
        }
        let expiresIn = (json["expires_in"] as? Int64) ?? Int64((json["expires_in"] as? Int) ?? 7200)
        let session = PikPakSessionTokens(
            accessToken: accessToken,
            refreshToken: refreshToken,
            userID: json["sub"] as? String,
            expiresAtMillis: Int64(Date().timeIntervalSince1970 * 1000) + expiresIn * 1000,
            clientID: Self.defaultClientID,
            deviceID: deviceID
        )
        tokens = session
        if let onTokensUpdated { await onTokensUpdated(session) }
        return session
    }

    public func refreshTokenIfNeeded() async throws -> String {
        guard let current = tokens else {
            throw CloudBTError.notConfigured("PikPak 账号未登录。")
        }
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        if nowMs < current.expiresAtMillis - 60_000 {
            return current.accessToken
        }
        let effectiveClientID = current.clientID ?? Self.defaultClientID
        let payload: [String: Any] = [
            "client_id": effectiveClientID,
            "grant_type": "refresh_token",
            "refresh_token": current.refreshToken,
        ]
        var headers: [String: String] = [
            "Content-Type": "application/json",
            "Accept": "application/json",
        ]
        if let devID = current.deviceID, !devID.isEmpty {
            headers["X-Device-ID"] = devID
        }
        let body = try JSONSerialization.data(withJSONObject: payload)
        let response = try await httpClient.send(AniHTTPRequest(
            method: .post,
            pathOrURL: "\(Self.authBase)/v1/auth/token",
            headers: headers,
            body: body,
            requiresAuth: false,
            useAniServerFailover: false,
            attachInstallID: false
        ))
        guard response.isSuccess,
              let json = try? JSONSerialization.jsonObject(with: response.body) as? [String: Any],
              let accessToken = json["access_token"] as? String else {
            throw CloudBTError.authFailed("Token 刷新失败 (HTTP \(response.statusCode))")
        }
        let nextRefresh = (json["refresh_token"] as? String) ?? current.refreshToken
        let expiresIn = (json["expires_in"] as? Int64) ?? Int64((json["expires_in"] as? Int) ?? 7200)
        let refreshed = PikPakSessionTokens(
            accessToken: accessToken,
            refreshToken: nextRefresh,
            userID: current.userID,
            expiresAtMillis: nowMs + expiresIn * 1000,
            clientID: effectiveClientID,
            deviceID: current.deviceID
        )
        tokens = refreshed
        if let onTokensUpdated { await onTokensUpdated(refreshed) }
        return accessToken
    }

    private static func stableDeviceID(for seed: String) -> String {
        let base = seed.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let bytes = Array((base.isEmpty ? "animeko-pikpak" : base).utf8)
        var acc: [UInt8] = Array(repeating: 0x5A, count: 16)
        for (i, b) in bytes.enumerated() {
            acc[i % 16] = acc[i % 16] &+ b &+ UInt8((i * 31) & 0xFF)
        }
        return acc.map { String(format: "%02x", $0) }.joined()
    }

    /// Submits a magnet or torrent URL to PikPak cloud offline download and polls for a playable HLS/MP4 stream.
    public func resolveMagnetStream(
        magnetURI: String,
        name: String? = nil,
        maxPollAttempts: Int = 12
    ) async throws -> PikPakResolvedStream {
        let token = try await refreshTokenIfNeeded()
        let createPayload: [String: Any] = [
            "kind": "drive#file",
            "name": name ?? "Animeko BT",
            "upload_type": "UPLOAD_TYPE_URL",
            "url": ["url": magnetURI],
            "folder_type": "DOWNLOAD",
        ]
        let body = try JSONSerialization.data(withJSONObject: createPayload)
        let createRes = try await httpClient.send(AniHTTPRequest(
            method: .post,
            pathOrURL: "\(Self.driveBase)/drive/v1/files",
            headers: [
                "Authorization": "Bearer \(token)",
                "Content-Type": "application/json",
                "Accept": "application/json",
            ],
            body: body,
            requiresAuth: false,
            useAniServerFailover: false,
            attachInstallID: false
        ))
        guard createRes.isSuccess,
              let root = try? JSONSerialization.jsonObject(with: createRes.body) as? [String: Any] else {
            let preview = String(data: createRes.body.prefix(256), encoding: .utf8) ?? "HTTP \(createRes.statusCode)"
            throw CloudBTError.offlineTaskFailed(preview)
        }

        let taskObj = root["task"] as? [String: Any]
        let taskID = taskObj?["id"] as? String
        var fileID = (taskObj?["file_id"] as? String) ?? ((root["file"] as? [String: Any])?["id"] as? String)

        for _ in 0..<maxPollAttempts {
            try Task.checkCancellation()
            if let fid = fileID, !fid.isEmpty {
                if let stream = try? await resolveFileOrFolderStream(fileID: fid, token: token) {
                    return stream
                }
            }
            if let tid = taskID, !tid.isEmpty {
                if let updatedFileID = try? await pollTaskFileID(taskID: tid, token: token), !updatedFileID.isEmpty {
                    fileID = updatedFileID
                    if let stream = try? await resolveFileOrFolderStream(fileID: updatedFileID, token: token) {
                        return stream
                    }
                }
            }
            try await Task.sleep(for: .seconds(2))
        }
        throw CloudBTError.streamNotReady
    }

    private func pollTaskFileID(taskID: String, token: String) async throws -> String? {
        let res = try await httpClient.send(AniHTTPRequest(
            method: .get,
            pathOrURL: "\(Self.driveBase)/drive/v1/tasks/\(taskID)",
            headers: ["Authorization": "Bearer \(token)", "Accept": "application/json"],
            requiresAuth: false,
            useAniServerFailover: false,
            attachInstallID: false
        ))
        guard res.isSuccess,
              let json = try? JSONSerialization.jsonObject(with: res.body) as? [String: Any] else {
            return nil
        }
        if let phase = json["phase"] as? String, phase == "PHASE_TYPE_ERROR" {
            throw CloudBTError.offlineTaskFailed((json["message"] as? String) ?? "Offline download failed")
        }
        return json["file_id"] as? String
    }

    private func resolveFileOrFolderStream(fileID: String, token: String) async throws -> PikPakResolvedStream? {
        let res = try await httpClient.send(AniHTTPRequest(
            method: .get,
            pathOrURL: "\(Self.driveBase)/drive/v1/files/\(fileID)",
            queryItems: [URLQueryItem(name: "_magic", value: "2021")],
            headers: ["Authorization": "Bearer \(token)", "Accept": "application/json"],
            requiresAuth: false,
            useAniServerFailover: false,
            attachInstallID: false
        ))
        guard res.isSuccess,
              let json = try? JSONSerialization.jsonObject(with: res.body) as? [String: Any] else {
            return nil
        }
        let kind = json["kind"] as? String ?? ""
        if kind == "drive#folder" {
            let listRes = try await httpClient.send(AniHTTPRequest(
                method: .get,
                pathOrURL: "\(Self.driveBase)/drive/v1/files",
                queryItems: [
                    URLQueryItem(name: "parent_id", value: fileID),
                    URLQueryItem(name: "limit", value: "50"),
                ],
                headers: ["Authorization": "Bearer \(token)", "Accept": "application/json"],
                requiresAuth: false,
                useAniServerFailover: false,
                attachInstallID: false
            ))
            guard listRes.isSuccess,
                  let listRoot = try? JSONSerialization.jsonObject(with: listRes.body) as? [String: Any],
                  let files = listRoot["files"] as? [[String: Any]] else {
                return nil
            }
            let bestVideo = files
                .filter { ($0["mime_type"] as? String)?.hasPrefix("video/") == true || isVideoFilename($0["name"] as? String ?? "") }
                .max { (Int64($0["size"] as? String ?? "0") ?? 0) < (Int64($1["size"] as? String ?? "0") ?? 0) }
            if let childID = bestVideo?["id"] as? String {
                return try await resolveFileOrFolderStream(fileID: childID, token: token)
            }
            return nil
        }

        let name = (json["name"] as? String) ?? "video"
        // Prefer transcoded HLS/MP4 media stream so MKV/HEVC torrents play natively in AVPlayer
        if let medias = json["medias"] as? [[String: Any]] {
            for media in medias {
                if let link = media["link"] as? [String: Any],
                   let urlStr = link["url"] as? String,
                   let url = URL(string: urlStr) {
                    let isHLS = urlStr.lowercased().contains(".m3u8")
                    return PikPakResolvedStream(fileID: fileID, fileName: name, streamURL: url, isHLS: isHLS)
                }
            }
        }
        if let directStr = json["web_content_link"] as? String, let url = URL(string: directStr) {
            return PikPakResolvedStream(fileID: fileID, fileName: name, streamURL: url, isHLS: false)
        }
        return nil
    }

    private func isVideoFilename(_ name: String) -> Bool {
        let lower = name.lowercased()
        return lower.hasSuffix(".mp4") || lower.hasSuffix(".mkv") || lower.hasSuffix(".mov") || lower.hasSuffix(".m4v") || lower.hasSuffix(".webm")
    }
}

// MARK: - Scheme C: qBittorrent WebUI v2 Remote Downloader

public struct RemoteTorrentItem: Identifiable, Equatable, Sendable {
    public let hash: String
    public let name: String
    public let progress: Double
    public let downloadSpeedBytesPerSec: Int64
    public let uploadSpeedBytesPerSec: Int64
    public let totalBytes: Int64?
    public let completedBytes: Int64?
    public let uploadedBytes: Int64?
    public let connectedSeeds: Int?
    public let connectedLeechers: Int?
    public let estimatedSecondsRemaining: Int?
    public let ratio: Double?
    public let state: String
    public let contentPath: String?

    public var id: String { hash }
    public var isComplete: Bool {
        progress >= 1 || ["uploading", "stalledUP", "forcedUP", "pausedUP", "stoppedUP", "queuedUP", "checkingUP"].contains(state)
    }

    public var isDownloading: Bool {
        !isComplete && ["downloading", "stalledDL", "forcedDL", "queuedDL", "checkingDL", "metaDL", "forcedMetaDL", "allocating"].contains(state)
    }

    private struct WebUIFields: Decodable {
        let hash: String
        let name: String
        let state: String?
        let progress: Double?
        let size: Int64?
        let total_size: Int64?
        let amount_left: Int64?
        let completed: Int64?
        let uploaded: Int64?
        let dlspeed: Int64?
        let upspeed: Int64?
        let num_seeds: Int?
        let num_leechs: Int?
        let eta: Int?
        let ratio: Double?
        let content_path: String?
    }

    static func decodeList(_ data: Data) throws -> [RemoteTorrentItem] {
        func nonnegative<T: BinaryInteger>(_ value: T?) -> T? {
            guard let value, value >= 0 else { return nil }
            return value
        }
        return try JSONDecoder().decode([WebUIFields].self, from: data).map { fields in
            let total = nonnegative(fields.size) ?? nonnegative(fields.total_size)
            let completed = nonnegative(fields.completed) ?? total.flatMap { size in
                nonnegative(fields.amount_left).map { max(0, size - min(size, $0)) }
            }
            let fraction = max(0, min(1, fields.progress ?? 0))
            let ratio = fields.ratio.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
            // qBittorrent uses -1 and a 100-day duration for unavailable estimates.
            let eta = fields.eta.flatMap { $0 >= 0 && $0 < 8_640_000 ? $0 : nil }
            return RemoteTorrentItem(
                hash: fields.hash,
                name: fields.name,
                progress: fraction,
                downloadSpeedBytesPerSec: nonnegative(fields.dlspeed) ?? 0,
                uploadSpeedBytesPerSec: nonnegative(fields.upspeed) ?? 0,
                totalBytes: total,
                completedBytes: completed,
                uploadedBytes: nonnegative(fields.uploaded),
                connectedSeeds: nonnegative(fields.num_seeds),
                connectedLeechers: nonnegative(fields.num_leechs),
                estimatedSecondsRemaining: eta,
                ratio: ratio,
                state: fields.state ?? "unknown",
                contentPath: fields.content_path
            )
        }
    }
}

/// qBittorrent WebUI v2 client for pushing BT tasks to a home NAS / VPS and streaming via Alist/Nginx.
public actor QBittorrentWebClient {
    private let httpClient: AniHTTPClient
    private var baseURL: String
    private var username: String
    private var password: String
    private var streamBaseURL: String
    private var sessionCookie: String?

    public init(
        httpClient: AniHTTPClient,
        baseURL: String = "",
        username: String = "",
        password: String = "",
        streamBaseURL: String = ""
    ) {
        self.httpClient = httpClient
        self.baseURL = baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        self.username = username
        self.password = password
        self.streamBaseURL = streamBaseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
    }

    public func configure(baseURL: String, username: String, password: String, streamBaseURL: String) {
        self.baseURL = baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        self.username = username
        self.password = password
        self.streamBaseURL = streamBaseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        self.sessionCookie = nil
    }

    public func isConfigured() -> Bool {
        !baseURL.isEmpty
    }

    public func login() async throws {
        guard !baseURL.isEmpty else {
            throw CloudBTError.notConfigured("qBittorrent server URL is empty.")
        }
        var components = URLComponents()
        components.queryItems = [
            URLQueryItem(name: "username", value: username),
            URLQueryItem(name: "password", value: password),
        ]
        let formBody = Data((components.percentEncodedQuery ?? "").utf8)
        let response = try await httpClient.send(AniHTTPRequest(
            method: .post,
            pathOrURL: "\(baseURL)/api/v2/auth/login",
            headers: [
                "Content-Type": "application/x-www-form-urlencoded",
                "Referer": baseURL,
            ],
            body: formBody,
            requiresAuth: false,
            useAniServerFailover: false,
            attachInstallID: false
        ))
        let text = String(data: response.body, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard response.isSuccess, text.caseInsensitiveCompare("Ok.") == .orderedSame else {
            throw CloudBTError.authFailed(text.isEmpty ? "HTTP \(response.statusCode)" : text)
        }
        if let setCookie = response.headerValue(for: "Set-Cookie"),
           let sidPart = setCookie.split(separator: ";").first {
            sessionCookie = String(sidPart)
        }
    }

    public func testConnection() async throws -> String {
        if sessionCookie == nil && !username.isEmpty {
            try await login()
        }
        var headers: [String: String] = ["Referer": baseURL]
        if let cookie = sessionCookie { headers["Cookie"] = cookie }
        let res = try await httpClient.send(AniHTTPRequest(
            method: .get,
            pathOrURL: "\(baseURL)/api/v2/app/version",
            headers: headers,
            requiresAuth: false,
            useAniServerFailover: false,
            attachInstallID: false
        ))
        guard res.isSuccess else {
            throw CloudBTError.networkError("qBittorrent returned HTTP \(res.statusCode)")
        }
        return String(data: res.body, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "Connected"
    }

    public func addTorrent(magnetOrURL: String, category: String = "Animeko") async throws {
        if sessionCookie == nil && !username.isEmpty {
            try await login()
        }
        let boundary = "AnimekoQBT-\(UUID().uuidString)"
        var body = Data()
        func appendField(_ name: String, _ value: String) {
            body.append("--\(boundary)\r\n".data(using: .utf8)!)
            body.append("Content-Disposition: form-data; name=\"\(name)\"\r\n\r\n".data(using: .utf8)!)
            body.append("\(value)\r\n".data(using: .utf8)!)
        }
        appendField("urls", magnetOrURL)
        appendField("category", category)
        appendField("sequentialDownload", "true")
        appendField("firstLastPiecePrio", "true")
        body.append("--\(boundary)--\r\n".data(using: .utf8)!)

        var headers: [String: String] = [
            "Content-Type": "multipart/form-data; boundary=\(boundary)",
            "Referer": baseURL,
        ]
        if let cookie = sessionCookie { headers["Cookie"] = cookie }
        let res = try await httpClient.send(AniHTTPRequest(
            method: .post,
            pathOrURL: "\(baseURL)/api/v2/torrents/add",
            headers: headers,
            body: body,
            requiresAuth: false,
            useAniServerFailover: false,
            attachInstallID: false
        ))
        let responseBody = String(decoding: res.body, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard res.isSuccess, responseBody.caseInsensitiveCompare("Fails.") != .orderedSame else {
            throw CloudBTError.offlineTaskFailed("qBittorrent add failed (HTTP \(res.statusCode))")
        }
    }

    public func listTorrents(category: String? = "Animeko") async throws -> [RemoteTorrentItem] {
        guard !baseURL.isEmpty else { throw CloudBTError.notConfigured("qBittorrent server URL is empty.") }
        let query = category.flatMap { $0.isEmpty ? nil : [URLQueryItem(name: "category", value: $0)] } ?? []
        for attempt in 0...1 {
            try Task.checkCancellation()
            if sessionCookie == nil && !username.isEmpty { try await login() }
            var headers: [String: String] = ["Referer": baseURL]
            if let cookie = sessionCookie { headers["Cookie"] = cookie }
            let response = try await httpClient.send(AniHTTPRequest(
                method: .get,
                pathOrURL: "\(baseURL)/api/v2/torrents/info",
                queryItems: query,
                headers: headers,
                requiresAuth: false,
                useAniServerFailover: false,
                attachInstallID: false,
                timeout: 8
            ))
            if attempt == 0 && !username.isEmpty && (response.statusCode == 401 || response.statusCode == 403) {
                sessionCookie = nil
                continue
            }
            guard response.isSuccess else {
                throw CloudBTError.networkError("qBittorrent returned HTTP \(response.statusCode)")
            }
            return try RemoteTorrentItem.decodeList(response.body)
        }
        throw CloudBTError.authFailed("qBittorrent login failed.")
    }

    public func resolvedStreamURL(for fileName: String) -> URL? {
        guard !streamBaseURL.isEmpty else { return nil }
        let encoded = fileName.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? fileName
        return URL(string: "\(streamBaseURL)/\(encoded)")
    }
}
