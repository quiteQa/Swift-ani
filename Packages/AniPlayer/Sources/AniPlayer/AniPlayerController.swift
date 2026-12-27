import AVFoundation
import AVKit
import CoreGraphics
import Foundation
#if canImport(MediaPlayer)
import MediaPlayer
#endif

public enum PlayerEngineKind: String, Equatable, Sendable {
    case mpv
    case avPlayer

    public var displayName: String {
        switch self {
        case .mpv: "MPV (Metal / VideoToolbox)"
        case .avPlayer: "AVPlayer"
        }
    }
}

public enum PlaybackStatus: Equatable, Sendable {
    case idle
    case loading
    case playing
    case paused
    case buffering
    case ended
    case failed(String)
}

public struct MediaTrackOption: Identifiable, Equatable, Hashable, Sendable {
    public let id: String
    public let displayName: String
    public let languageCode: String?
    public let isSelected: Bool

    public init(id: String, displayName: String, languageCode: String?, isSelected: Bool) {
        self.id = id
        self.displayName = displayName
        self.languageCode = languageCode
        self.isSelected = isSelected
    }
}

public struct PlayerRuntimeStats: Equatable, Sendable {
    public let indicatedBitrateKbps: Double?
    public let observedBitrateKbps: Double?
    public let droppedVideoFrames: Int
    public let transferBytes: Int64
    public let stallCount: Int

    public init(
        indicatedBitrateKbps: Double? = nil,
        observedBitrateKbps: Double? = nil,
        droppedVideoFrames: Int = 0,
        transferBytes: Int64 = 0,
        stallCount: Int = 0
    ) {
        self.indicatedBitrateKbps = indicatedBitrateKbps
        self.observedBitrateKbps = observedBitrateKbps
        self.droppedVideoFrames = droppedVideoFrames
        self.transferBytes = transferBytes
        self.stallCount = stallCount
    }
}

/// Unified in-app playback controller powered by `libmpv` (`MPVKit` + MoltenVK + VideoToolbox + libass)
/// on iOS, with `AVPlayer` fallback on platforms where `Libmpv` is unavailable.
@MainActor
@Observable
public final class AniPlayerController {
    public let activeEngine: PlayerEngineKind
    public let player: AVPlayer
    #if canImport(Libmpv) && canImport(UIKit)
    public let mpvCore: MPVPlayerCore?
    #endif

    public private(set) var status: PlaybackStatus = .idle
    public private(set) var currentTimeSeconds: Double = 0
    public private(set) var durationSeconds: Double = 0
    public private(set) var bufferedSeconds: Double = 0
    public private(set) var audioTracks: [MediaTrackOption] = []
    public private(set) var subtitleTracks: [MediaTrackOption] = []
    public private(set) var stats = PlayerRuntimeStats()
    public private(set) var volume: Float = 1.0

    public var isPictureInPictureSupported: Bool {
        activeEngine == .avPlayer && AVPictureInPictureController.isPictureInPictureSupported()
    }

    public func setBackgroundAudioEnabled(_ enabled: Bool) {
        #if canImport(Libmpv) && canImport(UIKit)
        mpvCore?.setBackgroundAudioEnabled(enabled)
        #endif
    }

    public var playbackSpeed: Float = 1.0 {
        didSet {
            #if canImport(Libmpv) && canImport(UIKit)
            if activeEngine == .mpv {
                mpvCore?.setSpeed(playbackSpeed)
                refreshNowPlayingInfo()
                return
            }
            #endif
            if isPlaying {
                player.rate = playbackSpeed
            }
        }
    }

    public var aspectMode: Int = 0 { // 0=fit, 1=stretch, 2=crop
        didSet {
            #if canImport(Libmpv) && canImport(UIKit)
            if activeEngine == .mpv {
                mpvCore?.setAspectMode(aspectMode)
            }
            #endif
        }
    }

    public var enhancementMode: Int = 0 { // 0=off, 1=performance, 2=quality
        didSet {
            #if canImport(Libmpv) && canImport(UIKit)
            if activeEngine == .mpv {
                mpvCore?.setEnhancementMode(enhancementMode)
            }
            #endif
        }
    }

    public var isMuted: Bool = false {
        didSet {
            #if canImport(Libmpv) && canImport(UIKit)
            if activeEngine == .mpv {
                mpvCore?.setMuted(isMuted)
                return
            }
            #endif
            player.isMuted = isMuted
        }
    }

