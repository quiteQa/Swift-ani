import CoreGraphics
import Foundation

#if canImport(Libmpv) && canImport(UIKit)
import AVFoundation
import ImageIO
import Libmpv
import QuartzCore
import UIKit

/// `CAMetalLayer` subclass shielding MoltenVK against transient 1x1 layout drawables
/// and synchronizing EDR mutations onto the main thread.
public final class AniMPVMetalLayer: CAMetalLayer {
    private struct SendableRef: @unchecked Sendable {
        let layer: AniMPVMetalLayer
    }

    public override var drawableSize: CGSize {
        get { super.drawableSize }
        set {
            if Int(newValue.width) > 1 && Int(newValue.height) > 1 {
                super.drawableSize = newValue
            }
        }
    }

    public override var wantsExtendedDynamicRangeContent: Bool {
        get { super.wantsExtendedDynamicRangeContent }
        set {
            if Thread.isMainThread {
                applyEDR(newValue)
            } else {
                let ref = SendableRef(layer: self)
                let value = newValue
                DispatchQueue.main.sync {
                    ref.layer.applyEDR(value)
                }
            }
        }
    }

    private func applyEDR(_ value: Bool) {
        super.wantsExtendedDynamicRangeContent = value
    }
}

/// Thread-safe `libmpv` playback engine driving Vulkan/MoltenVK Metal rendering,
/// VideoToolbox hardware decoding, full container demuxing (MKV/AVI/WebM/MP4/HLS),
/// native `libass` ASS/SSA subtitle rendering, and GLSL Anime4K shaders.
public final class MPVPlayerCore: @unchecked Sendable {
    public struct Callbacks: Sendable {
        public var onStatus: @Sendable (UInt64, PlaybackStatus) -> Void
        public var onTimePos: @Sendable (UInt64, Double) -> Void
        public var onDuration: @Sendable (UInt64, Double) -> Void
        public var onBuffered: @Sendable (UInt64, Double) -> Void
        public var onTracks: @Sendable (UInt64, [MediaTrackOption], [MediaTrackOption]) -> Void
        public var onStats: @Sendable (UInt64, Double?, Int) -> Void
        public var onReadRate: @Sendable (UInt64, Int64?) -> Void
        public var onReady: @Sendable (UInt64) -> Void
        public var onEnded: @Sendable (UInt64) -> Void
        public var onError: @Sendable (UInt64, String, PlaybackIssue) -> Void

        public init(
            onStatus: @escaping @Sendable (UInt64, PlaybackStatus) -> Void = { _, _ in },
            onTimePos: @escaping @Sendable (UInt64, Double) -> Void = { _, _ in },
            onDuration: @escaping @Sendable (UInt64, Double) -> Void = { _, _ in },
            onBuffered: @escaping @Sendable (UInt64, Double) -> Void = { _, _ in },
            onTracks: @escaping @Sendable (UInt64, [MediaTrackOption], [MediaTrackOption]) -> Void = { _, _, _ in },
            onStats: @escaping @Sendable (UInt64, Double?, Int) -> Void = { _, _, _ in },
            onReadRate: @escaping @Sendable (UInt64, Int64?) -> Void = { _, _ in },
            onReady: @escaping @Sendable (UInt64) -> Void = { _ in },
            onEnded: @escaping @Sendable (UInt64) -> Void = { _ in },
            onError: @escaping @Sendable (UInt64, String, PlaybackIssue) -> Void = { _, _, _ in }
        ) {
            self.onStatus = onStatus
            self.onTimePos = onTimePos
            self.onDuration = onDuration
            self.onBuffered = onBuffered
            self.onTracks = onTracks
            self.onStats = onStats
            self.onReadRate = onReadRate
            self.onReady = onReady
            self.onEnded = onEnded
            self.onError = onError
        }
    }

    private struct PendingLoad {
        let loadToken: UInt64
        let url: URL
        let headers: [String: String]
        let resumeAtSeconds: Double?
        let autoPlay: Bool
    }

    private final class WakeupBox: @unchecked Sendable {
        private let lock = NSLock()
        private weak var core: MPVPlayerCore?

        init(_ core: MPVPlayerCore) {
            self.core = core
        }

        func notify() {
            lock.lock()
            let target = core
            lock.unlock()
            target?.scheduleEventDrain()
        }

        func clear() {
            lock.lock()
            core = nil
            lock.unlock()
        }
    }

    private let mpvQueue = DispatchQueue(label: "org.animeko.mpv.core", qos: .userInitiated)
    private let diagnostic: Bool
    private var trustConfigured = false
    private var initializationError: String?
    private struct MetalOutput: @unchecked Sendable {
        let layer: AniMPVMetalLayer
        var identifier: Int64 { Int64(Int(bitPattern: Unmanaged.passUnretained(layer).toOpaque())) }
    }
    private var metalOutput: MetalOutput?
    private var handle: OpaquePointer?
    private var wakeupBoxPtr: UnsafeMutableRawPointer?
    private var isShutDown = false
    private var pendingLoad: PendingLoad?
    private var activeLoadToken: UInt64 = 0
    private var loadEvents = MPVLoadEvents()
    private var callbacks = Callbacks()

    private var desiredSpeed: Double = 1.0
    private var desiredVolume: Double = 100.0
    private var desiredMuted: Bool = false
    private var desiredAspectMode: Int = 0
    private var desiredEnhancementMode: Int = 0
    private var desiredSubtitleScale: Double = 1
    private var desiredSubtitleDelay: Double = 0

