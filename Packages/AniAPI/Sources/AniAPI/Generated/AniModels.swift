// Auto-generated from client/src/commonMain/gen/me/him188/ani/client/models.
// Regenerate via: node AnimekoSwift/Scripts/generate_ani_api_swift.mjs

import Foundation

public struct AniAddCollection: Codable, Equatable, Hashable, Sendable {
    public let opType: String
    public let subjectId: Int64
    public let collectionType: AniCollectionType
    public let rating: AniSelfRatingInfo?

    public init(
        opType: String,
        subjectId: Int64,
        collectionType: AniCollectionType,
        rating: AniSelfRatingInfo? = nil
    ) {
        self.opType = opType
        self.subjectId = subjectId
        self.collectionType = collectionType
        self.rating = rating
    }
}

public struct AniAiringScheduleForDate: Codable, Equatable, Hashable, Sendable {
    public let date: String
    public let list: [AniScheduledAnimeEpisode]

    public init(
        date: String,
        list: [AniScheduledAnimeEpisode]
    ) {
        self.date = date
        self.list = list
    }
}

public struct AniAniExternalAccount: Codable, Equatable, Hashable, Sendable {
    public let provider: String
    public let username: String?

    public init(
        provider: String,
        username: String? = nil
    ) {
        self.provider = provider
        self.username = username
    }
}

public struct AniAniSelfUser: Codable, Equatable, Hashable, Sendable {
    public let id: String
    public let nickname: String
    public let hasPassword: Bool
    public let isBangumiSessionValid: Bool
    public let externalAccounts: [AniAniExternalAccount]
    public let email: String?
    public let smallAvatar: String?
    public let mediumAvatar: String?
    public let largeAvatar: String?
    public let registerTime: Int64?
    public let lastLoginTime: Int64?
    public let clientVersion: String?
    public let bangumiUsername: String?

    public init(
        id: String,
        nickname: String,
        hasPassword: Bool,
        isBangumiSessionValid: Bool,
        externalAccounts: [AniAniExternalAccount],
        email: String? = nil,
        smallAvatar: String? = nil,
        mediumAvatar: String? = nil,
        largeAvatar: String? = nil,
        registerTime: Int64? = nil,
        lastLoginTime: Int64? = nil,
        clientVersion: String? = nil,
        bangumiUsername: String? = nil
    ) {
        self.id = id
        self.nickname = nickname
        self.hasPassword = hasPassword
        self.isBangumiSessionValid = isBangumiSessionValid
        self.externalAccounts = externalAccounts
        self.email = email
        self.smallAvatar = smallAvatar
        self.mediumAvatar = mediumAvatar
        self.largeAvatar = largeAvatar
        self.registerTime = registerTime
        self.lastLoginTime = lastLoginTime
        self.clientVersion = clientVersion
        self.bangumiUsername = bangumiUsername
    }
}

public struct AniAniTokens: Codable, Equatable, Hashable, Sendable {
    public let accessToken: String
    public let refreshToken: String
    public let expiresAtMillis: Int64
    public let bangumiAccessToken: String?

    public init(
        accessToken: String,
        refreshToken: String,
        expiresAtMillis: Int64,
        bangumiAccessToken: String? = nil
    ) {
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.expiresAtMillis = expiresAtMillis
        self.bangumiAccessToken = bangumiAccessToken
    }
}

public struct AniAnimeRecurrence: Codable, Equatable, Hashable, Sendable {
    public let startTime: String
    public let intervalMillis: Int64

    public init(
        startTime: String,
        intervalMillis: Int64
    ) {
        self.startTime = startTime
        self.intervalMillis = intervalMillis
    }
}

public struct AniAnimeSchedule: Codable, Equatable, Hashable, Sendable {
    public let seasonId: AniAnimeSeasonId
    public let list: [AniOnAirAnimeInfo]

    public init(
        seasonId: AniAnimeSeasonId,
        list: [AniOnAirAnimeInfo]
    ) {
        self.seasonId = seasonId
        self.list = list
    }
}

public enum AniAnimeSeason: String, Codable, Equatable, Hashable, CaseIterable, Sendable {
    case winter = "WINTER"
    case spring = "SPRING"
    case summer = "SUMMER"
    case autumn = "AUTUMN"
}

public struct AniAnimeSeasonId: Codable, Equatable, Hashable, Sendable {
    public let year: Int
    public let season: AniAnimeSeason
    public let id: String

    public init(
        year: Int,
        season: AniAnimeSeason,
        id: String
    ) {
        self.year = year
        self.season = season
        self.id = id
    }
}

public struct AniAnimeSeasonIdList: Codable, Equatable, Hashable, Sendable {
    public let list: [AniAnimeSeasonId]

    public init(
        list: [AniAnimeSeasonId]
    ) {
        self.list = list
    }
}

public struct AniAnnouncement: Codable, Equatable, Hashable, Sendable {
    public let id: String
    public let tag: String
    public let title: String
    public let body: String
    public let pinned: Bool
    public let publishedAtMillis: Int64
    public let linkUrl: String?
    public let read: Bool?

    public init(
        id: String,
        tag: String,
        title: String,
        body: String,
        pinned: Bool,
        publishedAtMillis: Int64,
        linkUrl: String? = nil,
        read: Bool? = nil
    ) {
        self.id = id
        self.tag = tag
        self.title = title
        self.body = body
        self.pinned = pinned
        self.publishedAtMillis = publishedAtMillis
        self.linkUrl = linkUrl
        self.read = read
    }
}

public struct AniAnnouncementPage: Codable, Equatable, Hashable, Sendable {
    public let items: [AniAnnouncement]
    public let nextCursor: String?

    public init(
        items: [AniAnnouncement],
        nextCursor: String? = nil
    ) {
        self.items = items
        self.nextCursor = nextCursor
    }
}

public struct AniAnonymousBangumiUserToken: Codable, Equatable, Hashable, Sendable {
    public let accessToken: String
    public let refreshToken: String
    public let expiresIn: Int64

    public init(
        accessToken: String,
        refreshToken: String,
        expiresIn: Int64
    ) {
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.expiresIn = expiresIn
    }
}

public struct AniAutoSkipRuleCalculatorAutoSkipRule: Codable, Equatable, Hashable, Sendable {
    public let timeMs: Int64

    public init(
        timeMs: Int64
    ) {
        self.timeMs = timeMs
    }
}

public struct AniAutoSkipRuleCalculatorAutoSkipRules: Codable, Equatable, Hashable, Sendable {
    public let rules: [AniAutoSkipRuleCalculatorAutoSkipRule]

    public init(
        rules: [AniAutoSkipRuleCalculatorAutoSkipRule]
    ) {
        self.rules = rules
    }
}

public struct AniBangumiAutoMerged: Codable, Equatable, Hashable, Sendable {
    public let subjectId: Int64
    public let fieldType: AniBangumiConflictFieldType
    public let side: AniBangumiMergeSide
    public let isNew: Bool
    public let subjectName: String?
    public let subjectNameCn: String?
    public let collectionType: AniCollectionType?
    public let rating: AniSelfRatingInfo?
    public let watchedEpisodeSorts: [String]?
    public let unwatchedEpisodeSorts: [String]?

    public init(
        subjectId: Int64,
        fieldType: AniBangumiConflictFieldType,
        side: AniBangumiMergeSide,
        isNew: Bool,
        subjectName: String? = nil,
        subjectNameCn: String? = nil,
        collectionType: AniCollectionType? = nil,
        rating: AniSelfRatingInfo? = nil,
        watchedEpisodeSorts: [String]? = nil,
        unwatchedEpisodeSorts: [String]? = nil
    ) {
        self.subjectId = subjectId
        self.fieldType = fieldType
        self.side = side
        self.isNew = isNew
        self.subjectName = subjectName
        self.subjectNameCn = subjectNameCn
        self.collectionType = collectionType
        self.rating = rating
        self.watchedEpisodeSorts = watchedEpisodeSorts
        self.unwatchedEpisodeSorts = unwatchedEpisodeSorts
    }
}

public enum AniBangumiConflictFieldType: String, Codable, Equatable, Hashable, CaseIterable, Sendable {
    case collection = "COLLECTION"
    case rating = "RATING"
    case episode = "EPISODE"
}

public struct AniBangumiConflictResolution: Codable, Equatable, Hashable, Sendable {
    public let subjectId: Int64
    public let fieldType: AniBangumiConflictFieldType
    public let side: AniBangumiMergeSide

    public init(
        subjectId: Int64,
        fieldType: AniBangumiConflictFieldType,
        side: AniBangumiMergeSide
    ) {
        self.subjectId = subjectId
        self.fieldType = fieldType
        self.side = side
    }
}

public enum AniBangumiFullSyncState: String, Codable, Equatable, Hashable, CaseIterable, Sendable {
    case preparing = "PREPARING"
    case fetchingSubjects = "FETCHING_SUBJECTS"
    case fetchingEpisodes = "FETCHING_EPISODES"
    case insertingDatabase = "INSERTING_DATABASE"
    case finishing = "FINISHING"
    case finished = "FINISHED"
}

public struct AniBangumiLoginRequest: Codable, Equatable, Hashable, Sendable {
    public let bangumiToken: String
    public let clientVersion: String?
    public let clientOS: String?
    public let clientArch: String?

    public init(
        bangumiToken: String,
        clientVersion: String? = nil,
        clientOS: String? = nil,
        clientArch: String? = nil
    ) {
        self.bangumiToken = bangumiToken
        self.clientVersion = clientVersion
        self.clientOS = clientOS
        self.clientArch = clientArch
    }
}

public struct AniBangumiLoginResponse: Codable, Equatable, Hashable, Sendable {
    public let token: String
    public let user: AniAniSelfUser

    public init(
        token: String,
        user: AniAniSelfUser
    ) {
        self.token = token
        self.user = user
    }
}

public enum AniBangumiMergeSide: String, Codable, Equatable, Hashable, CaseIterable, Sendable {
    case animeko = "ANIMEKO"
    case bangumi = "BANGUMI"
}

public struct AniBangumiMergeState: Codable, Equatable, Hashable, Sendable {
    public let conflicts: [AniBangumiSyncConflict]
    public let autoMerged: [AniBangumiAutoMerged]
    public let autoMergedTotal: Int
    public let syncInProgress: Bool
    public let lastSyncedAt: String?

    public init(
        conflicts: [AniBangumiSyncConflict],
        autoMerged: [AniBangumiAutoMerged],
        autoMergedTotal: Int,
        syncInProgress: Bool,
        lastSyncedAt: String? = nil
    ) {
        self.conflicts = conflicts
        self.autoMerged = autoMerged
        self.autoMergedTotal = autoMergedTotal
        self.syncInProgress = syncInProgress
        self.lastSyncedAt = lastSyncedAt
    }
}

public struct AniBangumiMergeSummary: Codable, Equatable, Hashable, Sendable {
    public let conflictCount: Int
    public let autoMergedTotal: Int
    public let syncInProgress: Bool
    public let lastSyncedAt: String?

    public init(
        conflictCount: Int,
        autoMergedTotal: Int,
        syncInProgress: Bool,
        lastSyncedAt: String? = nil
    ) {
        self.conflictCount = conflictCount
        self.autoMergedTotal = autoMergedTotal
        self.syncInProgress = syncInProgress
        self.lastSyncedAt = lastSyncedAt
    }
}

public struct AniBangumiSyncCommandEntity: Codable, Equatable, Hashable, Sendable {
    public let id: String
    public let op: AniBangumiSyncOp
    public let createdAt: String

    public init(
        id: String,
        op: AniBangumiSyncOp,
        createdAt: String
    ) {
        self.id = id
        self.op = op
        self.createdAt = createdAt
    }
}

