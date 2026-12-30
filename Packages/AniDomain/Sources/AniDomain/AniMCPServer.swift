import AniAPI
import AniCore
import AniData
import AniMedia
import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// Discovered local network interface address suitable for connecting an MCP client.
public struct AniNetworkEndpointInfo: Equatable, Identifiable, Sendable {
    public enum Kind: String, Sendable {
        case tailscale
        case hotspot
        case vpn
        case lan
        case loopback

        public var label: String {
            switch self {
            case .tailscale: "Tailscale"
            case .hotspot: "个人热点"
            case .vpn: "VPN / 代理"
            case .lan: "局域网"
            case .loopback: "本机"
            }
        }
    }

    public let interfaceName: String
    public let ipAddress: String
    public let kind: Kind

    public var id: String { "\(interfaceName):\(ipAddress)" }

    public func mcpURL(port: Int) -> String {
        "http://\(ipAddress):\(port)/mcp"
    }
}

/// Live runtime status snapshot of the in-app MCP server.
public struct AniMCPServerStatus: Equatable, Sendable {
    public let isRunning: Bool
    public let bindHost: String
    public let port: UInt16?
    public let requestCount: Int
    public let lastToolName: String?
    public let lastRequestDate: Date?
    public let lastError: String?
    public let endpoints: [AniNetworkEndpointInfo]

    public init(
        isRunning: Bool = false,
        bindHost: String = MCPServerSettings.defaultBindHost,
        port: UInt16? = nil,
        requestCount: Int = 0,
        lastToolName: String? = nil,
        lastRequestDate: Date? = nil,
        lastError: String? = nil,
        endpoints: [AniNetworkEndpointInfo] = []
    ) {
        self.isRunning = isRunning
        self.bindHost = bindHost
        self.port = port
        self.requestCount = requestCount
        self.lastToolName = lastToolName
        self.lastRequestDate = lastRequestDate
        self.lastError = lastError
        self.endpoints = endpoints
    }
}