    private var isPausedFlag: Bool = true
    private var isBufferingFlag: Bool = false
    private var isLoadedFlag: Bool = false
    private var wasPlayingBeforeBackground: Bool = false
    private var lastObservedBitrateKbps: Double?
    private var lastDroppedFrames: Int = 0
    private var isInBackground = false
    private var pictureInPictureSession: UUID?
    private var pictureInPictureRenderer: MPVPictureInPictureRenderer?
    private var pictureInPictureVideoTrack = "auto"
    private var foregroundVideoTrack = "auto"

    public init() { diagnostic = false }

    init(diagnostic: Bool) { self.diagnostic = diagnostic }

    /// The diagnostic player exercises the same network and demuxing path without a window or audio session.
    func prepareDiagnosticOutput() {
        guard diagnostic else { return }
        prepare(output: nil)
    }

    public func setCallbacks(_ callbacks: Callbacks) {
        mpvQueue.async { [weak self] in
            self?.callbacks = callbacks
        }
    }

    /// Initializes `libmpv` bound to the given `AniMPVMetalLayer` (`vo=gpu-next`, `gpu-context=moltenvk`, `hwdec=videotoolbox`).
    public func attach(metalLayer: AniMPVMetalLayer) {
        prepare(output: MetalOutput(layer: metalLayer))
    }

    private func prepare(output: MetalOutput?) {
        mpvQueue.async { [weak self] in
            guard let self, !self.isShutDown else { return }
            if self.handle != nil {
                guard let output else { return }
                var wid = output.identifier
                mpv_set_option(self.handle, "wid", MPV_FORMAT_INT64, &wid)
                self.metalOutput = output
                if self.pictureInPictureRenderer == nil {
                    mpv_set_property_string(self.handle, "vid", "auto")
                }
                return
            }

            self.initializationError = nil
            guard let mpv = mpv_create() else {
                self.failInitialization("无法初始化 MPV 播放器实例")
                return
            }

            if let output {
                Self.configureAudioSession()
                self.metalOutput = output
                var wid = output.identifier
                mpv_set_option(mpv, "wid", MPV_FORMAT_INT64, &wid)
                mpv_set_option_string(mpv, "vo", "gpu-next")
                mpv_set_option_string(mpv, "gpu-api", "vulkan")
                mpv_set_option_string(mpv, "gpu-context", "moltenvk")
                mpv_set_option_string(mpv, "hwdec", "videotoolbox")
            } else {
                mpv_set_option_string(mpv, "vo", "null")
                mpv_set_option_string(mpv, "ao", "null")
                mpv_set_option_string(mpv, "aid", "no")
                mpv_set_option_string(mpv, "sid", "no")
            }
            mpv_set_option_string(mpv, "video-rotate", "no")
            mpv_set_option_string(mpv, "subs-match-os-language", "yes")
            mpv_set_option_string(mpv, "subs-fallback", "yes")
            mpv_set_option_string(mpv, "sub-auto", "fuzzy")
            mpv_set_option_string(mpv, "keep-open", "yes")
            mpv_set_option_string(mpv, "cache", "yes")
            mpv_set_option_string(mpv, "demuxer-max-bytes", "64MiB")
            mpv_set_option_string(mpv, "demuxer-max-back-bytes", "16MiB")
            mpv_set_option_string(mpv, "demuxer-readahead-secs", "30")
            mpv_set_option_string(mpv, "force-seekable", "yes")
            // MPVKit uses GnuTLS, which needs an explicit PEM trust store inside the iOS sandbox.
            let ca = Bundle.module.url(forResource: "cacert", withExtension: "pem")
            self.trustConfigured = mpv_set_option_string(mpv, "tls-verify", "yes") >= 0
                && ca.map { mpv_set_option_string(mpv, "tls-ca-file", $0.path) >= 0 } == true
            mpv_set_option_string(mpv, "network-timeout", "12")
            mpv_set_option_string(mpv, "audio-client-name", "Animeko")
            mpv_request_log_messages(mpv, "warn")

            let initStatus = mpv_initialize(mpv)
            guard initStatus >= 0 else {
                let errText = String(cString: mpv_error_string(initStatus))
                mpv_terminate_destroy(mpv)
                self.failInitialization("MPV 初始化失败：\(errText)")
                return
            }

            self.handle = mpv
            mpv_observe_property(mpv, 1, "time-pos", MPV_FORMAT_DOUBLE)
            mpv_observe_property(mpv, 2, "duration", MPV_FORMAT_DOUBLE)
            mpv_observe_property(mpv, 3, "pause", MPV_FORMAT_FLAG)
            mpv_observe_property(mpv, 4, "paused-for-cache", MPV_FORMAT_FLAG)
            mpv_observe_property(mpv, 5, "eof-reached", MPV_FORMAT_FLAG)
            mpv_observe_property(mpv, 6, "demuxer-cache-time", MPV_FORMAT_DOUBLE)
            mpv_observe_property(mpv, 7, "video-bitrate", MPV_FORMAT_DOUBLE)
            mpv_observe_property(mpv, 8, "frame-drop-count", MPV_FORMAT_INT64)
            mpv_observe_property(mpv, 9, "track-list/count", MPV_FORMAT_INT64)
            mpv_observe_property(mpv, 10, "cache-speed", MPV_FORMAT_INT64)
            mpv_observe_property(mpv, 11, "aid", MPV_FORMAT_STRING)
            mpv_observe_property(mpv, 12, "sid", MPV_FORMAT_STRING)

            let box = WakeupBox(self)
            let retainedPtr = Unmanaged.passRetained(box).toOpaque()
            self.wakeupBoxPtr = retainedPtr
            mpv_set_wakeup_callback(mpv, { rawCtx in
                guard let rawCtx else { return }
                let box = Unmanaged<WakeupBox>.fromOpaque(rawCtx).takeUnretainedValue()
                box.notify()
            }, retainedPtr)

            self.applyRuntimeSettings(to: mpv)

            if let queued = self.pendingLoad {
                self.pendingLoad = nil
                self.performLoad(queued, on: mpv)
            }
        }
    }

