import AniAPI
import AniCore
import AniDanmaku
import AniData
import AniDesignSystem
import AniDomain
import AniMedia
import AniPlayer
import AVKit
import FeatureComment
import SwiftUI

/// Full adaptive Episode Playback screen integrating:
/// - Single persistent `EnhancedPlayerView` + Metal Anime4K enhancement
/// - 120Hz `DanmakuCanvasView` + live danmaku composer & style picker
/// - Touch gesture overlay (seek, brightness, volume, 2.5x long-press, lock)
/// - Media selector sheet, episode switcher, video/danmaku settings sheet
/// - Automatic progress persistence, 90% auto-mark-watched, and auto-next episode
public struct EpisodePlaybackView: View {
    private let initialSubjectID: Int
    private let initialEpisodeID: Int
    private let container: AppContainer
    private let onOpenSubject: (Int) -> Void

    @State private var currentEpisodeID: Int
    @State private var subject: AniSubjectCollection?
    @State private var playerController = AniPlayerController()
    @State private var danmakuEngine = DanmakuLayoutEngine()
    @State private var danmakuCount = 0
    @State private var selectedTab: EpisodeDetailTab = .details

    @State private var showControls = true
    @State private var isGestureLocked = false
    @State private var isFullscreen = false
    @State private var showMediaSelectorSheet = false
    @State private var showSettingsSheet = false
    @State private var showEpisodeSheet = false

    @State private var danmakuDraft = ""
    @State private var danmakuColorRGB: UInt32 = 0xFFFFFF
    @State private var danmakuLocation: DanmakuLocation = .normal

    @State private var selectedMedia: AniMediaItem?
    @State private var candidateMatches: [MediaMatch] = []
    @State private var statusBanner: String?
    @State private var hasAutoMarkedWatched = false
    @State private var lastSavedProgressSeconds: Double = 0

    private enum EpisodeDetailTab: String, CaseIterable {
        case details = "Details"
        case danmaku = "Danmaku"
    }

    public init(
        subjectID: Int,
        episodeID: Int,
        container: AppContainer,
        onOpenSubject: @escaping (Int) -> Void = { _ in }
    ) {
        self.initialSubjectID = subjectID
        self.initialEpisodeID = episodeID
        self.container = container
        self.onOpenSubject = onOpenSubject
        self._currentEpisodeID = State(initialValue: episodeID)
    }

    private var currentEpisode: AniEpisodeCollection? {
        subject?.episodes.first { Int($0.episodeId) == currentEpisodeID }
    }

    public var body: some View {
        VStack(spacing: 0) {
            videoSurface
                .frame(maxWidth: .infinity)
                .aspectRatio(16.0 / 9.0, contentMode: .fit)
                .background(Color.black)

            if !isFullscreen {
                danmakuComposerBar
                Divider()
                Picker("Section", selection: $selectedTab) {
                    ForEach(EpisodeDetailTab.allCases, id: \.self) { tab in
                        Text(tab.rawValue).tag(tab)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal)
                .padding(.vertical, 8)

                ScrollView {
                    switch selectedTab {
                    case .details:
                        detailsTabContent
                    case .danmaku:
                        danmakuStatsTabContent
                    }
                }
            }
        }
        .navigationTitle(currentEpisode.map { "Ep. \($0.sort)" } ?? "Player")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(isFullscreen ? .hidden : .visible, for: .navigationBar)
        #endif
        .sheet(isPresented: $showMediaSelectorSheet) {
            mediaSelectorSheet
        }
        .sheet(isPresented: $showSettingsSheet) {
            playerSettingsSheet
        }
        .sheet(isPresented: $showEpisodeSheet) {
            episodeListSheet
        }
        .task(id: currentEpisodeID) {
            await loadEpisodeContext()
        }
        .onChange(of: playerController.currentTimeSeconds) { _, newTime in
            handlePlaybackProgressTick(seconds: newTime)
        }
        .onDisappear {
            playerController.stop()
        }
    }

    private var videoSurface: some View {
        ZStack {
            #if canImport(UIKit)
            EnhancedPlayerRepresentable(
                player: playerController.player,
                enhancementMode: playerController.enhancementMode,
                aspectMode: playerController.aspectMode
            ) {
                playerController.enhancementMode = 0
                statusBanner = "Video enhancement disabled (fallback to native)"
            }
            #else
            VideoPlayer(player: playerController.player)
            #endif

            DanmakuCanvasView(
                engine: danmakuEngine,
                isPlaying: playerController.isPlaying
            ) {
                playerController.currentTimeMillis
            }

            PlayerGestureOverlayView(
                isLocked: isGestureLocked,
                onSingleTap: {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        showControls.toggle()
                    }
                },
                onDoubleTap: {
                    playerController.togglePlayPause()
                },
                onSeekCommit: { delta in
                    playerController.seekBy(deltaSeconds: delta)
                    danmakuEngine.clearActive()
                },
                onVolumeDelta: { delta in
                    playerController.setVolume(playerController.player.volume + delta * 0.05)
                },
                onFastForwardChanged: { active in
                    if active {
                        playerController.beginTemporaryFastForward(speed: 2.5)
                    } else {
                        playerController.endTemporaryFastForward()
                    }
                }
            )

            if showControls {
                controlsOverlay
            }

            if playerController.status == .buffering || playerController.status == .loading {
                ProgressView()
                    .tint(.white)
                    .padding(14)
                    .background(.ultraThinMaterial, in: Circle())
            }
        }
    }