    public var onPlaybackReady: (@MainActor (_ loadToken: UInt64) -> Void)?
    public var onPlaybackEnded: (@MainActor () -> Void)?
    public var onPlaybackError: (@MainActor (String) -> Void)?
    public var onPlaybackErrorWithToken: (@MainActor (_ loadToken: UInt64, _ message: String) -> Void)?
    public private(set) var currentLoadToken: UInt64 = 0

    public var isPlaying: Bool {
        status == .playing
    }

    public var currentTimeMillis: Int64 {
        Int64(max(0, currentTimeSeconds) * 1000.0)
    }

    public var progressFraction: Double {
        guard durationSeconds > 0 else { return 0 }
        return min(1, max(0, currentTimeSeconds / durationSeconds))
    }

    @ObservationIgnored private nonisolated(unsafe) var timeObserverToken: Any?
    @ObservationIgnored private nonisolated(unsafe) var itemStatusObservation: NSKeyValueObservation?
    @ObservationIgnored private nonisolated(unsafe) var timeControlObservation: NSKeyValueObservation?
    @ObservationIgnored private nonisolated(unsafe) var endObserver: NSObjectProtocol?
    @ObservationIgnored private var pipController: AVPictureInPictureController?
    @ObservationIgnored private var temporaryFastForwardPreviousSpeed: Float?
    @ObservationIgnored private var nowPlayingTitle: String?
    @ObservationIgnored private var nowPlayingSubtitle: String?
    @ObservationIgnored private var remoteCommandsInstalled = false
    @ObservationIgnored private var didNotifyEndForCurrentLoad = false

    public init(player: AVPlayer = AVPlayer(), preferredEngine: PlayerEngineKind? = nil) {
        self.player = player
        self.player.automaticallyWaitsToMinimizeStalling = true

        #if canImport(Libmpv) && canImport(UIKit)
        let resolvedEngine = preferredEngine ?? .mpv
        self.activeEngine = resolvedEngine
        if resolvedEngine == .mpv {
            let core = MPVPlayerCore()
            self.mpvCore = core
            installMPVCallbacks(on: core)
        } else {
            self.mpvCore = nil
            installAVObservers()
        }
        #else
        self.activeEngine = .avPlayer
        installAVObservers()
        #endif
    }