public struct AniBangumiSyncConflict: Codable, Equatable, Hashable, Sendable {
    public let subjectId: Int64
    public let detectedAt: String
    public let fields: [AniBangumiSyncConflictField]
    public let subjectName: String?
    public let subjectNameCn: String?
    public let animekoUpdatedAt: String?
    public let bangumiUpdatedAt: String?

    public init(
        subjectId: Int64,
        detectedAt: String,
        fields: [AniBangumiSyncConflictField],
        subjectName: String? = nil,
        subjectNameCn: String? = nil,
        animekoUpdatedAt: String? = nil,
        bangumiUpdatedAt: String? = nil
    ) {
        self.subjectId = subjectId
        self.detectedAt = detectedAt
        self.fields = fields
        self.subjectName = subjectName
        self.subjectNameCn = subjectNameCn
        self.animekoUpdatedAt = animekoUpdatedAt
        self.bangumiUpdatedAt = bangumiUpdatedAt
    }
}

public struct AniBangumiSyncConflictField: Codable, Equatable, Hashable, Sendable {
    public let fieldType: AniBangumiConflictFieldType
    public let animekoCollectionType: AniCollectionType?
    public let bangumiCollectionType: AniCollectionType?
    public let animekoRating: AniSelfRatingInfo?
    public let bangumiRating: AniSelfRatingInfo?

    public init(
        fieldType: AniBangumiConflictFieldType,
        animekoCollectionType: AniCollectionType? = nil,
        bangumiCollectionType: AniCollectionType? = nil,
        animekoRating: AniSelfRatingInfo? = nil,
        bangumiRating: AniSelfRatingInfo? = nil
    ) {
        self.fieldType = fieldType
        self.animekoCollectionType = animekoCollectionType
        self.bangumiCollectionType = bangumiCollectionType
        self.animekoRating = animekoRating
        self.bangumiRating = bangumiRating
    }
}

public struct AniBangumiSyncError: Codable, Equatable, Hashable, Sendable {
    public let stageName: String
    public let extraInfo: String
    public let exception: String?

    public init(
        stageName: String,
        extraInfo: String,
        exception: String? = nil
    ) {
        self.stageName = stageName
        self.extraInfo = extraInfo
        self.exception = exception
    }
}

public struct AniBangumiSyncOp: Codable, Equatable, Hashable, Sendable {
    public let opType: String
    public let subjectId: Int64
    public let collectionType: AniCollectionType
    public let episodeId: Int64
    public let rating: AniSelfRatingInfo?
    public let episodeCollectionType: AniEpisodeCollectionType?

    public init(
        opType: String,
        subjectId: Int64,
        collectionType: AniCollectionType,
        episodeId: Int64,
        rating: AniSelfRatingInfo? = nil,
        episodeCollectionType: AniEpisodeCollectionType? = nil
    ) {
        self.opType = opType
        self.subjectId = subjectId
        self.collectionType = collectionType
        self.episodeId = episodeId
        self.rating = rating
        self.episodeCollectionType = episodeCollectionType
    }
}

public struct AniBangumiSyncStateEntity: Codable, Equatable, Hashable, Sendable {
    public let state: AniBangumiFullSyncState?
    public let value: Int?
    public let error: AniBangumiSyncError?

    public init(
        state: AniBangumiFullSyncState? = nil,
        value: Int? = nil,
        error: AniBangumiSyncError? = nil
    ) {
        self.state = state
        self.value = value
        self.error = error
    }
}

public struct AniBangumiUserToken: Codable, Equatable, Hashable, Sendable {
    public let userId: Int
    public let expiresIn: Int64
    public let accessToken: String
    public let refreshToken: String

    public init(
        userId: Int,
        expiresIn: Int64,
        accessToken: String,
        refreshToken: String
    ) {
        self.userId = userId
        self.expiresIn = expiresIn
        self.accessToken = accessToken
        self.refreshToken = refreshToken
    }
}

public struct AniBatchGetSubjectRecurrenceResponse: Codable, Equatable, Hashable, Sendable {
    public let recurrences: [AniAnimeRecurrence]

    public init(
        recurrences: [AniAnimeRecurrence]
    ) {
        self.recurrences = recurrences
    }
}

public struct AniBatchUpdateEpisodeCollectionsRequest: Codable, Equatable, Hashable, Sendable {
    public let episodeIds: [Int64]
    public let episodeCollectionType: AniEpisodeCollectionTypeUpdate

    public init(
        episodeIds: [Int64],
        episodeCollectionType: AniEpisodeCollectionTypeUpdate
    ) {
        self.episodeIds = episodeIds
        self.episodeCollectionType = episodeCollectionType
    }
}

public struct AniCharacter: Codable, Equatable, Hashable, Sendable {
    public let id: Int64
    public let name: String
    public let nameCn: String
    public let imageLarge: String
    public let imageMedium: String
    public let actors: [AniPerson]

    public init(
        id: Int64,
        name: String,
        nameCn: String,
        imageLarge: String,
        imageMedium: String,
        actors: [AniPerson]
    ) {
        self.id = id
        self.name = name
        self.nameCn = nameCn
        self.imageLarge = imageLarge
        self.imageMedium = imageMedium
        self.actors = actors
    }
}

public struct AniCharacterDetails: Codable, Equatable, Hashable, Sendable {
    public let character: AniCharacter
    public let role: Int
    public let summary: String
    public let collects: Int
    public let commentCount: Int
    public let subjectCount: Int
    public let infobox: AniInfobox?

    public init(
        character: AniCharacter,
        role: Int,
        summary: String,
        collects: Int,
        commentCount: Int,
        subjectCount: Int,
        infobox: AniInfobox? = nil
    ) {
        self.character = character
        self.role = role
        self.summary = summary
        self.collects = collects
        self.commentCount = commentCount
        self.subjectCount = subjectCount
        self.infobox = infobox
    }
}

public struct AniCharacterSubject: Codable, Equatable, Hashable, Sendable {
    public let subject: AniSubjectSummary
    public let type: Int
    public let actors: [AniPerson]

    public init(
        subject: AniSubjectSummary,
        type: Int,
        actors: [AniPerson]
    ) {
        self.subject = subject
        self.type = type
        self.actors = actors
    }
}

public struct AniCharacterSubjectsPage: Codable, Equatable, Hashable, Sendable {
    public let total: Int
    public let items: [AniCharacterSubject]

    public init(
        total: Int,
        items: [AniCharacterSubject]
    ) {
        self.total = total
        self.items = items
    }
}

public enum AniCollectionType: String, Codable, Equatable, Hashable, CaseIterable, Sendable {
    case wish = "WISH"
    case done = "DONE"
    case doing = "DOING"
    case onHold = "ON_HOLD"
    case dropped = "DROPPED"
}

public enum AniCommentImageFailureCode: String, Codable, Equatable, Hashable, CaseIterable, Sendable {
    case unsupportedImage = "UNSUPPORTED_IMAGE"
    case tooLarge = "TOO_LARGE"
    case `internal` = "INTERNAL"
    case notFound = "NOT_FOUND"
}

public struct AniCommentImageInfo: Codable, Equatable, Hashable, Sendable {
    public let id: String
    public let status: AniCommentImageStatus
    public let url: String
    public let width: Int?
    public let height: Int?
    public let failureCode: AniCommentImageFailureCode?

    public init(
        id: String,
        status: AniCommentImageStatus,
        url: String,
        width: Int? = nil,
        height: Int? = nil,
        failureCode: AniCommentImageFailureCode? = nil
    ) {
        self.id = id
        self.status = status
        self.url = url
        self.width = width
        self.height = height
        self.failureCode = failureCode
    }
}

public enum AniCommentImageStatus: String, Codable, Equatable, Hashable, CaseIterable, Sendable {
    case processing = "PROCESSING"
    case ready = "READY"
    case failed = "FAILED"
}

public enum AniCommentReportReason: String, Codable, Equatable, Hashable, CaseIterable, Sendable {
    case spam = "spam"
    case harassment = "harassment"
    case spoiler = "spoiler"
    case nsfw = "nsfw"
    case illegal = "illegal"
    case other = "other"
}

public enum AniCommentReportTargetType: String, Codable, Equatable, Hashable, CaseIterable, Sendable {
    case episodeComment = "episode_comment"
    case subjectReview = "subject_review"
    case personComment = "person_comment"
    case characterComment = "character_comment"
}

public enum AniCommentVoteValue: String, Codable, Equatable, Hashable, CaseIterable, Sendable {
    case like = "like"
    case dislike = "dislike"
}

public struct AniConfirmQrLoginRequest: Codable, Equatable, Hashable, Sendable {
    public let approve: Bool

    public init(
        approve: Bool
    ) {
        self.approve = approve
    }
}

public struct AniCreateCharacterCommentRequest: Codable, Equatable, Hashable, Sendable {
    public let contentBbcode: String

    public init(
        contentBbcode: String
    ) {
        self.contentBbcode = contentBbcode
    }
}

public struct AniCreateCharacterReplyRequest: Codable, Equatable, Hashable, Sendable {
    public let contentBbcode: String

    public init(
        contentBbcode: String
    ) {
        self.contentBbcode = contentBbcode
    }
}

public struct AniCreateCommentReportRequest: Codable, Equatable, Hashable, Sendable {
    public let targetType: AniCommentReportTargetType
    public let targetId: String
    public let reason: AniCommentReportReason
    public let commentAuthorId: String?
    public let detail: String?
    public let contentSnapshot: String?
    public let subjectId: Int64?
    public let episodeId: Int64?

    public init(
        targetType: AniCommentReportTargetType,
        targetId: String,
        reason: AniCommentReportReason,
        commentAuthorId: String? = nil,
        detail: String? = nil,
        contentSnapshot: String? = nil,
        subjectId: Int64? = nil,
        episodeId: Int64? = nil
    ) {
        self.targetType = targetType
        self.targetId = targetId
        self.reason = reason
        self.commentAuthorId = commentAuthorId
        self.detail = detail
        self.contentSnapshot = contentSnapshot
        self.subjectId = subjectId
        self.episodeId = episodeId
    }
}

public struct AniCreateEpisodeCommentRequest: Codable, Equatable, Hashable, Sendable {
    public let contentBbcode: String

    public init(
        contentBbcode: String
    ) {
        self.contentBbcode = contentBbcode
    }
}

public struct AniCreateEpisodeReplyRequest: Codable, Equatable, Hashable, Sendable {
    public let contentBbcode: String

    public init(
        contentBbcode: String
    ) {
        self.contentBbcode = contentBbcode
    }
}

public struct AniCreatePersonCommentRequest: Codable, Equatable, Hashable, Sendable {
    public let contentBbcode: String

    public init(
        contentBbcode: String
    ) {
        self.contentBbcode = contentBbcode
    }
}

public struct AniCreatePersonReplyRequest: Codable, Equatable, Hashable, Sendable {
    public let contentBbcode: String

    public init(
        contentBbcode: String
    ) {
        self.contentBbcode = contentBbcode
    }
}

public struct AniCreateQrLoginRequest: Codable, Equatable, Hashable, Sendable {
    public let deviceName: String?

    public init(
        deviceName: String? = nil
    ) {
        self.deviceName = deviceName
    }
}

public struct AniDELETE: Codable, Equatable, Hashable, Sendable {
    public let episodeId: Int64
    public let deletedAt: String

    public init(
        episodeId: Int64,
        deletedAt: String
    ) {
        self.episodeId = episodeId
        self.deletedAt = deletedAt
    }
}

public struct AniDanmaku: Codable, Equatable, Hashable, Sendable {
    public let id: String
    public let senderId: String
    public let danmakuInfo: AniDanmakuInfo

    public init(
        id: String,
        senderId: String,
        danmakuInfo: AniDanmakuInfo
    ) {
        self.id = id
        self.senderId = senderId
        self.danmakuInfo = danmakuInfo
    }
}

public struct AniDanmakuGetResponse: Codable, Equatable, Hashable, Sendable {
    public let danmakuList: [AniDanmaku]

