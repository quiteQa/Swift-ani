import AniAPI
import AniCore
import Foundation
import GRDB

/// Manages local search history and frequently used tags in SQLite.
public struct SearchHistoryRepository: Sendable {
    private let database: AniDatabase

    public init(database: AniDatabase) {
        self.database = database
    }

    public func recordQuery(_ query: String) async throws {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        try await database.writer.write { db in
            try db.execute(sql: "DELETE FROM search_history WHERE content = ?", arguments: [trimmed])
            try SearchHistoryRecord(content: trimmed).insert(db)
        }
    }

    public func recentQueries(limit: Int = 20) async throws -> [SearchHistoryRecord] {
        try await database.writer.read { db in
            try SearchHistoryRecord.fetchAll(
                db,
                sql: "SELECT * FROM search_history ORDER BY sequence DESC LIMIT ?",
                arguments: [limit]
            )
        }
    }

    public func deleteQuery(_ content: String) async throws {
        try await database.writer.write { db in
            try db.execute(sql: "DELETE FROM search_history WHERE content = ?", arguments: [content])
        }
    }

    public func clearAll() async throws {
        try await database.writer.write { db in
            try db.execute(sql: "DELETE FROM search_history")
        }
    }
}

/// Manages local playback history and offline pending sync queue.
public struct PlaybackHistoryRepository: Sendable {
    private let database: AniDatabase

    public init(database: AniDatabase) {
        self.database = database
    }

    public func upsertLocalProgress(
        episodeID: Int64,
        subjectID: Int64?,
        positionMillis: Int64,
        durationMillis: Int64?,
        episodeSort: Double? = nil,
        subjectName: String? = nil,
        subjectImageURL: String? = nil,
        episodeName: String? = nil,
        ownerID: String = "",
        nowMillis: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) async throws {
        try await database.writer.write { db in
            let record = PlaybackHistoryRecord(
                ownerId: ownerID,
                episodeId: episodeID,
                positionMillis: positionMillis,
                subjectId: subjectID,
                episodeSort: episodeSort,
                subjectName: subjectName,
                subjectImageUrl: subjectImageURL,
                episodeName: episodeName,
                durationMillis: durationMillis,
                updatedAtMillis: nowMillis,
                deletedAtMillis: nil
            )
            try record.save(db)

            // Coalesce pending operations for the same episode
            try db.execute(sql: "DELETE FROM playback_history_pending_op WHERE ownerId = ? AND episodeId = ?", arguments: [ownerID, episodeID])
            let op = PlaybackHistoryPendingOpRecord(
                ownerId: ownerID,
                opType: "UPSERT",
                episodeId: episodeID,
                subjectId: subjectID,
                episodeSort: episodeSort,
                subjectName: subjectName,
                subjectImageUrl: subjectImageURL,
                episodeName: episodeName,
                positionMillis: positionMillis,
                durationMillis: durationMillis,
                updatedAtMillis: nowMillis,
                deletedAtMillis: nil
            )
            try op.insert(db)
        }
    }

    public func markDeleted(
        episodeID: Int64,
        ownerID: String = "",
        nowMillis: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) async throws {
        try await database.writer.write { db in
            try db.execute(
                sql: "UPDATE playback_history_record SET deletedAtMillis = ?, updatedAtMillis = ? WHERE ownerId = ? AND episodeId = ?",
                arguments: [nowMillis, nowMillis, ownerID, episodeID]
            )
            try db.execute(sql: "DELETE FROM playback_history_pending_op WHERE ownerId = ? AND episodeId = ?", arguments: [ownerID, episodeID])
            let op = PlaybackHistoryPendingOpRecord(
                ownerId: ownerID,
                opType: "DELETE",
                episodeId: episodeID,
                deletedAtMillis: nowMillis
            )
            try op.insert(db)
        }
    }

    public func activeHistory(limit: Int = 100, ownerID: String = "") async throws -> [PlaybackHistoryRecord] {
        try await database.writer.read { db in
            try PlaybackHistoryRecord.fetchAll(
                db,
                sql: "SELECT * FROM playback_history_record WHERE ownerId = ? AND deletedAtMillis IS NULL ORDER BY updatedAtMillis DESC LIMIT ?",
                arguments: [ownerID, limit]
            )
        }
    }

    public func pendingOperations(ownerID: String = "") async throws -> [PlaybackHistoryPendingOpRecord] {
        try await database.writer.read { db in
            try PlaybackHistoryPendingOpRecord.fetchAll(
                db,
                sql: "SELECT * FROM playback_history_pending_op WHERE ownerId = ? ORDER BY id ASC",
                arguments: [ownerID]
            )
        }
    }

    public func record(forEpisodeID episodeID: Int64, ownerID: String = "") async throws -> PlaybackHistoryRecord? {
        try await database.writer.read { db in
            try PlaybackHistoryRecord.fetchOne(
                db,
                sql: "SELECT * FROM playback_history_record WHERE ownerId = ? AND episodeId = ? AND deletedAtMillis IS NULL",
                arguments: [ownerID, episodeID]
            )
        }
    }

