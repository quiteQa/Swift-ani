import Foundation
import GRDB

public struct SearchHistoryRecord: Codable, FetchableRecord, PersistableRecord, Equatable, Sendable {
    public static let databaseTableName = "search_history"
    public var sequence: Int64?
    public var content: String

    public init(sequence: Int64? = nil, content: String) {
        self.sequence = sequence
        self.content = content
    }
}

public struct SearchTagRecord: Codable, FetchableRecord, PersistableRecord, Equatable, Sendable {
    public static let databaseTableName = "search_tag"
    public var id: Int64?
    public var content: String
    public var useCount: Int

    public init(id: Int64? = nil, content: String, useCount: Int = 1) {
        self.id = id
        self.content = content
        self.useCount = useCount
    }
}

public struct PlaybackHistoryRecord: Codable, FetchableRecord, PersistableRecord, Equatable, Sendable {
    public static let databaseTableName = "playback_history_record"
    public var ownerId: String
    public var episodeId: Int64
    public var positionMillis: Int64
    public var subjectId: Int64?
    public var episodeSort: Double?
    public var subjectName: String?
    public var subjectImageUrl: String?
    public var episodeName: String?
    public var durationMillis: Int64?
    public var updatedAtMillis: Int64
    public var deletedAtMillis: Int64?

    public init(
        ownerId: String = "",
        episodeId: Int64,
        positionMillis: Int64,
        subjectId: Int64? = nil,
        episodeSort: Double? = nil,
        subjectName: String? = nil,
        subjectImageUrl: String? = nil,
        episodeName: String? = nil,
        durationMillis: Int64? = nil,
        updatedAtMillis: Int64,
        deletedAtMillis: Int64? = nil
    ) {
        self.ownerId = ownerId
        self.episodeId = episodeId
        self.positionMillis = positionMillis
        self.subjectId = subjectId
        self.episodeSort = episodeSort
        self.subjectName = subjectName
        self.subjectImageUrl = subjectImageUrl
        self.episodeName = episodeName
        self.durationMillis = durationMillis
        self.updatedAtMillis = updatedAtMillis
        self.deletedAtMillis = deletedAtMillis
    }
}

public struct PlaybackHistoryPendingOpRecord: Codable, FetchableRecord, PersistableRecord, Equatable, Sendable {
    public static let databaseTableName = "playback_history_pending_op"
    public var ownerId: String
    public var id: Int64?
    public var opType: String // "UPSERT" or "DELETE"
    public var episodeId: Int64
    public var subjectId: Int64?
    public var episodeSort: Double?
    public var subjectName: String?
    public var subjectImageUrl: String?
    public var episodeName: String?
    public var positionMillis: Int64?
    public var durationMillis: Int64?
    public var updatedAtMillis: Int64?
    public var deletedAtMillis: Int64?

    public init(
        id: Int64? = nil,
        ownerId: String = "",
        opType: String,
        episodeId: Int64,
        subjectId: Int64? = nil,
        episodeSort: Double? = nil,
        subjectName: String? = nil,
        subjectImageUrl: String? = nil,
        episodeName: String? = nil,
        positionMillis: Int64? = nil,
        durationMillis: Int64? = nil,
        updatedAtMillis: Int64? = nil,
        deletedAtMillis: Int64? = nil
    ) {
        self.id = id
        self.ownerId = ownerId
        self.opType = opType
        self.episodeId = episodeId
        self.subjectId = subjectId
        self.episodeSort = episodeSort
        self.subjectName = subjectName
        self.subjectImageUrl = subjectImageUrl
        self.episodeName = episodeName
        self.positionMillis = positionMillis
        self.durationMillis = durationMillis
        self.updatedAtMillis = updatedAtMillis
        self.deletedAtMillis = deletedAtMillis
    }
}

public struct EpisodeCollectionPendingOpRecord: Codable, FetchableRecord, PersistableRecord, Equatable, Sendable {
    public static let databaseTableName = "episode_collection_pending_op"
    public var ownerId: String
    public var id: Int64?
    public var subjectId: Int64
    public var episodeId: Int64
    public var collectionType: String
    public var updatedAtMillis: Int64

    public init(
        id: Int64? = nil,
        ownerId: String = "",
        subjectId: Int64,
        episodeId: Int64,
        collectionType: String,
        updatedAtMillis: Int64
    ) {
        self.id = id
        self.ownerId = ownerId
        self.subjectId = subjectId
        self.episodeId = episodeId
        self.collectionType = collectionType
        self.updatedAtMillis = updatedAtMillis
    }
}