    public init(
        danmakuList: [AniDanmaku]
    ) {
        self.danmakuList = danmakuList
    }
}

public struct AniDanmakuInfo: Codable, Equatable, Hashable, Sendable {
    public let playTime: Int64
    public let color: Int
    public let text: String
    public let location: AniDanmakuLocation

    public init(
        playTime: Int64,
        color: Int,
        text: String,
        location: AniDanmakuLocation
    ) {
        self.playTime = playTime
        self.color = color
        self.text = text
        self.location = location
    }
}

public enum AniDanmakuLocation: String, Codable, Equatable, Hashable, CaseIterable, Sendable {
    case top = "TOP"
    case bottom = "BOTTOM"
    case normal = "NORMAL"
}

public enum AniDanmakuOrigin: String, Codable, Equatable, Hashable, CaseIterable, Sendable {
    case animeko = "ANIMEKO"
    case dandanplay = "DANDANPLAY"
    case bilibili = "BILIBILI"
    case acfun = "ACFUN"
    case tucao = "TUCAO"
    case baha = "BAHA"
}

public struct AniDanmakuPool: Codable, Equatable, Hashable, Sendable {
    public let status: AniDanmakuPoolStatus
    public let items: [AniDanmakuPoolItem]
    public let dandanplayEpisodeId: Int64?
    public let retryAfterSeconds: Int?

    public init(
        status: AniDanmakuPoolStatus,
        items: [AniDanmakuPoolItem],
        dandanplayEpisodeId: Int64? = nil,
        retryAfterSeconds: Int? = nil
    ) {
        self.status = status
        self.items = items
        self.dandanplayEpisodeId = dandanplayEpisodeId
        self.retryAfterSeconds = retryAfterSeconds
    }
}

public struct AniDanmakuPoolItem: Codable, Equatable, Hashable, Sendable {
    public let id: String
    public let playTime: Int64
    public let location: AniDanmakuLocation
    public let color: Int
    public let text: String
    public let origin: AniDanmakuOrigin
    public let senderId: String
    public let quality: Int?

    public init(
        id: String,
        playTime: Int64,
        location: AniDanmakuLocation,
        color: Int,
        text: String,
        origin: AniDanmakuOrigin,
        senderId: String,
        quality: Int? = nil
    ) {
        self.id = id
        self.playTime = playTime
        self.location = location
        self.color = color
        self.text = text
        self.origin = origin
        self.senderId = senderId
        self.quality = quality
    }
}

public enum AniDanmakuPoolStatus: String, Codable, Equatable, Hashable, CaseIterable, Sendable {
    case ready = "READY"
    case pending = "PENDING"
    case unmatched = "UNMATCHED"
    case unavailable = "UNAVAILABLE"
}

public struct AniDanmakuPostRequest: Codable, Equatable, Hashable, Sendable {
    public let danmakuInfo: AniDanmakuInfo

    public init(
        danmakuInfo: AniDanmakuInfo
    ) {
        self.danmakuInfo = danmakuInfo
    }
}

public struct AniDeleteCollection: Codable, Equatable, Hashable, Sendable {
    public let opType: String
    public let subjectId: Int64

    public init(
        opType: String,
        subjectId: Int64
    ) {
        self.opType = opType
        self.subjectId = subjectId
    }
}

public struct AniDeveloperVerificationRequest: Codable, Equatable, Hashable, Sendable {
    public let status: AniDeveloperVerificationRequestStatus
    public let createdAt: Int64
    public let message: String?
    public let pullRequestUrl: String?

    public init(
        status: AniDeveloperVerificationRequestStatus,
        createdAt: Int64,
        message: String? = nil,
        pullRequestUrl: String? = nil
    ) {
        self.status = status
        self.createdAt = createdAt
        self.message = message
        self.pullRequestUrl = pullRequestUrl
    }
}

public enum AniDeveloperVerificationRequestStatus: String, Codable, Equatable, Hashable, CaseIterable, Sendable {
    case pending = "PENDING"
    case approved = "APPROVED"
    case rejected = "REJECTED"
    case failed = "FAILED"
}

public struct AniDeveloperVerificationState: Codable, Equatable, Hashable, Sendable {
    public let enabled: Bool
    public let isDeveloper: Bool
    public let outstandingContributor: Bool
    public let validUntil: Int64?
    public let latestRequest: AniDeveloperVerificationRequest?
    public let nextApplyAt: Int64?

    public init(
        enabled: Bool,
        isDeveloper: Bool,
        outstandingContributor: Bool,
        validUntil: Int64? = nil,
        latestRequest: AniDeveloperVerificationRequest? = nil,
        nextApplyAt: Int64? = nil
    ) {
        self.enabled = enabled
        self.isDeveloper = isDeveloper
        self.outstandingContributor = outstandingContributor
        self.validUntil = validUntil
        self.latestRequest = latestRequest
        self.nextApplyAt = nextApplyAt
    }
}

public struct AniEditEmailRequest: Codable, Equatable, Hashable, Sendable {
    public let otpId: String
    public let otpValue: String

    public init(
        otpId: String,
        otpValue: String
    ) {
        self.otpId = otpId
        self.otpValue = otpValue
    }
}

public enum AniEmailLanguage: String, Codable, Equatable, Hashable, CaseIterable, Sendable {
    case en = "EN"
    case zhHans = "ZH_HANS"
    case zhHant = "ZH_HANT"
}

public struct AniEpisodeCollection: Codable, Equatable, Hashable, Sendable {
    public let episodeId: Int64
    public let subjectId: Int64
    public let sort: String
    public let type: AniEpisodeType
    public let name: String
    public let nameCn: String
    public let description: String
    public let ep: String?
    public let airdate: String?
    public let disc: Int?
    public let duration: String?
    public let imageMedium: String?
    public let imageLarge: String?
    public let collectionType: AniEpisodeCollectionType?

    public init(
        episodeId: Int64,
        subjectId: Int64,
        sort: String,
        type: AniEpisodeType,
        name: String,
        nameCn: String,
        description: String,
        ep: String? = nil,
        airdate: String? = nil,
        disc: Int? = nil,
        duration: String? = nil,
        imageMedium: String? = nil,
        imageLarge: String? = nil,
        collectionType: AniEpisodeCollectionType? = nil
    ) {
        self.episodeId = episodeId
        self.subjectId = subjectId
        self.sort = sort
        self.type = type
        self.name = name
        self.nameCn = nameCn
        self.description = description
        self.ep = ep
        self.airdate = airdate
        self.disc = disc
        self.duration = duration
        self.imageMedium = imageMedium
        self.imageLarge = imageLarge
        self.collectionType = collectionType
    }
}

public enum AniEpisodeCollectionType: String, Codable, Equatable, Hashable, CaseIterable, Sendable {
    case done = "DONE"
}

public enum AniEpisodeCollectionTypeUpdate: String, Codable, Equatable, Hashable, CaseIterable, Sendable {
    case notCollected = "NOT_COLLECTED"
    case done = "DONE"
}

public struct AniEpisodeComment: Codable, Equatable, Hashable, Sendable {
    public let id: String
    public let sourceCommentId: String
    public let episodeId: Int64
    public let contentBbcode: String
    public let createdAtMillis: Int64
    public let replyCount: Int
    public let briefReplies: [AniEpisodeCommentReply]
    public let reactions: [AniEpisodeCommentReaction]
    public let canReply: Bool
    public let source: AniEpisodeCommentSource
    public let likeCount: Int
    public let canDelete: Bool
    public let author: AniEpisodeCommentAuthor?
    public let selfVote: AniCommentVoteValue?

    public init(
        id: String,
        sourceCommentId: String,
        episodeId: Int64,
        contentBbcode: String,
        createdAtMillis: Int64,
        replyCount: Int,
        briefReplies: [AniEpisodeCommentReply],
        reactions: [AniEpisodeCommentReaction],
        canReply: Bool,
        source: AniEpisodeCommentSource,
        likeCount: Int,
        canDelete: Bool,
        author: AniEpisodeCommentAuthor? = nil,
        selfVote: AniCommentVoteValue? = nil
    ) {
        self.id = id
        self.sourceCommentId = sourceCommentId
        self.episodeId = episodeId
        self.contentBbcode = contentBbcode
        self.createdAtMillis = createdAtMillis
        self.replyCount = replyCount
        self.briefReplies = briefReplies
        self.reactions = reactions
        self.canReply = canReply
        self.source = source
        self.likeCount = likeCount
        self.canDelete = canDelete
        self.author = author
        self.selfVote = selfVote
    }
}

public struct AniEpisodeCommentAuthor: Codable, Equatable, Hashable, Sendable {
    public let id: String
    public let nickname: String?
    public let avatarUrl: String?

    public init(
        id: String,
        nickname: String? = nil,
        avatarUrl: String? = nil
    ) {
        self.id = id
        self.nickname = nickname
        self.avatarUrl = avatarUrl
    }
}

public struct AniEpisodeCommentReaction: Codable, Equatable, Hashable, Sendable {
    public let value: String
    public let count: Int
    public let selected: Bool

    public init(
        value: String,
        count: Int,
        selected: Bool
    ) {
        self.value = value
        self.count = count
        self.selected = selected
    }
}

public struct AniEpisodeCommentRepliesResponse: Codable, Equatable, Hashable, Sendable {
    public let total: Int
    public let items: [AniEpisodeCommentReply]
    public let nextCursor: String?

    public init(
        total: Int,
        items: [AniEpisodeCommentReply],
        nextCursor: String? = nil
    ) {
        self.total = total
        self.items = items
        self.nextCursor = nextCursor
    }
}

public struct AniEpisodeCommentReply: Codable, Equatable, Hashable, Sendable {
    public let id: String
    public let sourceCommentId: String
    public let episodeId: Int64
    public let contentBbcode: String
    public let createdAtMillis: Int64
    public let reactions: [AniEpisodeCommentReaction]
    public let likeCount: Int
    public let canDelete: Bool
    public let author: AniEpisodeCommentAuthor?
    public let parentId: String?
    public let replyToAuthor: AniEpisodeCommentAuthor?
    public let selfVote: AniCommentVoteValue?

    public init(
        id: String,
        sourceCommentId: String,
        episodeId: Int64,
        contentBbcode: String,
        createdAtMillis: Int64,
        reactions: [AniEpisodeCommentReaction],
        likeCount: Int,
        canDelete: Bool,
        author: AniEpisodeCommentAuthor? = nil,
        parentId: String? = nil,
        replyToAuthor: AniEpisodeCommentAuthor? = nil,
        selfVote: AniCommentVoteValue? = nil
    ) {
        self.id = id
        self.sourceCommentId = sourceCommentId
        self.episodeId = episodeId
        self.contentBbcode = contentBbcode
        self.createdAtMillis = createdAtMillis
        self.reactions = reactions
        self.likeCount = likeCount
        self.canDelete = canDelete
        self.author = author
        self.parentId = parentId
        self.replyToAuthor = replyToAuthor
        self.selfVote = selfVote
    }
}

public enum AniEpisodeCommentSource: String, Codable, Equatable, Hashable, CaseIterable, Sendable {
    case animeko = "animeko"
    case bangumi = "bangumi"
}

public struct AniEpisodeCommentsResponse: Codable, Equatable, Hashable, Sendable {
    public let total: Int64
    public let items: [AniEpisodeComment]
    public let bangumiUnavailable: Bool
    public let nextCursor: String?

    public init(
        total: Int64,
        items: [AniEpisodeComment],
        bangumiUnavailable: Bool,
        nextCursor: String? = nil
    ) {
        self.total = total
        self.items = items
        self.bangumiUnavailable = bangumiUnavailable
        self.nextCursor = nextCursor
    }
}

