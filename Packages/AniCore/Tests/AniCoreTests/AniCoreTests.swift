import Foundation
import XCTest
@testable import AniCore

final class AniCoreTests: XCTestCase {
    func testDeepLinkParsing() {
        XCTAssertEqual(
            AniDeepLink(url: URL(string: "ani://qr-login?requestId=req-123")!),
            .qrLoginConfirm(requestId: "req-123")
        )
        XCTAssertEqual(
            AniDeepLink(url: URL(string: "ani://subjects/425998")!),
            .subjectDetail(subjectId: 425998)
        )
        XCTAssertEqual(
            AniDeepLink(url: URL(string: "ani://subjects/425998?ep=12.5")!),
            .subjectEpisodeBySort(subjectId: 425998, episodeSort: "12.5")
        )
        XCTAssertEqual(
            AniDeepLink(url: URL(string: "ani://episodes/987654")!),
            .episodeDetail(episodeId: 987654)
        )
        XCTAssertNil(AniDeepLink(url: URL(string: "https://animeko.org/subjects/1")!))
        XCTAssertNil(AniDeepLink(url: URL(string: "ani://qr-login")!))
    }

    func testServerOrderingByTimezone() {
        let shanghai = TimeZone(secondsFromGMT: 8 * 3600)!
        let utc = TimeZone(secondsFromGMT: 0)!
        XCTAssertEqual(AniServers.orderedEndpoints(timeZone: shanghai)[1], AniServers.cn)
        XCTAssertEqual(AniServers.orderedEndpoints(timeZone: utc)[1], AniServers.global)
    }

    func testLocalizationCatalogLoadsKnownKey() {
        XCTAssertEqual(AniL10n.string(forKey: "settings"), "Settings")
    }
}
