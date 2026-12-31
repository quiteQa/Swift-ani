#if canImport(UIKit)
import AVFoundation
import MetalKit
import SwiftUI
import UIKit

/// AVPlayer owns decoding, audio and the native picture-in-picture layer.
/// The Metal overlay processes SDR video frames only while enhancement is enabled.
@MainActor
public final class EnhancedPlayerView: UIView {
    override public class var layerClass: AnyClass { AVPlayerLayer.self }
    public var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    private let player: AVPlayer
    private nonisolated(unsafe) var itemObservation: NSKeyValueObservation?
    private nonisolated(unsafe) var notifications: [NSObjectProtocol] = []
    private var item: AVPlayerItem?
    private var output: AVPlayerItemVideoOutput?
    private var itemTask: Task<Void, Never>?
    private var itemGeneration = 0
    private var subtitleGroup: AVMediaSelectionGroup?
    private var renderer: RawMetalRenderer?
    private var metalView: MTKView?
    private var mode = 0
    private var aspect = 0
    private var request = 0
    private var closed = false
    private var preparedRenderers: [Int: RawMetalRenderer] = [:]
    private var preparingModes: Set<Int> = []
    private let onUnavailable: @MainActor @Sendable () -> Void
    private let preparationQueue = DispatchQueue(label: "org.animeko.enhancement.prepare", qos: .userInitiated)

