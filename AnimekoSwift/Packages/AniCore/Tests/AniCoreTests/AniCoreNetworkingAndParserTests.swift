import Foundation
import XCTest
@testable import AniCore

private final class MockHTTPTransport: HTTPTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var handlers: [(URLRequest) throws -> (Data, Int, [String: String])]
    private(set) var recordedRequests: [URLRequest] = []

    init(handlers: [(URLRequest) throws -> (Data, Int, [String: String])]) {
        self.handlers = handlers
    }

    func perform(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let handler: (URLRequest) throws -> (Data, Int, [String: String]) = lock.withLock {
            recordedRequests.append(request)
            return handlers.removeFirst()
        }
        let (data, status, headers) = try handler(request)
        let response = HTTPURLResponse(
            url: request.url!,
            statusCode: status,
            httpVersion: "HTTP/1.1",
            headerFields: headers
        )!
        return (data, response)
    }
}

final class AniCoreNetworkingAndParserTests: XCTestCase {
    func testStickyFailoverSkipsUnhealthyServerAndStopsOnBusinessError() async throws {
        let s1 = URL(string: "https://s1.example.com")!
        let s2 = URL(string: "https://s2.example.com")!
        let transport = MockHTTPTransport(handlers: [
            { _ in (Data(), 502, [:]) },
            { _ in (Data("{\"ok\":true}".utf8), 200, [:]) },
            { _ in (Data("conflict".utf8), 409, [:]) },
        ])
        let client = AniHTTPClient(
            transport: transport,
            serverListProvider: { [s1, s2] },
            installIDProvider: { "install-xyz" }
        )

        let res1 = try await client.send(AniHTTPRequest(pathOrURL: "/v1/me"))
        XCTAssertEqual(res1.statusCode, 200)
        XCTAssertEqual(res1.finalURL?.host, "s2.example.com")
        XCTAssertEqual(transport.recordedRequests[0].value(forHTTPHeaderField: "X-Ani-Install-Id"), "install-xyz")

        // Second call starts stickily at s2 and stops on 409 without failing back to s1.
        let res2 = try await client.send(AniHTTPRequest(pathOrURL: "/v2/subjects/1"))
        XCTAssertEqual(res2.statusCode, 409)
        XCTAssertEqual(transport.recordedRequests.count, 3)
        XCTAssertEqual(transport.recordedRequests[2].url?.host, "s2.example.com")
    }

    func testBearerTokenRefreshesOnceOn401() async throws {
        let s1 = URL(string: "https://s1.example.com")!
        let transport = MockHTTPTransport(handlers: [
            { _ in (Data(), 401, [:]) },
            { _ in (Data("ok".utf8), 200, [:]) },
        ])
        let client = AniHTTPClient(
            transport: transport,
            serverListProvider: { [s1] },
            tokenProvider: { "expired-token" },
            tokenRefresher: { "fresh-token" }
        )

        let response = try await client.send(AniHTTPRequest(pathOrURL: "/v1/me", requiresAuth: true))
        XCTAssertEqual(response.statusCode, 200)
        XCTAssertEqual(transport.recordedRequests[0].value(forHTTPHeaderField: "Authorization"), "Bearer expired-token")
        XCTAssertEqual(transport.recordedRequests[1].value(forHTTPHeaderField: "Authorization"), "Bearer fresh-token")
    }

    func testSSEParserHandlesMultilineEvents() {
        var parser = SSEParser()
        XCTAssertNil(parser.feed(line: ": keepalive"))
        XCTAssertNil(parser.feed(line: "id: 42"))
        XCTAssertNil(parser.feed(line: "event: snapshot"))
        XCTAssertNil(parser.feed(line: "data: {\"a\":1}"))
        XCTAssertNil(parser.feed(line: "data: {\"b\":2}"))
        let event = parser.feed(line: "")
        XCTAssertEqual(event, ServerSentEvent(id: "42", event: "snapshot", data: "{\"a\":1}\n{\"b\":2}"))
    }

    func testBBCodeParserHandlesFormattingStickersAndQuotes() {
        let input = "Hello [b][color=#FF0000]Red[/color][/b] [mask]spoiler[/mask] (bgm38) (=w=) [quote]nested [url=https://animeko.org]site[/url][/quote] [img=640,360]https://img.example/a.png[/img]"
        let parsed = BBCodeParser.parse(input)
        XCTAssertTrue(parsed.elements.contains(.bangumiSticker(id: 38, jumpURL: nil)))
        XCTAssertTrue(parsed.elements.contains(.kanmoji(id: "(=w=)", jumpURL: nil)))
        XCTAssertTrue(parsed.elements.contains(.image(url: "https://img.example/a.png", width: 640, height: 360, jumpURL: nil)))
        XCTAssertTrue(parsed.elements.contains {
            if case .text(let run) = $0 { return run.value == "spoiler" && run.isMask }
            return false
        })
        XCTAssertTrue(parsed.elements.contains {
            if case .quote(let inner, _) = $0 {
                return inner.elements.contains {
                    if case .text(let run) = $0 { return run.value == "site" && run.jumpURL == "https://animeko.org" }
                    return false
                }
            }
            return false
        })
    }

    func testIPSequenceRangeParsesCIDRAndRange() {
        let v4 = IPSequenceRange.parse("192.168.1.0/24")
        XCTAssertEqual(v4?.contains("192.168.1.42"), true)
        XCTAssertEqual(v4?.contains("192.168.2.1"), false)

        let v4Range = IPSequenceRange.parse("10.0.0.10-10.0.0.20")
        XCTAssertEqual(v4Range?.contains("10.0.0.15"), true)
        XCTAssertEqual(v4Range?.contains("10.0.0.9"), false)

        let v6 = IPSequenceRange.parse("2001:db8::/32")
        XCTAssertEqual(v6?.contains("2001:db8::1"), true)
        XCTAssertEqual(v6?.contains("2001:db9::1"), false)
    }
}
