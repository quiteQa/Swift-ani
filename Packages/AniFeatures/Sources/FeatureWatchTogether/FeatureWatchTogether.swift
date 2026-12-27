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
                    .presentationDetents([.medium, .large])
                    .presentationDragIndicator(.visible)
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
    private let embedsInNavigationStack: Bool

    @State private var roomName = ""
    @State private var password = ""
    @State private var isJoining = false
    @State private var errorMessage: String?

    public init(
        manager: WatchTogetherManager,
        embedsInNavigationStack: Bool = true,
        onSyncToEpisode: @escaping (_ subjectID: Int, _ episodeID: Int) -> Void = { _, _ in },
        onClose: @escaping () -> Void
    ) {
        self.manager = manager
        self.embedsInNavigationStack = embedsInNavigationStack
        self.onSyncToEpisode = onSyncToEpisode
        self.onClose = onClose
    }

    public var body: some View {
        if embedsInNavigationStack {
            NavigationStack {
                roomFormContent
                    .navigationTitle(AniL10n.string(forKey: "watch_together_title", fallback: "一起看"))
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button(AniL10n.string(forKey: "image_viewer_close", fallback: "关闭"), action: onClose)
                        }
                    }
            }
        } else {
            roomFormContent
        }
    }

    private var roomFormContent: some View {
        Form {
            if let snapshot = manager.snapshot {
                Section("房间") {
                    LabeledContent("房间名", value: snapshot.roomName)
                    LabeledContent("状态", value: manager.connectionState == .connectedSSE ? "实时同步 (SSE)" : "轮询")
                    Toggle("跟随房主", isOn: Bindable(manager).isFollowing)
                    if let playback = snapshot.playback {
                        Button("跳转到房主剧集（第 \(playback.info.episodeSort) 集）") {
                            onSyncToEpisode(playback.info.subjectId, playback.info.episodeId)
                        }
                    }
                }

                Section("成员（\(snapshot.members.count)）") {
                    ForEach(snapshot.members, id: \.userId) { member in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(member.nickname)
                                        .fontWeight(.medium)
                                    if member.isHost {
                                        Text("房主")
                                            .font(.caption2.bold())
                                            .padding(.horizontal, 5)
                                            .padding(.vertical, 2)
                                            .background(Color.accentColor.opacity(0.2), in: Capsule())
                                    }
                                }
                                Text(memberStateTitle(member.state))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                        }
                    }
                }

                Section {
                    Button("离开房间", role: .destructive) {
                        Task {
                            await manager.leaveRoom()
                            onClose()
                        }
                    }
                }
            } else {
                Section("加入或创建房间") {
                    TextField("房间名称", text: $roomName)
                    SecureField("房间密码", text: $password)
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
                            Text("加入房间")
                        }
                    }
                    .disabled(isJoining || roomName.trimmingCharacters(in: .whitespaces).isEmpty)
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

    private func memberStateTitle(_ state: AniWatchTogetherMemberState) -> String {
        switch state {
        case .idle: "空闲"
        case .watching: "观看中"
        case .disconnected: "已断开"
        }
    }
}