    public init(player: AVPlayer, onUnavailable: @escaping @MainActor @Sendable () -> Void) {
        self.player = player
        self.onUnavailable = onUnavailable
        super.init(frame: .zero)
        backgroundColor = .black
        playerLayer.player = player
        itemObservation = player.observe(\.currentItem, options: [.initial, .new]) { [weak self] _, _ in
            Task { @MainActor [weak self] in
                self?.attachItem()
            }
        }
        let center = NotificationCenter.default
        notifications.append(center.addObserver(forName: AVPlayerItem.mediaSelectionDidChangeNotification, object: nil, queue: .main) { [weak self] notification in
            let changedItem = notification.object as? AVPlayerItem
            Task { @MainActor [weak self] in
                guard let self, let changedItem, changedItem === self.item else { return }
                self.checkSubtitles()
            }
        })
        notifications.append(center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.metalView?.isPaused = true
            }
        })
        notifications.append(center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.metalView?.isPaused = self.mode == 0
            }
        })
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override public func layoutSubviews() {
        super.layoutSubviews()
        metalView?.contentScaleFactor = window?.screen.scale ?? traitCollection.displayScale
        metalView?.frame = bounds
    }

    private func detachItem() {
        itemGeneration += 1
        itemTask?.cancel()
        itemTask = nil
        subtitleGroup = nil
        // Removing the surface also removes its last presented drawable.
        metalView?.isPaused = true
        metalView?.delegate = nil
        metalView?.removeFromSuperview()
        metalView = nil
        if let output, let item { item.remove(output) }
        output = nil
        item = nil
        renderer?.output = nil
        renderer?.clearFrame()
    }

    private func attachItem() {
        detachItem()
        guard mode != 0, renderer != nil, let item = player.currentItem else { return }
        self.item = item
        let generation = itemGeneration
        itemTask = Task { @MainActor [weak self] in
            do {
                let group = try await item.asset.loadMediaSelectionGroup(for: .legible)
                let tracks = try await item.asset.loadTracks(withMediaType: .video)
                let transform = try await tracks.first?.load(.preferredTransform) ?? .identity
                guard let self, !Task.isCancelled, self.itemGeneration == generation, self.item === item else { return }
                self.subtitleGroup = group
                guard !self.checkSubtitles() else { return }
                self.renderer?.presentationTransform = transform
                self.connectOutput(item)
            } catch {
                guard let self, !Task.isCancelled, self.itemGeneration == generation else { return }
                self.fallback(error.localizedDescription)
            }
        }
    }

    @discardableResult
    private func checkSubtitles() -> Bool {
        guard let item, let group = subtitleGroup,
              item.currentMediaSelection.selectedMediaOption(in: group) != nil else { return false }
        fallback("Selected subtitle track requires native rendering")
        return true
    }

    private func connectOutput(_ item: AVPlayerItem) {
        let output = AVPlayerItemVideoOutput(pixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferMetalCompatibilityKey as String: true,
        ])
        // Native rendering remains available for AVPlayerLayer picture-in-picture.
        output.suppressesPlayerRendering = false
        item.add(output)
        self.item = item
        self.output = output
        renderer?.output = output
        createSurface()
    }

    public func update(mode: Int, aspect: Int) {
        guard !closed else { return }
        self.aspect = aspect
        playerLayer.videoGravity = aspect == 1 ? .resize : aspect == 2 ? .resizeAspectFill : .resizeAspect
        renderer?.aspectMode = aspect
        guard self.mode != mode else { return }
        request += 1
        let currentRequest = request
        self.mode = mode
        stopEnhancement()
        guard mode != 0 else { return }
        if let prepared = preparedRenderers[mode] {
            activate(prepared, mode: mode, request: currentRequest)
            return
        }
        guard preparingModes.insert(mode).inserted else { return }
        // Shader compilation does not run in UIKit's update/draw transaction.
        preparationQueue.async { [weak self] in
            let result = Result { () throws -> RawMetalRenderer in
                guard let device = MTLCreateSystemDefaultDevice() else {
                    throw NSError(domain: "Metal unavailable", code: 1)
                }
                return try RawMetalRenderer(device: device, quality: mode == 2)
            }
            Task { @MainActor [weak self] in
                guard let self, !self.closed else { return }
                self.preparingModes.remove(mode)
                switch result {
                case .success(let renderer):
                    self.preparedRenderers[mode] = renderer
                    if self.mode == mode { self.activate(renderer, mode: mode, request: self.request) }
                case .failure(let error):
                    if self.mode == mode { self.fallback(error.localizedDescription) }
                }
            }
        }
    }

    private func activate(_ renderer: RawMetalRenderer, mode: Int, request: Int) {
        self.renderer = renderer
        renderer.failure = nil
        renderer.performanceEnabled = true
        renderer.qualityEnabled = mode == 2
        renderer.aspectMode = aspect
        renderer.onFailure = { [weak self] message in
            guard let self, !self.closed, self.request == request else { return }
            self.fallback(message)
        }
        renderer.onEnhancedFrame = { [weak self] renderedMode in
            guard let self, self.request == request else { return }
            NSLog("Video enhancement mode %d: first enhanced frame completed", renderedMode)
            self.renderer?.onEnhancedFrame = nil
        }
        attachItem()
    }

    private func createSurface() {
        guard let renderer, let device = MTLCreateSystemDefaultDevice() else { return }
        let view = MTKView(frame: bounds, device: device)
        view.framebufferOnly = true
        view.isOpaque = false
        view.backgroundColor = .clear
        view.clearColor = MTLClearColorMake(0, 0, 0, 0)
        view.contentScaleFactor = window?.screen.scale ?? traitCollection.displayScale
        view.preferredFramesPerSecond = 60
        view.delegate = renderer
        view.isUserInteractionEnabled = false
        view.isPaused = UIApplication.shared.applicationState == .background
        metalView = view
        addSubview(view)
    }

    private func stopEnhancement() {
        renderer?.onFailure = nil
        renderer?.onEnhancedFrame = nil
        detachItem()
        renderer = nil
    }

    private func fallback(_ message: String) {
        NSLog("Video enhancement stopped; native playback active: %@", message)
        request += 1
        mode = 0
        stopEnhancement()
        onUnavailable()
    }

    public func close() {
        guard !closed else { return }
        closed = true
        request += 1
        itemObservation?.invalidate()
        itemObservation = nil
        notifications.forEach { NotificationCenter.default.removeObserver($0) }
        notifications.removeAll()
        stopEnhancement()
        preparedRenderers.removeAll()
        playerLayer.player = nil
    }

    deinit {
        itemObservation?.invalidate()
        for observer in notifications {
            NotificationCenter.default.removeObserver(observer)
        }
    }
}

