import AniAPI
import AniCore
import AniData
import Foundation

public struct PlaybackSyncResult: Sendable {
    public let sentHistory: Int
    public let receivedHistory: Int
    public let sentCollections: Int
    public let historyMissingMetadata: Int
}

extension AppContainer {
    public var playbackOwnerID: String { sessionManager.currentUser?.id ?? "" }

    /// Uploads and pulls history for the captured account, and acknowledges only submitted rows.
    public func syncPlaybackHistory() async throws -> PlaybackSyncResult {
        guard !isSyncingPlaybackHistory else {
            throw AniHTTPError.decodingFailed(AniL10n.string(forKey: "playback_sync_busy", fallback: "Playback sync is already running."))
        }
        isSyncingPlaybackHistory = true
        defer { isSyncingPlaybackHistory = false }

        let session = try await sessionManager.captureAccountSession()
        let ownerID = session.ownerID
        let pending = try await playbackHistoryRepository.pendingOperations(ownerID: ownerID)
        let cursor = try await playbackHistoryRepository.syncCursor(ownerID: ownerID)
        let timestamp = ISO8601DateFormatter()
        timestamp.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let secondsTimestamp = ISO8601DateFormatter()
        var ops: [AniPlaybackHistoryOp] = []
        var sentIDs: [Int64] = []

        for item in pending {
            guard let id = item.id else { continue }
            if item.opType == "DELETE", let deletedAt = item.deletedAtMillis {
                let date = Date(timeIntervalSince1970: Double(deletedAt) / 1000)
                ops.append(.delete(AniDELETE(episodeId: item.episodeId, deletedAt: timestamp.string(from: date))))
            } else if item.opType == "UPSERT", let subjectID = item.subjectId, subjectID > 0,
                      let updatedAt = item.updatedAtMillis {
                let date = Date(timeIntervalSince1970: Double(updatedAt) / 1000)
                ops.append(.upsert(AniUPSERT(
                    episodeId: item.episodeId, subjectId: subjectID,
                    positionMillis: item.positionMillis ?? 0, durationMillis: item.durationMillis ?? 0,
                    updatedAt: timestamp.string(from: date), episodeSort: item.episodeSort.map(Float.init),
                    subjectName: item.subjectName, subjectImageUrl: item.subjectImageUrl, episodeName: item.episodeName
                )))
            } else {
                continue
            }
            sentIDs.append(id)
        }

        func milliseconds(_ value: String) throws -> Int64 {
            guard let date = timestamp.date(from: value) ?? secondsTimestamp.date(from: value) else {
                throw AniHTTPError.decodingFailed("Invalid playback history timestamp")
            }
            return Int64((date.timeIntervalSince1970 * 1000).rounded())
        }

        try sessionManager.checkCurrent(session)
        let request = AniSyncRequest(ops: ops.isEmpty ? nil : ops, lastSyncAt: cursor)
        let result: AniPlaybackHistorySyncResponse
        do {
            result = try await AniHTTPClient.$pinnedBearerToken.withValue(session.token) {
                try await api.playbackHistory.sync(aniSyncRequest: request)
            }
        } catch {
            _ = try? await syncEpisodeCollections(session)
            throw error
        }
        try sessionManager.checkCurrent(session)
        let upserts = try result.upserts.map { item in
            PlaybackHistoryRecord(
                episodeId: item.episodeId, positionMillis: item.positionMillis, subjectId: item.subjectId,
                episodeSort: item.episodeSort.map(Double.init), subjectName: item.subjectName,
                subjectImageUrl: item.subjectImageUrl, episodeName: item.episodeName,
                durationMillis: item.durationMillis, updatedAtMillis: try milliseconds(item.updatedAt)
            )
        }
        let deletes = try result.deletes.map { item in
            let deletedAt = try milliseconds(item.deletedAt)
            return PlaybackHistoryRecord(
                episodeId: item.episodeId, positionMillis: 0,
                updatedAtMillis: deletedAt, deletedAtMillis: deletedAt
            )
        }
        try await playbackHistoryRepository.applyRemoteSync(
            ownerID: ownerID, remoteRecords: upserts + deletes, sentIDs: sentIDs, cursor: result.nextSyncAt
        )

        let sentCollections = try await syncEpisodeCollections(session)
        return PlaybackSyncResult(
            sentHistory: sentIDs.count,
            receivedHistory: upserts.count + deletes.count,
            sentCollections: sentCollections,
            historyMissingMetadata: pending.count - sentIDs.count
        )
    }

    private func syncEpisodeCollections(_ session: SessionManager.AccountSession) async throws -> Int {
        let collections = try await episodeCollectionPendingRepository.allPending(ownerID: session.ownerID)
        var sentCollections = 0
        for collection in collections {
            guard let id = collection.id,
                  let type = AniEpisodeCollectionTypeUpdate(rawValue: collection.collectionType) else { continue }
            try sessionManager.checkCurrent(session)
            try await AniHTTPClient.$pinnedBearerToken.withValue(session.token) {
                _ = try await api.subjects.updateEpisodeCollection(
                    subjectId: collection.subjectId, episodeId: collection.episodeId,
                    aniUpdateEpisodeCollectionRequest: AniUpdateEpisodeCollectionRequest(episodeCollectionType: type)
                )
            }
            try sessionManager.checkCurrent(session)
            try await episodeCollectionPendingRepository.remove(id: id, ownerID: session.ownerID)
            sentCollections += 1
        }
        return sentCollections
    }

    public func flushPendingOfflineSync() async {
        guard sessionManager.isSignedIn, !isSyncingPlaybackHistory else { return }
        _ = try? await syncPlaybackHistory()
    }

    public func setEpisodeCollection(
        subjectID: Int64, episodeID: Int64, type: AniEpisodeCollectionTypeUpdate, ownerID: String
    ) async throws {
        guard !ownerID.isEmpty, ownerID == playbackOwnerID else { throw CancellationError() }
        try await episodeCollectionPendingRepository.enqueue(
            subjectID: subjectID, episodeID: episodeID, collectionType: type.rawValue, ownerID: ownerID
        )
        guard !isSyncingPlaybackHistory else { return }
        isSyncingPlaybackHistory = true
        defer { isSyncingPlaybackHistory = false }
        guard let session = try? await sessionManager.captureAccountSession(), session.ownerID == ownerID else { return }
        _ = try? await syncEpisodeCollections(session)
    }
}
