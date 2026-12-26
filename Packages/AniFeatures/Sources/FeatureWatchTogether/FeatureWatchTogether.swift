import AniAPI
import AniCore
import AniDesignSystem
import AniDomain
import SwiftUI

/// Global draggable Watch Together floating pill and room control sheet.
public struct WatchTogetherOverlayView: View {
    private let manager: WatchTogetherManager?
    private let onSyncToEpisode: (_ subjectID: Int, _ episodeID: Int) -> Void

    @State private var showRoomSheet = false
    @State private var bubbleOffset: CGSize = .zero
    @State private var dragDelta: CGSize = .zero

    public init(
        manager: WatchTogetherManager? = nil,
        onSyncToEpisode: @escaping (_ subjectID: Int, _ episodeID: Int) -> Void = { _, _ in }
    ) {
        self.manager = manager
        self.onSyncToEpisode = onSyncToEpisode
    }

    public var body: some View {
        Group {
            if let manager, let snapshot = manager.snapshot {
                VStack {
                    HStack {
                        Spacer()
                        Button {
                            showRoomSheet = true
                        } label: {
                            HStack(spacing: 6) {
                                Circle()
                                    .fill(manager.connectionState == .connectedSSE ? .green : .orange)
                                    .frame(width: 8, height: 8)
                                Image(systemName: "person.2.fill")
                                Text("\(snapshot.members.count)")
                                    .font(.caption.bold().monospacedDigit())
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(.ultraThinMaterial, in: Capsule())
                            .shadow(radius: 6, y: 2)
                        }
                        .buttonStyle(.plain)
                        .offset(
                            x: bubbleOffset.width + dragDelta.width,
                            y: bubbleOffset.height + dragDelta.height
                        )
                        .gesture(
                            DragGesture()
                                .onChanged { dragDelta = $0.translation }
                                .onEnded { value in
                                    bubbleOffset.width += value.translation.width
                                    bubbleOffset.height += value.translation.height
                                    dragDelta = .zero
                                }
                        )
                    }
                    .padding()
                    Spacer()
                }
                .sheet(isPresented: $showRoomSheet) {
                    WatchTogetherRoomSheetView(
                        manager: manager,
                        onSyncToEpisode: { s, e in
                            showRoomSheet = false
                            onSyncToEpisode(s, e)
                        },
                        onClose: { showRoomSheet = false }
                    )
                }
            }
        }
    }
}

/// Modal sheet to join, inspect members, toggle follow, or leave a Watch Together room.
public struct WatchTogetherRoomSheetView: View {
    private let manager: WatchTogetherManager
    private let onSyncToEpisode: (_ subjectID: Int, _ episodeID: Int) -> Void
    private let onClose: () -> Void

    @State private var roomName = ""
    @State private var password = ""
    @State private var isJoining = false
    @State private var errorMessage: String?

    public init(
        manager: WatchTogetherManager,
        onSyncToEpisode: @escaping (_ subjectID: Int, _ episodeID: Int) -> Void = { _, _ in },
        onClose: @escaping () -> Void
    ) {
        self.manager = manager
        self.onSyncToEpisode = onSyncToEpisode
        self.onClose = onClose
    }

    public var body: some View {
        NavigationStack {
            Form {
                if let snapshot = manager.snapshot {
                    Section("Room") {
                        LabeledContent("Name", value: snapshot.roomName)
                        LabeledContent("Status", value: manager.connectionState == .connectedSSE ? "Live (SSE)" : "Polling")
                        Toggle("Follow Host", isOn: Bindable(manager).isFollowing)
                        if let playback = snapshot.playback {
                            Button("Jump to Host Episode (Ep. \(playback.info.episodeSort))") {
                                onSyncToEpisode(playback.info.subjectId, playback.info.episodeId)
                            }
                        }
                    }

                    Section("Members (\(snapshot.members.count))") {
                        ForEach(snapshot.members, id: \.userId) { member in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 6) {
                                        Text(member.nickname)
                                            .fontWeight(.medium)
                                        if member.isHost {
                                            Text("HOST")
                                                .font(.caption2.bold())
                                                .padding(.horizontal, 5)
                                                .padding(.vertical, 2)
                                                .background(Color.accentColor.opacity(0.2), in: Capsule())
                                        }
                                    }
                                    Text(member.state.rawValue)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                            }
                        }
                    }

                    Section {
                        Button("Leave Room", role: .destructive) {
                            Task {
                                await manager.leaveRoom()
                                onClose()
                            }
                        }
                    }
                } else {
                    Section("Join or Create Room") {
                        TextField("Room Name", text: $roomName)
                        SecureField("Room Password", text: $password)
                        if let errorMessage {
                            Text(errorMessage)
                                .font(.caption)
                                .foregroundStyle(.red)
                        }
                        Button {
                            Task { await join() }
                        } label: {
                            HStack {
                                if isJoining { ProgressView() }
                                Text("Join Room")
                            }
                        }
                        .disabled(isJoining || roomName.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
            }
            .navigationTitle(AniL10n.string(forKey: "watch_together_title", fallback: "Watch Together"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(AniL10n.string(forKey: "image_viewer_close", fallback: "Close"), action: onClose)
                }
            }
        }
    }

    private func join() async {
        isJoining = true
        errorMessage = nil
        defer { isJoining = false }
        do {
            try await manager.joinRoom(
                name: roomName.trimmingCharacters(in: .whitespacesAndNewlines),
                password: password
            )
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
