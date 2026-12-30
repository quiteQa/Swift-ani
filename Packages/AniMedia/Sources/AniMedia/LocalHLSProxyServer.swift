import Foundation
import Network

/// Parsed HLS media segment entry.
public struct HLSSegment: Equatable, Sendable {
    public let durationSeconds: Double
    public let url: URL
    public let discontinuityGroup: Int
    public let rawInfLine: String

    public init(durationSeconds: Double, url: URL, discontinuityGroup: Int, rawInfLine: String) {
        self.durationSeconds = durationSeconds
        self.url = url
        self.discontinuityGroup = discontinuityGroup
        self.rawInfLine = rawInfLine
    }
}

/// HLS playlist parser & discontinuity-based ad-segment filter matching `HlsManifestFilter`.
public enum HLSManifestFilter {
    public struct AdGroup: Equatable, Sendable {
        public let startSeconds: Double
        public let durationSeconds: Double
        public let segmentCount: Int
    }

    public struct Analysis: Equatable, Sendable {
        public let rewrittenManifest: String
        public let removedSegments: Int
        public let suspectedAdGroups: [AdGroup]
    }

    /// Parses a media playlist and optionally filters short discontinuity-delimited groups.
    public static func filterPlaylist(
        manifest: String,
        baseURL: URL,
        filterAds: Bool
    ) -> (rewrittenManifest: String, removedSegments: Int) {
        let analysis = analyzePlaylist(manifest: manifest, baseURL: baseURL, filterAds: filterAds)
        return (analysis.rewrittenManifest, analysis.removedSegments)
    }

    /// Reports the groups the playback filter would remove and their original time offsets.
    public static func analyzePlaylist(manifest: String, baseURL: URL, filterAds: Bool) -> Analysis {
        let lines = manifest
            .replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: "\n")

        // Master playlist: absolutize variant URIs and return directly.
        if lines.contains(where: { $0.hasPrefix("#EXT-X-STREAM-INF") }) {
            let rewritten = lines.map { line -> String in
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                guard !trimmed.isEmpty, !trimmed.hasPrefix("#") else { return line }
                return URL(string: trimmed, relativeTo: baseURL)?.absoluteString ?? line
            }.joined(separator: "\n")
            return Analysis(rewrittenManifest: rewritten, removedSegments: 0, suspectedAdGroups: [])
        }

        let tags = lines.map { $0.trimmingCharacters(in: .whitespaces) }.filter { $0.hasPrefix("#EXT") }
        let supportedTags: Set<String> = [
            "#EXTM3U", "#EXTINF", "#EXT-X-VERSION", "#EXT-X-TARGETDURATION",
            "#EXT-X-MEDIA-SEQUENCE", "#EXT-X-DISCONTINUITY-SEQUENCE",
            "#EXT-X-INDEPENDENT-SEGMENTS", "#EXT-X-PLAYLIST-TYPE",
            "#EXT-X-DISCONTINUITY", "#EXT-X-ENDLIST",
        ]
        // A local playlist is a static snapshot. Keep live and segment-stateful playlists at their origin.
        let original = Analysis(rewrittenManifest: manifest, removedSegments: 0, suspectedAdGroups: [])
        guard tags.first == "#EXTM3U", tags.last == "#EXT-X-ENDLIST", tags.allSatisfy({ tag in
            let name = String(tag.split(separator: ":", maxSplits: 1).first ?? "")
            return supportedTags.contains(name)
        }) else {
            return original
        }

        var headerLines: [String] = []
        var segments: [HLSSegment] = []
        var group = 0
        var pendingInf: (duration: Double, line: String)?
        var hasEndList = false

        for rawLine in lines {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            if hasEndList { return original }
            if line == "#EXT-X-ENDLIST" {
                guard pendingInf == nil else { return original }
                hasEndList = true
                continue
            }
            if line == "#EXT-X-DISCONTINUITY" {
                guard pendingInf == nil else { return original }
                group += 1
                continue
            }
            if line.hasPrefix("#EXTINF:") {
                let durPart = line.dropFirst("#EXTINF:".count).split(separator: ",").first ?? "0"
                guard pendingInf == nil, let duration = Double(durPart), duration.isFinite, duration > 0 else {
                    return original
                }
                pendingInf = (duration, line)
                continue
            }
            if line.hasPrefix("#") {
                if segments.isEmpty {
                    headerLines.append(line)
                }
                continue
            }

            guard let inf = pendingInf, let resolved = URL(string: line, relativeTo: baseURL)?.absoluteURL,
                  let scheme = resolved.scheme?.lowercased(), ["https", "http"].contains(scheme),
                  resolved.host != nil, resolved.user == nil, resolved.password == nil else { return original }
            segments.append(HLSSegment(
                durationSeconds: inf.duration,
                url: resolved,
                discontinuityGroup: group,
                rawInfLine: inf.line
            ))
            pendingInf = nil
        }

        guard let first = segments.first, let last = segments.last else { return original }

        var suspectedAdGroups: [AdGroup] = []
        var groupIDsToRemove = Set<Int>()
        if filterAds && group > 0 {
            let grouped = Dictionary(grouping: segments, by: \.discontinuityGroup)
            let totalDuration = segments.reduce(0.0) { $0 + $1.durationSeconds }
            var offset = 0.0
            for groupID in grouped.keys.sorted() {
                guard let members = grouped[groupID] else { continue }
                let duration = members.reduce(0.0) { $0 + $1.durationSeconds }
                let isShort = duration > 0 && duration <= 90.0 && duration < totalDuration * 0.15
                if isShort && groupID > first.discontinuityGroup && groupID < last.discontinuityGroup {
                    groupIDsToRemove.insert(groupID)
                    suspectedAdGroups.append(AdGroup(
                        startSeconds: offset, durationSeconds: duration, segmentCount: members.count
                    ))
                }
                offset += duration
            }
        }
        let keptSegments = segments.filter { !groupIDsToRemove.contains($0.discontinuityGroup) }