public enum AniEpisodeType: String, Codable, Equatable, Hashable, CaseIterable, Sendable {
    case main = "MAIN"
    case special = "SPECIAL"
    case op = "OP"
    case ed = "ED"
    case trailer = "TRAILER"
    case mad = "MAD"
    case other = "OTHER"
}

public struct AniFavourite: Codable, Equatable, Hashable, Sendable {
    public let wish: Int
    public let done: Int
    public let doing: Int
    public let onHold: Int
    public let dropped: Int

    public init(
        wish: Int,
        done: Int,
        doing: Int,
        onHold: Int,
        dropped: Int
    ) {
        self.wish = wish
        self.done = done
        self.doing = doing
        self.onHold = onHold
        self.dropped = dropped
    }
}

public struct AniGetCommentImagesResponse: Codable, Equatable, Hashable, Sendable {
    public let images: [AniCommentImageInfo]

    public init(
        images: [AniCommentImageInfo]
    ) {
        self.images = images
    }
}

public struct AniHomeRecommendationsResponse: Codable, Equatable, Hashable, Sendable {
    public let total: Int64
    public let items: [AniSubjectRecommendation]

    public init(
        total: Int64,
        items: [AniSubjectRecommendation]
    ) {
        self.total = total
        self.items = items
    }
}

public struct AniInfobox: Codable, Equatable, Hashable, Sendable {
    public let template: String
    public let fields: [AniInfoboxItem]

    public init(
        template: String,
        fields: [AniInfoboxItem]
    ) {
        self.template = template
        self.fields = fields
    }
}

public struct AniInfoboxItem: Codable, Equatable, Hashable, Sendable {
    public let key: String
    public let propertyValues: [AniInfoboxValue]

    public init(
        key: String,
        propertyValues: [AniInfoboxValue]
    ) {
        self.key = key
        self.propertyValues = propertyValues
    }

    private enum CodingKeys: String, CodingKey {
        case key
        case propertyValues = "values"
    }
}

public struct AniInfoboxValue: Codable, Equatable, Hashable, Sendable {
    public let v: String
    public let k: String?

    public init(
        v: String,
        k: String? = nil
    ) {
        self.v = v
        self.k = k
    }
}

public struct AniJoinWatchTogetherRoomRequest: Codable, Equatable, Hashable, Sendable {
    public let roomName: String
    public let password: String
    public let following: Bool?

    public init(
        roomName: String,
        password: String,
        following: Bool? = nil
    ) {
        self.roomName = roomName
        self.password = password
        self.following = following
    }
}

public struct AniLatestAiringSchedule: Codable, Equatable, Hashable, Sendable {
    public let list: [AniAiringScheduleForDate]

    public init(
        list: [AniAiringScheduleForDate]
    ) {
        self.list = list
    }
}

public struct AniLatestAnimeSchedules: Codable, Equatable, Hashable, Sendable {
    public let list: [AniAnimeSchedule]

    public init(
        list: [AniAnimeSchedule]
    ) {
        self.list = list
    }
}

public struct AniLatestVersionInfo: Codable, Equatable, Hashable, Sendable {
    public let version: String
    public let downloadUrlAlternativesMap: [String: [String]]
    public let publishTime: Int64
    public let qrcodeUrls: [String]

    public init(
        version: String,
        downloadUrlAlternativesMap: [String: [String]],
        publishTime: Int64,
        qrcodeUrls: [String]
    ) {
        self.version = version
        self.downloadUrlAlternativesMap = downloadUrlAlternativesMap
        self.publishTime = publishTime
        self.qrcodeUrls = qrcodeUrls
    }
}

public struct AniLeaveWatchTogetherRoomRequest: Codable, Equatable, Hashable, Sendable {
    public let sessionNonce: String

    public init(
        sessionNonce: String
    ) {
        self.sessionNonce = sessionNonce
    }
}

public struct AniLegacyPersonComment: Codable, Equatable, Hashable, Sendable {
    public let id: Int64
    public let content: String
    public let createdAt: String
    public let replyCount: Int
    public let author: AniEpisodeCommentAuthor?

    public init(
        id: Int64,
        content: String,
        createdAt: String,
        replyCount: Int,
        author: AniEpisodeCommentAuthor? = nil
    ) {
        self.id = id
        self.content = content
        self.createdAt = createdAt
        self.replyCount = replyCount
        self.author = author
    }
}

public struct AniLegacyPersonCommentsPage: Codable, Equatable, Hashable, Sendable {
    public let total: Int
    public let items: [AniLegacyPersonComment]

    public init(
        total: Int,
        items: [AniLegacyPersonComment]
    ) {
        self.total = total
        self.items = items
    }
}

public struct AniLightRelatedPersonInfo: Codable, Equatable, Hashable, Sendable {
    public let name: String
    public let position: Int

    public init(
        name: String,
        position: Int
    ) {
        self.name = name
        self.position = position
    }
}

public enum AniListSyncCommandsSortBy: String, Codable, Equatable, Hashable, CaseIterable, Sendable {
    case createdAtDesc = "CREATED_AT_DESC"
    case createdAtAsc = "CREATED_AT_ASC"
}

public struct AniLoginWithRefreshTokenRequest: Codable, Equatable, Hashable, Sendable {
    public let refreshToken: String

    public init(
        refreshToken: String
    ) {
        self.refreshToken = refreshToken
    }
}

public struct AniMarkAllAnnouncementsReadRequest: Codable, Equatable, Hashable, Sendable {
    public let beforeMillis: Int64?

    public init(
        beforeMillis: Int64? = nil
    ) {
        self.beforeMillis = beforeMillis
    }
}

public struct AniMarkAllNotificationsReadRequest: Codable, Equatable, Hashable, Sendable {
    public let category: String
    public let excludeTypes: [String]?
    public let beforeMillis: Int64?

    public init(
        category: String,
        excludeTypes: [String]? = nil,
        beforeMillis: Int64? = nil
    ) {
        self.category = category
        self.excludeTypes = excludeTypes
        self.beforeMillis = beforeMillis
    }
}

public struct AniMarkAnnouncementsReadRequest: Codable, Equatable, Hashable, Sendable {
    public let ids: [String]

    public init(
        ids: [String]
    ) {
        self.ids = ids
    }
}

public struct AniMarkNotificationsReadRequest: Codable, Equatable, Hashable, Sendable {
    public let ids: [String]

    public init(
        ids: [String]
    ) {
        self.ids = ids
    }
}

public struct AniNotification: Codable, Equatable, Hashable, Sendable {
    public let id: String
    public let type: String
    public let category: String
    public let createdAtMillis: Int64
    public let read: Bool
    public let title: String
    public let body: String?
    public let overline: String?
    public let icon: String?
    public let imageUrl: String?
    public let target: AniNotificationTarget?
    public let reportResult: AniNotificationReportResult?
    public let accountSecurity: AniNotificationAccountSecurity?
    public let system: AniNotificationSystem?
    public let commentReply: AniNotificationCommentReply?

    public init(
        id: String,
        type: String,
        category: String,
        createdAtMillis: Int64,
        read: Bool,
        title: String,
        body: String? = nil,
        overline: String? = nil,
        icon: String? = nil,
        imageUrl: String? = nil,
        target: AniNotificationTarget? = nil,
        reportResult: AniNotificationReportResult? = nil,
        accountSecurity: AniNotificationAccountSecurity? = nil,
        system: AniNotificationSystem? = nil,
        commentReply: AniNotificationCommentReply? = nil
    ) {
        self.id = id
        self.type = type
        self.category = category
        self.createdAtMillis = createdAtMillis
        self.read = read
        self.title = title
        self.body = body
        self.overline = overline
        self.icon = icon
        self.imageUrl = imageUrl
        self.target = target
        self.reportResult = reportResult
        self.accountSecurity = accountSecurity
        self.system = system
        self.commentReply = commentReply
    }
}

public struct AniNotificationAccountSecurity: Codable, Equatable, Hashable, Sendable {
    public let event: String
    public let occurredAtMillis: Int64
    public let provider: String?

    public init(
        event: String,
        occurredAtMillis: Int64,
        provider: String? = nil
    ) {
        self.event = event
        self.occurredAtMillis = occurredAtMillis
        self.provider = provider
    }
}

public struct AniNotificationCategoryUnreadCount: Codable, Equatable, Hashable, Sendable {
    public let category: String
    public let count: Int

    public init(
        category: String,
        count: Int
    ) {
        self.category = category
        self.count = count
    }
}

public struct AniNotificationCommentReply: Codable, Equatable, Hashable, Sendable {
    public let targetType: String
    public let replier: AniEpisodeCommentAuthor
    public let replyId: String
    public let rootCommentId: String
    public let parentCommentId: String
    public let contentBbcode: String
    public let createdAtMillis: Int64
    public let subjectId: Int64?
    public let subjectName: String?
    public let subjectNameCn: String?
    public let episodeId: Int64?
    public let episodeSort: String?
    public let personId: Int64?
    public let characterId: Int64?
    public let targetName: String?

    public init(
        targetType: String,
        replier: AniEpisodeCommentAuthor,
        replyId: String,
        rootCommentId: String,
        parentCommentId: String,
        contentBbcode: String,
        createdAtMillis: Int64,
        subjectId: Int64? = nil,
        subjectName: String? = nil,
        subjectNameCn: String? = nil,
        episodeId: Int64? = nil,
        episodeSort: String? = nil,
        personId: Int64? = nil,
        characterId: Int64? = nil,
        targetName: String? = nil
    ) {
        self.targetType = targetType
        self.replier = replier
        self.replyId = replyId
        self.rootCommentId = rootCommentId
        self.parentCommentId = parentCommentId
        self.contentBbcode = contentBbcode
        self.createdAtMillis = createdAtMillis
        self.subjectId = subjectId
        self.subjectName = subjectName
        self.subjectNameCn = subjectNameCn
        self.episodeId = episodeId
        self.episodeSort = episodeSort
        self.personId = personId
        self.characterId = characterId
        self.targetName = targetName
    }
}

public struct AniNotificationPage: Codable, Equatable, Hashable, Sendable {
    public let items: [AniNotification]
    public let nextCursor: String?

    public init(
        items: [AniNotification],
        nextCursor: String? = nil
    ) {
        self.items = items
        self.nextCursor = nextCursor
    }
}

public struct AniNotificationReportResult: Codable, Equatable, Hashable, Sendable {
    public let targetType: String
    public let reason: String
    public let reportedAtMillis: Int64
    public let handledAtMillis: Int64
    public let contentRemoved: Bool
    public let contentSnapshot: String?
    public let contentCreatedAtMillis: Int64?
    public let subjectId: Int64?
    public let subjectName: String?
    public let subjectNameCn: String?
    public let episodeId: Int64?
    public let episodeSort: String?
    public let personId: Int64?
    public let characterId: Int64?
    public let targetName: String?

    public init(
        targetType: String,
        reason: String,
        reportedAtMillis: Int64,
        handledAtMillis: Int64,
        contentRemoved: Bool,
        contentSnapshot: String? = nil,
        contentCreatedAtMillis: Int64? = nil,
        subjectId: Int64? = nil,
        subjectName: String? = nil,
        subjectNameCn: String? = nil,
        episodeId: Int64? = nil,
        episodeSort: String? = nil,
        personId: Int64? = nil,
        characterId: Int64? = nil,
        targetName: String? = nil
    ) {
        self.targetType = targetType
        self.reason = reason
        self.reportedAtMillis = reportedAtMillis
        self.handledAtMillis = handledAtMillis
        self.contentRemoved = contentRemoved
        self.contentSnapshot = contentSnapshot
        self.contentCreatedAtMillis = contentCreatedAtMillis
        self.subjectId = subjectId
        self.subjectName = subjectName
        self.subjectNameCn = subjectNameCn
        self.episodeId = episodeId
        self.episodeSort = episodeSort
        self.personId = personId
        self.characterId = characterId
        self.targetName = targetName
    }
}

