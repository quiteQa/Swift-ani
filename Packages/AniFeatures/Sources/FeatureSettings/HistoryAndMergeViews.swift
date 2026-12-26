import AniAPI
import AniCore
import AniData
import AniDesignSystem
import AniDomain
import SwiftUI

/// Local + cloud-synced playback history list (`NavRoutes.PlaybackHistory`).
public struct PlaybackHistoryView: View {
    private let container: AppContainer
    private let onOpenEpisode: (_ subjectID: Int, _ episodeID: Int) -> Void
    private let onOpenSyncStatus: () -> Void

    @State private var records: [PlaybackHistoryRecord] = []
    @State private var pendingCount = 0

    public init(
        container: AppContainer,
        onOpenEpisode: @escaping (_ subjectID: Int, _ episodeID: Int) -> Void,
        onOpenSyncStatus: @escaping () -> Void
    ) {
        self.container = container
        self.onOpenEpisode = onOpenEpisode
        self.onOpenSyncStatus = onOpenSyncStatus
    }

    public var body: some View {
        List {
            if pendingCount > 0 {
                Section {
                    Button(action: onOpenSyncStatus) {
                        Label("\(pendingCount) 条待同步记录", systemImage: "arrow.triangle.2.circlepath")
                            .foregroundStyle(.orange)
                    }
                }
            }

            ForEach(records, id: \.episodeId) { record in
                Button {
                    onOpenEpisode(Int(record.subjectId ?? 0), Int(record.episodeId))
                } label: {
                    HStack(spacing: 12) {
                        AniAsyncImage(urlString: record.subjectImageUrl)
                            .frame(width: 54, height: 76)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                        VStack(alignment: .leading, spacing: 4) {
                            Text(record.subjectName ?? AniL10n.string(forKey: "playback_history_unknown_subject", fallback: "未知番剧"))
                                .font(.headline)
                                .lineLimit(1)
                            Text("第 \(record.episodeSort.map { String(format: "%g", $0) } ?? "?") 集 \(record.episodeName ?? "")")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            if let dur = record.durationMillis, dur > 0 {
                                ProgressView(value: Double(record.positionMillis), total: Double(dur))
                            }
                        }
                    }
                }
                .buttonStyle(.plain)
                .swipeActions {
                    Button(role: .destructive) {
                        Task {
                            try? await container.playbackHistoryRepository.markDeleted(episodeID: record.episodeId)
                            await load()
                        }
                    } label: {
                        Label("删除", systemImage: "trash")
                    }
                }
            }
        }
        .overlay {
            if records.isEmpty {
                ContentUnavailableView(
                    AniL10n.string(forKey: "playback_history_empty", fallback: "暂无播放历史"),
                    systemImage: "clock.arrow.circlepath"
                )
            }
        }
        .navigationTitle(AniL10n.string(forKey: "playback_history_title", fallback: "播放历史"))
        .toolbar {
            ToolbarItem(placement: .automatic) {
                Button(action: onOpenSyncStatus) {
                    Image(systemName: "icloud.and.arrow.up")
                }
            }
        }
        .refreshable { await load() }
        .task { await load() }
    }

    private func load() async {
        records = (try? await container.playbackHistoryRepository.activeHistory()) ?? []
        pendingCount = (try? await container.playbackHistoryRepository.pendingOperations().count) ?? 0
    }
}

/// Inspects and flushes pending offline playback & episode collection sync operations with cloud merge.
public struct PlaybackHistorySyncStatusView: View {
    private let container: AppContainer
    @State private var playbackOps: [PlaybackHistoryPendingOpRecord] = []
    @State private var episodeOps: [EpisodeCollectionPendingOpRecord] = []
    @State private var isSyncing = false
    @State private var syncStatusMessage: String?

    public init(container: AppContainer) {
        self.container = container
    }

