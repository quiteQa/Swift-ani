import AniCore
import AniData
import AniDesignSystem
import AniDomain
import AniMedia
import SwiftUI
import UniformTypeIdentifiers

/// Offline cache and BitTorrent download management tab (`NavRoutes.Caches`).
public struct DownloadsRootView: View {
    private struct RemoteEndpoint: Equatable {
        let url: String
        let username: String
    }

    @Environment(\.scenePhase) private var scenePhase
    private let container: AppContainer?
    private let subjectIDFilter: Int?
    private let onOpenCacheDetail: (String) -> Void
    private let onOpenSchedule: () -> Void
    private let onOpenNotifications: () -> Void
    private let onOpenAccountSettings: () -> Void
    private let onPlayLocalVideo: (_ url: URL, _ title: String) -> Void
    private let externalSearchQuery: Binding<String>?

    @State private var downloads: [HttpCacheDownloadStateRecord] = []
    @State private var torrentSessions: [TorrentSessionSnapshot] = []
    @State private var remoteTorrents: [RemoteTorrentItem] = []
    @State private var observedEndpoint: RemoteEndpoint?
    @State private var remoteLastUpdated: Date?
    @State private var remoteRefreshFailed = false
    @State private var filterStatus: Int? = nil
    @State private var searchQuery: String = ""
    @State private var totalBytes: Int64 = 0
    @State private var showLocalVideoImporter = false
    @State private var torrentActionError: String?
    @State private var torrentFileSelection: TorrentSessionSnapshot?
    @State private var torrentFiles: [TorrentVideoFile] = []
    @State private var showTorrentFiles = false

    public init(
        container: AppContainer? = nil,
        subjectIDFilter: Int? = nil,
        externalSearchQuery: Binding<String>? = nil,
        onOpenCacheDetail: @escaping (String) -> Void = { _ in },
        onOpenSchedule: @escaping () -> Void = {},
        onOpenNotifications: @escaping () -> Void = {},
        onOpenAccountSettings: @escaping () -> Void = {},
        onPlayLocalVideo: @escaping (_ url: URL, _ title: String) -> Void = { _, _ in }
    ) {
        self.container = container
        self.subjectIDFilter = subjectIDFilter
        self.externalSearchQuery = externalSearchQuery
        self.onOpenCacheDetail = onOpenCacheDetail
        self.onOpenSchedule = onOpenSchedule
        self.onOpenNotifications = onOpenNotifications
        self.onOpenAccountSettings = onOpenAccountSettings
        self.onPlayLocalVideo = onPlayLocalVideo
    }

    private var effectiveSearchText: String {
        externalSearchQuery?.wrappedValue ?? searchQuery
    }