public struct PreferredWebMediaSourceRecord: Codable, FetchableRecord, PersistableRecord, Equatable, Sendable {
    public static let databaseTableName = "preferred_web_media_source"
    public var subjectId: Int64
    public var mediaSourceId: String

    public init(subjectId: Int64, mediaSourceId: String) {
        self.subjectId = subjectId
        self.mediaSourceId = mediaSourceId
    }
}

public struct WebSearchSessionCacheRecord: Codable, FetchableRecord, PersistableRecord, Equatable, Sendable {
    public static let databaseTableName = "web_search_session_cache"
    public var id: Int64?
    public var requesterSubjectId: Int64?
    public var mediaSourceId: String
    public var subjectName: String
    public var subjectPageName: String
    public var subjectInternalId: String
    public var subjectUrl: String
    public var subjectPartialUrl: String
    public var channel: String
    public var episodeName: String
    public var episodeSortOrEp: String?
    public var playUrl: String
    public var cachedAt: Int64
    public var expiresAt: Int64

    public init(
        id: Int64? = nil,
        requesterSubjectId: Int64? = nil,
        mediaSourceId: String,
        subjectName: String,
        subjectPageName: String,
        subjectInternalId: String,
        subjectUrl: String,
        subjectPartialUrl: String,
        channel: String,
        episodeName: String,
        episodeSortOrEp: String? = nil,
        playUrl: String,
        cachedAt: Int64,
        expiresAt: Int64
    ) {
        self.id = id
        self.requesterSubjectId = requesterSubjectId
        self.mediaSourceId = mediaSourceId
        self.subjectName = subjectName
        self.subjectPageName = subjectPageName
        self.subjectInternalId = subjectInternalId
        self.subjectUrl = subjectUrl
        self.subjectPartialUrl = subjectPartialUrl
        self.channel = channel
        self.episodeName = episodeName
        self.episodeSortOrEp = episodeSortOrEp
        self.playUrl = playUrl
        self.cachedAt = cachedAt
        self.expiresAt = expiresAt
    }
}

public struct HttpCacheDownloadStateRecord: Codable, FetchableRecord, PersistableRecord, Equatable, Sendable {
    public static let databaseTableName = "http_cache_download_state"
    public var displayTitle: String?
    public var downloadId: String
    public var url: String
    public var path: String
    public var segments: Data
    public var totalSegments: Int
    public var downloadedBytes: Int64
    public var timestamp: Int64
    public var status: Int
    public var segmentDir: String
    public var requestHeaders: Data
    public var mediaType: String
    public var error_code: String?
    public var error_technicalMessage: String?

    public init(
        downloadId: String,
        url: String,
        path: String,
        segments: Data = Data("[]".utf8),
        totalSegments: Int = 0,
        downloadedBytes: Int64 = 0,
        timestamp: Int64,
        status: Int = 0,
        segmentDir: String,
        requestHeaders: Data = Data("{}".utf8),
        mediaType: String = "mp4",
        displayTitle: String? = nil,
        error_code: String? = nil,
        error_technicalMessage: String? = nil
    ) {
        self.downloadId = downloadId
        self.url = url
        self.path = path
        self.segments = segments
        self.totalSegments = totalSegments
        self.downloadedBytes = downloadedBytes
        self.timestamp = timestamp
        self.status = status
        self.segmentDir = segmentDir
        self.requestHeaders = requestHeaders
        self.mediaType = mediaType
        self.displayTitle = displayTitle
        self.error_code = error_code
        self.error_technicalMessage = error_technicalMessage
    }
}

public struct DanmakuRecord: Codable, FetchableRecord, PersistableRecord, Equatable, Sendable {
    public static let databaseTableName = "danmaku"
    public var id: String
    public var subjectId: Int64
    public var episodeId: Int64
    public var serviceId: String
    public var presentationServiceId: String
    public var senderId: String
    public var content_playTimeMillis: Int64
    public var content_color: Int
    public var content_text: String
    public var content_location: String

    public init(
        id: String,
        subjectId: Int64,
        episodeId: Int64,
        serviceId: String,
        presentationServiceId: String,
        senderId: String,
        content_playTimeMillis: Int64,
        content_color: Int,
        content_text: String,
        content_location: String
    ) {
        self.id = id
        self.subjectId = subjectId
        self.episodeId = episodeId
        self.serviceId = serviceId
        self.presentationServiceId = presentationServiceId
        self.senderId = senderId
        self.content_playTimeMillis = content_playTimeMillis
        self.content_color = content_color
        self.content_text = content_text
        self.content_location = content_location
    }
}
