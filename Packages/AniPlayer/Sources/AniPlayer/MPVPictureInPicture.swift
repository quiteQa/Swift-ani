#if canImport(Libmpv) && canImport(UIKit)
import AVFoundation
import AVKit
import CoreVideo
import Foundation
import Libmpv
import Observation
import SwiftUI
import UIKit

/// The renderer publishes an unlocked pixel buffer and retains no writable access to it.
struct MPVPictureInPictureFrame: @unchecked Sendable {
    let image: CVPixelBuffer
}

/// Runs libmpv's software render API on a serial queue so the sample-buffer output
/// can continue independently of the onscreen Metal drawable.
final class MPVPictureInPictureRenderer: @unchecked Sendable {
    private let queue = DispatchQueue(label: "org.animeko.mpv.pip.render", qos: .userInitiated)
    private let pool: CVPixelBufferPool
    private let width: Int
    private let height: Int
    private let onFrame: @Sendable (MPVPictureInPictureFrame) -> Void
    private var context: OpaquePointer?
    private var timer: DispatchSourceTimer?

    init?(
        core: OpaquePointer, sourceWidth: Int, sourceHeight: Int,
        onFrame: @escaping @Sendable (MPVPictureInPictureFrame) -> Void
    ) {
        let scale = min(1, 854.0 / Double(max(sourceWidth, sourceHeight)))
        let width = max(2, Int(Double(sourceWidth) * scale) & ~1)
        let height = max(2, Int(Double(sourceHeight) * scale) & ~1)
        self.width = width
        self.height = height
        self.onFrame = onFrame

        let attributes: [String: Any] = [
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferBytesPerRowAlignmentKey as String: 64,
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
        ]
        var pool: CVPixelBufferPool?
        guard CVPixelBufferPoolCreate(nil, nil, attributes as CFDictionary, &pool) == kCVReturnSuccess,
              let pool else { return nil }
        self.pool = pool

        var created: OpaquePointer?
        let result = "sw".withCString { api in
            var params = [
                mpv_render_param(type: MPV_RENDER_PARAM_API_TYPE, data: UnsafeMutableRawPointer(mutating: api)),
                mpv_render_param(type: MPV_RENDER_PARAM_INVALID, data: nil),
            ]
            return mpv_render_context_create(&created, core, &params)
        }
        guard result >= 0, let created else { return nil }
        self.context = created
    }

    func start() {
        queue.async { [weak self] in
            guard let self, self.context != nil, self.timer == nil else { return }
            let timer = DispatchSource.makeTimerSource(queue: self.queue)
            timer.schedule(deadline: .now(), repeating: .milliseconds(33), leeway: .milliseconds(3))
            timer.setEventHandler { [weak self] in self?.renderFrame() }
            self.timer = timer
            timer.resume()
        }
    }

    func stopDrawing() {
        queue.sync {
            timer?.cancel()
            timer = nil
        }
    }

    /// Call after the core has detached the libmpv video output.
    func freeContext() {
        queue.sync {
            if let context {
                mpv_render_context_free(context)
                self.context = nil
            }
        }
    }

    private func renderFrame() {
        guard let context,
              mpv_render_context_update(context) & UInt64(MPV_RENDER_UPDATE_FRAME.rawValue) != 0 else { return }
        let allocationLimit = [kCVPixelBufferPoolAllocationThresholdKey as String: 4] as CFDictionary
        var image: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBufferWithAuxAttributes(nil, pool, allocationLimit, &image) == kCVReturnSuccess,
              let image else {
            dropFrame(context)
            return
        }
        guard CVPixelBufferLockBaseAddress(image, []) == kCVReturnSuccess else {
            dropFrame(context)
            return
        }
        let rendered = draw(into: image, context: context)
        CVPixelBufferUnlockBaseAddress(image, [])
        if rendered { onFrame(MPVPictureInPictureFrame(image: image)) }
    }

    private func dropFrame(_ context: OpaquePointer) {
        var skip: Int32 = 1
        var block: Int32 = 0
        withUnsafeMutablePointer(to: &skip) { skipPtr in
            withUnsafeMutablePointer(to: &block) { blockPtr in
                var params = [
                    mpv_render_param(type: MPV_RENDER_PARAM_SKIP_RENDERING, data: UnsafeMutableRawPointer(skipPtr)),
                    mpv_render_param(type: MPV_RENDER_PARAM_BLOCK_FOR_TARGET_TIME, data: UnsafeMutableRawPointer(blockPtr)),
                    mpv_render_param(type: MPV_RENDER_PARAM_INVALID, data: nil),
                ]
                _ = mpv_render_context_render(context, &params)
            }
        }
    }

