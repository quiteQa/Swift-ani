import AniMedia
import AniPlayer
import Foundation
#if canImport(AVFoundation)
import AVFoundation
#endif

enum AniMCPVideoProbe {
    struct PlaybackResult: Sendable {
        var backend = "AVPlayer"
        var readyMs: Int?
        var firstProgressMs: Int?
        var issue: String?
        var errorCode: Int?
        var underlyingErrorCode: Int?
        var itemErrorStatus: Int?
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
            var result: [String: Any] = ["ok": ok, "backend": backend, "playedSeconds": playedSeconds]
            result["readyMs"] = readyMs
            result["firstProgressMs"] = firstProgressMs
            result["issue"] = issue
            result["errorCode"] = errorCode
            result["underlyingErrorCode"] = underlyingErrorCode
            result["itemErrorStatus"] = itemErrorStatus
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

    /// Exercises the selected engine with the same startup and progress rules as the playback page.
    @MainActor
    static func play(_ url: URL, headers: [String: String], seconds: Int,
                     engine: PlayerEngineKind = .avPlayer) async throws -> PlaybackResult {
        #if canImport(AVFoundation)
        let controller = AniPlayerController(preferredEngine: engine, diagnostic: true)
        let name = engine == .mpv ? "MPV" : "AVPlayer"
        guard controller.activeEngine == engine else { return PlaybackResult(backend: name, error: "\(name) unavailable") }
        let session = PlaybackSession()
        let clock = ContinuousClock()
        let start = StreamTimings()
        let end = clock.now + .seconds(18 + seconds)
        controller.isMuted = true
        controller.onPlaybackReady = { token in
            guard session.loadToken == token else { return }
            start.mark("readyMs")
            session.playerPrepared(token: token)
        }
        let token = controller.load(url: url, headers: headers)
        session.attachPlayer(token: token)
        defer { controller.stop(preservingMetadata: true) }
        var result = PlaybackResult(backend: name)
        while true {
            try Task.checkCancellation()
            if case .failed = controller.status {
                result.issue = controller.lastIssue.code
                result.error = "\(name) load failed"
                break
            }
            let position = controller.currentTimeSeconds
            if session.recordPosition(position, token: token, status: controller.status) {
                result.firstProgressMs = start.elapsed
            }
            if controller.durationSeconds.isFinite, controller.durationSeconds > 0 {
                result.duration = controller.durationSeconds
            }
            if session.phase == .playing {
                result.playedSeconds = max(result.playedSeconds, position)
                if result.playedSeconds >= Double(seconds)
                    || (result.duration.map { result.playedSeconds + 0.15 >= $0 } ?? false) { break }
            }
            if controller.status == .ended {
                result.issue = "ended_early"
                result.error = "\(name) ended before the target duration"
                break
            }
            if clock.now >= end || session.timeout(token: token, status: controller.status, mayMonitor: true) != nil {
                result.issue = "timeout"
                result.error = "\(name) did not reach the target duration"
                break
            }
            try await Task.sleep(for: .milliseconds(100))
        }
        result.readyMs = start.snapshot["readyMs"]
        if engine == .avPlayer, let item = controller.player.currentItem {
            controller.pause()
            let error = (item.error ?? controller.player.error) as NSError?
            let event = item.errorLog()?.events.last
            result.errorCode = error?.code
            result.underlyingErrorCode = (error?.userInfo[NSUnderlyingErrorKey] as? NSError)?.code
            result.itemErrorStatus = event?.errorStatusCode
            let size = item.presentationSize
            if size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0 {
                result.width = Int(size.width)
                result.height = Int(size.height)
            }
            if let bitrate = item.accessLog()?.events.last?.indicatedBitrate, bitrate.isFinite, bitrate > 0 {
                result.bitrate = bitrate
            }
            if result.ok {
                for itemTrack in item.tracks where itemTrack.isEnabled {
                    guard let track = itemTrack.assetTrack, track.mediaType == .video else { continue }
                    if let fps = try? await track.load(.nominalFrameRate), fps.isFinite, fps > 0 { result.framesPerSecond = fps }
                    if let rate = try? await track.load(.estimatedDataRate), rate.isFinite, rate > 0 { result.bitrate = Double(rate) }
                    if let descriptions = try? await track.load(.formatDescriptions), let description = descriptions.first {
                        let code = CMFormatDescriptionGetMediaSubType(description)
                        let bytes: [UInt8] = [UInt8(truncatingIfNeeded: code >> 24), UInt8(truncatingIfNeeded: code >> 16),
                                              UInt8(truncatingIfNeeded: code >> 8), UInt8(truncatingIfNeeded: code)]
                        result.codec = String(bytes: bytes, encoding: .ascii)
                    }
                    break
                }
            }
        }
        try Task.checkCancellation()
        return result
        #else
        return PlaybackResult(error: "Player unavailable")
        #endif
    }
}
