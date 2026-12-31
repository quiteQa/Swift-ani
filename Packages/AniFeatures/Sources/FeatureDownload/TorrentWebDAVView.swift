#if os(iOS)
import AniCore
import AniMedia
import SwiftUI

struct TorrentWebDAVView: View {
    let queue: TorrentDownloadQueue
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var server = TorrentWebDAVServer()
    @State private var endpoint: TorrentWebDAVServer.Endpoint?
    @State private var message: String?
    @State private var startup: Task<Void, Never>?

    var body: some View {
        NavigationStack {
            Form {
                if let endpoint {
                    Section {
                        LabeledContent(AniL10n.string(forKey: "bt_dav_address", fallback: "Address"), value: endpoint.url.absoluteString)
                        LabeledContent(AniL10n.string(forKey: "bt_dav_username", fallback: "Username"), value: endpoint.username)
                        LabeledContent(AniL10n.string(forKey: "bt_dav_password", fallback: "Password"), value: endpoint.password)
                    }
                    .textSelection(.enabled)
                    Button(AniL10n.string(forKey: "bt_dav_stop", fallback: "Stop sharing"), role: .destructive) { stop() }
                } else {
                    Button(AniL10n.string(forKey: "bt_dav_start", fallback: "Share completed files")) {
                        startup = Task { await start() }
                    }
                    .disabled(startup != nil || scenePhase != .active)
                    if startup != nil { ProgressView() }
                }
                Text(AniL10n.string(forKey: "bt_dav_help", fallback: "Read-only sharing over HTTP on the current Wi-Fi network. Keep this screen open while transferring files."))
                    .foregroundStyle(.secondary)
                if let message { Text(message).foregroundStyle(.secondary) }
            }
            .navigationTitle("WebDAV")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(AniL10n.string(forKey: "settings_media_source_done", fallback: "Done")) { dismiss() }
                }
            }
            .onChange(of: scenePhase) { _, phase in
                if phase != .active { stop() }
            }
            .onDisappear { stop() }
        }
    }

    private func start() async {
        defer { startup = nil }
        message = nil
        do {
            var files: [TorrentSharedFile] = []
            for task in await queue.listSessions() where task.nativeTransfer != nil {
                try Task.checkCancellation()
                files += await queue.downloadedFiles(for: task)
            }
            try Task.checkCancellation()
            guard !files.isEmpty else {
                message = AniL10n.string(forKey: "bt_no_completed_files", fallback: "No completed files")
                return
            }
            let shared = try await server.start(sharing: files)
            try Task.checkCancellation()
            endpoint = shared
        } catch is CancellationError {
            await server.stop()
        } catch {
            if !Task.isCancelled { message = error.localizedDescription }
        }
    }

    private func stop() {
        startup?.cancel()
        endpoint = nil
        Task { await server.stop() }
    }
}
#endif