    private func draw(into image: CVPixelBuffer, context: OpaquePointer) -> Bool {
        guard let base = CVPixelBufferGetBaseAddress(image) else { return false }
        let rowBytes = CVPixelBufferGetBytesPerRow(image)
        var dimensions = [Int32(width), Int32(height)]
        var stride = rowBytes
        var block: Int32 = 0
        let status = dimensions.withUnsafeMutableBufferPointer { size in
            withUnsafeMutablePointer(to: &stride) { stridePtr in
                withUnsafeMutablePointer(to: &block) { blockPtr in
                    "bgr0".withCString { format in
                        var params = [
                            mpv_render_param(type: MPV_RENDER_PARAM_SW_SIZE, data: UnsafeMutableRawPointer(size.baseAddress)),
                            mpv_render_param(type: MPV_RENDER_PARAM_SW_FORMAT, data: UnsafeMutableRawPointer(mutating: format)),
                            mpv_render_param(type: MPV_RENDER_PARAM_SW_STRIDE, data: UnsafeMutableRawPointer(stridePtr)),
                            mpv_render_param(type: MPV_RENDER_PARAM_SW_POINTER, data: base),
                            mpv_render_param(type: MPV_RENDER_PARAM_BLOCK_FOR_TARGET_TIME, data: UnsafeMutableRawPointer(blockPtr)),
                            mpv_render_param(type: MPV_RENDER_PARAM_INVALID, data: nil),
                        ]
                        return mpv_render_context_render(context, &params)
                    }
                }
            }
        }
        guard status >= 0 else { return false }
        // The software renderer leaves the fourth byte undefined. Display BGRA as opaque video.
        for row in 0..<height {
            let pixels = base.advanced(by: row * rowBytes).assumingMemoryBound(to: UInt32.self)
            for col in 0..<width { pixels[col] |= 0xFF000000 }
        }
        return true
    }
}

@MainActor
@Observable
final class MPVPictureInPictureCoordinator: NSObject, AVPictureInPictureControllerDelegate, AVPictureInPictureSampleBufferPlaybackDelegate {
    /// AVKit can request synchronous playback information from outside the main actor.
    private final class PlaybackSnapshot: @unchecked Sendable {
        private let lock = NSLock()
        private var state = (paused: true, duration: 0.0)

        func set(paused: Bool, duration: Double) {
            lock.withLock { state = (paused, duration) }
        }

        func read() -> (paused: Bool, duration: Double) {
            lock.withLock { state }
        }
    }

    @ObservationIgnored private nonisolated let playbackSnapshot = PlaybackSnapshot()

    @ObservationIgnored let layer = AVSampleBufferDisplayLayer()
    @ObservationIgnored private weak var player: AniPlayerController?
    @ObservationIgnored private let core: MPVPlayerCore
    @ObservationIgnored private var controller: AVPictureInPictureController?
    @ObservationIgnored private var preparation: Task<Void, Never>?
    @ObservationIgnored private var receivedFrame = false
    @ObservationIgnored private var descriptionCache: CMVideoFormatDescription?
    @ObservationIgnored private var timebase: CMTimebase?
    private(set) var session: UUID?

    init(player: AniPlayerController, core: MPVPlayerCore) {
        self.player = player
        self.core = core
        super.init()
        layer.videoGravity = .resizeAspect
        layer.backgroundColor = UIColor.black.cgColor
        var base: CMTimebase?
        if CMTimebaseCreateWithSourceClock(allocator: kCFAllocatorDefault, sourceClock: CMClockGetHostTimeClock(), timebaseOut: &base) == noErr {
            timebase = base
            layer.controlTimebase = base
        }
    }

