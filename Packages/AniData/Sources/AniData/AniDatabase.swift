import Foundation
import GRDB

/// SQLite database with account-scoped playback history, pending operations, and sync cursors.
public final class AniDatabase: Sendable {
    public static let schemaVersion = 32
    public let writer: any DatabaseWriter

    public init(writer: any DatabaseWriter) throws {
        self.writer = writer
        try Self.migrator.migrate(writer)
    }

    /// Opens an on-disk WAL SQLite database pool with foreign keys enabled.
    public static func openOnDisk(at url: URL) throws -> AniDatabase {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        var config = Configuration()
        config.foreignKeysEnabled = true
        let pool = try DatabasePool(path: url.path, configuration: config)
        return try AniDatabase(writer: pool)
    }

    /// Creates an isolated in-memory SQLite database queue for unit testing.
    public static func makeInMemory() throws -> AniDatabase {
        var config = Configuration()
        config.foreignKeysEnabled = true
        let queue = try DatabaseQueue(configuration: config)
        return try AniDatabase(writer: queue)
    }

    public static var migrator: DatabaseMigrator {
        var migrator = DatabaseMigrator()
        migrator.registerMigration("v30_initial_schema") { db in
            for statement in Self.initialDDLStatements {
                try db.execute(sql: statement)
            }
        }
        migrator.registerMigration("v31_account_playback_sync") { db in
            try db.execute(sql: """
                ALTER TABLE playback_history_record RENAME TO playback_history_guest;
                CREATE TABLE playback_history_record (
                    ownerId TEXT NOT NULL DEFAULT '',
                    episodeId INTEGER NOT NULL,
                    positionMillis INTEGER NOT NULL,
                    subjectId INTEGER,
                    episodeSort REAL,
                    subjectName TEXT,
                    subjectImageUrl TEXT,
                    episodeName TEXT,
                    durationMillis INTEGER,
                    updatedAtMillis INTEGER NOT NULL,
                    deletedAtMillis INTEGER,
                    PRIMARY KEY (ownerId, episodeId)
                );
                INSERT INTO playback_history_record (
                    episodeId, positionMillis, subjectId, episodeSort, subjectName, subjectImageUrl,
                    episodeName, durationMillis, updatedAtMillis, deletedAtMillis
                )
                SELECT episodeId, positionMillis, subjectId, episodeSort, subjectName, subjectImageUrl,
                    episodeName, durationMillis, updatedAtMillis, deletedAtMillis FROM playback_history_guest;
                DROP TABLE playback_history_guest;
                CREATE INDEX playback_history_by_owner ON playback_history_record (ownerId, updatedAtMillis);
                ALTER TABLE playback_history_pending_op ADD COLUMN ownerId TEXT NOT NULL DEFAULT '';
                CREATE INDEX playback_pending_by_owner ON playback_history_pending_op (ownerId, episodeId);
                ALTER TABLE episode_collection_pending_op ADD COLUMN ownerId TEXT NOT NULL DEFAULT '';
                DROP INDEX IF EXISTS index_episode_collection_pending_op_episodeId;
                CREATE UNIQUE INDEX episode_collection_pending_by_owner
                    ON episode_collection_pending_op (ownerId, episodeId);
                CREATE TABLE playback_history_sync_cursor (ownerId TEXT PRIMARY KEY NOT NULL, cursor TEXT NOT NULL);
                """)
        }
        migrator.registerMigration("v32_offline_download_title") { db in
            try db.execute(sql: "ALTER TABLE http_cache_download_state ADD COLUMN displayTitle TEXT")
        }
        return migrator
    }

