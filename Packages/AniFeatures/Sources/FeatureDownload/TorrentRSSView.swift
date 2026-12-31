import AniCore
import AniMedia
import SwiftUI

struct TorrentRSSView: View {
    let feeds: TorrentRSS
    let queue: TorrentDownloadQueue
    let maxConnections: Int
    @Environment(\.dismiss) private var dismiss
    @State private var subscriptions: [TorrentRSSSubscription] = []
    @State private var urlText = ""
    @State private var titleFilter = ""
    @State private var autoDownload = false
    @State private var message: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    TextField(AniL10n.string(forKey: "bt_rss_url", fallback: "RSS feed URL"), text: $urlText)
                        .autocorrectionDisabled()
                    TextField(AniL10n.string(forKey: "bt_rss_filter", fallback: "Title contains"), text: $titleFilter)
                    Toggle(AniL10n.string(forKey: "bt_rss_auto", fallback: "Download new matching items automatically"),
                           isOn: $autoDownload)
                    Button(AniL10n.string(forKey: "bt_rss_add", fallback: "Add subscription")) {
                        Task { await add() }
                    }
                    .disabled(urlText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                } footer: {
                    if autoDownload {
                        Text(AniL10n.string(forKey: "bt_rss_auto_help", fallback: "The first refresh establishes a baseline. New matches download all files while Animeko is active."))
                    }
                }
                if let message { Text(message).foregroundStyle(.secondary) }
                ForEach(subscriptions) { feed in
                    NavigationLink {
                        TorrentRSSItemsView(feed: feed, feeds: feeds, queue: queue, maxConnections: maxConnections)
                    } label: {
                        VStack(alignment: .leading) {
                            Text(feed.url.host ?? feed.url.absoluteString)
                            if !feed.titleFilter.isEmpty {
                                Text(feed.titleFilter).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .swipeActions {
                        Button(role: .destructive) {
                            Task {
                                do {
                                    try await feeds.remove(feed.id)
                                    await load()
                                } catch { message = error.localizedDescription }
                            }
                        } label: { Label(AniL10n.string(forKey: "bt_rss_delete", fallback: "Remove subscription"), systemImage: "trash") }
                    }
                }
            }
            .navigationTitle(AniL10n.string(forKey: "bt_rss_title", fallback: "Torrent RSS"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(AniL10n.string(forKey: "settings_media_source_done", fallback: "Done")) { dismiss() }
                }
            }
            .task { await load() }
        }
    }

    private func load() async {
        do { subscriptions = try await feeds.list() }
        catch { message = error.localizedDescription }
    }

    private func add() async {
        guard let url = URL(string: urlText.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            message = URLError(.badURL).localizedDescription
            return
        }
        do {
            let subscription = try await feeds.add(url: url, titleFilter: titleFilter, autoDownload: autoDownload)
            urlText = ""
            titleFilter = ""
            autoDownload = false
            message = nil
            await load()
            try await feeds.refresh(subscription.id, maxConnections: maxConnections)
        } catch { message = error.localizedDescription }
    }
}

private struct TorrentRSSItemsView: View {
    let feed: TorrentRSSSubscription
    let feeds: TorrentRSS
    let queue: TorrentDownloadQueue
    let maxConnections: Int
    @State private var entries: [TorrentRSSItem] = []
    @State private var message: String?
    @State private var importing = false

    var body: some View {
        List {
            if let message { Text(message).foregroundStyle(.secondary) }
            ForEach(entries) { entry in
                Button {
                    Task { await add(entry) }
                } label: {
                    Label(entry.title, systemImage: "arrow.down.circle")
                }
                .disabled(importing)
            }
        }
        .navigationTitle(feed.url.host ?? "RSS")
        .task { await refresh() }
        .refreshable { await refresh() }
    }

    private func refresh() async {
        entries = await feeds.entries(for: feed.id)
        do {
            entries = try await feeds.refresh(feed.id, maxConnections: maxConnections)
            message = nil
        } catch { message = error.localizedDescription }
    }

    private func add(_ entry: TorrentRSSItem) async {
        importing = true
        defer { importing = false }
        do {
            _ = try await queue.importTorrent(from: entry.url, maxConnections: maxConnections)
            message = AniL10n.string(forKey: "episode_download_added", fallback: "Added to Downloads.")
        } catch { message = error.localizedDescription }
    }
}
