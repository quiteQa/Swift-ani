import XCTest
@testable import AniPlayer

final class PlaybackSessionTests: XCTestCase {
    func testManualAndAutomaticStartupBudgetsIncludeWebAndEngineTime() {
        var budget = PlaybackSession.StartupBudget()
        for _ in 0..<20 {
            XCTAssertEqual(budget.tick(phase: .resolving, status: .idle, active: true, waitingForAlternative: false), .pending)
        }
        for _ in 0..<60 {
            XCTAssertEqual(budget.tick(phase: .preparingPlayer, status: .loading, active: false, waitingForAlternative: false), .pending)
            XCTAssertEqual(budget.tick(phase: .preparingPlayer, status: .paused, active: true, waitingForAlternative: false), .pending)
        }
        XCTAssertEqual(budget.tick(phase: .failed, status: .idle, active: true, waitingForAlternative: true), .pending)
        for _ in 0..<13 {
            XCTAssertEqual(budget.tick(phase: .preparingPlayer, status: .loading, active: true, waitingForAlternative: false), .pending)
        }
        XCTAssertEqual(budget.tick(phase: .preparingPlayer, status: .buffering, active: true, waitingForAlternative: false), .expired)
        for phase in [PlaybackSession.Phase.playing, .cancelled, .awaitingCaptcha, .failed] {
            var finished = PlaybackSession.StartupBudget()
            XCTAssertEqual(finished.tick(phase: phase, status: .idle, active: true, waitingForAlternative: false), .finished)
        }
    }

    @MainActor
    func testRecoveryIsSingleUseAndBoundToTheSelectedSource() async throws {
        let session = PlaybackSession()
        let url = try XCTUnwrap(URL(string: "https://cdn.test/e01.mp4?sig=example"))
        let retry = try XCTUnwrap(PlaybackRecovery(url: url, headers: ["Referer": "https://site.test/"], resumeAt: 21.0))
        let request = session.begin(.manual, mediaID: "a", resetAttempts: true)
        session.attachPlayer(token: 3, recovery: retry)
        XCTAssertNil(session.takeRecovery(token: 2, issue: .unknown))
        XCTAssertEqual(session.takeRecovery(token: 3, issue: .certificate), retry)
        XCTAssertNil(session.takeRecovery(token: 3, issue: .timeout))
        session.attachPlayer(token: 4)
        XCTAssertEqual(session.requestID, request)
        XCTAssertEqual(session.mode, .manual)
        XCTAssertFalse(session.failPlayer(token: 3))
        XCTAssertNil(session.takeRecovery(token: 4, issue: .unknown))
        XCTAssertTrue(session.failPlayer(token: 4))
    }

    @MainActor
    func testRecoveryDiscardedAfterStartOrReplacement() async throws {
        let session = PlaybackSession()
        let retry = try XCTUnwrap(PlaybackRecovery(url: URL(string: "https://cdn.test/movie.m3u8")!, headers: [:], resumeAt: nil))
        session.begin(.automatic, mediaID: "one", resetAttempts: true)
        session.attachPlayer(token: 5, recovery: retry)
        session.playerPrepared(token: 5)
        session.recordPosition(10, token: 5, status: .playing)
        session.recordPosition(10.25, token: 5, status: .playing)
        XCTAssertNil(session.takeRecovery(token: 5, issue: .connection))
        let second = session.begin(.automatic, mediaID: "two", resetAttempts: false)
        session.attachPlayer(token: 6, recovery: retry)
        session.expireSelection()
        XCTAssertEqual(session.resumePosition, 10.25)
        XCTAssertNotEqual(session.requestID, second)
        XCTAssertNil(session.takeRecovery(token: 6, issue: .unknown))
        XCTAssertFalse(session.failPlayer(token: 6))
        XCTAssertEqual(session.phase, .failed)
        session.reset()
        XCTAssertNil(session.resumePosition)
    }

