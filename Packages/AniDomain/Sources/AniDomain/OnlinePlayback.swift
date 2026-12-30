import AniData
import AniMedia
import Foundation

final class PlaybackRedirectPolicy: NSObject, URLSessionTaskDelegate {
    static func sameOrigin(_ lhs: URL, _ rhs: URL) -> Bool {
        let scheme = lhs.scheme?.lowercased()
        let defaultPort = scheme == "https" ? 443 : 80
        return scheme == rhs.scheme?.lowercased() && lhs.host?.lowercased() == rhs.host?.lowercased()
            && (lhs.port ?? defaultPort) == (rhs.port ?? defaultPort)
    }

    static func isCredentialHeader(_ name: String) -> Bool {
        ["authorization", "proxy-authorization", "cookie"].contains(name.lowercased())
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        guard let destination = request.url, let origin = response.url,
              let scheme = destination.scheme?.lowercased(), ["https", "http"].contains(scheme),
              destination.user == nil, destination.password == nil else {
            completionHandler(nil)
            return
        }
        var safeRequest = request
        if !Self.sameOrigin(origin, destination) {
            for name in (request.allHTTPHeaderFields ?? [:]).keys where Self.isCredentialHeader(name) {
                safeRequest.setValue(nil, forHTTPHeaderField: name)
            }
        }
        completionHandler(safeRequest)
    }
}

/// Resolves playable addresses and provides an independent HTTP probe for diagnostics.
public enum OnlinePlayback {
    @MainActor
    static func extract(_ page: URL, config: SelectorMediaSourceConfig?, headers: [String: String] = [:],
                        timeout: Duration = .seconds(20), timings: StreamTimings = StreamTimings()) async throws
        -> ExtractedWebVideo
    {
        #if canImport(WebKit) && canImport(UIKit)
        var requestHeaders = config?.customHeaders ?? [:]
        if let userAgent = config?.userAgent { requestHeaders["User-Agent"] = userAgent }
        requestHeaders.merge(config?.videoHeaders ?? [:]) { _, value in value }
        requestHeaders.merge(headers) { _, value in value }
        let matcher = config.flatMap { $0.matchVideoRegex.isEmpty ? nil : WebVideoURLMatcher(pattern: $0.matchVideoRegex) } ?? WebVideoURLMatcher()
        let video = try await WebViewVideoExtractor().extract(pageURL: page, headers: requestHeaders, matcher: matcher,
                                                              timeout: timeout, timings: timings)
        guard let scheme = video.streamURL.scheme?.lowercased(), ["http", "https"].contains(scheme),
              video.streamURL.host != nil, video.streamURL.user == nil, video.streamURL.password == nil else {
            throw WebVideoExtractionError.invalidURL(video.streamURL.absoluteString)
        }
        return video
        #else
        throw WebVideoExtractionError.unsupportedPlatform
        #endif
    }

    public static func resolve(_ item: AniMediaItem, source: (any MediaSource)?, timings: StreamTimings,
                               timeout: Duration = .seconds(12), refresh: Bool = false) async throws -> ExtractedWebVideo {
        try Task.checkCancellation()
        defer { timings.mark("resolveMs") }
        let stream: ExtractedWebVideo
        switch item.download {
        case .httpStreaming(let address, let headers):
            stream = ExtractedWebVideo(streamURL: try checkedURL(address), headers: headers)
        case .webVideo(let address, let headers, let parameters):
            if let parameters, let api = source as? JsonApiMediaSource {
                let link = try await api.resolvePlayURL(token: parameters["ep"] ?? address,
                                                        preferredChannel: parameters["channel"], refresh: refresh)
                stream = ExtractedWebVideo(streamURL: try checkedURL(link), headers: headers)
            } else {
                let config = (source as? SelectorMediaSource)?.config
                stream = try await extract(try checkedURL(address), config: config, headers: headers,
                                                            timeout: timeout, timings: timings)
            }
        default:
            throw URLError(.unsupportedURL)
        }
        try await MediaRateLimit.check(stream.streamURL)
        try Task.checkCancellation()
        return stream
    }

    /// Playback and diagnostics share the user's HLS policy. Only a filtered VOD needs a local manifest.
    public static func prepare(_ video: ExtractedWebVideo, mediaTags: Set<String>, mode: HlsAdFilteringMode,
                               proxy: LocalHLSProxyServer, timings: StreamTimings? = nil) async throws
        -> (url: URL, removedSegments: Int) {
        try Task.checkCancellation()
        let url = video.streamURL
        guard url.pathExtension.lowercased() == "m3u8", mode == .all ||
                (mode == .smart && !mediaTags.isDisjoint(with: ["hls-ads", "ad-filter"])) else { return (url, 0) }
        let began = timings?.elapsed ?? 0
        defer { if let timings { timings.mark("manifestMs", value: timings.elapsed - began) } }
        do {
            let response = try await fetchPlaylistForFiltering(url: url, headers: video.headers, timings: timings)
            try Task.checkCancellation()
            let (manifest, removed) = HLSManifestFilter.filterPlaylist(manifest: response.manifest,
                                                                      baseURL: response.url, filterAds: true)
            guard removed > 0 else { return (url, 0) }
            let local = try await proxy.registerPlaylist(content: manifest)
            return (local, removed)
        } catch let limit as MediaRateLimit {
            timings?.mark("retryAfterSeconds", value: limit.seconds)
            throw limit
        } catch {
            try Task.checkCancellation()
            if let error = error as? URLError { timings?.mark("manifestErrorCode", value: error.errorCode) }
            return (url, 0)
        }
    }

