import Foundation

/// HTTP methods supported by `AniHTTPClient`.
public enum HTTPMethod: String, Sendable {
    case get = "GET"
    case post = "POST"
    case put = "PUT"
    case patch = "PATCH"
    case delete = "DELETE"
    case head = "HEAD"
}

/// User-Agent strategy matching Animeko's `ScopedHttpClientUserAgent`.
public enum HTTPUserAgentMode: Sendable {
    case ani(String)
    case browser
    case none

    public static let defaultBrowserUserAgent =
        "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"
}

/// Proxy configuration for `URLSession`.
public struct HTTPProxyConfiguration: Equatable, Hashable, Codable, Sendable {
    public enum Mode: String, Codable, Sendable {
        case disabled
        case system
        case custom
    }

    public let mode: Mode
    public let url: String
    public let username: String?
    public let password: String?

    public init(mode: Mode = .system, url: String = "http://127.0.0.1:7890", username: String? = nil, password: String? = nil) {
        self.mode = mode
        self.url = url
        self.username = username
        self.password = password
    }

    public static let system = HTTPProxyConfiguration(mode: .system)
    public static let disabled = HTTPProxyConfiguration(mode: .disabled)
}

/// Request descriptor executed through `AniHTTPClient`.
public struct AniHTTPRequest: Sendable {
    public var method: HTTPMethod
    public var pathOrURL: String
    public var queryItems: [URLQueryItem]
    public var headers: [String: String]
    public var body: Data?
    public var requiresAuth: Bool
    public var useAniServerFailover: Bool
    public var attachInstallID: Bool
    public var userAgent: HTTPUserAgentMode?
    public var timeout: TimeInterval?

    public init(
        method: HTTPMethod = .get,
        pathOrURL: String,
        queryItems: [URLQueryItem] = [],
        headers: [String: String] = [:],
        body: Data? = nil,
        requiresAuth: Bool = false,
        useAniServerFailover: Bool = true,
        attachInstallID: Bool = true,
        userAgent: HTTPUserAgentMode? = nil,
        timeout: TimeInterval? = nil
    ) {
        self.method = method
        self.pathOrURL = pathOrURL
        self.queryItems = queryItems
        self.headers = headers
        self.body = body
        self.requiresAuth = requiresAuth
        self.useAniServerFailover = useAniServerFailover
        self.attachInstallID = attachInstallID
        self.userAgent = userAgent
        self.timeout = timeout
    }
}

/// Response returned by `AniHTTPClient`.
public struct AniHTTPResponse: Sendable {
    public let statusCode: Int
    public let headers: [String: String]
    public let body: Data
    public let finalURL: URL?

    public init(statusCode: Int, headers: [String: String], body: Data, finalURL: URL?) {
        self.statusCode = statusCode
        self.headers = headers
        self.body = body
        self.finalURL = finalURL
    }

    public func headerValue(for name: String) -> String? {
        let lower = name.lowercased()
        return headers.first { $0.key.lowercased() == lower }?.value
    }

    public var isSuccess: Bool {
        (200..<300).contains(statusCode)
    }
}

/// Errors produced by `AniHTTPClient`.
public enum AniHTTPError: Error, LocalizedError, Equatable, Sendable {
    case invalidURL(String)
    case noServersAvailable
    case allServersFailed(tried: [URL], lastStatusCode: Int?)
    case httpError(statusCode: Int, errorCode: String?, bodyPreview: String)
    case decodingFailed(String)

    public var errorDescription: String? {
        switch self {
        case .invalidURL(let raw):
            return "Invalid URL: \(raw)"
        case .noServersAvailable:
            return "No API servers available."
        case .allServersFailed(_, let lastStatusCode):
            if let code = lastStatusCode {
                return "All Animeko servers failed (HTTP \(code))."
            }
            return "Unable to reach Animeko servers. Please check your network."
        case .httpError(let statusCode, let errorCode, let bodyPreview):
            let detail = bodyPreview.trimmingCharacters(in: .whitespacesAndNewlines)
            if let errorCode, !errorCode.isEmpty {
                return "HTTP \(statusCode) (\(errorCode))\(detail.isEmpty ? "" : ": \(detail)")"
            }
            return "HTTP \(statusCode)\(detail.isEmpty ? "" : ": \(detail)")"
        case .decodingFailed(let detail):
            return "Response decoding failed: \(detail)"
        }
    }
}