    /// Exact table & index DDL for all 22 Animeko SQLite tables.
    public static let initialDDLStatements: [String] = [
        // 1. search_history
        """
        CREATE TABLE IF NOT EXISTS `search_history` (
            `sequence` INTEGER PRIMARY KEY AUTOINCREMENT NOT NULL,
            `content` TEXT NOT NULL
        )
        """,
        "CREATE UNIQUE INDEX IF NOT EXISTS `distinct_content` ON `search_history` (`content`)",
        "CREATE INDEX IF NOT EXISTS `sequence_desc` ON `search_history` (`sequence` DESC)",

        // 2. search_tag
        """
        CREATE TABLE IF NOT EXISTS `search_tag` (
            `id` INTEGER PRIMARY KEY AUTOINCREMENT NOT NULL,
            `content` TEXT NOT NULL,
            `useCount` INTEGER NOT NULL
        )
        """,

        // 3. subject_collection
        """
        CREATE TABLE IF NOT EXISTS `subject_collection` (
            `subjectId` INTEGER NOT NULL,
            `name` TEXT NOT NULL,
            `nameCn` TEXT NOT NULL,
            `summary` TEXT NOT NULL,
            `nsfw` INTEGER NOT NULL,
            `imageLarge` TEXT NOT NULL,
            `imageThumb` TEXT NOT NULL DEFAULT '',
            `totalEpisodes` INTEGER NOT NULL,
            `airDate` INTEGER NOT NULL,
            `aliases` BLOB NOT NULL,
            `tags` BLOB NOT NULL,
            `completeDate` INTEGER NOT NULL,
            `collectionType` TEXT NOT NULL,
            `tmdbArt` BLOB,
            `lastUpdated` INTEGER NOT NULL DEFAULT 0,
            `lastFetched` INTEGER NOT NULL DEFAULT 0,
            `cachedStaffUpdated` INTEGER NOT NULL DEFAULT 0,
            `cachedCharactersUpdated` INTEGER NOT NULL DEFAULT 0,
            `collection_stats_wish` INTEGER NOT NULL,
            `collection_stats_doing` INTEGER NOT NULL,
            `collection_stats_done` INTEGER NOT NULL,
            `collection_stats_onHold` INTEGER NOT NULL,
            `collection_stats_dropped` INTEGER NOT NULL,
            `rating_rank` INTEGER NOT NULL,
            `rating_total` INTEGER NOT NULL,
            `rating_score` TEXT NOT NULL,
            `rating_count_s1` INTEGER NOT NULL,
            `rating_count_s2` INTEGER NOT NULL,
            `rating_count_s3` INTEGER NOT NULL,
            `rating_count_s4` INTEGER NOT NULL,
            `rating_count_s5` INTEGER NOT NULL,
            `rating_count_s6` INTEGER NOT NULL,
            `rating_count_s7` INTEGER NOT NULL,
            `rating_count_s8` INTEGER NOT NULL,
            `rating_count_s9` INTEGER NOT NULL,
            `rating_count_s10` INTEGER NOT NULL,
            `self_rating_score` INTEGER NOT NULL,
            `self_rating_comment` TEXT,
            `self_rating_tags` BLOB NOT NULL,
            `self_rating_isPrivate` INTEGER NOT NULL,
            `recurrence_startTime` INTEGER,
            `recurrence_interval` TEXT,
            `relations_seriesMainSubjectIds` BLOB NOT NULL DEFAULT '[]',
            `relations_seriesMainSubjectNames` BLOB NOT NULL DEFAULT '[]',
            `relations_sequelSubjects` BLOB NOT NULL DEFAULT '[]',
            `relations_sequelSubjectNames` BLOB NOT NULL DEFAULT '[]',
            `relations_splitSeason` BLOB,
            PRIMARY KEY(`subjectId`)
        )
        """,
        "CREATE INDEX IF NOT EXISTS `index_subject_collection_lastUpdated` ON `subject_collection` (`lastUpdated` DESC)",

        // 4. episode_collection
        """
        CREATE TABLE IF NOT EXISTS `episode_collection` (
            `subjectId` INTEGER NOT NULL,
            `episodeId` INTEGER NOT NULL,
            `episodeType` TEXT,
            `name` TEXT NOT NULL,
            `nameCn` TEXT NOT NULL,
            `airDate` INTEGER NOT NULL,
            `comment` INTEGER NOT NULL,
            `desc` TEXT NOT NULL,
            `sort` TEXT NOT NULL,
            `sortNumber` REAL NOT NULL DEFAULT 3.4028235e38,
            `ep` TEXT,
            `imageMedium` TEXT,
            `imageLarge` TEXT,
            `selfCollectionType` TEXT NOT NULL,
            `lastFetched` INTEGER NOT NULL,
            PRIMARY KEY(`episodeId`),
            FOREIGN KEY(`subjectId`) REFERENCES `subject_collection`(`subjectId`) ON UPDATE NO ACTION ON DELETE CASCADE
        )
        """,
        "CREATE UNIQUE INDEX IF NOT EXISTS `index_episode_collection_subjectId_episodeId` ON `episode_collection` (`subjectId`, `episodeId`)",
        "CREATE INDEX IF NOT EXISTS `index_episode_collection_sortNumber_sort` ON `episode_collection` (`sortNumber` ASC, `sort` ASC)",

        // 5. person
        """
        CREATE TABLE IF NOT EXISTS `person` (
            `personId` INTEGER NOT NULL,
            `name` TEXT NOT NULL,
            `nameCn` TEXT NOT NULL,
            `imageLarge` TEXT NOT NULL,
            `imageMedium` TEXT NOT NULL,
            `type` INTEGER NOT NULL,
            `summary` TEXT NOT NULL,
            PRIMARY KEY(`personId`)
        )
        """,

        // 6. subject_person
        """
        CREATE TABLE IF NOT EXISTS `subject_person` (
            `subjectId` INTEGER NOT NULL,
            `index` INTEGER NOT NULL,
            `personId` INTEGER NOT NULL,
            `position` INTEGER NOT NULL,
            PRIMARY KEY(`subjectId`, `personId`, `position`),
            FOREIGN KEY(`subjectId`) REFERENCES `subject_collection`(`subjectId`) ON UPDATE NO ACTION ON DELETE CASCADE DEFERRABLE INITIALLY DEFERRED,
            FOREIGN KEY(`personId`) REFERENCES `person`(`personId`) ON UPDATE NO ACTION ON DELETE RESTRICT DEFERRABLE INITIALLY DEFERRED
        )
        """,
        "CREATE INDEX IF NOT EXISTS `index_subject_person_personId` ON `subject_person` (`personId` ASC)",

        // 7. character
        """
        CREATE TABLE IF NOT EXISTS `character` (
            `characterId` INTEGER NOT NULL,
            `name` TEXT NOT NULL,
            `nameCn` TEXT NOT NULL,
            `imageLarge` TEXT NOT NULL,
            `imageMedium` TEXT NOT NULL,
            PRIMARY KEY(`characterId`)
        )
        """,

        // 8. subject_character
        """
        CREATE TABLE IF NOT EXISTS `subject_character` (
            `subjectId` INTEGER NOT NULL,
            `index` INTEGER NOT NULL,
            `characterId` INTEGER NOT NULL,
            `role` INTEGER NOT NULL,
            PRIMARY KEY(`subjectId`, `characterId`),
            FOREIGN KEY(`subjectId`) REFERENCES `subject_collection`(`subjectId`) ON UPDATE NO ACTION ON DELETE CASCADE DEFERRABLE INITIALLY DEFERRED,
            FOREIGN KEY(`characterId`) REFERENCES `character`(`characterId`) ON UPDATE NO ACTION ON DELETE RESTRICT DEFERRABLE INITIALLY DEFERRED
        )
        """,
        "CREATE INDEX IF NOT EXISTS `index_subject_character_subjectId` ON `subject_character` (`subjectId` ASC)",
        "CREATE INDEX IF NOT EXISTS `index_subject_character_characterId` ON `subject_character` (`characterId` ASC)",

        // 9. character_actor
        """
        CREATE TABLE IF NOT EXISTS `character_actor` (
            `characterId` INTEGER NOT NULL,
            `actorPersonId` INTEGER NOT NULL,
            PRIMARY KEY(`characterId`),
            FOREIGN KEY(`characterId`) REFERENCES `character`(`characterId`) ON UPDATE NO ACTION ON DELETE CASCADE DEFERRABLE INITIALLY DEFERRED,
            FOREIGN KEY(`actorPersonId`) REFERENCES `person`(`personId`) ON UPDATE NO ACTION ON DELETE RESTRICT DEFERRABLE INITIALLY DEFERRED
        )
        """,
        "CREATE UNIQUE INDEX IF NOT EXISTS `index_character_actor_characterId_actorPersonId` ON `character_actor` (`characterId`, `actorPersonId`)",
        "CREATE INDEX IF NOT EXISTS `index_character_actor_actorPersonId` ON `character_actor` (`actorPersonId` ASC)",

        // 10. subject_review
        """
        CREATE TABLE IF NOT EXISTS `subject_review` (
            `subjectId` INTEGER NOT NULL,
            `authorId` INTEGER NOT NULL,
            `authorNickname` TEXT NOT NULL,
            `authorAvatarUrl` TEXT,
            `updatedAt` INTEGER NOT NULL,
            `rating` INTEGER NOT NULL,
            `content` TEXT NOT NULL,
            PRIMARY KEY(`subjectId`, `authorId`),
            FOREIGN KEY(`subjectId`) REFERENCES `subject_collection`(`subjectId`) ON UPDATE NO ACTION ON DELETE CASCADE
        )
        """,
        "CREATE INDEX IF NOT EXISTS `index_subject_review_subjectId` ON `subject_review` (`subjectId` ASC)",
        "CREATE INDEX IF NOT EXISTS `index_updatedAt_desc` ON `subject_review` (`updatedAt` DESC)",
        "CREATE INDEX IF NOT EXISTS `index_updatedAt_asc` ON `subject_review` (`updatedAt` ASC)",
        "CREATE INDEX IF NOT EXISTS `index_rating_desc` ON `subject_review` (`rating` DESC)",
        "CREATE INDEX IF NOT EXISTS `index_rating_asc` ON `subject_review` (`rating` ASC)",

        // 11. episode_comment
        """
        CREATE TABLE IF NOT EXISTS `episode_comment` (
            `episodeId` INTEGER NOT NULL,
            `commentId` TEXT NOT NULL,
            `authorId` TEXT NOT NULL,
            `parentCommentId` TEXT,
            `authorNickname` TEXT NOT NULL,
            `authorAvatarUrl` TEXT,
            `createdAt` INTEGER NOT NULL,
            `content` TEXT NOT NULL,
            PRIMARY KEY(`commentId`),
            FOREIGN KEY(`episodeId`) REFERENCES `episode_collection`(`episodeId`) ON UPDATE NO ACTION ON DELETE CASCADE,
            FOREIGN KEY(`parentCommentId`) REFERENCES `episode_comment`(`commentId`) ON UPDATE NO ACTION ON DELETE CASCADE DEFERRABLE INITIALLY DEFERRED
        )
        """,
        "CREATE INDEX IF NOT EXISTS `index_episode_comment_episodeId` ON `episode_comment` (`episodeId`)",
        "CREATE INDEX IF NOT EXISTS `index_episode_comment_parentCommentId` ON `episode_comment` (`parentCommentId`)",

        // 12. web_search_session_cache
        """
        CREATE TABLE IF NOT EXISTS `web_search_session_cache` (
            `id` INTEGER PRIMARY KEY AUTOINCREMENT NOT NULL,
            `requesterSubjectId` INTEGER,
            `mediaSourceId` TEXT NOT NULL,
            `subjectName` TEXT NOT NULL,
            `subjectPageName` TEXT NOT NULL,
            `subjectInternalId` TEXT NOT NULL,
            `subjectUrl` TEXT NOT NULL,
            `subjectPartialUrl` TEXT NOT NULL,
            `channel` TEXT NOT NULL,
            `episodeName` TEXT NOT NULL,
            `episodeSortOrEp` TEXT,
            `playUrl` TEXT NOT NULL,
            `cachedAt` INTEGER NOT NULL,
            `expiresAt` INTEGER NOT NULL
        )
        """,
        "CREATE UNIQUE INDEX IF NOT EXISTS `index_web_search_session_cache_requesterSubjectId_mediaSourceId_subjectName_subjectUrl_channel_episodeName` ON `web_search_session_cache` (`requesterSubjectId`, `mediaSourceId`, `subjectName`, `subjectUrl`, `channel`, `episodeName`)",
        "CREATE INDEX IF NOT EXISTS `index_web_search_session_cache_requesterSubjectId_mediaSourceId_subjectName` ON `web_search_session_cache` (`requesterSubjectId`, `mediaSourceId`, `subjectName`)",

        // 13. torrent_cache
        """
        CREATE TABLE IF NOT EXISTS `torrent_cache` (
            `mediaId` TEXT NOT NULL,
            `torrentData` BLOB NOT NULL,
            `relativeDir` TEXT NOT NULL,
            `completed` INTEGER NOT NULL,
            `pathInTorrent` TEXT NOT NULL,
            `downloadSize` INTEGER NOT NULL,
            `uploadSize` INTEGER NOT NULL,
            PRIMARY KEY(`mediaId`)
        )
        """,
        "CREATE UNIQUE INDEX IF NOT EXISTS `index_torrent_cache_mediaId` ON `torrent_cache` (`mediaId`)",

        // 14. torrent_cache_episode
        """
        CREATE TABLE IF NOT EXISTS `torrent_cache_episode` (
            `mediaId` TEXT NOT NULL,
            `episodeId` TEXT NOT NULL,
            `completed` INTEGER NOT NULL,
            `pathInTorrent` TEXT NOT NULL,
            `downloadSize` INTEGER NOT NULL,
            `uploadSize` INTEGER NOT NULL,
            PRIMARY KEY(`mediaId`, `episodeId`)
        )
        """,

        // 15. http_cache_download_state
        """
        CREATE TABLE IF NOT EXISTS `http_cache_download_state` (
            `downloadId` TEXT NOT NULL,
            `url` TEXT NOT NULL,
            `path` TEXT NOT NULL,
            `segments` BLOB NOT NULL,
            `totalSegments` INTEGER NOT NULL,
            `downloadedBytes` INTEGER NOT NULL,
            `timestamp` INTEGER NOT NULL,
            `status` INTEGER NOT NULL,
            `segmentDir` TEXT NOT NULL,
            `requestHeaders` BLOB NOT NULL,
            `mediaType` TEXT NOT NULL,
            `error_code` TEXT,
            `error_technicalMessage` TEXT,
            PRIMARY KEY(`downloadId`)
        )
        """,
        "CREATE UNIQUE INDEX IF NOT EXISTS `index_http_cache_download_state_downloadId` ON `http_cache_download_state` (`downloadId`)",

        // 16. danmaku
        """
        CREATE TABLE IF NOT EXISTS `danmaku` (
            `id` TEXT NOT NULL,
            `subjectId` INTEGER NOT NULL,
            `episodeId` INTEGER NOT NULL,
            `serviceId` TEXT NOT NULL,
            `presentationServiceId` TEXT NOT NULL,
            `senderId` TEXT NOT NULL,
            `content_playTimeMillis` INTEGER NOT NULL,
            `content_color` INTEGER NOT NULL,
            `content_text` TEXT NOT NULL,
            `content_location` TEXT NOT NULL,
            PRIMARY KEY(`id`),
            FOREIGN KEY(`subjectId`) REFERENCES `subject_collection`(`subjectId`) ON UPDATE NO ACTION ON DELETE CASCADE,
            FOREIGN KEY(`subjectId`, `episodeId`) REFERENCES `episode_collection`(`subjectId`, `episodeId`) ON UPDATE NO ACTION ON DELETE CASCADE
        )
        """,
        "CREATE INDEX IF NOT EXISTS `index_danmaku_id` ON `danmaku` (`id`)",
        "CREATE INDEX IF NOT EXISTS `index_danmaku_subjectId` ON `danmaku` (`subjectId`)",
        "CREATE INDEX IF NOT EXISTS `index_danmaku_subjectId_episodeId` ON `danmaku` (`subjectId`, `episodeId`)",

        // 17. filtered_danmaku_pool
        """
        CREATE TABLE IF NOT EXISTS `filtered_danmaku_pool` (
            `subjectId` INTEGER NOT NULL,
            `episodeId` INTEGER NOT NULL,
            `dandanplayEpisodeId` INTEGER NOT NULL,
            `isAutomatic` INTEGER NOT NULL,
            `snapshotId` INTEGER PRIMARY KEY AUTOINCREMENT NOT NULL,
            FOREIGN KEY(`subjectId`, `episodeId`) REFERENCES `episode_collection`(`subjectId`, `episodeId`) ON UPDATE NO ACTION ON DELETE CASCADE
        )
        """,
        "CREATE UNIQUE INDEX IF NOT EXISTS `index_filtered_danmaku_pool_subjectId_episodeId_dandanplayEpisodeId` ON `filtered_danmaku_pool` (`subjectId`, `episodeId`, `dandanplayEpisodeId`)",
        "CREATE INDEX IF NOT EXISTS `index_filtered_danmaku_pool_dandanplayEpisodeId` ON `filtered_danmaku_pool` (`dandanplayEpisodeId`)",

        // 18. filtered_danmaku_item
        """
        CREATE TABLE IF NOT EXISTS `filtered_danmaku_item` (
            `snapshotId` INTEGER NOT NULL,
            `id` TEXT NOT NULL,
            `serviceId` TEXT NOT NULL,
            `senderId` TEXT NOT NULL,
            `content_playTimeMillis` INTEGER NOT NULL,
            `content_color` INTEGER NOT NULL,
            `content_text` TEXT NOT NULL,
            `content_location` TEXT NOT NULL,
            PRIMARY KEY(`snapshotId`, `serviceId`, `id`),
            FOREIGN KEY(`snapshotId`) REFERENCES `filtered_danmaku_pool`(`snapshotId`) ON UPDATE NO ACTION ON DELETE CASCADE
        )
        """,

        // 19. preferred_web_media_source
        """
        CREATE TABLE IF NOT EXISTS `preferred_web_media_source` (
            `subjectId` INTEGER NOT NULL,
            `mediaSourceId` TEXT NOT NULL,
            PRIMARY KEY(`subjectId`),
            FOREIGN KEY(`subjectId`) REFERENCES `subject_collection`(`subjectId`) ON UPDATE NO ACTION ON DELETE CASCADE
        )
        """,
        "CREATE UNIQUE INDEX IF NOT EXISTS `index_preferred_web_media_source_subjectId` ON `preferred_web_media_source` (`subjectId`)",

        // 20. playback_history_record
        """
        CREATE TABLE IF NOT EXISTS `playback_history_record` (
            `episodeId` INTEGER NOT NULL,
            `positionMillis` INTEGER NOT NULL,
            `subjectId` INTEGER,
            `episodeSort` REAL,
            `subjectName` TEXT,
            `subjectImageUrl` TEXT,
            `episodeName` TEXT,
            `durationMillis` INTEGER,
            `updatedAtMillis` INTEGER NOT NULL,
            `deletedAtMillis` INTEGER,
            PRIMARY KEY(`episodeId`)
        )
        """,
        "CREATE UNIQUE INDEX IF NOT EXISTS `index_playback_history_record_episodeId` ON `playback_history_record` (`episodeId`)",
        "CREATE INDEX IF NOT EXISTS `index_playback_history_record_updatedAtMillis` ON `playback_history_record` (`updatedAtMillis`)",
        "CREATE INDEX IF NOT EXISTS `index_playback_history_record_deletedAtMillis` ON `playback_history_record` (`deletedAtMillis`)",

        // 21. playback_history_pending_op
        """
        CREATE TABLE IF NOT EXISTS `playback_history_pending_op` (
            `id` INTEGER PRIMARY KEY AUTOINCREMENT NOT NULL,
            `opType` TEXT NOT NULL,
            `episodeId` INTEGER NOT NULL,
            `subjectId` INTEGER,
            `episodeSort` REAL,
            `subjectName` TEXT,
            `subjectImageUrl` TEXT,
            `episodeName` TEXT,
            `positionMillis` INTEGER,
            `durationMillis` INTEGER,
            `updatedAtMillis` INTEGER,
            `deletedAtMillis` INTEGER
        )
        """,
        "CREATE UNIQUE INDEX IF NOT EXISTS `index_playback_history_pending_op_id` ON `playback_history_pending_op` (`id`)",
        "CREATE INDEX IF NOT EXISTS `index_playback_history_pending_op_episodeId` ON `playback_history_pending_op` (`episodeId`)",

        // 22. episode_collection_pending_op
        """
        CREATE TABLE IF NOT EXISTS `episode_collection_pending_op` (
            `id` INTEGER PRIMARY KEY AUTOINCREMENT NOT NULL,
            `subjectId` INTEGER NOT NULL,
            `episodeId` INTEGER NOT NULL,
            `collectionType` TEXT NOT NULL,
            `updatedAtMillis` INTEGER NOT NULL
        )
        """,
        "CREATE UNIQUE INDEX IF NOT EXISTS `index_episode_collection_pending_op_episodeId` ON `episode_collection_pending_op` (`episodeId`)",
    ]
}