public struct AniNotificationSystem: Codable, Equatable, Hashable, Sendable {
    public let event: String?

    public init(
        event: String? = nil
    ) {
        self.event = event
    }
}

public struct AniNotificationTarget: Codable, Equatable, Hashable, Sendable {
    public let subjectId: Int64?
    public let episodeId: Int64?
    public let personId: Int64?
    public let characterId: Int64?
    public let url: String?
    public let commentId: String?
    public let replyId: String?

    public init(
        subjectId: Int64? = nil,
        episodeId: Int64? = nil,
        personId: Int64? = nil,
        characterId: Int64? = nil,
        url: String? = nil,
        commentId: String? = nil,
        replyId: String? = nil
    ) {
        self.subjectId = subjectId
        self.episodeId = episodeId
        self.personId = personId
        self.characterId = characterId
        self.url = url
        self.commentId = commentId
        self.replyId = replyId
    }
}

public struct AniNotificationUnreadSummary: Codable, Equatable, Hashable, Sendable {
    public let counts: [AniNotificationCategoryUnreadCount]
    public let unreadAnnouncementCount: Int
    public let latestAnnouncement: AniAnnouncement?

    public init(
        counts: [AniNotificationCategoryUnreadCount],
        unreadAnnouncementCount: Int,
        latestAnnouncement: AniAnnouncement? = nil
    ) {
        self.counts = counts
        self.unreadAnnouncementCount = unreadAnnouncementCount
        self.latestAnnouncement = latestAnnouncement
    }
}

public enum AniNsfwFilter: String, Codable, Equatable, Hashable, CaseIterable, Sendable {
    case include = "include"
    case only = "only"
    case exclude = "exclude"
}

public struct AniOAuthProvidersResponse: Codable, Equatable, Hashable, Sendable {
    public let providers: [String]

    public init(
        providers: [String]
    ) {
        self.providers = providers
    }
}

public struct AniOAuthRedirectResponse: Codable, Equatable, Hashable, Sendable {
    public let url: String

    public init(
        url: String
    ) {
        self.url = url
    }
}

public struct AniOnAirAnimeInfo: Codable, Equatable, Hashable, Sendable {
    public let bangumiId: Int
    public let name: String
    public let aliases: [String]
    public let begin: String?
    public let recurrence: AniAnimeRecurrence?
    public let end: String?
    public let mikanId: Int?

    public init(
        bangumiId: Int,
        name: String,
        aliases: [String],
        begin: String? = nil,
        recurrence: AniAnimeRecurrence? = nil,
        end: String? = nil,
        mikanId: Int? = nil
    ) {
        self.bangumiId = bangumiId
        self.name = name
        self.aliases = aliases
        self.begin = begin
        self.recurrence = recurrence
        self.end = end
        self.mikanId = mikanId
    }
}

public struct AniPaginatedResponse1BangumiSyncCommandEntity: Codable, Equatable, Hashable, Sendable {
    public let total: Int64
    public let items: [AniBangumiSyncCommandEntity]

    public init(
        total: Int64,
        items: [AniBangumiSyncCommandEntity]
    ) {
        self.total = total
        self.items = items
    }
}

public struct AniPaginatedResponse2SubjectSearch: Codable, Equatable, Hashable, Sendable {
    public let items: [AniSubjectSearch]

    public init(
        items: [AniSubjectSearch]
    ) {
        self.items = items
    }
}

public struct AniPaginatedResponseSubjectCollection: Codable, Equatable, Hashable, Sendable {
    public let total: Int64
    public let items: [AniSubjectCollection]

    public init(
        total: Int64,
        items: [AniSubjectCollection]
    ) {
        self.total = total
        self.items = items
    }
}

public struct AniPaginatedResponseTrendingRankingItem: Codable, Equatable, Hashable, Sendable {
    public let total: Int64
    public let items: [AniTrendingRankingItem]

    public init(
        total: Int64,
        items: [AniTrendingRankingItem]
    ) {
        self.total = total
        self.items = items
    }
}

public struct AniPeerFilterRule: Codable, Equatable, Hashable, Sendable {
    public let blockedIpPattern: [String]
    public let blockedIdRegex: [String]
    public let blockedClientRegex: [String]

    public init(
        blockedIpPattern: [String],
        blockedIdRegex: [String],
        blockedClientRegex: [String]
    ) {
        self.blockedIpPattern = blockedIpPattern
        self.blockedIdRegex = blockedIdRegex
        self.blockedClientRegex = blockedClientRegex
    }
}

public struct AniPerson: Codable, Equatable, Hashable, Sendable {
    public let id: Int64
    public let name: String
    public let nameCn: String
    public let type: Int
    public let imageLarge: String
    public let imageMedium: String
    public let summary: String
    public let infobox: AniInfobox?

    public init(
        id: Int64,
        name: String,
        nameCn: String,
        type: Int,
        imageLarge: String,
        imageMedium: String,
        summary: String,
        infobox: AniInfobox? = nil
    ) {
        self.id = id
        self.name = name
        self.nameCn = nameCn
        self.type = type
        self.imageLarge = imageLarge
        self.imageMedium = imageMedium
        self.summary = summary
        self.infobox = infobox
    }
}

public struct AniPersonCast: Codable, Equatable, Hashable, Sendable {
    public let subject: AniSubjectSummary
    public let character: AniCharacter

    public init(
        subject: AniSubjectSummary,
        character: AniCharacter
    ) {
        self.subject = subject
        self.character = character
    }
}

public struct AniPersonCastsPage: Codable, Equatable, Hashable, Sendable {
    public let total: Int
    public let items: [AniPersonCast]

    public init(
        total: Int,
        items: [AniPersonCast]
    ) {
        self.total = total
        self.items = items
    }
}

public struct AniPersonComment: Codable, Equatable, Hashable, Sendable {
    public let id: String
    public let sourceCommentId: String
    public let contentBbcode: String
    public let createdAtMillis: Int64
    public let replyCount: Int
    public let briefReplies: [AniPersonCommentReply]
    public let reactions: [AniEpisodeCommentReaction]
    public let canReply: Bool
    public let source: AniPersonCommentSource
    public let likeCount: Int
    public let canDelete: Bool
    public let author: AniEpisodeCommentAuthor?
    public let selfVote: AniCommentVoteValue?

    public init(
        id: String,
        sourceCommentId: String,
        contentBbcode: String,
        createdAtMillis: Int64,
        replyCount: Int,
        briefReplies: [AniPersonCommentReply],
        reactions: [AniEpisodeCommentReaction],
        canReply: Bool,
        source: AniPersonCommentSource,
        likeCount: Int,
        canDelete: Bool,
        author: AniEpisodeCommentAuthor? = nil,
        selfVote: AniCommentVoteValue? = nil
    ) {
        self.id = id
        self.sourceCommentId = sourceCommentId
        self.contentBbcode = contentBbcode
        self.createdAtMillis = createdAtMillis
        self.replyCount = replyCount
        self.briefReplies = briefReplies
        self.reactions = reactions
        self.canReply = canReply
        self.source = source
        self.likeCount = likeCount
        self.canDelete = canDelete
        self.author = author
        self.selfVote = selfVote
    }
}

public struct AniPersonCommentRepliesResponse: Codable, Equatable, Hashable, Sendable {
    public let total: Int
    public let items: [AniPersonCommentReply]
    public let nextCursor: String?

    public init(
        total: Int,
        items: [AniPersonCommentReply],
        nextCursor: String? = nil
    ) {
        self.total = total
        self.items = items
        self.nextCursor = nextCursor
    }
}

public struct AniPersonCommentReply: Codable, Equatable, Hashable, Sendable {
    public let id: String
    public let sourceCommentId: String
    public let contentBbcode: String
    public let createdAtMillis: Int64
    public let reactions: [AniEpisodeCommentReaction]
    public let likeCount: Int
    public let canDelete: Bool
    public let author: AniEpisodeCommentAuthor?
    public let parentId: String?
    public let replyToAuthor: AniEpisodeCommentAuthor?
    public let selfVote: AniCommentVoteValue?

    public init(
        id: String,
        sourceCommentId: String,
        contentBbcode: String,
        createdAtMillis: Int64,
        reactions: [AniEpisodeCommentReaction],
        likeCount: Int,
        canDelete: Bool,
        author: AniEpisodeCommentAuthor? = nil,
        parentId: String? = nil,
        replyToAuthor: AniEpisodeCommentAuthor? = nil,
        selfVote: AniCommentVoteValue? = nil
    ) {
        self.id = id
        self.sourceCommentId = sourceCommentId
        self.contentBbcode = contentBbcode
        self.createdAtMillis = createdAtMillis
        self.reactions = reactions
        self.likeCount = likeCount
        self.canDelete = canDelete
        self.author = author
        self.parentId = parentId
        self.replyToAuthor = replyToAuthor
        self.selfVote = selfVote
    }
}

public enum AniPersonCommentSource: String, Codable, Equatable, Hashable, CaseIterable, Sendable {
    case animeko = "animeko"
    case bangumi = "bangumi"
}

public struct AniPersonCommentsResponse: Codable, Equatable, Hashable, Sendable {
    public let total: Int64
    public let items: [AniPersonComment]
    public let bangumiUnavailable: Bool
    public let nextCursor: String?

    public init(
        total: Int64,
        items: [AniPersonComment],
        bangumiUnavailable: Bool,
        nextCursor: String? = nil
    ) {
        self.total = total
        self.items = items
        self.bangumiUnavailable = bangumiUnavailable
        self.nextCursor = nextCursor
    }
}

public struct AniPersonDetails: Codable, Equatable, Hashable, Sendable {
    public let person: AniPerson
    public let career: [String]
    public let collects: Int
    public let commentCount: Int
    public let workCount: Int
    public let castCount: Int

    public init(
        person: AniPerson,
        career: [String],
        collects: Int,
        commentCount: Int,
        workCount: Int,
        castCount: Int
    ) {
        self.person = person
        self.career = career
        self.collects = collects
        self.commentCount = commentCount
        self.workCount = workCount
        self.castCount = castCount
    }
}

public struct AniPersonWork: Codable, Equatable, Hashable, Sendable {
    public let subject: AniSubjectSummary
    public let positions: [Int]
    public let castCount: Int

    public init(
        subject: AniSubjectSummary,
        positions: [Int],
        castCount: Int
    ) {
        self.subject = subject
        self.positions = positions
        self.castCount = castCount
    }
}

public struct AniPersonWorksPage: Codable, Equatable, Hashable, Sendable {
    public let total: Int
    public let items: [AniPersonWork]

    public init(
        total: Int,
        items: [AniPersonWork]
    ) {
        self.total = total
        self.items = items
    }
}

public struct AniPlaybackHistoryDeleteRecord: Codable, Equatable, Hashable, Sendable {
    public let episodeId: Int64
    public let deletedAt: String

    public init(
        episodeId: Int64,
        deletedAt: String
    ) {
        self.episodeId = episodeId
        self.deletedAt = deletedAt
    }
}

public struct AniPlaybackHistorySyncResponse: Codable, Equatable, Hashable, Sendable {
    public let upserts: [AniPlaybackHistoryUpsertRecord]
    public let deletes: [AniPlaybackHistoryDeleteRecord]
    public let serverTime: String
    public let nextSyncAt: String

    public init(
        upserts: [AniPlaybackHistoryUpsertRecord],
        deletes: [AniPlaybackHistoryDeleteRecord],
        serverTime: String,
        nextSyncAt: String
    ) {
        self.upserts = upserts
        self.deletes = deletes
        self.serverTime = serverTime
        self.nextSyncAt = nextSyncAt
    }
}

public struct AniPlaybackHistoryUpsertRecord: Codable, Equatable, Hashable, Sendable {
    public let episodeId: Int64
    public let subjectId: Int64
    public let positionMillis: Int64
    public let durationMillis: Int64
    public let updatedAt: String
    public let episodeSort: Float?
    public let subjectName: String?
    public let subjectImageUrl: String?
    public let episodeName: String?