/// Transport abstraction allowing deterministic unit testing without real network I/O.
public protocol HTTPTransport: Sendable {
    func perform(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

public struct URLSessionHTTPTransport: HTTPTransport {
    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func perform(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw URLError(.badServerResponse)
        }
        return (data, http)
    }
}

/// Evaluates Animeko failover termination rules matching `ScopedHttpClientFeature.kt`.
public enum AniFailoverPolicy {
    public static let errorCodeHeader = "X-Ani-Error-Code"
    public static let installIDHeader = "X-Ani-Install-Id"
    public static let distroChannelHeader = "X-Ani-Distro-Channel"
    public static let magicAniServerHost = "MAGIC_ANI_SERVER"

    /// Business error status codes that must not trigger failover across sibling Ani servers.
    public static let finalErrorStatuses: Set<Int> = [409, 422, 429]

    public static func isDanmakuPost(method: HTTPMethod, path: String) -> Bool {
        guard method == .post else { return false }
        let v1 = path.range(of: #"^/v1/danmaku/[0-9]+$"#, options: .regularExpression) != nil
        let v2 = path.range(of: #"^/v2/danmaku/episodes/[0-9]+/ani$"#, options: .regularExpression) != nil
        return v1 || v2
    }

    public static func isDanmakuRejection(response: AniHTTPResponse) -> Bool {
        if response.headerValue(for: errorCodeHeader) != nil || response.statusCode == 441 {
            return true
        }
        guard [400, 403, 404].contains(response.statusCode) else { return false }
        let message = String(data: response.body, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        switch response.statusCode {
        case 400:
            return message == "Danmaku content is not allowed"
                || message.hasPrefix("Danmaku is too long,")
                || message == "Invalid episodeId"
        case 403:
            return message.hasPrefix("HTTP 403: User is suspended until ")
        case 404:
            return message == "Episode not found"
        default:
            return false
        }
    }

    public static func shouldStopFailover(response: AniHTTPResponse, isDanmakuPost: Bool) -> Bool {
        if (100..<400).contains(response.statusCode) { return true }
        if finalErrorStatuses.contains(response.statusCode) { return true }
        if response.headerValue(for: errorCodeHeader) != nil { return true }
        if isDanmakuPost && isDanmakuRejection(response: response) { return true }
        return false
    }
}

/// Multi-server sticky failover HTTP client with single-flight bearer refresh and SSE streaming.
public actor AniHTTPClient {
    @TaskLocal public static var pinnedBearerToken: String?
    @TaskLocal public static var rejectedBearerToken: String?
    public typealias TokenProvider = @Sendable () async -> String?
    public typealias TokenRefresher = @Sendable () async -> String?
    public typealias ServerListProvider = @Sendable () async -> [URL]
    public typealias InstallIDProvider = @Sendable () -> String?

    private struct SelectionState {
        let signature: String
        let index: Int
    }

    private var transport: HTTPTransport
    private var streamSession: URLSession
    private let defaultUserAgent: HTTPUserAgentMode
    private let distroChannel: String
    private let defaultTimeout: TimeInterval
    private let serverListProvider: ServerListProvider
    private let installIDProvider: InstallIDProvider
    private let tokenProvider: TokenProvider
    private let tokenRefresher: TokenRefresher

    private var selectionState: SelectionState?
    private var inFlightRefreshTask: Task<String?, Never>?
    private var inFlightRefreshToken: String?

    public init(
        transport: HTTPTransport? = nil,
        streamSession: URLSession = .shared,
        defaultUserAgent: HTTPUserAgentMode = .ani("Animeko/5.0.0 (iOS; SwiftUI)"),
        distroChannel: String = "ios-swiftui",
        defaultTimeout: TimeInterval = 30,
        serverListProvider: @escaping ServerListProvider = { AniServers.orderedEndpoints() },
        installIDProvider: @escaping InstallIDProvider = { nil },
        tokenProvider: @escaping TokenProvider = { nil },
        tokenRefresher: @escaping TokenRefresher = { nil }
    ) {
        self.transport = transport ?? URLSessionHTTPTransport(session: streamSession)
        self.streamSession = streamSession
        self.defaultUserAgent = defaultUserAgent
        self.distroChannel = distroChannel
        self.defaultTimeout = defaultTimeout
        self.serverListProvider = serverListProvider
        self.installIDProvider = installIDProvider
        self.tokenProvider = tokenProvider
        self.tokenRefresher = tokenRefresher
    }

    /// Updates the runtime `URLSession` proxy configuration for subsequent HTTP and SSE requests.
    public func updateProxy(_ config: HTTPProxyConfiguration) {
        let sessionConfig = URLSessionConfiguration.default
        sessionConfig.timeoutIntervalForRequest = defaultTimeout
        #if canImport(CFNetwork)
        switch config.mode {
        case .system:
            sessionConfig.connectionProxyDictionary = nil
        case .disabled:
            sessionConfig.connectionProxyDictionary = [:]
        case .custom:
            if let url = URL(string: config.url), let host = url.host {
                let port = url.port ?? (url.scheme?.lowercased() == "https" ? 443 : 8080)
                let scheme = url.scheme?.lowercased() ?? "http"
                if scheme == "socks5" || scheme == "socks" {
                    sessionConfig.connectionProxyDictionary = [
                        "SOCKSEnable": 1,
                        "SOCKSProxy": host,
                        "SOCKSPort": port,
                    ]
                } else {
                    sessionConfig.connectionProxyDictionary = [
                        "HTTPEnable": 1,
                        "HTTPProxy": host,
                        "HTTPPort": port,
                        "HTTPSEnable": 1,
                        "HTTPSProxy": host,
                        "HTTPSPort": port,
                    ]
                }
            }
        }
        #endif
        let newSession = URLSession(configuration: sessionConfig)
        self.streamSession = newSession
        self.transport = URLSessionHTTPTransport(session: newSession)
    }

    /// Probes connectivity through the active transport/proxy configuration, returning latency in milliseconds.
    public func testProxyConnectivity(testURL: URL = URL(string: "https://api.animeko.org")!) async -> Result<Int, Error> {
        let start = Date()
        var req = URLRequest(url: testURL)
        req.httpMethod = "HEAD"
        req.timeoutInterval = 8
        do {
            _ = try await transport.perform(req)
            return .success(Int(Date().timeIntervalSince(start) * 1000))
        } catch {
            return .failure(error)
        }
    }

    /// Executes an HTTP request with Ani server sticky failover and single-flight 401 refresh.
    public func send(_ request: AniHTTPRequest) async throws -> AniHTTPResponse {
        let pinned = Self.pinnedBearerToken
        let token: String?
        if request.requiresAuth {
            if let pinned { token = pinned } else { token = await tokenProvider() }
        } else {
            token = nil
        }
        let firstResponse = try await executeWithFailover(request, bearerToken: token)

        if request.requiresAuth && pinned == nil && firstResponse.statusCode == 401 {
            if let refreshedToken = await refreshTokenSingleFlight(rejectedToken: token), refreshedToken != token {
                return try await executeWithFailover(request, bearerToken: refreshedToken)
            }
        }
        return firstResponse
    }

    /// Executes an HTTP request and decodes a JSON payload when status is 2xx.
    public func sendJSON<Response: Decodable>(
        _ request: AniHTTPRequest,
        decoder: JSONDecoder = .aniDefault
    ) async throws -> Response {
        let response = try await send(request)
        guard response.isSuccess else {
            let preview = String(data: response.body.prefix(512), encoding: .utf8) ?? ""
            throw AniHTTPError.httpError(
                statusCode: response.statusCode,
                errorCode: response.headerValue(for: AniFailoverPolicy.errorCodeHeader),
                bodyPreview: preview
            )
        }
        do {
            return try decoder.decode(Response.self, from: response.body)
        } catch {
            throw AniHTTPError.decodingFailed(error.localizedDescription)
        }
    }

    /// Reads a size-limited document from a direct HTTP address using the configured proxy session.
    public func fetchDocument(from url: URL, maximumBytes: Int) async throws -> Data {
        let request = AniHTTPRequest(pathOrURL: url.absoluteString, useAniServerFailover: false, attachInstallID: false)
        let urlRequest = buildURLRequest(url: url, request: request, bearerToken: nil, isAniServer: false)
        let (bytes, response) = try await streamSession.bytes(for: urlRequest)
        defer { bytes.task.cancel() }
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        guard (200..<300).contains(http.statusCode) else {
            throw AniHTTPError.httpError(statusCode: http.statusCode, errorCode: nil, bodyPreview: "")
        }
        guard response.expectedContentLength <= Int64(maximumBytes) else {
            throw URLError(.dataLengthExceedsMaximum)
        }
        var data = Data()
        for try await byte in bytes {
            guard data.count < maximumBytes else { throw URLError(.dataLengthExceedsMaximum) }
            data.append(byte)
        }
        return data
    }

    /// Opens a Server-Sent Events stream against the preferred Ani server or direct URL.
    public func streamSSE(_ request: AniHTTPRequest) -> AsyncThrowingStream<ServerSentEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let token = request.requiresAuth ? await tokenProvider() : nil
                    let urls = try await resolveCandidateURLs(for: request)
                    guard let firstURL = urls.first else {
                        throw AniHTTPError.noServersAvailable
                    }
                    var urlRequest = buildURLRequest(
                        url: firstURL,
                        request: request,
                        bearerToken: token,
                        isAniServer: shouldUseAniFailover(for: request)
                    )
                    urlRequest.setValue("text/event-stream", forHTTPHeaderField: "Accept")
                    urlRequest.setValue("no-cache", forHTTPHeaderField: "Cache-Control")

                    let (bytes, response) = try await streamSession.bytes(for: urlRequest)
                    if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                        throw AniHTTPError.httpError(
                            statusCode: http.statusCode,
                            errorCode: http.value(forHTTPHeaderField: AniFailoverPolicy.errorCodeHeader),
                            bodyPreview: ""
                        )
                    }

                    var parser = SSEParser()
                    for try await line in bytes.lines {
                        if let event = parser.feed(line: line) {
                            continuation.yield(event)
                        }
                    }
                    if let finalEvent = parser.finish() {
                        continuation.yield(finalEvent)
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }

    private func refreshTokenSingleFlight(rejectedToken: String?) async -> String? {
        if let existing = inFlightRefreshTask {
            guard inFlightRefreshToken == rejectedToken else { return nil }
            return await existing.value
        }
        let task = Task<String?, Never> {
            await Self.$rejectedBearerToken.withValue(rejectedToken) { await tokenRefresher() }
        }
        inFlightRefreshTask = task
        inFlightRefreshToken = rejectedToken
        let result = await task.value
        inFlightRefreshTask = nil
        inFlightRefreshToken = nil
        return result
    }

    private func shouldUseAniFailover(for request: AniHTTPRequest) -> Bool {
        if !request.useAniServerFailover { return false }
        if request.pathOrURL.hasPrefix("/") { return true }
        if let url = URL(string: request.pathOrURL),
           url.host?.caseInsensitiveCompare(AniFailoverPolicy.magicAniServerHost) == .orderedSame {
            return true
        }
        return false
    }

    private func resolveCandidateURLs(for request: AniHTTPRequest) async throws -> [URL] {
        if shouldUseAniFailover(for: request) {
            let servers = await serverListProvider()
            guard !servers.isEmpty else { throw AniHTTPError.noServersAvailable }

            let signature = servers.map(\.absoluteString).joined(separator: "|")
            let startIndex: Int
            if let state = selectionState, state.signature == signature, servers.indices.contains(state.index) {
                startIndex = state.index
            } else {
                startIndex = 0
            }

            let pathAndQuery: String
            if request.pathOrURL.hasPrefix("/") {
                pathAndQuery = request.pathOrURL
            } else if let magic = URLComponents(string: request.pathOrURL) {
                pathAndQuery = magic.percentEncodedPath + (magic.percentEncodedQuery.map { "?\($0)" } ?? "")
            } else {
                throw AniHTTPError.invalidURL(request.pathOrURL)
            }

            var ordered: [URL] = []
            ordered.reserveCapacity(servers.count)
            for offset in 0..<servers.count {
                let server = servers[(startIndex + offset) % servers.count]
                let url = try composeURL(base: server, pathAndQuery: pathAndQuery, extraQueryItems: request.queryItems)
                ordered.append(url)
            }
            return ordered
        }

        guard let base = URL(string: request.pathOrURL) else {
            throw AniHTTPError.invalidURL(request.pathOrURL)
        }
        let url = try appendQueryItems(to: base, items: request.queryItems)
        return [url]
    }

    private func executeWithFailover(_ request: AniHTTPRequest, bearerToken: String?) async throws -> AniHTTPResponse {
        let isAni = shouldUseAniFailover(for: request)
        if !isAni {
            guard let url = try await resolveCandidateURLs(for: request).first else {
                throw AniHTTPError.invalidURL(request.pathOrURL)
            }
            let urlRequest = buildURLRequest(url: url, request: request, bearerToken: bearerToken, isAniServer: false)
            let (data, http) = try await transport.perform(urlRequest)
            return Self.wrapResponse(data: data, http: http)
        }

        let servers = await serverListProvider()
        guard !servers.isEmpty else { throw AniHTTPError.noServersAvailable }
        let signature = servers.map(\.absoluteString).joined(separator: "|")
        let startIndex: Int
        if let state = selectionState, state.signature == signature, servers.indices.contains(state.index) {
            startIndex = state.index
        } else {
            startIndex = 0
        }

        let urls = try await resolveCandidateURLs(for: request)
        let pathForCheck = urls.first?.path ?? request.pathOrURL
        let danmakuPost = AniFailoverPolicy.isDanmakuPost(method: request.method, path: pathForCheck)

        var lastResponse: AniHTTPResponse?
        for (offset, url) in urls.enumerated() {
            let serverIndex = (startIndex + offset) % servers.count
            let urlRequest = buildURLRequest(url: url, request: request, bearerToken: bearerToken, isAniServer: true)

            do {
                let (data, http) = try await transport.perform(urlRequest)
                let response = Self.wrapResponse(data: data, http: http)
                lastResponse = response

                if AniFailoverPolicy.shouldStopFailover(response: response, isDanmakuPost: danmakuPost) {
                    selectionState = SelectionState(signature: signature, index: serverIndex)
                    return response
                }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                continue
            }
        }

        if let lastResponse {
            return lastResponse
        }
        throw AniHTTPError.allServersFailed(tried: urls, lastStatusCode: nil)
    }

    private func buildURLRequest(
        url: URL,
        request: AniHTTPRequest,
        bearerToken: String?,
        isAniServer: Bool
    ) -> URLRequest {
        var urlRequest = URLRequest(url: url)
        urlRequest.httpMethod = request.method.rawValue
        urlRequest.httpBody = request.body
        urlRequest.timeoutInterval = request.timeout ?? defaultTimeout

        let uaMode = request.userAgent ?? defaultUserAgent
        switch uaMode {
        case .ani(let value):
            urlRequest.setValue(value, forHTTPHeaderField: "User-Agent")
        case .browser:
            urlRequest.setValue(HTTPUserAgentMode.defaultBrowserUserAgent, forHTTPHeaderField: "User-Agent")
        case .none:
            break
        }

        if isAniServer {
            urlRequest.setValue(distroChannel, forHTTPHeaderField: AniFailoverPolicy.distroChannelHeader)
            if request.attachInstallID, let installID = installIDProvider(), !installID.isEmpty {
                urlRequest.setValue(installID, forHTTPHeaderField: AniFailoverPolicy.installIDHeader)
            }
        }

        if let bearerToken, !bearerToken.isEmpty {
            urlRequest.setValue("Bearer \(bearerToken)", forHTTPHeaderField: "Authorization")
        }

        for (name, value) in request.headers {
            urlRequest.setValue(value, forHTTPHeaderField: name)
        }

        return urlRequest
    }

    private func composeURL(base: URL, pathAndQuery: String, extraQueryItems: [URLQueryItem]) throws -> URL {
        let normalizedBase = base.absoluteString.hasSuffix("/")
            ? String(base.absoluteString.dropLast())
            : base.absoluteString
        let normalizedPath = pathAndQuery.hasPrefix("/") ? pathAndQuery : "/\(pathAndQuery)"
        guard let combined = URL(string: normalizedBase + normalizedPath) else {
            throw AniHTTPError.invalidURL(normalizedBase + normalizedPath)
        }
        return try appendQueryItems(to: combined, items: extraQueryItems)
    }

    private func appendQueryItems(to url: URL, items: [URLQueryItem]) throws -> URL {
        guard !items.isEmpty else { return url }
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            throw AniHTTPError.invalidURL(url.absoluteString)
        }
        var existing = components.queryItems ?? []
        existing.append(contentsOf: items)
        components.queryItems = existing
        guard let finalURL = components.url else {
            throw AniHTTPError.invalidURL(url.absoluteString)
        }
        return finalURL
    }

    private static func wrapResponse(data: Data, http: HTTPURLResponse) -> AniHTTPResponse {
        var headers: [String: String] = [:]
        for (key, value) in http.allHeaderFields {
            headers[String(describing: key)] = String(describing: value)
        }
        return AniHTTPResponse(
            statusCode: http.statusCode,
            headers: headers,
            body: data,
            finalURL: http.url
        )
    }
}

public extension JSONDecoder {
    /// Standard decoder configured for Animeko API JSON payloads.
    static var aniDefault: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}

public extension JSONEncoder {
    /// Standard encoder configured for Animeko API JSON payloads.
    static var aniDefault: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }
}