    private var trimmedSearchQuery: String {
        effectiveSearchText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var filteredTorrentSessions: [TorrentSessionSnapshot] {
        let matches = torrentSessions.filter { session in
            switch filterStatus {
            case DownloadTaskStatus.completed.rawValue: return session.state == .completed
            case DownloadTaskStatus.downloading.rawValue: return session.state.isActive
            default: return true
            }
        }
        guard !trimmedSearchQuery.isEmpty else { return matches }
        return matches.filter { session in
            session.name.localizedCaseInsensitiveContains(trimmedSearchQuery)
                || session.primaryFileName.localizedCaseInsensitiveContains(trimmedSearchQuery)
                || session.infoHashHex.localizedCaseInsensitiveContains(trimmedSearchQuery)
        }
    }

    private var remoteEndpoint: RemoteEndpoint? {
        guard subjectIDFilter == nil, let settings = container?.appSettingsState.snapshot.bitTorrent,
              settings.qbtEnabled else { return nil }
        let url = settings.qbtServerURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !url.isEmpty else { return nil }
        return RemoteEndpoint(url: settings.qbtServerURL, username: settings.qbtUsername)
    }

    private var activeRemoteEndpoint: RemoteEndpoint? {
        scenePhase == .active ? remoteEndpoint : nil
    }

    private var filteredRemoteTorrents: [RemoteTorrentItem] {
        guard let remoteEndpoint, observedEndpoint == remoteEndpoint else { return [] }
        return remoteTorrents.filter { item in
            if filterStatus == DownloadTaskStatus.completed.rawValue && !item.isComplete { return false }
            if filterStatus == DownloadTaskStatus.downloading.rawValue && !item.isDownloading { return false }
            return trimmedSearchQuery.isEmpty
                || item.name.localizedCaseInsensitiveContains(trimmedSearchQuery)
                || item.hash.localizedCaseInsensitiveContains(trimmedSearchQuery)
        }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private var filteredDownloads: [HttpCacheDownloadStateRecord] {
        let statusMatched: [HttpCacheDownloadStateRecord]
        if let filterStatus {
            statusMatched = downloads.filter { $0.status == filterStatus }
        } else {
            statusMatched = downloads
        }
        guard !trimmedSearchQuery.isEmpty else { return statusMatched }
        return statusMatched.filter { item in
            (item.displayTitle ?? readableTitle(for: item.downloadId)).localizedCaseInsensitiveContains(trimmedSearchQuery)
                || item.downloadId.localizedCaseInsensitiveContains(trimmedSearchQuery)
                || item.url.localizedCaseInsensitiveContains(trimmedSearchQuery)
                || item.path.localizedCaseInsensitiveContains(trimmedSearchQuery)
        }
    }

    public var body: some View {
        VStack(spacing: 0) {
            Picker("筛选", selection: $filterStatus) {
                Text(AniL10n.string(forKey: "downloads_episode_picker_all", fallback: "全部")).tag(Optional<Int>.none)
                Text(AniL10n.string(forKey: "cache_filter_status_downloading", fallback: "下载中")).tag(Optional(DownloadTaskStatus.downloading.rawValue))
                Text(AniL10n.string(forKey: "cache_filter_status_finished", fallback: "已完成")).tag(Optional(DownloadTaskStatus.completed.rawValue))
            }
            .pickerStyle(.segmented)
            .padding()

            List {
                if !filteredTorrentSessions.isEmpty {
                    Section(AniL10n.string(forKey: "bt_transfer_local", fallback: "On-device BitTorrent")) {
                        if let torrentActionError {
                            Text(torrentActionError).foregroundStyle(.secondary)
                        }
                        ForEach(filteredTorrentSessions) { session in
                            localTorrentRow(session)
                            .swipeActions {
                                Button(role: .destructive) {
                                    Task {
                                        await container?.torrentEngine.remove(infoHashHex: session.infoHashHex)
                                        await load()
                                    }
                                } label: {
                                    Label("删除", systemImage: "trash")
                                }
                                if session.state.isActive {
                                    Button {
                                        Task {
                                            await container?.torrentEngine.pause(infoHashHex: session.infoHashHex)
                                            await load()
                                        }
                                    } label: {
                                        Label(AniL10n.string(forKey: "cache_episode_pause_download", fallback: "Pause"), systemImage: "pause")
                                    }
                                    .tint(.orange)
                                } else if session.state == .paused || session.state == .failed {
                                    Button {
                                        Task {
                                            await container?.torrentEngine.resume(infoHashHex: session.infoHashHex)
                                            await load()
                                        }
                                    } label: {
                                        Label(AniL10n.string(forKey: "cache_episode_resume_download", fallback: "Resume"), systemImage: "play")
                                    }
                                    .tint(.blue)
                                }
                            }
                        }
                    }
                }
                if remoteEndpoint != nil {
                    remoteTorrentSection
                }

                if !downloads.isEmpty {
                    Section {
                        LabeledContent("已缓存空间", value: ByteCountFormatter.string(fromByteCount: totalBytes, countStyle: .file))
                        LabeledContent("任务数", value: "\(downloads.count)")
                    }
                }

                ForEach(filteredDownloads, id: \.downloadId) { item in
                    let taskStatus = DownloadTaskStatus(rawValue: item.status) ?? .queued
                    let isCompletedLocal = taskStatus == .completed && !item.path.isEmpty
                    let displayTitle = item.displayTitle ?? readableTitle(for: item.downloadId)
                    HStack {
                        Button {
                            if isCompletedLocal {
                                onPlayLocalVideo(URL(fileURLWithPath: item.path), displayTitle)
                            } else {
                                onOpenCacheDetail(item.downloadId)
                            }
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(displayTitle)
                                        .font(.subheadline.weight(.medium))
                                        .lineLimit(1)
                                    Text(item.url)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                    HStack(spacing: 8) {
                                        Text(taskStatus.displayTitle)
                                            .font(.caption2.bold())
                                            .foregroundStyle(taskStatus == .completed ? .green : .orange)
                                        Text(ByteCountFormatter.string(fromByteCount: item.downloadedBytes, countStyle: .file))
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                Spacer()
                                if isCompletedLocal {
                                    Image(systemName: "play.circle.fill")
                                        .font(.title3)
                                        .foregroundStyle(Color.accentColor)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        if taskStatus == .downloading {
                            Button {
                                Task {
                                    try? await container?.downloadManager.pauseDownload(id: item.downloadId)
                                    await load()
                                }
                            } label: {
                                Image(systemName: "pause.circle.fill")
                                    .font(.title3)
                                    .foregroundStyle(.orange)
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("暂停")
                        } else if taskStatus == .paused || taskStatus == .failed {
                            Button {
                                Task {
                                    try? await container?.downloadManager.resumeDownload(id: item.downloadId)
                                    await load()
                                }
                            } label: {
                                Image(systemName: taskStatus == .failed ? "arrow.clockwise.circle.fill" : "play.circle.fill")
                                    .font(.title3)
                                    .foregroundStyle(Color.accentColor)
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel(taskStatus == .failed ? "重试" : "继续")
                        }

                        if isCompletedLocal {
                            Button {
                                onOpenCacheDetail(item.downloadId)
                            } label: {
                                Image(systemName: "info.circle")
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                    .contextMenu {
                        if isCompletedLocal {
                            Button {
                                onPlayLocalVideo(URL(fileURLWithPath: item.path), displayTitle)
                            } label: {
                                Label("播放本地视频", systemImage: "play.fill")
                            }
                        }
                        Button {
                            onOpenCacheDetail(item.downloadId)
                        } label: {
                            Label("查看缓存详情", systemImage: "info.circle")
                        }
                    }
                    .swipeActions {
                        Button(role: .destructive) {
                            Task {
                                try? await container?.downloadManager.deleteDownload(id: item.downloadId)
                                await load()
                            }
                        } label: {
                            Label("删除", systemImage: "trash")
                        }

                        if taskStatus == .downloading {
                            Button {
                                Task {
                                    try? await container?.downloadManager.pauseDownload(id: item.downloadId)
                                    await load()
                                }
                            } label: {
                                Label("暂停", systemImage: "pause")
                            }
                            .tint(.orange)
                        } else if taskStatus == .paused || taskStatus == .failed {
                            Button {
                                Task {
                                    try? await container?.downloadManager.resumeDownload(id: item.downloadId)
                                    await load()
                                }
                            } label: {
                                Label(taskStatus == .failed ? "重试" : "继续", systemImage: taskStatus == .failed ? "arrow.clockwise" : "play")
                            }
                            .tint(.blue)
                        }
                    }
                }
            }
            .overlay {
                if filteredDownloads.isEmpty && filteredTorrentSessions.isEmpty {
                    if !trimmedSearchQuery.isEmpty {
                        ContentUnavailableView.search(text: trimmedSearchQuery)
                    } else {
                        ContentUnavailableView(
                            "暂无离线缓存",
                            systemImage: "arrow.down.circle"
                        )
                    }
                }
            }
            .refreshable { await load() }
        }
        .modifier(OptionalDownloadsSearchableModifier(externalSearchQuery: externalSearchQuery, internalSearchQuery: $searchQuery))
        .navigationTitle(
            subjectIDFilter != nil
                ? "番剧缓存"
                : AniL10n.string(forKey: "main_screen_page_cache_management", fallback: "离线缓存")
        )
        #if os(iOS)
        .navigationBarTitleDisplayMode(.large)
        #endif
        .toolbar {
            #if os(iOS)
            ToolbarItem(placement: .topBarLeading) {
                Button(action: onOpenSchedule) {
                    Image(systemName: "calendar")
                        .font(.system(size: 16, weight: .semibold))
                }
            }
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    showLocalVideoImporter = true
                } label: {
                    Label("本地视频", systemImage: "folder.badge.plus")
                }
                Button(action: onOpenNotifications) {
                    ZStack(alignment: .topTrailing) {
                        Image(systemName: "bell")
                            .font(.system(size: 16, weight: .semibold))
                        if container?.notificationBadgeManager.hasUnread == true {
                            Circle()
                                .fill(.red)
                                .frame(width: 8, height: 8)
                                .offset(x: 2, y: -2)
                        }
                    }
                }
                Button(action: onOpenAccountSettings) {
                    if let user = container?.sessionManager.currentUser,
                       let avatarURL = user.smallAvatar ?? user.mediumAvatar,
                       !avatarURL.isEmpty {
                        AniAsyncImage(urlString: avatarURL, contentMode: .fill)
                            .frame(width: 30, height: 30)
                            .clipShape(Circle())
                            .overlay(Circle().stroke(Color.accentColor.opacity(0.65), lineWidth: 1.5))
                    } else {
                        Image(systemName: container?.sessionManager.isSignedIn == true ? "person.crop.circle.fill" : "person.crop.circle")
                            .font(.system(size: 20, weight: .medium))
                    }
                }
            }
            #else
            ToolbarItemGroup(placement: .automatic) {
                Button {
                    showLocalVideoImporter = true
                } label: {
                    Label("本地视频", systemImage: "folder.badge.plus")
                }
                Button(action: onOpenSchedule) { Image(systemName: "calendar") }
                Button(action: onOpenNotifications) { Image(systemName: "bell") }
                Button(action: onOpenAccountSettings) { Image(systemName: "person.crop.circle") }
            }
            #endif
        }
        .fileImporter(
            isPresented: $showLocalVideoImporter,
            allowedContentTypes: Self.supportedLocalVideoTypes,
            allowsMultipleSelection: false
        ) { result in
            if case .success(let urls) = result, let url = urls.first {
                onPlayLocalVideo(url, url.deletingPathExtension().lastPathComponent)
            }
        }
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            repeat {
                await load()
                do {
                    try await Task.sleep(for: .seconds(2))
                } catch {
                    return
                }
            } while !Task.isCancelled
        }
        .task(id: activeRemoteEndpoint) {
            guard let endpoint = activeRemoteEndpoint else { return }
            await observeRemoteTorrents(endpoint)
        }
        .confirmationDialog(
            AniL10n.string(forKey: "bt_select_video_file", fallback: "Choose a video file"),
            isPresented: $showTorrentFiles
        ) {
            ForEach(torrentFiles) { file in
                Button(file.name) {
                    guard let session = torrentFileSelection else { return }
                    Task { await playTorrent(session, file: file) }
                }
            }
        }
    }

    private func localTorrentRow(_ task: TorrentSessionSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            TorrentTransferHeader(
                name: task.name,
                state: Self.localStateLabel(task.state),
                progress: task.totalBytes > 0 ? task.progress : nil,
                isComplete: task.state == .completed,
                isFailed: task.state == .failed
            )
            transferMetric(
                "bt_transfer_size", "Downloaded / total",
                Self.transferAmount(completed: task.downloadedBytes, total: task.totalBytes > 0 ? task.totalBytes : nil)
            )
            transferMetric("bt_transfer_download", "Download speed", Self.transferSpeed(task.downloadSpeedBytesPerSec))
            transferMetric("bt_transfer_eta", "Time remaining", Self.transferETA(task.estimatedSecondsRemaining))
            transferMetric("bt_transfer_connected", "Connected peers", task.connectedPeers.formatted())
            DisclosureGroup(AniL10n.string(forKey: "bt_transfer_details", fallback: "Task details")) {
                VStack(alignment: .leading, spacing: 6) {
                    if task.totalPieces > 0 {
                        transferMetric("bt_transfer_pieces", "Verified pieces", "\(task.completedPieces.formatted()) / \(task.totalPieces.formatted())")
                    }
                    transferMetric("bt_transfer_discovered", "Discovered peers", task.discoveredPeers.formatted())
                    Text(task.primaryFileName)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(task.infoHashHex)
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
            }
            .font(.caption)
            if let error = task.lastError {
                Text(error).font(.caption).foregroundStyle(.secondary)
            }
            if task.streamURLString != nil || task.totalPieces > 0 && (task.state.isActive || task.state == .completed) {
                Button(AniL10n.string(forKey: "bt_transfer_play", fallback: "Play")) {
                    Task { await playTorrent(task) }
                }
                .buttonStyle(.bordered)
                .font(.caption)
            }
        }
        .padding(.vertical, 4)
    }

    private var remoteTorrentSection: some View {
        let tasks = filteredRemoteTorrents
        let isCurrent = observedEndpoint == remoteEndpoint
        return Section {
            if isCurrent && remoteRefreshFailed {
                Text(AniL10n.string(forKey: "bt_transfer_remote_error", fallback: "Could not refresh qBittorrent. Any tasks shown are from the last update."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if tasks.isEmpty {
                if !isCurrent || remoteLastUpdated == nil && !remoteRefreshFailed {
                    ProgressView()
                } else if !remoteRefreshFailed {
                    Text(AniL10n.string(forKey: "bt_transfer_remote_empty", fallback: "No matching qBittorrent tasks."))
                        .foregroundStyle(.secondary)
                }
            }
            ForEach(tasks) { task in
                VStack(alignment: .leading, spacing: 8) {
                    TorrentTransferHeader(
                        name: task.name, state: Self.remoteStateLabel(task),
                        progress: task.progress, isComplete: task.isComplete,
                        isFailed: task.state == "error" || task.state == "missingFiles"
                    )
                    transferMetric("bt_transfer_size", "Downloaded / total", Self.transferAmount(completed: task.completedBytes, total: task.totalBytes))
                    transferMetric("bt_transfer_download", "Download speed", Self.transferSpeed(task.downloadSpeedBytesPerSec))
                    transferMetric("bt_transfer_upload", "Upload speed", Self.transferSpeed(task.uploadSpeedBytesPerSec))
                    transferMetric("bt_transfer_eta", "Time remaining", Self.transferETA(task.isComplete ? nil : task.estimatedSecondsRemaining.map(Double.init)))
                    DisclosureGroup(AniL10n.string(forKey: "bt_transfer_details", fallback: "Task details")) {
                        VStack(alignment: .leading, spacing: 6) {
                            transferMetric("bt_transfer_seeds", "Connected seeds", task.connectedSeeds?.formatted() ?? "—")
                            transferMetric("bt_transfer_leechers", "Connected leechers", task.connectedLeechers?.formatted() ?? "—")
                            transferMetric("bt_transfer_uploaded", "Uploaded", Self.transferAmount(completed: task.uploadedBytes, total: nil))
                            transferMetric("bt_transfer_ratio", "Share ratio", task.ratio?.formatted(.number.precision(.fractionLength(0...2))) ?? "—")
                            Text(task.hash)
                                .font(.caption2.monospaced())
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                        }
                    }
                    .font(.caption)
                }
                .padding(.vertical, 4)
            }
        } header: {
            Text(AniL10n.string(forKey: "bt_transfer_remote", fallback: "Remote qBittorrent"))
        } footer: {
            if isCurrent, let updated = remoteLastUpdated {
                HStack {
                    Text(AniL10n.string(forKey: "bt_transfer_updated", fallback: "Last updated"))
                    Text(updated, style: .relative)
                }
            }
        }
    }

    private func observeRemoteTorrents(_ endpoint: RemoteEndpoint) async {
        guard let container else { return }
        if observedEndpoint != endpoint {
            remoteTorrents = []
            remoteLastUpdated = nil
        }
        observedEndpoint = endpoint
        remoteRefreshFailed = false
        let password: String
        do {
            password = try await container.credentialsManager.loadQBittorrentPassword(
                serverURL: endpoint.url, username: endpoint.username
            ) ?? ""
        } catch {
            if !Task.isCancelled && activeRemoteEndpoint == endpoint { remoteRefreshFailed = true }
            return
        }
        let client = QBittorrentWebClient(
            httpClient: container.httpClient, baseURL: endpoint.url, username: endpoint.username, password: password
        )
        while !Task.isCancelled && activeRemoteEndpoint == endpoint {
            do {
                let tasks = try await client.listTorrents()
                guard !Task.isCancelled, activeRemoteEndpoint == endpoint else { return }
                remoteTorrents = tasks
                remoteLastUpdated = .now
                remoteRefreshFailed = false
            } catch {
                guard !Task.isCancelled, activeRemoteEndpoint == endpoint else { return }
                remoteRefreshFailed = true
            }
            do {
                try await Task.sleep(for: .seconds(remoteRefreshFailed ? 15 : 5))
            } catch {
                return
            }
        }
    }

    private func transferMetric(_ key: String, _ label: String, _ value: String) -> some View {
        LabeledContent(AniL10n.string(forKey: key, fallback: label)) {
            Text(value).monospacedDigit()
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }

    private static func transferAmount(completed: Int64?, total: Int64?) -> String {
        let downloaded = completed.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? "—"
        guard let total, total > 0 else { return downloaded }
        return "\(downloaded) / \(ByteCountFormatter.string(fromByteCount: total, countStyle: .file))"
    }

    private static func transferSpeed(_ bytes: Int64) -> String {
        String(
            format: AniL10n.string(forKey: "bt_transfer_bytes_per_second", fallback: "%@/s"),
            ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
        )
    }

    private static func transferETA(_ seconds: Double?) -> String {
        guard let seconds, seconds.isFinite, seconds >= 0 else { return "—" }
        let formatter = DateComponentsFormatter()
        formatter.allowedUnits = [.day, .hour, .minute, .second]
        formatter.maximumUnitCount = 2
        formatter.unitsStyle = .abbreviated
        return formatter.string(from: max(1, seconds.rounded(.up))) ?? "—"
    }

    private static func localStateLabel(_ state: TorrentSessionState) -> String {
        let key: String
        switch state {
        case .resolvingMetadata: key = "cache_details_torrent_state_downloading_metadata"
        case .connectingPeers: key = "bt_transfer_connecting"
        case .downloading: key = "cache_details_state_downloading"
        case .completed: key = "cache_details_state_completed"
        case .paused: key = "cache_details_state_paused"
        case .failed: key = "cache_details_state_failed"
        }
        return AniL10n.string(forKey: key, fallback: state.rawValue)
    }

    private static func remoteStateLabel(_ task: RemoteTorrentItem) -> String {
        switch task.state {
        case "error", "missingFiles": return localStateLabel(.failed)
        case "pausedDL", "pausedUP", "stoppedDL", "stoppedUP": return localStateLabel(.paused)
        case "uploading", "stalledUP", "forcedUP": return AniL10n.string(forKey: "bt_transfer_seeding", fallback: "Seeding")
        case "stalledDL": return AniL10n.string(forKey: "bt_transfer_stalled", fallback: "Waiting for pieces")
        case "checkingDL", "checkingUP", "checkingResumeData": return AniL10n.string(forKey: "cache_details_torrent_state_checking_files", fallback: "Checking files")
        case "queuedDL", "queuedUP": return AniL10n.string(forKey: "bt_transfer_queued", fallback: "Queued")
        case "metaDL", "forcedMetaDL": return localStateLabel(.resolvingMetadata)
        case "downloading", "forcedDL": return localStateLabel(.downloading)
        default: return task.isComplete ? localStateLabel(.completed) : task.state
        }
    }

    private func playTorrent(_ session: TorrentSessionSnapshot, file: TorrentVideoFile? = nil) async {
        torrentActionError = nil
        do {
            if let url = try await container?.torrentEngine.prepareStream(infoHashHex: session.infoHashHex, fileIndex: file?.id) {
                onPlayLocalVideo(url, file?.name ?? session.primaryFileName)
            } else if file == nil, let files = await container?.torrentEngine.playableFiles(infoHashHex: session.infoHashHex), !files.isEmpty {
                torrentFileSelection = session
                torrentFiles = files
                showTorrentFiles = true
            } else {
                torrentActionError = AniL10n.string(forKey: "bt_file_ambiguous", fallback: "No single video could be matched to the episode.")
            }
        } catch {
            torrentActionError = error.localizedDescription
        }
    }

    private func load() async {
        guard let container else { return }
        let allDownloads = (try? await container.downloadManager.listDownloads()) ?? []
        if let subjectIDFilter {
            downloads = allDownloads.filter { $0.downloadId.hasPrefix("sub\(subjectIDFilter)_") }
            torrentSessions = []
            totalBytes = downloads.reduce(0) { $0 + $1.downloadedBytes }
        } else {
            downloads = allDownloads
            torrentSessions = await container.torrentEngine.listSessions()
            totalBytes = await container.downloadManager.totalCachedBytes()
        }
    }

    private func readableTitle(for downloadID: String) -> String {
        guard downloadID.hasPrefix("sub") else { return downloadID }
        let parts = downloadID.split(separator: "_", omittingEmptySubsequences: false)
        guard parts.count >= 2,
              parts[0].hasPrefix("sub"),
              parts[1].hasPrefix("ep") else {
            return downloadID
        }
        let subjectPart = parts[0].dropFirst(3)
        let episodePart = parts[1].dropFirst(2)
        guard !subjectPart.isEmpty, !episodePart.isEmpty else {
            return downloadID
        }
        return "第 \(episodePart) 话 · 番剧 #\(subjectPart)"
    }

    private static var supportedLocalVideoTypes: [UTType] {
        var types: [UTType] = [.movie, .video, .mpeg4Movie, .quickTimeMovie, .avi, .audiovisualContent]
        for ext in ["mkv", "webm", "flv", "ts", "m2ts", "rmvb"] {
            if let ut = UTType(filenameExtension: ext) {
                types.append(ut)
            }
        }
        return types
    }
}

/// Cache item diagnostic detail view (`NavRoutes.CacheDetail`).
public struct CacheDetailView: View {
    private let cacheID: String
    private let container: AppContainer
    @State private var record: HttpCacheDownloadStateRecord?

    public init(cacheID: String, container: AppContainer) {
        self.cacheID = cacheID
        self.container = container
    }

    public var body: some View {
        Form {
            if let record {
                Section("传输信息") {
                    LabeledContent("ID", value: record.downloadId)
                    LabeledContent("状态", value: (DownloadTaskStatus(rawValue: record.status) ?? .queued).displayTitle)
                    LabeledContent("已下载", value: ByteCountFormatter.string(fromByteCount: record.downloadedBytes, countStyle: .file))
                    LabeledContent("格式", value: record.mediaType.uppercased())
                }
                Section("路径") {
                    LabeledContent("来源 URL", value: record.url)
                    LabeledContent("本地路径", value: record.path)
                }
                if let err = record.error_technicalMessage {
                    Section("错误信息") {
                        Text(err)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                }
            } else {
                ContentUnavailableView("未找到缓存记录", systemImage: "doc.questionmark")
            }
        }
        .navigationTitle(AniL10n.string(forKey: "cache_details_title", fallback: "缓存详情"))
        .task(id: cacheID) {
            let all = (try? await container.downloadManager.listDownloads()) ?? []
            record = all.first { $0.downloadId == cacheID }
        }
    }
}

private struct TorrentTransferHeader: View {
    let name: String
    let state: String
    let progress: Double?
    let isComplete: Bool
    let isFailed: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(name)
                .font(.subheadline.weight(.semibold))
                .lineLimit(2)
            HStack {
                Text(state)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(isFailed ? Color.red : isComplete ? Color.green : Color.secondary)
                Spacer()
                if let progress {
                    Text(progress, format: .percent.precision(.fractionLength(0...1)))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            if let progress {
                ProgressView(value: progress)
                    .tint(isComplete ? Color.green : Color.accentColor)
            }
        }
    }
}

private struct OptionalDownloadsSearchableModifier: ViewModifier {
    let externalSearchQuery: Binding<String>?
    @Binding var internalSearchQuery: String

    func body(content: Content) -> some View {
        if externalSearchQuery == nil {
            content.searchable(text: $internalSearchQuery, prompt: "搜索下载内容")
        } else {
            content
        }
    }
}
