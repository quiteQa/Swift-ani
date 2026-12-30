import Foundation
import XCTest
@testable import AniMedia

final class PlaybackRoutingTests: XCTestCase {
    private func route(_ source: String, _ path: String, _ kind: MediaSourceKind = .web) -> AniMediaItem {
        AniMediaItem(mediaId: "\(source)/\(path)", mediaSourceId: source, originalTitle: "Test",
                     download: .webVideo(url: "https://test.invalid/" + path), episodeRange: .single("1"),
                     properties: MediaProperties(subjectName: "Test", episodeName: "1", alliance: path), kind: kind)
    }

    func testFallbackPrefersFreshExactSourcesAndNeverStartsTorrent() {
        let first = route("one", "a"), sibling = route("one", "b"), other = route("two", "c")
        let duplicate = route("three", "a"), torrent = route("torrent", "d", .bitTorrent)
        let matches = [sibling, duplicate, torrent, other].map { MediaMatch(media: $0) }
        var history = PlaybackRouteHistory()
        history.record(first)
        history.record(first)
        XCTAssertEqual(history.count, 1)
        XCTAssertFalse(history.allows(duplicate))
        XCTAssertEqual(PlaybackRoutes.next(after: first, matches: matches, tried: [], verification: .init(),
                                           exactOnly: true, history: history), other)
        history.blockSource(other.mediaSourceId)
        XCTAssertEqual(PlaybackRoutes.next(after: first, matches: matches, tried: [], verification: .init(),
                                           exactOnly: true, history: history), sibling)
        history.record(sibling)
        XCTAssertFalse(history.allows(route("one", "third")))
        XCTAssertNil(PlaybackRoutes.next(after: sibling, matches: matches, tried: [], verification: .init(),
                                         exactOnly: false, history: history))
        history.record(route("three", "e"))
        history.record(route("four", "f"))
        XCTAssertTrue(history.exhausted)
        XCTAssertFalse(history.allows(route("five", "g")))
    }

    func testLateExactResultIsUsableAfterTheProgressIndicatorEnds() {
        let failed = route("first", "a"), late = route("late", "b")
        var history = PlaybackRouteHistory()
        history.record(failed)
        XCTAssertEqual(history.waitForMatches(searching: true, verificationPending: false, graceElapsed: false), .grace)
        XCTAssertEqual(history.waitForMatches(searching: true, verificationPending: false, graceElapsed: true), .listening)
        XCTAssertEqual(PlaybackRoutes.next(after: failed, matches: [MediaMatch(media: late)], tried: [failed.mediaId],
                                           verification: .init(), exactOnly: true, history: history), late)
        XCTAssertEqual(history.waitForMatches(searching: false, verificationPending: false, graceElapsed: true), .none)
    }

    func testPendingChallengeAndExhaustedRoutesDoNotWaitIndefinitely() {
        var history = PlaybackRouteHistory()
        XCTAssertEqual(history.waitForMatches(searching: true, verificationPending: true, graceElapsed: false), .grace)
        XCTAssertEqual(history.waitForMatches(searching: true, verificationPending: true, graceElapsed: true), .none)
        XCTAssertEqual(history.waitForMatches(searching: false, verificationPending: true, graceElapsed: false), .none)
        for i in 0..<PlaybackRouteHistory.limit { history.record(route("site-\(i)", "ep-\(i)")) }
        XCTAssertEqual(history.waitForMatches(searching: true, verificationPending: false, graceElapsed: false), .none)
    }

    func testFrameOriginAndCredentialScopeFollowTheChosenVideo() throws {
        let page = try XCTUnwrap(URL(string: "https://site.test/play/1"))
        let frame = try XCTUnwrap(URL(string: "https://frame.test/play?private=yes#fragment"))
        let video = try XCTUnwrap(URL(string: "https://cdn.test/episode.mp4?sig=a%2Fb"))
        let preview = try XCTUnwrap(URL(string: "https://cdn.test/ads/preview.mp4"))
        let headers = ["Cookie": "session=private", "authorization": "private", "User-Agent": "Test"]
        var selection = WebVideoSelection()
        XCTAssertTrue(selection.consider(preview, evidence: .metadata, frame: page, page: page, headers: headers))
        XCTAssertTrue(selection.consider(video, evidence: .request, frame: frame, page: page, headers: headers))
        XCTAssertFalse(selection.consider(preview, evidence: .element, frame: page, page: page, headers: headers))
        XCTAssertEqual(selection.best?.streamURL, video)
        XCTAssertEqual(selection.best?.headers, ["Referer": "https://frame.test/play", "User-Agent": "Test"])
        XCTAssertTrue(selection.consider(video, evidence: .metadata, frame: frame, page: page, headers: ["referer": "custom"]))
        XCTAssertEqual(selection.best?.headers, ["referer": "custom"])
    }

    func testSameOriginDefaultsAndSchemeChanges() throws {
        let page = URL(string: "https://site.test/a?b=1")!
        let same = URL(string: "https://SITE.test:443/a.mp4")!
        let other = URL(string: "http://site.test/b.mp4")!
        var selection = WebVideoSelection()
        XCTAssertTrue(selection.consider(same, evidence: .resource, frame: nil, page: page, headers: ["Cookie": "allowed"]))
        XCTAssertEqual(selection.best?.headers["Cookie"], "allowed")
        XCTAssertTrue(selection.consider(other, evidence: .element, frame: nil, page: page, headers: ["Cookie": "private"]))
        XCTAssertEqual(selection.best?.headers, [:])
        XCTAssertFalse(selection.consider(URL(string: "file:///invalid")!, evidence: .metadata, frame: nil, page: page, headers: [:]))
    }

    func testRegionRequiresAnExplicitRenderedNotice() {
        XCTAssertTrue(WebVideoSelection.restrictedNotice("暂不支持该地区访问"))
        XCTAssertTrue(WebVideoSelection.restrictedNotice("This video is not available in your region."))
        XCTAssertFalse(WebVideoSelection.restrictedNotice("HTTP error 403 Forbidden"))
        XCTAssertFalse(WebVideoSelection.restrictedNotice("<script>暂不支持该地区访问</script>"))
        XCTAssertFalse(WebVideoSelection.restrictedNotice("请输入验证码"))
    }
}
