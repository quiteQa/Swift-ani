import AniCore
import AniData
import AniDesignSystem
import AniDomain
import AniMedia
import SwiftUI
import UniformTypeIdentifiers

/// Offline cache and BitTorrent download management tab (`NavRoutes.Caches`).
public struct DownloadsRootView: View {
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
    @State private var filterStatus: Int? = nil
    @State private var searchQuery: String = ""
    @State private var totalBytes: Int64 = 0
    @State private var showLocalVideoImporter = false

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
        guard !trimmedSearchQuery.isEmpty else { return torrentSessions }
        return torrentSessions.filter { session in
            session.name.localizedCaseInsensitiveContains(trimmedSearchQuery)
                || session.primaryFileName.localizedCaseInsensitiveContains(trimmedSearchQuery)
                || session.infoHashHex.localizedCaseInsensitiveContains(trimmedSearchQuery)
        }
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
            readableTitle(for: item.downloadId).localizedCaseInsensitiveContains(trimmedSearchQuery)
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
                    Section("BitTorrent 传输任务 (\(filteredTorrentSessions.count))") {
                        ForEach(filteredTorrentSessions) { session in
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Text(session.name)
                                        .font(.subheadline.weight(.medium))
                                        .lineLimit(1)
                                    Spacer()
                                    Text(session.state.rawValue)
                                        .font(.caption2.bold())
                                        .foregroundStyle(session.state == .completed ? .green : .orange)
                                }
                                ProgressView(value: session.progress)
                                HStack(spacing: 10) {
                                    Text("\(Int(session.progress * 100))%")
                                    Text("节点 \(session.connectedPeers)")
                                    if session.downloadSpeedBytesPerSec > 0 {
                                        Text("\(ByteCountFormatter.string(fromByteCount: session.downloadSpeedBytesPerSec, countStyle: .file))/s")
                                    }
                                    Spacer()
                                    if let streamStr = session.streamURLString,
                                       let streamURL = URL(string: streamStr) {
                                        Button("立即播放") {
                                            onPlayLocalVideo(streamURL, session.name)
                                        }
                                        .font(.caption2.bold())
                                        .buttonStyle(.borderedProminent)
                                    }
                                }
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                if let err = session.lastError {
                                    Text(err)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .padding(.vertical, 4)
                            .swipeActions {
                                Button(role: .destructive) {
                                    Task {
                                        await container?.torrentEngine.remove(infoHashHex: session.infoHashHex)
                                        await load()
                                    }
                                } label: {
                                    Label("删除", systemImage: "trash")
                                }
                                Button {
                                    Task {
                                        await container?.torrentEngine.pause(infoHashHex: session.infoHashHex)
                                        await load()
                                    }
                                } label: {
                                    Label("暂停", systemImage: "pause")
                                }
                                .tint(.orange)
                            }
                        }
                    }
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
                    let displayTitle = readableTitle(for: item.downloadId)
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
        .task { await load() }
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