/// Embedded Streamable HTTP MCP (Model Context Protocol, JSON-RPC 2.0) server running inside Animeko.
/// Uses a POSIX BSD IPv4 socket bound to `0.0.0.0` (or an explicit interface IP) so inbound connections
/// work across Tailscale `utun*` (`100.64.0.0/10`), Personal Hotspot (`bridge100`), Wi-Fi (`en0`), and loopback.
public actor AniMCPServer {
    private static let protocolVersion = "2025-03-26"
    private static let serverName = "animeko-ios-mcp"
    private static let serverVersion = "1.6.0"

    var diagnosticTask: Task<Void, Never>?
    var diagnosticID = ""
    var diagnosticRows: [[String: Any]] = []
    var diagnosticTotal = 0
    var diagnosticStatus = "idle"
    private static let maxRequestBytes = 4 * 1024 * 1024

    let mediaSourceManager: MediaSourceManager
    let diagnosticHTTPClient: AniHTTPClient
    let diagnosticAPI: AniAPIServices
    private let logWriter: DailyRollingFileLogWriter
    private let settingsState: AppSettingsState
    let logger: AniLogger

    private let acceptQueue = DispatchQueue(label: "org.animeko.mcp.accept", qos: .userInitiated)
    private let connectionQueue = DispatchQueue(label: "org.animeko.mcp.conn", qos: .userInitiated, attributes: .concurrent)

    private var serverFD: Int32 = -1
    private var acceptSource: DispatchSourceRead?
    private var boundHost: String = MCPServerSettings.defaultBindHost
    private var boundPort: UInt16?
    private var authToken: String = ""
    private var requireAuth: Bool = true
    private var requestCount: Int = 0
    private var lastToolName: String?
    private var lastRequestDate: Date?
    private var lastError: String?

    public init(
        mediaSourceManager: MediaSourceManager,
        logWriter: DailyRollingFileLogWriter,
        settingsState: AppSettingsState,
        httpClient: AniHTTPClient = AniHTTPClient()
    ) {
        self.mediaSourceManager = mediaSourceManager
        self.diagnosticHTTPClient = httpClient
        self.diagnosticAPI = AniAPIServices(client: httpClient)
        self.logWriter = logWriter
        self.settingsState = settingsState
        self.logger = AniLogger(category: "MCP", fileWriter: logWriter)
    }

    /// Discovers active IPv4 interfaces on the device, prioritizing Tailscale (`100.64.0.0/10`) then LAN.
    public static func discoverEndpoints() -> [AniNetworkEndpointInfo] {
        #if canImport(Darwin)
        var results: [AniNetworkEndpointInfo] = []
        var ifaddrPtr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddrPtr) == 0, let first = ifaddrPtr else {
            return [AniNetworkEndpointInfo(interfaceName: "lo0", ipAddress: "127.0.0.1", kind: .loopback)]
        }
        defer { freeifaddrs(ifaddrPtr) }

        var seenIPs = Set<String>()
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let current = cursor {
            defer { cursor = current.pointee.ifa_next }
            let flags = Int32(current.pointee.ifa_flags)
            guard (flags & IFF_UP) != 0, (flags & IFF_RUNNING) != 0 else { continue }
            guard let addr = current.pointee.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET) else { continue }

            var hostBuffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            let status = getnameinfo(
                addr,
                socklen_t(addr.pointee.sa_len),
                &hostBuffer,
                socklen_t(hostBuffer.count),
                nil,
                0,
                NI_NUMERICHOST
            )
            guard status == 0 else { continue }
            let nullTerminated = hostBuffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
            let ip = String(decoding: nullTerminated, as: UTF8.self)
            guard !ip.isEmpty, !ip.hasPrefix("169.254."), seenIPs.insert(ip).inserted else { continue }

            let iface = String(cString: current.pointee.ifa_name)
            let kind: AniNetworkEndpointInfo.Kind
            if isTailscaleIPv4(ip) {
                kind = .tailscale
            } else if ip == "127.0.0.1" || (flags & IFF_LOOPBACK) != 0 {
                kind = .loopback
            } else if iface.hasPrefix("bridge") || ip.hasPrefix("172.20.10.") {
                kind = .hotspot
            } else if iface.hasPrefix("utun") || ip.hasPrefix("198.18.") {
                kind = .vpn
            } else if iface.hasPrefix("en") {
                kind = .lan
            } else {
                continue
            }
            results.append(AniNetworkEndpointInfo(interfaceName: iface, ipAddress: ip, kind: kind))
        }

        let order: [AniNetworkEndpointInfo.Kind: Int] = [.tailscale: 0, .hotspot: 1, .lan: 2, .vpn: 3, .loopback: 4]
        return results.sorted { lhs, rhs in
            let lo = order[lhs.kind] ?? 9
            let ro = order[rhs.kind] ?? 9
            if lo != ro { return lo < ro }
            return lhs.interfaceName < rhs.interfaceName
        }
        #else
        return [AniNetworkEndpointInfo(interfaceName: "lo0", ipAddress: "127.0.0.1", kind: .loopback)]
        #endif
    }

    private static func isTailscaleIPv4(_ ip: String) -> Bool {
        let octets = ip.split(separator: ".").compactMap { Int($0) }
        guard octets.count == 4 else { return false }
        return octets[0] == 100 && (64...127).contains(octets[1])
    }

    public func status() -> AniMCPServerStatus {
        AniMCPServerStatus(
            isRunning: serverFD >= 0 && boundPort != nil,
            bindHost: boundHost,
            port: boundPort,
            requestCount: requestCount,
            lastToolName: lastToolName,
            lastRequestDate: lastRequestDate,
            lastError: lastError,
            endpoints: Self.discoverEndpoints()
        )
    }

    public func start(
        bindHost: String = MCPServerSettings.defaultBindHost,
        port: Int,
        authToken: String,
        requireAuth: Bool
    ) async throws -> UInt16 {
        let trimmedHost = bindHost.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveHost = trimmedHost.isEmpty ? MCPServerSettings.defaultBindHost : trimmedHost
        let clampedPort = UInt16(max(1024, min(port, 65535)))
        self.authToken = authToken
        self.requireAuth = requireAuth

        if serverFD >= 0, boundPort == clampedPort, boundHost == effectiveHost {
            return clampedPort
        }

        stop()
        lastError = nil

        #if canImport(Darwin)
        let isWildcard = (effectiveHost == "0.0.0.0" || effectiveHost == "*" || effectiveHost == "::")
        let fd: Int32
        var bindResult: Int32 = -1

        if isWildcard {
            // Dual-stack IPv6 socket (IPV6_V6ONLY = 0) accepts both IPv4 (127.0.0.1 / 172.20.10.1 / 100.x)
            // and IPv6 (::1 / fd7a:...) inbound connections (including Egern prefer_ipv6=true).
            let v6fd = Darwin.socket(AF_INET6, SOCK_STREAM, IPPROTO_TCP)
            if v6fd >= 0 {
                var yes: Int32 = 1
                var no: Int32 = 0
                _ = Darwin.setsockopt(v6fd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))
                _ = Darwin.setsockopt(v6fd, SOL_SOCKET, SO_REUSEPORT, &yes, socklen_t(MemoryLayout<Int32>.size))
                _ = Darwin.setsockopt(v6fd, SOL_SOCKET, SO_NOSIGPIPE, &yes, socklen_t(MemoryLayout<Int32>.size))
                _ = Darwin.setsockopt(v6fd, IPPROTO_IPV6, IPV6_V6ONLY, &no, socklen_t(MemoryLayout<Int32>.size))

                var addr6 = sockaddr_in6()
                addr6.sin6_len = UInt8(MemoryLayout<sockaddr_in6>.size)
                addr6.sin6_family = sa_family_t(AF_INET6)
                addr6.sin6_port = clampedPort.bigEndian
                addr6.sin6_addr = in6addr_any

                bindResult = withUnsafePointer(to: &addr6) { ptr in
                    ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { saPtr in
                        Darwin.bind(v6fd, saPtr, socklen_t(MemoryLayout<sockaddr_in6>.size))
                    }
                }
                if bindResult == 0 {
                    fd = v6fd
                } else {
                    Darwin.close(v6fd)
                    fd = Darwin.socket(AF_INET, SOCK_STREAM, IPPROTO_TCP)
                }
            } else {
                fd = Darwin.socket(AF_INET, SOCK_STREAM, IPPROTO_TCP)
            }
        } else {
            fd = Darwin.socket(AF_INET, SOCK_STREAM, IPPROTO_TCP)
        }

        guard fd >= 0 else {
            let err = posixError("socket() 失败")
            lastError = err.localizedDescription
            throw err
        }

        if bindResult != 0 {
            var yes: Int32 = 1
            _ = Darwin.setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))
            _ = Darwin.setsockopt(fd, SOL_SOCKET, SO_REUSEPORT, &yes, socklen_t(MemoryLayout<Int32>.size))
            _ = Darwin.setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &yes, socklen_t(MemoryLayout<Int32>.size))

            var addr = sockaddr_in()
            addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            addr.sin_family = sa_family_t(AF_INET)
            addr.sin_port = clampedPort.bigEndian
            if isWildcard {
                addr.sin_addr = in_addr(s_addr: INADDR_ANY.bigEndian)
            } else {
                var parsedAddr = in_addr()
                guard effectiveHost.withCString({ inet_pton(AF_INET, $0, &parsedAddr) }) == 1 else {
                    Darwin.close(fd)
                    let err = NSError(
                        domain: "AniMCPServer",
                        code: 2,
                        userInfo: [NSLocalizedDescriptionKey: "无效 IPv4 监听地址：\(effectiveHost)"]
                    )
                    lastError = err.localizedDescription
                    throw err
                }
                addr.sin_addr = parsedAddr
            }

            bindResult = withUnsafePointer(to: &addr) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { saPtr in
                    Darwin.bind(fd, saPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
        }

        guard bindResult == 0 else {
            let err = posixError("bind(\(effectiveHost):\(clampedPort)) 失败")
            Darwin.close(fd)
            lastError = err.localizedDescription
            logger.error("MCP 服务绑定失败：\(err.localizedDescription)")
            throw err
        }

        guard Darwin.listen(fd, 64) == 0 else {
            let err = posixError("listen() 失败")
            Darwin.close(fd)
            lastError = err.localizedDescription
            logger.error("MCP 服务监听失败：\(err.localizedDescription)")
            throw err
        }

        let flags = Darwin.fcntl(fd, F_GETFL, 0)
        if flags >= 0 {
            _ = Darwin.fcntl(fd, F_SETFL, flags | O_NONBLOCK)
        }

        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: acceptQueue)
        let workQueue = connectionQueue
        source.setEventHandler { [weak self] in
            guard let self else { return }
            while true {
                var clientAddr = sockaddr_storage()
                var clientLen = socklen_t(MemoryLayout<sockaddr_storage>.size)
                let clientFD: Int32 = withUnsafeMutablePointer(to: &clientAddr) { ptr in
                    ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { saPtr in
                        Darwin.accept(fd, saPtr, &clientLen)
                    }
                }
                if clientFD < 0 {
                    break
                }
                // Darwin inherits O_NONBLOCK from the listening fd; restore blocking mode so SO_RCVTIMEO works cleanly.
                let clientFlags = Darwin.fcntl(clientFD, F_GETFL, 0)
                if clientFlags >= 0 && (clientFlags & O_NONBLOCK) != 0 {
                    _ = Darwin.fcntl(clientFD, F_SETFL, clientFlags & ~O_NONBLOCK)
                }
                var one: Int32 = 1
                _ = Darwin.setsockopt(clientFD, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
                var timeout = timeval(tv_sec: 15, tv_usec: 0)
                _ = Darwin.setsockopt(clientFD, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
                _ = Darwin.setsockopt(clientFD, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))

                workQueue.async {
                    guard let parsed = Self.readFullHTTPRequest(fd: clientFD) else {
                        Darwin.close(clientFD)
                        return
                    }
                    Task {
                        let response = await self.processHTTPRequest(parsed)
                        workQueue.async {
                            Self.writeAll(fd: clientFD, data: response)
                            Darwin.close(clientFD)
                        }
                    }
                }
            }
        }
        source.setCancelHandler {
            Darwin.close(fd)
        }
        source.resume()

        self.serverFD = fd
        self.acceptSource = source
        self.boundHost = effectiveHost
        self.boundPort = clampedPort
        self.lastError = nil
        logger.info("MCP 服务已启动（POSIX TCP），监听 \(effectiveHost):\(clampedPort)")
        return clampedPort
        #else
        let err = NSError(domain: "AniMCPServer", code: 3, userInfo: [NSLocalizedDescriptionKey: "当前平台不支持 POSIX MCP 监听"])
        lastError = err.localizedDescription
        throw err
        #endif
    }

    public func updateAuth(authToken: String, requireAuth: Bool) {
        self.authToken = authToken
        self.requireAuth = requireAuth
    }

    public func stop() {
        diagnosticTask?.cancel()
        diagnosticTask = nil
        diagnosticID = ""
        diagnosticRows.removeAll()
        if let source = acceptSource {
            acceptSource = nil
            serverFD = -1
            source.cancel()
        } else if serverFD >= 0 {
            #if canImport(Darwin)
            Darwin.close(serverFD)
            #endif
            serverFD = -1
        }
        boundPort = nil
    }

    #if canImport(Darwin)
    private func posixError(_ prefix: String) -> NSError {
        let code = errno
        let msg = String(cString: strerror(code))
        return NSError(domain: NSPOSIXErrorDomain, code: Int(code), userInfo: [NSLocalizedDescriptionKey: "\(prefix)：\(msg) (errno \(code))"])
    }
    #endif

    // MARK: - POSIX HTTP Connection Handling

    private struct ParsedHTTPRequest: Sendable {
        let method: String
        let path: String
        let queryItems: [String: String]
        let headers: [String: String]
        let body: Data
    }

    #if canImport(Darwin)
    private static func readFullHTTPRequest(fd: Int32) -> ParsedHTTPRequest? {
        var buffer = Data()
        var chunk = [UInt8](repeating: 0, count: 16_384)
        let delimiter = Data([0x0D, 0x0A, 0x0D, 0x0A]) // \r\n\r\n

        while buffer.count < maxRequestBytes {
            if let headerRange = buffer.range(of: delimiter) {
                let headerData = buffer[..<headerRange.lowerBound]
                let bodyStart = headerRange.upperBound
                guard let headerText = String(data: headerData, encoding: .utf8) else { return nil }
                let lines = headerText.components(separatedBy: "\r\n")
                guard let requestLine = lines.first else { return nil }
                let parts = requestLine.split(separator: " ")
                guard parts.count >= 2 else { return nil }

                let method = String(parts[0]).uppercased()
                let rawTarget = String(parts[1])
                var headers: [String: String] = [:]
                for line in lines.dropFirst() {
                    if let colon = line.firstIndex(of: ":") {
                        let k = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
                        let v = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                        if !k.isEmpty { headers[k] = v }
                    }
                }

                let contentLength = Int(headers["content-length"] ?? "0") ?? 0
                if contentLength > maxRequestBytes { return nil }
                let receivedBodyCount = buffer.count - bodyStart
                if receivedBodyCount >= contentLength {
                    let bodySlice = buffer[bodyStart..<(bodyStart + contentLength)]
                    let (path, query) = splitPathAndQuery(rawTarget)
                    return ParsedHTTPRequest(
                        method: method,
                        path: path,
                        queryItems: query,
                        headers: headers,
                        body: Data(bodySlice)
                    )
                }
            }

            let n = Darwin.recv(fd, &chunk, chunk.count, 0)
            if n < 0 {
                if errno == EINTR { continue }
                break
            }
            if n == 0 {
                break
            }
            buffer.append(contentsOf: chunk[0..<n])
        }
        return nil
    }

    private static func writeAll(fd: Int32, data: Data) {
        data.withUnsafeBytes { rawBuf in
            guard let base = rawBuf.baseAddress else { return }
            var totalSent = 0
            while totalSent < data.count {
                let sent = Darwin.send(fd, base.advanced(by: totalSent), data.count - totalSent, 0)
                if sent < 0 {
                    if errno == EINTR { continue }
                    break
                }
                if sent == 0 { break }
                totalSent += sent
            }
        }
    }

    /// Directly probes `GET /health` over IPv4 TCP (independent of ATS) to verify local interface reachability.
    public nonisolated static func probeHealth(host: String, port: Int) async -> Result<Int, Error> {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let fd = Darwin.socket(AF_INET, SOCK_STREAM, IPPROTO_TCP)
                guard fd >= 0 else {
                    continuation.resume(returning: .failure(NSError(domain: NSPOSIXErrorDomain, code: Int(errno), userInfo: [NSLocalizedDescriptionKey: "socket 失败"])))
                    return
                }
                defer { Darwin.close(fd) }

                var one: Int32 = 1
                _ = Darwin.setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
                var tv = timeval(tv_sec: 2, tv_usec: 0)
                _ = Darwin.setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
                _ = Darwin.setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

                var addr = sockaddr_in()
                addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
                addr.sin_family = sa_family_t(AF_INET)
                addr.sin_port = UInt16(max(1, min(port, 65535))).bigEndian
                guard host.withCString({ inet_pton(AF_INET, $0, &addr.sin_addr) }) == 1 else {
                    continuation.resume(returning: .failure(NSError(domain: "AniMCPServer", code: 10, userInfo: [NSLocalizedDescriptionKey: "无效 IP"])))
                    return
                }

                let rc: Int32 = withUnsafePointer(to: &addr) { ptr in
                    ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { saPtr in
                        Darwin.connect(fd, saPtr, socklen_t(MemoryLayout<sockaddr_in>.size))
                    }
                }
                guard rc == 0 else {
                    let code = errno
                    let msg = String(cString: strerror(code))
                    continuation.resume(returning: .failure(NSError(domain: NSPOSIXErrorDomain, code: Int(code), userInfo: [NSLocalizedDescriptionKey: msg])))
                    return
                }

                let req = "GET /health HTTP/1.1\r\nHost: \(host):\(port)\r\nConnection: close\r\n\r\n"
                Self.writeAll(fd: fd, data: Data(req.utf8))

                var respBuf = [UInt8](repeating: 0, count: 1024)
                let n = Darwin.recv(fd, &respBuf, respBuf.count, 0)
                guard n > 0 else {
                    let msg = n == 0 ? "连接被远端关闭" : String(cString: strerror(errno))
                    continuation.resume(returning: .failure(NSError(domain: "AniMCPServer", code: 11, userInfo: [NSLocalizedDescriptionKey: msg])))
                    return
                }
                let text = String(decoding: respBuf[0..<n], as: UTF8.self)
                let firstLine = text.components(separatedBy: "\r\n").first ?? ""
                let parts = firstLine.split(separator: " ")
                if parts.count >= 2, let code = Int(parts[1]) {
                    continuation.resume(returning: .success(code))
                } else {
                    continuation.resume(returning: .failure(NSError(domain: "AniMCPServer", code: 12, userInfo: [NSLocalizedDescriptionKey: "响应异常"])))
                }
            }
        }
    }
    #endif

    private static func splitPathAndQuery(_ rawTarget: String) -> (String, [String: String]) {
        guard let qIndex = rawTarget.firstIndex(of: "?") else {
            return (rawTarget, [:])
        }
        let path = String(rawTarget[..<qIndex])
        let queryStr = String(rawTarget[rawTarget.index(after: qIndex)...])
        var dict: [String: String] = [:]
        for pair in queryStr.split(separator: "&") {
            let kv = pair.split(separator: "=", maxSplits: 1)
            let k = String(kv[0]).removingPercentEncoding ?? String(kv[0])
            let v = kv.count > 1 ? (String(kv[1]).removingPercentEncoding ?? String(kv[1])) : ""
            if !k.isEmpty { dict[k] = v }
        }
        return (path, dict)
    }

    private func isAuthorized(_ req: ParsedHTTPRequest) -> Bool {
        guard requireAuth else { return true }
        guard !authToken.isEmpty else { return false }
        var presented: String?
        if let auth = req.headers["authorization"] {
            if auth.lowercased().hasPrefix("bearer ") {
                presented = String(auth.dropFirst(7)).trimmingCharacters(in: .whitespaces)
            } else {
                presented = auth.trimmingCharacters(in: .whitespaces)
            }
        } else if let qToken = req.queryItems["token"], !qToken.isEmpty {
            presented = qToken
        }
        guard let presented else { return false }
        return constantTimeEqual(presented, authToken)
    }

    private func constantTimeEqual(_ a: String, _ b: String) -> Bool {
        let aBytes = Array(a.utf8)
        let bBytes = Array(b.utf8)
        guard aBytes.count == bBytes.count else { return false }
        var diff: UInt8 = 0
        for i in 0..<aBytes.count {
            diff |= aBytes[i] ^ bBytes[i]
        }
        return diff == 0
    }

    private func processHTTPRequest(_ req: ParsedHTTPRequest) async -> Data {
        if req.method == "OPTIONS" {
            return httpResponse(status: 204, statusText: "No Content", contentType: "text/plain", body: Data())
        }

        if req.path == "/health" && req.method == "GET" {
            let level = await logWriter.currentMinimumLevel()
            let payload: [String: Any] = [
                "status": "ok",
                "service": Self.serverName,
                "version": Self.serverVersion,
                "protocolVersion": Self.protocolVersion,
                "logLevel": level.label,
            ]
            return jsonHTTPResponse(status: 200, statusText: "OK", object: payload)
        }

        guard isAuthorized(req) else {
            return jsonHTTPResponse(
                status: 401,
                statusText: "Unauthorized",
                object: ["error": "Unauthorized: invalid or missing Bearer token"]
            )
        }

        if req.path == "/mcp" || req.path == "/" {
            switch req.method {
            case "DELETE":
                return httpResponse(status: 200, statusText: "OK", contentType: "application/json", body: Data("{}".utf8))
            case "GET":
                let info: [String: Any] = [
                    "service": Self.serverName,
                    "version": Self.serverVersion,
                    "protocolVersion": Self.protocolVersion,
                    "transport": "streamable-http",
                    "hint": "Send JSON-RPC 2.0 POST requests to /mcp",
                ]
                return jsonHTTPResponse(status: 200, statusText: "OK", object: info)
            case "POST":
                return await handleMCPJSONRPC(body: req.body)
            default:
                return httpResponse(status: 405, statusText: "Method Not Allowed", contentType: "text/plain", body: Data())
            }
        }

        return jsonHTTPResponse(status: 404, statusText: "Not Found", object: ["error": "Not Found"])
    }

    private func httpResponse(status: Int, statusText: String, contentType: String, body: Data) -> Data {
        let headers = [
            "HTTP/1.1 \(status) \(statusText)",
            "Content-Type: \(contentType)",
            "Content-Length: \(body.count)",
            "Access-Control-Allow-Origin: *",
            "Access-Control-Allow-Methods: GET, POST, DELETE, OPTIONS",
            "Access-Control-Allow-Headers: Content-Type, Authorization, Mcp-Session-Id",
            "Connection: close",
            "",
            "",
        ].joined(separator: "\r\n")
        return Data(headers.utf8) + body
    }

    private func jsonHTTPResponse(status: Int, statusText: String, object: Any) -> Data {
        let data = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data("{}".utf8)
        return httpResponse(status: status, statusText: statusText, contentType: "application/json; charset=utf-8", body: data)
    }

    // MARK: - MCP JSON-RPC 2.0 Dispatcher

    private func handleMCPJSONRPC(body: Data) async -> Data {
        guard let json = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
              let method = json["method"] as? String else {
            return jsonHTTPResponse(
                status: 400,
                statusText: "Bad Request",
                object: jsonRPCError(id: NSNull(), code: -32700, message: "Invalid JSON-RPC 2.0 payload")
            )
        }

        let requestID = json["id"]
        let params = json["params"] as? [String: Any] ?? [:]

        requestCount += 1
        lastRequestDate = Date()

        // JSON-RPC notifications omit `id` and expect 202 Accepted.
        if requestID == nil && method.hasPrefix("notifications/") {
            return httpResponse(status: 202, statusText: "Accepted", contentType: "application/json", body: Data())
        }

        let effectiveID: Any = requestID ?? NSNull()

        switch method {
        case "initialize":
            let result: [String: Any] = [
                "protocolVersion": Self.protocolVersion,
                "capabilities": [
                    "tools": ["listChanged": false],
                ],
                "serverInfo": [
                    "name": Self.serverName,
                    "version": Self.serverVersion,
                ],
                "instructions": "Animeko iOS MCP 提供数据源与订阅管理、逐步解析、视频试播、HLS 分析、日志诊断及播放设置。",
            ]
            return jsonHTTPResponse(status: 200, statusText: "OK", object: jsonRPCResult(id: effectiveID, result: result))

        case "ping":
            return jsonHTTPResponse(status: 200, statusText: "OK", object: jsonRPCResult(id: effectiveID, result: [:]))

        case "tools/list":
            return jsonHTTPResponse(
                status: 200,
                statusText: "OK",
                object: jsonRPCResult(id: effectiveID, result: ["tools": Self.toolDefinitions()])
            )

        case "tools/call":
            guard let toolName = params["name"] as? String else {
                return jsonHTTPResponse(
                    status: 200,
                    statusText: "OK",
                    object: jsonRPCError(id: effectiveID, code: -32602, message: "Missing tool name")
                )
            }
            let arguments = params["arguments"] as? [String: Any] ?? [:]
            lastToolName = toolName
            let (text, isError) = await executeTool(name: toolName, arguments: arguments)
            let result: [String: Any] = [
                "content": [
                    ["type": "text", "text": text],
                ],
                "isError": isError,
            ]
            return jsonHTTPResponse(status: 200, statusText: "OK", object: jsonRPCResult(id: effectiveID, result: result))

        default:
            return jsonHTTPResponse(
                status: 200,
                statusText: "OK",
                object: jsonRPCError(id: effectiveID, code: -32601, message: "Method not found: \(method)")
            )
        }
    }

    private func jsonRPCResult(id: Any, result: Any) -> [String: Any] {
        [
            "jsonrpc": "2.0",
            "id": id,
            "result": result,
        ]
    }

    private func jsonRPCError(id: Any, code: Int, message: String) -> [String: Any] {
        [
            "jsonrpc": "2.0",
            "id": id,
            "error": [
                "code": code,
                "message": message,
            ],
        ]
    }

    // MARK: - Tool Execution

    private func executeTool(name: String, arguments: [String: Any]) async -> (String, Bool) {
        do {
            switch name {
            case "list_media_sources":
                return (try await toolListMediaSources(arguments), false)
            case "add_subscription":
                return (try await toolAddSubscription(arguments), false)
            case "remove_subscription":
                return (try await toolRemoveSubscription(arguments), false)
            case "sync_subscriptions":
                return (try await toolSyncSubscriptions(arguments), false)
            case "import_subscription_json":
                return (try await toolImportSubscriptionJSON(arguments), false)
            case "add_selector_source":
                return (try await toolAddSelectorSource(arguments), false)
            case "add_json_api_source":
                return (try await toolAddJsonApiSource(arguments), false)
            case "add_rss_source":
                return (try await toolAddRssSource(arguments), false)
            case "set_media_source_enabled":
                return (try await toolSetMediaSourceEnabled(arguments), false)
            case "delete_media_source":
                return (try await toolDeleteMediaSource(arguments), false)
            case "test_media_source":
                return (try await toolTestMediaSource(arguments), false)
            case "get_log_status":
                return (try await toolGetLogStatus(), false)
            case "set_log_level":
                return (try await toolSetLogLevel(arguments), false)
            case "read_logs":
                return (try await toolReadLogs(arguments), false)
            case "analyze_logs":
                return (try await toolAnalyzeLogs(arguments), false)
            case "get_playback_settings":
                return (try await toolGetPlaybackSettings(), false)
            case "update_playback_settings":
                return (try await toolUpdatePlaybackSettings(arguments), false)
            default:
                if let diagnostic = try await executeDiagnosticTool(name: name, arguments: arguments) {
                    return (prettyJSON(diagnostic), false)
                }
                return ("未知工具：\(name)", true)
            }
        } catch {
            logger.error("MCP 工具 \(name) 执行失败：\(error.localizedDescription)")
            return ("执行 \(name) 失败：\(error.localizedDescription)", true)
        }
    }

    private func prettyJSON(_ obj: Any) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys]),
              let str = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return str
    }

    // MARK: - Source Management Tools

    private func toolListMediaSources(_ args: [String: Any]) async throws -> String {
        let includeDisabled = (args["includeDisabled"] as? Bool) ?? true
        let snap = await mediaSourceManager.snapshot()

        let subs: [[String: Any]] = snap.subscriptions.map { sub in
            var dict: [String: Any] = [
                "subscriptionId": sub.subscriptionId,
                "name": sub.displayName,
                "url": sub.url,
                "enabled": sub.enabled,
            ]
            if let count = sub.lastSourceCount { dict["lastSourceCount"] = count }
            if let err = sub.lastError { dict["lastError"] = err }
            if let ts = sub.lastUpdatedMillis { dict["lastUpdatedMillis"] = ts }
            return dict
        }

        let instances: [[String: Any]] = snap.instances.compactMap { inst -> [String: Any]? in
            if !includeDisabled && !inst.enabled { return nil }
            var dict: [String: Any] = [
                "instanceId": inst.instanceId,
                "factoryId": inst.factoryId,
                "displayName": inst.displayName,
                "enabled": inst.enabled,
                "tags": inst.tags,
            ]
            if let subId = inst.subscriptionId { dict["subscriptionId"] = subId }
            switch inst.payload {
            case .selector(let cfg):
                dict["searchUrl"] = cfg.searchURLTemplate
                dict["subjectFormat"] = cfg.subjectFormat
                dict["channelFormat"] = cfg.channelFormat
                dict["tier"] = cfg.tier
            case .jsonAPI(let cfg):
                dict["searchUrl"] = cfg.searchURLTemplate
                dict["channelFormat"] = cfg.channelFormat
                dict["tier"] = cfg.tier
            case .rss(let cfg):
                dict["searchUrl"] = cfg.searchURLTemplate
                dict["tier"] = cfg.tier
            case .jellyfinEmby(let cfg):
                dict["baseUrl"] = cfg.baseURL
                dict["tier"] = 0
            case .ikaros(let cfg):
                dict["baseUrl"] = cfg.baseURL
                dict["tier"] = 0
            }
            return dict
        }

        return prettyJSON([
            "parserVersion": snap.parserVersion,
            "subscriptionCount": subs.count,
            "instanceCount": instances.count,
            "subscriptions": subs,
            "instances": instances,
        ])
    }

    private func toolAddSubscription(_ args: [String: Any]) async throws -> String {
        guard let url = (args["url"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !url.isEmpty else {
            throw NSError(domain: "AniMCP", code: 100, userInfo: [NSLocalizedDescriptionKey: "缺少 url 参数"])
        }
        let name = (args["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let record = try await mediaSourceManager.addSubscription(url: url, name: name?.isEmpty == true ? nil : name)
        let snap = await mediaSourceManager.snapshot()
        let updated = snap.subscriptions.first { $0.subscriptionId == record.subscriptionId }
        logger.info("MCP 添加订阅：\(url)，解析源数量：\(updated?.lastSourceCount ?? 0)")
        return prettyJSON([
            "subscriptionId": record.subscriptionId,
            "url": url,
            "name": updated?.displayName ?? record.displayName,
            "parsedSourceCount": updated?.lastSourceCount ?? 0,
            "lastError": updated?.lastError as Any,
        ])
    }

    private func toolRemoveSubscription(_ args: [String: Any]) async throws -> String {
        guard let subID = (args["subscriptionId"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !subID.isEmpty else {
            throw NSError(domain: "AniMCP", code: 101, userInfo: [NSLocalizedDescriptionKey: "缺少 subscriptionId 参数"])
        }
        try await mediaSourceManager.removeSubscription(id: subID)
        logger.info("MCP 删除订阅：\(subID)")
        return prettyJSON(["removed": true, "subscriptionId": subID])
    }

    private func toolSyncSubscriptions(_ args: [String: Any]) async throws -> String {
        if let subID = (args["subscriptionId"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !subID.isEmpty {
            await mediaSourceManager.syncSubscription(id: subID)
        } else {
            await mediaSourceManager.syncAllSubscriptions(force: true)
        }
        let snap = await mediaSourceManager.snapshot()
        let summary: [[String: Any]] = snap.subscriptions.map { sub in
            [
                "subscriptionId": sub.subscriptionId,
                "name": sub.displayName,
                "lastSourceCount": sub.lastSourceCount ?? 0,
                "lastError": sub.lastError ?? "",
            ]
        }
        return prettyJSON([
            "synced": true,
            "totalInstances": snap.instances.count,
            "subscriptions": summary,
        ])
    }

    private func toolImportSubscriptionJSON(_ args: [String: Any]) async throws -> String {
        guard let jsonText = args["json"] as? String, !jsonText.isEmpty,
              let data = jsonText.data(using: .utf8) else {
            throw NSError(domain: "AniMCP", code: 102, userInfo: [NSLocalizedDescriptionKey: "缺少有效的 json 字符串参数"])
        }
        let groupId = (args["groupId"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveGroup = (groupId?.isEmpty == false) ? groupId! : "mcp-import"
        let imported = try await mediaSourceManager.importSubscriptionPayload(data: data, groupId: effectiveGroup)
        logger.info("MCP 导入订阅 JSON，新增/更新 \(imported.count) 个数据源")
        return prettyJSON([
            "importedCount": imported.count,
            "sources": imported.map { ["instanceId": $0.instanceId, "displayName": $0.displayName, "factoryId": $0.factoryId] },
        ])
    }

    private func toolAddSelectorSource(_ args: [String: Any]) async throws -> String {
        guard let name = (args["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty,
              let searchUrl = (args["searchUrl"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !searchUrl.isEmpty else {
            throw NSError(domain: "AniMCP", code: 103, userInfo: [NSLocalizedDescriptionKey: "缺少 name 或 searchUrl 参数"])
        }

        let config = SelectorMediaSourceConfig(
            searchURLTemplate: searchUrl,
            baseURL: (args["baseUrl"] as? String) ?? "",
            subjectFormat: (args["subjectFormat"] as? String) ?? "a",
            subjectItemSelector: (args["subjectItemSelector"] as? String) ?? "a",
            subjectNameSelector: args["subjectNameSelector"] as? String,
            subjectLinksSelector: args["subjectLinksSelector"] as? String,
            subjectLinkTemplate: args["subjectLinkTemplate"] as? String,
            subjectURLAttr: (args["subjectURLAttr"] as? String) ?? "href",
            channelFormat: (args["channelFormat"] as? String) ?? "index-grouped",
            channelNameSelector: args["channelNameSelector"] as? String,
            matchChannelNameRegex: args["matchChannelNameRegex"] as? String,
            episodeListSelector: (args["episodeListSelector"] as? String) ?? ".anthology-list-box",
            episodeItemSelector: (args["episodeItemSelector"] as? String) ?? "a",
            matchEpisodeSortRegex: args["matchEpisodeSortRegex"] as? String,
            matchVideoRegex: (args["matchVideoRegex"] as? String) ?? #"(?i)\.(m3u8|mp4)(\?.*)?$"#,
            userAgent: args["userAgent"] as? String,
            customHeaders: parseStringDict(args["customHeaders"]),
            videoHeaders: parseStringDict(args["videoHeaders"]),
            searchUseOnlyFirstWord: (args["searchUseOnlyFirstWord"] as? Bool) ?? false,
            searchRemoveSpecial: (args["searchRemoveSpecial"] as? Bool) ?? false,
            tier: (args["tier"] as? Int) ?? 1,
            tags: (args["tags"] as? [String]) ?? ["mcp"]
        )

        let instanceId = (args["instanceId"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "mcp-selector-\(UUID().uuidString.prefix(8))"
        let record = MediaSourceInstanceRecord(
            instanceId: instanceId,
            factoryId: "web-selector",
            displayName: name,
            enabled: (args["enabled"] as? Bool) ?? true,
            tags: config.tags,
            payload: .selector(config)
        )
        try await mediaSourceManager.upsertCustomSource(record)
        logger.info("MCP 保存网页选择器源：\(name) (\(instanceId))")
        return prettyJSON(["saved": true, "instanceId": instanceId, "displayName": name, "factoryId": "web-selector"])
    }

    private func toolAddJsonApiSource(_ args: [String: Any]) async throws -> String {
        guard let name = (args["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty,
              let searchUrl = (args["searchUrl"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !searchUrl.isEmpty,
              let subjectUrl = (args["subjectUrl"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !subjectUrl.isEmpty else {
            throw NSError(domain: "AniMCP", code: 104, userInfo: [NSLocalizedDescriptionKey: "缺少 name、searchUrl 或 subjectUrl 参数"])
        }

        let channelsPath = (args["channelsPath"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        let config = JsonApiMediaSourceConfig(
            searchURLTemplate: searchUrl,
            searchMethod: (args["searchMethod"] as? String) ?? "GET",
            searchBodyTemplate: args["searchBodyTemplate"] as? String,
            searchItemsPath: (args["searchItemsPath"] as? String) ?? "$.data[*]",
            subjectIDPath: (args["subjectIDPath"] as? String) ?? "$.id",
            subjectNamePath: (args["subjectNamePath"] as? String) ?? "$.name",
            subjectURLTemplate: subjectUrl,
            subjectMethod: (args["subjectMethod"] as? String) ?? "GET",
            subjectBodyTemplate: args["subjectBodyTemplate"] as? String,
            channelFormat: (args["channelFormat"] as? String) ?? (channelsPath != nil ? "grouped" : "flat"),
            channelsPath: channelsPath,
            channelNamePath: args["channelNamePath"] as? String,
            episodeItemsPath: (args["episodeItemsPath"] as? String) ?? "$.episodes[*]",
            episodeNamePath: (args["episodeNamePath"] as? String) ?? "$.name",
            episodeSortPath: args["episodeSortPath"] as? String,
            episodePlayURLPath: (args["episodePlayURLPath"] as? String) ?? "$.url",
            playResolveURLTemplate: args["playResolveURLTemplate"] as? String,
            playMethod: (args["playMethod"] as? String) ?? "GET",
            playBodyTemplate: args["playBodyTemplate"] as? String,
            playResolvedStreamPath: args["playResolvedStreamPath"] as? String,
            playCandidatesPath: args["playCandidatesPath"] as? String,
            playCandidateChannelPath: args["playCandidateChannelPath"] as? String,
            playReferer: args["playReferer"] as? String,
            searchPageSize: (args["searchPageSize"] as? Int) ?? 20,
            userAgent: args["userAgent"] as? String,
            headers: parseStringDict(args["headers"]),
            tier: (args["tier"] as? Int) ?? 1,
            tags: (args["tags"] as? [String]) ?? ["mcp"]
        )

        let instanceId = (args["instanceId"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "mcp-jsonapi-\(UUID().uuidString.prefix(8))"
        let record = MediaSourceInstanceRecord(
            instanceId: instanceId,
            factoryId: "json-api",
            displayName: name,
            enabled: (args["enabled"] as? Bool) ?? true,
            tags: config.tags,
            payload: .jsonAPI(config)
        )
        try await mediaSourceManager.upsertCustomSource(record)
        logger.info("MCP 保存 JSON API 源：\(name) (\(instanceId))")
        return prettyJSON(["saved": true, "instanceId": instanceId, "displayName": name, "factoryId": "json-api"])
    }

    private func toolAddRssSource(_ args: [String: Any]) async throws -> String {
        guard let name = (args["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty,
              let searchUrl = (args["searchUrl"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !searchUrl.isEmpty else {
            throw NSError(domain: "AniMCP", code: 105, userInfo: [NSLocalizedDescriptionKey: "缺少 name 或 searchUrl 参数"])
        }
        let tags = (args["tags"] as? [String]) ?? ["bt", "rss", "mcp"]
        let config = RssMediaSourceConfig(
            searchURLTemplate: searchUrl,
            tier: (args["tier"] as? Int) ?? 2,
            tags: tags
        )
        let instanceId = (args["instanceId"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "mcp-rss-\(UUID().uuidString.prefix(8))"
        let record = MediaSourceInstanceRecord(
            instanceId: instanceId,
            factoryId: "rss",
            displayName: name,
            enabled: (args["enabled"] as? Bool) ?? true,
            tags: tags,
            payload: .rss(config)
        )
        try await mediaSourceManager.upsertCustomSource(record)
        logger.info("MCP 保存 RSS/BT 源：\(name) (\(instanceId))")
        return prettyJSON(["saved": true, "instanceId": instanceId, "displayName": name, "factoryId": "rss"])
    }

    private func toolSetMediaSourceEnabled(_ args: [String: Any]) async throws -> String {
        guard let instanceId = args["instanceId"] as? String, !instanceId.isEmpty,
              let enabled = args["enabled"] as? Bool else {
            throw NSError(domain: "AniMCP", code: 106, userInfo: [NSLocalizedDescriptionKey: "缺少 instanceId 或 enabled 参数"])
        }
        try await mediaSourceManager.setSourceEnabled(instanceId: instanceId, enabled: enabled)
        logger.info("MCP 切换数据源状态：\(instanceId) -> \(enabled)")
        return prettyJSON(["instanceId": instanceId, "enabled": enabled])
    }

    private func toolDeleteMediaSource(_ args: [String: Any]) async throws -> String {
        guard let instanceId = args["instanceId"] as? String, !instanceId.isEmpty else {
            throw NSError(domain: "AniMCP", code: 107, userInfo: [NSLocalizedDescriptionKey: "缺少 instanceId 参数"])
        }
        try await mediaSourceManager.deleteSource(instanceId: instanceId)
        logger.info("MCP 删除数据源：\(instanceId)")
        return prettyJSON(["deleted": true, "instanceId": instanceId])
    }

    private func toolTestMediaSource(_ args: [String: Any]) async throws -> String {
        guard let keyword = (args["keyword"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !keyword.isEmpty else {
            throw NSError(domain: "AniMCP", code: 108, userInfo: [NSLocalizedDescriptionKey: "缺少 keyword 参数"])
        }
        let episodeSort = (args["episodeSort"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "1"
        let targetSourceId = (args["sourceId"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let includeBT = (args["includeBitTorrent"] as? Bool) ?? true

        let allSources = await mediaSourceManager.activeMediaSources()
        let selectedSources: [any MediaSource]
        if let targetSourceId, !targetSourceId.isEmpty {
            selectedSources = allSources.filter {
                $0.mediaSourceId == targetSourceId || $0.displayName.localizedCaseInsensitiveContains(targetSourceId)
            }
            if selectedSources.isEmpty {
                throw NSError(domain: "AniMCP", code: 109, userInfo: [NSLocalizedDescriptionKey: "未找到已启用的数据源：\(targetSourceId)"])
            }
        } else {
            selectedSources = allSources.filter { $0.kind != .localCache && (includeBT || $0.kind != .bitTorrent) }
        }

        let query = MediaFetchRequest(
            subjectId: 0,
            subjectNames: [keyword],
            episodeSort: episodeSort,
            episodeEp: episodeSort,
            episodeName: ""
        )

        struct SourceProbeReport: Sendable {
            let sourceId: String
            let displayName: String
            let kind: String
            let durationMs: Int
            let totalItems: Int
            let matchedEpisodeItems: Int
            let sampleTitles: [String]
            let error: String?
        }

        let reports: [SourceProbeReport] = await withTaskGroup(of: SourceProbeReport.self) { group in
            for src in selectedSources {
                group.addTask {
                    let started = Date()
                    do {
                        let matches = try await src.fetch(query: query)
                        let matched = matches.filter {
                            $0.media.episodeRange.matches(episodeSort: episodeSort, episodeEp: episodeSort)
                        }
                        let samples = (matched.isEmpty ? matches : matched).prefix(3).map {
                            "\($0.media.originalTitle) [\($0.media.properties.alliance)]"
                        }
                        return SourceProbeReport(
                            sourceId: src.mediaSourceId,
                            displayName: src.displayName,
                            kind: src.kind.rawValue,
                            durationMs: Int(Date().timeIntervalSince(started) * 1000),
                            totalItems: matches.count,
                            matchedEpisodeItems: matched.count,
                            sampleTitles: Array(samples),
                            error: nil
                        )
                    } catch {
                        return SourceProbeReport(
                            sourceId: src.mediaSourceId,
                            displayName: src.displayName,
                            kind: src.kind.rawValue,
                            durationMs: Int(Date().timeIntervalSince(started) * 1000),
                            totalItems: 0,
                            matchedEpisodeItems: 0,
                            sampleTitles: [],
                            error: error.localizedDescription
                        )
                    }
                }
            }
            var out: [SourceProbeReport] = []
            for await r in group { out.append(r) }
            return out.sorted { lhs, rhs in
                if lhs.matchedEpisodeItems != rhs.matchedEpisodeItems {
                    return lhs.matchedEpisodeItems > rhs.matchedEpisodeItems
                }
                if lhs.totalItems != rhs.totalItems {
                    return lhs.totalItems > rhs.totalItems
                }
                return lhs.displayName < rhs.displayName
            }
        }

        let rows: [[String: Any]] = reports.map { r in
            var row: [String: Any] = [
                "sourceId": r.sourceId,
                "displayName": r.displayName,
                "kind": r.kind,
                "durationMs": r.durationMs,
                "totalItems": r.totalItems,
                "matchedEpisodeItems": r.matchedEpisodeItems,
                "samples": r.sampleTitles,
            ]
            if let err = r.error { row["error"] = err }
            return row
        }

        return prettyJSON([
            "keyword": keyword,
            "episodeSort": episodeSort,
            "testedSources": reports.count,
            "sourcesWithEpisodeMatch": reports.filter { $0.matchedEpisodeItems > 0 }.count,
            "sourcesWithAnyItems": reports.filter { $0.totalItems > 0 }.count,
            "results": rows,
        ])
    }

    func diagnosticFilteringMode() async -> HlsAdFilteringMode {
        await MainActor.run { settingsState.snapshot.videoScaffold.hlsAdFilteringMode }
    }

    private func toolGetPlaybackSettings() async throws -> String {
        let snap = await MainActor.run { settingsState.snapshot.videoScaffold }
        return prettyJSON([
            "autoSwitchMediaOnPlayerError": snap.autoSwitchMediaOnPlayerError,
            "appBuild": Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "",
            "preferAVPlayer": snap.preferAVPlayer,
            "lockManualSourceSelection": snap.lockManualSourceSelection,
            "captchaTimeoutSeconds": snap.captchaTimeoutSeconds,
            "hlsAdFilteringMode": snap.hlsAdFilteringMode.rawValue,
            "autoPlayNext": snap.autoPlayNext,
            "hideSelectorOnSelect": snap.hideSelectorOnSelect,
        ])
    }

    private func toolUpdatePlaybackSettings(_ args: [String: Any]) async throws -> String {
        let autoSwitch = args["autoSwitchMediaOnPlayerError"] as? Bool
        let lockManual = args["lockManualSourceSelection"] as? Bool
        let captchaTimeout = args["captchaTimeoutSeconds"] as? Int
        let autoPlayNext = args["autoPlayNext"] as? Bool
        let hideSelector = args["hideSelectorOnSelect"] as? Bool
        let hlsModeRaw = (args["hlsAdFilteringMode"] as? String)?.uppercased()
        let hlsMode = hlsModeRaw.flatMap(HlsAdFilteringMode.init(rawValue:))

        await settingsState.update { snap in
            if let autoSwitch { snap.videoScaffold.autoSwitchMediaOnPlayerError = autoSwitch }
            if let lockManual { snap.videoScaffold.lockManualSourceSelection = lockManual }
            if let captchaTimeout {
                snap.videoScaffold.captchaTimeoutSeconds = max(30, min(captchaTimeout, 600))
            }
            if let autoPlayNext { snap.videoScaffold.autoPlayNext = autoPlayNext }
            if let hideSelector { snap.videoScaffold.hideSelectorOnSelect = hideSelector }
            if let hlsMode { snap.videoScaffold.hlsAdFilteringMode = hlsMode }
        }
        logger.info("MCP 更新播放设置完成")
        return try await toolGetPlaybackSettings()
    }

    // MARK: - Log Inspection & Analysis Tools

    private func toolGetLogStatus() async throws -> String {
        let level = await logWriter.currentMinimumLevel()
        let files = await logWriter.listLogFiles()
        let fm = FileManager.default
        let fileInfos: [[String: Any]] = files.map { url in
            let attrs = try? fm.attributesOfItem(atPath: url.path)
            let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
            return [
                "fileName": url.lastPathComponent,
                "sizeBytes": size,
            ]
        }
        return prettyJSON([
            "logLevel": level.label,
            "availableLevels": AniLogLevel.allCases.map(\.label),
            "fileCount": fileInfos.count,
            "files": fileInfos,
        ])
    }

    private func toolSetLogLevel(_ args: [String: Any]) async throws -> String {
        guard let raw = (args["level"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() else {
            throw NSError(domain: "AniMCP", code: 110, userInfo: [NSLocalizedDescriptionKey: "缺少 level 参数 (OFF/ERROR/WARN/INFO/DEBUG)"])
        }
        let target: AniLogLevel
        switch raw {
        case "OFF": target = .off
        case "ERROR": target = .error
        case "WARN", "WARNING": target = .warning
        case "INFO": target = .info
        case "DEBUG": target = .debug
        default:
            throw NSError(domain: "AniMCP", code: 111, userInfo: [NSLocalizedDescriptionKey: "无效日志等级：\(raw)，可选值：OFF / ERROR / WARN / INFO / DEBUG"])
        }

        await logWriter.setMinimumLevel(target)
        await settingsState.update { $0.logLevel = target }
        if target != .off {
            await logWriter.append(level: target, category: "MCP", message: "日志等级已由 MCP 调整为 \(target.label)")
        }
        return prettyJSON(["logLevel": target.label, "updated": true])
    }

    private func toolReadLogs(_ args: [String: Any]) async throws -> String {
        let fileName = (args["fileName"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let minLevelFilter = (args["minLevel"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let categoryFilter = (args["category"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let keywordFilter = (args["keyword"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let tailLines = max(1, min((args["tailLines"] as? Int) ?? 200, 1500))

        let lines = await collectLogLines(fileName: fileName)
        let filtered = lines.filter { line in
            if let minLevelFilter, !minLevelFilter.isEmpty {
                let parsed = parseLogLine(line)
                guard let parsedLevel = parsed?.level, levelMatchesMinimum(parsedLevel, minLevel: minLevelFilter) else {
                    return false
                }
            }
            if let categoryFilter, !categoryFilter.isEmpty {
                if !line.localizedCaseInsensitiveContains("[\(categoryFilter)]") { return false }
            }
            if let keywordFilter, !keywordFilter.isEmpty {
                if !line.localizedCaseInsensitiveContains(keywordFilter) { return false }
            }
            return true
        }

        let sliced = Array(filtered.suffix(tailLines))
        let currentLevel = await logWriter.currentMinimumLevel()
        return prettyJSON([
            "currentLogLevel": currentLevel.label,
            "totalMatchedLines": filtered.count,
            "returnedLines": sliced.count,
            "lines": sliced,
        ])
    }

    private func toolAnalyzeLogs(_ args: [String: Any]) async throws -> String {
        let fileName = (args["fileName"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let lines = await collectLogLines(fileName: fileName)
        let currentLevel = await logWriter.currentMinimumLevel()

        var countsByLevel: [String: Int] = ["ERROR": 0, "WARN": 0, "INFO": 0, "DEBUG": 0]
        var countsByCategory: [String: Int] = [:]
        var patternCounts: [String: Int] = [:]
        var patternSamples: [String: String] = [:]
        var httpStatusCounts: [String: Int] = [:]
        var recentErrors: [String] = []
        var captchaEvents = 0
        var playbackFailures = 0

        let httpRegex = try? NSRegularExpression(pattern: #"HTTP\s+(\d{3})"#, options: .caseInsensitive)

        for line in lines {
            guard let parsed = parseLogLine(line) else { continue }
            countsByLevel[parsed.level, default: 0] += 1
            countsByCategory[parsed.category, default: 0] += 1

            if let httpRegex {
                let range = NSRange(parsed.message.startIndex..<parsed.message.endIndex, in: parsed.message)
                for match in httpRegex.matches(in: parsed.message, range: range) {
                    if let r = Range(match.range(at: 1), in: parsed.message) {
                        httpStatusCounts[String(parsed.message[r]), default: 0] += 1
                    }
                }
            }

            if parsed.message.localizedCaseInsensitiveContains("captcha") || parsed.message.contains("验证") {
                captchaEvents += 1
            }
            if parsed.category.caseInsensitiveCompare("Playback") == .orderedSame
                && (parsed.level == "ERROR" || parsed.level == "WARN") {
                playbackFailures += 1
            }

            if parsed.level == "ERROR" || parsed.level == "WARN" {
                recentErrors.append(line)
                let signature = normalizeErrorSignature(category: parsed.category, message: parsed.message)
                patternCounts[signature, default: 0] += 1
                if patternSamples[signature] == nil {
                    patternSamples[signature] = line
                }
            }
        }

        let topPatterns: [[String: Any]] = patternCounts
            .sorted { $0.value > $1.value }
            .prefix(15)
            .map { key, count in
                [
                    "pattern": key,
                    "count": count,
                    "sample": patternSamples[key] ?? "",
                ]
            }

        var recommendations: [String] = []
        if currentLevel == .off && lines.isEmpty {
            recommendations.append("当前日志等级为 OFF 且尚无日志文件；请先调用 set_log_level 设置为 INFO 或 DEBUG 后复现问题。")
        }
        if captchaEvents > 0 {
            recommendations.append("检测到 \(captchaEvents) 次验证码/人机验证记录，建议检查受影响的数据源或触发网页验证。")
        }
        if playbackFailures > 0 {
            recommendations.append("检测到 \(playbackFailures) 次播放或视频流解析异常，建议结合 test_media_source 逐源实测定位失效规则。")
        }
        if let c400 = httpStatusCounts["400"], c400 > 0 {
            recommendations.append("检测到 \(c400) 次 HTTP 400 请求错误，请检查接口参数或请求头。")
        }
        if let c403 = httpStatusCounts["403"], c403 > 0 {
            recommendations.append("检测到 \(c403) 次 HTTP 403 拒绝访问，可能需要补充 Referer、User-Agent 或 Cookie。")
        }

        return prettyJSON([
            "currentLogLevel": currentLevel.label,
            "totalLinesAnalyzed": lines.count,
            "countsByLevel": countsByLevel,
            "countsByCategory": countsByCategory,
            "httpStatusCounts": httpStatusCounts,
            "captchaEventCount": captchaEvents,
            "playbackFailureCount": playbackFailures,
            "topErrorPatterns": topPatterns,
            "recentErrorsAndWarnings": Array(recentErrors.suffix(30)),
            "recommendations": recommendations,
        ])
    }

    private func collectLogLines(fileName: String?) async -> [String] {
        let files = await logWriter.listLogFiles()
        let selectedFiles: [URL]
        if let fileName, !fileName.isEmpty {
            selectedFiles = files.filter { $0.lastPathComponent == fileName }
        } else {
            selectedFiles = Array(files.reversed())
        }
        var lines: [String] = []
        for url in selectedFiles {
            if let content = try? await logWriter.readLog(at: url) {
                let fileLines = content
                    .components(separatedBy: .newlines)
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
                lines.append(contentsOf: fileLines)
            }
        }
        return lines
    }

    private struct ParsedLogEntry {
        let timestamp: String
        let level: String
        let category: String
        let message: String
    }

    private func parseLogLine(_ line: String) -> ParsedLogEntry? {
        // Format: [2026-12-27T02:00:00Z] [ERROR] [Playback] message...
        guard line.hasPrefix("[") else { return nil }
        var remaining = line[...]
        var brackets: [String] = []
        for _ in 0..<3 {
            guard remaining.hasPrefix("["),
                  let closeIdx = remaining.firstIndex(of: "]") else {
                return nil
            }
            let content = String(remaining[remaining.index(after: remaining.startIndex)..<closeIdx])
            brackets.append(content)
            remaining = remaining[remaining.index(after: closeIdx)...].drop(while: { $0 == " " })
        }
        return ParsedLogEntry(
            timestamp: brackets[0],
            level: brackets[1].uppercased(),
            category: brackets[2],
            message: String(remaining)
        )
    }

    private func levelMatchesMinimum(_ level: String, minLevel: String) -> Bool {
        let rank: [String: Int] = ["ERROR": 1, "WARN": 2, "WARNING": 2, "INFO": 3, "DEBUG": 4]
        let l = rank[level] ?? 99
        let m = rank[minLevel] ?? 4
        return l <= m
    }

    private func normalizeErrorSignature(category: String, message: String) -> String {
        var normalized = message
        if let urlRegex = try? NSRegularExpression(pattern: #"https?://[^\s\])"']+"#) {
            let range = NSRange(normalized.startIndex..<normalized.endIndex, in: normalized)
            normalized = urlRegex.stringByReplacingMatches(in: normalized, range: range, withTemplate: "<URL>")
        }
        if let numRegex = try? NSRegularExpression(pattern: #"\b\d{4,}\b"#) {
            let range = NSRange(normalized.startIndex..<normalized.endIndex, in: normalized)
            normalized = numRegex.stringByReplacingMatches(in: normalized, range: range, withTemplate: "<NUM>")
        }
        return "[\(category)] \(String(normalized.prefix(120)))"
    }

    private func parseStringDict(_ raw: Any?) -> [String: String] {
        guard let dict = raw as? [String: Any] else { return [:] }
        var out: [String: String] = [:]
        for (k, v) in dict {
            if let s = v as? String {
                out[k] = s
            }
        }
        return out
    }

    // MARK: - MCP Tool Schema Definitions

    private static func toolDefinitions() -> [[String: Any]] {
        [
            [
                "name": "list_media_sources",
                "description": "列出 Animeko 当前已配置的全部远程订阅与数据源实例（含启用状态、类型、搜索模板及同步报错）。",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "includeDisabled": ["type": "boolean", "description": "是否包含已禁用的数据源，默认 true"],
                    ],
                ],
            ],
            [
                "name": "add_subscription",
                "description": "添加一个远程 Animeko 数据源订阅 URL 并立即同步解析。",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "url": ["type": "string", "description": "订阅 JSON 的 HTTPS URL"],
                        "name": ["type": "string", "description": "可选显示名称"],
                    ],
                    "required": ["url"],
                ],
            ],
            [
                "name": "remove_subscription",
                "description": "删除指定 subscriptionId 的远程订阅及其关联的数据源实例。",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "subscriptionId": ["type": "string", "description": "订阅 ID"],
                    ],
                    "required": ["subscriptionId"],
                ],
            ],
            [
                "name": "sync_subscriptions",
                "description": "强制重新拉取并解析全部或指定的远程数据源订阅。",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "subscriptionId": ["type": "string", "description": "可选，指定单个订阅 ID；省略则同步全部启用订阅"],
                    ],
                ],
            ],
            [
                "name": "import_subscription_json",
                "description": "直接传入 Animeko 订阅 JSON 文本（含 mediaSources 数组），解析并批量导入数据源到 App。",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "json": ["type": "string", "description": "完整的 Animeko 订阅 JSON 字符串"],
                        "groupId": ["type": "string", "description": "可选分组前缀，默认 mcp-import"],
                    ],
                    "required": ["json"],
                ],
            ],
            [
                "name": "add_selector_source",
                "description": "添加或更新一个基于 CSS 选择器的在线番剧网页源（web-selector）。",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "instanceId": ["type": "string", "description": "可选实例 ID，传入已存在 ID 将覆盖更新"],
                        "name": ["type": "string", "description": "数据源名称"],
                        "searchUrl": ["type": "string", "description": "搜索 URL 模板，含 {keyword}"],
                        "baseUrl": ["type": "string", "description": "可选站点根地址"],
                        "subjectFormat": ["type": "string", "enum": ["a", "indexed", "json-path-indexed"], "description": "搜索结果解析模式"],
                        "subjectItemSelector": ["type": "string", "description": "subjectFormat=a 时的条目选择器"],
                        "subjectNameSelector": ["type": "string", "description": "番剧名称选择器或 JSONPath"],
                        "subjectLinksSelector": ["type": "string", "description": "番剧链接选择器或 JSONPath"],
                        "subjectLinkTemplate": ["type": "string", "description": "可选详情页链接模板，含 {value}"],
                        "channelFormat": ["type": "string", "enum": ["index-grouped", "flattened", "no-channel"], "description": "线路与选集结构"],
                        "channelNameSelector": ["type": "string", "description": "线路名选择器"],
                        "matchChannelNameRegex": ["type": "string", "description": "可选线路名清洗正则，支持 (?<ch>...)"],
                        "episodeListSelector": ["type": "string", "description": "剧集列表容器选择器"],
                        "episodeItemSelector": ["type": "string", "description": "单集链接选择器，默认 a"],
                        "matchEpisodeSortRegex": ["type": "string", "description": "可选集数提取正则，支持 (?<ep>...)"],
                        "matchVideoRegex": ["type": "string", "description": "视频直链嗅探正则，支持 (?<v>...)"],
                        "userAgent": ["type": "string", "description": "可选自定义 User-Agent"],
                        "customHeaders": ["type": "object", "description": "请求网页时附加的 HTTP 头"],
                        "videoHeaders": ["type": "object", "description": "播放视频流时附加的 HTTP 头（如 Referer/Cookie）"],
                        "searchUseOnlyFirstWord": ["type": "boolean"],
                        "searchRemoveSpecial": ["type": "boolean"],
                        "tier": ["type": "integer", "description": "优先级（0 最高，默认 1）"],
                        "tags": ["type": "array", "items": ["type": "string"]],
                    ],
                    "required": ["name", "searchUrl"],
                ],
            ],
            [
                "name": "add_json_api_source",
                "description": "添加或更新一个三段式 JSON API 在线番剧源（json-api）。",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "instanceId": ["type": "string"],
                        "name": ["type": "string"],
                        "searchUrl": ["type": "string", "description": "搜索接口 URL 模板"],
                        "searchMethod": ["type": "string", "enum": ["GET", "POST"]],
                        "searchBodyTemplate": ["type": "string"],
                        "searchItemsPath": ["type": "string", "description": "搜索列表 JSONPath，如 $.data[*]"],
                        "subjectIDPath": ["type": "string"],
                        "subjectNamePath": ["type": "string"],
                        "subjectUrl": ["type": "string", "description": "详情接口 URL 模板，含 {id}"],
                        "subjectMethod": ["type": "string", "enum": ["GET", "POST"]],
                        "subjectBodyTemplate": ["type": "string"],
                        "channelFormat": ["type": "string", "enum": ["flat", "grouped"]],
                        "channelsPath": ["type": "string"],
                        "channelNamePath": ["type": "string"],
                        "episodeItemsPath": ["type": "string"],
                        "episodeNamePath": ["type": "string"],
                        "episodeSortPath": ["type": "string"],
                        "episodePlayURLPath": ["type": "string"],
                        "playResolveURLTemplate": ["type": "string"],
                        "playMethod": ["type": "string", "enum": ["GET", "POST"]],
                        "playBodyTemplate": ["type": "string"],
                        "playResolvedStreamPath": ["type": "string"],
                        "playCandidatesPath": ["type": "string"],
                        "playCandidateChannelPath": ["type": "string"],
                        "playReferer": ["type": "string"],
                        "searchPageSize": ["type": "integer"],
                        "userAgent": ["type": "string"],
                        "headers": ["type": "object"],
                        "tier": ["type": "integer"],
                        "tags": ["type": "array", "items": ["type": "string"]],
                    ],
                    "required": ["name", "searchUrl", "subjectUrl"],
                ],
            ],
            [
                "name": "add_rss_source",
                "description": "添加或更新一个 RSS / BT 磁力番剧数据源（rss）。",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "instanceId": ["type": "string"],
                        "name": ["type": "string"],
                        "searchUrl": ["type": "string", "description": "RSS 搜索 URL 模板，含 {keyword}"],
                        "tier": ["type": "integer"],
                        "tags": ["type": "array", "items": ["type": "string"]],
                    ],
                    "required": ["name", "searchUrl"],
                ],
            ],
            [
                "name": "set_media_source_enabled",
                "description": "启用或禁用指定 instanceId 的数据源。",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "instanceId": ["type": "string"],
                        "enabled": ["type": "boolean"],
                    ],
                    "required": ["instanceId", "enabled"],
                ],
            ],
            [
                "name": "delete_media_source",
                "description": "删除指定 instanceId 的数据源实例。",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "instanceId": ["type": "string"],
                    ],
                    "required": ["instanceId"],
                ],
            ],
            [
                "name": "test_media_source",
                "description": "在真机网络环境下实测单个或全部已启用数据源对指定番剧与集数的检索解析结果，便于排查 0 条结果或验证新源。",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "keyword": ["type": "string", "description": "番剧名称关键词"],
                        "episodeSort": ["type": "string", "description": "目标集数，默认 1"],
                        "sourceId": ["type": "string", "description": "可选，指定单个数据源 ID 或名称关键词；省略则并发测试所有已启用源"],
                        "includeBitTorrent": ["type": "boolean", "description": "是否包含 BT 源，默认 true"],
                    ],
                    "required": ["keyword"],
                ],
            ],
            [
                "name": "get_log_status",
                "description": "查看当前 App 的日志记录等级（OFF/ERROR/WARN/INFO/DEBUG）和留存日志文件清单。",
                "inputSchema": [
                    "type": "object",
                    "properties": [:],
                ],
            ],
            [
                "name": "set_log_level",
                "description": "远程设置 App 日志记录等级（OFF / ERROR / WARN / INFO / DEBUG）并持久化。",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "level": ["type": "string", "enum": ["OFF", "ERROR", "WARN", "INFO", "DEBUG"]],
                    ],
                    "required": ["level"],
                ],
            ],
            [
                "name": "read_logs",
                "description": "按文件、最低等级、分类或关键词读取真机留存日志。",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "fileName": ["type": "string", "description": "可选具体日志文件名，省略则合并全部留存日志"],
                        "minLevel": ["type": "string", "enum": ["ERROR", "WARN", "INFO", "DEBUG"]],
                        "category": ["type": "string", "description": "可选日志分类，如 Playback / MCP / App / Settings"],
                        "keyword": ["type": "string", "description": "可选过滤关键词"],
                        "tailLines": ["type": "integer", "description": "返回最后 N 行，默认 200，最大 1500"],
                    ],
                ],
            ],
            [
                "name": "analyze_logs",
                "description": "对真机日志进行自动聚类与诊断分析：统计各等级和分类分布、HTTP 异常码、验证码事件、播放错误与 Top 报错模式，并给出排查建议。",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "fileName": ["type": "string", "description": "可选指定单个日志文件名，省略则分析全部留存日志"],
                    ],
                ],
            ],
            [
                "name": "get_playback_settings",
                "description": "读取当前播放与换源策略设置（失败自动换源、手动选源锁定、验证等待超时、HLS 广告过滤等）。",
                "inputSchema": [
                    "type": "object",
                    "properties": [:],
                ],
            ],
            [
                "name": "update_playback_settings",
                "description": "更新播放与换源策略设置并持久化（例如开关失败自动换源、手动选源锁定、调整验证等待超时秒数）。",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "autoSwitchMediaOnPlayerError": ["type": "boolean", "description": "播放或解析失败时是否自动切换片源"],
                        "lockManualSourceSelection": ["type": "boolean", "description": "用户手动选源后是否锁定不自动换源"],
                        "captchaTimeoutSeconds": ["type": "integer", "description": "人机验证等待超时秒数（30-600）"],
                        "hlsAdFilteringMode": ["type": "string", "enum": ["SMART", "ALL", "OFF"]],
                        "autoPlayNext": ["type": "boolean"],
                        "hideSelectorOnSelect": ["type": "boolean"],
                    ],
                ],
            ],
        ] + diagnosticToolDefinitions()
    }
}