    func start(loadToken: UInt64) {
        guard session == nil else { return }
        let source = AVPictureInPictureController.ContentSource(sampleBufferDisplayLayer: layer, playbackDelegate: self)
        let controller = AVPictureInPictureController(contentSource: source)
        let id = UUID()
        self.controller = controller
        controller.delegate = self
        session = id
        receivedFrame = false
        alignClock(force: true)
        playbackStateChanged()

        preparation = Task { @MainActor [weak self, core] in
            let started = await core.startPictureInPictureRendering(session: id, loadToken: loadToken) { [weak self] frame in
                Task { @MainActor [weak self] in self?.enqueue(frame, session: id) }
            }
            guard let self, self.session == id, !Task.isCancelled else {
                core.endPictureInPictureRendering(session: id)
                return
            }
            guard started else {
                self.finish(failure: .renderUnavailable)
                return
            }
            let clock = ContinuousClock()
            let deadline = clock.now.advanced(by: .seconds(5))
            while clock.now < deadline, !Task.isCancelled {
                if self.receivedFrame, self.layer.superlayer != nil, controller.isPictureInPicturePossible {
                    controller.invalidatePlaybackState()
                    controller.startPictureInPicture()
                    // The delegate owns the transition once AVKit starts it.
                    try? await Task.sleep(for: .seconds(5))
                    if !Task.isCancelled, self.session == id, !controller.isPictureInPictureActive {
                        self.finish(failure: .unavailable)
                    }
                    return
                }
                try? await Task.sleep(for: .milliseconds(50))
            }
            if !Task.isCancelled, self.session == id {
                self.finish(failure: .unavailable)
            }
        }
    }

    func stop() {
        if controller?.isPictureInPictureActive == true {
            controller?.stopPictureInPicture()
        } else {
            finish()
        }
    }

    func invalidate() {
        controller?.stopPictureInPicture()
        finish()
    }

    func playbackStateChanged() {
        playbackSnapshot.set(paused: !(player?.isPlaying ?? false), duration: player?.durationSeconds ?? 0)
        alignClock()
        controller?.invalidatePlaybackState()
    }

    func seeked() {
        layer.sampleBufferRenderer.flush()
        alignClock(force: true)
        controller?.invalidatePlaybackState()
    }

    private func finish(failure: PlayerPictureInPictureFailure? = nil) {
        guard let id = session else { return }
        preparation?.cancel()
        preparation = nil
        controller?.delegate = nil
        controller = nil
        session = nil
        descriptionCache = nil
        layer.sampleBufferRenderer.flush(removingDisplayedImage: true, completionHandler: nil)
        core.endPictureInPictureRendering(session: id)
        if let failure { player?.reportPictureInPictureFailure(failure) }
    }

    private func alignClock(force: Bool = false) {
        guard let timebase, let player else { return }
        let seconds = player.currentTimeSeconds
        let rate: Double = player.isPlaying ? Double(player.playbackSpeed) : 0
        if force || abs(CMTimebaseGetTime(timebase).seconds - seconds) > 0.45 {
            CMTimebaseSetTime(timebase, time: CMTime(seconds: seconds, preferredTimescale: 600))
        }
        if CMTimebaseGetRate(timebase) != rate { CMTimebaseSetRate(timebase, rate: rate) }
    }