    @MainActor
    func testTimeoutPrefersAnEligibleRouteUnlessManualSelectionIsLocked() async throws {
        let stream = try XCTUnwrap(URL(string: "https://test.invalid/1.mp4"))
        let retry = try XCTUnwrap(PlaybackRecovery(url: stream, headers: [:], resumeAt: 35))
        let session = PlaybackSession()
        for mode in [PlaybackSession.Mode.automatic, .manual] {
            for enabled in [true, false] {
                for locked in [true, false] {
                    let canSwitch = mode.allowsSourceSwitch(enabled: enabled, manualLock: locked)
                    XCTAssertEqual(canSwitch, enabled && !(mode == .manual && locked))
                    session.begin(mode, mediaID: "first", resetAttempts: true)
                    session.attachPlayer(token: 1, recovery: retry)
                    XCTAssertEqual(session.takeRecovery(token: 1, issue: .timeout, hasAlternative: canSwitch),
                                   canSwitch ? nil : retry)
                    XCTAssertNil(session.takeRecovery(token: 1, issue: .timeout))
                }
            }
        }
        session.attachPlayer(token: 2, recovery: retry)
        XCTAssertEqual(session.takeRecovery(token: 2, issue: .timeout, hasAlternative: false), retry)
        session.attachPlayer(token: 3, recovery: retry)
        XCTAssertEqual(session.takeRecovery(token: 3, issue: .certificate, hasAlternative: true), retry)
    }

    func testRecoveryRejectsIncompatibleResourcesAndHTTPFailures() throws {
        for url in ["file:///tmp/local.mp4", "https://host.test/v.mkv", "magnet:?xt=x", "https://a:b@host.test/x.mp4"] {
            XCTAssertNil(PlaybackRecovery(url: URL(string: url)!, headers: [:], resumeAt: nil))
        }
        let stream = URL(string: "https://host.test/path/PLAY.MP4?sig=a%2Fb")!
        let retry = try XCTUnwrap(PlaybackRecovery(url: stream, headers: [:], resumeAt: nil))
        XCTAssertEqual(retry.url, stream)
        for status in [401,403,404,410,429,451,503] { XCTAssertFalse(retry.canRetry(.http(status))) }
        XCTAssertTrue(retry.canRetry(.tls))
        XCTAssertTrue(retry.canRetry(.timeout))
    }

    @MainActor
    func testReadyAndResumeSeekRequirePlaybackClockMotion() async {
        let session = PlaybackSession()
        let now = ContinuousClock.now
        session.begin(.automatic, mediaID: "first", resetAttempts: true)
        session.attachPlayer(token: 7, now: now)
        session.playerPrepared(token: 7)
        XCTAssertEqual(session.phase, .preparingPlayer)
        XCTAssertFalse(session.recordPosition(0, token: 7, status: .playing, now: now))
        XCTAssertFalse(session.recordPosition(90, token: 7, status: .playing, now: now))
        XCTAssertFalse(session.recordPosition(90.08, token: 7, status: .playing, now: now))
        XCTAssertTrue(session.recordPosition(90.2, token: 7, status: .playing, now: now))
        XCTAssertEqual(session.phase, .playing)
        XCTAssertEqual(session.resumePosition, 90.2)
    }

    @MainActor
    func testStartupAndStallDeadlinesIgnorePauseAndOldLoads() async {
        let session = PlaybackSession()
        let now = ContinuousClock.now
        let first = session.begin(.automatic, mediaID: "first", resetAttempts: true)
        session.attachPlayer(token: 7, now: now)
        XCTAssertNil(session.timeout(token: 7, status: .loading, mayMonitor: true, now: now + .seconds(17)))
        XCTAssertEqual(session.timeout(token: 7, status: .loading, mayMonitor: true, now: now + .seconds(18)), .startup)
        XCTAssertTrue(session.failPlayer(token: 7))
        XCTAssertFalse(session.failPlayer(token: 7))

        let second = session.begin(.automatic, mediaID: "second", resetAttempts: false)
        XCTAssertNotEqual(first, second)
        XCTAssertEqual(session.triedMediaIDs, ["first", "second"])
        session.attachPlayer(token: 8, now: now)
        session.playerPrepared(token: 7)
        XCTAssertFalse(session.recordPosition(1, token: 7, status: .playing))
        session.playerPrepared(token: 8)
        XCTAssertFalse(session.recordPosition(1, token: 8, status: .playing, now: now))
        XCTAssertTrue(session.recordPosition(1.2, token: 8, status: .playing, now: now))
        XCTAssertNil(session.timeout(token: 8, status: .paused, mayMonitor: true, now: now + .seconds(30)))
        XCTAssertNil(session.timeout(token: 8, status: .playing, mayMonitor: false, now: now + .seconds(31)))
        XCTAssertNil(session.timeout(token: 8, status: .buffering, mayMonitor: true, now: now + .seconds(32)))
        XCTAssertEqual(session.timeout(token: 8, status: .buffering, mayMonitor: true, now: now + .seconds(52)), .stall)
        XCTAssertTrue(session.failPlayer(token: 8))
        XCTAssertEqual(session.resumePosition, 1.2)
        session.reset(.cancelled)
        XCTAssertNil(session.resumePosition)
        XCTAssertFalse(session.failPlayer(token: 8))
    }
}