    public init(
        episodeId: Int64,
        subjectId: Int64,
        positionMillis: Int64,
        durationMillis: Int64,
        updatedAt: String,
        episodeSort: Float? = nil,
        subjectName: String? = nil,
        subjectImageUrl: String? = nil,
        episodeName: String? = nil
    ) {
        self.episodeId = episodeId
        self.subjectId = subjectId
        self.positionMillis = positionMillis
        self.durationMillis = durationMillis
        self.updatedAt = updatedAt
        self.episodeSort = episodeSort
        self.subjectName = subjectName
        self.subjectImageUrl = subjectImageUrl
        self.episodeName = episodeName
    }
}

public struct AniPollQrLoginRequest: Codable, Equatable, Hashable, Sendable {
    public let requestId: String
    public let pollSecret: String

    public init(
        requestId: String,
        pollSecret: String
    ) {
        self.requestId = requestId
        self.pollSecret = pollSecret
    }
}

public struct AniPostAniDanmakuRequest: Codable, Equatable, Hashable, Sendable {
    public let playTime: Int64
    public let color: Int
    public let text: String
    public let location: AniDanmakuLocation?

    public init(
        playTime: Int64,
        color: Int,
        text: String,
        location: AniDanmakuLocation? = nil
    ) {
        self.playTime = playTime
        self.color = color
        self.text = text
        self.location = location
    }
}

public struct AniQrLoginCreateResponse: Codable, Equatable, Hashable, Sendable {
    public let requestId: String
    public let pollSecret: String
    public let qrContent: String
    public let expiresAtMillis: Int64
    public let expiresInSeconds: Int64

    public init(
        requestId: String,
        pollSecret: String,
        qrContent: String,
        expiresAtMillis: Int64,
        expiresInSeconds: Int64
    ) {
        self.requestId = requestId
        self.pollSecret = pollSecret
        self.qrContent = qrContent
        self.expiresAtMillis = expiresAtMillis
        self.expiresInSeconds = expiresInSeconds
    }
}

public struct AniQrLoginPollResponse: Codable, Equatable, Hashable, Sendable {
    public let status: AniQrLoginStatus
    public let scannedByNickname: String?
    public let login: AniUserAuthRoutingLoginResponse?

    public init(
        status: AniQrLoginStatus,
        scannedByNickname: String? = nil,
        login: AniUserAuthRoutingLoginResponse? = nil
    ) {
        self.status = status
        self.scannedByNickname = scannedByNickname
        self.login = login
    }
}

public struct AniQrLoginSessionInfo: Codable, Equatable, Hashable, Sendable {
    public let expiresAtMillis: Int64
    public let deviceName: String?

    public init(
        expiresAtMillis: Int64,
        deviceName: String? = nil
    ) {
        self.expiresAtMillis = expiresAtMillis
        self.deviceName = deviceName
    }
}

public enum AniQrLoginStatus: String, Codable, Equatable, Hashable, CaseIterable, Sendable {
    case pending = "PENDING"
    case scanned = "SCANNED"
    case approved = "APPROVED"
    case rejected = "REJECTED"
}

public struct AniRefreshBangumiTokenRequest: Codable, Equatable, Hashable, Sendable {
    public let refreshToken: String

    public init(
        refreshToken: String
    ) {
        self.refreshToken = refreshToken
    }
}

public struct AniRefreshTokenRequest: Codable, Equatable, Hashable, Sendable {
    public let refreshToken: String

    public init(
        refreshToken: String
    ) {
        self.refreshToken = refreshToken
    }
}

public struct AniRegisterOrLoginByEmailOtpRequest: Codable, Equatable, Hashable, Sendable {
    public let otpId: String
    public let otpValue: String

    public init(
        otpId: String,
        otpValue: String
    ) {
        self.otpId = otpId
        self.otpValue = otpValue
    }
}

public struct AniRelatedCharacter: Codable, Equatable, Hashable, Sendable {
    public let index: Int
    public let character: AniCharacter
    public let role: Int

    public init(
        index: Int,
        character: AniCharacter,
        role: Int
    ) {
        self.index = index
        self.character = character
        self.role = role
    }
}

public struct AniRelatedPerson: Codable, Equatable, Hashable, Sendable {
    public let index: Int
    public let person: AniPerson
    public let position: Int

    public init(
        index: Int,
        person: AniPerson,
        position: Int
    ) {
        self.index = index
        self.person = person
        self.position = position
    }
}

public struct AniRelatedSubject: Codable, Equatable, Hashable, Sendable {
    public let id: Int64
    public let relation: Int
    public let name: String
    public let nameCn: String
    public let imageLarge: String

    public init(
        id: Int64,
        relation: Int,
        name: String,
        nameCn: String,
        imageLarge: String
    ) {
        self.id = id
        self.relation = relation
        self.name = name
        self.nameCn = nameCn
        self.imageLarge = imageLarge
    }
}

public struct AniReleaseUpdatesDetailedResponse: Codable, Equatable, Hashable, Sendable {
    public let updates: [AniUpdateInfo]

    public init(
        updates: [AniUpdateInfo]
    ) {
        self.updates = updates
    }
}

public struct AniReleaseUpdatesResponse: Codable, Equatable, Hashable, Sendable {
    public let versions: [String]

    public init(
        versions: [String]
    ) {
        self.versions = versions
    }
}

public struct AniReportAutoSkipRequest: Codable, Equatable, Hashable, Sendable {
    public let mediaSourceId: String
    public let time: Int
    public let timeMs: Int64?

    public init(
        mediaSourceId: String,
        time: Int,
        timeMs: Int64? = nil
    ) {
        self.mediaSourceId = mediaSourceId
        self.time = time
        self.timeMs = timeMs
    }
}

public struct AniReportInstallRequest: Codable, Equatable, Hashable, Sendable {
    public let firstLaunchAt: String
    public let localEpisodesBeforeLogin: Int
    public let hadPreviousLogin: Bool?

    public init(
        firstLaunchAt: String,
        localEpisodesBeforeLogin: Int,
        hadPreviousLogin: Bool? = nil
    ) {
        self.firstLaunchAt = firstLaunchAt
        self.localEpisodesBeforeLogin = localEpisodesBeforeLogin
        self.hadPreviousLogin = hadPreviousLogin
    }
}

public struct AniReportWatchTogetherStateRequest: Codable, Equatable, Hashable, Sendable {
    public let sessionNonce: String
    public let memberState: AniWatchTogetherMemberState
    public let following: Bool
    public let watching: AniWatchTogetherWatchingInfo?
    public let knownVersion: Int64?

    public init(
        sessionNonce: String,
        memberState: AniWatchTogetherMemberState,
        following: Bool,
        watching: AniWatchTogetherWatchingInfo? = nil,
        knownVersion: Int64? = nil
    ) {
        self.sessionNonce = sessionNonce
        self.memberState = memberState
        self.following = following
        self.watching = watching
        self.knownVersion = knownVersion
    }
}

public struct AniResolveMergeConflictsRequest: Codable, Equatable, Hashable, Sendable {
    public let resolutions: [AniBangumiConflictResolution]

    public init(
        resolutions: [AniBangumiConflictResolution]
    ) {
        self.resolutions = resolutions
    }
}

public struct AniScheduledAnimeEpisode: Codable, Equatable, Hashable, Sendable {
    public let subject: AniScheduledAnimeSubject
    public let episode: AniScheduledAnimeEpisodeInfo
    public let airingTime: String
    public let timeKnown: Bool?

    public init(
        subject: AniScheduledAnimeSubject,
        episode: AniScheduledAnimeEpisodeInfo,
        airingTime: String,
        timeKnown: Bool? = nil
    ) {
        self.subject = subject
        self.episode = episode
        self.airingTime = airingTime
        self.timeKnown = timeKnown
    }
}

public struct AniScheduledAnimeEpisodeInfo: Codable, Equatable, Hashable, Sendable {
    public let episodeId: Int64
    public let name: String
    public let nameCn: String
    public let airDate: String
    public let type: Int
    public let sort: String
    public let ep: String?

    public init(
        episodeId: Int64,
        name: String,
        nameCn: String,
        airDate: String,
        type: Int,
        sort: String,
        ep: String? = nil
    ) {
        self.episodeId = episodeId
        self.name = name
        self.nameCn = nameCn
        self.airDate = airDate
        self.type = type
        self.sort = sort
        self.ep = ep
    }
}

public struct AniScheduledAnimeSubject: Codable, Equatable, Hashable, Sendable {
    public let subjectId: Int64
    public let name: String
    public let nameCn: String
    public let imageLarge: String

    public init(
        subjectId: Int64,
        name: String,
        nameCn: String,
        imageLarge: String
    ) {
        self.subjectId = subjectId
        self.name = name
        self.nameCn = nameCn
        self.imageLarge = imageLarge
    }
}

public struct AniSelfRatingInfo: Codable, Equatable, Hashable, Sendable {
    public let score: Int
    public let tags: [String]
    public let isPrivate: Bool
    public let comment: String?

    public init(
        score: Int,
        tags: [String],
        isPrivate: Bool,
        comment: String? = nil
    ) {
        self.score = score
        self.tags = tags
        self.isPrivate = isPrivate
        self.comment = comment
    }
}

public struct AniSendEmailOtpRequest: Codable, Equatable, Hashable, Sendable {
    public let email: String
    public let language: AniEmailLanguage?

    public init(
        email: String,
        language: AniEmailLanguage? = nil
    ) {
        self.email = email
        self.language = language
    }
}

public struct AniSetPasswordRequest: Codable, Equatable, Hashable, Sendable {
    public let password: String

    public init(
        password: String
    ) {
        self.password = password
    }
}

public struct AniSplitSeason: Codable, Equatable, Hashable, Sendable {
    public let parts: [AniSplitSeasonPart]
    public let selfIndex: Int
    public let baseNames: [String]
    public let otherSeasonNumbers: [Int]

    public init(
        parts: [AniSplitSeasonPart],
        selfIndex: Int,
        baseNames: [String],
        otherSeasonNumbers: [Int]
    ) {
        self.parts = parts
        self.selfIndex = selfIndex
        self.baseNames = baseNames
        self.otherSeasonNumbers = otherSeasonNumbers
    }
}

public struct AniSplitSeasonPart: Codable, Equatable, Hashable, Sendable {
    public let subjectId: Int
    public let names: [String]
    public let markers: [String]
    public let firstSort: Int
    public let episodeCount: Int
    public let inlineSpecialCount: Int

    public init(
        subjectId: Int,
        names: [String],
        markers: [String],
        firstSort: Int,
        episodeCount: Int,
        inlineSpecialCount: Int
    ) {
        self.subjectId = subjectId
        self.names = names
        self.markers = markers
        self.firstSort = firstSort
        self.episodeCount = episodeCount
        self.inlineSpecialCount = inlineSpecialCount
    }
}

public struct AniSubjectAiringInfo: Codable, Equatable, Hashable, Sendable {
    public let begin: String?
    public let recurrence: AniAnimeRecurrence?
    public let end: String?

    public init(
        begin: String? = nil,
        recurrence: AniAnimeRecurrence? = nil,
        end: String? = nil
    ) {
        self.begin = begin
        self.recurrence = recurrence
        self.end = end
    }
}