    private func enqueue(_ frame: MPVPictureInPictureFrame, session: UUID) {
        guard self.session == session, let player else { return }
        let renderer = layer.sampleBufferRenderer
        if renderer.requiresFlushToResumeDecoding { renderer.flush() }
        guard renderer.isReadyForMoreMediaData else { return }

        if descriptionCache == nil {
            CMVideoFormatDescriptionCreateForImageBuffer(
                allocator: kCFAllocatorDefault, imageBuffer: frame.image, formatDescriptionOut: &descriptionCache
            )
        }
        guard let descriptionCache else { return }
        var timing = CMSampleTimingInfo(
            duration: .invalid,
            presentationTimeStamp: CMTime(seconds: player.currentTimeSeconds, preferredTimescale: 600),
            decodeTimeStamp: .invalid
        )
        var sample: CMSampleBuffer?
        guard CMSampleBufferCreateReadyWithImageBuffer(
            allocator: kCFAllocatorDefault, imageBuffer: frame.image, formatDescription: descriptionCache,
            sampleTiming: &timing, sampleBufferOut: &sample
        ) == noErr, let sample else { return }

        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true),
           let record = CFArrayGetValueAtIndex(attachments, 0) {
            let dictionary = Unmanaged<CFMutableDictionary>.fromOpaque(record).takeUnretainedValue()
            CFDictionarySetValue(dictionary, Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
                                 Unmanaged.passUnretained(kCFBooleanTrue).toOpaque())
        }
        alignClock()
        renderer.enqueue(sample)
        receivedFrame = true
    }

    nonisolated func pictureInPictureControllerDidStartPictureInPicture(_ controller: AVPictureInPictureController) {
        let identity = ObjectIdentifier(controller)
        Task { @MainActor [weak self] in
            guard let self, self.isCurrentController(identity) else { return }
            self.preparation?.cancel()
            self.preparation = nil
            self.playbackStateChanged()
        }
    }

    nonisolated func pictureInPictureControllerDidStopPictureInPicture(_ controller: AVPictureInPictureController) {
        let identity = ObjectIdentifier(controller)
        Task { @MainActor [weak self] in
            guard let self, self.isCurrentController(identity) else { return }
            self.finish()
        }
    }

    nonisolated func pictureInPictureController(
        _ controller: AVPictureInPictureController, failedToStartPictureInPictureWithError error: any Error
    ) {
        let identity = ObjectIdentifier(controller)
        let description = error.localizedDescription
        Task { @MainActor [weak self] in
            guard let self, self.isCurrentController(identity) else { return }
            self.finish(failure: .system(description))
        }
    }

    nonisolated func pictureInPictureController(
        _ controller: AVPictureInPictureController,
        restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completion: @escaping @Sendable (Bool) -> Void
    ) {
        let identity = ObjectIdentifier(controller)
        Task { @MainActor [weak self] in
            guard let self, self.isCurrentController(identity) else { completion(false); return }
            completion(self.layer.superlayer != nil)
        }
    }

    nonisolated func pictureInPictureController(_ controller: AVPictureInPictureController, setPlaying playing: Bool) {
        let identity = ObjectIdentifier(controller)
        Task { @MainActor [weak self] in
            guard let self, self.isCurrentController(identity) else { return }
            if playing { self.player?.play() } else { self.player?.pause() }
            self.playbackStateChanged()
        }
    }

    nonisolated func pictureInPictureControllerIsPlaybackPaused(_ controller: AVPictureInPictureController) -> Bool {
        playbackSnapshot.read().paused
    }

    nonisolated func pictureInPictureControllerTimeRangeForPlayback(_ controller: AVPictureInPictureController) -> CMTimeRange {
        let duration = playbackSnapshot.read().duration
        if duration.isFinite, duration > 0 {
            return CMTimeRange(start: .zero, duration: CMTime(seconds: duration, preferredTimescale: 600))
        }
        return CMTimeRange(start: .negativeInfinity, duration: .positiveInfinity)
    }

    nonisolated func pictureInPictureController(
        _ controller: AVPictureInPictureController, didTransitionToRenderSize size: CMVideoDimensions
    ) {}

    nonisolated func pictureInPictureController(
        _ controller: AVPictureInPictureController, skipByInterval interval: CMTime,
        completion: @escaping @Sendable () -> Void
    ) {
        let identity = ObjectIdentifier(controller)
        let seconds = interval.seconds
        Task { @MainActor [weak self] in
            defer { completion() }
            guard let self, self.isCurrentController(identity), seconds.isFinite else { return }
            self.player?.seekBy(deltaSeconds: seconds)
        }
    }

    private func isCurrentController(_ identity: ObjectIdentifier) -> Bool {
        controller.map(ObjectIdentifier.init) == identity
    }

}

struct MPVPictureInPictureSurface: UIViewRepresentable {
    let displayLayer: AVSampleBufferDisplayLayer

    func makeUIView(context: Context) -> SurfaceView {
        SurfaceView(displayLayer: displayLayer)
    }

    func updateUIView(_ view: SurfaceView, context: Context) {}

    final class SurfaceView: UIView {
        private let displayLayer: AVSampleBufferDisplayLayer

        init(displayLayer: AVSampleBufferDisplayLayer) {
            self.displayLayer = displayLayer
            super.init(frame: .zero)
            backgroundColor = .black
            isUserInteractionEnabled = false
            layer.addSublayer(displayLayer)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("Programmatic view") }

        override func layoutSubviews() {
            super.layoutSubviews()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            displayLayer.frame = bounds
            CATransaction.commit()
        }
    }
}
#endif
