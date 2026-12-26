import Foundation
import GRDB
import XCTest
@testable import AniData

final class AniDataTests: XCTestCase {
    func testAll22TablesCreatedByMigration() throws {
        let database = try AniDatabase.makeInMemory()
        let tables = try database.writer.read { db in
            try String.fetchAll(
                db,
                sql: "SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%' AND name != 'grdb_migrations' ORDER BY name"
            )
        }
        XCTAssertEqual(tables.count, 22)
        XCTAssertTrue(tables.contains("subject_collection"))
        XCTAssertTrue(tables.contains("episode_collection"))
        XCTAssertTrue(tables.contains("playback_history_pending_op"))
        XCTAssertTrue(tables.contains("episode_collection_pending_op"))
        XCTAssertTrue(tables.contains("filtered_danmaku_pool"))
        XCTAssertTrue(tables.contains("http_cache_download_state"))
    }

    func testSearchHistoryDeduplicatesAndOrdersMostRecentFirst() async throws {
        let database = try AniDatabase.makeInMemory()
        let repo = SearchHistoryRepository(database: database)
        try await repo.recordQuery("Frieren")
        try await repo.recordQuery("Bocchi")
        try await repo.recordQuery("Frieren")
        let recent = try await repo.recentQueries()
        XCTAssertEqual(recent.map(\.content), ["Frieren", "Bocchi"])
    }

    func testPlaybackHistoryAndPendingQueueCoalescing() async throws {
        let database = try AniDatabase.makeInMemory()
        let repo = PlaybackHistoryRepository(database: database)
        try await repo.upsertLocalProgress(episodeID: 1001, subjectID: 10, positionMillis: 12_000, durationMillis: 1_400_000, nowMillis: 100)
        try await repo.upsertLocalProgress(episodeID: 1001, subjectID: 10, positionMillis: 64_000, durationMillis: 1_400_000, nowMillis: 200)

        let active = try await repo.activeHistory()
        XCTAssertEqual(active.count, 1)
        XCTAssertEqual(active[0].positionMillis, 64_000)

        let pending = try await repo.pendingOperations()
        XCTAssertEqual(pending.count, 1)
        XCTAssertEqual(pending[0].opType, "UPSERT")
        XCTAssertEqual(pending[0].positionMillis, 64_000)

        try await repo.markDeleted(episodeID: 1001, nowMillis: 300)
        XCTAssertTrue(try await repo.activeHistory().isEmpty)
        let afterDelete = try await repo.pendingOperations()
        XCTAssertEqual(afterDelete.count, 1)
        XCTAssertEqual(afterDelete[0].opType, "DELETE")
    }

    func testSettingsSnapshotBackupRoundTrip() async throws {
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("ani-settings-test-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tempURL) }

        let store = FileJSONStore(fileURL: tempURL, defaultValue: AppSettingsSnapshot())
        try await store.update {
            $0.theme.useBlackBackground = true
            $0.danmaku.speedPointsPerSecond = 110
            $0.videoScaffold.autoSkipOpEd = false
        }
        let exported = try await store.exportJSONData()
        let secondStore = FileJSONStore(fileURL: tempURL, defaultValue: AppSettingsSnapshot())
        let imported = try await secondStore.importJSONData(exported)
        XCTAssertTrue(imported.theme.useBlackBackground)
        XCTAssertEqual(imported.danmaku.speedPointsPerSecond, 110)
        XCTAssertFalse(imported.videoScaffold.autoSkipOpEd)
    }

    func testTokenProactiveRefreshWindow() {
        let now: Int64 = 1_700_000_000_000
        let fiveDaysLater = now + 5 * 24 * 3600 * 1000
        let twentyDaysLater = now + 20 * 24 * 3600 * 1000
        XCTAssertTrue(AccessTokenPair(aniAccessToken: "a", expiresAtMillis: fiveDaysLater).needsProactiveRefresh(nowMillis: now))
        XCTAssertFalse(AccessTokenPair(aniAccessToken: "a", expiresAtMillis: twentyDaysLater).needsProactiveRefresh(nowMillis: now))
    }
}
