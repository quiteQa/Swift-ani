import AVFoundation
import AVKit
import CoreGraphics
import Foundation
#if canImport(MediaPlayer)
import MediaPlayer
#endif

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

/// Pure Swift AVPlayer controller supporting custom HTTP headers, Metal enhancement mode,
/// audio/subtitle selection, PiP, native frame screenshots, and access-log telemetry.
@MainActor
@Observable
public final class AniPlayerController {
    public let player: AVPlayer
    public private(set) var status: PlaybackStatus = .idle
    public private(set) var currentTimeSeconds: Double = 0
    public private(set) var durationSeconds: Double = 0
    public private(set) var bufferedSeconds: Double = 0
    public private(set) var audioTracks: [MediaTrackOption] = []
    public private(set) var subtitleTracks: [MediaTrackOption] = []
    public private(set) var stats = PlayerRuntimeStats()
    public private(set) var isPictureInPictureSupported: Bool = AVPictureInPictureController.isPictureInPictureSupported()

    public var playbackSpeed: Float = 1.0 {
        didSet {
            if isPlaying {
                player.rate = playbackSpeed
            }
        }
    }
    public var aspectMode: Int = 0 // 0=fit, 1=stretch, 2=crop
    public var enhancementMode: Int = 0 // 0=off, 1=performance, 2=quality
    public var isMuted: Bool = false {
        didSet { player.isMuted = isMuted }
    }

    public var onPlaybackEnded: (@MainActor () -> Void)?
    public var onPlaybackError: (@MainActor (String) -> Void)?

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

    public init(player: AVPlayer = AVPlayer()) {
        self.player = player
        self.player.automaticallyWaitsToMinimizeStalling = true
        installObservers()
    }

    deinit {
        if let token = timeObserverToken {
            player.removeTimeObserver(token)
        }
        itemStatusObservation?.invalidate()
        timeControlObservation?.invalidate()
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
        }
    }

    public func load(
        url: URL,
        headers: [String: String] = [:],
        resumeAtSeconds: Double? = nil,
        autoPlay: Bool = true
    ) {
        status = .loading
        currentTimeSeconds = 0
        durationSeconds = 0
        bufferedSeconds = 0

        let asset: AVURLAsset
        if headers.isEmpty {
            asset = AVURLAsset(url: url)
        } else {
            asset = AVURLAsset(url: url, options: ["AVURLAssetHTTPHeaderFieldsKey": headers])
        }
        let item = AVPlayerItem(asset: asset)
        item.preferredForwardBufferDuration = 30

        observePlayerItem(item, resumeAtSeconds: resumeAtSeconds, autoPlay: autoPlay)
        player.replaceCurrentItem(with: item)
    }

    public func play() {
        player.playImmediately(atRate: playbackSpeed)
        status = .playing
        refreshNowPlayingInfo()
    }

    public func pause() {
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
        let cmTime = CMTime(seconds: clamped, preferredTimescale: 600)
        player.seek(to: cmTime, toleranceBefore: .zero, toleranceAfter: .zero)
        currentTimeSeconds = clamped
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
        player.volume = min(1, max(0, level))
    }

    /// Captures the current playback video frame natively using `AVAssetImageGenerator`.
    public func captureCurrentFrame() async throws -> CGImage {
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

    /// Attaches an `AVPictureInPictureController` to an `AVPlayerLayer` when supported.
    public func attachPictureInPicture(to playerLayer: AVPlayerLayer) {
        guard AVPictureInPictureController.isPictureInPictureSupported() else { return }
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

    private func installRemoteCommandsIfNeeded() {
        #if canImport(MediaPlayer)
        guard !remoteCommandsInstalled else { return }
        remoteCommandsInstalled = true
        let center = MPRemoteCommandCenter.shared()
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

    public func stop() {
        player.pause()
        player.replaceCurrentItem(with: nil)
        status = .idle
        clearNowPlayingMetadata()
    }

    private func installObservers() {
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

    private func observePlayerItem(_ item: AVPlayerItem, resumeAtSeconds: Double?, autoPlay: Bool) {
        itemStatusObservation?.invalidate()
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
        }

        itemStatusObservation = item.observe(\.status, options: [.new]) { [weak self] observedItem, _ in
            let itemStatus = observedItem.status
            let errorMessage = observedItem.error?.localizedDescription
            Task { @MainActor [weak self] in
                guard let self else { return }
                switch itemStatus {
                case .readyToPlay:
                    if observedItem.duration.isNumeric {
                        self.durationSeconds = max(0, observedItem.duration.seconds)
                    }
                    await self.refreshMediaTracks(for: observedItem)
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
                guard let self else { return }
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
