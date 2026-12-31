import AniCore
import AniData
import AniDesignSystem
import AniDomain
import AniMedia
import SwiftUI
import UniformTypeIdentifiers
#if os(iOS)
import UserNotifications
#endif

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
    private let incomingTorrentURL: Binding<URL?>?

    private static let torrentFileType = UTType(importedAs: "org.bittorrent.torrent")

    @State private var downloads: [HttpCacheDownloadStateRecord] = []
    @State private var torrentSessions: [TorrentSessionSnapshot] = []
    @State private var remoteTorrents: [RemoteTorrentItem] = []
    @State private var observedEndpoint: RemoteEndpoint?
    @State private var remoteLastUpdated: Date?
    @State private var remoteRefreshFailed = false
    @State private var filterStatus: Int? = nil
    @State private var searchQuery: String = ""
    @State private var totalBytes: Int64 = 0
    @State private var showFileImporter = false
    @State private var importingTorrentFile = false
    @State private var showTorrentInput = false
    @State private var torrentURLText = ""
    @State private var incomingTorrentFile: URL?
    @State private var isAddingTorrent = false
    @State private var torrentActionError: String?
    @State private var torrentFileSelection: TorrentSessionSnapshot?
    @State private var torrentFiles: [TorrentVideoFile] = []
    @State private var showTorrentFiles = false
    @State private var torrentFileEditor: TorrentFileEditorInput?
    @State private var sharedTorrent: TorrentShareInput?
    @State private var showTorrentRSS = false
    @State private var networkTorrent: TorrentSessionSnapshot?
    #if os(iOS)
    @State private var showTorrentWebDAV = false
    #endif

    public init(
        container: AppContainer? = nil,
        subjectIDFilter: Int? = nil,
        externalSearchQuery: Binding<String>? = nil,
        incomingTorrentURL: Binding<URL?>? = nil,
        onOpenCacheDetail: @escaping (String) -> Void = { _ in },
        onOpenSchedule: @escaping () -> Void = {},
        onOpenNotifications: @escaping () -> Void = {},
        onOpenAccountSettings: @escaping () -> Void = {},
        onPlayLocalVideo: @escaping (_ url: URL, _ title: String) -> Void = { _, _ in }
    ) {
        self.container = container
        self.subjectIDFilter = subjectIDFilter
        self.externalSearchQuery = externalSearchQuery
        self.incomingTorrentURL = incomingTorrentURL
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
            case DownloadTaskStatus.completed.rawValue: return session.state == .completed || session.state == .seeding
            case DownloadTaskStatus.downloading.rawValue: return session.state.isActive && session.state != .seeding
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
        guard subjectIDFilter == nil, let settings = container?.appSettingsState.snapshot.bitTorrent else { return nil }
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
                if let torrentActionError {
                    Label(torrentActionError, systemImage: "exclamationmark.circle")
                        .foregroundStyle(.secondary)
                }
                if isAddingTorrent {
                    ProgressView(AniL10n.string(forKey: "bt_import_working", fallback: "Adding torrent…"))
                }
                if !filteredTorrentSessions.isEmpty {
                    Section(AniL10n.string(forKey: "bt_transfer_local", fallback: "On-device BitTorrent")) {
                        ForEach(filteredTorrentSessions) { session in
                            localTorrentRow(session)
                            .swipeActions {
                                Button(role: .destructive) {
                                    Task {
                                        await updateTorrent { try await $0.remove(session) }
                                    }
                                } label: {
                                    Label("删除", systemImage: "trash")
                                }
                                if session.state.isActive {
                                    Button {
                                        Task {
                                            await updateTorrent { try await $0.pause(session) }
                                        }
                                    } label: {
                                        Label(AniL10n.string(forKey: "cache_episode_pause_download", fallback: "Pause"), systemImage: "pause")
                                    }
                                    .tint(.orange)
                                } else if session.state == .paused || session.state == .failed {
                                    Button {
                                        Task {
                                            await updateTorrent { try await $0.resume(session) }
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
                if filteredDownloads.isEmpty && filteredTorrentSessions.isEmpty && !isAddingTorrent && torrentActionError == nil {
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
                torrentImportMenu
                Button {
                    importingTorrentFile = false
                    showFileImporter = true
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
                torrentImportMenu
                Button {
                    importingTorrentFile = false
                    showFileImporter = true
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
            isPresented: $showFileImporter,
            allowedContentTypes: importingTorrentFile ? [Self.torrentFileType] : Self.supportedLocalVideoTypes,
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .success(let urls):
                guard let url = urls.first else { return }
                if importingTorrentFile {
                    Task { await addTorrent(from: url) }
                } else {
                    onPlayLocalVideo(url, url.deletingPathExtension().lastPathComponent)
                }
            case .failure(let error):
                if importingTorrentFile { torrentActionError = error.localizedDescription }
            }
        }
        .onChange(of: incomingTorrentURL?.wrappedValue, initial: true) { _, url in
            guard let url else { return }
            incomingTorrentURL?.wrappedValue = nil
            presentTorrentInput(for: url)
        }
        .alert(
            AniL10n.string(forKey: "bt_import_title", fallback: "Add torrent"),
            isPresented: $showTorrentInput
        ) {
            if incomingTorrentFile == nil {
                TextField(AniL10n.string(forKey: "bt_import_placeholder", fallback: "Magnet or torrent URL"), text: $torrentURLText)
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    .keyboardType(.URL)
                    #endif
                    .autocorrectionDisabled()
            }
            Button(AniL10n.string(forKey: "bt_import_title", fallback: "Add torrent")) {
                let url = incomingTorrentFile
                    ?? URL(string: torrentURLText.trimmingCharacters(in: .whitespacesAndNewlines))
                guard let url else {
                    torrentActionError = AniL10n.string(forKey: "bt_import_invalid_link", fallback: "Enter a valid magnet or torrent URL.")
                    return
                }
                Task { await addTorrent(from: url) }
            }
            Button(AniL10n.string(forKey: "oauth_cancel", fallback: "Cancel"), role: .cancel) {}
        } message: {
            if let incomingTorrentFile {
                Text(incomingTorrentFile.lastPathComponent)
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
        .sheet(item: $torrentFileEditor) { input in
            TorrentFileEditor(input: input) { priorities, seed in
                guard let queue = container?.torrentDownloads else { return }
                try await queue.setFiles(priorities, for: input.task, seedAfterDownload: seed)
                await load()
            }
        }
        .sheet(item: $sharedTorrent) { input in
            NavigationStack {
                List(input.files) { file in
                    ShareLink(item: file.url) {
                        Label(file.path, systemImage: "square.and.arrow.up")
                    }
                }
                .navigationTitle(AniL10n.string(forKey: "bt_share_completed_files", fallback: "Share downloaded files"))
                .overlay {
                    if input.files.isEmpty {
                        ContentUnavailableView(
                            AniL10n.string(forKey: "bt_no_completed_files", fallback: "No completed files"),
                            systemImage: "tray"
                        )
                    }
                }
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(AniL10n.string(forKey: "settings_media_source_done", fallback: "Done")) {
                            sharedTorrent = nil
                        }
                    }
                }
            }
        }
        .sheet(isPresented: $showTorrentRSS, onDismiss: { Task { await load() } }) {
            if let container {
                TorrentRSSView(
                    feeds: container.torrentRSS, queue: container.torrentDownloads,
                    maxConnections: container.appSettingsState.snapshot.bitTorrent.maxConnections
                )
            }
        }
        .sheet(item: $networkTorrent) { task in
            if let queue = container?.torrentDownloads {
                TorrentNetworkView(queue: queue, task: task)
            }
        }
        #if os(iOS)
        .sheet(isPresented: $showTorrentWebDAV) {
            if let queue = container?.torrentDownloads { TorrentWebDAVView(queue: queue) }
        }
        #endif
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

    @ViewBuilder
    private var torrentImportMenu: some View {
        if container != nil && subjectIDFilter == nil {
            Menu {
                Button {
                    presentTorrentInput()
                } label: {
                    Label(AniL10n.string(forKey: "bt_import_link", fallback: "Add link"), systemImage: "link")
                }
                Button {
                    importingTorrentFile = true
                    showFileImporter = true
                } label: {
                    Label(AniL10n.string(forKey: "bt_import_file", fallback: "Import torrent file"), systemImage: "doc")
                }
                Button {
                    showTorrentRSS = true
                } label: {
                    Label(AniL10n.string(forKey: "bt_rss_title", fallback: "Torrent RSS"), systemImage: "dot.radiowaves.up.forward")
                }
                #if os(iOS)
                Button {
                    showTorrentWebDAV = true
                } label: {
                    Label("WebDAV", systemImage: "externaldrive.connected.to.line.below")
                }
                #endif
            } label: {
                Label(AniL10n.string(forKey: "bt_import_title", fallback: "Add torrent"), systemImage: "plus")
            }
            .disabled(isAddingTorrent)
        }
    }

    private func presentTorrentInput(for url: URL? = nil) {
        incomingTorrentFile = url?.isFileURL == true ? url : nil
        torrentURLText = url?.isFileURL == false ? url?.absoluteString ?? "" : ""
        showTorrentInput = true
    }

    private func addTorrent(from url: URL) async {
        guard let container, !isAddingTorrent else { return }
        guard url.isFileURL || ["magnet", "http", "https"].contains(url.scheme?.lowercased() ?? "") else {
            torrentActionError = AniL10n.string(forKey: "bt_import_invalid_link", fallback: "Enter a valid magnet or torrent URL.")
            return
        }
        isAddingTorrent = true
        torrentActionError = nil
        defer { isAddingTorrent = false }
        do {
            let task = try await container.torrentDownloads.importTorrent(
                from: url, maxConnections: container.appSettingsState.snapshot.bitTorrent.maxConnections
            )
            filterStatus = nil
            searchQuery = ""
            externalSearchQuery?.wrappedValue = ""
            await load()
            if task.state == .selectingFiles {
                await editTorrentFiles(task)
            }
        } catch {
            torrentActionError = error.localizedDescription
        }
    }

    private func updateTorrent(_ update: (TorrentDownloadQueue) async throws -> Void) async {
        guard let queue = container?.torrentDownloads else { return }
        torrentActionError = nil
        do { try await update(queue) }
        catch { torrentActionError = error.localizedDescription }
        await load()
    }

    private func editTorrentFiles(_ task: TorrentSessionSnapshot) async {
        guard let queue = container?.torrentDownloads else { return }
        torrentActionError = nil
        do {
            let files = try await queue.files(for: task)
            if !files.isEmpty { torrentFileEditor = TorrentFileEditorInput(task: task, files: files) }
        } catch {
            torrentActionError = error.localizedDescription
        }
    }

    private func localTorrentRow(_ task: TorrentSessionSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            TorrentTransferHeader(
                name: task.name,
                state: Self.localStateLabel(task.state),
                progress: task.totalBytes > 0 ? task.progress : nil,
                isComplete: task.state == .completed || task.state == .seeding,
                isFailed: task.state == .failed
            )
            transferMetric(
                "bt_transfer_size", "Downloaded / total",
                Self.transferAmount(completed: task.downloadedBytes, total: task.totalBytes > 0 ? task.totalBytes : nil)
            )
            transferMetric("bt_transfer_download", "Download speed", Self.transferSpeed(task.downloadSpeedBytesPerSec))
            if let native = task.nativeTransfer {
                transferMetric("bt_transfer_upload", "Upload speed", Self.transferSpeed(native.uploadBytesPerSecond))
                transferMetric("bt_transfer_uploaded", "Uploaded", ByteCountFormatter.string(fromByteCount: native.uploadedBytes, countStyle: .file))
            }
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
            if let native = task.nativeTransfer {
                Button(AniL10n.string(forKey: "bt_network_title", fallback: "Trackers and peers")) {
                    networkTorrent = task
                }
                .buttonStyle(.bordered)
                .font(.caption)
                if native.hasSelection {
                    Toggle(AniL10n.string(forKey: "bt_sequential", fallback: "Sequential download"),
                           isOn: Binding(get: { native.sequentialDownload == true }, set: { enabled in
                               Task { await updateTorrent { try await $0.setSequential(enabled, for: task) } }
                           }))
                    .font(.caption)
                }
                if native.canEditFiles {
                    Button(AniL10n.string(forKey: "bt_native_files", fallback: "Torrent files")) {
                        Task { await editTorrentFiles(task) }
                    }
                    .buttonStyle(.bordered)
                    .font(.caption)
                }
                if native.hasSelection {
                    Toggle(AniL10n.string(forKey: "bt_native_seed_after_download", fallback: "Seed after download"),
                           isOn: Binding(get: { native.seedAfterDownload }, set: { enabled in
                               Task { await updateTorrent { try await $0.setSeeding(enabled, for: task) } }
                           }))
                    .font(.caption)
                    Button(AniL10n.string(forKey: "bt_share_completed_files", fallback: "Share downloaded files")) {
                        Task {
                            let files = await container?.torrentDownloads.downloadedFiles(for: task) ?? []
                            sharedTorrent = TorrentShareInput(id: task.id, files: files)
                        }
                    }
                    .buttonStyle(.bordered)
                    .font(.caption)
                    #if os(iOS)
                    if task.state != .completed, task.state != .seeding {
                        Toggle(AniL10n.string(forKey: "bt_notify_when_finished", fallback: "Notify when finished"),
                               isOn: Binding(get: { native.notifyOnCompletion == true }, set: { enabled in
                                   Task { await setTorrentNotification(enabled, for: task) }
                               }))
                        .font(.caption)
                    }
                    if #available(iOS 26.0, *), task.state.isActive, task.state != .seeding {
                        if native.backgroundRequested == true {
                            Text(AniL10n.string(forKey: "bt_background_requested", fallback: "Background continuation requested"))
                                .foregroundStyle(.secondary)
                                .font(.caption)
                        } else {
                            Button(AniL10n.string(forKey: "bt_background_continue", fallback: "Continue in background")) {
                                Task { await updateTorrent { try await $0.requestBackgroundDownload(for: task) } }
                            }
                            .buttonStyle(.bordered)
                            .font(.caption)
                        }
                    }
                    #endif
                }
            }
            let legacyPlayable = task.nativeTransfer == nil
                && (task.streamURLString != nil || task.totalPieces > 0 && (task.state.isActive || task.state == .completed))
            if legacyPlayable || task.nativeTransfer?.canPlayFiles == true {
                Button(AniL10n.string(forKey: "bt_transfer_play", fallback: "Play")) {
                    Task { await playTorrent(task) }
                }
                .buttonStyle(.bordered)
                .font(.caption)
            }
        }
        .padding(.vertical, 4)
    }

    #if os(iOS)
    private func setTorrentNotification(_ enabled: Bool, for task: TorrentSessionSnapshot) async {
        if enabled {
            do {
                guard try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) else {
                    torrentActionError = AniL10n.string(
                        forKey: "bt_notifications_denied", fallback: "Allow Animeko notifications in iOS Settings."
                    )
                    return
                }
            } catch {
                torrentActionError = error.localizedDescription
                return
            }
        }
        await updateTorrent { try await $0.setCompletionNotification(enabled, for: task) }
    }
    #endif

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
        case .selectingFiles: key = "bt_native_selecting"
        case .checkingFiles: key = "cache_details_torrent_state_checking_files"
        case .connectingPeers: key = "bt_transfer_connecting"
        case .downloading: key = "cache_details_state_downloading"
        case .completed: key = "cache_details_state_completed"
        case .seeding: key = "bt_transfer_seeding"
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
            if let url = try await container?.torrentDownloads.preparePlayback(for: session, fileIndex: file?.id) {
                onPlayLocalVideo(url, file?.name ?? session.primaryFileName)
            } else if file == nil, let files = await container?.torrentDownloads.playableFiles(for: session), !files.isEmpty {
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
            torrentSessions = await container.torrentDownloads.listSessions()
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

private struct TorrentFileEditorInput: Identifiable {
    let task: TorrentSessionSnapshot
    let files: [TorrentDownloadFile]
    var id: String { task.id }
}

private struct TorrentShareInput: Identifiable {
    let id: String
    let files: [TorrentSharedFile]
}

private struct TorrentFileEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var priorities: [Int: TorrentFilePriority]
    @State private var seed: Bool
    @State private var error: String?
    @State private var saving = false
    private let input: TorrentFileEditorInput
    private let save: ([Int: TorrentFilePriority], Bool) async throws -> Void

    init(input: TorrentFileEditorInput, save: @escaping ([Int: TorrentFilePriority], Bool) async throws -> Void) {
        self.input = input
        self.save = save
        _priorities = State(initialValue: Dictionary(uniqueKeysWithValues: input.files.map { ($0.id, $0.priority) }))
        _seed = State(initialValue: input.task.nativeTransfer?.seedAfterDownload ?? false)
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Toggle(AniL10n.string(forKey: "bt_native_seed_after_download", fallback: "Seed after download"), isOn: $seed)
                    HStack {
                        Button(AniL10n.string(forKey: "cache_management_select_all_action", fallback: "Select all")) {
                            for file in input.files where priorities[file.id] == .skip { priorities[file.id] = .normal }
                        }
                        Spacer()
                        Button(AniL10n.string(forKey: "cache_management_deselect_all", fallback: "Deselect all")) {
                            for file in input.files { priorities[file.id] = .skip }
                        }
                    }
                    .buttonStyle(.borderless)
                }
                if let error {
                    Label(error, systemImage: "exclamationmark.circle").foregroundStyle(.red)
                }
                Section(input.task.name) {
                    ForEach(input.files) { file in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(file.path)
                            Text(ByteCountFormatter.string(fromByteCount: file.size, countStyle: .file))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            if file.verifiedBytes > 0, file.size > 0 {
                                ProgressView(value: Double(file.verifiedBytes), total: Double(file.size))
                            }
                            Picker(AniL10n.string(forKey: "bt_native_priority", fallback: "Priority"),
                                   selection: Binding(get: { priorities[file.id] ?? .skip },
                                                      set: { priorities[file.id] = $0 })) {
                                ForEach(TorrentFilePriority.allCases, id: \.self) { priority in
                                    Text(Self.title(priority)).tag(priority)
                                }
                            }
                            .pickerStyle(.menu)
                        }
                    }
                }
            }
            .navigationTitle(AniL10n.string(forKey: "bt_native_files", fallback: "Torrent files"))
            .disabled(saving)
            .interactiveDismissDisabled(saving)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(AniL10n.string(forKey: "common_cancel", fallback: "Cancel")) { dismiss() }
                        .disabled(saving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(input.task.nativeTransfer?.hasSelection == true
                           ? AniL10n.string(forKey: "common_save", fallback: "Save")
                           : AniL10n.string(forKey: "bt_native_start", fallback: "Start download")) {
                        Task { await commit() }
                    }
                    .disabled(saving || !input.files.contains { $0.size > 0 && (priorities[$0.id] ?? .skip) != .skip })
                }
            }
        }
    }

    private func commit() async {
        saving = true
        defer { saving = false }
        do {
            try await save(priorities, seed)
            dismiss()
        } catch {
            self.error = error.localizedDescription
        }
    }

    private static func title(_ priority: TorrentFilePriority) -> String {
        switch priority {
        case .skip: AniL10n.string(forKey: "bt_native_priority_skip", fallback: "Skip")
        case .low: AniL10n.string(forKey: "bt_native_priority_low", fallback: "Low")
        case .normal: AniL10n.string(forKey: "bt_native_priority_normal", fallback: "Normal")
        case .high: AniL10n.string(forKey: "bt_native_priority_high", fallback: "High")
        }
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
