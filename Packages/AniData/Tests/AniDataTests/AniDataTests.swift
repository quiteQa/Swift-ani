import Foundation
import GRDB
import XCTest
@testable import AniData

final class AniDataTests: XCTestCase {
    func testTablesCreatedByMigration() throws {
        let database = try AniDatabase.makeInMemory()
        let tables = try database.writer.read { db in
            try String.fetchAll(
                db,
                sql: "SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%' AND name != 'grdb_migrations' ORDER BY name"
            )
        }
        XCTAssertEqual(tables.count, 23)
        XCTAssertTrue(tables.contains("playback_history_sync_cursor"))
        XCTAssertTrue(tables.contains("subject_collection"))
        XCTAssertTrue(tables.contains("episode_collection"))
        XCTAssertTrue(tables.contains("playback_history_pending_op"))
        XCTAssertTrue(tables.contains("episode_collection_pending_op"))
        XCTAssertTrue(tables.contains("filtered_danmaku_pool"))
        XCTAssertTrue(tables.contains("http_cache_download_state"))
    }

    func testDiskMigrationPreservesRecordsWhenLegacyEpisodeIndexIsMissing() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("animeko.sqlite")
        do {
            let legacy = try DatabaseQueue(path: file.path)
            try AniDatabase.migrator.migrate(legacy, upTo: "v30_initial_schema")
            try legacy.write { db in
                try db.execute(sql: """
                    DROP INDEX index_episode_collection_pending_op_episodeId;
                    INSERT INTO search_history (content) VALUES ('Old search');
                    INSERT INTO playback_history_record (episodeId, positionMillis, updatedAtMillis)
                        VALUES (1001, 64000, 200);
                    INSERT INTO playback_history_pending_op (id, opType, episodeId, positionMillis)
                        VALUES (17, 'UPSERT', 1001, 64000);
                    INSERT INTO episode_collection_pending_op (id, subjectId, episodeId, collectionType, updatedAtMillis)
                        VALUES (19, 10, 1001, 'DONE', 200);
                    """)
            }
        }

        let recovered = try AniDatabase.openOnDisk(at: file)
        try recovered.writer.read { db in
            XCTAssertEqual(try String.fetchOne(db, sql: "SELECT content FROM search_history"), "Old search")
            XCTAssertEqual(try Int.fetchOne(db, sql: """
                SELECT positionMillis FROM playback_history_record WHERE ownerId = '' AND episodeId = 1001
                """), 64_000)
            XCTAssertEqual(try Int.fetchOne(db, sql: """
                SELECT positionMillis FROM playback_history_pending_op WHERE ownerId = '' AND id = 17
                """), 64_000)
            XCTAssertEqual(try String.fetchOne(db, sql: """
                SELECT collectionType FROM episode_collection_pending_op WHERE ownerId = '' AND id = 19
                """), "DONE")
            XCTAssertTrue(try db.columns(in: "http_cache_download_state").contains { $0.name == "displayTitle" })
            XCTAssertTrue(try db.indexes(on: "episode_collection_pending_op").contains {
                $0.name == "episode_collection_pending_by_owner" && $0.isUnique
            })
        }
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
        let remaining = try await repo.activeHistory()
        XCTAssertTrue(remaining.isEmpty)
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

    func testPlaybackHistorySyncKeepsNewerProgressAndSeparatesAccounts() async throws {
        let database = try AniDatabase.makeInMemory()
        let history = PlaybackHistoryRepository(database: database)
        try await history.upsertLocalProgress(episodeID: 1, subjectID: 10, positionMillis: 100, durationMillis: nil, ownerID: "a", nowMillis: 100)
        try await history.upsertLocalProgress(episodeID: 1, subjectID: 10, positionMillis: 200, durationMillis: nil, ownerID: "b", nowMillis: 200)
        let pendingA = try await history.pendingOperations(ownerID: "a")
        let outgoingID = try XCTUnwrap(pendingA.first?.id)
        try await history.upsertLocalProgress(episodeID: 1, subjectID: 10, positionMillis: 300, durationMillis: nil, ownerID: "a", nowMillis: 300)
        try await history.applyRemoteSync(
            ownerID: "a",
            remoteRecords: [PlaybackHistoryRecord(episodeId: 1, positionMillis: 100, updatedAtMillis: 100)],
            sentIDs: [outgoingID], cursor: "page-1"
        )
        let recordA = try await history.record(forEpisodeID: 1, ownerID: "a")
        let recordB = try await history.record(forEpisodeID: 1, ownerID: "b")
        let newPendingA = try await history.pendingOperations(ownerID: "a")
        let cursorA = try await history.syncCursor(ownerID: "a")
        let cursorB = try await history.syncCursor(ownerID: "b")
        XCTAssertEqual(recordA?.positionMillis, 300)
        XCTAssertEqual(recordB?.positionMillis, 200)
        XCTAssertEqual(newPendingA.first?.positionMillis, 300)
        XCTAssertEqual(cursorA, "page-1")
        XCTAssertNil(cursorB)
    }

    func testAcknowledgingCollectionDoesNotRemoveReplacement() async throws {
        let database = try AniDatabase.makeInMemory()
        let queue = EpisodeCollectionPendingRepository(database: database)
        try await queue.enqueue(subjectID: 1, episodeID: 2, collectionType: "DONE", ownerID: "a")
        let sent = try await queue.allPending(ownerID: "a")
        let id = try XCTUnwrap(sent.first?.id)
        try await queue.enqueue(subjectID: 1, episodeID: 2, collectionType: "NOT_COLLECTED", ownerID: "a")
        try await queue.remove(id: id, ownerID: "a")
        let remaining = try await queue.allPending(ownerID: "a")
        XCTAssertEqual(remaining.map(\.collectionType), ["NOT_COLLECTED"])
    }

    func testSettingsBackupsExcludeMCPTokenAndKeepDeviceListenerSettings() throws {
        var active = AppSettingsSnapshot()
        active.mcpServer.enabled = false
        active.mcpServer.authToken = "fixture-local-token"
        var backup = active
        backup.mcpServer.enabled = true
        backup.mcpServer.authToken = "fixture-imported-token"
        let exported = try JSONEncoder().encode(active.sanitizedForBackup())
        XCTAssertFalse(String(decoding: exported, as: UTF8.self).contains("fixture-local-token"))
        let imported = active.mergingImportedBackup(backup)
        XCTAssertFalse(imported.mcpServer.enabled)
        XCTAssertTrue(imported.mcpServer.authToken.isEmpty)
    }

    func testTokenProactiveRefreshWindow() {
        let now: Int64 = 1_700_000_000_000
        let fiveDaysLater = now + 5 * 24 * 3600 * 1000
        let twentyDaysLater = now + 20 * 24 * 3600 * 1000
        XCTAssertTrue(AccessTokenPair(aniAccessToken: "a", expiresAtMillis: fiveDaysLater).needsProactiveRefresh(nowMillis: now))
        XCTAssertFalse(AccessTokenPair(aniAccessToken: "a", expiresAtMillis: twentyDaysLater).needsProactiveRefresh(nowMillis: now))
    }
}
