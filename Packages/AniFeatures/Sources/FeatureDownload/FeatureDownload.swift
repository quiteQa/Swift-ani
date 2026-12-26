import AniCore
import AniData
import AniDesignSystem
import AniDomain
import AniMedia
import SwiftUI

/// Offline cache and download management tab (`NavRoutes.Caches`).
public struct DownloadsRootView: View {
    private let container: AppContainer?
    private let onOpenCacheDetail: (String) -> Void

    @State private var downloads: [HttpCacheDownloadStateRecord] = []
    @State private var filterStatus: Int? = nil
    @State private var totalBytes: Int64 = 0

    public init(
        container: AppContainer? = nil,
        onOpenCacheDetail: @escaping (String) -> Void = { _ in }
    ) {
        self.container = container
        self.onOpenCacheDetail = onOpenCacheDetail
    }

    private var filteredDownloads: [HttpCacheDownloadStateRecord] {
        guard let filterStatus else { return downloads }
        return downloads.filter { $0.status == filterStatus }
    }

    public var body: some View {
        VStack(spacing: 0) {
            Picker("Filter", selection: $filterStatus) {
                Text(AniL10n.string(forKey: "downloads_episode_picker_all", fallback: "All")).tag(Optional<Int>.none)
                Text(AniL10n.string(forKey: "cache_filter_status_downloading", fallback: "Downloading")).tag(Optional(DownloadTaskStatus.downloading.rawValue))
                Text(AniL10n.string(forKey: "cache_filter_status_finished", fallback: "Completed")).tag(Optional(DownloadTaskStatus.completed.rawValue))
            }
            .pickerStyle(.segmented)
            .padding()

            List {
                if !downloads.isEmpty {
                    Section {
                        LabeledContent("Cached Storage", value: ByteCountFormatter.string(fromByteCount: totalBytes, countStyle: .file))
                        LabeledContent("Items", value: "\(downloads.count)")
                    }
                }

                ForEach(filteredDownloads, id: \.downloadId) { item in
                    Button {
                        onOpenCacheDetail(item.downloadId)
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(item.downloadId)
                                    .font(.subheadline.weight(.medium))
                                    .lineLimit(1)
                                Text(item.url)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                HStack(spacing: 8) {
                                    Text((DownloadTaskStatus(rawValue: item.status) ?? .queued).displayTitle)
                                        .font(.caption2.bold())
                                        .foregroundStyle(item.status == DownloadTaskStatus.completed.rawValue ? .green : .orange)
                                    Text(ByteCountFormatter.string(fromByteCount: item.downloadedBytes, countStyle: .file))
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                        }
                    }
                    .buttonStyle(.plain)
                    .swipeActions {
                        Button(role: .destructive) {
                            Task {
                                try? await container?.downloadManager.deleteDownload(id: item.downloadId)
                                await load()
                            }
                        } label: {
                            Label("Delete", systemImage: "trash")
                        }
                    }
                }
            }
            .overlay {
                if filteredDownloads.isEmpty {
                    ContentUnavailableView(
                        "No Offline Caches",
                        systemImage: "arrow.down.circle",
                        description: Text("Downloaded episodes appear here for offline playback.")
                    )
                }
            }
            .refreshable { await load() }
        }
        .navigationTitle(AniL10n.string(forKey: "main_screen_page_cache_management", fallback: "Downloads"))
        .task { await load() }
    }

    private func load() async {
        guard let container else { return }
        downloads = (try? await container.downloadManager.listDownloads()) ?? []
        totalBytes = await container.downloadManager.totalCachedBytes()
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
                Section("Transfer") {
                    LabeledContent("ID", value: record.downloadId)
                    LabeledContent("Status", value: (DownloadTaskStatus(rawValue: record.status) ?? .queued).displayTitle)
                    LabeledContent("Downloaded", value: ByteCountFormatter.string(fromByteCount: record.downloadedBytes, countStyle: .file))
                    LabeledContent("Format", value: record.mediaType.uppercased())
                }
                Section("Locations") {
                    LabeledContent("Source URL", value: record.url)
                    LabeledContent("Local Path", value: record.path)
                }
                if let err = record.error_technicalMessage {
                    Section("Error") {
                        Text(err)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                }
            } else {
                ContentUnavailableView("Cache Entry Not Found", systemImage: "doc.questionmark")
            }
        }
        .navigationTitle(AniL10n.string(forKey: "cache_details_title", fallback: "Cache Details"))
        .task(id: cacheID) {
            let all = (try? await container.downloadManager.listDownloads()) ?? []
            record = all.first { $0.downloadId == cacheID }
        }
    }
}
