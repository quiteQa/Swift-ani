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
    static func extract(_ page: URL, config: SelectorMediaSourceConfig?, headers: [String: String] = [:]) async throws
        -> ExtractedWebVideo
    {
        #if canImport(WebKit) && canImport(UIKit)
        var requestHeaders = config?.customHeaders ?? [:]
        if let userAgent = config?.userAgent { requestHeaders["User-Agent"] = userAgent }
        requestHeaders.merge(config?.videoHeaders ?? [:]) { _, value in value }
        requestHeaders.merge(headers) { _, value in value }
        let matcher = config.map { WebVideoURLMatcher(pattern: $0.matchVideoRegex) } ?? WebVideoURLMatcher()
        let video = try await WebViewVideoExtractor().extract(pageURL: page, headers: requestHeaders, matcher: matcher)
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