    /// Bounds work for the optional ad filter and uses the final manifest URL as the base.
    public static func fetchPlaylistForFiltering(url: URL, headers: [String: String],
                                                timings: StreamTimings? = nil) async throws -> (manifest: String, url: URL) {
        try await MediaRateLimit.check(url)
        try Task.checkCancellation()
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForResource = 2
        let session = URLSession(configuration: configuration, delegate: PlaybackRedirectPolicy(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: url, timeoutInterval: 2)
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        let (bytes, response) = try await session.bytes(for: request)
        if let http = response as? HTTPURLResponse {
            timings?.mark("manifestHTTP", value: http.statusCode)
            if http.statusCode == 429 {
                let limit = MediaRateLimit(retryAfter: http.value(forHTTPHeaderField: "Retry-After"))
                await limit.record(for: url, redirectedTo: http.url)
                throw limit
            }
        }
        let limit = 512 * 1024
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let finalURL = http.url, http.expectedContentLength <= Int64(limit) else {
            throw URLError(.badServerResponse)
        }
        var data = Data()
        data.reserveCapacity(min(limit, max(0, Int(http.expectedContentLength))))
        for try await byte in bytes {
            guard data.count < limit else { throw URLError(.dataLengthExceedsMaximum) }
            data.append(byte)
        }
        guard let playlist = String(data: data, encoding: .utf8) else { throw URLError(.cannotDecodeContentData) }
        return (playlist, finalURL)
    }

    private static func checkedURL(_ raw: String) throws -> URL {
        guard let url = URL(string: raw), let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
              url.host != nil, url.user == nil, url.password == nil else { throw URLError(.badURL) }
        return url
    }

    public static func probe(_ video: ExtractedWebVideo, timings: StreamTimings, timeout: TimeInterval = 5) async throws -> Bool {
        try await inspect(video, timings: timings, timeout: timeout).usable
    }

    /// Inspect a bounded prefix in diagnostics only. A successful HTTP status can be an HTML error page.
    static func inspect(_ video: ExtractedWebVideo, timings: StreamTimings, timeout: TimeInterval) async throws
        -> (response: HTTPURLResponse, usable: Bool)
    {
        let began = timings.elapsed
        defer { timings.mark("probeMs", value: timings.elapsed - began) }
        try await MediaRateLimit.check(video.streamURL)
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForResource = timeout
        let session = URLSession(configuration: config, delegate: PlaybackRedirectPolicy(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: video.streamURL, timeoutInterval: timeout)
        for (key, value) in video.headers { request.setValue(value, forHTTPHeaderField: key) }
        let playlist = video.streamURL.pathExtension.lowercased() == "m3u8"
        if !playlist { request.setValue("bytes=0-511", forHTTPHeaderField: "Range") }
        for pass in 0...1 {
            try Task.checkCancellation()
            let (body, response) = try await session.bytes(for: request)
            guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
            timings.mark("streamHTTP", value: http.statusCode)
            if http.statusCode == 429 {
                let limit = MediaRateLimit(retryAfter: http.value(forHTTPHeaderField: "Retry-After"))
                await limit.record(for: video.streamURL, redirectedTo: http.url)
                timings.mark("retryAfterSeconds", value: limit.seconds)
                return (http, false)
            }
            if pass == 0, !playlist, http.statusCode == 416 {
                request.setValue(nil, forHTTPHeaderField: "Range")
                continue
            }
            guard (200..<300).contains(http.statusCode) else { return (http, false) }
            let mime = http.mimeType?.lowercased() ?? ""
            guard !mime.contains("html"), !mime.contains("json"), !mime.hasPrefix("image/") else { return (http, false) }
            var prefix: [UInt8] = []
            for try await byte in body {
                prefix.append(byte)
                if prefix.count == 32 { break }
            }
            return (http, WebVideoURLMatcher.accepts(prefix: prefix, playlist: playlist || mime.contains("mpegurl")))
        }
        throw URLError(.badServerResponse)
    }

    public static func resolveAttempt(_ item: AniMediaItem, sources: [any MediaSource],
                                      timeout: Duration = .seconds(20), refresh: Bool = false) async -> PlaybackRoutes.Attempt {
        let timings = StreamTimings()
        do {
            let source = sources.first { $0.mediaSourceId == item.mediaSourceId }
            let stream = try await resolve(item, source: source, timings: timings, timeout: timeout, refresh: refresh)
            try Task.checkCancellation()
            return .init(media: item, result: .success(stream), timings: timings)
        } catch {
            if let limit = MediaRateLimit.matching(error) {
                timings.mark("retryAfterSeconds", value: limit.seconds)
                return .init(media: item, result: .failure(limit), timings: timings)
            }
            return .init(media: item, result: .failure(error), timings: timings)
        }
    }
}