        var output = headerLines
        var lastGroup: Int?
        for seg in keptSegments {
            if let last = lastGroup, last != seg.discontinuityGroup {
                output.append("#EXT-X-DISCONTINUITY")
            }
            lastGroup = seg.discontinuityGroup
            output.append(seg.rawInfLine)
            output.append(seg.url.absoluteString)
        }
        if hasEndList {
            output.append("#EXT-X-ENDLIST")
        }

        return Analysis(
            rewrittenManifest: output.joined(separator: "\n") + "\n",
            removedSegments: segments.count - keptSegments.count,
            suspectedAdGroups: suspectedAdGroups
        )
    }
}

/// Local `127.0.0.1` loopback HTTP proxy powered by `Network.framework` (`NWListener`)
/// serving filtered HLS playlists and prefetched segments to `AVPlayer`.
public actor LocalHLSProxyServer {
    private var listener: NWListener?
    private var port: UInt16?
    private var playlists: [String: Data] = [:]
    private var playlistOrder: [String] = []
    private var segmentCache: [String: Data] = [:]
    private var cacheOrder: [String] = []
    private var cachedBytes: Int = 0
    private let maxCacheBytes: Int

    public init(maxCacheBytes: Int = 64 * 1024 * 1024) {
        self.maxCacheBytes = maxCacheBytes
    }

    public func start() async throws -> UInt16 {
        if let port { return port }
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: .any)
        let listener = try NWListener(using: params)
        self.listener = listener

        let boundPort: UInt16 = try await withCheckedThrowingContinuation { continuation in
            final class ResumeGuard: @unchecked Sendable {
                private let lock = NSLock()
                private var resumed = false
                func claim() -> Bool {
                    lock.lock()
                    defer { lock.unlock() }
                    if resumed { return false }
                    resumed = true
                    return true
                }
            }
            let guardBox = ResumeGuard()
            listener.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    guard guardBox.claim() else { return }
                    if let rawPort = listener.port?.rawValue { continuation.resume(returning: rawPort) }
                    else { continuation.resume(throwing: URLError(.cannotConnectToHost)) }
                case .cancelled:
                    if guardBox.claim() { continuation.resume(throwing: CancellationError()) }
                case .failed(let error):
                    if guardBox.claim() {
                        continuation.resume(throwing: error)
                    }
                default:
                    break
                }
            }
            listener.newConnectionHandler = { [weak self] connection in
                Task { await self?.handleConnection(connection) }
            }
            listener.start(queue: DispatchQueue(label: "org.animeko.hls-proxy"))
        }

        self.port = boundPort
        return boundPort
    }

    public func stop() {
        listener?.cancel()
        listener = nil
        port = nil
        playlists.removeAll()
        playlistOrder.removeAll()
        segmentCache.removeAll()
        cacheOrder.removeAll()
        cachedBytes = 0
    }

    /// Registers a filtered M3U8 playlist and returns its local `http://127.0.0.1:<port>/...` URL.
    public func registerPlaylist(id: String = UUID().uuidString, content: String) async throws -> URL {
        let port = try await start()
        try Task.checkCancellation()
        playlistOrder.removeAll { $0 == id }
        playlistOrder.append(id)
        while playlistOrder.count > 8 { playlists[playlistOrder.removeFirst()] = nil }
        playlists[id] = Data(content.utf8)
        return URL(string: "http://127.0.0.1:\(port)/playlist/\(id).m3u8")!
    }

    /// Stores a prefetched TS segment in the bounded 64 MiB LRU cache.
    public func cacheSegment(key: String, data: Data) {
        if let existing = segmentCache[key] {
            cachedBytes -= existing.count
            cacheOrder.removeAll { $0 == key }
        }
        segmentCache[key] = data
        cacheOrder.append(key)
        cachedBytes += data.count

        while cachedBytes > maxCacheBytes, let oldest = cacheOrder.first {
            cacheOrder.removeFirst()
            if let removed = segmentCache.removeValue(forKey: oldest) {
                cachedBytes -= removed.count
            }
        }
    }

    private func handleConnection(_ connection: NWConnection) {
        connection.start(queue: DispatchQueue(label: "org.animeko.hls-proxy.conn"))
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [weak self] data, _, _, _ in
            guard let self, let data, let requestText = String(data: data, encoding: .utf8) else {
                connection.cancel()
                return
            }
            let firstLine = requestText.components(separatedBy: "\r\n").first ?? ""
            let path = firstLine.split(separator: " ").dropFirst().first.map(String.init) ?? "/"

            Task {
                let response = await self.buildHTTPResponse(forPath: path)
                connection.send(content: response, completion: .contentProcessed { _ in
                    connection.cancel()
                })
            }
        }
    }

    private func buildHTTPResponse(forPath path: String) -> Data {
        if path.hasPrefix("/playlist/"), path.hasSuffix(".m3u8") {
            let id = String(path.dropFirst("/playlist/".count).dropLast(".m3u8".count))
            if let body = playlists[id] {
                let header = "HTTP/1.1 200 OK\r\nContent-Type: application/vnd.apple.mpegurl\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
                return Data(header.utf8) + body
            }
        } else if path.hasPrefix("/segment/") {
            let key = String(path.dropFirst("/segment/".count))
            if let body = segmentCache[key] {
                let header = "HTTP/1.1 200 OK\r\nContent-Type: video/mp2t\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
                return Data(header.utf8) + body
            }
        }
        return Data("HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".utf8)
    }
}