    private func failInitialization(_ message: String) {
        initializationError = message
        if let request = pendingLoad {
            pendingLoad = nil
            callbacks.onError(request.loadToken, message, .unknown)
        }
    }

    public func load(
        loadToken: UInt64,
        url: URL,
        headers: [String: String] = [:],
        resumeAtSeconds: Double? = nil,
        autoPlay: Bool = true
    ) {
        let request = PendingLoad(
            loadToken: loadToken,
            url: url,
            headers: headers,
            resumeAtSeconds: resumeAtSeconds,
            autoPlay: autoPlay
        )
        mpvQueue.async { [weak self] in
            guard let self, !self.isShutDown else { return }
            self.activeLoadToken = loadToken
            if let message = self.initializationError {
                self.callbacks.onError(loadToken, message, .unknown)
                return
            }
            guard let mpv = self.handle else {
                self.pendingLoad = request
                self.callbacks.onStatus(loadToken, .loading)
                return
            }
            self.performLoad(request, on: mpv)
        }
    }

    public func play() {
        mpvQueue.async { [weak self] in
            guard let self, let mpv = self.handle else { return }
            if !self.diagnostic { Self.configureAudioSession() }
            self.setFlag(mpv, "pause", false)
        }
    }

    public func pause() {
        mpvQueue.async { [weak self] in
            guard let self, let mpv = self.handle else { return }
            self.setFlag(mpv, "pause", true)
        }
    }

    public func seek(toSeconds seconds: Double) {
        let clamped = max(0, seconds)
        mpvQueue.async { [weak self] in
            guard let self, let mpv = self.handle else { return }
            self.runCommand(mpv, ["seek", String(format: "%.3f", clamped), "absolute"])
        }
    }

    public func setSpeed(_ speed: Float) {
        let value = Double(max(0.25, min(speed, 4.0)))
        mpvQueue.async { [weak self] in
            guard let self else { return }
            self.desiredSpeed = value
            if let mpv = self.handle {
                self.setDouble(mpv, "speed", value)
            }
        }
    }

    public func setVolume(_ level: Float) {
        let value = Double(max(0, min(level, 1))) * 100.0
        mpvQueue.async { [weak self] in
            guard let self else { return }
            self.desiredVolume = value
            if let mpv = self.handle {
                self.setDouble(mpv, "volume", value)
            }
        }
    }

    public func setMuted(_ muted: Bool) {
        mpvQueue.async { [weak self] in
            guard let self else { return }
            self.desiredMuted = muted
            if let mpv = self.handle {
                self.setFlag(mpv, "mute", muted)
            }
        }
    }

    public func setAspectMode(_ mode: Int) {
        mpvQueue.async { [weak self] in
            guard let self else { return }
            self.desiredAspectMode = mode
            if let mpv = self.handle {
                self.applyAspectMode(mode, to: mpv)
            }
        }
    }

    /// Recreates the `libmpv` video output (`vo`) so `gpu-next` / MoltenVK rebuilds its Vulkan swapchain
    /// for the updated `CAMetalLayer.drawableSize` after rotation, without interrupting audio or buffering.
    public func recreateVideoOutputForResize() {
        mpvQueue.async { [weak self] in
            guard let self, let mpv = self.handle, !self.isShutDown else { return }
            guard self.pictureInPictureRenderer == nil else { return }
            let activeVO = self.getString(mpv, "current-vo")
            let hasActiveVO = activeVO?.isEmpty == false && activeVO != "null"
            if self.isLoadedFlag || hasActiveVO {
                let targetVO = hasActiveVO ? activeVO! : "gpu-next"
                mpv_set_property_string(mpv, "vo", "null")
                mpv_set_property_string(mpv, "vo", targetVO)
                self.applyAspectMode(self.desiredAspectMode, to: mpv)
                self.applyEnhancementMode(self.desiredEnhancementMode, to: mpv)
                if self.isPausedFlag {
                    self.setDouble(mpv, "video-pan-x", 0.00001)
                    self.setDouble(mpv, "video-pan-x", 0.0)
                }
            } else {
                self.applyAspectMode(self.desiredAspectMode, to: mpv)
            }
        }
    }

    public func setEnhancementMode(_ mode: Int) {
        mpvQueue.async { [weak self] in
            guard let self else { return }
            self.desiredEnhancementMode = mode
            if let mpv = self.handle, self.pictureInPictureRenderer == nil {
                self.applyEnhancementMode(mode, to: mpv)
            }
        }
    }

    public func selectAudioTrack(id: String) {
        mpvQueue.async { [weak self] in
            guard let self, let mpv = self.handle else { return }
            mpv_set_property_string(mpv, "aid", id)
            self.publishTrackList(from: mpv)
        }
    }

    public func selectSubtitleTrack(id: String?) {
        mpvQueue.async { [weak self] in
            guard let self, let mpv = self.handle else { return }
            mpv_set_property_string(mpv, "sid", id ?? "no")
            self.publishTrackList(from: mpv)
        }
    }

    func configureSubtitles(scale: Double, delay: Double) {
        mpvQueue.async { [weak self] in
            guard let self else { return }
            self.desiredSubtitleScale = scale
            self.desiredSubtitleDelay = delay
            if let mpv = self.handle {
                self.setDouble(mpv, "sub-scale", scale)
                self.setDouble(mpv, "sub-delay", delay)
            }
        }
    }