    public var body: some View {
        List {
            if let syncStatusMessage {
                Section {
                    Text(syncStatusMessage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Section("待同步播放历史（\(playbackOps.count)）") {
                ForEach(playbackOps, id: \.id) { op in
                    HStack {
                        Text(op.opType == "DELETE" ? "删除" : "更新")
                            .font(.caption.bold())
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.accentColor.opacity(0.18), in: Capsule())
                        Text("剧集 #\(op.episodeId)")
                        Spacer()
                    }
                }
            }
            Section("待同步剧集收藏（\(episodeOps.count)）") {
                ForEach(episodeOps, id: \.episodeId) { op in
                    HStack {
                        Text(op.collectionType == "DONE" ? "已看" : "未看")
                            .font(.caption.bold())
                        Text("剧集 #\(op.episodeId)")
                    }
                }
            }
        }
        .overlay {
            if playbackOps.isEmpty && episodeOps.isEmpty && syncStatusMessage == nil {
                ContentUnavailableView(
                    AniL10n.string(forKey: "playback_history_sync_empty", fallback: "所有更改已同步"),
                    systemImage: "checkmark.icloud"
                )
            }
        }
        .navigationTitle(AniL10n.string(forKey: "playback_history_sync_status_title", fallback: "同步状态"))
        .toolbar {
            ToolbarItem(placement: .automatic) {
                Button("立即同步") {
                    Task { await flushPending() }
                }
                .disabled(isSyncing || !container.sessionManager.isSignedIn)
            }
        }
        .task { await load() }
    }

    private func load() async {
        playbackOps = (try? await container.playbackHistoryRepository.pendingOperations()) ?? []
        episodeOps = (try? await container.episodeCollectionPendingRepository.allPending()) ?? []
    }

    private func flushPending() async {
        isSyncing = true
        syncStatusMessage = nil
        defer { isSyncing = false }

        let isoFormatter = ISO8601DateFormatter()
        isoFormatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]

        // 1. Sync pending playback history ops & pull cloud updates
        let ops: [AniPlaybackHistoryOp] = playbackOps.compactMap { op in
            if op.opType == "DELETE" {
                let ts = Date(timeIntervalSince1970: Double(op.deletedAtMillis ?? Int64(Date().timeIntervalSince1970 * 1000)) / 1000.0)
                return .delete(AniDELETE(episodeId: op.episodeId, deletedAt: isoFormatter.string(from: ts)))
            }
            guard let subjectId = op.subjectId else { return nil }
            let ts = Date(timeIntervalSince1970: Double(op.updatedAtMillis ?? Int64(Date().timeIntervalSince1970 * 1000)) / 1000.0)
            return .upsert(AniUPSERT(
                episodeId: op.episodeId,
                subjectId: subjectId,
                positionMillis: op.positionMillis ?? 0,
                durationMillis: op.durationMillis ?? 0,
                updatedAt: isoFormatter.string(from: ts),
                episodeSort: op.episodeSort.map(Float.init),
                subjectName: op.subjectName,
                subjectImageUrl: op.subjectImageUrl,
                episodeName: op.episodeName
            ))
        }

        do {
            let syncRes = try await container.api.playbackHistory.sync(
                aniSyncRequest: AniSyncRequest(ops: ops.isEmpty ? nil : ops, lastSyncAt: nil)
            )
            let clearedIDs = playbackOps.compactMap(\.id)
            try? await container.playbackHistoryRepository.clearPendingOperations(ids: clearedIDs)

            let remoteUpserts: [PlaybackHistoryRecord] = syncRes.upserts.map { item in
                let parsedDate = isoFormatter.date(from: item.updatedAt) ?? Date()
                return PlaybackHistoryRecord(
                    episodeId: item.episodeId,
                    positionMillis: item.positionMillis,
                    subjectId: item.subjectId,
                    episodeSort: item.episodeSort.map(Double.init),
                    subjectName: item.subjectName,
                    subjectImageUrl: item.subjectImageUrl,
                    episodeName: item.episodeName,
                    durationMillis: item.durationMillis,
                    updatedAtMillis: Int64(parsedDate.timeIntervalSince1970 * 1000),
                    deletedAtMillis: nil
                )
            }
            let remoteDeletes = syncRes.deletes.map(\.episodeId)
            try? await container.playbackHistoryRepository.applyRemoteSync(
                upserts: remoteUpserts,
                deletedEpisodeIDs: remoteDeletes
            )
            syncStatusMessage = "已同步 \(ops.count) 条本地操作 · 拉取 \(remoteUpserts.count) 条云端记录"
        } catch {
            syncStatusMessage = "播放记录同步失败：\(error.localizedDescription)"
        }

        // 2. Flush pending episode collection updates
        for op in episodeOps {
            let updateType: AniEpisodeCollectionTypeUpdate = op.collectionType == "DONE" ? .done : .notCollected
            if (try? await container.api.subjects.updateEpisodeCollection(
                subjectId: op.subjectId,
                episodeId: op.episodeId,
                aniUpdateEpisodeCollectionRequest: AniUpdateEpisodeCollectionRequest(episodeCollectionType: updateType)
            )) != nil {
                try? await container.episodeCollectionPendingRepository.remove(episodeID: op.episodeId)
            }
        }
        await load()
    }
}

/// Resolves collection conflicts between Animeko and Bangumi (`NavRoutes.BangumiMerge`).
public struct BangumiMergeView: View {
    private let container: AppContainer
    @State private var mergeState: AniBangumiMergeState?
    @State private var isLoading = true
    @State private var errorMessage: String?

