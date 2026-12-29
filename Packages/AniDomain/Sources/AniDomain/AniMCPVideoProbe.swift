import AniMedia
import Foundation
#if canImport(AVFoundation)
import AVFoundation
#endif

enum AniMCPVideoProbe {
    struct PlaybackResult: Sendable {
        var playedSeconds: Double = 0
        var duration: Double?
        var width: Int?
        var height: Int?
        var codec: String?
        var framesPerSecond: Float?
        var bitrate: Double?
        var error: String?

        var ok: Bool { error == nil && playedSeconds > 0 }

        var json: [String: Any] {
            var result: [String: Any] = ["ok": ok, "backend": "AVPlayer", "playedSeconds": playedSeconds]
            result["durationSeconds"] = duration
            result["width"] = width
            result["height"] = height
            result["codec"] = codec
            result["fps"] = framesPerSecond
            result["bitrate"] = bitrate
            result["error"] = error
            return result
        }
    }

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

    /// Plays a muted test stream in an isolated player and checks actual time progression.
    @MainActor
    static func play(_ url: URL, headers: [String: String], seconds: Int) async throws -> PlaybackResult {
        #if canImport(AVFoundation)
        let asset = AVURLAsset(url: url, options: ["AVURLAssetHTTPHeaderFieldsKey": headers])
        let item = AVPlayerItem(asset: asset)
        let player = AVPlayer(playerItem: item)
        player.isMuted = true
        defer {
            player.pause()
            player.replaceCurrentItem(with: nil)
            asset.cancelLoading()
        }

        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(12 + seconds))
        player.play()
        var result = PlaybackResult()
        while clock.now < deadline {
            try Task.checkCancellation()
            let elapsed = player.currentTime().seconds
            if elapsed.isFinite { result.playedSeconds = max(result.playedSeconds, elapsed) }
            if item.status == .failed || player.status == .failed {
                result.error = item.error?.localizedDescription ?? player.error?.localizedDescription ?? "播放器打开失败"
                break
            }
            let duration = item.duration.seconds
            if duration.isFinite && duration > 0 { result.duration = duration }
            if result.playedSeconds >= Double(seconds)
                || (result.duration.map { result.playedSeconds > 0 && result.playedSeconds + 0.15 >= $0 } ?? false) {
                break
            }
            try await Task.sleep(for: .milliseconds(200))
        }
        player.pause()
        if result.error == nil, result.playedSeconds < 0.1 {
            result.error = "AVPlayer 未在时限内开始播放"
        } else if result.error == nil, clock.now >= deadline {
            result.error = "AVPlayer 已开始播放，但未在时限内达到目标时长"
        }
        let size = item.presentationSize
        if size.width > 0, size.height > 0 {
            result.width = Int(size.width)
            result.height = Int(size.height)
        }
        if let bitrate = item.accessLog()?.events.last?.indicatedBitrate, bitrate > 0 {
            result.bitrate = bitrate
        }
        if result.ok {
            // AVPlayer has already loaded the enabled tracks for the currently playing variant.
            for itemTrack in item.tracks where itemTrack.isEnabled {
                guard let track = itemTrack.assetTrack, track.mediaType == .video else { continue }
                let frameRate = try? await track.load(.nominalFrameRate)
                if let frameRate, frameRate > 0 { result.framesPerSecond = frameRate }
                if let rate = try? await track.load(.estimatedDataRate), rate > 0 { result.bitrate = Double(rate) }
                if let descriptions = try? await track.load(.formatDescriptions), let description = descriptions.first {
                    let code = CMFormatDescriptionGetMediaSubType(description)
                    let bytes: [UInt8] = [UInt8(truncatingIfNeeded: code >> 24), UInt8(truncatingIfNeeded: code >> 16),
                                          UInt8(truncatingIfNeeded: code >> 8), UInt8(truncatingIfNeeded: code)]
                    result.codec = String(bytes: bytes, encoding: .ascii)
                }
                break
            }
        }
        try Task.checkCancellation()
        return result
        #else
        return PlaybackResult(error: "当前平台不支持 AVPlayer")
        #endif
    }
}

final class MCPProbeRedirectPolicy: NSObject, URLSessionTaskDelegate {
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

/// Common playback and diagnostic path. A successful address lookup alone cannot win an automatic race.
public enum OnlinePlayback {
    public static func resolve(_ item: AniMediaItem, source: (any MediaSource)?, timings: StreamTimings,
                               timeout: Duration = .seconds(12)) async throws -> ExtractedWebVideo {
        try Task.checkCancellation()
        defer { timings.mark("resolveMs") }
        let stream: ExtractedWebVideo
        switch item.download {
        case .httpStreaming(let address, let headers):
            stream = ExtractedWebVideo(streamURL: try checkedURL(address), headers: headers)
        case .webVideo(let address, let headers, let parameters):
            if let parameters, let api = source as? JsonApiMediaSource {
                let link = try await api.resolvePlayURL(token: parameters["ep"] ?? address,
                                                        preferredChannel: parameters["channel"])
                stream = ExtractedWebVideo(streamURL: try checkedURL(link), headers: headers)
            } else {
                let config = (source as? SelectorMediaSource)?.config
                stream = try await AniMCPVideoProbe.extract(try checkedURL(address), config: config, headers: headers,
                                                            timeout: timeout, timings: timings)
            }
        default:
            throw URLError(.unsupportedURL)
        }
        try Task.checkCancellation()
        return stream
    }

    private static func checkedURL(_ raw: String) throws -> URL {
        guard let url = URL(string: raw), let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
              url.host != nil, url.user == nil, url.password == nil else { throw URLError(.badURL) }
        return url
    }

    /// Limit the probe to a short prefix. Some origins accept an ordinary GET but reject ranges.
    public static func probe(_ video: ExtractedWebVideo, timings: StreamTimings, timeout: TimeInterval = 5) async throws -> Bool {
        let began = timings.elapsed
        defer { timings.mark("probeMs", value: timings.elapsed - began) }
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForResource = timeout
        let session = URLSession(configuration: config, delegate: MCPProbeRedirectPolicy(), delegateQueue: nil)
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
            if pass == 0, !playlist, http.statusCode == 416 {
                request.setValue(nil, forHTTPHeaderField: "Range")
                continue
            }
            guard (200..<300).contains(http.statusCode) else { return false }
            let mime = http.mimeType?.lowercased() ?? ""
            guard !mime.contains("html"), !mime.contains("json"), !mime.hasPrefix("image/") else { return false }
            var prefix: [UInt8] = []
            for try await byte in body {
                prefix.append(byte)
                if prefix.count == 32 { break }
            }
            return WebVideoURLMatcher.accepts(prefix: prefix, playlist: playlist || mime.contains("mpegurl"))
        }
        return false
    }

    public static func attempt(_ item: AniMediaItem, sources: [any MediaSource], checkStream: Bool) async -> PlaybackRoutes.Attempt {
        let timings = StreamTimings()
        do {
            let source = sources.first { $0.mediaSourceId == item.mediaSourceId }
            let stream = try await resolve(item, source: source, timings: timings,
                                           timeout: checkStream ? .seconds(12) : .seconds(20))
            if checkStream, let source, OnlineSourcePlan.supports(source) {
                guard try await probe(stream, timings: timings) else { throw URLError(.badServerResponse) }
            }
            try Task.checkCancellation()
            return .init(media: item, result: .success(stream), timings: timings)
        } catch {
            return .init(media: item, result: .failure(error), timings: timings)
        }
    }
}
