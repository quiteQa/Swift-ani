import Foundation
import XCTest
@testable import AniMedia

private actor ResolutionProbe {
    var calls = 0
    var cancellations = 0

    func fetch(delay: Duration = .zero) async throws -> String {
        calls += 1
        let count = calls
        do {
            try await Task.sleep(for: delay)
        } catch {
            cancellations += 1
            throw error
        }
        return "url-\(count)"
    }
}

final class PlaybackURLResolverTests: XCTestCase {
    func testExplicitRetryFetchesFreshURLAndSeparatesChannels() async throws {
        let resolver = PlaybackURLResolver()
        let probe = ResolutionProbe()
        let fetch: @Sendable () async throws -> String = { try await probe.fetch() }
        let first = try await resolver.resolve(token: "a::b", channel: "c", fetch: fetch)
        let second = try await resolver.resolve(token: "a::b", channel: "c", fetch: fetch)
        let other = try await resolver.resolve(token: "a", channel: "b::c", fetch: fetch)
        let fresh = try await resolver.resolve(token: "a::b", channel: "c", refresh: true, fetch: fetch)
        let cached = try await resolver.resolve(token: "a::b", channel: "c", fetch: fetch)
        XCTAssertEqual([first, second, other, fresh, cached], ["url-1", "url-1", "url-2", "url-3", "url-3"])
    }

    func testFailureIsNotCached() async throws {
        let resolver = PlaybackURLResolver()
        do {
            _ = try await resolver.resolve(token: "ep", channel: nil) { throw URLError(.timedOut) }
            XCTFail("Expected timeout")
        } catch let error as URLError { XCTAssertEqual(error.code, .timedOut) }
        let value = try await resolver.resolve(token: "ep", channel: nil) { "ok" }
        XCTAssertEqual(value, "ok")
    }

    func testCancellingOneWaiterKeepsTheSharedRequest() async throws {
        let resolver = PlaybackURLResolver()
        let probe = ResolutionProbe()
        let fetch: @Sendable () async throws -> String = { try await probe.fetch(delay: .milliseconds(400)) }
        let first = Task { try await resolver.resolve(token: "ep", channel: nil, fetch: fetch) }
        while await probe.calls == 0 { await Task.yield() }
        let second = Task { try await resolver.resolve(token: "ep", channel: nil, fetch: fetch) }
        try await Task.sleep(for: .milliseconds(30))
        let cancelledAt = ContinuousClock.now
        second.cancel()
        do { _ = try await second.value; XCTFail("Cancelled waiter returned a URL") }
        catch { XCTAssertTrue(error is CancellationError) }
        XCTAssertLessThan(ContinuousClock.now - cancelledAt, .milliseconds(300))
        let value = try await first.value
        let calls = await probe.calls
        let cancellations = await probe.cancellations
        XCTAssertEqual(value, "url-1")
        XCTAssertEqual(calls, 1)
        XCTAssertEqual(cancellations, 0)
    }

    func testLosingRouteCannotDelayPlaybackOrPoisonTheNextRequest() async throws {
        let resolver = PlaybackURLResolver()
        let probe = ResolutionProbe()
        func route(_ id: String) -> AniMediaItem {
            .init(mediaId: id, mediaSourceId: id, originalTitle: id, download: .webVideo(url: id),
                  episodeRange: .single("1"), properties: .init(subjectName: "Test", episodeName: "1"))
        }
        let primary = route("a"), other = route("b")
        let start = ContinuousClock.now
        let attempts = try await PlaybackRoutes.race(primary, delay: .milliseconds(30), alternative: { other }) { media in
            do {
                if media == primary {
                    _ = try await resolver.resolve(token: "ep", channel: "c") {
                        try await probe.fetch(delay: .seconds(3))
                    }
                }
                return .init(media: media, result: .success(.init(streamURL: URL(string: "https://test.invalid/v.mp4")!)),
                             timings: StreamTimings())
            } catch { return .init(media: media, result: .failure(error), timings: StreamTimings()) }
        }
        XCTAssertLessThan(ContinuousClock.now - start, .seconds(1))
        XCTAssertEqual(attempts.map(\.media), [other])
        let value = try await resolver.resolve(token: "ep", channel: "c") { try await probe.fetch() }
        let cancellations = await probe.cancellations
        XCTAssertEqual(value, "url-2")
        XCTAssertEqual(cancellations, 1)
    }
}