    func addSubtitle(at url: URL, title: String, loadToken: UInt64) async -> Bool {
        await withCheckedContinuation { continuation in
            mpvQueue.async { [weak self] in
                guard let self, let mpv = self.handle, self.isLoadedFlag,
                      self.activeLoadToken == loadToken else {
                    continuation.resume(returning: false)
                    return
                }
                let added = self.runCommand(mpv, ["sub-add", url.path, "select", title]) >= 0
                if added { self.publishTrackList(from: mpv) }
                continuation.resume(returning: added)
            }
        }
    }

    func startPictureInPictureRendering(
        session: UUID, loadToken: UInt64, onFrame: @escaping @Sendable (MPVPictureInPictureFrame) -> Void
    ) async -> Bool {
        await withCheckedContinuation { continuation in
            mpvQueue.async { [weak self] in
                guard let self, let mpv = self.handle, !self.isShutDown, !self.isInBackground,
                      self.isLoadedFlag, self.activeLoadToken == loadToken, self.pictureInPictureRenderer == nil,
                      let width = self.getInt64(mpv, "dwidth") ?? self.getInt64(mpv, "width"),
                      let height = self.getInt64(mpv, "dheight") ?? self.getInt64(mpv, "height"),
                      width > 0, height > 0,
                      let renderer = MPVPictureInPictureRenderer(
                        core: mpv, sourceWidth: Int(width), sourceHeight: Int(height), onFrame: onFrame
                      ) else {
                    continuation.resume(returning: false)
                    return
                }
                self.pictureInPictureSession = session
                self.pictureInPictureRenderer = renderer
                self.pictureInPictureVideoTrack = self.getInt64(mpv, "current-tracks/video/id").map(String.init) ?? "auto"

                // A copy-back decoder supplies CPU-accessible images to the software render context.
                let selectedOutput = mpv_set_property_string(mpv, "vo", "libmpv") >= 0
                let selectedDecoder = selectedOutput && mpv_set_property_string(mpv, "hwdec", "videotoolbox-copy") >= 0
                if selectedDecoder {
                    renderer.start()
                } else {
                    self.restoreMetalOutput(on: mpv)
                }
                continuation.resume(returning: selectedDecoder)
            }
        }
    }

    func endPictureInPictureRendering(session: UUID) {
        mpvQueue.async { [weak self] in
            guard let self, let mpv = self.handle, self.pictureInPictureSession == session else { return }
            self.restoreMetalOutput(on: mpv)
        }
    }

    private func restoreMetalOutput(on mpv: OpaquePointer) {
        guard let renderer = pictureInPictureRenderer else { return }
        renderer.stopDrawing()
        mpv_set_property_string(mpv, "vid", "no")
        mpv_set_property_string(mpv, "vo", "gpu-next")
        mpv_set_property_string(mpv, "hwdec", "videotoolbox")
        renderer.freeContext()
        pictureInPictureRenderer = nil
        pictureInPictureSession = nil
        applyAspectMode(desiredAspectMode, to: mpv)
        applyEnhancementMode(desiredEnhancementMode, to: mpv)

        if isInBackground {
            foregroundVideoTrack = pictureInPictureVideoTrack
            wasPlayingBeforeBackground = !continuesBackgroundAudio && isLoadedFlag && !isPausedFlag
            if !continuesBackgroundAudio { setFlag(mpv, "pause", true) }
        } else {
            mpv_set_property_string(mpv, "vid", pictureInPictureVideoTrack)
        }
    }

    private func disposePictureInPictureRenderer() {
        pictureInPictureRenderer?.stopDrawing()
        pictureInPictureRenderer?.freeContext()
        pictureInPictureRenderer = nil
        pictureInPictureSession = nil
    }

    public func stop() {
        mpvQueue.async { [weak self] in
            guard let self else { return }
            self.pendingLoad = nil
            self.activeLoadToken = 0
            self.loadEvents = MPVLoadEvents()
            self.isLoadedFlag = false
            self.isPausedFlag = true
            self.isBufferingFlag = false
            if let mpv = self.handle {
                self.runCommand(mpv, ["stop"])
            }
            self.callbacks.onStatus(0, .idle)
        }
    }

    private var continuesBackgroundAudio = false

    public func setBackgroundAudioEnabled(_ enabled: Bool) {
        mpvQueue.async { [weak self] in self?.continuesBackgroundAudio = enabled }
    }

    public func handleEnterBackground() {
        mpvQueue.async { [weak self] in
            guard let self, let mpv = self.handle else { return }
            self.isInBackground = true
            guard self.pictureInPictureRenderer == nil else { return }
            self.foregroundVideoTrack = self.getInt64(mpv, "current-tracks/video/id").map(String.init) ?? "auto"
            self.wasPlayingBeforeBackground = !self.continuesBackgroundAudio && self.isLoadedFlag && !self.isPausedFlag
            if !self.continuesBackgroundAudio { self.setFlag(mpv, "pause", true) }
            mpv_set_property_string(mpv, "vid", "no")
        }
    }

    public func handleEnterForeground() {
        mpvQueue.async { [weak self] in
            guard let self, let mpv = self.handle else { return }
            self.isInBackground = false
            guard self.pictureInPictureRenderer == nil else { return }
            mpv_set_property_string(mpv, "vid", self.foregroundVideoTrack)
            self.foregroundVideoTrack = "auto"
            if self.wasPlayingBeforeBackground {
                self.wasPlayingBeforeBackground = false
                self.setFlag(mpv, "pause", false)
            }
        }
    }