    deinit {
        #if canImport(Libmpv) && canImport(UIKit)
        mpvCore?.shutdown()
        #endif
        if let token = timeObserverToken {
            player.removeTimeObserver(token)
        }
        itemStatusObservation?.invalidate()
        timeControlObservation?.invalidate()
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
        }
    }

    @discardableResult
    public func load(
        url: URL,
        headers: [String: String] = [:],
        resumeAtSeconds: Double? = nil,
        autoPlay: Bool = true
    ) -> UInt64 {
        currentLoadToken &+= 1
        if currentLoadToken == 0 { currentLoadToken = 1 }
        let token = currentLoadToken
        status = .loading
        currentTimeSeconds = 0
        durationSeconds = 0
        bufferedSeconds = 0
        audioTracks = []
        subtitleTracks = []
        didNotifyEndForCurrentLoad = false

        #if canImport(Libmpv) && canImport(UIKit)
        if activeEngine == .mpv, let mpvCore {
            mpvCore.load(loadToken: token, url: url, headers: headers, resumeAtSeconds: resumeAtSeconds, autoPlay: autoPlay)
            return token
        }
        #endif

        let asset: AVURLAsset
        if headers.isEmpty {
            asset = AVURLAsset(url: url)
        } else {
            asset = AVURLAsset(url: url, options: ["AVURLAssetHTTPHeaderFieldsKey": headers])
        }
        let item = AVPlayerItem(asset: asset)
        item.preferredForwardBufferDuration = 30

        observePlayerItem(item, loadToken: token, resumeAtSeconds: resumeAtSeconds, autoPlay: autoPlay)
        player.replaceCurrentItem(with: item)
        return token
    }

    public func play() {
        #if canImport(Libmpv) && canImport(UIKit)
        if activeEngine == .mpv, let mpvCore {
            mpvCore.play()
            status = .playing
            refreshNowPlayingInfo()
            return
        }
        #endif
        player.playImmediately(atRate: playbackSpeed)
        status = .playing
        refreshNowPlayingInfo()
    }

    public func pause() {
        #if canImport(Libmpv) && canImport(UIKit)
        if activeEngine == .mpv, let mpvCore {
            mpvCore.pause()
            status = .paused
            refreshNowPlayingInfo()
            return
        }
        #endif
        player.pause()
        status = .paused
        refreshNowPlayingInfo()
    }

    public func togglePlayPause() {
        if isPlaying {
            pause()
        } else {
            play()
        }
    }

    public func seek(toSeconds targetSeconds: Double) {
        let clamped = max(0, durationSeconds > 0 ? min(targetSeconds, durationSeconds) : targetSeconds)
        currentTimeSeconds = clamped
        #if canImport(Libmpv) && canImport(UIKit)
        if activeEngine == .mpv, let mpvCore {
            didNotifyEndForCurrentLoad = false
            mpvCore.seek(toSeconds: clamped)
            refreshNowPlayingInfo()
            return
        }
        #endif
        let cmTime = CMTime(seconds: clamped, preferredTimescale: 600)
        player.seek(to: cmTime, toleranceBefore: .zero, toleranceAfter: .zero)
        refreshNowPlayingInfo()
    }

    public func seekBy(deltaSeconds: Double) {
        seek(toSeconds: currentTimeSeconds + deltaSeconds)
    }

    public func beginTemporaryFastForward(speed: Float) {
        guard temporaryFastForwardPreviousSpeed == nil else { return }
        temporaryFastForwardPreviousSpeed = playbackSpeed
        playbackSpeed = speed
    }

    public func endTemporaryFastForward() {
        if let previous = temporaryFastForwardPreviousSpeed {
            temporaryFastForwardPreviousSpeed = nil
            playbackSpeed = previous
        }
    }

    public func setVolume(_ level: Float) {
        let clamped = min(1, max(0, level))
        volume = clamped
        #if canImport(Libmpv) && canImport(UIKit)
        if activeEngine == .mpv, let mpvCore {
            mpvCore.setVolume(clamped)
            return
        }
        #endif
        player.volume = clamped
    }

    /// Captures the current playback video frame via `libmpv` or `AVAssetImageGenerator`.
    public func captureCurrentFrame() async throws -> CGImage {
        #if canImport(Libmpv) && canImport(UIKit)
        if activeEngine == .mpv, let mpvCore {
            return try await mpvCore.captureScreenshot()
        }
        #endif
        guard let item = player.currentItem else {
            throw NSError(domain: "AniPlayer.Screenshot", code: 1, userInfo: [NSLocalizedDescriptionKey: "No active player item"])
        }
        let generator = AVAssetImageGenerator(asset: item.asset)
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let (image, _) = try await generator.image(at: player.currentTime())
        return image
    }

    /// Attaches an `AVPictureInPictureController` to an `AVPlayerLayer` when AVPlayer is active.
    public func attachPictureInPicture(to playerLayer: AVPlayerLayer) {
        guard activeEngine == .avPlayer, AVPictureInPictureController.isPictureInPictureSupported() else { return }
        let pip = AVPictureInPictureController(playerLayer: playerLayer)
        #if os(iOS)
        pip?.canStartPictureInPictureAutomaticallyFromInline = true
        #endif
        pipController = pip
    }

    public func startPictureInPicture() {
        if let pipController, pipController.isPictureInPicturePossible {
            pipController.startPictureInPicture()
        }
    }

    public func stopPictureInPicture() {
        if let pipController, pipController.isPictureInPictureActive {
            pipController.stopPictureInPicture()
        }
    }

    public func selectSubtitleTrack(id: String?) async {
        #if canImport(Libmpv) && canImport(UIKit)
        if activeEngine == .mpv, let mpvCore {
            mpvCore.selectSubtitleTrack(id: id)
            return
        }
        #endif
        guard let item = player.currentItem,
              let group = try? await item.asset.loadMediaSelectionGroup(for: .legible) else {
            return
        }
        if let id,
           let option = group.options.first(where: { $0.displayName == id }) {
            item.select(option, in: group)
        } else {
            item.select(nil, in: group)
        }
        await refreshMediaTracks(for: item)
    }

    public func selectAudioTrack(id: String) async {
        #if canImport(Libmpv) && canImport(UIKit)
        if activeEngine == .mpv, let mpvCore {
            mpvCore.selectAudioTrack(id: id)
            return
        }
        #endif
        guard let item = player.currentItem,
              let group = try? await item.asset.loadMediaSelectionGroup(for: .audible),
              let option = group.options.first(where: { $0.displayName == id }) else {
            return
        }
        item.select(option, in: group)
        await refreshMediaTracks(for: item)
    }

    /// Publishes title/episode metadata to iOS Control Center and Lock Screen (`MPNowPlayingInfoCenter`)
    /// and binds remote play/pause/scrubbing commands.
    public func updateNowPlayingMetadata(title: String, subtitle: String?) {
        nowPlayingTitle = title
        nowPlayingSubtitle = subtitle
        installRemoteCommandsIfNeeded()
        refreshNowPlayingInfo()
    }

    public func clearNowPlayingMetadata() {
        nowPlayingTitle = nil
        nowPlayingSubtitle = nil
        #if canImport(MediaPlayer)
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        #endif
    }

    public func stop() {
        currentLoadToken &+= 1
        if currentLoadToken == 0 { currentLoadToken = 1 }
        #if canImport(Libmpv) && canImport(UIKit)
        if activeEngine == .mpv, let mpvCore {
            mpvCore.stop()
            status = .idle
            clearNowPlayingMetadata()
            return
        }
        #endif
        player.pause()
        player.replaceCurrentItem(with: nil)
        status = .idle
        clearNowPlayingMetadata()
    }

    // MARK: - MPV Callback Bridge

    #if canImport(Libmpv) && canImport(UIKit)
    private func installMPVCallbacks(on core: MPVPlayerCore) {
        core.setCallbacks(MPVPlayerCore.Callbacks(
            onStatus: { [weak self] token, newStatus in
                Task { @MainActor [weak self] in
                    guard let self, token == self.currentLoadToken else { return }
                    self.status = newStatus
                    self.refreshNowPlayingInfo()
                }
            },
            onTimePos: { [weak self] token, seconds in
                Task { @MainActor [weak self] in
                    guard let self, token == self.currentLoadToken else { return }
                    self.currentTimeSeconds = seconds
                }
            },
            onDuration: { [weak self] token, duration in
                Task { @MainActor [weak self] in
                    guard let self, token == self.currentLoadToken else { return }
                    self.durationSeconds = duration
                    self.refreshNowPlayingInfo()
                }
            },
            onBuffered: { [weak self] token, buffered in
                Task { @MainActor [weak self] in
                    guard let self, token == self.currentLoadToken else { return }
                    self.bufferedSeconds = buffered
                }
            },
            onTracks: { [weak self] token, audios, subs in
                Task { @MainActor [weak self] in
                    guard let self, token == self.currentLoadToken else { return }
                    self.audioTracks = audios
                    self.subtitleTracks = subs
                }
            },
            onStats: { [weak self] token, bitrateKbps, droppedFrames in
                Task { @MainActor [weak self] in
                    guard let self, token == self.currentLoadToken else { return }
                    self.stats = PlayerRuntimeStats(
                        indicatedBitrateKbps: bitrateKbps,
                        observedBitrateKbps: bitrateKbps,
                        droppedVideoFrames: droppedFrames,
                        transferBytes: self.stats.transferBytes,
                        stallCount: self.stats.stallCount
                    )
                }
            },
            onReady: { [weak self] token in
                Task { @MainActor [weak self] in
                    guard let self, token == self.currentLoadToken else { return }
                    self.onPlaybackReady?(token)
                }
            },
            onEnded: { [weak self] token in
                Task { @MainActor [weak self] in
                    guard let self, token == self.currentLoadToken, !self.didNotifyEndForCurrentLoad else { return }
                    self.didNotifyEndForCurrentLoad = true
                    self.status = .ended
                    self.onPlaybackEnded?()
                }
            },
            onError: { [weak self] token, message in
                Task { @MainActor [weak self] in
                    guard let self, token == self.currentLoadToken else { return }
                    self.status = .failed(message)
                    self.onPlaybackError?(message)
                    self.onPlaybackErrorWithToken?(token, message)
                }
            }
        ))
    }
    #endif

    // MARK: - Remote Commands & Now Playing

    private func installRemoteCommandsIfNeeded() {
        #if canImport(MediaPlayer)
        guard !remoteCommandsInstalled else { return }
        remoteCommandsInstalled = true
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.removeTarget(nil)
        center.pauseCommand.removeTarget(nil)
        center.togglePlayPauseCommand.removeTarget(nil)
        center.changePlaybackPositionCommand.removeTarget(nil)

        center.playCommand.isEnabled = true
        center.pauseCommand.isEnabled = true
        center.togglePlayPauseCommand.isEnabled = true
        center.changePlaybackPositionCommand.isEnabled = true

        center.playCommand.addTarget { [weak self] _ in
            Task { @MainActor [weak self] in self?.play() }
            return .success
        }
        center.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor [weak self] in self?.pause() }
            return .success
        }
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor [weak self] in self?.togglePlayPause() }
            return .success
        }
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let positionEvent = event as? MPChangePlaybackPositionCommandEvent else {
                return .commandFailed
            }
            let target = positionEvent.positionTime
            Task { @MainActor [weak self] in self?.seek(toSeconds: target) }
            return .success
        }
        #endif
    }

    private func refreshNowPlayingInfo() {
        #if canImport(MediaPlayer)
        guard let title = nowPlayingTitle else { return }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: title,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: currentTimeSeconds,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? Double(playbackSpeed) : 0.0,
        ]
        if let subtitle = nowPlayingSubtitle, !subtitle.isEmpty {
            info[MPMediaItemPropertyArtist] = subtitle
        }
        if durationSeconds > 0 {
            info[MPMediaItemPropertyPlaybackDuration] = durationSeconds
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        #endif
    }

    // MARK: - AVPlayer Fallback Observers

    private func installAVObservers() {
        let interval = CMTime(seconds: 0.1, preferredTimescale: 600)
        timeObserverToken = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if time.isNumeric {
                    self.currentTimeSeconds = max(0, time.seconds)
                }
                if let item = self.player.currentItem {
                    if item.duration.isNumeric {
                        self.durationSeconds = max(0, item.duration.seconds)
                    }
                    if let range = item.loadedTimeRanges.first?.timeRangeValue {
                        self.bufferedSeconds = range.start.seconds + range.duration.seconds
                    }
                    self.refreshAccessLogStats(from: item)
                }
            }
        }

        timeControlObservation = player.observe(\.timeControlStatus, options: [.new]) { [weak self] player, _ in
            let controlStatus = player.timeControlStatus
            Task { @MainActor [weak self] in
                guard let self else { return }
                switch controlStatus {
                case .playing:
                    self.status = .playing
                case .waitingToPlayAtSpecifiedRate:
                    if case .failed = self.status { return }
                    self.status = .buffering
                case .paused:
                    if self.status == .playing || self.status == .buffering {
                        self.status = .paused
                    }
                @unknown default:
                    break
                }
            }
        }
    }

    private func observePlayerItem(_ item: AVPlayerItem, loadToken: UInt64, resumeAtSeconds: Double?, autoPlay: Bool) {
        itemStatusObservation?.invalidate()
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
        }

        itemStatusObservation = item.observe(\.status, options: [.new]) { [weak self] observedItem, _ in
            let itemStatus = observedItem.status
            let errorMessage = observedItem.error?.localizedDescription
            Task { @MainActor [weak self] in
                guard let self, loadToken == self.currentLoadToken else { return }
                switch itemStatus {
                case .readyToPlay:
                    if observedItem.duration.isNumeric {
                        self.durationSeconds = max(0, observedItem.duration.seconds)
                    }
                    await self.refreshMediaTracks(for: observedItem)
                    self.onPlaybackReady?(loadToken)
                    if let resumeAtSeconds, resumeAtSeconds > 1 {
                        self.seek(toSeconds: resumeAtSeconds)
                    }
                    if autoPlay {
                        self.play()
                    } else {
                        self.status = .paused
                    }
                case .failed:
                    let msg = errorMessage ?? "Playback failed"
                    self.status = .failed(msg)
                    self.onPlaybackError?(msg)
                    self.onPlaybackErrorWithToken?(loadToken, msg)
                default:
                    break
                }
            }
        }

        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, loadToken == self.currentLoadToken else { return }
                self.status = .ended
                self.onPlaybackEnded?()
            }
        }
    }

    private func refreshMediaTracks(for item: AVPlayerItem) async {
        if let audible = try? await item.asset.loadMediaSelectionGroup(for: .audible) {
            let selected = item.currentMediaSelection.selectedMediaOption(in: audible)
            audioTracks = audible.options.map { option in
                MediaTrackOption(
                    id: option.displayName,
                    displayName: option.displayName,
                    languageCode: option.extendedLanguageTag,
                    isSelected: option == selected
                )
            }
        }
        if let legible = try? await item.asset.loadMediaSelectionGroup(for: .legible) {
            let selected = item.currentMediaSelection.selectedMediaOption(in: legible)
            subtitleTracks = legible.options.map { option in
                MediaTrackOption(
                    id: option.displayName,
                    displayName: option.displayName,
                    languageCode: option.extendedLanguageTag,
                    isSelected: option == selected
                )
            }
        }
    }

    private func refreshAccessLogStats(from item: AVPlayerItem) {
        guard let event = item.accessLog()?.events.last else { return }
        stats = PlayerRuntimeStats(
            indicatedBitrateKbps: event.indicatedBitrate > 0 ? event.indicatedBitrate / 1000 : nil,
            observedBitrateKbps: event.observedBitrate > 0 ? event.observedBitrate / 1000 : nil,
            droppedVideoFrames: event.numberOfDroppedVideoFrames,
            transferBytes: event.numberOfBytesTransferred,
            stallCount: event.numberOfStalls
        )
    }
}