    public init(container: AppContainer) {
        self.container = container
    }

    public var body: some View {
        List {
            if let mergeState {
                if mergeState.conflicts.isEmpty {
                    ContentUnavailableView("暂无冲突", systemImage: "checkmark.seal")
                } else {
                    ForEach(mergeState.conflicts, id: \.subjectId) { conflict in
                        Section(conflict.subjectNameCn ?? conflict.subjectName ?? "条目 #\(conflict.subjectId)") {
                            ForEach(Array(conflict.fields.enumerated()), id: \.offset) { _, field in
                                HStack {
                                    Text(conflictFieldTitle(field.fieldType))
                                        .font(.subheadline.weight(.medium))
                                    Spacer()
                                    Button("Animeko") {
                                        Task { await resolve(subjectID: conflict.subjectId, field: field.fieldType, side: .animeko) }
                                    }
                                    .buttonStyle(.bordered)
                                    Button("Bangumi") {
                                        Task { await resolve(subjectID: conflict.subjectId, field: field.fieldType, side: .bangumi) }
                                    }
                                    .buttonStyle(.borderedProminent)
                                }
                            }
                        }
                    }
                }
            }
        }
        .overlay {
            if isLoading && mergeState == nil {
                ProgressView()
            } else if let errorMessage, mergeState == nil {
                LoadErrorCardView(message: errorMessage) { Task { await load() } }
            }
        }
        .navigationTitle(AniL10n.string(forKey: "bangumi_merge_title", fallback: "Bangumi 冲突"))
        .task { await load() }
    }

    private func load() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            mergeState = try await container.api.bangumi.getMergeState()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func resolve(subjectID: Int64, field: AniBangumiConflictFieldType, side: AniBangumiMergeSide) async {
        let req = AniResolveMergeConflictsRequest(resolutions: [
            AniBangumiConflictResolution(subjectId: subjectID, fieldType: field, side: side),
        ])
        if let updated = try? await container.api.bangumi.resolveMergeConflicts(aniResolveMergeConflictsRequest: req) {
            mergeState = updated
        }
    }

    private func conflictFieldTitle(_ type: AniBangumiConflictFieldType) -> String {
        switch type {
        case .collection: "收藏状态"
        case .rating: "评分"
        case .episode: "剧集进度"
        }
    }
}