    public func captureScreenshot() async throws -> CGImage {
        try await withCheckedThrowingContinuation { continuation in
            mpvQueue.async { [weak self] in
                guard let self, let mpv = self.handle else {
                    continuation.resume(throwing: NSError(
                        domain: "AniPlayer.MPV.Screenshot",
                        code: 1,
                        userInfo: [NSLocalizedDescriptionKey: "MPV 尚未初始化"]
                    ))
                    return
                }
                let tempURL = FileManager.default.temporaryDirectory
                    .appendingPathComponent("ani-mpv-shot-\(UUID().uuidString).png")
                defer { try? FileManager.default.removeItem(at: tempURL) }

                let status = self.runCommand(mpv, ["screenshot-to-file", tempURL.path, "video"])
                guard status >= 0,
                      let source = CGImageSourceCreateWithURL(tempURL as CFURL, nil),
                      let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
                    let reason = status < 0 ? String(cString: mpv_error_string(status)) : "无法读取截图帧"
                    continuation.resume(throwing: NSError(
                        domain: "AniPlayer.MPV.Screenshot",
                        code: 2,
                        userInfo: [NSLocalizedDescriptionKey: reason]
                    ))
                    return
                }
                continuation.resume(returning: image)
            }
        }
    }

    public func shutdown() {
        mpvQueue.async {
            guard !self.isShutDown else { return }
            self.isShutDown = true
            self.pendingLoad = nil
            self.disposePictureInPictureRenderer()
            if let mpv = self.handle {
                self.handle = nil
                mpv_set_wakeup_callback(mpv, nil, nil)
                mpv_terminate_destroy(mpv)
            }
            if let ptr = self.wakeupBoxPtr {
                self.wakeupBoxPtr = nil
                let box = Unmanaged<WakeupBox>.fromOpaque(ptr).takeRetainedValue()
                box.clear()
            }
        }
    }

    deinit {
        disposePictureInPictureRenderer()
        if let mpv = handle {
            handle = nil
            mpv_set_wakeup_callback(mpv, nil, nil)
            mpv_terminate_destroy(mpv)
        }
        if let ptr = wakeupBoxPtr {
            wakeupBoxPtr = nil
            let box = Unmanaged<WakeupBox>.fromOpaque(ptr).takeRetainedValue()
            box.clear()
        }
    }

    // MARK: - Internal MPV Operations (mpvQueue only)

    private func performLoad(_ req: PendingLoad, on mpv: OpaquePointer) {
        guard req.url.isFileURL || trustConfigured else {
            callbacks.onError(req.loadToken, "MPV TLS", .trustStore)
            return
        }
        if !diagnostic { Self.configureAudioSession() }
        activeLoadToken = req.loadToken
        loadEvents = MPVLoadEvents()
        isLoadedFlag = false
        isBufferingFlag = false
        isPausedFlag = !req.autoPlay
        lastDroppedFrames = 0
        lastObservedBitrateKbps = nil
        callbacks.onStatus(req.loadToken, .loading)
        callbacks.onTimePos(req.loadToken, 0)
        callbacks.onDuration(req.loadToken, 0)
        callbacks.onBuffered(req.loadToken, 0)

        applyHeaders(req.headers, to: mpv)

        if let resume = req.resumeAtSeconds, resume > 1 {
            mpv_set_property_string(mpv, "start", String(format: "+%.2f", resume))
        } else {
            mpv_set_property_string(mpv, "start", "none")
        }

        setFlag(mpv, "pause", !req.autoPlay)
        mpv_set_property_string(mpv, "vid", "auto")

        let target = req.url.isFileURL ? req.url.path : req.url.absoluteString
        var result = mpv_node()
        let status = runCommand(mpv, ["loadfile", target, "replace"], result: &result)
        if status < 0 {
            let errText = String(cString: mpv_error_string(status))
            callbacks.onStatus(req.loadToken, .failed(errText))
            callbacks.onError(req.loadToken, errText, .unknown)
            return
        }
        defer { mpv_free_node_contents(&result) }
        // Replace creates one entry. The property covers older cores that omit the command result.
        guard let entryID = loadEntryID(result) ?? getInt64(mpv, "playlist/0/id") else {
            runCommand(mpv, ["stop"])
            let message = "无法识别 MPV 播放条目"
            callbacks.onStatus(req.loadToken, .failed(message))
            callbacks.onError(req.loadToken, message, .unknown)
            return
        }
        loadEvents.expect(entryID, token: req.loadToken)
    }

    private func applyRuntimeSettings(to mpv: OpaquePointer) {
        setDouble(mpv, "speed", desiredSpeed)
        setDouble(mpv, "volume", desiredVolume)
        setFlag(mpv, "mute", desiredMuted)
        setDouble(mpv, "sub-scale", desiredSubtitleScale)
        setDouble(mpv, "sub-delay", desiredSubtitleDelay)
        applyAspectMode(desiredAspectMode, to: mpv)
        applyEnhancementMode(desiredEnhancementMode, to: mpv)
    }

    private func applyAspectMode(_ mode: Int, to mpv: OpaquePointer) {
        switch mode {
        case 1: // Stretch
            mpv_set_property_string(mpv, "keepaspect", "no")
            setDouble(mpv, "panscan", 0.0)
        case 2: // Crop / Fill
            mpv_set_property_string(mpv, "keepaspect", "yes")
            setDouble(mpv, "panscan", 1.0)
        default: // Fit
            mpv_set_property_string(mpv, "keepaspect", "yes")
            setDouble(mpv, "panscan", 0.0)
        }
    }

    private func applyEnhancementMode(_ mode: Int, to mpv: OpaquePointer) {
        let shaderNames: [String]
        switch mode {
        case 1:
            shaderNames = ["Anime4K_Restore_CNN_S"]
        case 2:
            shaderNames = ["Anime4K_Restore_CNN_M", "Anime4K_Upscale_CNN_x2_M"]
        default:
            shaderNames = []
        }

        let resolvedPaths: [String] = shaderNames.compactMap { name in
            Bundle.module.url(forResource: name, withExtension: "glsl", subdirectory: "Shaders")?.path
                ?? Bundle.module.url(forResource: name, withExtension: "glsl")?.path
        }
        mpv_set_property_string(mpv, "glsl-shaders", resolvedPaths.joined(separator: ":"))
    }

    private func applyHeaders(_ headers: [String: String], to mpv: OpaquePointer) {
        var userAgent = "libmpv"
        var referrer = ""
        var extraLines: [String] = []

        for (rawKey, value) in headers {
            let key = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !key.isEmpty, !key.contains(":"), !key.contains(where: \.isNewline),
                  !value.contains(where: \.isNewline), !value.contains("\0") else { continue }
            switch key.lowercased() {
            case "user-agent":
                userAgent = value
            case "referer", "referrer":
                referrer = value
            default:
                extraLines.append("\(key): \(value)")
            }
        }

        mpv_set_property_string(mpv, "user-agent", userAgent)
        mpv_set_property_string(mpv, "referrer", referrer)

        if extraLines.isEmpty {
            mpv_set_property_string(mpv, "http-header-fields", "")
        } else {
            setStringArrayProperty(mpv, name: "http-header-fields", values: extraLines)
        }
    }

    private func setStringArrayProperty(_ mpv: OpaquePointer, name: String, values: [String]) {
        let cStrings: [UnsafeMutablePointer<CChar>?] = values.map { strdup($0) }
        defer {
            for ptr in cStrings {
                if let ptr { free(ptr) }
            }
        }
        var childNodes = [mpv_node](repeating: mpv_node(), count: values.count)
        for i in 0..<values.count {
            childNodes[i].format = MPV_FORMAT_STRING
            childNodes[i].u.string = cStrings[i]
        }
        childNodes.withUnsafeMutableBufferPointer { buf in
            var nodeList = mpv_node_list()
            nodeList.num = Int32(values.count)
            nodeList.values = buf.baseAddress
            nodeList.keys = nil
            withUnsafeMutablePointer(to: &nodeList) { listPtr in
                var rootNode = mpv_node()
                rootNode.format = MPV_FORMAT_NODE_ARRAY
                rootNode.u.list = listPtr
                mpv_set_property(mpv, name, MPV_FORMAT_NODE, &rootNode)
            }
        }
    }

    private func scheduleEventDrain() {
        mpvQueue.async { [weak self] in
            self?.drainEvents()
        }
    }

    private func drainEvents() {
        while let mpv = handle {
            guard let eventPtr = mpv_wait_event(mpv, 0) else { break }
            let event = eventPtr.pointee
            if event.event_id == MPV_EVENT_NONE { break }

            switch event.event_id {
            case MPV_EVENT_LOG_MESSAGE:
                if let log = event.data?.assumingMemoryBound(to: mpv_event_log_message.self).pointee,
                   let message = log.text {
                    loadEvents.observeWarning(String(cString: message))
                }

            case MPV_EVENT_START_FILE:
                guard let start = event.data?.assumingMemoryBound(to: mpv_event_start_file.self).pointee,
                      let token = loadEvents.didStart(start.playlist_entry_id) else { continue }
                isLoadedFlag = false
                callbacks.onStatus(token, .loading)

            case MPV_EVENT_FILE_LOADED:
                guard let tok = loadEvents.didLoad() else { continue }
                isLoadedFlag = true
                isPausedFlag = getFlag(mpv, "pause")
                isBufferingFlag = getFlag(mpv, "paused-for-cache")
                if let dur = getDouble(mpv, "duration"), dur.isFinite, dur > 0 {
                    callbacks.onDuration(tok, dur)
                }
                publishTrackList(from: mpv)
                callbacks.onReady(tok)
                emitEffectiveStatus()

            case MPV_EVENT_END_FILE:
                guard let end = event.data?.assumingMemoryBound(to: mpv_event_end_file.self).pointee else { continue }
                let redirect = end.reason == MPV_END_FILE_REASON_REDIRECT && end.playlist_insert_num_entries > 0
                    ? end.playlist_insert_id : nil
                let issue = loadEvents.issue
                guard let tok = loadEvents.didEnd(end.playlist_entry_id, redirectedTo: redirect) else { continue }
                isLoadedFlag = false
                if end.reason == MPV_END_FILE_REASON_EOF {
                    callbacks.onStatus(tok, .ended)
                    callbacks.onEnded(tok)
                } else if end.reason == MPV_END_FILE_REASON_ERROR {
                    let msg = String(cString: mpv_error_string(end.error))
                    callbacks.onError(tok, msg, issue)
                }

            case MPV_EVENT_PROPERTY_CHANGE:
                guard let propPtr = event.data?.assumingMemoryBound(to: mpv_event_property.self) else {
                    break
                }
                handlePropertyChange(propPtr.pointee, on: mpv)

            case MPV_EVENT_SHUTDOWN:
                isShutDown = true
                disposePictureInPictureRenderer()
                mpv_set_wakeup_callback(mpv, nil, nil)
                mpv_terminate_destroy(mpv)
                handle = nil
                if let ptr = wakeupBoxPtr {
                    wakeupBoxPtr = nil
                    let box = Unmanaged<WakeupBox>.fromOpaque(ptr).takeRetainedValue()
                    box.clear()
                }
                return

            default:
                break
            }
        }
    }

    private func handlePropertyChange(_ prop: mpv_event_property, on mpv: OpaquePointer) {
        guard let tok = loadEvents.loadedToken else { return }
        let name = String(cString: prop.name)
        switch name {
        case "time-pos":
            if prop.format == MPV_FORMAT_DOUBLE,
               let val = prop.data?.assumingMemoryBound(to: Double.self).pointee,
               val.isFinite {
                callbacks.onTimePos(tok, max(0, val))
            }
        case "duration":
            if prop.format == MPV_FORMAT_DOUBLE,
               let val = prop.data?.assumingMemoryBound(to: Double.self).pointee,
               val.isFinite {
                callbacks.onDuration(tok, max(0, val))
            }
        case "demuxer-cache-time":
            if prop.format == MPV_FORMAT_DOUBLE,
               let val = prop.data?.assumingMemoryBound(to: Double.self).pointee,
               val.isFinite {
                callbacks.onBuffered(tok, max(0, val))
            }
        case "pause":
            if prop.format == MPV_FORMAT_FLAG,
               let val = prop.data?.assumingMemoryBound(to: Int32.self).pointee {
                isPausedFlag = val != 0
                emitEffectiveStatus()
            }
        case "paused-for-cache":
            if prop.format == MPV_FORMAT_FLAG,
               let val = prop.data?.assumingMemoryBound(to: Int32.self).pointee {
                isBufferingFlag = val != 0
                emitEffectiveStatus()
            }
        case "eof-reached":
            if prop.format == MPV_FORMAT_FLAG,
               let val = prop.data?.assumingMemoryBound(to: Int32.self).pointee,
               val != 0 {
                callbacks.onStatus(tok, .ended)
                callbacks.onEnded(tok)
            }
        case "video-bitrate":
            if prop.format == MPV_FORMAT_DOUBLE,
               let val = prop.data?.assumingMemoryBound(to: Double.self).pointee,
               val.isFinite, val > 0 {
                lastObservedBitrateKbps = val / 1000.0
                callbacks.onStats(tok, lastObservedBitrateKbps, lastDroppedFrames)
            }
        case "frame-drop-count":
            if prop.format == MPV_FORMAT_INT64,
               let val = prop.data?.assumingMemoryBound(to: Int64.self).pointee {
                lastDroppedFrames = Int(max(0, val))
                callbacks.onStats(tok, lastObservedBitrateKbps, lastDroppedFrames)
            }
        case "cache-speed":
            let rate = prop.format == MPV_FORMAT_INT64 ? prop.data?.assumingMemoryBound(to: Int64.self).pointee : nil
            callbacks.onReadRate(tok, rate.map { max(0, $0) })
        case "track-list/count", "aid", "sid":
            publishTrackList(from: mpv)
        default:
            break
        }
    }

    private func emitEffectiveStatus() {
        let tok = activeLoadToken
        guard isLoadedFlag, tok != 0 else { return }
        if isBufferingFlag {
            callbacks.onStatus(tok, .buffering)
        } else if isPausedFlag {
            callbacks.onStatus(tok, .paused)
        } else {
            callbacks.onStatus(tok, .playing)
        }
    }

    private func publishTrackList(from mpv: OpaquePointer) {
        let tok = activeLoadToken
        let count = Int(getInt64(mpv, "track-list/count") ?? 0)
        guard count > 0 else {
            callbacks.onTracks(tok, [], [])
            return
        }
        var audios: [MediaTrackOption] = []
        var subs: [MediaTrackOption] = []

        for idx in 0..<count {
            guard let type = getString(mpv, "track-list/\(idx)/type"),
                  let idNum = getInt64(mpv, "track-list/\(idx)/id") else {
                continue
            }
            let trackID = String(idNum)
            let lang = getString(mpv, "track-list/\(idx)/lang")
            let title = getString(mpv, "track-list/\(idx)/title")
            let codec = getString(mpv, "track-list/\(idx)/codec")
            let selected = getFlag(mpv, "track-list/\(idx)/selected")

            let labelParts = [title, lang, codec].compactMap { part -> String? in
                guard let part, !part.isEmpty else { return nil }
                return part
            }
            let displayName = labelParts.isEmpty ? "轨道 #\(trackID)" : labelParts.joined(separator: " · ")
            let option = MediaTrackOption(
                id: trackID,
                displayName: displayName,
                languageCode: lang,
                isSelected: selected
            )
            if type == "audio" {
                audios.append(option)
            } else if type == "sub" {
                subs.append(option)
            }
        }
        callbacks.onTracks(tok, audios, subs)
    }

    private func loadEntryID(_ result: mpv_node) -> Int64? {
        guard result.format == MPV_FORMAT_NODE_MAP, let list = result.u.list?.pointee,
              let keys = list.keys, let values = list.values else { return nil }
        for index in 0..<Int(list.num) {
            if let key = keys[index], String(cString: key) == "playlist_entry_id",
               values[index].format == MPV_FORMAT_INT64 {
                return values[index].u.int64
            }
        }
        return nil
    }

    @discardableResult
    private func runCommand(_ mpv: OpaquePointer, _ args: [String], result: UnsafeMutablePointer<mpv_node>? = nil) -> Int32 {
        var cargs: [UnsafePointer<CChar>?] = args.map { UnsafePointer<CChar>(strdup($0)) }
        cargs.append(nil)
        defer {
            for ptr in cargs {
                if let ptr { free(UnsafeMutablePointer(mutating: ptr)) }
            }
        }
        if let result { return mpv_command_ret(mpv, &cargs, result) }
        return mpv_command(mpv, &cargs)
    }

    private func setFlag(_ mpv: OpaquePointer, _ name: String, _ flag: Bool) {
        var value: Int32 = flag ? 1 : 0
        mpv_set_property(mpv, name, MPV_FORMAT_FLAG, &value)
    }

    private func setDouble(_ mpv: OpaquePointer, _ name: String, _ value: Double) {
        var mutable = value
        mpv_set_property(mpv, name, MPV_FORMAT_DOUBLE, &mutable)
    }

    private func getFlag(_ mpv: OpaquePointer, _ name: String) -> Bool {
        var value: Int32 = 0
        guard mpv_get_property(mpv, name, MPV_FORMAT_FLAG, &value) >= 0 else { return false }
        return value != 0
    }

    private func getDouble(_ mpv: OpaquePointer, _ name: String) -> Double? {
        var value: Double = 0
        guard mpv_get_property(mpv, name, MPV_FORMAT_DOUBLE, &value) >= 0 else { return nil }
        return value
    }

    private func getInt64(_ mpv: OpaquePointer, _ name: String) -> Int64? {
        var value: Int64 = 0
        guard mpv_get_property(mpv, name, MPV_FORMAT_INT64, &value) >= 0 else { return nil }
        return value
    }

    private func getString(_ mpv: OpaquePointer, _ name: String) -> String? {
        guard let cstr = mpv_get_property_string(mpv, name) else { return nil }
        defer { mpv_free(cstr) }
        return String(cString: cstr)
    }

    private static func configureAudioSession() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .moviePlayback)
        try? session.setActive(true)
    }
}

