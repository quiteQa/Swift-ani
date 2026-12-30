import Foundation
import Observation

/// Owns the active request, engine load and playback clock for one playback page.
@MainActor
@Observable
public final class PlaybackSession {
    public enum Mode: String, Sendable {
        case automatic = "auto"
        case manual = "manual"

        public func allowsSourceSwitch(enabled: Bool, manualLock: Bool) -> Bool {
            enabled && (self == .automatic || !manualLock)
        }
    }

    public enum Phase: String, Sendable {
        case idle, resolving, awaitingCaptcha, preparingPlayer, playing, failed, cancelled
    }

    public enum Timeout: Equatable, Sendable {
        case startup, stall
    }

    /// Shared across resolution, player recovery and automatic route changes for a single selection.
    public struct StartupBudget: Sendable {
        public enum Tick: Sendable, Equatable { case pending, finished, expired }
        private var seconds = 35
        public init() {}

        public mutating func tick(phase: Phase, status: PlaybackStatus, active: Bool,
                                  waitingForAlternative: Bool) -> Tick {
            switch phase {
            case .playing, .cancelled, .awaitingCaptcha: return .finished
            case .failed where !waitingForAlternative: return .finished
            default: break
            }
            guard active, status != .paused else { return .pending }
            seconds -= 1
            return seconds <= 0 ? .expired : .pending
        }
    }

    public private(set) var requestID: UInt64 = 0
    public private(set) var mode: Mode = .automatic
    public private(set) var phase: Phase = .idle
    public private(set) var loadToken: UInt64?
    public private(set) var triedMediaIDs: Set<String> = []

    @ObservationIgnored private var resolution: Task<Void, Never>?
    @ObservationIgnored private var prepared = false
    @ObservationIgnored private var recovery: PlaybackRecovery?
    @ObservationIgnored private var deadlineBase: ContinuousClock.Instant?
    @ObservationIgnored private var lastPosition: Double?
    @ObservationIgnored private var steadyAdvance: Double = 0
    @ObservationIgnored public private(set) var resumePosition: Double?

    public init() {}

    public func reset(_ phase: Phase = .idle) {
        invalidateLoad()
        advanceRequest()
        mode = .automatic
        self.phase = phase
        triedMediaIDs.removeAll()
        resumePosition = nil
    }

    /// End the current selection while retaining progress for a manual retry of this episode.
    public func expireSelection() {
        invalidateLoad()
        advanceRequest()
        phase = .failed
    }

    @discardableResult
    public func begin(_ mode: Mode, mediaID: String, resetAttempts: Bool) -> UInt64 {
        invalidateLoad()
        advanceRequest()
        self.mode = mode
        phase = .resolving
        if resetAttempts { triedMediaIDs.removeAll() }
        noteAttempt(mediaID)
        return requestID
    }

    public func noteAttempt(_ mediaID: String) {
        triedMediaIDs.insert(mediaID)
    }

    public func runResolution(_ operation: @escaping @MainActor () async -> Void) {
        cancelResolution()
        resolution = Task { await operation() }
    }

    public func cancelResolution() {
        resolution?.cancel()
        resolution = nil
    }

    public func move(to phase: Phase) {
        self.phase = phase
    }

    public func attachPlayer(token: UInt64, recovery: PlaybackRecovery? = nil, now: ContinuousClock.Instant = .now) {
        loadToken = token
        self.recovery = recovery
        phase = .preparingPlayer
        prepared = false
        deadlineBase = now
        lastPosition = nil
        steadyAdvance = 0
    }

    public func playerPrepared(token: UInt64) {
        guard loadToken == token, phase == .preparingPlayer else { return }
        prepared = true
    }

    public func takeRecovery(token: UInt64, issue: PlaybackIssue, hasAlternative: Bool = false) -> PlaybackRecovery? {
        guard loadToken == token, phase == .preparingPlayer, let recovery else { return nil }
        self.recovery = nil
        if issue == .timeout && hasAlternative { return nil }
        return recovery.canRetry(issue) ? recovery : nil
    }

    public func resetPlaybackDeadline() {
        deadlineBase = nil
    }

    /// The clock needs consecutive motion. Opening the item or seeking to a resume point is insufficient.
    @discardableResult
    public func recordPosition(_ seconds: Double, token: UInt64, status: PlaybackStatus,
                               now: ContinuousClock.Instant = .now) -> Bool {
        guard loadToken == token, seconds.isFinite, seconds >= 0,
              phase == .preparingPlayer || phase == .playing else { return false }
        if phase == .preparingPlayer && !prepared { return false }
        let previous = lastPosition
        lastPosition = seconds
        guard let previous else { return false }
        let delta = seconds - previous
        if delta < -0.05 || delta > 2 {
            steadyAdvance = 0
        }
        guard status == .playing, delta > 0.005, delta <= 2 else { return false }
        if phase == .playing {
            deadlineBase = now
            resumePosition = seconds
            return false
        }
        steadyAdvance += delta
        guard steadyAdvance >= 0.15 else { return false }
        phase = .playing
        recovery = nil
        deadlineBase = now
        resumePosition = seconds
        return true
    }

    public func timeout(token: UInt64, status: PlaybackStatus, mayMonitor: Bool,
                        now: ContinuousClock.Instant = .now) -> Timeout? {
        guard loadToken == token, phase == .preparingPlayer || phase == .playing else { return nil }
        guard mayMonitor, status == .loading || status == .playing || status == .buffering else {
            deadlineBase = nil
            return nil
        }
        guard let base = deadlineBase else {
            deadlineBase = now
            return nil
        }
        let startup = phase == .preparingPlayer
        return now - base >= .seconds(startup ? 18 : 20) ? (startup ? .startup : .stall) : nil
    }

    @discardableResult
    public func failPlayer(token: UInt64) -> Bool {
        guard loadToken == token, phase == .preparingPlayer || phase == .playing else { return false }
        invalidateLoad()
        phase = .failed
        return true
    }

    private func advanceRequest() {
        requestID &+= 1
        if requestID == 0 { requestID = 1 }
    }

    private func invalidateLoad() {
        cancelResolution()
        loadToken = nil
        recovery = nil
        prepared = false
        deadlineBase = nil
        lastPosition = nil
        steadyAdvance = 0
    }
}