/// SwiftUI wrapper around `EnhancedPlayerView`.
public struct EnhancedPlayerRepresentable: UIViewRepresentable {
    public let player: AVPlayer
    public let enhancementMode: Int
    public let aspectMode: Int
    public let onPlayerLayerReady: (@MainActor @Sendable (AVPlayerLayer) -> Void)?
    public let onUnavailable: @MainActor @Sendable () -> Void

    public init(
        player: AVPlayer,
        enhancementMode: Int = 0,
        aspectMode: Int = 0,
        onPlayerLayerReady: (@MainActor @Sendable (AVPlayerLayer) -> Void)? = nil,
        onUnavailable: @escaping @MainActor @Sendable () -> Void = {}
    ) {
        self.player = player
        self.enhancementMode = enhancementMode
        self.aspectMode = aspectMode
        self.onPlayerLayerReady = onPlayerLayerReady
        self.onUnavailable = onUnavailable
    }

    public func makeUIView(context: Context) -> EnhancedPlayerView {
        let view = EnhancedPlayerView(player: player, onUnavailable: onUnavailable)
        view.update(mode: enhancementMode, aspect: aspectMode)
        onPlayerLayerReady?(view.playerLayer)
        return view
    }

    public func updateUIView(_ uiView: EnhancedPlayerView, context: Context) {
        uiView.update(mode: enhancementMode, aspect: aspectMode)
    }

    public static func dismantleUIView(_ uiView: EnhancedPlayerView, coordinator: ()) {
        uiView.close()
    }
}

#if canImport(Libmpv)
/// SwiftUI wrapper hosting `MPVPlayerSurfaceView` (`libmpv` + MoltenVK Metal layer).
public struct MPVPlayerRepresentable: UIViewRepresentable {
    public let core: MPVPlayerCore

    public init(core: MPVPlayerCore) {
        self.core = core
    }

    public func makeUIView(context: Context) -> MPVPlayerSurfaceView {
        MPVPlayerSurfaceView(core: core)
    }

    public func updateUIView(_ uiView: MPVPlayerSurfaceView, context: Context) {
        uiView.syncDrawableSize()
    }

    public static func dismantleUIView(_ uiView: MPVPlayerSurfaceView, coordinator: ()) {
        uiView.detach()
    }
}
#endif

/// Unified SwiftUI video surface rendering `libmpv` when active, or `EnhancedPlayerView` for `AVPlayer`.
public struct AniVideoSurfaceView: View {
    public let controller: AniPlayerController
    public let onEnhancementUnavailable: @MainActor @Sendable () -> Void

    public init(
        controller: AniPlayerController,
        onEnhancementUnavailable: @escaping @MainActor @Sendable () -> Void = {}
    ) {
        self.controller = controller
        self.onEnhancementUnavailable = onEnhancementUnavailable
    }

    public var body: some View {
        #if canImport(Libmpv)
        if controller.activeEngine == .mpv, let core = controller.mpvCore {
            MPVPlayerRepresentable(core: core)
                .overlay {
                    if let layer = controller.mpvPictureInPictureLayer {
                        MPVPictureInPictureSurface(displayLayer: layer)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
        } else {
            EnhancedPlayerRepresentable(
                player: controller.player,
                enhancementMode: controller.enhancementMode,
                aspectMode: controller.aspectMode,
                onPlayerLayerReady: { layer in
                    controller.attachPictureInPicture(to: layer)
                },
                onUnavailable: onEnhancementUnavailable
            )
        }
        #else
        EnhancedPlayerRepresentable(
            player: controller.player,
            enhancementMode: controller.enhancementMode,
            aspectMode: controller.aspectMode,
            onPlayerLayerReady: { layer in
                controller.attachPictureInPicture(to: layer)
            },
            onUnavailable: onEnhancementUnavailable
        )
        #endif
    }
}
#endif