/// UIKit Metal surface backed directly by `AniMPVMetalLayer` for `MPVPlayerCore`.
@MainActor
public final class MPVPlayerSurfaceView: UIView {
    public override class var layerClass: AnyClass { AniMPVMetalLayer.self }
    private var metalLayer: AniMPVMetalLayer { layer as! AniMPVMetalLayer }
    private let core: MPVPlayerCore
    private var lastDrawableSize: CGSize = .zero
    private var pendingResizeTask: Task<Void, Never>?
    private nonisolated(unsafe) var observers: [NSObjectProtocol] = []

    public init(core: MPVPlayerCore) {
        self.core = core
        super.init(frame: .zero)
        backgroundColor = .black
        isOpaque = true
        autoresizingMask = [.flexibleWidth, .flexibleHeight]

        let initialScale = UIScreen.main.nativeScale
        contentScaleFactor = initialScale
        metalLayer.pixelFormat = .bgra8Unorm
        metalLayer.framebufferOnly = true
        metalLayer.backgroundColor = UIColor.black.cgColor
        metalLayer.contentsScale = initialScale
        metalLayer.contentsGravity = .resizeAspect

        core.attach(metalLayer: metalLayer)

        let center = NotificationCenter.default
        let mpvCore = core
        observers.append(center.addObserver(
            forName: UIApplication.didEnterBackgroundNotification,
            object: nil,
            queue: .main
        ) { [weak mpvCore] _ in
            mpvCore?.handleEnterBackground()
        })
        observers.append(center.addObserver(
            forName: UIApplication.willEnterForegroundNotification,
            object: nil,
            queue: .main
        ) { [weak mpvCore] _ in
            mpvCore?.handleEnterForeground()
        })
        observers.append(center.addObserver(
            forName: UIApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.syncDrawableSize()
            }
        })
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    public override func didMoveToWindow() {
        super.didMoveToWindow()
        syncDrawableSize()
    }

