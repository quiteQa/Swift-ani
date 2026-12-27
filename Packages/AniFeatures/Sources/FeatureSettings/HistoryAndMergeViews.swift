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
                            guard record.ownerId == container.playbackOwnerID else { return }
                            try? await container.playbackHistoryRepository.markDeleted(episodeID: record.episodeId, ownerID: record.ownerId)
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
        let ownerID = container.playbackOwnerID
        let history = (try? await container.playbackHistoryRepository.activeHistory(ownerID: ownerID)) ?? []
        let pending = (try? await container.playbackHistoryRepository.pendingOperations(ownerID: ownerID).count) ?? 0
        guard ownerID == container.playbackOwnerID else { return }
        records = history
        pendingCount = pending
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
        let ownerID = container.playbackOwnerID
        let history = (try? await container.playbackHistoryRepository.pendingOperations(ownerID: ownerID)) ?? []
        let collections = (try? await container.episodeCollectionPendingRepository.allPending(ownerID: ownerID)) ?? []
        guard ownerID == container.playbackOwnerID else { return }
        playbackOps = history
        episodeOps = collections
    }

    private func flushPending() async {
        isSyncing = true
        syncStatusMessage = nil
        defer { isSyncing = false }

        do {
            let result = try await container.syncPlaybackHistory()
            syncStatusMessage = String(
                format: AniL10n.string(forKey: "playback_sync_summary", fallback: "Submitted %1$lld progress records and %2$lld collection changes. Received %3$lld cloud changes."),
                Int64(result.sentHistory), Int64(result.sentCollections), Int64(result.receivedHistory)
            )
            if result.historyMissingMetadata > 0 {
                let pending = String(
                    format: AniL10n.string(forKey: "playback_sync_missing_metadata", fallback: "%lld local records need more metadata before syncing."),
                    Int64(result.historyMissingMetadata)
                )
                syncStatusMessage = (syncStatusMessage ?? "") + " " + pending
            }
        } catch is CancellationError {
            syncStatusMessage = nil
        } catch {
            syncStatusMessage = "播放记录同步失败：\(error.localizedDescription)"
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
