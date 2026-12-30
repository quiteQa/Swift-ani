import Foundation

/// Only allowlisted classifications cross the boundary from FFmpeg into diagnostics.
public enum PlaybackIssue: Equatable, Sendable {
    case unknown, trustStore, certificate, tls, dns, connection, timeout, format, http(Int)

    public var code: String {
        switch self {
        case .unknown: "unknown"
        case .trustStore: "tls_ca_file"
        case .certificate: "tls_certificate"
        case .tls: "tls_handshake"
        case .dns: "dns"
        case .connection: "connection"
        case .timeout: "timeout"
        case .format: "format"
        case .http(let status): "http_\(status)"
        }
    }

    static func classify(_ line: String) -> Self {
        let message = line.prefix(2048).lowercased()
        for prefix in ["http error ", "http status ", "server returned ", "http/1.1 ", "http/2 "] {
            if let match = message.range(of: prefix),
               let status = Int(message[match.upperBound...].prefix(3)), (400...599).contains(status) {
                return .http(status)
            }
        }
        if message.contains("certificate") && (message.contains("verif") || message.contains("trust") ||
            message.contains("expired") || message.contains("mismatch")) { return .certificate }
        if message.contains("failed to resolve") || message.contains("getaddrinfo") { return .dns }
        if message.contains("timed out") || message.contains("timeout expired") { return .timeout }
        if message.contains("handshake failed") || message.contains("tls error") { return .tls }
        if message.contains("connection refused") || message.contains("connection reset") ||
            message.contains("network is unreachable") { return .connection }
        if message.contains("invalid data found") || message.contains("moov atom not found") ||
            message.contains("failed to recognize file format") { return .format }
        return .unknown
    }

    public init(error: NSError?, logDomain: String? = nil, logStatus: Int? = nil) {
        if let status = logStatus, (400...599).contains(status), logDomain?.lowercased().contains("http") == true {
            self = .http(status)
            return
        }
        var current = error
        self = .unknown
        for _ in 0..<6 {
            guard let cause = current else { break }
            current = cause.userInfo[NSUnderlyingErrorKey] as? NSError
            guard cause.domain == NSURLErrorDomain else { continue }
            switch URLError.Code(rawValue: cause.code) {
            case .timedOut: self = .timeout
            case .dnsLookupFailed, .cannotFindHost: self = .dns
            case .cannotConnectToHost, .networkConnectionLost, .notConnectedToInternet: self = .connection
            case .serverCertificateUntrusted, .serverCertificateHasBadDate, .serverCertificateHasUnknownRoot,
                 .serverCertificateNotYetValid: self = .certificate
            case .secureConnectionFailed: self = .tls
            default: continue
            }
            break
        }
    }
}

/// A single AVPlayer attempt may reuse the exact selected stream, without re-running a web search.
public struct PlaybackRecovery: Sendable, Equatable {
    public let url: URL
    public let headers: [String: String]
    public let resumeAt: Double?

    public init?(url: URL, headers: [String: String], resumeAt: Double?) {
        guard let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
              url.host != nil, url.user == nil, url.password == nil,
              ["", "mp4", "m4v", "mov", "m3u8"].contains(url.pathExtension.lowercased()) else { return nil }
        self.url = url
        self.headers = headers
        self.resumeAt = resumeAt
    }

    public func canRetry(_ issue: PlaybackIssue) -> Bool {
        if case .http = issue { return false }
        return true
    }
}