public struct AniSubjectCollection: Codable, Equatable, Hashable, Sendable {
    public let id: Int64
    public let type: AniSubjectType
    public let name: String
    public let nameCn: String
    public let summary: String
    public let nsfw: Bool
    public let airDate: String
    public let aliases: [String]
    public let favorite: AniFavourite
    public let tags: [AniTag]
    public let metaTags: [String]
    public let scoreDetails: [String: Int]
    public let selfRating: AniSelfRatingInfo
    public let episodes: [AniEpisodeCollection]
    public let relations: AniSubjectRelations
    public let imageLarge: String
    public let imageThumb: String
    public let infobox: AniInfobox?
    public let platform: Int?
    public let score: String?
    public let rank: Int?
    public let collectionType: AniCollectionType?
    public let airingInfo: AniSubjectAiringInfo?
    public let tmdbArt: AniTmdbSubjectArt?
    public let updatedAt: String?

    public init(
        id: Int64,
        type: AniSubjectType,
        name: String,
        nameCn: String,
        summary: String,
        nsfw: Bool,
        airDate: String,
        aliases: [String],
        favorite: AniFavourite,
        tags: [AniTag],
        metaTags: [String],
        scoreDetails: [String: Int],
        selfRating: AniSelfRatingInfo,
        episodes: [AniEpisodeCollection],
        relations: AniSubjectRelations,
        imageLarge: String,
        imageThumb: String,
        infobox: AniInfobox? = nil,
        platform: Int? = nil,
        score: String? = nil,
        rank: Int? = nil,
        collectionType: AniCollectionType? = nil,
        airingInfo: AniSubjectAiringInfo? = nil,
        tmdbArt: AniTmdbSubjectArt? = nil,
        updatedAt: String? = nil
    ) {
        self.id = id
        self.type = type
        self.name = name
        self.nameCn = nameCn
        self.summary = summary
        self.nsfw = nsfw
        self.airDate = airDate
        self.aliases = aliases
        self.favorite = favorite
        self.tags = tags
        self.metaTags = metaTags
        self.scoreDetails = scoreDetails
        self.selfRating = selfRating
        self.episodes = episodes
        self.relations = relations
        self.imageLarge = imageLarge
        self.imageThumb = imageThumb
        self.infobox = infobox
        self.platform = platform
        self.score = score
        self.rank = rank
        self.collectionType = collectionType
        self.airingInfo = airingInfo
        self.tmdbArt = tmdbArt
        self.updatedAt = updatedAt
    }
}

public struct AniSubjectCollectionCountStats: Codable, Equatable, Hashable, Sendable {
    public let wish: Int
    public let done: Int
    public let doing: Int
    public let onHold: Int
    public let dropped: Int

    public init(
        wish: Int,
        done: Int,
        doing: Int,
        onHold: Int,
        dropped: Int
    ) {
        self.wish = wish
        self.done = done
        self.doing = doing
        self.onHold = onHold
        self.dropped = dropped
    }
}

public struct AniSubjectRecommendation: Codable, Equatable, Hashable, Sendable {
    public let subjectName: String
    public let subjectNameCn: String
    public let imageUrl: String
    public let desc1: String
    public let desc2: String
    public let subjectId: Int64?
    public let uri: String?

    public init(
        subjectName: String,
        subjectNameCn: String,
        imageUrl: String,
        desc1: String,
        desc2: String,
        subjectId: Int64? = nil,
        uri: String? = nil
    ) {
        self.subjectName = subjectName
        self.subjectNameCn = subjectNameCn
        self.imageUrl = imageUrl
        self.desc1 = desc1
        self.desc2 = desc2
        self.subjectId = subjectId
        self.uri = uri
    }
}

public struct AniSubjectRelationGraph: Codable, Equatable, Hashable, Sendable {
    public let subjectId: Int64
    public let nodes: [AniSubjectRelationGraphNode]
    public let edges: [AniSubjectRelationGraphEdge]
    public let mainline: [Int64]
    public let truncated: Bool

    public init(
        subjectId: Int64,
        nodes: [AniSubjectRelationGraphNode],
        edges: [AniSubjectRelationGraphEdge],
        mainline: [Int64],
        truncated: Bool
    ) {
        self.subjectId = subjectId
        self.nodes = nodes
        self.edges = edges
        self.mainline = mainline
        self.truncated = truncated
    }
}

public struct AniSubjectRelationGraphEdge: Codable, Equatable, Hashable, Sendable {
    public let from: Int64
    public let to: Int64
    public let relation: Int

    public init(
        from: Int64,
        to: Int64,
        relation: Int
    ) {
        self.from = from
        self.to = to
        self.relation = relation
    }
}

public struct AniSubjectRelationGraphNode: Codable, Equatable, Hashable, Sendable {
    public let id: Int64
    public let name: String
    public let nameCn: String
    public let imageLarge: String
    public let airDate: String
    public let episodeCount: Int
    public let compilation: Bool
    public let role: AniSubjectRelationGraphNodeRole
    public let platform: Int?
    public let attachTo: Int64?
    public let relation: Int?
    public let collectionType: AniCollectionType?

    public init(
        id: Int64,
        name: String,
        nameCn: String,
        imageLarge: String,
        airDate: String,
        episodeCount: Int,
        compilation: Bool,
        role: AniSubjectRelationGraphNodeRole,
        platform: Int? = nil,
        attachTo: Int64? = nil,
        relation: Int? = nil,
        collectionType: AniCollectionType? = nil
    ) {
        self.id = id
        self.name = name
        self.nameCn = nameCn
        self.imageLarge = imageLarge
        self.airDate = airDate
        self.episodeCount = episodeCount
        self.compilation = compilation
        self.role = role
        self.platform = platform
        self.attachTo = attachTo
        self.relation = relation
        self.collectionType = collectionType
    }
}

public enum AniSubjectRelationGraphNodeRole: String, Codable, Equatable, Hashable, CaseIterable, Sendable {
    case main = "MAIN"
    case mainMinor = "MAIN_MINOR"
    case side = "SIDE"
}

public struct AniSubjectRelations: Codable, Equatable, Hashable, Sendable {
    public let subjectId: Int64
    public let seriesMainSubjectIds: [Int]
    public let seriesMainSubjectNames: [String]
    public let sequelSubjects: [Int]
    public let sequelSubjectNames: [String]
    public let splitSeason: AniSplitSeason?

    public init(
        subjectId: Int64,
        seriesMainSubjectIds: [Int],
        seriesMainSubjectNames: [String],
        sequelSubjects: [Int],
        sequelSubjectNames: [String],
        splitSeason: AniSplitSeason? = nil
    ) {
        self.subjectId = subjectId
        self.seriesMainSubjectIds = seriesMainSubjectIds
        self.seriesMainSubjectNames = seriesMainSubjectNames
        self.sequelSubjects = sequelSubjects
        self.sequelSubjectNames = sequelSubjectNames
        self.splitSeason = splitSeason
    }
}

public struct AniSubjectReview: Codable, Equatable, Hashable, Sendable {
    public let id: String
    public let subjectId: Int64
    public let source: AniSubjectReviewSource
    public let contentBbcode: String
    public let updatedAt: String
    public let rating: Int
    public let likeCount: Int
    public let author: AniEpisodeCommentAuthor?
    public let selfVote: AniCommentVoteValue?

    public init(
        id: String,
        subjectId: Int64,
        source: AniSubjectReviewSource,
        contentBbcode: String,
        updatedAt: String,
        rating: Int,
        likeCount: Int,
        author: AniEpisodeCommentAuthor? = nil,
        selfVote: AniCommentVoteValue? = nil
    ) {
        self.id = id
        self.subjectId = subjectId
        self.source = source
        self.contentBbcode = contentBbcode
        self.updatedAt = updatedAt
        self.rating = rating
        self.likeCount = likeCount
        self.author = author
        self.selfVote = selfVote
    }
}

public enum AniSubjectReviewSource: String, Codable, Equatable, Hashable, CaseIterable, Sendable {
    case animeko = "animeko"
    case bangumi = "bangumi"
}

public struct AniSubjectReviewsResponse: Codable, Equatable, Hashable, Sendable {
    public let total: Int64
    public let items: [AniSubjectReview]

    public init(
        total: Int64,
        items: [AniSubjectReview]
    ) {
        self.total = total
        self.items = items
    }
}

public struct AniSubjectSearch: Codable, Equatable, Hashable, Sendable {
    public let id: Int64
    public let name: String
    public let nameCn: String
    public let summary: String
    public let imageLarge: String
    public let nsfw: Bool
    public let airDate: String
    public let ratingTotal: Int
    public let favorite: AniFavourite
    public let tags: [AniTag]
    public let mainEpisodeCount: Int
    public let lightRelatedPersonInfoList: [AniLightRelatedPersonInfo]
    public let score: String?
    public let rank: Int?

    public init(
        id: Int64,
        name: String,
        nameCn: String,
        summary: String,
        imageLarge: String,
        nsfw: Bool,
        airDate: String,
        ratingTotal: Int,
        favorite: AniFavourite,
        tags: [AniTag],
        mainEpisodeCount: Int,
        lightRelatedPersonInfoList: [AniLightRelatedPersonInfo],
        score: String? = nil,
        rank: Int? = nil
    ) {
        self.id = id
        self.name = name
        self.nameCn = nameCn
        self.summary = summary
        self.imageLarge = imageLarge
        self.nsfw = nsfw
        self.airDate = airDate
        self.ratingTotal = ratingTotal
        self.favorite = favorite
        self.tags = tags
        self.mainEpisodeCount = mainEpisodeCount
        self.lightRelatedPersonInfoList = lightRelatedPersonInfoList
        self.score = score
        self.rank = rank
    }
}

public enum AniSubjectSearchField: String, Codable, Equatable, Hashable, CaseIterable, Sendable {
    case name = "name"
    case summary = "summary"
    case imagelarge = "imageLarge"
    case nsfw = "nsfw"
    case airdate = "airDate"
    case score = "score"
    case rank = "rank"
    case ratingtotal = "ratingTotal"
    case favorite = "favorite"
    case tags = "tags"
    case mainepisodecount = "mainEpisodeCount"
    case lightrelatedpersoninfo = "lightRelatedPersonInfo"
}

public enum AniSubjectSearchMode: String, Codable, Equatable, Hashable, CaseIterable, Sendable {
    case keyword = "keyword"
    case semantic = "semantic"
    case hybrid = "hybrid"
}

public enum AniSubjectSearchSortBy: String, Codable, Equatable, Hashable, CaseIterable, Sendable {
    case relevance = "relevance"
    case airdateasc = "airDateAsc"
    case airdatedesc = "airDateDesc"
    case ratingasc = "ratingAsc"
    case ratingdesc = "ratingDesc"
    case rankasc = "rankAsc"
    case rankdesc = "rankDesc"
    case collectiondesc = "collectionDesc"
}

public struct AniSubjectStats: Codable, Equatable, Hashable, Sendable {
    public let favorite: AniFavourite
    public let scoreDetails: [String: Int]
    public let score: String?
    public let rank: Int?

    public init(
        favorite: AniFavourite,
        scoreDetails: [String: Int],
        score: String? = nil,
        rank: Int? = nil
    ) {
        self.favorite = favorite
        self.scoreDetails = scoreDetails
        self.score = score
        self.rank = rank
    }
}

public struct AniSubjectSummary: Codable, Equatable, Hashable, Sendable {
    public let id: Int64
    public let name: String
    public let nameCn: String
    public let imageLarge: String

    public init(
        id: Int64,
        name: String,
        nameCn: String,
        imageLarge: String
    ) {
        self.id = id
        self.name = name
        self.nameCn = nameCn
        self.imageLarge = imageLarge
    }
}

public enum AniSubjectType: String, Codable, Equatable, Hashable, CaseIterable, Sendable {
    case anime = "ANIME"
}

public struct AniSyncRequest: Codable, Equatable, Hashable, Sendable {
    public let ops: [AniPlaybackHistoryOp]?
    public let lastSyncAt: String?

    public init(
        ops: [AniPlaybackHistoryOp]? = nil,
        lastSyncAt: String? = nil
    ) {
        self.ops = ops
        self.lastSyncAt = lastSyncAt
    }
}