    private var controlsOverlay: some View {
        VStack {
            HStack {
                if let ep = currentEpisode {
                    Text("Ep.\(ep.sort) \(ep.nameCn.isEmpty ? ep.name : ep.nameCn)")
                        .font(.caption.bold())
                        .foregroundStyle(.white)
                        .lineLimit(1)
                }
                Spacer()
                Button {
                    isGestureLocked.toggle()
                } label: {
                    Image(systemName: isGestureLocked ? "lock.fill" : "lock.open")
                }
                Button {
                    showMediaSelectorSheet = true
                } label: {
                    Image(systemName: "antenna.radiowaves.left.and.right")
                }
                Button {
                    showSettingsSheet = true
                } label: {
                    Image(systemName: "slider.horizontal.3")
                }
            }
            .foregroundStyle(.white)
            .padding(10)
            .background(LinearGradient(colors: [.black.opacity(0.65), .clear], startPoint: .top, endPoint: .bottom))

            Spacer()

            if !isGestureLocked {
                VStack(spacing: 6) {
                    Slider(
                        value: Binding(
                            get: { playerController.currentTimeSeconds },
                            set: {
                                playerController.seek(toSeconds: $0)
                                danmakuEngine.clearActive()
                            }
                        ),
                        in: 0...max(playerController.durationSeconds, 1)
                    )
                    .tint(.accentColor)

                    HStack(spacing: 14) {
                        Button {
                            playerController.togglePlayPause()
                        } label: {
                            Image(systemName: playerController.isPlaying ? "pause.fill" : "play.fill")
                        }

                        Text("\(formatTime(playerController.currentTimeSeconds)) / \(formatTime(playerController.durationSeconds))")
                            .font(.caption2.monospacedDigit())

                        Spacer()

                        Button {
                            danmakuEngine.config.enabled.toggle()
                        } label: {
                            Image(systemName: danmakuEngine.config.enabled ? "captions.bubble.fill" : "captions.bubble")
                        }

                        Button {
                            showEpisodeSheet = true
                        } label: {
                            Text("Episodes")
                                .font(.caption.bold())
                        }

                        Button {
                            isFullscreen.toggle()
                        } label: {
                            Image(systemName: isFullscreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                        }
                    }
                    .foregroundStyle(.white)
                }
                .padding(10)
                .background(LinearGradient(colors: [.clear, .black.opacity(0.75)], startPoint: .top, endPoint: .bottom))
            }
        }
    }

    private var danmakuComposerBar: some View {
        HStack(spacing: 8) {
            TextField("Send danmaku...", text: $danmakuDraft)
                .textFieldStyle(.roundedBorder)
            Button {
                Task { await sendDanmaku() }
            } label: {
                Image(systemName: "paperplane.fill")
            }
            .buttonStyle(.borderedProminent)
            .disabled(!DanmakuValidation.isValidForSend(danmakuDraft))
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
    }

    private var detailsTabContent: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let statusBanner {
                Text(statusBanner)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.secondary.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
            }

            if let subject {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(subject.nameCn.isEmpty ? subject.name : subject.nameCn)
                            .font(.headline)
                        if let ep = currentEpisode {
                            Text("Ep. \(ep.sort) · \(ep.nameCn.isEmpty ? ep.name : ep.nameCn)")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    Button("Subject Info") {
                        onOpenSubject(Int(subject.id))
                    }
                    .buttonStyle(.bordered)
                }

                // Media source summary banner
                Button {
                    showMediaSelectorSheet = true
                } label: {
                    HStack {
                        Image(systemName: "play.tv")
                        VStack(alignment: .leading, spacing: 2) {
                            Text(selectedMedia?.properties.alliance ?? "Select Media Source")
                                .font(.subheadline.weight(.medium))
                            Text(selectedMedia?.originalTitle ?? "\(candidateMatches.count) source candidates")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .foregroundStyle(.secondary)
                    }
                    .padding(12)
                    .background(Color.secondary.opacity(0.1), in: RoundedRectangle(cornerRadius: 12))
                }
                .buttonStyle(.plain)

                // Quick episode strip
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(subject.episodes, id: \.episodeId) { ep in
                            let isCurrent = Int(ep.episodeId) == currentEpisodeID
                            Button {
                                switchEpisode(to: Int(ep.episodeId))
                            } label: {
                                Text(ep.sort)
                                    .font(.subheadline.weight(isCurrent ? .bold : .regular))
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 8)
                                    .background(
                                        isCurrent ? Color.accentColor : Color.secondary.opacity(0.12),
                                        in: RoundedRectangle(cornerRadius: 8)
                                    )
                                    .foregroundStyle(isCurrent ? .white : .primary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
        .padding()
    }

    private var danmakuStatsTabContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            LabeledContent("Loaded Danmaku", value: "\(danmakuCount)")
            LabeledContent("Time Shift", value: "\(danmakuEngine.timeShiftMillis / 1000)s")
            LabeledContent("Playback Speed", value: String(format: "%.2fx", playerController.playbackSpeed))
            if let bitrate = playerController.stats.observedBitrateKbps {
                LabeledContent("Observed Bitrate", value: String(format: "%.0f kbps", bitrate))
            }
            LabeledContent("Dropped Frames", value: "\(playerController.stats.droppedVideoFrames)")
        }
        .padding()
    }

    private var mediaSelectorSheet: some View {
        NavigationStack {
            List {
                if candidateMatches.isEmpty {
                    ContentUnavailableView(
                        "No Online Sources Configured",
                        systemImage: "antenna.radiowaves.left.and.right.slash",
                        description: Text("Configure Selector, JSON API, Jellyfin, or Ikaros sources in Settings.")
                    )
                } else {
                    ForEach(candidateMatches, id: \.media.mediaId) { match in
                        Button {
                            selectAndPlay(match.media)
                            showMediaSelectorSheet = false
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(match.media.originalTitle)
                                        .font(.subheadline.weight(.medium))
                                    Text("\(match.media.mediaSourceId) · \(match.media.properties.alliance) · \(match.media.properties.resolution)")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                if selectedMedia?.mediaId == match.media.mediaId {
                                    Image(systemName: "checkmark")
                                        .foregroundStyle(Color.accentColor)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .navigationTitle("Select Source")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { showMediaSelectorSheet = false }
                }
            }
        }
    }

    private var playerSettingsSheet: some View {
        NavigationStack {
            Form {
                Section("Playback") {
                    HStack {
                        Text("Speed")
                        Spacer()
                        Text(String(format: "%.2fx", playerController.playbackSpeed))
                    }
                    Slider(value: $playerController.playbackSpeed, in: 0.5...2.5, step: 0.25)

                    Picker("Aspect Ratio", selection: $playerController.aspectMode) {
                        Text("Fit").tag(0)
                        Text("Stretch").tag(1)
                        Text("Crop").tag(2)
                    }

                    Picker("Anime4K Metal Enhancement", selection: $playerController.enhancementMode) {
                        Text("Off").tag(0)
                        Text("Performance (CNN-S)").tag(1)
                        Text("Quality (CNN-M + 2x)").tag(2)
                    }
                }

                Section("Danmaku") {
                    Toggle("Enable Danmaku", isOn: Binding(
                        get: { danmakuEngine.config.enabled },
                        set: { danmakuEngine.config.enabled = $0 }
                    ))
                    Toggle("Top Danmaku", isOn: Binding(
                        get: { danmakuEngine.config.enableTop },
                        set: { danmakuEngine.config.enableTop = $0 }
                    ))
                    Toggle("Bottom Danmaku", isOn: Binding(
                        get: { danmakuEngine.config.enableBottom },
                        set: { danmakuEngine.config.enableBottom = $0 }
                    ))
                    Stepper("Time Shift: \(danmakuEngine.timeShiftMillis / 1000)s") {
                        danmakuEngine.timeShiftMillis += 1_000
                    } onDecrement: {
                        danmakuEngine.timeShiftMillis -= 1_000
                    }
                }
            }
            .navigationTitle("Player Settings")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { showSettingsSheet = false }
                }
            }
        }
    }

    private var episodeListSheet: some View {
        NavigationStack {
            List(subject?.episodes ?? [], id: \.episodeId) { ep in
                Button {
                    switchEpisode(to: Int(ep.episodeId))
                    showEpisodeSheet = false
                } label: {
                    HStack {
                        Text("Ep. \(ep.sort)")
                            .fontWeight(.semibold)
                        Text(ep.nameCn.isEmpty ? ep.name : ep.nameCn)
                            .foregroundStyle(.secondary)
                        Spacer()
                        if Int(ep.episodeId) == currentEpisodeID {
                            Image(systemName: "play.fill")
                                .foregroundStyle(Color.accentColor)
                        }
                    }
                }
                .buttonStyle(.plain)
            }
            .navigationTitle("Episodes")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { showEpisodeSheet = false }
                }
            }
        }
    }

    private func loadEpisodeContext() async {
        hasAutoMarkedWatched = false
        lastSavedProgressSeconds = 0
        let settings = await container.settingsStore.read()
        danmakuEngine.config = settings.danmaku
        danmakuEngine.updateRegexFilters(settings.danmakuRegexFilters)
        playerController.playbackSpeed = settings.videoScaffold.playbackSpeed
        playerController.enhancementMode = settings.videoScaffold.videoEnhancementDefaultMode.rawValue

        if initialSubjectID > 0 {
            subject = try? await container.api.subjects.getSubject(subjectId: Int64(initialSubjectID))
        }

        let loader = DanmakuLoader(api: container.api)
        let danmakuItems = await loader.fetchEpisodeDanmaku(episodeID: Int64(currentEpisodeID))
        danmakuCount = danmakuItems.count
        danmakuEngine.setTimeline(danmakuItems, currentPlayTimeMs: playerController.currentTimeMillis, preserveActive: false)

        playerController.onPlaybackEnded = {
            guard settings.videoScaffold.autoPlayNext, let episodes = subject?.episodes,
                  let idx = episodes.firstIndex(where: { Int($0.episodeId) == currentEpisodeID }),
                  idx + 1 < episodes.count else {
                return
            }
            switchEpisode(to: Int(episodes[idx + 1].episodeId))
        }
    }

    private func switchEpisode(to episodeID: Int) {
        playerController.stop()
        currentEpisodeID = episodeID
    }

    private func selectAndPlay(_ media: AniMediaItem) {
        selectedMedia = media
        switch media.download {
        case .httpStreaming(let urlStr, let headers):
            if let url = URL(string: urlStr) {
                playerController.load(url: url, headers: headers)
            }
        case .localFile(let path, _, _):
            playerController.load(url: URL(fileURLWithPath: path))
        case .webVideo(let urlStr, _, _):
            statusBanner = "Extracting stream from \(urlStr)..."
        default:
            statusBanner = "Unsupported media resource location on iOS"
        }
    }

    private func sendDanmaku() async {
        let text = danmakuDraft
        danmakuDraft = ""
        let loader = DanmakuLoader(api: container.api)
        if let sent = try? await loader.sendDanmaku(
            episodeID: Int64(currentEpisodeID),
            playTimeMillis: playerController.currentTimeMillis,
            text: text,
            colorRGB: danmakuColorRGB,
            location: danmakuLocation
        ) {
            danmakuEngine.insertImmediate(sent, atPlayTimeMs: playerController.currentTimeMillis, viewportSize: CGSize(width: 800, height: 450))
            danmakuCount += 1
        }
    }

    private func handlePlaybackProgressTick(seconds: Double) {
        guard seconds > 0, playerController.durationSeconds > 10 else { return }

        // Save playback progress every 5 seconds into SQLite & pending sync queue.
        if abs(seconds - lastSavedProgressSeconds) >= 5 {
            lastSavedProgressSeconds = seconds
            let ep = currentEpisode
            let subj = subject
            let epID = Int64(currentEpisodeID)
            let subjID = subj?.id
            let posMs = Int64(seconds * 1000)
            let durMs = Int64(playerController.durationSeconds * 1000)
            Task {
                try? await container.playbackHistoryRepository.upsertLocalProgress(
                    episodeID: epID,
                    subjectID: subjID,
                    positionMillis: posMs,
                    durationMillis: durMs,
                    episodeSort: ep.flatMap { Double($0.sort) },
                    subjectName: subj?.nameCn.isEmpty == false ? subj?.nameCn : subj?.name,
                    subjectImageURL: subj?.imageLarge,
                    episodeName: ep?.nameCn.isEmpty == false ? ep?.nameCn : ep?.name
                )
            }
        }

        // Auto mark watched once past 90% progress.
        if !hasAutoMarkedWatched && playerController.progressFraction >= 0.90, let subjID = subject?.id {
            hasAutoMarkedWatched = true
            let epID = Int64(currentEpisodeID)
            Task {
                do {
                    _ = try await container.api.subjects.updateEpisodeCollection(
                        subjectId: subjID,
                        episodeId: epID,
                        aniUpdateEpisodeCollectionRequest: AniUpdateEpisodeCollectionRequest(episodeCollectionType: .done)
                    )
                } catch {
                    try? await container.episodeCollectionPendingRepository.enqueue(
                        subjectID: subjID,
                        episodeID: epID,
                        collectionType: AniEpisodeCollectionTypeUpdate.done.rawValue
                    )
                }
            }
        }
    }

    private func formatTime(_ seconds: Double) -> String {
        guard seconds.isFinite && seconds >= 0 else { return "00:00" }
        let total = Int(seconds)
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%02d:%02d", m, s)
    }
}