    public func syncCursor(ownerID: String) async throws -> String? {
        try await database.writer.read { db in
            try String.fetchOne(db, sql: "SELECT cursor FROM playback_history_sync_cursor WHERE ownerId = ?", arguments: [ownerID])
        }
    }

    public func applyRemoteSync(
        ownerID: String,
        remoteRecords: [PlaybackHistoryRecord],
        sentIDs: [Int64],
        cursor: String
    ) async throws {
        try await database.writer.write { db in
            for var record in remoteRecords {
                let current = try PlaybackHistoryRecord.fetchOne(
                    db,
                    sql: "SELECT * FROM playback_history_record WHERE ownerId = ? AND episodeId = ?",
                    arguments: [ownerID, record.episodeId]
                )
                if let current {
                    if current.updatedAtMillis > record.updatedAtMillis { continue }
                    if current.updatedAtMillis == record.updatedAtMillis,
                       current.deletedAtMillis != nil || record.deletedAtMillis == nil { continue }
                }
                // A newer pending deletion may exist even if there is no history row.
                let pendingDate = try Int64.fetchOne(
                    db,
                    sql: "SELECT max(coalesce(deletedAtMillis, updatedAtMillis)) FROM playback_history_pending_op WHERE ownerId = ? AND episodeId = ?",
                    arguments: [ownerID, record.episodeId]
                )
                if let pendingDate, pendingDate > record.updatedAtMillis { continue }
                record.ownerId = ownerID
                try record.save(db)
            }
            for id in sentIDs {
                try db.execute(
                    sql: "DELETE FROM playback_history_pending_op WHERE ownerId = ? AND id = ?",
                    arguments: [ownerID, id]
                )
            }
            try db.execute(
                sql: "INSERT INTO playback_history_sync_cursor (ownerId, cursor) VALUES (?, ?) ON CONFLICT(ownerId) DO UPDATE SET cursor = excluded.cursor",
                arguments: [ownerID, cursor]
            )
        }
    }
}

/// Persists the user's preferred web media source per subject.
public struct PreferredWebMediaSourceRepository: Sendable {
    private let database: AniDatabase

    public init(database: AniDatabase) {
        self.database = database
    }

    public func preferredSourceID(forSubjectID subjectID: Int64) async throws -> String? {
        try await database.writer.read { db in
            try PreferredWebMediaSourceRecord.fetchOne(
                db,
                sql: "SELECT * FROM preferred_web_media_source WHERE subjectId = ?",
                arguments: [subjectID]
            )?.mediaSourceId
        }
    }

    public func setPreferredSourceID(_ mediaSourceId: String, forSubjectID subjectID: Int64) async throws {
        try await database.writer.write { db in
            try PreferredWebMediaSourceRecord(subjectId: subjectID, mediaSourceId: mediaSourceId).save(db)
        }
    }
}

/// Caches episode danmaku in SQLite `danmaku` table for instant replay and offline fallback.
public struct DanmakuCacheRepository: Sendable {
    private let database: AniDatabase

    public init(database: AniDatabase) {
        self.database = database
    }

    public func loadCached(episodeID: Int64) async throws -> [DanmakuRecord] {
        try await database.writer.read { db in
            try DanmakuRecord.fetchAll(
                db,
                sql: "SELECT * FROM danmaku WHERE episodeId = ? ORDER BY content_playTimeMillis ASC",
                arguments: [episodeID]
            )
        }
    }

    public func replaceCache(subjectID: Int64, episodeID: Int64, records: [DanmakuRecord]) async throws {
        try await database.writer.write { db in
            try db.execute(sql: "DELETE FROM danmaku WHERE episodeId = ?", arguments: [episodeID])
            for record in records {
                try record.save(db)
            }
        }
    }
}

/// Manages offline pending episode watched/unwatched status updates.
public struct EpisodeCollectionPendingRepository: Sendable {
    private let database: AniDatabase

    public init(database: AniDatabase) {
        self.database = database
    }

    public func enqueue(
        subjectID: Int64,
        episodeID: Int64,
        collectionType: String,
        ownerID: String = "",
        nowMillis: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) async throws {
        try await database.writer.write { db in
            try db.execute(
                sql: """
                INSERT OR REPLACE INTO episode_collection_pending_op (ownerId, subjectId, episodeId, collectionType, updatedAtMillis)
                VALUES (?, ?, ?, ?, ?)
                """,
                arguments: [ownerID, subjectID, episodeID, collectionType, nowMillis]
            )
        }
    }

    public func allPending(ownerID: String = "") async throws -> [EpisodeCollectionPendingOpRecord] {
        try await database.writer.read { db in
            try EpisodeCollectionPendingOpRecord.fetchAll(
                db,
                sql: "SELECT * FROM episode_collection_pending_op WHERE ownerId = ? ORDER BY updatedAtMillis ASC",
                arguments: [ownerID]
            )
        }
    }

    public func remove(id: Int64, ownerID: String) async throws {
        try await database.writer.write { db in
            try db.execute(sql: "DELETE FROM episode_collection_pending_op WHERE ownerId = ? AND id = ?", arguments: [ownerID, id])
        }
    }
}