public struct AniTag: Codable, Equatable, Hashable, Sendable {
    public let name: String
    public let count: Int

    public init(
        name: String,
        count: Int
    ) {
        self.name = name
        self.count = count
    }
}

public struct AniTmdbImage: Codable, Equatable, Hashable, Sendable {
    public let medium: String
    public let large: String
    public let vector: String?

    public init(
        medium: String,
        large: String,
        vector: String? = nil
    ) {
        self.medium = medium
        self.large = large
        self.vector = vector
    }
}

public struct AniTmdbSubjectArt: Codable, Equatable, Hashable, Sendable {
    public let backdrops: [AniTmdbImage]
    public let posters: [String: AniTmdbImage]
    public let logos: [String: AniTmdbImage]

    public init(
        backdrops: [AniTmdbImage],
        posters: [String: AniTmdbImage],
        logos: [String: AniTmdbImage]
    ) {
        self.backdrops = backdrops
        self.posters = posters
        self.logos = logos
    }
}

public struct AniTrendingRankingItem: Codable, Equatable, Hashable, Sendable {
    public let trendingRank: Int
    public let heat: Int
    public let subject: AniSubjectSearch

    public init(
        trendingRank: Int,
        heat: Int,
        subject: AniSubjectSearch
    ) {
        self.trendingRank = trendingRank
        self.heat = heat
        self.subject = subject
    }
}

public struct AniTrendingSubject: Codable, Equatable, Hashable, Sendable {
    public let bangumiId: Int
    public let nameCn: String
    public let imageLarge: String

    public init(
        bangumiId: Int,
        nameCn: String,
        imageLarge: String
    ) {
        self.bangumiId = bangumiId
        self.nameCn = nameCn
        self.imageLarge = imageLarge
    }
}

public struct AniTrends: Codable, Equatable, Hashable, Sendable {
    public let trendingSubjects: [AniTrendingSubject]

    public init(
        trendingSubjects: [AniTrendingSubject]
    ) {
        self.trendingSubjects = trendingSubjects
    }
}

public struct AniUPSERT: Codable, Equatable, Hashable, Sendable {
    public let episodeId: Int64
    public let subjectId: Int64
    public let positionMillis: Int64
    public let durationMillis: Int64
    public let updatedAt: String
    public let episodeSort: Float?
    public let subjectName: String?
    public let subjectImageUrl: String?
    public let episodeName: String?

    public init(
        episodeId: Int64,
        subjectId: Int64,
        positionMillis: Int64,
        durationMillis: Int64,
        updatedAt: String,
        episodeSort: Float? = nil,
        subjectName: String? = nil,
        subjectImageUrl: String? = nil,
        episodeName: String? = nil
    ) {
        self.episodeId = episodeId
        self.subjectId = subjectId
        self.positionMillis = positionMillis
        self.durationMillis = durationMillis
        self.updatedAt = updatedAt
        self.episodeSort = episodeSort
        self.subjectName = subjectName
        self.subjectImageUrl = subjectImageUrl
        self.episodeName = episodeName
    }
}

public struct AniUpdateCollection: Codable, Equatable, Hashable, Sendable {
    public let opType: String
    public let subjectId: Int64
    public let collectionType: AniCollectionType?
    public let rating: AniSelfRatingInfo?

    public init(
        opType: String,
        subjectId: Int64,
        collectionType: AniCollectionType? = nil,
        rating: AniSelfRatingInfo? = nil
    ) {
        self.opType = opType
        self.subjectId = subjectId
        self.collectionType = collectionType
        self.rating = rating
    }
}

public struct AniUpdateEpisodeCollection: Codable, Equatable, Hashable, Sendable {
    public let opType: String
    public let subjectId: Int64
    public let episodeId: Int64
    public let episodeCollectionType: AniEpisodeCollectionType?

    public init(
        opType: String,
        subjectId: Int64,
        episodeId: Int64,
        episodeCollectionType: AniEpisodeCollectionType? = nil
    ) {
        self.opType = opType
        self.subjectId = subjectId
        self.episodeId = episodeId
        self.episodeCollectionType = episodeCollectionType
    }
}

public struct AniUpdateEpisodeCollectionRequest: Codable, Equatable, Hashable, Sendable {
    public let episodeCollectionType: AniEpisodeCollectionTypeUpdate

    public init(
        episodeCollectionType: AniEpisodeCollectionTypeUpdate
    ) {
        self.episodeCollectionType = episodeCollectionType
    }
}

public struct AniUpdateInfo: Codable, Equatable, Hashable, Sendable {
    public let version: String
    public let downloadUrlAlternatives: [String]
    public let publishTime: Int64
    public let description: String

    public init(
        version: String,
        downloadUrlAlternatives: [String],
        publishTime: Int64,
        description: String
    ) {
        self.version = version
        self.downloadUrlAlternatives = downloadUrlAlternatives
        self.publishTime = publishTime
        self.description = description
    }
}

public struct AniUpdateProfileRequest: Codable, Equatable, Hashable, Sendable {
    public let newNickname: String?

    public init(
        newNickname: String? = nil
    ) {
        self.newNickname = newNickname
    }
}

public struct AniUpdateSubjectCollectionRequest: Codable, Equatable, Hashable, Sendable {
    public let collectionType: AniCollectionType?
    public let selfRating: AniSelfRatingInfo?

    public init(
        collectionType: AniCollectionType? = nil,
        selfRating: AniSelfRatingInfo? = nil
    ) {
        self.collectionType = collectionType
        self.selfRating = selfRating
    }
}

public struct AniUserAuthRoutingAuthenticationResponse: Codable, Equatable, Hashable, Sendable {
    public let userId: String
    public let tokens: AniAniTokens
    public let user: AniAniSelfUser

    public init(
        userId: String,
        tokens: AniAniTokens,
        user: AniAniSelfUser
    ) {
        self.userId = userId
        self.tokens = tokens
        self.user = user
    }
}

public struct AniUserAuthRoutingLoginResponse: Codable, Equatable, Hashable, Sendable {
    public let userId: String
    public let tokens: AniAniTokens
    public let user: AniAniSelfUser

    public init(
        userId: String,
        tokens: AniAniTokens,
        user: AniAniSelfUser
    ) {
        self.userId = userId
        self.tokens = tokens
        self.user = user
    }
}

public struct AniUserAuthRoutingSendOptResponse: Codable, Equatable, Hashable, Sendable {
    public let otpId: String
    public let hasExistingUser: Bool

    public init(
        otpId: String,
        hasExistingUser: Bool
    ) {
        self.otpId = otpId
        self.hasExistingUser = hasExistingUser
    }
}

public struct AniWatchTogetherJoinResponse: Codable, Equatable, Hashable, Sendable {
    public let roomId: String
    public let created: Bool
    public let isHost: Bool
    public let sessionNonce: String
    public let serverTime: Int64
    public let snapshot: AniWatchTogetherRoomSnapshot

    public init(
        roomId: String,
        created: Bool,
        isHost: Bool,
        sessionNonce: String,
        serverTime: Int64,
        snapshot: AniWatchTogetherRoomSnapshot
    ) {
        self.roomId = roomId
        self.created = created
        self.isHost = isHost
        self.sessionNonce = sessionNonce
        self.serverTime = serverTime
        self.snapshot = snapshot
    }
}

public struct AniWatchTogetherMember: Codable, Equatable, Hashable, Sendable {
    public let userId: String
    public let nickname: String
    public let isHost: Bool
    public let following: Bool
    public let state: AniWatchTogetherMemberState
    public let lastSeenAt: Int64
    public let avatarUrl: String?
    public let watching: AniWatchTogetherWatchingInfo?

    public init(
        userId: String,
        nickname: String,
        isHost: Bool,
        following: Bool,
        state: AniWatchTogetherMemberState,
        lastSeenAt: Int64,
        avatarUrl: String? = nil,
        watching: AniWatchTogetherWatchingInfo? = nil
    ) {
        self.userId = userId
        self.nickname = nickname
        self.isHost = isHost
        self.following = following
        self.state = state
        self.lastSeenAt = lastSeenAt
        self.avatarUrl = avatarUrl
        self.watching = watching
    }
}

public enum AniWatchTogetherMemberState: String, Codable, Equatable, Hashable, CaseIterable, Sendable {
    case idle = "IDLE"
    case watching = "WATCHING"
    case disconnected = "DISCONNECTED"
}

public enum AniWatchTogetherMembership: String, Codable, Equatable, Hashable, CaseIterable, Sendable {
    case ok = "OK"
    case kickedTimeout = "KICKED_TIMEOUT"
    case replaced = "REPLACED"
    case roomClosed = "ROOM_CLOSED"
    case notMember = "NOT_MEMBER"
}

public struct AniWatchTogetherPlayback: Codable, Equatable, Hashable, Sendable {
    public let info: AniWatchTogetherWatchingInfo
    public let reportedAt: Int64

    public init(
        info: AniWatchTogetherWatchingInfo,
        reportedAt: Int64
    ) {
        self.info = info
        self.reportedAt = reportedAt
    }
}

public struct AniWatchTogetherReportResponse: Codable, Equatable, Hashable, Sendable {
    public let serverTime: Int64
    public let membership: AniWatchTogetherMembership
    public let version: Int64
    public let snapshot: AniWatchTogetherRoomSnapshot?

    public init(
        serverTime: Int64,
        membership: AniWatchTogetherMembership,
        version: Int64,
        snapshot: AniWatchTogetherRoomSnapshot? = nil
    ) {
        self.serverTime = serverTime
        self.membership = membership
        self.version = version
        self.snapshot = snapshot
    }
}

public struct AniWatchTogetherRoomSnapshot: Codable, Equatable, Hashable, Sendable {
    public let roomId: String
    public let roomName: String
    public let version: Int64
    public let status: AniWatchTogetherRoomStatus
    public let hostUserId: String
    public let serverTime: Int64
    public let members: [AniWatchTogetherMember]
    public let closedReason: String?
    public let playback: AniWatchTogetherPlayback?

    public init(
        roomId: String,
        roomName: String,
        version: Int64,
        status: AniWatchTogetherRoomStatus,
        hostUserId: String,
        serverTime: Int64,
        members: [AniWatchTogetherMember],
        closedReason: String? = nil,
        playback: AniWatchTogetherPlayback? = nil
    ) {
        self.roomId = roomId
        self.roomName = roomName
        self.version = version
        self.status = status
        self.hostUserId = hostUserId
        self.serverTime = serverTime
        self.members = members
        self.closedReason = closedReason
        self.playback = playback
    }
}

public enum AniWatchTogetherRoomStatus: String, Codable, Equatable, Hashable, CaseIterable, Sendable {
    case `open` = "OPEN"
    case closed = "CLOSED"
}

public struct AniWatchTogetherWatchingInfo: Codable, Equatable, Hashable, Sendable {
    public let subjectId: Int
    public let episodeId: Int
    public let subjectName: String
    public let episodeSort: String
    public let episodeName: String
    public let positionMillis: Int64
    public let positionAtMillis: Int64
    public let durationMillis: Int64
    public let paused: Bool
    public let buffering: Bool
    public let loading: Bool
    public let playbackRate: Float

    public init(
        subjectId: Int,
        episodeId: Int,
        subjectName: String,
        episodeSort: String,
        episodeName: String,
        positionMillis: Int64,
        positionAtMillis: Int64,
        durationMillis: Int64,
        paused: Bool,
        buffering: Bool,
        loading: Bool,
        playbackRate: Float
    ) {
        self.subjectId = subjectId
        self.episodeId = episodeId
        self.subjectName = subjectName
        self.episodeSort = episodeSort
        self.episodeName = episodeName
        self.positionMillis = positionMillis
        self.positionAtMillis = positionAtMillis
        self.durationMillis = durationMillis
        self.paused = paused
        self.buffering = buffering
        self.loading = loading
        self.playbackRate = playbackRate
    }
}
