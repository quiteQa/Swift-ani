import XCTest
@testable import AniPlayer

final class MPVLoadEventsTests: XCTestCase {
    func testNestedNativeErrorsUseOnlyTransportCodes() {
        let cause = NSError(domain: NSURLErrorDomain, code: URLError.serverCertificateUntrusted.rawValue)
        let nested = NSError(domain: "Underlying", code: -1, userInfo: [NSUnderlyingErrorKey: cause])
        let wrapper = NSError(domain: "AV", code: -2, userInfo: [NSUnderlyingErrorKey: nested])
        XCTAssertEqual(PlaybackIssue(error: wrapper), .certificate)
        XCTAssertEqual(PlaybackIssue(error: nil, logDomain: "HTTP", logStatus: 429), .http(429))
        XCTAssertEqual(PlaybackIssue(error: nil, logDomain: "Decoder", logStatus: 429), .unknown)
        XCTAssertEqual(PlaybackIssue(error: nil, logDomain: "HTTP", logStatus: 206), .unknown)
        XCTAssertEqual(PlaybackIssue(error: NSError(domain: "AV", code: -1001)), .unknown)
    }

    func testWarningClassificationCannotPublishRawTransportDetails() {
        var events = MPVLoadEvents()
        events.expect(11, token: 9)
        events.observeWarning("HTTP error 403 Forbidden")
        XCTAssertEqual(events.issue, .unknown)
        XCTAssertEqual(events.didStart(11), 9)
        events.observeWarning("Peer certificate failed verification")
        events.observeWarning("Failed to open https://host.test/file?token=sensitive")
        XCTAssertEqual(events.issue.code, "tls_certificate")
        events.observeWarning("HTTP error 429 Too Many Requests")
        XCTAssertEqual(events.issue.code, "http_429")
        XCTAssertEqual(events.didEnd(11, redirectedTo: 12), 9)
        XCTAssertEqual(events.issue, .unknown)
        XCTAssertEqual(events.didStart(12), 9)
        events.observeWarning("Failed to resolve hostname host.test")
        XCTAssertEqual(events.issue, .dns)
        XCTAssertEqual(events.didLoad(), 9)
        XCTAssertEqual(events.issue, .unknown)
    }

    func testRapidReplacementDiscardsOldStartLoadAndEnd() {
        var events = MPVLoadEvents()
        events.expect(10, token: 1)
        events.expect(11, token: 2)
        XCTAssertNil(events.didStart(10))
        XCTAssertNil(events.didLoad())
        XCTAssertNil(events.didEnd(10))
        XCTAssertEqual(events.didStart(11), 2)
        XCTAssertEqual(events.didLoad(), 2)
        XCTAssertEqual(events.loadedToken, 2)
        XCTAssertNil(events.didEnd(10))
        XCTAssertEqual(events.didEnd(11), 2)
        XCTAssertNil(events.loadedToken)
    }

    func testRedirectRetainsTokenAndRequiresNewStart() {
        var events = MPVLoadEvents()
        events.expect(10, token: 2)
        XCTAssertEqual(events.didStart(10), 2)
        XCTAssertEqual(events.didEnd(10, redirectedTo: 11), 2)
        XCTAssertNil(events.didLoad())
        XCTAssertEqual(events.didStart(11), 2)
        XCTAssertEqual(events.didLoad(), 2)
    }
}
