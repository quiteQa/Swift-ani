import AniCore
import Foundation
import XCTest
@testable import AniAPI

final class AniAPITests: XCTestCase {
    func testDefaultEndpoints() {
        XCTAssertEqual(AniAPIConfiguration.defaultBaseURL.host, "api.animeko.org")
        XCTAssertEqual(AniAPIConfiguration.bangumiBaseURL.host, "api.bgm.tv")
        XCTAssertEqual(AniAPIConfiguration.dandanplayBaseURL.host, "api.dandanplay.net")
    }

    func testPlaybackHistoryOpPolymorphicRoundTrip() throws {
        let upsert = AniPlaybackHistoryOp.upsert(
            AniUPSERT(
                episodeId: 101,
                subjectId: 202,
                positionMillis: 45_000,
                durationMillis: 1_440_000,
                updatedAt: "2026-01-01T00:00:00Z",
                episodeSort: 1.0,
                subjectName: "Frieren",
                subjectImageUrl: nil,
                episodeName: "The Journey's End"
            )
        )
        let delete = AniPlaybackHistoryOp.delete(
            AniDELETE(episodeId: 102, deletedAt: "2026-01-02T00:00:00Z")
        )
        let encoded = try JSONEncoder.aniDefault.encode([upsert, delete])
        let decoded = try JSONDecoder.aniDefault.decode([AniPlaybackHistoryOp].self, from: encoded)
        XCTAssertEqual(decoded, [upsert, delete])
    }

    func testDandanplaySignatureDeterministic() {
        let sig = DandanplayClient.generateSignature(
            appID: "testApp",
            timestampSeconds: 1_700_000_000,
            encodedPath: "/api/v2/comment/12345",
            appSecret: "secret"
        )
        XCTAssertEqual(sig.count, 44) // Base64 of 32-byte SHA-256 digest
    }

    func testAnyCodableRoundTrip() throws {
        let value: AnyCodable = .object([
            "flag": .bool(true),
            "count": .int(3),
            "items": .array([.string("a"), .null]),
        ])
        let data = try JSONEncoder().encode(value)
        let decoded = try JSONDecoder().decode(AnyCodable.self, from: data)
        XCTAssertEqual(decoded, value)
    }
}
