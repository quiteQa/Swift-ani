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
                        Label("\(pendingCount) pending sync items", systemImage: "arrow.triangle.2.circlepath")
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
                            Text(record.subjectName ?? "Unknown Anime")
                                .font(.headline)
                                .lineLimit(1)
                            Text("Ep. \(record.episodeSort.map { String(format: "%g", $0) } ?? "?") \(record.episodeName ?? "")")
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
                        Label("Delete", systemImage: "trash")
                    }
                }
            }
        }
        .overlay {
            if records.isEmpty {
                ContentUnavailableView("No Playback History", systemImage: "clock.arrow.circlepath")
            }
        }
        .navigationTitle("Playback History")
        .toolbar {
            ToolbarItem(placement: .automatic) {
                Button(action: onOpenSyncStatus) {
                    Image(systemName: "icloud.and.arrow.up")
                }
            }
        }
        .task { await load() }
    }

    private func load() async {
        records = (try? await container.playbackHistoryRepository.activeHistory()) ?? []
        pendingCount = (try? await container.playbackHistoryRepository.pendingOperations().count) ?? 0
    }
}

/// Inspects and flushes pending offline playback & episode collection sync operations.
public struct PlaybackHistorySyncStatusView: View {
    private let container: AppContainer
    @State private var playbackOps: [PlaybackHistoryPendingOpRecord] = []
    @State private var episodeOps: [EpisodeCollectionPendingOpRecord] = []
    @State private var isSyncing = false

    public init(container: AppContainer) {
        self.container = container
    }

    public var body: some View {
        List {
            Section("Pending Playback History (\(playbackOps.count))") {
                ForEach(playbackOps, id: \.id) { op in
                    HStack {
                        Text(op.opType)
                            .font(.caption.bold())
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.accentColor.opacity(0.18), in: Capsule())
                        Text("Episode #\(op.episodeId)")
                        Spacer()
                    }
                }
            }
            Section("Pending Episode Collections (\(episodeOps.count))") {
                ForEach(episodeOps, id: \.episodeId) { op in
                    HStack {
                        Text(op.collectionType)
                            .font(.caption.bold())
                        Text("Episode #\(op.episodeId)")
                    }
                }
            }
        }
        .overlay {
            if playbackOps.isEmpty && episodeOps.isEmpty {
                ContentUnavailableView("All Changes Synced", systemImage: "checkmark.icloud")
            }
        }
        .navigationTitle("Sync Status")
        .toolbar {
            ToolbarItem(placement: .automatic) {
                Button("Sync Now") {
                    Task { await flushPending() }
                }
                .disabled(isSyncing || (playbackOps.isEmpty && episodeOps.isEmpty))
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
        defer { isSyncing = false }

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
                    ContentUnavailableView("No Conflicts", systemImage: "checkmark.seal")
                } else {
                    ForEach(mergeState.conflicts, id: \.subjectId) { conflict in
                        Section(conflict.subjectNameCn ?? conflict.subjectName ?? "Subject #\(conflict.subjectId)") {
                            ForEach(Array(conflict.fields.enumerated()), id: \.offset) { _, field in
                                HStack {
                                    Text(field.fieldType.rawValue)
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
        .navigationTitle("Bangumi Merge")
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
}