    public override func layoutSubviews() {
        super.layoutSubviews()
        syncDrawableSize()
    }

    public func syncDrawableSize() {
        guard UIApplication.shared.applicationState != .background else { return }
        let scale = window?.screen.nativeScale ?? traitCollection.displayScale
        guard scale > 0, bounds.width > 1, bounds.height > 1 else { return }
        contentScaleFactor = scale

        let targetSize = CGSize(
            width: (bounds.width * scale).rounded(),
            height: (bounds.height * scale).rounded()
        )

        // First valid layout: apply immediately before the first Vulkan swapchain is created.
        if lastDrawableSize == .zero {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            metalLayer.contentsScale = scale
            metalLayer.drawableSize = targetSize
            CATransaction.commit()
            lastDrawableSize = targetSize
            return
        }

        let deltaW = abs(targetSize.width - lastDrawableSize.width)
        let deltaH = abs(targetSize.height - lastDrawableSize.height)
        guard deltaW > 2 || deltaH > 2 else { return }

        // Debounce until rotation layout settles, keeping contentsGravity=.resizeAspect smooth mid-animation,
        // then update drawableSize and recreate the MoltenVK swapchain at full target resolution.
        pendingResizeTask?.cancel()
        pendingResizeTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(160))
            guard let self, !Task.isCancelled, UIApplication.shared.applicationState != .background else { return }
            let finalScale = self.window?.screen.nativeScale ?? self.traitCollection.displayScale
            guard finalScale > 0, self.bounds.width > 1, self.bounds.height > 1 else { return }
            let finalSize = CGSize(
                width: (self.bounds.width * finalScale).rounded(),
                height: (self.bounds.height * finalScale).rounded()
            )
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            self.metalLayer.contentsScale = finalScale
            self.metalLayer.drawableSize = finalSize
            CATransaction.commit()
            self.lastDrawableSize = finalSize
            self.core.recreateVideoOutputForResize()
        }
    }

    public func detach() {
        pendingResizeTask?.cancel()
        pendingResizeTask = nil
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
        }
        observers.removeAll()
    }

    deinit {
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
        }
    }
}
#endif
