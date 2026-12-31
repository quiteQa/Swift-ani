import AniCore
import AniMedia
import SwiftUI

struct TorrentNetworkView: View {
    let queue: TorrentDownloadQueue
    let task: TorrentSessionSnapshot
    @Environment(\.dismiss) private var dismiss
    @State private var details: TorrentNetworkDetails?
    @State private var trackerText = ""
    @State private var message: String?
    @State private var busy = false

    var body: some View {
        NavigationStack {
            List {
                if let message { Text(message).foregroundStyle(.secondary) }
                Section(AniL10n.string(forKey: "bt_tracker_list", fallback: "Trackers")) {
                    ForEach(details?.trackers ?? []) { tracker in
                        Label(tracker.url, systemImage: tracker.responded ? "checkmark.circle" : "circle.dotted")
                            .font(.caption)
                            .textSelection(.enabled)
                    }
                    TextEditor(text: $trackerText)
                        .font(.caption.monospaced())
                        .frame(minHeight: 90)
                        .autocorrectionDisabled()
                        .accessibilityLabel(AniL10n.string(forKey: "bt_tracker_edit", fallback: "One tracker URL per line"))
                    Button(AniL10n.string(forKey: "bt_tracker_save", fallback: "Save trackers")) {
                        Task { await save() }
                    }
                    Button(AniL10n.string(forKey: "bt_tracker_reannounce", fallback: "Request tracker update")) {
                        Task { await reannounce() }
                    }
                }
                Section(AniL10n.string(forKey: "bt_peer_list", fallback: "Connected peers")) {
                    ForEach(details?.peers ?? []) { peer in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(peer.client.isEmpty ? peer.address : peer.client)
                            Text("\(peer.address) · \(peer.port) · \(peer.progress.formatted(.percent.precision(.fractionLength(0))))")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text("↓ \(rate(peer.downloadRate))   ↑ \(rate(peer.uploadRate))")
                                .font(.caption.monospacedDigit())
                        }
                    }
                }
            }
            .disabled(busy)
            .navigationTitle(AniL10n.string(forKey: "bt_network_title", fallback: "Trackers and peers"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(AniL10n.string(forKey: "settings_media_source_done", fallback: "Done")) { dismiss() }
                }
            }
            .task {
                await reload(restoreEditor: true)
                while !Task.isCancelled {
                    do { try await Task.sleep(for: .seconds(3)) }
                    catch { return }
                    if !busy { await reload(restoreEditor: false) }
                }
            }
        }
    }

    private func reload(restoreEditor: Bool) async {
        do {
            let result = try await queue.networkDetails(for: task)
            details = result
            if restoreEditor { trackerText = result.trackers.map(\.url).joined(separator: "\n") }
        } catch { message = error.localizedDescription }
    }

    private func save() async {
        busy = true
        defer { busy = false }
        do {
            let urls = trackerText.split(whereSeparator: \.isNewline).map {
                $0.trimmingCharacters(in: .whitespacesAndNewlines)
            }.filter { !$0.isEmpty }
            try await queue.setTrackers(urls, for: task)
            message = nil
            await reload(restoreEditor: true)
        } catch { message = error.localizedDescription }
    }

    private func reannounce() async {
        do {
            try await queue.reannounce(task)
            message = nil
        } catch { message = error.localizedDescription }
    }

    private func rate(_ bytes: Int64) -> String {
        String(format: AniL10n.string(forKey: "bt_transfer_bytes_per_second", fallback: "%@/s"),
               ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))
    }
}
